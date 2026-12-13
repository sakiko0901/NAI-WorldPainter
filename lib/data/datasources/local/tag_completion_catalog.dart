import 'package:nai_huishi/core/utils/prompt_translation_segments.dart';
import 'package:nai_huishi/domain/entities/tag_search_match.dart';
import 'package:nai_huishi/domain/services/local_tag_matching.dart';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:nai_huishi/domain/entities/tag_completion.dart';

/// Read-only, versioned catalog. Existing versions survive failed upgrades.
class TagCompletionCatalog {
  TagCompletionCatalog(
      {Database? database,
      AssetBundle? bundle,
      Future<Directory> Function()? supportDirectory})
      : _db = database,
        _bundle = bundle ?? rootBundle,
        _supportDirectory = supportDirectory ?? getApplicationSupportDirectory;
  final AssetBundle _bundle;
  final Future<Directory> Function() _supportDirectory;
  Database? _db;
  Future<Database>? _opening;
  Map<String, dynamic>? metadata;

  Future<Database> open() async {
    if (_db != null) return _db!;
    return _opening ??=
        _install().then((db) => _db = db).whenComplete(() => _opening = null);
  }

  Future<void> repair() async {
    await close();
    _db = await _install(force: true);
  }

  Future<Database> _install({bool force = false}) async {
    final manifest = jsonDecode(
            await _bundle.loadString('assets/tag_completion/manifest.json'))
        as Map<String, dynamic>;
    metadata = manifest;
    final dir =
        Directory(p.join((await _supportDirectory()).path, 'tag_completion'));
    await dir.create(recursive: true);
    final target = p.join(dir.path, 'catalog-${manifest['version']}.db');
    try {
      if (force ||
          !await File(target).exists() ||
          await File(target).length() != manifest['size']) {
        final bytes = await _bundle.load('assets/tag_completion/catalog.db.gz');
        await compute(_unpackCatalog, <String, Object>{
          'bytes': bytes.buffer
              .asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
          'target': target,
          'hash': manifest['sha256'] as String,
          'compressedHash': manifest['compressedSha256'] as String,
        });
      }
      final db =
          await openDatabase(target, readOnly: true, singleInstance: false);
      try {
        final version = await db.getVersion();
        if (version != 1) {
          throw const FormatException('Unsupported tag catalog');
        }
        await db.rawQuery('SELECT name,translation FROM tags LIMIT 1');
        await db.rawQuery('SELECT term FROM terms LIMIT 1');
        await db.rawQuery('SELECT gram FROM zh_grams LIMIT 1');
        await File('$target.json')
            .writeAsString(jsonEncode(manifest), flush: true);
        await File(p.join(dir.path, 'active.txt'))
            .writeAsString(p.basename(target), flush: true);
        return db;
      } catch (_) {
        await db.close();
        rethrow;
      }
    } catch (_) {
      final active = File(p.join(dir.path, 'active.txt'));
      if (await active.exists()) {
        final name = (await active.readAsString()).trim();
        if (RegExp(r'^catalog-[\w.-]+\.db$').hasMatch(name) &&
            name != p.basename(target)) {
          final oldMetadata = File(p.join(dir.path, '$name.json'));
          metadata = await oldMetadata.exists()
              ? jsonDecode(await oldMetadata.readAsString())
                  as Map<String, dynamic>
              : null;
          return openDatabase(p.join(dir.path, name),
              readOnly: true, singleInstance: false);
        }
      }
      rethrow;
    }
  }

  Future<List<TagCompletion>> search(String query,
      {int limit = 48, bool artistOnly = false}) async {
    final db = await open();
    final q = normalizeCompletionTag(query);
    if (q.isEmpty) return const [];
    final chinese = RegExp(r'[\u3400-\u9fff]').hasMatch(q);
    final category = artistOnly ? 'AND t.category IN (1,8)' : '';
    final List<Map<String, Object?>> rows;
    if (chinese) {
      final gram = q.length > 1 ? q.substring(0, 2) : q;
      rows = await db.rawQuery('''
        SELECT t.*, NULL AS alias, CASE WHEN t.translation=? THEN 0 ELSE 3 END AS rank
        FROM zh_grams g JOIN tags t ON t.id=g.tag_id
        WHERE g.gram=? AND instr(t.translation,?)>0 $category
        ORDER BY rank,t.post_count DESC,t.name LIMIT ?
      ''', [q, gram, q, limit]);
    } else {
      rows = await db.rawQuery('''
        SELECT t.*, CASE WHEN s.kind=1 THEN s.term END AS alias,
          MIN(CASE WHEN s.term=? THEN s.kind ELSE s.kind+3 END) AS rank
        FROM terms s JOIN tags t ON t.id=s.tag_id
        WHERE s.term>=? AND s.term<? $category
        GROUP BY t.id ORDER BY rank,t.post_count DESC,t.name LIMIT ?
      ''', [q, q, '$q\uffff', limit]);
    }
    return rows
        .map((r) => TagCompletion(
            tag: r['name'] as String,
            category: r['category'] as int,
            count: r['post_count'] as int,
            translation: r['translation'] as String,
            alias: r['alias'] as String?,
            match: r['rank'] as int))
        .toList(growable: false);
  }

  /// Assistant lookup. Existing editor completion remains unchanged.
  /// Exact/prefix hits are fetched separately so bounded fuzzy candidate scans
  /// cannot evict an exact but unpopular tag. Uses existing B-tree indexes.
  Future<List<TagSearchMatch>> searchFuzzy(String query,
      {int limit = 15}) async {
    final q = normalizeTagSearch(query);
    if (q.isEmpty || q.length > 160) return const [];
    limit = limit.clamp(1, 30);
    final db = await open();
    final chinese = RegExp(r'[\u3400-\u9fff]').hasMatch(q);
    const category = 'AND t.category IN (0,1,3,4,5)';
    final List<Map<String, Object?>> rows = [];
    if (chinese) {
      final words = q.split('_').where((w) => w.isNotEmpty).take(8).toList();
      for (final word in words) {
        final gram = word.length > 1 ? word.substring(0, 2) : word;
        rows.addAll(await db.rawQuery("""
          SELECT t.*, t.name AS term, 0 AS kind FROM zh_grams g
          JOIN tags t ON t.id=g.tag_id WHERE g.gram=? $category
          AND instr(t.translation,?)>0 ORDER BY t.post_count DESC,t.name LIMIT 600
        """, [gram, word]));
      }
    } else {
      rows.addAll(await db.rawQuery("""
        SELECT t.*, s.term, s.kind FROM terms s JOIN tags t ON t.id=s.tag_id
        WHERE s.term>=? AND s.term<? $category
        ORDER BY CASE WHEN s.term=? THEN s.kind ELSE s.kind+3 END,
          t.post_count DESC,t.name LIMIT 120
      """, [q, '$q\uffff', q]));
      if (q.length >= 4 && q.length <= 64) {
        final prefixes = tagSearchPrefixes(q);
        final clauses =
            prefixes.map((_) => '(s.term>=? AND s.term<?)').join(' OR ');
        rows.addAll(await db.rawQuery("""
          SELECT t.*, s.term, s.kind FROM terms s JOIN tags t ON t.id=s.tag_id
          WHERE ($clauses) $category
          ORDER BY t.post_count DESC,t.name LIMIT 1800
        """, [
          for (final prefix in prefixes) ...[prefix, '$prefix\uffff']
        ]));
      }
    }
    return compute(rankLocalTagCandidates,
        <String, Object>{'query': q, 'rows': rows, 'limit': limit});
  }

  /// Batch exact + alias lookup for prompt inline translation.
  Future<Map<String, String>> lookupExactTranslations(
      Iterable<String> rawKeys) async {
    final keys = <String>[];
    final seen = <String>{};
    for (final raw in rawKeys) {
      final normalized = normalizeCompletionTag(raw);
      if (normalized.isNotEmpty && seen.add(normalized)) {
        keys.add(normalized);
      }
    }
    if (keys.isEmpty) return const {};

    final db = await open();
    final result = <String, String>{};
    const chunkSize = 400;

    for (var i = 0; i < keys.length; i += chunkSize) {
      final chunk = keys.sublist(i, (i + chunkSize).clamp(0, keys.length));
      final placeholders = List.filled(chunk.length, '?').join(',');
      final rows = await db.rawQuery('''
        SELECT name, translation FROM tags
        WHERE name IN ($placeholders) AND translation <> ''
      ''', chunk);
      for (final row in rows) {
        final name = row['name'] as String?;
        final translation = row['translation'] as String?;
        if (name == null || translation == null) continue;
        final compact = compactTagTranslation(translation);
        if (compact.isNotEmpty) result[name] = compact;
      }
    }

    final missing = keys.where((k) => !result.containsKey(k)).toList();
    for (var i = 0; i < missing.length; i += chunkSize) {
      final chunk =
          missing.sublist(i, (i + chunkSize).clamp(0, missing.length));
      final placeholders = List.filled(chunk.length, '?').join(',');
      final rows = await db.rawQuery('''
        SELECT s.term, t.translation
        FROM terms s JOIN tags t ON t.id = s.tag_id
        WHERE s.term IN ($placeholders) AND t.translation <> ''
        ORDER BY s.kind ASC, t.post_count DESC
      ''', chunk);
      for (final row in rows) {
        final term = row['term'] as String?;
        final translation = row['translation'] as String?;
        if (term == null || translation == null) continue;
        final compact = compactTagTranslation(translation);
        if (compact.isNotEmpty) {
          result.putIfAbsent(term, () => compact);
        }
      }
    }

    return result;
  }

  /// Exact Chinese -> English canonical tag lookup using the `zh_grams` index.
  /// Only accepts full token matches (never substring hits).
  Future<Map<String, String>> lookupExactChineseToEnglish(
    Iterable<String> chineseQueries, {
    bool artistOnly = false,
  }) async {
    final cjk = RegExp(r'[\u3400-\u9fff]');
    final splitParts = RegExp(r'\s*[,，;；/、]\s*');
    final whitespace = RegExp(r'\s+');

    final queries = <String>[];
    final seen = <String>{};
    for (final raw in chineseQueries) {
      final q = raw.replaceAll(whitespace, ' ').trim();
      if (q.isEmpty || !cjk.hasMatch(q)) continue;
      if (seen.add(q)) queries.add(q);
    }
    if (queries.isEmpty) return const {};

    final db = await open();
    final categoryFilter =
        artistOnly ? 'AND t.category IN (1,8)' : 'AND t.category NOT IN (1,8)';
    final result = <String, String>{};

    for (var i = 0; i < queries.length; i++) {
      final q = queries[i];
      final gram = q.length > 1 ? q.substring(0, 2) : q;
      final rows = await db.rawQuery('''
        SELECT t.name, t.translation
        FROM zh_grams g JOIN tags t ON t.id = g.tag_id
        WHERE g.gram = ? $categoryFilter AND instr(t.translation, ?) > 0
        ORDER BY CASE WHEN t.translation = ? THEN 0 ELSE 1 END,
          t.post_count DESC, t.name
        LIMIT 120
      ''', [gram, q, q]);

      for (final row in rows) {
        final name = row['name'] as String?;
        final translation = (row['translation'] as String?)?.trim() ?? '';
        if (name == null || name.isEmpty || translation.isEmpty) continue;
        final exact = translation == q ||
            translation
                .split(splitParts)
                .any((part) => part.trim() == q);
        if (!exact) continue;
        result[q] = name.replaceAll('_', ' ');
        break;
      }
    }

    return result;
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }
}

// Both decompression and hashing stay off the Flutter UI isolate.
Future<void> _unpackCatalog(Map<String, Object> args) async {
  final compressed = args['bytes'] as Uint8List;
  if (sha256.convert(compressed).toString() != args['compressedHash']) {
    throw const FormatException('Tag archive checksum mismatch');
  }
  final target = args['target'] as String;
  final temp = File('$target.installing');
  final backup = File('$target.previous');
  try {
    await gzip.decoder
        .bind(Stream<List<int>>.value(compressed))
        .pipe(temp.openWrite());
    if ((await sha256.bind(temp.openRead()).first).toString() != args['hash']) {
      throw const FormatException('Tag catalog checksum mismatch');
    }
    if (await backup.exists()) await backup.delete();
    if (await File(target).exists()) await File(target).rename(backup.path);
    try {
      await temp.rename(target);
    } catch (_) {
      if (await backup.exists()) await backup.rename(target);
      rethrow;
    }
    if (await backup.exists()) await backup.delete();
  } finally {
    if (temp.existsSync()) temp.deleteSync();
  }
}

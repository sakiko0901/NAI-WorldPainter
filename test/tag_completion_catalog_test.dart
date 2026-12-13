import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:nai_huishi/data/datasources/local/tag_completion_catalog.dart';

void main() {
  late Directory temp;
  late TagCompletionCatalog catalog;
  late Database db;
  late Map<String, dynamic> manifest;
  setUpAll(() async {
    sqfliteFfiInit();
    temp = await Directory.systemTemp.createTemp('completion_test_');
    final data = gzip.decode(
        await File('assets/tag_completion/catalog.db.gz').readAsBytes());
    manifest = jsonDecode(
            await File('assets/tag_completion/manifest.json').readAsString())
        as Map<String, dynamic>;
    expect(sha256.convert(data).toString(), manifest['sha256']);
    final file = await File('${temp.path}/catalog.db').writeAsBytes(data);
    db = await databaseFactoryFfi.openDatabase(file.path,
        options: OpenDatabaseOptions(readOnly: true));
    catalog = TagCompletionCatalog(database: db);
  });
  tearDownAll(() async {
    await catalog.close();
    await temp.delete(recursive: true);
  });

  test('complete bundled catalog has all records and working indexes',
      () async {
    expect((await db.rawQuery('SELECT COUNT(*) n FROM tags')).single['n'],
        manifest['tags']);
    expect(
        (await db.rawQuery('SELECT COUNT(*) n FROM terms WHERE kind=1'))
            .single['n'],
        manifest['aliases']);
    expect(
        (await db.rawQuery("SELECT COUNT(*) n FROM tags WHERE translation<>''"))
            .single['n'],
        manifest['translations']);
    expect((await db.rawQuery('PRAGMA integrity_check')).single.values.single,
        'ok');
    expect(
        (await db.rawQuery(
                "EXPLAIN QUERY PLAN SELECT * FROM terms WHERE term>='blue' AND term<'bluez'"))
            .any((r) => r['detail'].toString().contains('SEARCH')),
        true);
  });
  test('English, Chinese, aliases, punctuation and artist filter', () async {
    expect((await catalog.search('blue hair')).first.tag, 'blue_hair');
    expect((await catalog.search('蓝发')).any((t) => t.tag == 'blue_hair'), true);
    final alias = (await db.rawQuery(
            'SELECT s.term,t.name FROM terms s JOIN tags t ON t.id=s.tag_id WHERE s.kind=1 ORDER BY t.post_count DESC LIMIT 1'))
        .single;
    expect(
        (await catalog.search(alias['term'] as String))
            .any((t) => t.tag == alias['name']),
        true);
    expect((await catalog.search(':3')).any((t) => t.tag == ':3'), true);
    final artists = await catalog.search('a', artistOnly: true);
    expect(artists, isNotEmpty);
    expect(artists.every((t) => t.category == 1 || t.category == 8), true);
    expect(await catalog.search("' OR 1=1 --"), isEmpty);
  });
  test('queries stay bounded and can find low popularity records', () async {
    final rare = (await db
            .rawQuery('SELECT name FROM tags ORDER BY post_count,name LIMIT 1'))
        .single['name'] as String;
    expect((await catalog.search(rare)).first.tag, rare);
    final watch = Stopwatch()..start();
    for (final query in [
      'bl',
      'hair',
      '蓝',
      '长发',
      'hatsune miku',
      'white shirt'
    ]) {
      expect((await catalog.search(query)).length, lessThanOrEqualTo(48));
    }
    // A generous ceiling catches accidental full catalog loading/quadratic scans.
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
  });
  test('finds recent character tags and distinguishes 绯英 from 翡翠', () async {
    for (final tag in [
      'dan_heng_(express_travel)_(honkai:_star_rail)',
      'shunling_(blue_archive)',
    ]) {
      final matches = await catalog.searchFuzzy(tag);
      expect(matches.first.tag.tag, tag);
      expect(matches.first.kind, 'exact');
    }
    const evanescia = 'evanescia_(honkai:_star_rail)';
    final scarlet = await catalog.searchFuzzy('绯英');
    expect(scarlet.any((match) => match.tag.tag == evanescia), isTrue);
    final jade = await catalog.searchFuzzy('翡翠');
    expect(jade.any((match) => match.tag.tag == evanescia), isFalse);
    expect(jade.any((match) => match.tag.tag == 'jade_(honkai:_star_rail)'),
        isTrue);
  });
  test('assistant fuzzy lookup recovers typos and returns only catalog tags',
      () async {
    final watch = Stopwatch()..start();
    for (final query in [
      'BLUE HAIR',
      'bule hair',
      'blue hari',
      'lue hair',
      'bluw hair',
      'hair blue'
    ]) {
      final result = await catalog.searchFuzzy(query);
      expect(result, isNotEmpty, reason: query);
      expect(result.any((m) => m.tag.tag == 'blue_hair'), isTrue,
          reason: query);
      expect(result.length, lessThanOrEqualTo(15));
      for (final match in result) {
        expect(
            await db
                .rawQuery('SELECT id FROM tags WHERE name=?', [match.tag.tag]),
            isNotEmpty);
      }
    }
    final alias = (await db.rawQuery('''
      SELECT s.term,t.name FROM terms s JOIN tags t ON t.id=s.tag_id
      WHERE s.kind=1 AND t.category IN (0,1,3,4,5) AND length(s.term)<=64
      AND NOT EXISTS(SELECT 1 FROM tags a WHERE a.name=s.term)
      ORDER BY t.post_count DESC LIMIT 1
    ''')).single;
    final aliasMatches = await catalog.searchFuzzy(alias['term'] as String);
    expect(aliasMatches.first.tag.tag, alias['name']);
    expect(aliasMatches.first.kind, 'alias');
    expect(
        (await catalog.searchFuzzy('xahida'))
            .any((m) => m.tag.tag.startsWith('nahida')),
        isTrue);
    expect((await catalog.searchFuzzy('blue hair')).first.kind, 'exact');
    expect((await catalog.searchFuzzy('bule hair')).first.kind, 'fuzzy');
    expect(
        (await catalog.searchFuzzy('蓝发')).any((m) => m.tag.tag == 'blue_hair'),
        isTrue);
    expect(await catalog.searchFuzzy('zzzzzzzzzzzzzzzz'), isEmpty);
    expect(await catalog.searchFuzzy("' OR 1=1 --"), isEmpty);
    // Bounded indexed queries on the shipped database.
    expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
    print('Fuzzy catalog batch: ${watch.elapsedMilliseconds} ms');
  });

  test('batch exact translation lookup resolves canonical tags and aliases',
      () async {
    final alias = (await db.rawQuery('''
      SELECT s.term, t.translation FROM terms s JOIN tags t ON t.id = s.tag_id
      WHERE s.kind = 1 AND t.translation <> ''
      ORDER BY t.post_count DESC LIMIT 1
    ''')).single;

    final hits = await catalog.lookupExactTranslations([
      'blue hair',
      '1girl',
      alias['term'] as String,
      'nonexistent_tag_xyz_12345',
    ]);

    expect(hits['blue_hair'], isNotEmpty);
    expect(hits['1girl'], isNotEmpty);
    expect(hits[alias['term'] as String], isNotEmpty);
    expect(hits.containsKey('nonexistent_tag_xyz_12345'), isFalse);
  });

  test('exact Chinese-to-English lookup avoids substring false positives',
      () async {
    final hits = await catalog.lookupExactChineseToEnglish([
      '蓝发',
      '全身',
      '白丝',
      '黑长直',
      '夕阳',
    ]);

    expect(hits['蓝发'], 'blue hair');
    expect(hits['全身'], 'full body');
    expect(hits['白丝'], 'white pantyhose');
    expect(hits.containsKey('黑长直'), isFalse);
    expect(hits.containsKey('夕阳'), isFalse);
  });
}

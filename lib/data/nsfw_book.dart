import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart' show rootBundle;

class NsfwBookEntry {
  final int id;
  final String title;
  final String source;
  final List<String> keywords;
  final String content;

  NsfwBookEntry({
    required this.id,
    required this.title,
    required this.source,
    required this.keywords,
    required this.content,
  });

  factory NsfwBookEntry.fromJson(Map<String, dynamic> json) {
    return NsfwBookEntry(
      id: json['id'] as int,
      title: json['title'] as String,
      source: json['source'] as String,
      keywords: (json['keywords'] as List<dynamic>).cast<String>(),
      content: json['content'] as String,
    );
  }
}

// Build the index together with the JSON objects in the worker isolate.
// The old matcher tested every keyword against every outgoing message.
class _BookIndex {
  static final _english = RegExp(r'^[a-z][a-z0-9_]+$');
  static final _token = RegExp(r'[a-z0-9_]+');
  final _words = <String, List<int>>{};
  final _substrings = <int, Map<String, List<int>>>{};
  final _entries = <int, List<NsfwBookEntry>>{};
  int count = 0;

  _BookIndex(String json) {
    final data = jsonDecode(json) as Map<String, dynamic>;
    for (final raw in data['entries'] as List<dynamic>) {
      final entry = NsfwBookEntry.fromJson(raw as Map<String, dynamic>);
      (_entries[entry.id] ??= []).add(entry);
      count++;
      for (final keyword in entry.keywords) {
        final key = keyword.toLowerCase();
        final bucket = _english.hasMatch(key)
            ? _words
            : (_substrings[key.isEmpty ? -1 : key.codeUnitAt(0)] ??= {});
        (bucket[key] ??= []).add(entry.id);
      }
    }
  }

  Iterable<NsfwBookEntry> matching(String input) {
    final hits = <int>{};
    for (final token in _token.allMatches(input)) {
      final ids = _words[token[0]];
      if (ids != null) hits.addAll(ids);
    }
    // Non-word keywords retain substring semantics, including single letters.
    for (final unit in {-1, ...input.codeUnits}) {
      final bucket = _substrings[unit];
      if (bucket == null) continue;
      for (final pair in bucket.entries) {
        if (input.contains(pair.key)) hits.addAll(pair.value);
      }
    }
    return (hits.toList()..sort()).expand((id) => _entries[id]!);
  }
}

_BookIndex _decodeBook(Uint8List bytes) => _BookIndex(utf8.decode(bytes));

Future<_BookIndex> _readBook(String path) async =>
    _decodeBook(await File(path).readAsBytes());

class NsfwBook {
  /// 默认打包进 APK 的知识库 asset 路径。
  static const String defaultAssetPath = 'lib/assets/nsfw_knowledge.json';

  _BookIndex? _index;
  int _revision = 0;
  String? _lastPath;

  bool get isLoaded => _index != null;
  int get entryCount => _index?.count ?? 0;
  String? get lastPath => _lastPath;

  /// 从 APK 内打包的 asset 加载默认知识库。
  Future<bool> loadFromAsset({String assetPath = defaultAssetPath}) =>
      _load('asset:$assetPath', () async {
        final data = await rootBundle.load(assetPath);
        return compute(_decodeBook, Uint8List.sublistView(data));
      });

  /// 从外部文件路径加载知识库 JSON（覆盖 asset 默认知识库）。
  Future<bool> load(String filePath) =>
      _load(filePath, () => compute(_readBook, filePath));

  Future<bool> _load(String path, Future<_BookIndex> Function() read) async {
    final revision = ++_revision;
    try {
      final index = await read();
      if (revision != _revision) return false;
      _index = index;
      _lastPath = path;
      return true;
    } catch (_) {
      if (revision == _revision) unload();
      return false;
    }
  }

  /// 从 JSON 字符串加载（测试/动态构建用）。
  void loadFromString(String jsonStr) {
    _index = _BookIndex(jsonStr);
    _revision++;
    _lastPath = null;
  }

  /// 清除当前加载的知识库。
  void unload() {
    _revision++;
    _index = null;
    _lastPath = null;
  }

  /// 对用户输入做关键词匹配，返回命中的知识条目。
  ///
  /// 匹配规则：将用户输入转小写，检查 entry.keywords 中是否有任意词出现在输入中。
  /// 英文关键词要求作为独立词元匹配（前后边界非字母数字），中文关键词做子串匹配。
  ///
  /// [maxResults] 限制返回条数；[maxTotalLength] 限制所有返回内容的总字符数。
  List<NsfwBookEntry> match(
    String userInput, {
    int maxResults = 5,
    int maxTotalLength = 2000,
  }) {
    final index = _index;
    if (index == null || userInput.trim().isEmpty) return [];
    final matched = index.matching(userInput.toLowerCase());

    // 限制条数和总字符
    final result = <NsfwBookEntry>[];
    int totalLen = 0;
    for (final e in matched) {
      if (result.length >= maxResults) break;
      final addedLen = e.content.length;
      if (totalLen + addedLen > maxTotalLength) {
        // 这条放不下时尝试截断内容
        final allowed = maxTotalLength - totalLen;
        if (allowed > 200) {
          result.add(NsfwBookEntry(
            id: e.id,
            title: e.title,
            source: e.source,
            keywords: e.keywords,
            content: e.content.substring(0, allowed),
          ));
        }
        break;
      }
      result.add(e);
      totalLen += addedLen;
    }

    return result;
  }
}

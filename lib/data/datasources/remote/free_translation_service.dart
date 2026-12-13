import 'dart:convert';

import 'package:dio/dio.dart';

/// Free online batch translation client (Route B) supporting both
/// `en -> zh-CN` (for interlinear display) and `zh-CN -> en` (for prompt writing).
///
/// Uses an independent [Dio] instance so global LLM headers/baseUrl are never
/// altered. Primary endpoint uses multi-`q` JSON array batching (`clients5`),
/// with automatic fallback to `translate.googleapis.com` (`gtx`) and bisection
/// if newline alignment drifts.
class FreeTranslationService {
  FreeTranslationService({Dio? dio}) : _dio = dio ?? _createDefaultDio();

  static const int maxBatchItems = 16;
  static const int maxBatchChars = 1600;

  static final _whitespacePattern = RegExp(r'\s+');
  static final _cjkPattern = RegExp(r'[\u3400-\u9fff]');

  final Dio _dio;

  static String _clients5Url(String sourceLang, String targetLang) =>
      'https://clients5.google.com/translate_a/t?client=dict-chrome-ex&sl=$sourceLang&tl=$targetLang';

  static String _gtxUrl(String sourceLang, String targetLang) =>
      'https://translate.googleapis.com/translate_a/single?client=gtx&sl=$sourceLang&tl=$targetLang&dt=t';

  static Dio _createDefaultDio() => Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 10),
          headers: const {
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
                    '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
          },
        ),
      );

  /// Translates [texts] from English to Simplified Chinese.
  /// Returns a map keyed by lowercase normalized query string.
  Future<Map<String, String>> translateBatch(
    List<String> texts, {
    CancelToken? cancelToken,
  }) async {
    final raw = await _translateBatchDirected(
      texts,
      sourceLang: 'en',
      targetLang: 'zh-CN',
      lowercaseKeys: true,
      cancelToken: cancelToken,
    );
    final results = <String, String>{};
    for (final entry in raw.entries) {
      final clean = entry.value.trim();
      if (clean.isEmpty) continue;
      if (!_cjkPattern.hasMatch(clean) && clean.toLowerCase() == entry.key) {
        continue;
      }
      results[entry.key] = clean;
    }
    return results;
  }

  /// Translates [texts] from Simplified Chinese to English.
  /// Returns a map keyed by normalized trimmed source Chinese string.
  Future<Map<String, String>> translateChineseToEnglishBatch(
    List<String> texts, {
    CancelToken? cancelToken,
  }) async {
    final raw = await _translateBatchDirected(
      texts,
      sourceLang: 'zh-CN',
      targetLang: 'en',
      lowercaseKeys: false,
      cancelToken: cancelToken,
    );
    final results = <String, String>{};
    for (final entry in raw.entries) {
      var clean = entry.value.replaceAll(_whitespacePattern, ' ').trim();
      if (clean.isEmpty || _cjkPattern.hasMatch(clean)) continue;
      if (!entry.key.endsWith('.') &&
          !entry.key.endsWith('。') &&
          clean.endsWith('.') &&
          !clean.endsWith('..')) {
        clean = clean.substring(0, clean.length - 1).trimRight();
      }
      if (clean.isNotEmpty) {
        results[entry.key] = clean;
      }
    }
    return results;
  }

  Future<Map<String, String>> _translateBatchDirected(
    List<String> texts, {
    required String sourceLang,
    required String targetLang,
    required bool lowercaseKeys,
    CancelToken? cancelToken,
  }) async {
    final normalizedItems = <String>[];
    final seen = <String>{};
    for (final raw in texts) {
      final clean = raw.replaceAll(_whitespacePattern, ' ').trim();
      if (clean.isEmpty) continue;
      final dedupKey = lowercaseKeys ? clean.toLowerCase() : clean;
      if (seen.add(dedupKey)) {
        normalizedItems.add(clean);
      }
    }
    if (normalizedItems.isEmpty) return const {};

    final results = <String, String>{};
    final chunks = _buildChunks(normalizedItems);

    for (final chunk in chunks) {
      if (cancelToken?.isCancelled ?? false) {
        throw DioException.requestCancelled(
          requestOptions:
              RequestOptions(path: _clients5Url(sourceLang, targetLang)),
          reason: 'cancelled',
        );
      }
      final translated = await _translateChunk(
        chunk,
        sourceLang: sourceLang,
        targetLang: targetLang,
        lowercaseKeys: lowercaseKeys,
        cancelToken: cancelToken,
      );
      results.addAll(translated);
    }

    return results;
  }

  List<List<String>> _buildChunks(List<String> items) {
    final chunks = <List<String>>[];
    var current = <String>[];
    var chars = 0;

    for (final item in items) {
      if (current.isNotEmpty &&
          (current.length >= maxBatchItems ||
              chars + item.length > maxBatchChars)) {
        chunks.add(current);
        current = <String>[];
        chars = 0;
      }
      current.add(item);
      chars += item.length;
    }
    if (current.isNotEmpty) {
      chunks.add(current);
    }
    return chunks;
  }

  Future<Map<String, String>> _translateChunk(
    List<String> chunk, {
    required String sourceLang,
    required String targetLang,
    required bool lowercaseKeys,
    CancelToken? cancelToken,
  }) async {
    try {
      final primary = await _queryClients5(
        chunk,
        sourceLang: sourceLang,
        targetLang: targetLang,
        lowercaseKeys: lowercaseKeys,
        cancelToken: cancelToken,
      );
      if (primary != null) return primary;
    } on DioException catch (e) {
      if (_isCancelled(e, cancelToken)) rethrow;
    } catch (_) {
      // Fall back to gtx below.
    }

    try {
      return await _queryGtxWithBisection(
        chunk,
        sourceLang: sourceLang,
        targetLang: targetLang,
        lowercaseKeys: lowercaseKeys,
        cancelToken: cancelToken,
      );
    } on DioException catch (e) {
      if (_isCancelled(e, cancelToken)) rethrow;
      return const {};
    } catch (_) {
      return const {};
    }
  }

  Future<Map<String, String>?> _queryClients5(
    List<String> chunk, {
    required String sourceLang,
    required String targetLang,
    required bool lowercaseKeys,
    CancelToken? cancelToken,
  }) async {
    final body = chunk
        .map((item) => 'q=${Uri.encodeQueryComponent(item)}')
        .join('&');
    final response = await _dio.post<dynamic>(
      _clients5Url(sourceLang, targetLang),
      data: body,
      options: Options(
        contentType: Headers.formUrlEncodedContentType,
        responseType: ResponseType.json,
      ),
      cancelToken: cancelToken,
    );

    dynamic payload = response.data;
    if (payload is String) {
      payload = jsonDecode(payload);
    }
    if (payload is! List || payload.length != chunk.length) {
      return null;
    }

    final mapped = <String, String>{};
    for (var i = 0; i < chunk.length; i++) {
      final value = _extractClients5Item(payload[i]);
      if (value == null) return null;
      final key = lowercaseKeys ? chunk[i].toLowerCase() : chunk[i];
      mapped[key] = value;
    }
    return mapped;
  }

  String? _extractClients5Item(dynamic entry) {
    if (entry is String) return entry;
    if (entry is List && entry.isNotEmpty && entry.first is String) {
      return entry.first as String;
    }
    return null;
  }

  Future<Map<String, String>> _queryGtxWithBisection(
    List<String> chunk, {
    required String sourceLang,
    required String targetLang,
    required bool lowercaseKeys,
    CancelToken? cancelToken,
  }) async {
    final body = 'q=${Uri.encodeQueryComponent(chunk.join('\n'))}';
    final response = await _dio.post<dynamic>(
      _gtxUrl(sourceLang, targetLang),
      data: body,
      options: Options(
        contentType: Headers.formUrlEncodedContentType,
        responseType: ResponseType.json,
      ),
      cancelToken: cancelToken,
    );

    dynamic payload = response.data;
    if (payload is String) {
      payload = jsonDecode(payload);
    }
    if (payload is! List || payload.isEmpty || payload[0] is! List) {
      return const {};
    }

    final buffer = StringBuffer();
    for (final part in payload[0] as List) {
      if (part is List && part.isNotEmpty && part[0] is String) {
        buffer.write(part[0] as String);
      }
    }
    final joined = buffer.toString();
    if (joined.trim().isEmpty) return const {};

    if (chunk.length == 1) {
      final key = lowercaseKeys ? chunk.single.toLowerCase() : chunk.single;
      return {key: joined.trim()};
    }

    final lines = joined.split(RegExp(r'\r?\n'));
    if (lines.length == chunk.length + 1 && lines.last.trim().isEmpty) {
      lines.removeLast();
    }

    if (lines.length == chunk.length) {
      return {
        for (var i = 0; i < chunk.length; i++)
          (lowercaseKeys ? chunk[i].toLowerCase() : chunk[i]): lines[i].trim(),
      };
    }

    final mid = chunk.length ~/ 2;
    final left = await _queryGtxWithBisection(
      chunk.sublist(0, mid),
      sourceLang: sourceLang,
      targetLang: targetLang,
      lowercaseKeys: lowercaseKeys,
      cancelToken: cancelToken,
    );
    final right = await _queryGtxWithBisection(
      chunk.sublist(mid),
      sourceLang: sourceLang,
      targetLang: targetLang,
      lowercaseKeys: lowercaseKeys,
      cancelToken: cancelToken,
    );
    return {...left, ...right};
  }

  bool _isCancelled(DioException error, CancelToken? cancelToken) =>
      error.type == DioExceptionType.cancel ||
      (cancelToken?.isCancelled ?? false);
}

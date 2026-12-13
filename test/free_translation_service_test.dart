import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nai_huishi/data/datasources/remote/free_translation_service.dart';

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(Object data, [int statusCode = 200]) =>
    ResponseBody.fromString(
      jsonEncode(data),
      statusCode,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );

void main() {
  test('primary clients5 endpoint translates batch and deduplicates queries',
      () async {
    final adapter = _MockAdapter((options) async {
      expect(options.uri.host, 'clients5.google.com');
      expect(
        options.data,
        'q=grid+layout&q=pastel+aqua',
      );
      return _jsonResponse(['网格布局', '浅薄荷绿']);
    });
    final dio = Dio()..httpClientAdapter = adapter;
    final service = FreeTranslationService(dio: dio);

    final result = await service.translateBatch([
      'grid layout',
      'GRID   layout',
      'pastel aqua',
      '',
    ]);

    expect(adapter.requests, hasLength(1));
    expect(result, {
      'grid layout': '网格布局',
      'pastel aqua': '浅薄荷绿',
    });
  });

  test('falls back to gtx and bisects on newline count mismatch', () async {
    final adapter = _MockAdapter((options) async {
      if (options.uri.host == 'clients5.google.com') {
        return _jsonResponse({'error': 'unexpected'}, 500);
      }
      final body = options.data as String;
      final q = Uri.decodeQueryComponent(body.substring(2));
      final items = q.split('\n');
      if (items.length == 2) {
        // Simulate gtx merging or splitting lines unpredictably.
        return _jsonResponse([
          [
            ['第一行\n第二行\n多余行', q]
          ]
        ]);
      }
      final label = items.single == 'alpha' ? '阿尔法' : '贝塔';
      return _jsonResponse([
        [
          [label, items.single]
        ]
      ]);
    });
    final dio = Dio()..httpClientAdapter = adapter;
    final service = FreeTranslationService(dio: dio);

    final result = await service.translateBatch(['alpha', 'beta']);

    expect(result, {'alpha': '阿尔法', 'beta': '贝塔'});
    expect(adapter.requests.where((r) => r.uri.host == 'translate.googleapis.com').length, 3);
  });

  test('chunks batches over maxBatchItems and filters unchanged English output',
      () async {
    final adapter = _MockAdapter((options) async {
      final body = options.data as String;
      final items = body
          .split('&')
          .map((part) => Uri.decodeQueryComponent(part.substring(2)))
          .toList();
      final replies = [
        for (final item in items)
          item == 'item 0' ? 'ITEM 0' : '译文:$item',
      ];
      return _jsonResponse(replies);
    });
    final dio = Dio()..httpClientAdapter = adapter;
    final service = FreeTranslationService(dio: dio);

    final inputs = List.generate(18, (i) => 'item $i');
    final result = await service.translateBatch(inputs);

    expect(adapter.requests, hasLength(2));
    expect(result.containsKey('item 0'), isFalse);
    expect(result['item 1'], '译文:item 1');
    expect(result.length, 17);
  });

  test('propagates cancellation and returns partial results on error', () async {
    final dio = Dio()
      ..httpClientAdapter = _MockAdapter((options) async {
        throw DioException.connectionTimeout(
          timeout: const Duration(seconds: 8),
          requestOptions: options,
        );
      });
    final service = FreeTranslationService(dio: dio);
    expect(await service.translateBatch(['hello world']), isEmpty);

    final cancelToken = CancelToken()..cancel('user edited');
    await expectLater(
      () => service.translateBatch(['hello world'], cancelToken: cancelToken),
      throwsA(isA<DioException>()),
    );
  });

  test('translates Chinese to English via clients5 and gtx fallback', () async {
    final adapter = _MockAdapter((options) async {
      if (options.uri.host == 'clients5.google.com') {
        expect(options.uri.queryParameters['sl'], 'zh-CN');
        expect(options.uri.queryParameters['tl'], 'en');
        return _jsonResponse({'error': 'fallback'}, 503);
      }
      expect(options.uri.host, 'translate.googleapis.com');
      expect(options.uri.queryParameters['sl'], 'zh-CN');
      expect(options.uri.queryParameters['tl'], 'en');
      return _jsonResponse([
        [
          ['Standing on the beach.\n仍含中文', '站在海边\n未知词']
        ]
      ]);
    });
    final service = FreeTranslationService(
      dio: Dio()..httpClientAdapter = adapter,
    );

    final result = await service.translateChineseToEnglishBatch([
      '站在海边',
      '未知词',
    ]);

    expect(result, {'站在海边': 'Standing on the beach'});
  });
}

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nai_huishi/core/services/prompt_inline_translation_service.dart';
import 'package:nai_huishi/core/utils/prompt_translation_segments.dart';
import 'package:nai_huishi/core/utils/prompt_zh_to_en_edit.dart';
import 'package:nai_huishi/data/datasources/local/tag_completion_catalog.dart';
import 'package:nai_huishi/data/datasources/remote/free_translation_service.dart';

class _FakeCatalog extends TagCompletionCatalog {
  final List<List<String>> calls = [];
  Map<String, String> entries = {};

  @override
  Future<Map<String, String>> lookupExactTranslations(
      Iterable<String> rawKeys) async {
    final list = rawKeys.toList();
    calls.add(list);
    return {
      for (final k in list)
        if (entries.containsKey(k)) k: entries[k]!,
    };
  }
}

class _FakeRemoteAdapter implements HttpClientAdapter {
  _FakeRemoteAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions) handler;
  int callCount = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    callCount++;
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('inline_trans_svc_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('combines Tier 1 catalog, Tier 2 online, persistent disk cache, and clear',
      () async {
    final catalog = _FakeCatalog()..entries = {'1girl': '单人女性'};
    final adapter = _FakeRemoteAdapter((options) async {
      final items = (options.data as String)
          .split('&')
          .map((p) => Uri.decodeQueryComponent(p.substring(2)))
          .toList();
      final replies = [
        for (final item in items)
          item == 'vivid summer sunlight' ? '明亮夏日阳光' : '中文:$item',
      ];
      return ResponseBody.fromString(
        jsonEncode(replies),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json; charset=utf-8'],
        },
      );
    });
    final remote = FreeTranslationService(
      dio: Dio()..httpClientAdapter = adapter,
    );

    final service = PromptInlineTranslationService(
      catalog: catalog,
      remote: remote,
      supportDirectory: () async => tempDir,
      loadPreferences: false,
    );
    addTearDown(service.dispose);

    final segments = parsePromptTranslationSegments(
      '1girl, vivid summer sunlight, artist:wlop',
    );
    final local = await service.resolveLocal(segments);
    expect(local, {'1girl': '单人女性'});

    final combined = await service.resolveOnline(segments);
    expect(combined, {
      '1girl': '单人女性',
      'vivid summer sunlight': '明亮夏日阳光',
    });
    expect(adapter.callCount, 1);
    expect(service.cachedOnlineCount, 1);

    // Re-resolving same segments does not repeat SQLite or HTTP calls.
    await service.resolveLocal(segments);
    await service.resolveOnline(segments);
    expect(catalog.calls, hasLength(1));
    expect(adapter.callCount, 1);

    await service.flushCache();

    // New service instance loads persisted online cache from disk.
    final reloaded = PromptInlineTranslationService(
      catalog: catalog,
      remote: remote,
      supportDirectory: () async => tempDir,
      loadPreferences: false,
    );
    addTearDown(reloaded.dispose);
    await reloaded.initialize();
    expect(reloaded.cachedOnlineCount, 1);
    expect(
      reloaded.snapshotFor(segments),
      {'vivid summer sunlight': '明亮夏日阳光'},
    );

    await reloaded.clearOnlineCache();
    expect(reloaded.cachedOnlineCount, 0);
    expect(reloaded.snapshotFor(segments), isEmpty);
  });

  test('applies failure cooldown so offline retries are throttled', () async {
    var clock = DateTime(2026, 12, 12, 12, 0, 0);
    final catalog = _FakeCatalog();
    final adapter = _FakeRemoteAdapter((options) async {
      throw DioException.connectionError(
        reason: 'offline',
        requestOptions: options,
      );
    });
    final service = PromptInlineTranslationService(
      catalog: catalog,
      remote: FreeTranslationService(dio: Dio()..httpClientAdapter = adapter),
      supportDirectory: () async => tempDir,
      loadPreferences: false,
      now: () => clock,
    );
    addTearDown(service.dispose);

    final segments = parsePromptTranslationSegments('off-white architectural grid');
    await service.resolveOnline(segments);
    // Primary + fallback both attempted before entering cooldown.
    expect(adapter.callCount, 2);

    // Within 15s cooldown -> skipped.
    clock = clock.add(const Duration(seconds: 10));
    await service.resolveOnline(segments);
    expect(adapter.callCount, 2);

    // After cooldown expires -> retried.
    clock = clock.add(const Duration(seconds: 6));
    await service.resolveOnline(segments);
    expect(adapter.callCount, 4);
  });

  test('translates Chinese segments to English and seeds reverse en->zh cache',
      () async {
    final catalog = _FakeCatalog();
    final adapter = _FakeRemoteAdapter((options) async {
      expect(options.uri.queryParameters['sl'], 'zh-CN');
      expect(options.uri.queryParameters['tl'], 'en');
      return ResponseBody.fromString(
        jsonEncode(['standing on the sunny beach']),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json; charset=utf-8'],
        },
      );
    });
    final service = PromptInlineTranslationService(
      catalog: catalog,
      remote: FreeTranslationService(dio: Dio()..httpClientAdapter = adapter),
      supportDirectory: () async => tempDir,
      loadPreferences: false,
    );
    addTearDown(service.dispose);

    await service.toggleAutoZhToEn();
    expect(service.autoZhToEnEnabled, isTrue);

    final zhSegments = parsePromptTranslationSegments('站在阳光明媚的海滩上');
    expect(zhSegments, isEmpty);

    // Use real PromptZhSegment via helper parser.
    final resolved = await service.translateChineseSegmentsToEnglish(
      parseAllChineseSegments('站在阳光明媚的海滩上'),
    );
    expect(resolved, {'站在阳光明媚的海滩上': 'standing on the sunny beach'});

    // Reverse en -> zh cache is immediately populated for interlinear display.
    final enSegments = parsePromptTranslationSegments('standing on the sunny beach');
    expect(
      service.snapshotFor(enSegments),
      {'standing on the sunny beach': '站在阳光明媚的海滩上'},
    );
  });

  test('clamps and persists lineSpacing and emphasisHighlightEnabled', () async {
    SharedPreferences.setMockInitialValues({});
    final catalog = _FakeCatalog();
    final remote = FreeTranslationService(
      dio: Dio()..httpClientAdapter = _FakeRemoteAdapter((_) async => throw UnimplementedError()),
    );
    final service = PromptInlineTranslationService(
      catalog: catalog,
      remote: remote,
      supportDirectory: () async => tempDir,
      persistCache: false,
    );
    addTearDown(service.dispose);
    await service.initialize();

    expect(service.lineSpacing, PromptInlineTranslationService.defaultLineSpacing);
    expect(service.hasPersistedEmphasisHighlight, isFalse);
    expect(service.effectiveLineHeight(inlineActive: false), 1.5);
    expect(service.effectiveLineHeight(inlineActive: true), closeTo(2.45, 0.001));

    await service.update(lineSpacing: 3.5, emphasisHighlightEnabled: true);
    expect(service.lineSpacing, PromptInlineTranslationService.maxLineSpacing);
    expect(service.emphasisHighlightEnabled, isTrue);
    expect(service.hasPersistedEmphasisHighlight, isTrue);

    await service.update(lineSpacing: 0.5);
    expect(service.lineSpacing, PromptInlineTranslationService.minLineSpacing);

    await service.update(lineSpacing: 1.9);
    expect(service.lineSpacing, 1.9);

    final reloaded = PromptInlineTranslationService(
      catalog: catalog,
      remote: remote,
      supportDirectory: () async => tempDir,
      persistCache: false,
    );
    addTearDown(reloaded.dispose);
    await reloaded.initialize();
    expect(reloaded.lineSpacing, 1.9);
    expect(reloaded.emphasisHighlightEnabled, isTrue);
    expect(reloaded.hasPersistedEmphasisHighlight, isTrue);
  });
}

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nai_huishi/core/services/prompt_inline_translation_service.dart';
import 'package:nai_huishi/core/services/prompt_protection_service.dart';
import 'package:nai_huishi/core/services/tag_completion_service.dart';
import 'package:nai_huishi/core/utils/prompt_translation_segments.dart';
import 'package:nai_huishi/data/datasources/local/tag_completion_catalog.dart';
import 'package:nai_huishi/data/datasources/remote/free_translation_service.dart';
import 'package:nai_huishi/domain/entities/tag_completion.dart';
import 'package:nai_huishi/presentation/app_theme.dart';
import 'package:nai_huishi/presentation/pages/studio_settings_page.dart';
import 'package:nai_huishi/presentation/widgets/emphasis_controller.dart';
import 'package:nai_huishi/presentation/widgets/frosted_surface.dart';
import 'package:nai_huishi/presentation/widgets/prompt_editor_field.dart';
import 'package:nai_huishi/presentation/widgets/prompt_inline_translation_overlay.dart';
import 'package:nai_huishi/presentation/widgets/prompt_tag_field.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SilentCompletion extends TagCompletionService {
  @override
  Future<void> initialize() async {}
  @override
  Future<List<TagCompletion>> search(String query,
          {bool artistOnly = false}) async =>
      const [];
}

class _TrackedTranslations extends MapView<String, String> {
  _TrackedTranslations(super.map);

  final reads = <Object?>[];

  @override
  String? operator [](Object? key) {
    reads.add(key);
    return super[key];
  }
}

class _FakeCatalog extends TagCompletionCatalog {
  _FakeCatalog(this.map, {this.zhToEnMap = const {}});
  final Map<String, String> map;
  final Map<String, String> zhToEnMap;

  @override
  Future<Map<String, String>> lookupExactTranslations(
      Iterable<String> rawKeys) async {
    return {
      for (final k in rawKeys)
        if (map.containsKey(k)) k: map[k]!,
    };
  }

  @override
  Future<Map<String, String>> lookupExactChineseToEnglish(
    Iterable<String> chineseQueries, {
    bool artistOnly = false,
  }) async {
    return {
      for (final q in chineseQueries)
        if (zhToEnMap.containsKey(q)) q: zhToEnMap[q]!,
    };
  }
}

class _MapAdapter implements HttpClientAdapter {
  _MapAdapter(this.translations, {this.delay = Duration.zero});
  final Map<String, String> translations;
  final Duration delay;
  int requests = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests++;
    if (delay > Duration.zero) {
      await Future<void>.delayed(delay);
    }
    final items = (options.data as String)
        .split('&')
        .map((part) => Uri.decodeQueryComponent(part.substring(2)))
        .toList();
    final replies = [
      for (final item in items)
        translations[item] ??
            translations[item.toLowerCase()] ??
            '译:$item',
    ];
    return ResponseBody.fromString(
      jsonEncode(replies),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('layoutInlineTranslationLabels handles collisions and multi-line shift',
      () {
    final placements = layoutInlineTranslationLabels(
      candidates: [
        const InlineTranslationCandidate(
          translation: '浅',
          lineBoxes: [Rect.fromLTWH(0, 0, 50, 18)],
          naturalWidth: 16,
        ),
        const InlineTranslationCandidate(
          translation: '珊瑚',
          lineBoxes: [Rect.fromLTWH(56, 0, 60, 18)],
          naturalWidth: 24,
        ),
        const InlineTranslationCandidate(
          translation: '很长的多行自然语言翻译标签内容',
          lineBoxes: [
            Rect.fromLTWH(240, 0, 60, 18),
            Rect.fromLTWH(0, 34, 210, 18),
          ],
          naturalWidth: 160,
        ),
      ],
      viewportWidth: 320,
      viewportHeight: 120,
      subLineHeight: 12,
    );

    expect(placements, hasLength(3));
    expect(placements[0].rowIndex, 0);
    expect(placements[0].maxWidth, closeTo(50, 0.1));
    expect(placements[1].rowIndex, 0);
    // Shifted from cramped line 0 tail (x=240) to line 1 start (x=0).
    expect(placements[2].rowIndex, 1);
    expect(placements[2].x, 0);
    expect(placements[2].maxWidth, closeTo(318, 0.1));
  });

  group('PromptTagField & PromptInlineTranslationService', () {
    late TextEditingController controller;
    late _SilentCompletion completion;
    late Directory tempDir;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      EmphasisController.enabled.value = false;
      await PromptInlineTranslationService.instance.update(
        enabled: false,
        onlineEnabled: true,
        autoZhToEnEnabled: false,
        lineSpacing: PromptInlineTranslationService.defaultLineSpacing,
        emphasisHighlightEnabled: false,
      );
      controller = TextEditingController();
      completion = _SilentCompletion();
      tempDir = await Directory.systemTemp.createTemp('inline_widget_');
    });

    tearDown(() async {
      EmphasisController.enabled.value = false;
      await PromptInlineTranslationService.instance.update(
        enabled: false,
        onlineEnabled: true,
        autoZhToEnEnabled: false,
        lineSpacing: PromptInlineTranslationService.defaultLineSpacing,
        emphasisHighlightEnabled: false,
      );
      controller.dispose();
      completion.dispose();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    testWidgets('scrolling a long prompt only lays out nearby translations',
        (tester) async {
      final tags = List.generate(200, (i) => 'tag$i');
      final translations =
          _TrackedTranslations({for (final tag in tags) tag: '测试'});
      final service = PromptInlineTranslationService(
        loadPreferences: false,
        persistCache: false,
        catalog: _FakeCatalog(translations),
      );
      await service.initialize();
      await service.update(enabled: true, onlineEnabled: false);
      addTearDown(service.dispose);
      controller.text = tags.join('\n');
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: PromptTagField(
            controller: controller,
            service: completion,
            translationService: service,
            minLines: 4,
            maxLines: 4,
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 100));
      final overlay = tester.widget<CustomPaint>(find.byWidgetPredicate((w) =>
          w is CustomPaint && w.painter is PromptInlineTranslationPainter));
      final painter = overlay.painter! as PromptInlineTranslationPainter;
      final state = painter.stateListenable
          as ValueNotifier<PromptInlineTranslationSnapshot>;
      translations.reads.clear();
      state.value = PromptInlineTranslationSnapshot(
        sourceText: controller.text,
        segments: state.value.segments,
        translations: translations,
      );
      await tester.pump();
      expect(translations.reads, contains(tags.first));
      expect(translations.reads.length, lessThan(12));

      final scroll = painter.scrollController;
      for (final fraction in [0.5, 1.0, 0.0]) {
        translations.reads.clear();
        scroll.jumpTo(scroll.position.maxScrollExtent * fraction);
        await tester.pump();
        expect(translations.reads, contains(tags[(199 * fraction).round()]));
        expect(translations.reads.length, lessThan(12));
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
        'toggles overlay without altering controller text and respects IME composing',
        (tester) async {
      final catalog = _FakeCatalog({
        '1girl': '单人女性',
        'blue_hair': '蓝发',
      });
      final adapter = _MapAdapter({
        'vivid summer sunlight': '明亮的夏日阳光',
      });
      final service = PromptInlineTranslationService(
        catalog: catalog,
        remote: FreeTranslationService(dio: Dio()..httpClientAdapter = adapter),
        supportDirectory: () async => tempDir,
        loadPreferences: false,
        persistCache: false,
      );
      await service.initialize();
      addTearDown(service.dispose);

      controller.text = '1girl, blue_hair, vivid summer sunlight';

      await tester.pumpWidget(
        MaterialApp(
          theme: buildNaiHuishiTheme(Brightness.dark),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: PromptTagField(
                controller: controller,
                service: completion,
                translationService: service,
                minLines: 4,
                maxLines: 8,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(adapter.requests, 0);

      // Enable via service -> triggers local + online lookup cleanly.
      await service.toggleEnabled();
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump();

      expect(service.enabled, isTrue);
      expect(adapter.requests, 1);
      expect(controller.text, '1girl, blue_hair, vivid summer sunlight');
      expect(
        service.snapshotFor(parsePromptTranslationSegments(controller.text)),
        {
          '1girl': '单人女性',
          'blue hair': '蓝发',
          'vivid summer sunlight': '明亮的夏日阳光',
        },
      );

      // IME composing should NOT trigger extra network requests until committed.
      await tester.tap(find.byType(TextField));
      controller.value = const TextEditingValue(
        text: '1girl, blue_hair, vivid summer sunlight, lan',
        selection: TextSelection.collapsed(offset: 44),
        composing: TextRange(start: 41, end: 44),
      );
      await tester.pump(const Duration(milliseconds: 900));
      expect(adapter.requests, 1);

      // Programmatic update while unfocused translates automatically.
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      controller.value = const TextEditingValue(
        text: '1girl, coral-pink sunset',
        selection: TextSelection.collapsed(offset: 24),
      );
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump();
      expect(adapter.requests, 2);
      expect(controller.text, '1girl, coral-pink sunset');

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
        'full-screen expanded editor opens clean without footer buttons or popping keyboard',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(393, 852);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      await tester.runAsync(
        () => PromptInlineTranslationService.instance
            .update(enabled: true, onlineEnabled: false),
      );
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildNaiHuishiTheme(Brightness.dark),
          home: Scaffold(
            body: PromptEditorField(
              controller: controller..text = 'blue sky',
              focusNode: focusNode,
              hintText: '',
              onChanged: (_) {},
              textColor: Colors.white,
              editorTitle: '正向提示词',
              onExpandedSubmit: (_) async {},
            ),
          ),
        ),
      );
      await tester.tap(find.byType(TextField));
      await tester.pump();
      expect(focusNode.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);

      await tester.tap(find.byTooltip('放大编辑'));
      await tester.pumpAndSettle();

      expect(focusNode.hasFocus, isFalse);
      expect(find.byType(BottomSheet), findsNothing);
      final page = find.byKey(const ValueKey('expanded-prompt-editor-page'));
      expect(page, findsOneWidget);
      expect(tester.getSize(page), const Size(393, 852));
      expect(tester.testTextInput.isVisible, isFalse);

      expect(find.descendant(of: page, matching: find.text('行间译文')),
          findsNothing);
      expect(find.descendant(of: page, matching: find.text('中译英')),
          findsNothing);
      expect(find.descendant(of: page, matching: find.text('透明背景')),
          findsNothing);
      expect(find.descendant(of: page, matching: find.text('强调高亮')),
          findsNothing);
      expect(find.descendant(of: page, matching: find.byType(TextField)),
          findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
        'auto translates committed Chinese segment without touching earlier text or in-flight edits',
        (tester) async {
      final catalog = _FakeCatalog(
        const {},
        zhToEnMap: const {'蓝发': 'blue hair'},
      );
      final adapter = _MapAdapter(
        const {'海边夕阳': 'beach sunset'},
        delay: const Duration(milliseconds: 120),
      );
      final service = PromptInlineTranslationService(
        catalog: catalog,
        remote: FreeTranslationService(dio: Dio()..httpClientAdapter = adapter),
        supportDirectory: () async => tempDir,
        loadPreferences: false,
        persistCache: false,
      );
      await service.initialize();
      addTearDown(service.dispose);

      controller.text = '1girl, blue eyes, ';
      final changes = <String>[];

      await tester.pumpWidget(
        MaterialApp(
          theme: buildNaiHuishiTheme(Brightness.dark),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: PromptTagField(
                controller: controller,
                service: completion,
                translationService: service,
                minLines: 4,
                maxLines: 8,
                onChanged: changes.add,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      await service.toggleAutoZhToEn();
      await tester.pump();
      expect(service.autoZhToEnEnabled, isTrue);

      // Type Chinese and commit with ASCII comma -> hits local catalog.
      await tester.enterText(find.byType(TextField), '1girl, blue eyes, 蓝发');
      await tester.pump();
      await tester.enterText(find.byType(TextField), '1girl, blue eyes, 蓝发,');
      await tester.pump();

      expect(controller.text, '1girl, blue eyes, blue hair,');
      expect(changes.last, '1girl, blue eyes, blue hair,');

      // Type another Chinese segment with Chinese comma `，`, then immediately
      // keep typing next tag while online translation is still in flight.
      await tester.enterText(
          find.byType(TextField), '1girl, blue eyes, blue hair, 海边夕阳');
      await tester.pump();
      await tester.enterText(
          find.byType(TextField), '1girl, blue eyes, blue hair, 海边夕阳，');
      await tester.pump();
      await tester.enterText(
          find.byType(TextField), '1girl, blue eyes, blue hair, 海边夕阳，smile');
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();

      expect(adapter.requests, 1);
      expect(
        controller.text,
        '1girl, blue eyes, blue hair, beach sunset, smile',
      );
      expect(
        service.snapshotFor(parsePromptTranslationSegments('beach sunset')),
        {'beach sunset': '海边夕阳'},
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('contextual 中→英 pill translates pasted Chinese segments in one tap',
        (tester) async {
      final catalog = _FakeCatalog(
        const {},
        zhToEnMap: const {'蓝发': 'blue hair'},
      );
      final adapter = _MapAdapter(const {'微笑': 'smile'});
      final service = PromptInlineTranslationService(
        catalog: catalog,
        remote: FreeTranslationService(dio: Dio()..httpClientAdapter = adapter),
        supportDirectory: () async => tempDir,
        loadPreferences: false,
        persistCache: false,
      );
      await service.initialize();
      addTearDown(service.dispose);

      controller.text = '1girl, 1.3::蓝发::, 微笑';

      await tester.pumpWidget(
        MaterialApp(
          theme: buildNaiHuishiTheme(Brightness.dark),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: PromptTagField(
                controller: controller,
                service: completion,
                translationService: service,
                minLines: 4,
                maxLines: 8,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('中→英'), findsOneWidget);
      await tester.tap(find.text('中→英'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump();

      expect(adapter.requests, 1);
      expect(controller.text, '1girl, 1.3::blue hair::, smile');
      expect(find.text('中→英'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
        'PromptEditorField footer 中译英 button translates one-tap and respects auto comma toggle',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(393, 852);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      await tester.runAsync(() async {
        final file = File('C:/Windows/Fonts/msyh.ttc');
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          await (FontLoader('Microsoft YaHei')
                ..addFont(Future.value(ByteData.sublistView(bytes))))
              .load();
        }
      });

      final catalog = _FakeCatalog(
        const {'1girl': '单人女性', 'blue hair': '蓝发', 'smile': '微笑'},
        zhToEnMap: const {'蓝发': 'blue hair'},
      );
      final adapter = _MapAdapter(const {'微笑': 'smile'});
      final service = PromptInlineTranslationService(
        catalog: catalog,
        remote: FreeTranslationService(dio: Dio()..httpClientAdapter = adapter),
        supportDirectory: () async => tempDir,
        loadPreferences: false,
        persistCache: false,
      )..enabled = true;
      await service.initialize();
      addTearDown(service.dispose);

      controller.text = '1girl, 蓝发,';
      bool transparentBg = false;
      final capture = GlobalKey();
      final baseTheme = buildNaiHuishiTheme(Brightness.dark);
      final fontAvailable = File('C:/Windows/Fonts/msyh.ttc').existsSync();
      final theme = fontAvailable
          ? baseTheme.copyWith(
              textTheme: baseTheme.textTheme.apply(
                fontFamily: 'Microsoft YaHei',
              ),
              appBarTheme: baseTheme.appBarTheme.copyWith(
                titleTextStyle: baseTheme.appBarTheme.titleTextStyle?.copyWith(
                  fontFamily: 'Microsoft YaHei',
                ),
              ),
            )
          : baseTheme;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) => RepaintBoundary(
            key: capture,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: theme,
              home: Scaffold(
                body: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    FrostedSurface(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text('正向提示词', style: theme.textTheme.titleSmall),
                          const SizedBox(height: 12),
                          PromptEditorField(
                            controller: controller,
                            translationService: service,
                            showFooter: true,
                            transparentBackground: transparentBg,
                            onTransparentBackgroundChanged: (v) =>
                                setState(() => transparentBg = v),
                            hintText: '描述画面、风格与构图',
                            onChanged: (_) {},
                            textColor: theme.colorScheme.onSurface,
                            editorTitle: '正向提示词',
                            onExpandedSubmit: (v) async => controller.text = v,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      Future<void> savePreview(String name) async {
        await tester.runAsync(() async {
          final boundary = capture.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File('build/frontend-preview/$name');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      // Duplicate floating pill is suppressed when PromptFooter owns 中译英.
      expect(find.text('中→英'), findsNothing);
      expect(
        find.byKey(const ValueKey('prompt-footer-transparent-background')),
        findsOneWidget,
      );
      final zhButton = find.byKey(const ValueKey('prompt-footer-zh-to-en'));
      expect(zhButton, findsOneWidget);

      await savePreview('prompt-editor-footer-dark.png');

      // With autoZhToEnEnabled == false, typing ',' does not auto-translate.
      await tester.enterText(find.byType(TextField), '1girl, 蓝发,');
      await tester.pump(const Duration(milliseconds: 50));
      expect(controller.text, '1girl, 蓝发,');

      // Tapping bottom-right 中译英 converts Chinese in one tap.
      await tester.tap(zhButton);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump();
      expect(controller.text, '1girl, blue hair,');

      // Tapping again with no Chinese displays toast feedback.
      await tester.tap(zhButton);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('当前提示词中没有可翻译的中文'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));

      // Enabling 输入“,”自动翻译成英文 activates comma auto-translation.
      await service.update(autoZhToEnEnabled: true);
      await tester.pump();
      await tester.enterText(find.byType(TextField), '1girl, blue hair, 微笑');
      await tester.pump();
      await tester.enterText(find.byType(TextField), '1girl, blue hair, 微笑,');
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump();
      expect(controller.text, '1girl, blue hair, smile,');

      // Open full-screen expanded editor from footer host and save preview.
      await tester.tap(find.byTooltip('放大编辑'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('expanded-prompt-editor-page')),
        findsOneWidget,
      );
      expect(tester.testTextInput.isVisible, isFalse);
      await savePreview('expanded-prompt-editor-dark.png');

      await tester.pumpWidget(const SizedBox());
    });

    for (final brightness in Brightness.values) {
      testWidgets('renders interlinear preview screenshot (${brightness.name})',
          (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(393, 760);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        await tester.runAsync(() async {
          final file = File('C:/Windows/Fonts/msyh.ttc');
          if (await file.exists()) {
            final bytes = await file.readAsBytes();
            await (FontLoader('Microsoft YaHei')
                  ..addFont(Future.value(ByteData.sublistView(bytes))))
                .load();
          }
        });

        final catalog = _FakeCatalog({
          'grid_layout': '网格布局',
          'full_body': '全身',
          'coral-pink': '珊瑚粉',
          'hibiscus': '木槿花',
          'starfish': '海星',
          'water_drop': '水滴',
        });
        final adapter = _MapAdapter({
          'off-white architectural grid': '米白色建筑网格',
          'sleek black ui bars': '流畅黑色UI条',
          'crosshair marks': '十字准星标记',
          'barcode motif': '条形码图案',
          'cute summer graphic accents': '可爱夏季图形点缀',
          'pastel aqua': '浅薄荷绿',
          'and lemon-yellow geometric blocks': '和柠檬黄色几何块',
          'flat vector hibiscus flowers': '扁平矢量木槿花',
          'citrus slice icons': '柑橘切片图标',
          'tiny starfish': '小海星',
          'playful wavy lines': '俏皮波浪线',
          'pastel bubbles': '浅气泡',
          'cute sparkle icons': '可爱闪光图标',
          'white geometric plinth': '白色几何台座',
          'sparkling water droplets': '闪亮的水滴',
          'fashion lookbook framing': '时尚型录构图',
          'bright summer sunlight': '明亮的夏日阳光',
          'golden backlighting': '金色背光',
          'vivid figures popping off flat 2d ui backdrop':
              '平面2D UI背景上的鲜明人物格外突出',
          'an arknights coral coast summer lookbook poster over an off-white grid':
              '明日方舟珊瑚海岸夏日造型海报，灰白色网格背景',
        });

        final service = PromptInlineTranslationService(
          catalog: catalog,
          remote:
              FreeTranslationService(dio: Dio()..httpClientAdapter = adapter),
          supportDirectory: () async => tempDir,
          loadPreferences: false,
          persistCache: false,
        )..enabled = true;
        await service.initialize();
        addTearDown(service.dispose);

        EmphasisController.enabled.value = true;
        controller.text =
            'grid layout, off-white architectural grid, sleek black UI bars, '
            'crosshair marks, barcode motif, 1.45::cute summer graphic accents, '
            'pastel aqua, coral-pink, and lemon-yellow geometric blocks, '
            'flat vector hibiscus flowers, citrus slice icons, tiny starfish, '
            'playful wavy lines, pastel bubbles, cute sparkle icons ::, '
            'white geometric plinth, sparkling water droplets, '
            '1.35::full body, fashion lookbook framing::, '
            '1.35::bright summer sunlight, golden backlighting, '
            'vivid figures popping off flat 2D UI backdrop ::, '
            'An Arknights Coral Coast summer lookbook poster over an off-white grid';

        final capture = GlobalKey();
        final baseTheme = buildNaiHuishiTheme(brightness);
        final fontAvailable = File('C:/Windows/Fonts/msyh.ttc').existsSync();
        final theme = fontAvailable
            ? baseTheme.copyWith(
                textTheme: baseTheme.textTheme.apply(
                  fontFamily: 'Microsoft YaHei',
                ),
              )
            : baseTheme;

        await tester.pumpWidget(
          RepaintBoundary(
            key: capture,
            child: MaterialApp(
              theme: theme,
              home: Scaffold(
                body: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    FrostedSurface(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text('正向提示词', style: theme.textTheme.titleSmall),
                          const SizedBox(height: 12),
                          PromptTagField(
                            controller: controller,
                            service: completion,
                            translationService: service,
                            minLines: 6,
                            maxLines: 16,
                            style: TextStyle(
                              fontFamily:
                                  fontAvailable ? 'Microsoft YaHei' : null,
                              fontSize: 14,
                              color: theme.colorScheme.onSurface,
                            ),
                            decoration: const InputDecoration(
                              fillColor: Colors.transparent,
                              border: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              contentPadding: EdgeInsets.only(right: 48),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        await tester.pump(const Duration(milliseconds: 30));
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pump();
        expect(adapter.requests, 2);
        expect(tester.takeException(), isNull);

        await tester.runAsync(() async {
          final boundary = capture.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 2);
          final bytes =
              await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File(
            'build/frontend-preview/prompt-inline-translation-${brightness.name}.png',
          );
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });

        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets(
        'Android end-of-text caret aligns vertically with text glyphs and respects custom lineSpacing',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(393, 760);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        final catalog = _FakeCatalog({
          '1girl': '单人女性',
          'blue_hair': '蓝发',
        });
        final adapter = _MapAdapter({
          'vivid summer sunlight': '明亮的夏日阳光',
          'meta: golden era': '元：黄金时代',
          'year 2025': '2025年',
          'year 2026': '2026年',
        });
        final service = PromptInlineTranslationService(
          catalog: catalog,
          remote: FreeTranslationService(dio: Dio()..httpClientAdapter = adapter),
          supportDirectory: () async => tempDir,
          loadPreferences: false,
          persistCache: false,
        )..enabled = true;
        await service.initialize();
        addTearDown(service.dispose);

        const text =
            '1girl, blue_hair, vivid summer sunlight, meta: golden era, year 2025, year 2026,';
        controller.text = text;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildNaiHuishiTheme(Brightness.dark),
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: PromptTagField(
                  controller: controller,
                  service: completion,
                  translationService: service,
                  minLines: 4,
                  maxLines: 10,
                  style: const TextStyle(fontSize: 14, color: Colors.white),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 30));
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pump();

        await tester.tap(find.byType(TextField));
        await tester.pump();

        final editable =
            findRenderEditable(tester.renderObject(find.byType(EditableText)))!;
        final midOffset = text.indexOf('year 2026');
        final midCaret =
            editable.getLocalRectForCaret(TextPosition(offset: midOffset));
        final endCaret = editable
            .getLocalRectForCaret(const TextPosition(offset: text.length));
        final lastBox = editable
            .getBoxesForSelection(
              const TextSelection(
                baseOffset: text.length - 1,
                extentOffset: text.length,
              ),
            )
            .last
            .toRect();
        final line0Box = editable
            .getBoxesForSelection(
              const TextSelection(baseOffset: 0, extentOffset: 5),
            )
            .first
            .toRect();

        expect((endCaret.top - midCaret.top).abs(), lessThanOrEqualTo(1.0));
        expect(
          (endCaret.bottom - midCaret.bottom).abs(),
          lessThanOrEqualTo(1.0),
        );
        expect(
          (endCaret.center.dy - lastBox.center.dy).abs(),
          lessThanOrEqualTo(3.0),
        );
        expect(lastBox.height, lessThan(14.0 * 1.75));

        final spanBefore = endCaret.top - line0Box.top;

        await service.update(lineSpacing: 2.1);
        await tester.pump();

        final midCaretAfter =
            editable.getLocalRectForCaret(TextPosition(offset: midOffset));
        final endCaretAfter = editable
            .getLocalRectForCaret(const TextPosition(offset: text.length));
        final lastBoxAfter = editable
            .getBoxesForSelection(
              const TextSelection(
                baseOffset: text.length - 1,
                extentOffset: text.length,
              ),
            )
            .last
            .toRect();
        final line0After = editable
            .getBoxesForSelection(
              const TextSelection(baseOffset: 0, extentOffset: 5),
            )
            .first
            .toRect();

        expect(
          (endCaretAfter.top - midCaretAfter.top).abs(),
          lessThanOrEqualTo(1.0),
        );
        expect(
          (endCaretAfter.center.dy - lastBoxAfter.center.dy).abs(),
          lessThanOrEqualTo(3.0),
        );
        expect(endCaretAfter.top - line0After.top, greaterThan(spanBefore + 8.0));

        await tester.pumpWidget(const SizedBox());
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('renders fixed caret preview screenshot (dark)', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(393, 620);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        await tester.runAsync(() async {
          final file = File('C:/Windows/Fonts/msyh.ttc');
          if (await file.exists()) {
            final bytes = await file.readAsBytes();
            await (FontLoader('Microsoft YaHei')
                  ..addFont(Future.value(ByteData.sublistView(bytes))))
                .load();
          }
        });

        final catalog = _FakeCatalog({
          '1girl': '单人女性',
          'blue_hair': '蓝发',
        });
        final adapter = _MapAdapter({
          '0.8::artist:pottsness::': 'pottsness',
          '1.03::artist:ming zhentan allk::': '明侦探Allk',
          'meta: golden era': '元：黄金时代',
          'year 2025': '2025年',
          'year 2026': '2026年',
        });
        final service = PromptInlineTranslationService(
          catalog: catalog,
          remote: FreeTranslationService(dio: Dio()..httpClientAdapter = adapter),
          supportDirectory: () async => tempDir,
          loadPreferences: false,
          persistCache: false,
        )..enabled = true;
        await service.initialize();
        addTearDown(service.dispose);

        final protection = PromptProtectionService(loadPreferences: false);
        const text =
            '0.8::artist:pottsness::, 1.03::artist:ming zhentan allk::, '
            '1girl, blue_hair, meta: golden era, year 2025, year 2026,';
        controller.value = const TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
        protection.protectSelection(
          'preview_cursor',
          text,
          const TextRange(start: 0, end: 57),
        );
        EmphasisController.enabled.value = true;

        final capture = GlobalKey();
        final baseTheme = buildNaiHuishiTheme(Brightness.dark);
        final fontAvailable = File('C:/Windows/Fonts/msyh.ttc').existsSync();
        final theme = fontAvailable
            ? baseTheme.copyWith(
                textTheme: baseTheme.textTheme.apply(
                  fontFamily: 'Microsoft YaHei',
                ),
              )
            : baseTheme;

        await tester.pumpWidget(
          RepaintBoundary(
            key: capture,
            child: MaterialApp(
              theme: theme,
              home: Scaffold(
                body: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    FrostedSurface(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text('正向提示词', style: theme.textTheme.titleSmall),
                          const SizedBox(height: 12),
                          PromptTagField(
                            controller: controller,
                            autofocus: true,
                            service: completion,
                            translationService: service,
                            protectionScopeKey: 'preview_cursor',
                            protectionService: protection,
                            minLines: 4,
                            maxLines: 10,
                            style: TextStyle(
                              fontFamily:
                                  fontAvailable ? 'Microsoft YaHei' : null,
                              fontSize: 14,
                              color: theme.colorScheme.onSurface,
                            ),
                            decoration: const InputDecoration(
                              fillColor: Colors.transparent,
                              border: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              contentPadding: EdgeInsets.only(right: 48),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        await tester.pump(const Duration(milliseconds: 30));
        await tester.pump(const Duration(milliseconds: 120));
        controller.selection =
            const TextSelection.collapsed(offset: text.length);
        await tester.pump(const Duration(milliseconds: 60));

        await tester.runAsync(() async {
          final boundary = capture.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 2);
          final bytes =
              await image.toByteData(format: ui.ImageByteFormat.png);
          final file =
              File('build/frontend-preview/prompt-cursor-fixed-dark.png');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });

        await tester.pumpWidget(const SizedBox());
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets(
        'StudioSettingsPage edits all prompt controls, fits 320dp, and renders previews',
        (tester) async {
      await tester.runAsync(() async {
        final file = File('C:/Windows/Fonts/msyh.ttc');
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          await (FontLoader('Microsoft YaHei')
                ..addFont(Future.value(ByteData.sublistView(bytes))))
              .load();
        }
      });

      for (final scale in [1.0, 1.5]) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 760);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildNaiHuishiAppearanceTheme(
              AppearanceMode.dark,
              frostedGlassEnabled: true,
            ),
            home: MediaQuery(
              data: MediaQueryData(
                size: const Size(320, 760),
                textScaler: TextScaler.linear(scale),
              ),
              child: StudioSettingsPage(
                appearanceMode: AppearanceMode.dark,
                onAppearanceChanged: (_) {},
                frostedGlassEnabled: true,
                onFrostedGlassChanged: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'scale=$scale');
      }

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(393, 1320);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      AppearanceMode mode = AppearanceMode.dark;
      bool glassEnabled = true;

      final capture = GlobalKey();
      final fontAvailable = File('C:/Windows/Fonts/msyh.ttc').existsSync();

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setHostState) {
            final baseTheme = buildNaiHuishiAppearanceTheme(
              mode,
              frostedGlassEnabled: glassEnabled,
            );
            final theme = fontAvailable
                ? baseTheme.copyWith(
                    textTheme: baseTheme.textTheme.apply(
                      fontFamily: 'Microsoft YaHei',
                    ),
                    appBarTheme: baseTheme.appBarTheme.copyWith(
                      titleTextStyle: baseTheme.appBarTheme.titleTextStyle
                          ?.copyWith(fontFamily: 'Microsoft YaHei'),
                    ),
                  )
                : baseTheme;
            return RepaintBoundary(
              key: capture,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: theme,
                home: StudioSettingsPage(
                  appearanceMode: mode,
                  onAppearanceChanged: (next) => setHostState(() => mode = next),
                  frostedGlassEnabled: glassEnabled,
                  onFrostedGlassChanged: (next) =>
                      setHostState(() => glassEnabled = next),
                ),
              ),
            );
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('settings-emphasis-highlight-switch')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('settings-transparent-background-switch')),
        findsNothing,
      );
      expect(find.text('强调高亮'), findsOneWidget);
      expect(find.text('透明背景'), findsNothing);
      expect(find.text('输入“,”自动翻译成英文'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('settings-inline-translation-switch')),
      );
      await tester.tap(
        find.byKey(const ValueKey('settings-auto-zh-to-en-switch')),
      );
      await tester.tap(
        find.byKey(const ValueKey('settings-emphasis-highlight-switch')),
      );
      await tester.pumpAndSettle();

      expect(PromptInlineTranslationService.instance.enabled, isTrue);
      expect(PromptInlineTranslationService.instance.autoZhToEnEnabled, isTrue);
      expect(EmphasisController.enabled.value, isTrue);
      expect(
        PromptInlineTranslationService.instance.emphasisHighlightEnabled,
        isTrue,
      );

      final sliderFinder =
          find.byKey(const ValueKey('settings-line-spacing-slider'));
      await tester.ensureVisible(sliderFinder);
      final sliderRect = tester.getRect(sliderFinder);
      await tester.tapAt(
        Offset(sliderRect.left + sliderRect.width * 0.75, sliderRect.center.dy),
      );
      await tester.pumpAndSettle();
      expect(
        PromptInlineTranslationService.instance.lineSpacing,
        greaterThan(PromptInlineTranslationService.defaultLineSpacing),
      );
      expect(
        find.byKey(const ValueKey('settings-line-spacing-reset')),
        findsOneWidget,
      );

      Future<void> savePreview(String name) async {
        await tester.runAsync(() async {
          final boundary = capture.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File('build/frontend-preview/$name');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      await savePreview('studio-settings-dark.png');

      await tester.ensureVisible(find.text('咖啡纸'));
      await tester.tap(find.text('咖啡纸'));
      await tester.pumpAndSettle();
      expect(mode, AppearanceMode.coffeePaper);
      await savePreview('studio-settings-coffee.png');

      await tester.ensureVisible(
        find.byKey(const ValueKey('settings-line-spacing-reset')),
      );
      await tester.tap(find.byKey(const ValueKey('settings-line-spacing-reset')));
      await tester.pumpAndSettle();
      expect(
        PromptInlineTranslationService.instance.lineSpacing,
        PromptInlineTranslationService.defaultLineSpacing,
      );
      await tester.pumpWidget(const SizedBox());
    });
  });
}

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nai_huishi/core/services/prompt_inline_translation_service.dart';
import 'package:nai_huishi/core/services/prompt_protection_service.dart';
import 'package:nai_huishi/core/services/tag_completion_service.dart';
import 'package:nai_huishi/core/utils/prompt_protection.dart';
import 'package:nai_huishi/domain/entities/tag_completion.dart';
import 'package:nai_huishi/presentation/app_theme.dart';
import 'package:nai_huishi/presentation/widgets/emphasis_controller.dart';
import 'package:nai_huishi/presentation/widgets/frosted_surface.dart';
import 'package:nai_huishi/presentation/widgets/prompt_inline_translation_overlay.dart';
import 'package:nai_huishi/presentation/widgets/prompt_selection_toolbar.dart';
import 'package:nai_huishi/presentation/widgets/prompt_tag_field.dart';
import 'package:nai_huishi/presentation/zh_cn_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SilentCompletion extends TagCompletionService {
  @override
  Future<void> initialize() async {}
  @override
  Future<List<TagCompletion>> search(String query,
          {bool artistOnly = false}) async =>
      const [];
}

void main() {
  late TextEditingController controller;
  late _SilentCompletion completion;
  late PromptInlineTranslationService inlineService;
  late PromptProtectionService protectionService;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    EmphasisController.enabled.value = false;
    controller = TextEditingController();
    completion = _SilentCompletion();
    inlineService = PromptInlineTranslationService(
      loadPreferences: false,
      persistCache: false,
    );
    await inlineService.initialize();
    protectionService = PromptProtectionService(loadPreferences: false);
    await protectionService.initialize();
  });

  tearDown(() {
    EmphasisController.enabled.value = false;
    controller.dispose();
    completion.dispose();
    inlineService.dispose();
    protectionService.dispose();
  });

  testWidgets(
      'protects selected prefix in bold, retains on Select-All Delete, and unprotects via long-press X',
      (tester) async {
    controller.text =
        'masterpiece, best quality, artist:wlop, 1girl, blue hair, beach';
    final changes = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        theme: buildNaiHuishiTheme(Brightness.dark),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: FrostedSurface(
              padding: const EdgeInsets.all(16),
              child: PromptTagField(
                controller: controller,
                service: completion,
                translationService: inlineService,
                protectionService: protectionService,
                protectionScopeKey: 'test_scope',
                minLines: 4,
                maxLines: 8,
                onChanged: changes.add,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Protect quality + artist prefix via selection context menu.
    await tester.tap(find.byType(TextField));
    await tester.pump();
    controller.selection = const TextSelection(baseOffset: 0, extentOffset: 39);
    await tester.pump();

    final state = tester.state<EditableTextState>(find.byType(EditableText));
    state.showToolbar();
    await tester.pumpAndSettle();

    expect(find.text('提示词保护'), findsOneWidget);
    await tester.tap(find.text('提示词保护'));
    await tester.pump();

    final protectedRanges =
        protectionService.rangesFor('test_scope', controller.text);
    expect(protectedRanges, hasLength(1));
    expect(
      protectedRanges.single.text,
      'masterpiece, best quality, artist:wlop,',
    );
    final protectedSpan = (state.renderEditable.text! as TextSpan)
        .children!.first as TextSpan;
    expect(protectedSpan.style?.fontWeight, FontWeight.w700);
    expect(protectedSpan.style?.color, isNull);
    expect(protectedSpan.style?.backgroundColor, isNull);
    expect(find.byKey(const ValueKey('prompt-protected-remove-button')),
        findsNothing);

    // Select all & delete -> protected prefix stays intact!
    controller.selection =
        TextSelection(baseOffset: 0, extentOffset: controller.text.length);
    await tester.pump();
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();

    expect(controller.text, 'masterpiece, best quality, artist:wlop,');
    expect(changes.last, 'masterpiece, best quality, artist:wlop,');

    // Add more prompt text and long-press inside protected bold region.
    await tester.enterText(
      find.byType(TextField),
      'masterpiece, best quality, artist:wlop, 1girl, sunset',
    );
    await tester.pump();

    final editable = findRenderEditable(
      tester.renderObject(find.byType(EditableText)),
    )!;
    final firstBoxes = editable.getBoxesForSelection(
      const TextSelection(baseOffset: 0, extentOffset: 11),
    );
    final globalHit = editable.localToGlobal(firstBoxes.first.toRect().center);

    final gesture = await tester.startGesture(globalHit);
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await gesture.up();
    await tester.pump();

    expect(
      find.byKey(const ValueKey('prompt-protected-border-box')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('prompt-protected-remove-button')),
      findsOneWidget,
    );

    // Tap top-right X -> cancels protection cleanly.
    await tester.tap(
      find.byKey(const ValueKey('prompt-protected-remove-button')),
    );
    await tester.pump();

    expect(
      find.byKey(const ValueKey('prompt-protected-remove-button')),
      findsNothing,
    );
    expect(protectionService.rangesFor('test_scope', controller.text), isEmpty);

    // Select-All Delete now clears everything cleanly.
    controller.selection =
        TextSelection(baseOffset: 0, extentOffset: controller.text.length);
    await tester.pump();
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    expect(controller.text, isEmpty);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'long-pressing protected range does not focus or pop up keyboard while short tap still does',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);

      const text =
          'masterpiece, best quality, artist:wlop, 1girl, blue hair, beach';
      controller.text = text;
      protectionService.setRanges('no_keyboard_scope', const [
        ProtectedPromptRange(
          start: 0,
          end: 39,
          text: 'masterpiece, best quality, artist:wlop,',
        ),
      ]);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildNaiHuishiTheme(Brightness.dark),
          home: Scaffold(
            body: Column(
              children: [
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('outside-area'),
                ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: FrostedSurface(
                    padding: const EdgeInsets.all(16),
                    child: PromptTagField(
                      controller: controller,
                      focusNode: focusNode,
                      service: completion,
                      translationService: inlineService,
                      protectionService: protectionService,
                      protectionScopeKey: 'no_keyboard_scope',
                      minLines: 4,
                      maxLines: 8,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      expect(focusNode.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);

      final editable = findRenderEditable(
        tester.renderObject(find.byType(EditableText)),
      )!;
      final protectedBoxes = editable.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: 11),
      );
      final protectedHit =
          editable.localToGlobal(protectedBoxes.first.toRect().center);

      // 1. Long-press while unfocused shows only X without keyboard or toolbar.
      final gesture1 = await tester.startGesture(protectedHit);
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      await gesture1.up();
      await tester.pump();

      expect(
        find.byKey(const ValueKey('prompt-protected-border-box')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('prompt-protected-remove-button')),
        findsOneWidget,
      );
      expect(focusNode.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
      expect(find.byType(PromptSelectionToolbar), findsNothing);

      // Tapping outside dismisses X while keeping the field unfocused.
      await tester.tap(find.text('outside-area'));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('prompt-protected-remove-button')),
        findsNothing,
      );
      expect(focusNode.hasFocus, isFalse);

      // 2. Normal short tap focuses and opens soft keyboard.
      final unprotectedBoxes = editable.getBoxesForSelection(
        TextSelection(baseOffset: text.length - 5, extentOffset: text.length),
      );
      await tester.tapAt(
        editable.localToGlobal(unprotectedBoxes.first.toRect().center),
      );
      await tester.pump();
      expect(focusNode.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);

      // 3. Long-pressing inside protected region while already focused hides
      // keyboard/focus and suppresses toolbar.
      final gesture2 = await tester.startGesture(protectedHit);
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      await gesture2.up();
      await tester.pump();

      expect(
        find.byKey(const ValueKey('prompt-protected-remove-button')),
        findsOneWidget,
      );
      expect(focusNode.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
      expect(find.byType(PromptSelectionToolbar), findsNothing);

      // 4. Tapping X removes protection without focusing or opening keyboard.
      await tester.tap(
        find.byKey(const ValueKey('prompt-protected-remove-button')),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('prompt-protected-remove-button')),
        findsNothing,
      );
      expect(
        protectionService.rangesFor('no_keyboard_scope', controller.text),
        isEmpty,
      );
      expect(focusNode.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);

      await tester.pumpWidget(const SizedBox());
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  for (final brightness in Brightness.values) {
    testWidgets(
        'renders bold protected text and long-press X (${brightness.name})',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(393, 460);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      await tester.runAsync(() async {
        await (FontLoader('MaterialIcons')
              ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
            .load();
        final file = File('C:/Windows/Fonts/msyh.ttc');
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          await (FontLoader('Microsoft YaHei')
                ..addFont(Future.value(ByteData.sublistView(bytes))))
              .load();
        }
      });

      const prompt =
          'masterpiece, best quality, amazing quality, artist:wlop, 1girl, blue hair, sunlit beach, looking at viewer';
      controller.text = prompt;
      protectionService.setRanges('preview', const [
        ProtectedPromptRange(
          start: 0,
          end: 56,
          text: 'masterpiece, best quality, amazing quality, artist:wlop,',
        ),
      ]);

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
                        PromptTagField(
                          controller: controller,
                          service: completion,
                          translationService: inlineService,
                          protectionService: protectionService,
                          protectionScopeKey: 'preview',
                          minLines: 6,
                          maxLines: 10,
                          style: TextStyle(
                            fontFamily:
                                fontAvailable ? 'Microsoft YaHei' : null,
                            fontSize: 14,
                            height: 1.5,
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
      await tester.pump();

      final editable = findRenderEditable(
        tester.renderObject(find.byType(EditableText)),
      )!;
      final boxes = editable.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: 11),
      );
      final gesture = await tester.startGesture(
        editable.localToGlobal(boxes.first.toRect().center),
      );
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      await gesture.up();
      await tester.pump();

      expect(
        find.byKey(const ValueKey('prompt-protected-border-box')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('prompt-protected-remove-button')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await tester.runAsync(() async {
        final boundary = capture.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File(
          'build/frontend-preview/prompt-protection-${brightness.name}.png',
        );
        await file.parent.create(recursive: true);
        await file.writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });

      await tester.pumpWidget(const SizedBox());
    });
  }

  test(
      'splitPromptContextMenuButtonItems strips Share/取消保护, localizes labels to Chinese, and enforces primary order',
      () {
    void noop() {}
    final partial = splitPromptContextMenuButtonItems(
      platformItems: [
        ContextMenuButtonItem(onPressed: noop, type: ContextMenuButtonType.cut),
        ContextMenuButtonItem(onPressed: noop, type: ContextMenuButtonType.copy),
        ContextMenuButtonItem(
            onPressed: noop, type: ContextMenuButtonType.paste),
        ContextMenuButtonItem(
            onPressed: noop, type: ContextMenuButtonType.share),
        ContextMenuButtonItem(
            onPressed: noop, type: ContextMenuButtonType.selectAll),
        ContextMenuButtonItem(
            onPressed: noop, type: ContextMenuButtonType.lookUp),
        ContextMenuButtonItem(
            onPressed: noop, type: ContextMenuButtonType.searchWeb),
        ContextMenuButtonItem(
          onPressed: noop,
          type: ContextMenuButtonType.custom,
          label: 'Translate',
        ),
        ContextMenuButtonItem(
          onPressed: noop,
          type: ContextMenuButtonType.custom,
          label: 'Web Search',
        ),
        ContextMenuButtonItem(
          onPressed: noop,
          type: ContextMenuButtonType.custom,
          label: 'Share',
        ),
      ],
      canProtect: true,
      onProtect: noop,
      showRelated: true,
      onLoadRelated: noop,
    );

    expect(
      partial.primary.map((e) => e.label).toList(),
      const ['剪切', '复制', '粘贴', '全选', '提示词保护'],
    );
    expect(
      partial.secondary.map((e) => e.label).toList(),
      const ['相关标签', '查询', '网页搜索', '翻译', '网页搜索'],
    );
    expect(partial.primary.any((e) => e.label == '分享'), isFalse);
    expect(partial.secondary.any((e) => e.label == '分享'), isFalse);
    expect(partial.primary.any((e) => e.label == '取消保护'), isFalse);
    expect(partial.secondary.any((e) => e.label == '取消保护'), isFalse);

    final selectAll = splitPromptContextMenuButtonItems(
      platformItems: [
        ContextMenuButtonItem(onPressed: noop, type: ContextMenuButtonType.cut),
        ContextMenuButtonItem(onPressed: noop, type: ContextMenuButtonType.copy),
        ContextMenuButtonItem(
            onPressed: noop, type: ContextMenuButtonType.paste),
        ContextMenuButtonItem(
            onPressed: noop, type: ContextMenuButtonType.share),
      ],
      canProtect: true,
      onProtect: noop,
      showRelated: true,
      onLoadRelated: noop,
    );

    expect(
      selectAll.primary.map((e) => e.label).toList(),
      const ['剪切', '复制', '粘贴', '提示词保护'],
    );
    expect(selectAll.secondary.map((e) => e.label).toList(), const ['相关标签']);
  });

  testWidgets(
      'Android prompt selection toolbar renders Chinese labels in exact order for partial & select-all and keeps overflow behind three dots',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(393, 852);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.hasStrings') {
            return const {'value': true};
          }
          if (call.method == 'Clipboard.getData') {
            return const {'text': '1girl'};
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });

      await tester.runAsync(() async {
        final file = File('C:/Windows/Fonts/msyh.ttc');
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          await (FontLoader('Microsoft YaHei')
                ..addFont(Future.value(ByteData.sublistView(bytes))))
              .load();
        }
      });

      completion.onlineEnabled = true;
      const prompt =
          'masterpiece, best quality, artist:wlop, 1.4::bright sunlight::, 1girl, silver hair, looking at viewer';
      controller.text = prompt;
      protectionService.setRanges('toolbar_scope', const [
        ProtectedPromptRange(
          start: 0,
          end: 39,
          text: 'masterpiece, best quality, artist:wlop,',
        ),
      ]);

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
            debugShowCheckedModeBanner: false,
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN')],
            localizationsDelegates: const [
              ZhCnMaterialLocalizations.delegate,
              ZhCnCupertinoLocalizations.delegate,
              DefaultWidgetsLocalizations.delegate,
            ],
            theme: theme,
            home: Scaffold(
              body: ListView(
                padding: const EdgeInsets.fromLTRB(16, 180, 16, 16),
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
                          translationService: inlineService,
                          protectionService: protectionService,
                          protectionScopeKey: 'toolbar_scope',
                          minLines: 6,
                          maxLines: 10,
                          style: TextStyle(
                            fontFamily:
                                fontAvailable ? 'Microsoft YaHei' : null,
                            fontSize: 14,
                            height: 1.5,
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
      await tester.pump();

      // 1. Normal partial selection (excluding already-covered prefix).
      await tester.tap(find.byType(TextField));
      await tester.pump();
      final editableState =
          tester.state<EditableTextState>(find.byType(EditableText));
      controller.selection = const TextSelection(
        baseOffset: 65,
        extentOffset: 70,
      );
      editableState.showToolbar();
      await tester.pumpAndSettle();

      final toolbar = find.byType(PromptSelectionToolbar);
      expect(toolbar, findsOneWidget);

      final cut = find.descendant(of: toolbar, matching: find.text('剪切'));
      final copy = find.descendant(of: toolbar, matching: find.text('复制'));
      final paste = find.descendant(of: toolbar, matching: find.text('粘贴'));
      final selectAll =
          find.descendant(of: toolbar, matching: find.text('全选'));
      final protect =
          find.descendant(of: toolbar, matching: find.text('提示词保护'));
      final moreDots =
          find.descendant(of: toolbar, matching: find.byIcon(Icons.more_vert));

      expect(cut, findsOneWidget);
      expect(copy, findsOneWidget);
      expect(paste, findsOneWidget);
      expect(selectAll, findsOneWidget);
      expect(protect, findsOneWidget);
      expect(moreDots, findsOneWidget);

      for (final unwanted in const [
        'Share',
        '分享',
        'Cut',
        'Copy',
        'Paste',
        'Select all',
        '取消保护',
        '保护提示词',
        '相关标签',
      ]) {
        expect(
          find.descendant(of: toolbar, matching: find.text(unwanted)),
          findsNothing,
          reason: 'unwanted label "$unwanted" should not appear on row 1',
        );
      }

      final partialXs = [
        tester.getCenter(cut).dx,
        tester.getCenter(copy).dx,
        tester.getCenter(paste).dx,
        tester.getCenter(selectAll).dx,
        tester.getCenter(protect).dx,
        tester.getCenter(moreDots).dx,
      ];
      for (var i = 0; i + 1 < partialXs.length; i++) {
        expect(partialXs[i], lessThan(partialXs[i + 1]));
      }
      expect(tester.takeException(), isNull);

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

      await savePreview('prompt-selection-toolbar-partial-dark.png');

      // Tapping three dots opens overflow showing 相关标签; back closes it.
      await tester.tap(moreDots);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: toolbar, matching: find.text('相关标签')),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(of: toolbar, matching: find.byIcon(Icons.arrow_back)),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: toolbar, matching: find.text('相关标签')),
        findsNothing,
      );

      // 2. Select All (covers both protected prefix and unprotected text).
      controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: controller.text.length,
      );
      editableState.showToolbar();
      await tester.pumpAndSettle();

      expect(cut, findsOneWidget);
      expect(copy, findsOneWidget);
      expect(paste, findsOneWidget);
      expect(selectAll, findsNothing);
      expect(protect, findsOneWidget);
      expect(moreDots, findsOneWidget);
      expect(
        find.descendant(of: toolbar, matching: find.text('取消保护')),
        findsNothing,
      );
      expect(
        find.descendant(of: toolbar, matching: find.text('Share')),
        findsNothing,
      );
      expect(
        find.descendant(of: toolbar, matching: find.text('相关标签')),
        findsNothing,
      );

      final selectAllXs = [
        tester.getCenter(cut).dx,
        tester.getCenter(copy).dx,
        tester.getCenter(paste).dx,
        tester.getCenter(protect).dx,
        tester.getCenter(moreDots).dx,
      ];
      for (var i = 0; i + 1 < selectAllXs.length; i++) {
        expect(selectAllXs[i], lessThan(selectAllXs[i + 1]));
      }
      expect(tester.takeException(), isNull);

      await savePreview('prompt-selection-toolbar-selectall-dark.png');

      await tester.pumpWidget(const SizedBox());
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
      'Android prompt selection toolbar fits 320dp at 1.0x and 1.5x text scale without overflow',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.hasStrings') {
            return const {'value': true};
          }
          if (call.method == 'Clipboard.getData') {
            return const {'text': '1girl'};
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });

      completion.onlineEnabled = true;

      for (final scale in const [1.0, 1.5]) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 760);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        controller.text = 'masterpiece, 1girl, silver hair';
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN')],
            localizationsDelegates: const [
              ZhCnMaterialLocalizations.delegate,
              ZhCnCupertinoLocalizations.delegate,
              DefaultWidgetsLocalizations.delegate,
            ],
            theme: buildNaiHuishiTheme(Brightness.dark),
            home: MediaQuery(
              data: MediaQueryData(
                size: const Size(320, 760),
                textScaler: TextScaler.linear(scale),
              ),
              child: Scaffold(
                body: Padding(
                  padding: const EdgeInsets.only(top: 160, left: 12, right: 12),
                  child: PromptTagField(
                    controller: controller,
                    service: completion,
                    translationService: inlineService,
                    protectionService: protectionService,
                    protectionScopeKey: 'narrow_scope',
                    minLines: 4,
                    maxLines: 8,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        await tester.tap(find.byType(TextField));
        await tester.pump();
        final editableState =
            tester.state<EditableTextState>(find.byType(EditableText));
        controller.selection =
            const TextSelection(baseOffset: 13, extentOffset: 18);
        editableState.showToolbar();
        await tester.pumpAndSettle();

        expect(find.byType(PromptSelectionToolbar), findsOneWidget);
        expect(find.byIcon(Icons.more_vert), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'scale=$scale');

        await tester.tap(find.byIcon(Icons.more_vert));
        await tester.pumpAndSettle();
        expect(find.text('相关标签'), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'overflow scale=$scale');

        await tester.pumpWidget(const SizedBox());
      }
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
      'ZhCnMaterialLocalizations provides Chinese selection and dialog labels',
      (tester) async {
    late MaterialLocalizations captured;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: const [
          ZhCnMaterialLocalizations.delegate,
          ZhCnCupertinoLocalizations.delegate,
          DefaultWidgetsLocalizations.delegate,
        ],
        home: Builder(
          builder: (context) {
            captured = MaterialLocalizations.of(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    expect(captured.cutButtonLabel, '剪切');
    expect(captured.copyButtonLabel, '复制');
    expect(captured.pasteButtonLabel, '粘贴');
    expect(captured.selectAllButtonLabel, '全选');
    expect(captured.moreButtonTooltip, '更多');
    expect(captured.backButtonTooltip, '返回');
    expect(captured.cancelButtonLabel, '取消');
    expect(captured.okButtonLabel, '确定');
  });
}

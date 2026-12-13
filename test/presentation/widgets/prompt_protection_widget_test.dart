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
      'protects selected prefix bold, retains on Select-All Delete, and unprotects via long-press border box X',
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

    expect(find.text('保护提示词'), findsOneWidget);
    await tester.tap(find.text('保护提示词'));
    await tester.pump();

    final protectedRanges =
        protectionService.rangesFor('test_scope', controller.text);
    expect(protectedRanges, hasLength(1));
    expect(
      protectedRanges.single.text,
      'masterpiece, best quality, artist:wlop,',
    );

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
      findsOneWidget,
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
      find.byKey(const ValueKey('prompt-protected-border-box')),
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

      // 1. Long-press while unfocused shows border + X without keyboard or toolbar.
      final gesture1 = await tester.startGesture(protectedHit);
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      await gesture1.up();
      await tester.pump();

      expect(
        find.byKey(const ValueKey('prompt-protected-border-box')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('prompt-protected-remove-button')),
        findsOneWidget,
      );
      expect(focusNode.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);

      // Tapping outside dismisses border box while keeping field unfocused.
      await tester.tap(find.text('outside-area'));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('prompt-protected-border-box')),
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
        find.byKey(const ValueKey('prompt-protected-border-box')),
        findsOneWidget,
      );
      expect(focusNode.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);

      // 4. Tapping X removes protection without focusing or opening keyboard.
      await tester.tap(
        find.byKey(const ValueKey('prompt-protected-remove-button')),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('prompt-protected-border-box')),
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
        'renders protected highlight & long-press box preview (${brightness.name})',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(393, 460);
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
}

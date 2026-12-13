import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nai_huishi/presentation/widgets/emphasis_controller.dart';
import 'package:nai_huishi/presentation/widgets/prompt_editor_field.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('NAI weight resets and background tints preserve the source text', () {
    const text = '{1.3::cat::, dog}, /*disabled:2::fox::*/, 0.7::bird::';
    final spans = emphasisSpans(text);
    expect(spans.map((span) => span.text).join(), text);

    Color? colorAt(String word) {
      final offset = text.indexOf(word);
      var start = 0;
      for (final span in spans) {
        final end = start + span.text!.length;
        if (offset >= start && offset < end) return span.style?.backgroundColor;
        start = end;
      }
      return null;
    }

    expect(colorAt('cat')!.withAlpha(255), const Color(0xffed5807));
    expect(colorAt('dog'), isNull);
    expect(colorAt('fox'), isNull);
    expect(colorAt('bird')!.withAlpha(255), const Color(0xff079ced));
    expect(emphasisSpans('1.3::cat::', numericEnabled: false).single.style,
        isNull);
  });

  testWidgets(
      'prompt editor renders restored footer when enabled and opens full-screen editor without popping keyboard',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final controller = TextEditingController(text: 'blue sky');
    final focusNode = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focusNode.dispose);
    bool transparentBg = false;
    String? submitted;

    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) => MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: PromptEditorField(
                controller: controller,
                focusNode: focusNode,
                showFooter: true,
                transparentBackground: transparentBg,
                onTransparentBackgroundChanged: (v) =>
                    setState(() => transparentBg = v),
                hintText: '',
                onChanged: (_) {},
                textColor: Colors.black,
                editorTitle: '正向提示词',
                onExpandedSubmit: (value) async => submitted = value,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    final transparentFinder =
        find.byKey(const ValueKey('prompt-footer-transparent-background'));
    final zhToEnFinder =
        find.byKey(const ValueKey('prompt-footer-zh-to-en'));
    expect(transparentFinder, findsOneWidget);
    expect(zhToEnFinder, findsOneWidget);
    expect(find.text('透明背景'), findsOneWidget);
    expect(find.text('中译英'), findsOneWidget);
    expect(find.text('强调高亮'), findsNothing);
    expect(find.text('行间译文'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);

    // Bottom-left 透明背景, bottom-right 中译英.
    expect(
      tester.getCenter(transparentFinder).dx,
      lessThan(tester.getCenter(zhToEnFinder).dx),
    );

    await tester.tap(transparentFinder);
    await tester.pump();
    expect(transparentBg, isTrue);

    // Focus the inline field first, then tap expand -> should unfocus & NOT pop keyboard.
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

    final expandedFieldFinder =
        find.descendant(of: page, matching: find.byType(TextField));
    expect(expandedFieldFinder, findsOneWidget);
    final expandedField = tester.widget<TextField>(expandedFieldFinder);
    expect(expandedField.autofocus, isFalse);
    expect(expandedField.focusNode?.hasFocus ?? false, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);

    expect(find.descendant(of: page, matching: find.text('行间译文')),
        findsNothing);
    expect(
        find.descendant(of: page, matching: find.text('中译英')), findsNothing);
    expect(find.descendant(of: page, matching: find.text('透明背景')),
        findsNothing);

    await tester.enterText(expandedFieldFinder, 'blue sky, golden hour');
    await tester.tap(find.descendant(of: page, matching: find.text('完成')));
    await tester.pumpAndSettle();

    expect(submitted, 'blue sky, golden hour');
    expect(page, findsNothing);

    await tester.pumpWidget(const SizedBox());
  });
}

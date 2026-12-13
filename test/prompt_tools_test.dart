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
      'prompt editor omits removed footer buttons and opens clean expanded editor',
      (tester) async {
    final controller = TextEditingController(text: 'blue sky');
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Padding(
                padding: const EdgeInsets.all(16),
                child: PromptEditorField(
                  controller: controller,
                  hintText: '',
                  onChanged: (_) {},
                  textColor: Colors.black,
                  editorTitle: '正向提示词',
                  onExpandedSubmit: (_) async {},
                )))));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('透明背景'), findsNothing);
    expect(find.text('行间译文'), findsNothing);
    expect(find.text('中译英'), findsNothing);
    expect(find.text('强调高亮'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(controller.text, 'blue sky');
    await tester.tap(find.byTooltip('放大编辑'));
    await tester.pumpAndSettle();
    final sheet = find.byType(BottomSheet);
    expect(find.descendant(of: sheet, matching: find.text('行间译文')),
        findsNothing);
    expect(find.descendant(of: sheet, matching: find.text('中译英')),
        findsNothing);
    expect(find.descendant(of: sheet, matching: find.byType(TextField)),
        findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}

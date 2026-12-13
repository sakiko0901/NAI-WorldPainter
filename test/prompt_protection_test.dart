import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nai_huishi/core/services/prompt_protection_service.dart';
import 'package:nai_huishi/core/utils/prompt_protection.dart';
import 'package:nai_huishi/presentation/app_theme.dart';
import 'package:nai_huishi/presentation/widgets/emphasis_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

TextEditingValue _val(String text, {int? start, int? end}) => TextEditingValue(
      text: text,
      selection: TextSelection(
        baseOffset: start ?? text.length,
        extentOffset: end ?? text.length,
      ),
    );

void main() {
  test('normalizes, merges adjacent/overlapping ranges, and removes cleanly',
      () {
    const prompt = 'masterpiece, best quality, artist:wlop, 1girl';
    final ranges = normalizeProtectedRanges(prompt, const [
      TextRange(start: 13, end: 25),
      TextRange(start: 0, end: 13),
      TextRange(start: 27, end: 38),
      TextRange(start: 100, end: 200),
    ]);
    expect(ranges.length, 2);
    expect(ranges[0].start, 0);
    expect(ranges[0].end, 25);
    expect(ranges[0].text, 'masterpiece, best quality');
    expect(ranges[1].text, 'artist:wlop');

    final removed = removeProtectedRangeAt(ranges, 0);
    expect(removed.single.text, 'artist:wlop');
  });

  group('enforceProtectedEdit', () {
    test('preserves protected prefix on Select-All + Delete without duplication',
        () {
      const prompt = 'masterpiece, artist:wlop, 1girl, blue hair';
      final protected = [
        const ProtectedPromptRange(
          start: 0,
          end: 25,
          text: 'masterpiece, artist:wlop,',
        ),
      ];

      final res = enforceProtectedEdit(
        _val(prompt, start: 0, end: prompt.length),
        _val('', start: 0, end: 0),
        protected,
      );

      expect(res.protectedRetained, isTrue);
      expect(res.value.text, 'masterpiece, artist:wlop,');
      expect(res.value.selection.extentOffset, 25);
      expect(res.ranges.single.text, 'masterpiece, artist:wlop,');
    });

    test('preserves protected prefix on Select-All + Paste/Type replacement', () {
      const prompt = 'masterpiece, best quality, 1girl';
      final protected = [
        const ProtectedPromptRange(
          start: 0,
          end: 25,
          text: 'masterpiece, best quality',
        ),
      ];

      final res = enforceProtectedEdit(
        _val(prompt, start: 0, end: prompt.length),
        _val('1boy, red eyes', start: 14, end: 14),
        protected,
      );

      expect(res.protectedRetained, isTrue);
      expect(res.value.text, 'masterpiece, best quality, 1boy, red eyes');
      expect(res.value.selection.extentOffset, res.value.text.length);
      expect(res.ranges.single.start, 0);
      expect(res.ranges.single.end, 25);
    });

    test('prevents Backspace inside protected range and shifts on prefix insert',
        () {
      const prompt = 'masterpiece, 1girl';
      final protected = [
        const ProtectedPromptRange(start: 0, end: 11, text: 'masterpiece'),
      ];

      // Backspace at offset 11 deleting 'e'.
      final backspaced = enforceProtectedEdit(
        _val(prompt, start: 11, end: 11),
        _val('masterpiec, 1girl', start: 10, end: 10),
        protected,
      );
      expect(backspaced.protectedRetained, isTrue);
      expect(backspaced.value.text, 'masterpiece, 1girl');
      expect(backspaced.value.selection.extentOffset, 11);

      // Typing inside protected range at offset 5 rejected.
      final midInsert = enforceProtectedEdit(
        _val(prompt, start: 5, end: 5),
        _val('masteXrpiece, 1girl', start: 6, end: 6),
        protected,
      );
      expect(midInsert.protectedRetained, isTrue);
      expect(midInsert.value.text, prompt);

      // Typing before offset 0 shifts protected range right.
      final prepend = enforceProtectedEdit(
        _val(prompt, start: 0, end: 0),
        _val('best, masterpiece, 1girl', start: 6, end: 6),
        protected,
      );
      expect(prepend.protectedRetained, isFalse);
      expect(prepend.ranges.single.start, 6);
      expect(prepend.ranges.single.end, 17);
    });

    test('preserves multiple disjoint protected ranges on Select-All + Delete',
        () {
      const prompt = 'masterpiece, 1girl, artist:wlop, beach';
      final protected = [
        const ProtectedPromptRange(start: 0, end: 11, text: 'masterpiece'),
        const ProtectedPromptRange(start: 20, end: 31, text: 'artist:wlop'),
      ];

      final res = enforceProtectedEdit(
        _val(prompt, start: 0, end: prompt.length),
        _val('', start: 0, end: 0),
        protected,
      );

      expect(res.protectedRetained, isTrue);
      expect(res.value.text, 'masterpiece, artist:wlop');
      expect(res.ranges, hasLength(2));
      expect(res.ranges[0], const ProtectedPromptRange(start: 0, end: 11, text: 'masterpiece'));
      expect(res.ranges[1], const ProtectedPromptRange(start: 13, end: 24, text: 'artist:wlop'));
    });
  });

  test('reconcileProtectedRanges preserves across ZH->EN edits and drops stale',
      () {
    const oldPrompt = 'masterpiece, 蓝发, sunset';
    final sunsetStart = oldPrompt.indexOf('sunset');
    final ranges = [
      const ProtectedPromptRange(start: 0, end: 11, text: 'masterpiece'),
      ProtectedPromptRange(
        start: sunsetStart,
        end: sunsetStart + 6,
        text: 'sunset',
      ),
    ];
    const newPrompt = 'masterpiece, blue hair, sunset';
    final shifted = reconcileProtectedRanges(
      oldPrompt,
      newPrompt,
      ranges,
    );
    expect(shifted, hasLength(2));
    expect(shifted[0].start, 0);
    expect(shifted[1].start, newPrompt.indexOf('sunset'));
    expect(shifted[1].text, 'sunset');

    final replaced = reconcileProtectedRanges(
      oldPrompt,
      '1boy, dark room',
      ranges,
    );
    expect(replaced, isEmpty);
  });

  test('PromptProtectionService persists scopes via SharedPreferences',
      () async {
    SharedPreferences.setMockInitialValues({});
    final service = PromptProtectionService();
    await service.initialize();
    const prompt = 'masterpiece, best quality, 1girl';
    service.protectSelection(
      'main_positive',
      prompt,
      const TextRange(start: 0, end: 25),
    );
    expect(service.rangesFor('main_positive', prompt).single.text,
        'masterpiece, best quality');

    // Reload into a fresh instance from SharedPreferences.
    final reloaded = PromptProtectionService();
    await reloaded.initialize();
    final loaded = reloaded.rangesFor('main_positive', prompt);
    expect(loaded.single.start, 0);
    expect(loaded.single.end, 25);
    expect(loaded.single.text, 'masterpiece, best quality');
  });

  testWidgets(
      'protection only adds bold, independently of weight highlights and IME',
      (tester) async {
    EmphasisController.enabled.value = true;
    addTearDown(() => EmphasisController.enabled.value = false);

    final ctrl = EmphasisController(
      text: 'masterpiece, 1.3::blue hair::, 1girl',
    )..protectedRanges = const [
        ProtectedPromptRange(start: 0, end: 11, text: 'masterpiece'),
        ProtectedPromptRange(start: 18, end: 27, text: 'blue hair'),
      ];
    ctrl.value =
        ctrl.value.copyWith(composing: const TextRange(start: 0, end: 11));
    addTearDown(ctrl.dispose);

    late TextSpan built;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNaiHuishiTheme(Brightness.dark),
        home: Builder(
          builder: (context) {
            built = ctrl.buildTextSpan(
              context: context,
              style: const TextStyle(fontSize: 14),
              withComposing: true,
            );
            return const SizedBox();
          },
        ),
      ),
    );

    final children = built.children!.whereType<TextSpan>().toList();
    expect(children.map((s) => s.text).join(), ctrl.text);
    expect(children.first.text, 'masterpiece');
    expect(children.first.style?.fontWeight, FontWeight.w700);
    expect(children.first.style?.backgroundColor, isNull);
    expect(children.first.style?.color, isNull);
    expect(children.first.style?.decoration, TextDecoration.underline);
    final weighted = children.firstWhere((span) => span.text == 'blue hair');
    expect(weighted.style?.fontWeight, FontWeight.w700);
    expect(weighted.style?.backgroundColor, isNotNull);
    expect(children.last.style?.backgroundColor, isNull);
    expect(children.last.style?.fontWeight, isNull);
  });
}

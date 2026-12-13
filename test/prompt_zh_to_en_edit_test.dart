import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nai_huishi/core/utils/prompt_zh_to_en_edit.dart';

TextEditingValue _val(String text, [int? cursor]) => TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: cursor ?? text.length),
    );

void main() {
  group('detectCommittedChineseSegment', () {
    test('detects ASCII/Chinese comma, semicolon, newline, and NAI weights', () {
      final asciiComma = detectCommittedChineseSegment(
        _val('1girl, blue hair, 蓝发'),
        _val('1girl, blue hair, 蓝发,'),
      );
      expect(asciiComma, isNotNull);
      expect(asciiComma!.rawText, '蓝发');
      expect(asciiComma.start, 18);
      expect(asciiComma.end, 20);
      expect(asciiComma.chineseCommaOffset, isNull);

      final zhComma = detectCommittedChineseSegment(
        _val('1girl, 微笑'),
        _val('1girl, 微笑，'),
      );
      expect(zhComma, isNotNull);
      expect(zhComma!.rawText, '微笑');
      expect(zhComma.chineseCommaOffset, 9);

      final weighted = detectCommittedChineseSegment(
        _val('1girl, 1.3::蓝发::'),
        _val('1girl, 1.3::蓝发::,'),
      );
      expect(weighted, isNotNull);
      expect(weighted!.rawText, '蓝发');
      expect(weighted.start, 12);
      expect(weighted.end, 14);

      final braced = detectCommittedChineseSegment(
        _val('{{长发}}'),
        _val('{{长发}};'),
      );
      expect(braced, isNotNull);
      expect(braced!.rawText, '长发');

      final newline = detectCommittedChineseSegment(
        _val('站在海边'),
        _val('站在海边\n'),
      );
      expect(newline, isNotNull);
      expect(newline!.rawText, '站在海边');
    });

    test('detects middle-of-prompt delimiter insertion without touching neighbors',
        () {
      final prev = _val('1girl, 微笑, blue eyes', 9);
      final curr = _val('1girl, 微笑,, blue eyes', 10);
      final seg = detectCommittedChineseSegment(prev, curr);
      expect(seg, isNotNull);
      expect(seg!.rawText, '微笑');
      expect(seg.start, 7);
      expect(seg.end, 9);
    });

    test('ignores English, comments, IME composing, deletions, and pastes', () {
      expect(
        detectCommittedChineseSegment(
          _val('1girl, blue hair'),
          _val('1girl, blue hair,'),
        ),
        isNull,
      );
      expect(
        detectCommittedChineseSegment(
          _val('/*蓝发*/'),
          _val('/*蓝发*/,'),
        ),
        isNull,
      );
      expect(
        detectCommittedChineseSegment(
          _val('/*蓝发'),
          _val('/*蓝发,'),
        ),
        isNull,
      );
      expect(
        detectCommittedChineseSegment(
          _val('蓝发'),
          const TextEditingValue(
            text: '蓝发,',
            selection: TextSelection.collapsed(offset: 3),
            composing: TextRange(start: 0, end: 2),
          ),
        ),
        isNull,
      );
      expect(
        detectCommittedChineseSegment(
          _val('蓝发, 红瞳'),
          _val('蓝发,'),
        ),
        isNull,
      );
      expect(
        detectCommittedChineseSegment(
          _val('1girl'),
          _val('1girl, 蓝发,'),
        ),
        isNull,
      );
      expect(
        detectCommittedChineseSegment(
          _val('1.3::'),
          _val('1.3::,'),
        ),
        isNull,
      );
    });
  });

  test('parseAllChineseSegments skips comments, tokens, and keeps wrappers', () {
    const prompt =
        '1girl, 1.3::蓝发::, /*注释 忽略*/, {{微笑}}，站在海边, <|special|>, artist:某画师';
    final segs = parseAllChineseSegments(prompt);
    for (final s in segs) {
      expect(prompt.substring(s.start, s.end), s.rawText);
    }
    expect(segs.map((s) => s.query).toList(), ['蓝发', '微笑', '站在海边', '某画师']);
    expect(segs[1].chineseCommaOffset, prompt.indexOf('，'));
    expect(segs[3].isArtist, isTrue);
  });

  group('applySurgicalChineseReplacements', () {
    test('normalizes Chinese comma, shifts subsequent text and cursor safely',
        () {
      // User already typed ` 红瞳` after `1girl, 蓝发，` while `蓝发` was translating.
      const text = '1girl, 蓝发， 红瞳';
      final current = _val(text, text.length);

      final next = applySurgicalChineseReplacements(current, [
        const PendingZhReplacement(
          start: 7,
          end: 9,
          expectedOriginal: '蓝发',
          translatedEnglish: 'blue hair',
          chineseCommaOffset: 9,
        ),
      ]);

      expect(next, isNotNull);
      // Because space already existed after `，`, only `,` replaces `，`.
      expect(next!.text, '1girl, blue hair, 红瞳');
      expect(next.selection.extentOffset, next.text.length);

      // Without trailing space after `，`, normalizes `，` -> `, `.
      const noSpaceText = '1girl, 蓝发，';
      final next2 = applySurgicalChineseReplacements(_val(noSpaceText), [
        const PendingZhReplacement(
          start: 7,
          end: 9,
          expectedOriginal: '蓝发',
          translatedEnglish: 'blue hair',
          chineseCommaOffset: 9,
        ),
      ]);
      expect(next2!.text, '1girl, blue hair, ');
      expect(next2.selection.extentOffset, next2.text.length);
    });

    test('aborts mismatched ranges and defers during IME composing', () {
      final stale = applySurgicalChineseReplacements(_val('1girl, 红发, '), [
        const PendingZhReplacement(
          start: 7,
          end: 9,
          expectedOriginal: '蓝发',
          translatedEnglish: 'blue hair',
        ),
      ]);
      expect(stale, isNull);

      final composing = applySurgicalChineseReplacements(
        const TextEditingValue(
          text: '1girl, 蓝发, lan',
          selection: TextSelection.collapsed(offset: 14),
          composing: TextRange(start: 11, end: 14),
        ),
        const [
          PendingZhReplacement(
            start: 7,
            end: 9,
            expectedOriginal: '蓝发',
            translatedEnglish: 'blue hair',
          ),
        ],
      );
      expect(composing, isNull);
    });
  });
}

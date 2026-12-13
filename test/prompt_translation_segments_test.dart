import 'package:flutter_test/flutter_test.dart';
import 'package:nai_huishi/core/utils/prompt_translation_segments.dart';

void main() {
  test('parses NAI emphasis, comments, prefixes, SD weights, and clauses', () {
    const prompt =
        'grid layout, 1.45::cute summer graphic accents, pastel aqua::, '
        '{{blue_hair}}, [[lowres]], /*ignored:1.5::fox::*/, '
        '(masterpiece:1.2), artist:wlop, source#holding hands, '
        'An Arknights Coral Coast summer lookbook poster, 白色台座, <|special|>';

    final segments = parsePromptTranslationSegments(prompt);
    for (final seg in segments) {
      expect(prompt.substring(seg.start, seg.end), seg.rawText);
    }

    expect(
      segments.map((s) => s.rawText).toList(),
      [
        'grid layout',
        'cute summer graphic accents',
        'pastel aqua',
        'blue_hair',
        'lowres',
        'masterpiece',
        'wlop',
        'holding hands',
        'An Arknights Coral Coast summer lookbook poster',
      ],
    );

    final wlop = segments.firstWhere((s) => s.rawText == 'wlop');
    expect(wlop.isArtist, isTrue);
    expect(wlop.eligibleForOnline, isFalse);

    final blueHair = segments.firstWhere((s) => s.rawText == 'blue_hair');
    expect(blueHair.catalogKey, 'blue_hair');
    expect(blueHair.onlineQuery, 'blue hair');
    expect(blueHair.cacheKey, 'blue hair');
    expect(blueHair.eligibleForOnline, isTrue);
  });

  test('preserves literal parentheses in character tags and kaomoji', () {
    const prompt = 'amiya_(arknights), c.c., :3, 1girl; solo | highres\nblush';
    final segments = parsePromptTranslationSegments(prompt);

    for (final seg in segments) {
      expect(prompt.substring(seg.start, seg.end), seg.rawText);
    }
    expect(
      segments.map((s) => s.rawText).toList(),
      ['amiya_(arknights)', 'c.c.', ':3', '1girl', 'solo', 'highres', 'blush'],
    );
    expect(segments.firstWhere((s) => s.rawText == ':3').eligibleForOnline,
        isFalse);
  });

  test('compactTagTranslation picks first clean synonym when long', () {
    expect(compactTagTranslation('  蓝色头发  '), '蓝色头发');
    expect(
      compactTagTranslation('单人女性，一位女孩，少女，年轻女子角色'),
      '单人女性',
    );
  });
}

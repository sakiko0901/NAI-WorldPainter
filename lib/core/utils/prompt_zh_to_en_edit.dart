import 'package:flutter/services.dart';

/// A Chinese prompt segment located by exact UTF-16 offsets `[start, end)`.
class PromptZhSegment {
  const PromptZhSegment({
    required this.start,
    required this.end,
    required this.rawText,
    required this.query,
    required this.isArtist,
    this.chineseCommaOffset,
  });

  final int start;
  final int end;
  final String rawText;
  final String query;
  final bool isArtist;
  final int? chineseCommaOffset;
}

/// A deferred or ready replacement for a Chinese prompt segment.
class PendingZhReplacement {
  const PendingZhReplacement({
    required this.start,
    required this.end,
    required this.expectedOriginal,
    required this.translatedEnglish,
    this.chineseCommaOffset,
  });

  final int start;
  final int end;
  final String expectedOriginal;
  final String translatedEnglish;
  final int? chineseCommaOffset;
}

final _skipBlockPattern = RegExp(r'/\*[\s\S]*?(?:\*/|$)|<\|[^|\r\n]*\|>');
final _delimiterPattern = RegExp(
  r',|，|;|；|\r\n|\n|\r|\||(?:-?(?:\d+(?:\.\d*)?|\.\d+)|-\.?|\.)?::',
);
final _committedDelimiterPattern = RegExp(r'^([,，;；|\n]|\r\n|, )$');
final _sdWeightSuffixPattern = RegExp(r':\s*[+-]?(?:\d+(?:\.\d*)?|\.\d+)\)$');
final _artistPrefixPattern = RegExp(r'^artist\s*:', caseSensitive: false);
final _interactionPrefixPattern =
    RegExp(r'^(?:source|target|mutual)#', caseSensitive: false);
final _cjkPattern = RegExp(r'[\u3400-\u9fff]');
final _whitespacePattern = RegExp(r'\s+');

/// Detects whether the user just inserted a segment delimiter (`,`, `，`, `;`,
/// `；`, `|`, or newline) immediately after a Chinese prompt segment.
PromptZhSegment? detectCommittedChineseSegment(
  TextEditingValue previous,
  TextEditingValue current,
) {
  if ((current.composing.isValid && !current.composing.isCollapsed) ||
      !current.selection.isValid ||
      !current.selection.isCollapsed) {
    return null;
  }

  final prevText = previous.text;
  final currText = current.text;
  final delta = currText.length - prevText.length;
  if (delta <= 0 || delta > 2) return null;

  final cursor = current.selection.extentOffset;
  if (cursor < delta || cursor > currText.length) return null;

  final maxPrefix = (cursor - delta).clamp(0, prevText.length);
  var prefix = 0;
  while (prefix < maxPrefix &&
      prevText.codeUnitAt(prefix) == currText.codeUnitAt(prefix)) {
    prefix++;
  }

  final maxSuffix = prevText.length - prefix;
  var suffix = 0;
  while (suffix < maxSuffix &&
      prevText.codeUnitAt(prevText.length - 1 - suffix) ==
          currText.codeUnitAt(currText.length - 1 - suffix)) {
    suffix++;
  }
  if (prefix + suffix != prevText.length) return null;

  final insertStart = prefix;
  final insertEnd = currText.length - suffix;
  if (insertEnd - insertStart != delta) return null;

  final inserted = currText.substring(insertStart, insertEnd);
  if (!_committedDelimiterPattern.hasMatch(inserted)) return null;

  var floor = 0;
  for (final skip in _skipBlockPattern.allMatches(currText)) {
    if (skip.start < insertStart) {
      final unclosedComment =
          skip[0]!.startsWith('/*') && !skip[0]!.endsWith('*/');
      if (insertStart < skip.end ||
          (unclosedComment && insertStart <= skip.end)) {
        return null;
      }
      if (skip.end <= insertStart && skip.end > floor) {
        floor = skip.end;
      }
    }
  }

  final segment = _extractSegmentImmediatelyBefore(
    currText,
    floor: floor,
    insertStart: insertStart,
    chineseCommaOffset: inserted == '，' ? insertStart : null,
  );
  return segment;
}

PromptZhSegment? _extractSegmentImmediatelyBefore(
  String text, {
  required int floor,
  required int insertStart,
  int? chineseCommaOffset,
}) {
  var pos = insertStart;

  bool isClosingWrapper(int codeUnit) =>
      codeUnit == 0x20 || // space
      codeUnit == 0x09 || // \t
      codeUnit == 0x7D || // }
      codeUnit == 0x5D; // ]

  void trimTrailingWrappers() {
    while (pos > floor && isClosingWrapper(text.codeUnitAt(pos - 1))) {
      pos--;
    }
  }

  trimTrailingWrappers();
  while (pos >= floor + 2 && text.substring(pos - 2, pos) == '::') {
    if (_hasNumericWeightPrefix(text, floor, pos - 2)) {
      // A numeric `1.3::` right before `,` opens a block with no content yet.
      return null;
    }
    pos -= 2;
    trimTrailingWrappers();
  }

  if (pos <= floor) return null;

  var chunkStart = floor;
  for (final sep in _delimiterPattern.allMatches(text, floor)) {
    if (sep.start >= pos) break;
    if (sep.end <= pos && sep.end > chunkStart) {
      chunkStart = sep.end;
    }
  }

  return _buildZhSegment(
    text,
    chunkStart,
    pos,
    chineseCommaOffset: chineseCommaOffset,
  );
}

bool _hasNumericWeightPrefix(String text, int floor, int colonStart) {
  if (colonStart <= floor) return false;
  final prev = text.codeUnitAt(colonStart - 1);
  return (prev >= 0x30 && prev <= 0x39) || // 0-9
      prev == 0x2E || // .
      prev == 0x2D; // -
}

/// Finds all translatable Chinese prompt segments across [text], preserving
/// comments, weights, and English segments.
List<PromptZhSegment> parseAllChineseSegments(String text) {
  if (text.isEmpty || !_cjkPattern.hasMatch(text)) return const [];

  final segments = <PromptZhSegment>[];
  var cursor = 0;

  for (final skip in _skipBlockPattern.allMatches(text)) {
    if (skip.start > cursor) {
      _collectZhSegmentsInRange(text, cursor, skip.start, segments);
    }
    cursor = skip.end;
  }
  if (cursor < text.length) {
    _collectZhSegmentsInRange(text, cursor, text.length, segments);
  }
  return segments;
}

void _collectZhSegmentsInRange(
  String text,
  int rangeStart,
  int rangeEnd,
  List<PromptZhSegment> out,
) {
  var chunkStart = rangeStart;
  for (final sep in _delimiterPattern.allMatches(text, rangeStart)) {
    if (sep.start >= rangeEnd) break;
    if (sep.start > chunkStart) {
      final commaOffset = sep[0] == '，' ? sep.start : null;
      final seg = _buildZhSegment(
        text,
        chunkStart,
        sep.start,
        chineseCommaOffset: commaOffset,
      );
      if (seg != null) out.add(seg);
    }
    chunkStart = sep.end < rangeEnd ? sep.end : rangeEnd;
  }
  if (chunkStart < rangeEnd) {
    final seg = _buildZhSegment(text, chunkStart, rangeEnd);
    if (seg != null) out.add(seg);
  }
}

PromptZhSegment? _buildZhSegment(
  String text,
  int rawStart,
  int rawEnd, {
  int? chineseCommaOffset,
}) {
  var start = rawStart;
  var end = rawEnd;

  bool isOuterWrapper(int codeUnit) =>
      codeUnit == 0x20 ||
      codeUnit == 0x09 ||
      codeUnit == 0x0A ||
      codeUnit == 0x0D ||
      codeUnit == 0x7B || // {
      codeUnit == 0x7D || // }
      codeUnit == 0x5B || // [
      codeUnit == 0x5D; // ]

  void trimOuter() {
    while (start < end && isOuterWrapper(text.codeUnitAt(start))) {
      start++;
    }
    while (end > start && isOuterWrapper(text.codeUnitAt(end - 1))) {
      end--;
    }
  }

  trimOuter();
  if (start >= end) return null;

  var chunk = text.substring(start, end);
  if (chunk.startsWith('(')) {
    final suffix = _sdWeightSuffixPattern.firstMatch(chunk);
    if (suffix != null && suffix.start > 1) {
      final origStart = start;
      start = origStart + 1;
      end = origStart + suffix.start;
      trimOuter();
      if (start >= end) return null;
      chunk = text.substring(start, end);
    }
  }

  var isArtist = false;
  var strippedPrefix = true;
  while (strippedPrefix && start < end) {
    strippedPrefix = false;
    chunk = text.substring(start, end);
    final interactionMatch = _interactionPrefixPattern.firstMatch(chunk);
    if (interactionMatch != null) {
      start += interactionMatch.end;
      trimOuter();
      strippedPrefix = true;
      continue;
    }
    final artistMatch = _artistPrefixPattern.firstMatch(chunk);
    if (artistMatch != null) {
      isArtist = true;
      start += artistMatch.end;
      trimOuter();
      strippedPrefix = true;
      continue;
    }
  }

  if (start >= end) return null;
  final rawText = text.substring(start, end);
  if (!_cjkPattern.hasMatch(rawText) || rawText.startsWith('<|')) {
    return null;
  }

  final query = rawText.replaceAll(_whitespacePattern, ' ').trim();
  if (query.isEmpty) return null;

  return PromptZhSegment(
    start: start,
    end: end,
    rawText: rawText,
    query: query,
    isArtist: isArtist,
    chineseCommaOffset: chineseCommaOffset,
  );
}

/// Applies surgical range replacements to [current] only where each segment's
/// original Chinese text still matches verbatim, preserving all surrounding
/// text and updating cursor/selection offsets.
TextEditingValue? applySurgicalChineseReplacements(
  TextEditingValue current,
  List<PendingZhReplacement> replacements,
) {
  if (replacements.isEmpty) return null;
  if (current.composing.isValid && !current.composing.isCollapsed) {
    return null;
  }

  var text = current.text;
  final candidates = replacements
      .where(
        (r) =>
            r.start >= 0 &&
            r.end <= text.length &&
            r.start < r.end &&
            r.translatedEnglish.trim().isNotEmpty &&
            text.substring(r.start, r.end) == r.expectedOriginal,
      )
      .toList()
    ..sort((a, b) => b.start.compareTo(a.start));

  if (candidates.isEmpty) return null;

  final valid = <PendingZhReplacement>[];
  var lowestStart = text.length + 1;
  for (final r in candidates) {
    if (r.end <= lowestStart) {
      valid.add(r);
      lowestStart = r.start;
    }
  }
  if (valid.isEmpty) return null;

  final hasSelection = current.selection.isValid;
  var base = current.selection.baseOffset;
  var extent = current.selection.extentOffset;

  void splice(int s, int e, String insert) {
    text = text.replaceRange(s, e, insert);
    final delta = insert.length - (e - s);
    int adjust(int pos) {
      if (pos < 0) return pos;
      if (pos <= s) return pos;
      if (pos >= e) return pos + delta;
      return s + insert.length;
    }

    if (hasSelection) {
      base = adjust(base);
      extent = adjust(extent);
    }
  }

  for (final r in valid) {
    final commaOffset = r.chineseCommaOffset;
    if (commaOffset != null &&
        commaOffset >= r.end &&
        commaOffset < text.length &&
        text[commaOffset] == '，') {
      final hasSpaceAfter =
          commaOffset + 1 < text.length && text[commaOffset + 1] == ' ';
      splice(commaOffset, commaOffset + 1, hasSpaceAfter ? ',' : ', ');
    }
    splice(r.start, r.end, r.translatedEnglish.trim());
  }

  return TextEditingValue(
    text: text,
    selection: hasSelection
        ? TextSelection(baseOffset: base, extentOffset: extent)
        : current.selection,
    composing: TextRange.empty,
  );
}

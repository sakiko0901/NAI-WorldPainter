import 'package:nai_huishi/domain/entities/tag_completion.dart';

/// A translatable tag or natural-language clause inside a prompt with exact
/// UTF-16 `[start, end)` indices in the source prompt string.
class PromptTranslationSegment {
  const PromptTranslationSegment({
    required this.start,
    required this.end,
    required this.rawText,
    required this.catalogKey,
    required this.onlineQuery,
    required this.cacheKey,
    required this.isArtist,
    required this.eligibleForOnline,
  });

  final int start;
  final int end;
  final String rawText;
  final String catalogKey;
  final String onlineQuery;
  final String cacheKey;
  final bool isArtist;
  final bool eligibleForOnline;
}

final _skipBlockPattern = RegExp(r'/\*[\s\S]*?(?:\*/|$)|<\|[^|\r\n]*\|>');
final _delimiterPattern = RegExp(
  r',|，|;|；|\r\n|\n|\r|\||(?:-?(?:\d+(?:\.\d*)?|\.\d+)|-\.?|\.)?::',
);
final _sdWeightSuffixPattern = RegExp(r':\s*[+-]?(?:\d+(?:\.\d*)?|\.\d+)\)$');
final _artistPrefixPattern = RegExp(r'^artist\s*:', caseSensitive: false);
final _interactionPrefixPattern =
    RegExp(r'^(?:source|target|mutual)#', caseSensitive: false);
final _cjkPattern = RegExp(r'[\u3400-\u9fff]');
final _asciiLetterPattern = RegExp(r'[A-Za-z]');
final _whitespacePattern = RegExp(r'\s+');
final _translationPartSplitPattern = RegExp(r'\s*[,，;；/、]\s*');

/// Splits a NovelAI / Stable Diffusion prompt into translatable segments with
/// exact UTF-16 offsets, ignoring comments and syntax wrappers.
List<PromptTranslationSegment> parsePromptTranslationSegments(String text) {
  if (text.isEmpty) return const [];

  final segments = <PromptTranslationSegment>[];
  var cursor = 0;

  for (final skip in _skipBlockPattern.allMatches(text)) {
    if (skip.start > cursor) {
      _collectSegmentsInRange(text, cursor, skip.start, segments);
    }
    cursor = skip.end;
  }
  if (cursor < text.length) {
    _collectSegmentsInRange(text, cursor, text.length, segments);
  }
  return segments;
}

void _collectSegmentsInRange(
  String text,
  int rangeStart,
  int rangeEnd,
  List<PromptTranslationSegment> out,
) {
  var chunkStart = rangeStart;
  for (final sep in _delimiterPattern.allMatches(text, rangeStart)) {
    if (sep.start >= rangeEnd) break;
    if (sep.start > chunkStart) {
      final seg = _buildSegment(text, chunkStart, sep.start);
      if (seg != null) out.add(seg);
    }
    chunkStart = sep.end < rangeEnd ? sep.end : rangeEnd;
  }
  if (chunkStart < rangeEnd) {
    final seg = _buildSegment(text, chunkStart, rangeEnd);
    if (seg != null) out.add(seg);
  }
}

PromptTranslationSegment? _buildSegment(String text, int rawStart, int rawEnd) {
  var start = rawStart;
  var end = rawEnd;

  bool isOuterWrapper(int codeUnit) =>
      codeUnit == 0x20 || // space
      codeUnit == 0x09 || // \t
      codeUnit == 0x0A || // \n
      codeUnit == 0x0D || // \r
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
  // Strip SD weight wrapper `(tag:1.2)` while preserving literal parens like `character_(series)`.
  if (chunk.startsWith('(')) {
    final suffix = _sdWeightSuffixPattern.firstMatch(chunk);
    if (suffix != null && suffix.start > 1) {
      start += 1;
      end = start + suffix.start - 1;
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

  if (rawText.startsWith('<|') || _cjkPattern.hasMatch(rawText)) {
    return null;
  }

  final catalogKey = normalizeCompletionTag(rawText);
  if (catalogKey.isEmpty) return null;

  final onlineQuery =
      rawText.replaceAll('_', ' ').replaceAll(_whitespacePattern, ' ').trim();
  if (onlineQuery.isEmpty) return null;

  final cacheKey = onlineQuery.toLowerCase();
  final eligibleForOnline = !isArtist &&
      onlineQuery.length >= 2 &&
      onlineQuery.length <= 500 &&
      _asciiLetterPattern.hasMatch(onlineQuery);

  return PromptTranslationSegment(
    start: start,
    end: end,
    rawText: rawText,
    catalogKey: catalogKey,
    onlineQuery: onlineQuery,
    cacheKey: cacheKey,
    isArtist: isArtist,
    eligibleForOnline: eligibleForOnline,
  );
}

/// Keeps catalog translations concise when multiple synonyms make a label wide.
String compactTagTranslation(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.length <= 12) return trimmed;
  final parts = trimmed.split(_translationPartSplitPattern);
  for (final part in parts) {
    final candidate = part.trim();
    if (candidate.isNotEmpty) return candidate;
  }
  return trimmed;
}

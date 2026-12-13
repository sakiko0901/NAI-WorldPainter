import 'dart:math' as math;

import 'package:flutter/services.dart';

/// A protected UTF-16 range `[start, end)` inside a prompt field.
class ProtectedPromptRange {
  const ProtectedPromptRange({
    required this.start,
    required this.end,
    required this.text,
  });

  final int start;
  final int end;
  final String text;

  int get length => end - start;
  TextRange get textRange => TextRange(start: start, end: end);

  ProtectedPromptRange shift(int delta) => ProtectedPromptRange(
        start: start + delta,
        end: end + delta,
        text: text,
      );

  Map<String, dynamic> toJson() => {
        'start': start,
        'end': end,
        'text': text,
      };

  static ProtectedPromptRange? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final start = raw['start'];
    final end = raw['end'];
    final text = raw['text'];
    if (start is! int || end is! int || text is! String) return null;
    if (start < 0 || end <= start || text.isEmpty) return null;
    return ProtectedPromptRange(start: start, end: end, text: text);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ProtectedPromptRange &&
          other.start == start &&
          other.end == end &&
          other.text == text;

  @override
  int get hashCode => Object.hash(start, end, text);
}

/// Clamps, sorts, and merges overlapping or adjacent protected ranges.
List<ProtectedPromptRange> normalizeProtectedRanges(
  String source,
  Iterable<TextRange> ranges,
) {
  if (source.isEmpty) return const [];
  final raw = <TextRange>[];
  for (final range in ranges) {
    if (!range.isValid) continue;
    final start = range.start.clamp(0, source.length);
    final end = range.end.clamp(0, source.length);
    if (start < end) {
      raw.add(TextRange(start: start, end: end));
    }
  }
  if (raw.isEmpty) return const [];

  raw.sort(
    (a, b) => a.start != b.start
        ? a.start.compareTo(b.start)
        : a.end.compareTo(b.end),
  );

  final merged = <ProtectedPromptRange>[];
  var curStart = raw.first.start;
  var curEnd = raw.first.end;
  for (var i = 1; i < raw.length; i++) {
    final next = raw[i];
    if (next.start <= curEnd) {
      if (next.end > curEnd) curEnd = next.end;
    } else {
      merged.add(ProtectedPromptRange(
        start: curStart,
        end: curEnd,
        text: source.substring(curStart, curEnd),
      ));
      curStart = next.start;
      curEnd = next.end;
    }
  }
  merged.add(ProtectedPromptRange(
    start: curStart,
    end: curEnd,
    text: source.substring(curStart, curEnd),
  ));
  return List.unmodifiable(merged);
}

/// Adds [added] to [existing] and merges any overlap.
List<ProtectedPromptRange> addProtectedRange(
  String source,
  List<ProtectedPromptRange> existing,
  TextRange added,
) {
  if (!added.isValid || added.isCollapsed) return existing;
  return normalizeProtectedRanges(source, [
    for (final range in existing) range.textRange,
    added,
  ]);
}

/// Removes the protected range at [index].
List<ProtectedPromptRange> removeProtectedRangeAt(
  List<ProtectedPromptRange> existing,
  int index,
) {
  if (index < 0 || index >= existing.length) return existing;
  return List.unmodifiable([
    for (var i = 0; i < existing.length; i++)
      if (i != index) existing[i],
  ]);
}

/// Reconciles protected ranges across programmatic updates or draft loads.
List<ProtectedPromptRange> reconcileProtectedRanges(
  String oldText,
  String newText,
  List<ProtectedPromptRange> existing,
) {
  if (existing.isEmpty || newText.isEmpty) return const [];

  if (oldText == newText) {
    final valid = <TextRange>[];
    for (final range in existing) {
      if (range.start >= 0 &&
          range.end <= newText.length &&
          range.start < range.end &&
          newText.substring(range.start, range.end) == range.text) {
        valid.add(range.textRange);
      }
    }
    return normalizeProtectedRanges(newText, valid);
  }

  // Initial draft load or full external check: anchor exact saved spans.
  if (oldText.isEmpty) {
    final anchored = <TextRange>[];
    for (final range in existing) {
      if (range.start >= 0 &&
          range.end <= newText.length &&
          newText.substring(range.start, range.end) == range.text) {
        anchored.add(range.textRange);
      } else if (newText.startsWith(range.text)) {
        anchored.add(TextRange(start: 0, end: range.text.length));
      }
    }
    return normalizeProtectedRanges(newText, anchored);
  }

  final minLen = math.min(oldText.length, newText.length);
  var prefix = 0;
  while (prefix < minLen &&
      oldText.codeUnitAt(prefix) == newText.codeUnitAt(prefix)) {
    prefix++;
  }
  var suffix = 0;
  final maxSuffix = minLen - prefix;
  while (suffix < maxSuffix &&
      oldText.codeUnitAt(oldText.length - 1 - suffix) ==
          newText.codeUnitAt(newText.length - 1 - suffix)) {
    suffix++;
  }
  final editOldStart = prefix;
  final editOldEnd = oldText.length - suffix;
  final delta = newText.length - oldText.length;

  final reconciled = <TextRange>[];
  for (final range in existing) {
    if (range.end <= editOldStart) {
      if (range.end <= newText.length &&
          newText.substring(range.start, range.end) == range.text) {
        reconciled.add(range.textRange);
      }
    } else if (range.start >= editOldEnd) {
      final newStart = range.start + delta;
      final newEnd = range.end + delta;
      if (newStart >= 0 &&
          newEnd <= newText.length &&
          newText.substring(newStart, newEnd) == range.text) {
        reconciled.add(TextRange(start: newStart, end: newEnd));
      }
    } else if (range.start == 0 && newText.startsWith(range.text)) {
      reconciled.add(TextRange(start: 0, end: range.text.length));
    }
  }
  return normalizeProtectedRanges(newText, reconciled);
}

class PromptProtectionEditResult {
  const PromptProtectionEditResult({
    required this.value,
    required this.ranges,
    required this.protectedRetained,
  });

  final TextEditingValue value;
  final List<ProtectedPromptRange> ranges;
  final bool protectedRetained;
}

/// Enforces protected prompt ranges on interactive edits.
///
/// Select-All + Delete / Replace preserves all protected ranges verbatim and
/// adjusts subsequent ranges and caret position cleanly without duplication.
PromptProtectionEditResult enforceProtectedEdit(
  TextEditingValue oldValue,
  TextEditingValue newValue,
  List<ProtectedPromptRange> protectedRanges,
) {
  if (protectedRanges.isEmpty || oldValue.text == newValue.text) {
    return PromptProtectionEditResult(
      value: newValue,
      ranges: protectedRanges,
      protectedRetained: false,
    );
  }

  final oldText = oldValue.text;
  final newText = newValue.text;
  final normalized = normalizeProtectedRanges(
    oldText,
    protectedRanges.map((r) => r.textRange),
  );
  if (normalized.isEmpty) {
    return PromptProtectionEditResult(
      value: newValue,
      ranges: const [],
      protectedRetained: false,
    );
  }

  var maxPrefix = math.min(oldText.length, newText.length);
  if (oldValue.selection.isValid) {
    maxPrefix = math.min(maxPrefix, oldValue.selection.start);
  }
  if (newValue.selection.isValid) {
    maxPrefix = math.min(maxPrefix, newValue.selection.start);
  }
  var prefix = 0;
  while (prefix < maxPrefix &&
      oldText.codeUnitAt(prefix) == newText.codeUnitAt(prefix)) {
    prefix++;
  }

  var maxSuffix = math.min(oldText.length - prefix, newText.length - prefix);
  if (oldValue.selection.isValid) {
    maxSuffix = math.min(maxSuffix, oldText.length - oldValue.selection.end);
  }
  if (newValue.selection.isValid && newValue.selection.isCollapsed) {
    maxSuffix = math.min(maxSuffix, newText.length - newValue.selection.end);
  }
  var suffix = 0;
  while (suffix < maxSuffix &&
      oldText.codeUnitAt(oldText.length - 1 - suffix) ==
          newText.codeUnitAt(newText.length - 1 - suffix)) {
    suffix++;
  }

  final diffOldStart = prefix;
  final diffOldEnd = oldText.length - suffix;
  final diffNewEnd = newText.length - suffix;
  final inserted = newText.substring(diffOldStart, diffNewEnd);
  final delta = newText.length - oldText.length;

  final isPureInsertion = diffOldStart == diffOldEnd;
  if (isPureInsertion) {
    for (final range in normalized) {
      if (diffOldStart > range.start && diffOldStart < range.end) {
        return PromptProtectionEditResult(
          value: oldValue,
          ranges: normalized,
          protectedRetained: true,
        );
      }
    }
    final shifted = [
      for (final range in normalized)
        range.start >= diffOldEnd ? range.shift(delta) : range,
    ];
    return PromptProtectionEditResult(
      value: newValue,
      ranges: List.unmodifiable(shifted),
      protectedRetained: false,
    );
  }

  final overlapped = <ProtectedPromptRange>[
    for (final range in normalized)
      if (range.start < diffOldEnd && range.end > diffOldStart) range,
  ];
  if (overlapped.isEmpty) {
    final shifted = [
      for (final range in normalized)
        range.start >= diffOldEnd ? range.shift(delta) : range,
    ];
    return PromptProtectionEditResult(
      value: newValue,
      ranges: List.unmodifiable(shifted),
      protectedRetained: false,
    );
  }

  final windowStart = math.min(diffOldStart, overlapped.first.start);
  final windowEnd = math.max(diffOldEnd, overlapped.last.end);

  final buffer = StringBuffer();
  final updatedRanges = <ProtectedPromptRange>[];

  for (final range in normalized) {
    if (range.end <= windowStart) {
      updatedRanges.add(range);
    }
  }
  buffer.write(oldText.substring(0, windowStart));

  for (var i = 0; i < overlapped.length; i++) {
    final segmentText = overlapped[i].text;
    if (i > 0) {
      _appendBridgeIfNeeded(buffer, segmentText);
    }
    final start = buffer.length;
    buffer.write(segmentText);
    updatedRanges.add(ProtectedPromptRange(
      start: start,
      end: start + segmentText.length,
      text: segmentText,
    ));
  }

  if (inserted.isNotEmpty) {
    _appendBridgeIfNeeded(buffer, inserted);
    buffer.write(inserted);
  }

  final newCursor = buffer.length;
  final afterText = oldText.substring(windowEnd);
  final afterShift = buffer.length - windowEnd;
  buffer.write(afterText);

  for (final range in normalized) {
    if (range.start >= windowEnd) {
      updatedRanges.add(range.shift(afterShift));
    }
  }

  return PromptProtectionEditResult(
    value: TextEditingValue(
      text: buffer.toString(),
      selection: TextSelection.collapsed(offset: newCursor),
      composing: TextRange.empty,
    ),
    ranges: List.unmodifiable(updatedRanges),
    protectedRetained: true,
  );
}

void _appendBridgeIfNeeded(StringBuffer buffer, String nextPart) {
  if (buffer.isEmpty || nextPart.isEmpty) return;
  final soFar = buffer.toString();
  final last = soFar.codeUnitAt(soFar.length - 1);
  final first = nextPart.codeUnitAt(0);

  bool isWhitespace(int c) =>
      c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D;
  bool isDelimiter(int c) =>
      c == 0x2C || // ,
      c == 0xFF0C || // ，
      c == 0x3B || // ;
      c == 0xFF1B; // ；

  if (isWhitespace(last) || isWhitespace(first) || isDelimiter(first)) {
    return;
  }
  if (isDelimiter(last)) {
    buffer.write(' ');
  } else {
    buffer.write(', ');
  }
}

/// Formatter attached to `TextField.inputFormatters` to keep protected text
/// intact across Select-All Delete, Cut, Paste, or Backspace.
class PromptProtectionInputFormatter extends TextInputFormatter {
  PromptProtectionInputFormatter({
    required this.getRanges,
    required this.onRangesUpdated,
  });

  final List<ProtectedPromptRange> Function() getRanges;
  final void Function(
    String newText,
    List<ProtectedPromptRange> next, {
    required bool retained,
  }) onRangesUpdated;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final result = enforceProtectedEdit(oldValue, newValue, getRanges());
    onRangesUpdated(
      result.value.text,
      result.ranges,
      retained: result.protectedRetained,
    );
    return result.value;
  }
}

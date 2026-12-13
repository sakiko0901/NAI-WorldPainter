import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:nai_huishi/core/utils/prompt_protection.dart';

/// Editing-only weight colors and bold protected ranges.
/// never rewrites the prompt or IME composing range.
class EmphasisController extends TextEditingController {
  EmphasisController({super.text}) {
    enabled.addListener(_refresh);
  }
  static final enabled = ValueNotifier<bool>(false);
  bool numericEmphasisEnabled = true;
  List<ProtectedPromptRange> _protectedRanges = const [];

  List<ProtectedPromptRange> get protectedRanges => _protectedRanges;

  set protectedRanges(List<ProtectedPromptRange> value) {
    if (listEquals(_protectedRanges, value)) return;
    _protectedRanges = List.unmodifiable(value);
    notifyListeners();
  }

  static bool modelSupportsNumeric(String model) =>
      RegExp(r'^nai-(?:diffusion-|v)[45](?:[-.]|$)', caseSensitive: false)
          .hasMatch(model);
  void _refresh() => notifyListeners();
  @override
  void dispose() {
    enabled.removeListener(_refresh);
    super.dispose();
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final activeProtected = <ProtectedPromptRange>[
      for (final range in _protectedRanges)
        if (range.start >= 0 &&
            range.end <= text.length &&
            range.start < range.end &&
            range.length == range.text.length &&
            text.startsWith(range.text, range.start))
          range,
    ];

    if (!enabled.value && activeProtected.isEmpty) {
      return super.buildTextSpan(
          context: context, style: style, withComposing: withComposing);
    }

    if (enabled.value &&
        activeProtected.isEmpty &&
        withComposing &&
        value.composing.isValid &&
        !value.composing.isCollapsed) {
      return super.buildTextSpan(
          context: context, style: style, withComposing: withComposing);
    }

    if (enabled.value && activeProtected.isEmpty) {
      return TextSpan(
        style: style,
        children: emphasisSpans(text, numericEnabled: numericEmphasisEnabled),
      );
    }

    final composingRange = (withComposing &&
            value.composing.isValid &&
            !value.composing.isCollapsed)
        ? value.composing
        : null;

    final emphasisEntries = <_StyledRange>[];
    if (enabled.value) {
      var cursor = 0;
      for (final span
          in emphasisSpans(text, numericEnabled: numericEmphasisEnabled)) {
        final segment = span.text ?? '';
        if (segment.isEmpty) continue;
        final end = cursor + segment.length;
        final bg = span.style?.backgroundColor;
        if (bg != null) {
          emphasisEntries.add(_StyledRange(cursor, end, bg));
        }
        cursor = end;
      }
    }

    final boundaries = <int>{0, text.length};
    for (final range in activeProtected) {
      boundaries.add(range.start);
      boundaries.add(range.end);
    }
    for (final entry in emphasisEntries) {
      boundaries.add(entry.start);
      boundaries.add(entry.end);
    }
    if (composingRange != null) {
      boundaries.add(composingRange.start.clamp(0, text.length));
      boundaries.add(composingRange.end.clamp(0, text.length));
    }

    final points = boundaries.toList()..sort();
    var emphasisIndex = 0;
    final children = <InlineSpan>[];
    for (var i = 0; i + 1 < points.length; i++) {
      final a = points[i];
      final b = points[i + 1];
      if (a >= b) continue;

      final isProtected =
          activeProtected.any((r) => a >= r.start && b <= r.end);
      // Both the slice boundaries and the syntax spans are in text order.
      while (emphasisIndex < emphasisEntries.length &&
          emphasisEntries[emphasisIndex].end <= a) {
        emphasisIndex++;
      }
      final emphasisBg = emphasisIndex < emphasisEntries.length &&
              emphasisEntries[emphasisIndex].start <= a
          ? emphasisEntries[emphasisIndex].background
          : null;
      final isComposing = composingRange != null &&
          a >= composingRange.start &&
          b <= composingRange.end;

      TextStyle? sliceStyle;
      if (isProtected || emphasisBg != null || isComposing) {
        sliceStyle = TextStyle(
          fontWeight: isProtected ? FontWeight.w700 : null,
          backgroundColor: emphasisBg,
          decoration: isComposing ? TextDecoration.underline : null,
        );
      }

      children.add(
        TextSpan(
          text: text.substring(a, b),
          style: sliceStyle,
        ),
      );
    }

    return TextSpan(style: style, children: children);
  }
}

class _StyledRange {
  const _StyledRange(this.start, this.end, this.background);

  final int start;
  final int end;
  final Color background;
}

// Match the weight transitions in NAI Launcher's NaiSyntaxController.
final _emphasisTokens = RegExp(
  r'/\*[\s\S]*?(?:\*/|$)|(?:-?(?:\d+(?:\.\d*)?|\.\d+)|-\.?|\.)?::|[{}\[\]]',
);

List<TextSpan> emphasisSpans(String text, {bool numericEnabled = true}) {
  final spans = <TextSpan>[];
  var weight = 1.0;
  var cursor = 0;

  Color? weightColor() {
    final difference = (weight - 1).abs();
    if (difference < 0.01) return null;
    final strength = (difference / (weight > 0 ? 1 : .5)).clamp(0.0, 1.0);
    final alpha = (40 * (.2 + .4 * strength)).round() / 40;
    return (weight > 1 ? const Color(0xffed5807) : const Color(0xff079ced))
        .withValues(alpha: alpha);
  }

  void add(String segment, Color? background) {
    if (segment.isEmpty) return;
    spans.add(TextSpan(
      text: segment,
      style: background == null ? null : TextStyle(backgroundColor: background),
    ));
  }

  for (final match in _emphasisTokens.allMatches(text)) {
    final token = match[0]!;
    if (token.endsWith('::') && !token.startsWith('/*') && !numericEnabled) {
      continue;
    }
    add(text.substring(cursor, match.start), weightColor());
    cursor = match.end;
    if (token.startsWith('/*')) {
      add(token, null);
    } else if (token.endsWith('::')) {
      final number = token.substring(0, token.length - 2);
      weight = number.isEmpty ? 1 : double.tryParse(number) ?? 0;
      add(token, weight == 1 ? const Color(0x807acc29) : weightColor());
    } else {
      weight = token == '{' || token == ']' ? weight * 1.05 : weight / 1.05;
      add(token, weightColor());
    }
  }
  add(text.substring(cursor), weightColor());
  return spans;
}

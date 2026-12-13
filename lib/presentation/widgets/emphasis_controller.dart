import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:nai_huishi/core/utils/prompt_protection.dart';

/// Editing-only colors and protected-range bold/highlight styling;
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
            text.substring(range.start, range.end) == range.text)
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
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final baseColor = style?.color ?? colors.onSurface;
    final protectedFg = Color.alphaBlend(
      colors.primary.withValues(alpha: isDark ? 0.36 : 0.28),
      baseColor,
    );
    final defaultProtectedBg = colors.primary.withValues(
      alpha: isDark ? 0.22 : 0.14,
    );

    final children = <InlineSpan>[];
    for (var i = 0; i + 1 < points.length; i++) {
      final a = points[i];
      final b = points[i + 1];
      if (a >= b) continue;

      final isProtected =
          activeProtected.any((r) => a >= r.start && b <= r.end);
      Color? emphasisBg;
      for (final entry in emphasisEntries) {
        if (a >= entry.start && b <= entry.end) {
          emphasisBg = entry.background;
          break;
        }
      }
      final isComposing = composingRange != null &&
          a >= composingRange.start &&
          b <= composingRange.end;

      TextStyle? sliceStyle;
      if (isProtected) {
        sliceStyle = TextStyle(
          fontWeight: FontWeight.w700,
          color: protectedFg,
          backgroundColor: emphasisBg ?? defaultProtectedBg,
          decoration: isComposing ? TextDecoration.underline : null,
        );
      } else if (emphasisBg != null || isComposing) {
        sliceStyle = TextStyle(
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

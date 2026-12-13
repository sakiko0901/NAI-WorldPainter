import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:nai_huishi/core/utils/prompt_translation_segments.dart';

/// Input geometry for one translated prompt segment across its wrapped lines.
class InlineTranslationCandidate {
  const InlineTranslationCandidate({
    required this.translation,
    required this.lineBoxes,
    required this.naturalWidth,
  });

  final String translation;
  final List<Rect> lineBoxes;
  final double naturalWidth;
}

/// Final paint coordinates and width budget for an interlinear label.
class InlineTranslationPlacement {
  const InlineTranslationPlacement({
    required this.text,
    required this.x,
    required this.y,
    required this.maxWidth,
    required this.rowIndex,
  });

  final String text;
  final double x;
  final double y;
  final double maxWidth;
  final int rowIndex;
}

class _VisualRow {
  _VisualRow(this.top, this.bottom);

  double top;
  double bottom;
}

class _AssignedCandidate {
  _AssignedCandidate(this.candidate, this.lineIndex, this.rowIndex);

  final InlineTranslationCandidate candidate;
  int lineIndex;
  int rowIndex;

  Rect get box => candidate.lineBoxes[lineIndex];
}

/// Computes non-overlapping, viewport-clipped placements for interlinear labels.
///
/// Multi-line segments automatically shift their Chinese label to line 2 when
/// line 1 is cramped and line 2 starts cleanly on the left with wider space.
List<InlineTranslationPlacement> layoutInlineTranslationLabels({
  required List<InlineTranslationCandidate> candidates,
  required double viewportWidth,
  required double viewportHeight,
  required double subLineHeight,
  double minX = 0.0,
  double gapX = 6.0,
  double minWidth = 14.0,
  double rowTolerance = 4.0,
}) {
  if (candidates.isEmpty || viewportWidth <= minWidth || viewportHeight <= 0) {
    return const [];
  }

  final rows = <_VisualRow>[];
  int rowIndexFor(Rect rect) {
    for (var i = 0; i < rows.length; i++) {
      if ((rect.top - rows[i].top).abs() <= rowTolerance) {
        rows[i].top = math.min(rows[i].top, rect.top);
        rows[i].bottom = math.max(rows[i].bottom, rect.bottom);
        return i;
      }
    }
    rows.add(_VisualRow(rect.top, rect.bottom));
    return rows.length - 1;
  }

  final assignments = <_AssignedCandidate>[];
  for (final candidate in candidates) {
    if (candidate.translation.trim().isEmpty || candidate.lineBoxes.isEmpty) {
      continue;
    }
    var anyVisible = false;
    for (final box in candidate.lineBoxes) {
      rowIndexFor(box);
      if (box.bottom + subLineHeight >= -subLineHeight &&
          box.top <= viewportHeight + subLineHeight) {
        anyVisible = true;
      }
    }
    if (!anyVisible) continue;
    assignments.add(
      _AssignedCandidate(
        candidate,
        0,
        rowIndexFor(candidate.lineBoxes.first),
      ),
    );
  }
  if (assignments.isEmpty) return const [];

  final byRow = <int, List<_AssignedCandidate>>{};
  for (final item in assignments) {
    byRow.putIfAbsent(item.rowIndex, () => []).add(item);
  }
  for (final list in byRow.values) {
    list.sort((a, b) => a.box.left.compareTo(b.box.left));
  }

  final maxRightEdge = math.max(minX + minWidth, viewportWidth - 2.0);

  double availableWidthFor(int rowIdx, Rect box, int ignoreIndex) {
    final row = byRow[rowIdx];
    if (row == null || row.isEmpty) {
      return maxRightEdge - math.max(minX, box.left);
    }
    final anchorX = math.max(minX, box.left);
    var rightBound = maxRightEdge;
    var hasNext = false;
    for (var i = 0; i < row.length; i++) {
      if (i == ignoreIndex) continue;
      final otherX = math.max(minX, row[i].box.left);
      if (otherX > anchorX + 0.5 && otherX < rightBound) {
        rightBound = otherX;
        hasNext = true;
      }
    }
    return rightBound - anchorX - (hasNext ? gapX : 0.0);
  }

  for (final item in assignments) {
    if (item.candidate.lineBoxes.length < 2) continue;
    final box0 = item.candidate.lineBoxes[0];
    final box1 = item.candidate.lineBoxes[1];
    final row0 = rowIndexFor(box0);
    final row1 = rowIndexFor(box1);
    if (row1 == row0) continue;

    final list0 = byRow[row0] ?? const [];
    final idx0 = list0.indexOf(item);
    final avail0 = availableWidthFor(row0, box0, idx0);
    if (avail0 >= item.candidate.naturalWidth || avail0 >= viewportWidth * 0.45) {
      continue;
    }

    if (box1.left >= box0.left) continue;
    final row1Items = byRow[row1] ?? const [];
    final x1 = math.max(minX, box1.left);
    final collidesEarlierOnRow1 = row1Items.any((other) {
      final otherX = math.max(minX, other.box.left);
      return otherX <= x1 + gapX && (x1 - otherX) < (minWidth + gapX);
    });
    if (collidesEarlierOnRow1) continue;

    final avail1 = availableWidthFor(row1, box1, -1);
    if (avail1 >= math.max(minWidth, avail0 * 1.4)) {
      byRow[row0]?.remove(item);
      item.lineIndex = 1;
      item.rowIndex = row1;
      byRow.putIfAbsent(row1, () => []).add(item);
      byRow[row1]!.sort((a, b) => a.box.left.compareTo(b.box.left));
    }
  }

  final placements = <InlineTranslationPlacement>[];
  final sortedRows = byRow.keys.toList()..sort();
  for (final rowIdx in sortedRows) {
    final row = byRow[rowIdx]!;
    if (row.isEmpty) continue;
    row.sort((a, b) => a.box.left.compareTo(b.box.left));

    for (var i = 0; i < row.length; i++) {
      final item = row[i];
      final box = item.box;
      final y = box.bottom + 1.5;
      if (y + subLineHeight < 0 || box.top > viewportHeight) continue;

      final x = math.max(minX, box.left);
      final rightBound = (i + 1 < row.length)
          ? (math.max(minX, row[i + 1].box.left) - gapX)
          : maxRightEdge;
      final maxWidth = rightBound - x;
      if (maxWidth < minWidth) continue;

      placements.add(
        InlineTranslationPlacement(
          text: item.candidate.translation,
          x: x,
          y: y,
          maxWidth: maxWidth,
          rowIndex: rowIdx,
        ),
      );
    }
  }

  return placements;
}

/// Groups selection boxes returned by [RenderEditable] into one bounding rect
/// per visual line.
List<Rect> mergeEditableBoxesByLine(
  List<TextBox> boxes, {
  double rowTolerance = 4.0,
}) {
  if (boxes.isEmpty) return const [];
  final merged = <Rect>[];
  for (final box in boxes) {
    final rect = box.toRect();
    if (rect.width <= 0.5 && rect.height <= 0.5) continue;
    var matched = false;
    for (var i = 0; i < merged.length; i++) {
      if ((rect.top - merged[i].top).abs() <= rowTolerance) {
        merged[i] = merged[i].expandToInclude(rect);
        matched = true;
        break;
      }
    }
    if (!matched) {
      merged.add(rect);
    }
  }
  merged.sort((a, b) => a.top.compareTo(b.top));
  return merged;
}

/// Finds the first [RenderEditable] descendant under [node].
RenderEditable? findRenderEditable(RenderObject? node) {
  if (node is RenderEditable) return node;
  RenderEditable? result;
  node?.visitChildren((child) {
    result ??= findRenderEditable(child);
  });
  return result;
}

/// Live snapshot read by [PromptInlineTranslationPainter] during repaint.
class PromptInlineTranslationSnapshot {
  const PromptInlineTranslationSnapshot({
    this.sourceText = '',
    this.segments = const [],
    this.translations = const {},
  });

  final String sourceText;
  final List<PromptTranslationSegment> segments;
  final Map<String, String> translations;
}

/// Paints Chinese translations directly underneath English prompt segments
/// without mutating the underlying [TextEditingController].
class PromptInlineTranslationPainter extends CustomPainter {
  PromptInlineTranslationPainter({
    required Listenable repaint,
    required this.anchorKey,
    required this.controller,
    required this.scrollController,
    required this.stateListenable,
    required this.baseFontSize,
    required this.extraLineHeight,
    this.runHeight = 1.35,
    required this.subFontSize,
    required this.labelColor,
    required this.textScaler,
    this.fontFamily,
  }) : super(repaint: repaint);

  final GlobalKey anchorKey;
  final TextEditingController controller;
  final ScrollController scrollController;
  final ValueListenable<PromptInlineTranslationSnapshot> stateListenable;
  final double baseFontSize;
  final double extraLineHeight;
  final double runHeight;
  final double subFontSize;
  final Color labelColor;
  final TextScaler textScaler;
  final String? fontFamily;

  // RenderEditable already knows the visual lines, including wrapping, scroll
  // offset and mixed text directions. Keep a margin for labels below a line.
  TextRange _visibleRange(RenderEditable editable, double labelHeight) {
    final margin = editable.preferredLineHeight + labelHeight;
    TextSelection lineAt(double y) => editable.getLineAtOffset(
          editable.getPositionForPoint(
            editable.localToGlobal(Offset(editable.size.width / 2, y)),
          ),
        );
    return TextRange(
      start: lineAt(-margin).start,
      end: lineAt(editable.size.height + margin).end,
    );
  }

  // Segments are in source order. Include a wrapped segment that begins
  // before the visible range but ends inside or beyond it.
  int _firstIntersecting(List<PromptTranslationSegment> segments, int start) {
    var low = 0;
    var high = segments.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (segments[mid].end <= start) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final state = stateListenable.value;
    if (state.segments.isEmpty ||
        state.translations.isEmpty ||
        state.sourceText != controller.text) {
      return;
    }

    final anchor = anchorKey.currentContext?.findRenderObject();
    final editable = findRenderEditable(anchor);
    if (anchor is! RenderBox ||
        !anchor.attached ||
        !anchor.hasSize ||
        editable == null ||
        !editable.attached ||
        !editable.hasSize) {
      return;
    }

    final textLength = controller.text.length;
    final subStyle = TextStyle(
      fontSize: subFontSize,
      height: 1.15,
      fontWeight: FontWeight.w500,
      color: labelColor,
      fontFamily: fontFamily,
    );
    final subLineHeight = textScaler.scale(subFontSize) * 1.2;
    final scaledBase = textScaler.scale(baseFontSize);
    final halfExtra = scaledBase * extraLineHeight / 2.0;

    final scroll = scrollController.positions.lastOrNull;
    final scrollable = scroll != null &&
        scroll.hasContentDimensions &&
        scroll.maxScrollExtent > scroll.minScrollExtent;
    final visible = scrollable ? _visibleRange(editable, subLineHeight) : null;
    final first =
        visible == null ? 0 : _firstIntersecting(state.segments, visible.start);
    final candidates = <InlineTranslationCandidate>[];
    for (var i = first; i < state.segments.length; i++) {
      final segment = state.segments[i];
      if (visible != null && segment.start >= visible.end) break;
      if (segment.end > textLength) continue;
      final translation = state.translations[segment.cacheKey];
      if (translation == null || translation.isEmpty) continue;

      List<TextBox> rawBoxes;
      try {
        rawBoxes = editable.getBoxesForSelection(
          TextSelection(baseOffset: segment.start, extentOffset: segment.end),
        );
      } catch (_) {
        continue;
      }

      final rawLines = mergeEditableBoxesByLine(rawBoxes);
      if (rawLines.isEmpty) continue;
      final lineBoxes = [
        for (final rect in rawLines)
          extraLineHeight > 0 && rect.height >= scaledBase * (runHeight + 0.35)
              ? Rect.fromLTRB(
                  rect.left,
                  rect.top,
                  rect.right,
                  math.max(rect.top + scaledBase, rect.bottom - halfExtra),
                )
              : rect,
      ];

      // Only a wrapped tag has a choice of rows. Single-line labels need
      // just the final width-constrained layout when painted.
      var naturalWidth = 0.0;
      if (lineBoxes.length > 1) {
        final measurer = TextPainter(
          text: TextSpan(text: translation, style: subStyle),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          textScaler: textScaler,
        )..layout();
        naturalWidth = measurer.width;
        measurer.dispose();
      }

      candidates.add(
        InlineTranslationCandidate(
          translation: translation,
          lineBoxes: lineBoxes,
          naturalWidth: naturalWidth,
        ),
      );
    }

    if (candidates.isEmpty) return;

    final editableOrigin = editable.localToGlobal(Offset.zero, ancestor: anchor);
    final atBottom = !scrollable || scroll.extentAfter <= 1.0;
    final bottomBleed = atBottom ? subLineHeight + 2.0 : 0.0;
    final viewportHeight = editable.size.height + bottomBleed;

    final placements = layoutInlineTranslationLabels(
      candidates: candidates,
      viewportWidth: editable.size.width,
      viewportHeight: viewportHeight,
      subLineHeight: subLineHeight,
    );
    if (placements.isEmpty) return;

    final clipRect = (Offset.zero & size).intersect(
      Rect.fromLTWH(
        editableOrigin.dx,
        editableOrigin.dy,
        editable.size.width,
        viewportHeight,
      ),
    );
    if (clipRect.isEmpty) return;

    canvas.save();
    canvas.clipRect(clipRect);
    canvas.translate(editableOrigin.dx, editableOrigin.dy);

    for (final placement in placements) {
      final painter = TextPainter(
        text: TextSpan(text: placement.text, style: subStyle),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
        textScaler: textScaler,
      )..layout(maxWidth: placement.maxWidth);
      painter.paint(canvas, Offset(placement.x, placement.y));
      painter.dispose();
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant PromptInlineTranslationPainter oldDelegate) =>
      oldDelegate.stateListenable != stateListenable ||
      oldDelegate.baseFontSize != baseFontSize ||
      oldDelegate.extraLineHeight != extraLineHeight ||
      oldDelegate.runHeight != runHeight ||
      oldDelegate.subFontSize != subFontSize ||
      oldDelegate.labelColor != labelColor ||
      oldDelegate.textScaler != textScaler ||
      oldDelegate.fontFamily != fontFamily;
}

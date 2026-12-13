import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Split & localized actions for the prompt editor's selection context menu.
@immutable
class PromptContextMenuSplit {
  const PromptContextMenuSplit({
    required this.primary,
    required this.secondary,
  });

  final List<ContextMenuButtonItem> primary;
  final List<ContextMenuButtonItem> secondary;
}

const Map<String, String> _customProcessTextLabelsZh = <String, String>{
  'web search': '网页搜索',
  'search web': '网页搜索',
  'search': '搜索',
  'translate': '翻译',
  'read aloud': '朗读',
  'speak': '朗读',
  'dictionary': '词典',
  'define': '词典',
  'look up': '查询',
  'autofill': '自动填充',
  'cut': '剪切',
  'copy': '复制',
  'paste': '粘贴',
  'select all': '全选',
  'process text': '文本处理',
  'scan text': '扫描文本',
};

bool _isShareAction(ContextMenuButtonItem item) {
  if (item.type == ContextMenuButtonType.share) return true;
  if (item.type != ContextMenuButtonType.custom) return false;
  final normalized = (item.label ?? '').trim().toLowerCase();
  return normalized == 'share' ||
      normalized == 'share...' ||
      normalized == 'share…' ||
      normalized == '分享';
}

String? _localizedActionLabel(ContextMenuButtonItem item) {
  switch (item.type) {
    case ContextMenuButtonType.cut:
      return '剪切';
    case ContextMenuButtonType.copy:
      return '复制';
    case ContextMenuButtonType.paste:
      return '粘贴';
    case ContextMenuButtonType.selectAll:
      return '全选';
    case ContextMenuButtonType.delete:
      return '删除';
    case ContextMenuButtonType.lookUp:
      return '查询';
    case ContextMenuButtonType.searchWeb:
      return '网页搜索';
    case ContextMenuButtonType.liveTextInput:
      return '扫描文本';
    case ContextMenuButtonType.share:
      return null;
    case ContextMenuButtonType.custom:
      final raw = (item.label ?? '').trim();
      if (raw.isEmpty) return null;
      return _customProcessTextLabelsZh[raw.toLowerCase()] ?? raw;
  }
}

/// Filters out `Share`/`取消保护`, translates all remaining items to Chinese,
/// and enforces row-1 order:
/// - partial selection: `剪切`, `复制`, `粘贴`, `全选`, `提示词保护` (+ `⋮`)
/// - select all: `剪切`, `复制`, `粘贴`, `提示词保护` (+ `⋮`)
PromptContextMenuSplit splitPromptContextMenuButtonItems({
  required List<ContextMenuButtonItem> platformItems,
  required bool canProtect,
  VoidCallback? onProtect,
  required bool showRelated,
  VoidCallback? onLoadRelated,
}) {
  ContextMenuButtonItem? cutItem;
  ContextMenuButtonItem? copyItem;
  ContextMenuButtonItem? pasteItem;
  ContextMenuButtonItem? selectAllItem;
  final secondary = <ContextMenuButtonItem>[
    if (showRelated && onLoadRelated != null)
      ContextMenuButtonItem(
        label: '相关标签',
        onPressed: onLoadRelated,
      ),
  ];

  for (final item in platformItems) {
    if (_isShareAction(item)) continue;
    final label = _localizedActionLabel(item);
    if (label == null || label == '取消保护' || label == '保护提示词' || label == '提示词保护') {
      continue;
    }
    final localized = ContextMenuButtonItem(
      type: item.type,
      label: label,
      onPressed: item.onPressed,
    );
    switch (item.type) {
      case ContextMenuButtonType.cut:
        cutItem ??= localized;
      case ContextMenuButtonType.copy:
        copyItem ??= localized;
      case ContextMenuButtonType.paste:
        pasteItem ??= localized;
      case ContextMenuButtonType.selectAll:
        selectAllItem ??= localized;
      case ContextMenuButtonType.delete:
      case ContextMenuButtonType.lookUp:
      case ContextMenuButtonType.searchWeb:
      case ContextMenuButtonType.liveTextInput:
      case ContextMenuButtonType.custom:
        secondary.add(localized);
      case ContextMenuButtonType.share:
        break;
    }
  }

  final primary = <ContextMenuButtonItem>[
    if (cutItem != null) cutItem,
    if (copyItem != null) copyItem,
    if (pasteItem != null) pasteItem,
    if (selectAllItem != null) selectAllItem,
    if (canProtect && onProtect != null)
      ContextMenuButtonItem(
        label: '提示词保护',
        onPressed: onProtect,
      ),
  ];

  return PromptContextMenuSplit(
    primary: primary,
    secondary: secondary,
  );
}

const double _kToolbarHeight = 44.0;
const double _kToolbarContentDistance = 8.0;

/// Android Material selection toolbar that renders [primaryItems] on the main
/// bar and keeps [secondaryItems] tucked behind the `⋮` overflow menu.
class PromptSelectionToolbar extends StatefulWidget {
  const PromptSelectionToolbar({
    super.key,
    required this.anchors,
    required this.primaryItems,
    required this.secondaryItems,
  });

  final TextSelectionToolbarAnchors anchors;
  final List<ContextMenuButtonItem> primaryItems;
  final List<ContextMenuButtonItem> secondaryItems;

  @override
  State<PromptSelectionToolbar> createState() => _PromptSelectionToolbarState();
}

class _PromptSelectionToolbarState extends State<PromptSelectionToolbar> {
  bool _overflowOpen = false;
  UniqueKey _containerKey = UniqueKey();

  static bool _sameSignature(
    List<ContextMenuButtonItem> a,
    List<ContextMenuButtonItem> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].type != b[i].type || a[i].label != b[i].label) return false;
    }
    return true;
  }

  @override
  void didUpdateWidget(covariant PromptSelectionToolbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_sameSignature(oldWidget.primaryItems, widget.primaryItems) ||
        !_sameSignature(oldWidget.secondaryItems, widget.secondaryItems)) {
      _overflowOpen = false;
      _containerKey = UniqueKey();
    }
  }

  static Color _containerColor(ColorScheme colorScheme) {
    final isDefaultSurface = switch (colorScheme.brightness) {
      Brightness.light =>
        identical(ThemeData().colorScheme.surface, colorScheme.surface),
      Brightness.dark =>
        identical(ThemeData.dark().colorScheme.surface, colorScheme.surface),
    };
    if (!isDefaultSurface) {
      return colorScheme.surface;
    }
    return switch (colorScheme.brightness) {
      Brightness.light => const Color(0xffffffff),
      Brightness.dark => const Color(0xff424242),
    };
  }

  @override
  Widget build(BuildContext context) {
    if (widget.primaryItems.isEmpty && widget.secondaryItems.isEmpty) {
      return const SizedBox.shrink();
    }

    final secondaryAnchor = widget.anchors.secondaryAnchor ?? widget.anchors.primaryAnchor;
    final anchorAbovePadded =
        widget.anchors.primaryAnchor - const Offset(0.0, _kToolbarContentDistance);
    final anchorBelowPadded = secondaryAnchor +
        const Offset(0.0, TextSelectionToolbar.kToolbarContentDistanceBelow);

    const screenPadding = CupertinoTextSelectionToolbar.kToolbarScreenPadding;
    final paddingAbove = MediaQuery.paddingOf(context).top + screenPadding;
    final availableHeight =
        anchorAbovePadded.dy - _kToolbarContentDistance - paddingAbove;
    final fitsAbove = _kToolbarHeight <= availableHeight;
    final localAdjustment = Offset(screenPadding, paddingAbove);
    final textDirection = Directionality.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final labelLarge = theme.textTheme.labelLarge;
    final buttonTextStyle = TextStyle(
      fontFamily: labelLarge?.fontFamily,
      fontFamilyFallback: labelLarge?.fontFamilyFallback,
    );
    final hasSecondary = widget.secondaryItems.isNotEmpty;

    final children = <Widget>[
      Material(
        type: MaterialType.card,
        color: Colors.transparent,
        child: IconButton(
          key: _overflowOpen
              ? StandardComponentType.backButton.key
              : StandardComponentType.moreButton.key,
          style: IconButton.styleFrom(
            minimumSize: const Size(44, 44),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          icon: Icon(_overflowOpen ? Icons.arrow_back : Icons.more_vert),
          tooltip: _overflowOpen ? '返回' : '更多',
          onPressed: () {
            setState(() {
              _overflowOpen = !_overflowOpen;
            });
          },
        ),
      ),
      for (var i = 0; i < widget.primaryItems.length; i++)
        TextSelectionToolbarTextButton(
          padding: _overflowOpen
              ? const EdgeInsetsDirectional.only(start: 14.5, end: 14.5)
              : TextSelectionToolbarTextButton.getPadding(
                  i,
                  hasSecondary
                      ? widget.primaryItems.length + 1
                      : widget.primaryItems.length,
                ),
          onPressed: widget.primaryItems[i].onPressed,
          alignment: AlignmentDirectional.centerStart,
          child: Text(widget.primaryItems[i].label ?? '', style: buttonTextStyle),
        ),
      for (final item in widget.secondaryItems)
        TextSelectionToolbarTextButton(
          padding: const EdgeInsetsDirectional.only(start: 14.5, end: 14.5),
          onPressed: item.onPressed,
          alignment: AlignmentDirectional.centerStart,
          child: Text(item.label ?? '', style: buttonTextStyle),
        ),
    ];

    return Padding(
      padding: EdgeInsets.fromLTRB(
        screenPadding,
        paddingAbove,
        screenPadding,
        screenPadding,
      ),
      child: CustomSingleChildLayout(
        delegate: TextSelectionToolbarLayoutDelegate(
          anchorAbove: anchorAbovePadded - localAdjustment,
          anchorBelow: anchorBelowPadded - localAdjustment,
          fitsAbove: fitsAbove,
        ),
        child: _PromptToolbarTrailingEdgeAlign(
          key: _containerKey,
          overflowOpen: _overflowOpen,
          textDirection: textDirection,
          child: AnimatedSize(
            duration: const Duration(milliseconds: 140),
            child: Material(
              borderRadius: const BorderRadius.all(
                Radius.circular(_kToolbarHeight / 2),
              ),
              clipBehavior: Clip.antiAlias,
              color: _containerColor(colors),
              elevation: 1.0,
              type: MaterialType.card,
              child: _PromptToolbarItemsLayout(
                isAbove: fitsAbove,
                overflowOpen: _overflowOpen,
                textDirection: textDirection,
                primaryCount: widget.primaryItems.length,
                children: children,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PromptToolbarTrailingEdgeAlign extends SingleChildRenderObjectWidget {
  const _PromptToolbarTrailingEdgeAlign({
    super.key,
    required Widget super.child,
    required this.overflowOpen,
    required this.textDirection,
  });

  final bool overflowOpen;
  final TextDirection textDirection;

  @override
  _RenderPromptToolbarTrailingEdgeAlign createRenderObject(
    BuildContext context,
  ) =>
      _RenderPromptToolbarTrailingEdgeAlign(
        overflowOpen: overflowOpen,
        textDirection: textDirection,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderPromptToolbarTrailingEdgeAlign renderObject,
  ) {
    renderObject
      ..overflowOpen = overflowOpen
      ..textDirection = textDirection;
  }
}

class _RenderPromptToolbarTrailingEdgeAlign extends RenderProxyBox {
  _RenderPromptToolbarTrailingEdgeAlign({
    required bool overflowOpen,
    required TextDirection textDirection,
  })  : _overflowOpen = overflowOpen,
        _textDirection = textDirection;

  double? _closedWidth;
  bool _overflowOpen;
  bool get overflowOpen => _overflowOpen;
  set overflowOpen(bool value) {
    if (value == _overflowOpen) return;
    _overflowOpen = value;
    markNeedsLayout();
  }

  TextDirection _textDirection;
  TextDirection get textDirection => _textDirection;
  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! ToolbarItemsParentData) {
      child.parentData = ToolbarItemsParentData();
    }
  }

  @override
  void performLayout() {
    child!.layout(constraints.loosen(), parentUsesSize: true);
    if (!overflowOpen && _closedWidth == null) {
      _closedWidth = child!.size.width;
    }

    size = constraints.constrain(
      Size(
        _closedWidth == null || child!.size.width > _closedWidth!
            ? child!.size.width
            : _closedWidth!,
        child!.size.height,
      ),
    );

    final childParentData = child!.parentData! as ToolbarItemsParentData;
    childParentData.offset = Offset(
      textDirection == TextDirection.rtl ? 0.0 : size.width - child!.size.width,
      0.0,
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final childParentData = child!.parentData! as ToolbarItemsParentData;
    context.paintChild(child!, childParentData.offset + offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final childParentData = child!.parentData! as ToolbarItemsParentData;
    return result.addWithPaintOffset(
      offset: childParentData.offset,
      position: position,
      hitTest: (BoxHitTestResult result, Offset transformed) =>
          child!.hitTest(result, position: transformed),
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final childParentData = child.parentData! as ToolbarItemsParentData;
    transform.multiply(
      Matrix4.translationValues(
        childParentData.offset.dx,
        childParentData.offset.dy,
        0,
      ),
    );
    super.applyPaintTransform(child, transform);
  }
}

class _PromptToolbarItemsLayout extends MultiChildRenderObjectWidget {
  const _PromptToolbarItemsLayout({
    required this.isAbove,
    required this.overflowOpen,
    required this.textDirection,
    required this.primaryCount,
    required super.children,
  });

  final bool isAbove;
  final bool overflowOpen;
  final TextDirection textDirection;
  final int primaryCount;

  @override
  _RenderPromptToolbarItemsLayout createRenderObject(BuildContext context) =>
      _RenderPromptToolbarItemsLayout(
        isAbove: isAbove,
        overflowOpen: overflowOpen,
        textDirection: textDirection,
        primaryCount: primaryCount,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderPromptToolbarItemsLayout renderObject,
  ) {
    renderObject
      ..isAbove = isAbove
      ..overflowOpen = overflowOpen
      ..textDirection = textDirection
      ..primaryCount = primaryCount;
  }

  @override
  _PromptToolbarItemsLayoutElement createElement() =>
      _PromptToolbarItemsLayoutElement(this);
}

class _PromptToolbarItemsLayoutElement extends MultiChildRenderObjectElement {
  _PromptToolbarItemsLayoutElement(super.widget);

  static bool _shouldPaint(Element child) =>
      (child.renderObject!.parentData! as ToolbarItemsParentData).shouldPaint;

  @override
  void debugVisitOnstageChildren(ElementVisitor visitor) {
    children.where(_shouldPaint).forEach(visitor);
  }
}

class _RenderPromptToolbarItemsLayout extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, ToolbarItemsParentData> {
  _RenderPromptToolbarItemsLayout({
    required bool isAbove,
    required bool overflowOpen,
    required TextDirection textDirection,
    required int primaryCount,
  })  : _isAbove = isAbove,
        _overflowOpen = overflowOpen,
        _textDirection = textDirection,
        _primaryCount = primaryCount;

  bool _isAbove;
  bool get isAbove => _isAbove;
  set isAbove(bool value) {
    if (value == _isAbove) return;
    _isAbove = value;
    markNeedsLayout();
  }

  bool _overflowOpen;
  bool get overflowOpen => _overflowOpen;
  set overflowOpen(bool value) {
    if (value == _overflowOpen) return;
    _overflowOpen = value;
    markNeedsLayout();
  }

  TextDirection _textDirection;
  TextDirection get textDirection => _textDirection;
  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsLayout();
  }

  int _primaryCount;
  int get primaryCount => _primaryCount;
  set primaryCount(int value) {
    if (value == _primaryCount) return;
    _primaryCount = value;
    markNeedsLayout();
  }

  int _fittingPrimaryCount = 0;
  bool _hasOverflow = false;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! ToolbarItemsParentData) {
      child.parentData = ToolbarItemsParentData();
    }
  }

  bool _shouldPaintChild(int index) {
    if (index == 0) return _hasOverflow;
    if (index <= primaryCount) {
      return overflowOpen
          ? index > _fittingPrimaryCount
          : index <= _fittingPrimaryCount;
    }
    return overflowOpen;
  }

  @override
  void performLayout() {
    if (firstChild == null) {
      size = constraints.smallest;
      return;
    }

    final rowConstraints = BoxConstraints.loose(
      Size(constraints.maxWidth, _kToolbarHeight),
    );
    final navButton = firstChild!;
    navButton.layout(rowConstraints, parentUsesSize: true);

    final primaryChildren = <RenderBox>[];
    final secondaryChildren = <RenderBox>[];
    var i = 0;
    var child = childAfter(navButton);
    while (child != null) {
      i++;
      if (i <= primaryCount) {
        child.layout(rowConstraints, parentUsesSize: true);
        primaryChildren.add(child);
      } else {
        secondaryChildren.add(child);
      }
      child = childAfter(child);
    }

    final totalPrimaryWidth =
        primaryChildren.fold<double>(0.0, (sum, box) => sum + box.size.width);
    if (secondaryChildren.isEmpty &&
        totalPrimaryWidth <= rowConstraints.maxWidth) {
      _fittingPrimaryCount = primaryChildren.length;
      _hasOverflow = false;
    } else {
      final availableForPrimary =
          math.max(0.0, rowConstraints.maxWidth - navButton.size.width);
      var used = 0.0;
      var fitted = 0;
      for (final box in primaryChildren) {
        if (used + box.size.width <= availableForPrimary) {
          used += box.size.width;
          fitted++;
        } else {
          break;
        }
      }
      _fittingPrimaryCount = fitted;
      _hasOverflow =
          secondaryChildren.isNotEmpty || fitted < primaryChildren.length;
    }

    if (!overflowOpen) {
      size = _placeChildrenHorizontally(navButton);
      return;
    }

    for (final box in secondaryChildren) {
      box.layout(constraints.loosen(), parentUsesSize: true);
    }
    for (var idx = _fittingPrimaryCount; idx < primaryChildren.length; idx++) {
      primaryChildren[idx].layout(constraints.loosen(), parentUsesSize: true);
    }

    size = _placeChildrenVertically(navButton);
    _resizeOverflowChildren(navButton);
  }

  Size _placeChildrenHorizontally(RenderBox navButton) {
    final isRtl = textDirection == TextDirection.rtl;
    final contentItems = <RenderBox>[];
    var totalWidth = 0.0;
    var maxHeight = 0.0;

    var i = -1;
    visitChildren((RenderObject renderObjectChild) {
      final child = renderObjectChild as RenderBox;
      final pd = child.parentData! as ToolbarItemsParentData;
      i++;
      if (!_shouldPaintChild(i)) {
        pd.shouldPaint = false;
        return;
      }
      pd.shouldPaint = true;
      totalWidth += child.size.width;
      maxHeight = math.max(maxHeight, child.size.height);
      if (child != navButton) {
        contentItems.add(child);
      }
    });

    var currentX = 0.0;
    if (isRtl) {
      if (_hasOverflow) {
        final navPd = navButton.parentData! as ToolbarItemsParentData;
        navPd.offset = Offset.zero;
        currentX += navButton.size.width;
      }
      var rightEdge = totalWidth;
      for (final item in contentItems) {
        rightEdge -= item.size.width;
        final pd = item.parentData! as ToolbarItemsParentData;
        pd.offset = Offset(rightEdge, 0.0);
      }
    } else {
      for (final item in contentItems) {
        final pd = item.parentData! as ToolbarItemsParentData;
        pd.offset = Offset(currentX, 0.0);
        currentX += item.size.width;
      }
      if (_hasOverflow) {
        final navPd = navButton.parentData! as ToolbarItemsParentData;
        navPd.offset = Offset(currentX, 0.0);
      }
    }

    return Size(totalWidth, maxHeight);
  }

  Size _placeChildrenVertically(RenderBox navButton) {
    var currentY = 0.0;
    var maxWidth = 0.0;

    final navPd = navButton.parentData! as ToolbarItemsParentData;
    if (_shouldPaintChild(0)) {
      navPd.shouldPaint = true;
      if (!isAbove) {
        navPd.offset = Offset.zero;
        currentY += navButton.size.height;
        maxWidth = math.max(maxWidth, navButton.size.width);
      }
    } else {
      navPd.shouldPaint = false;
    }

    var i = -1;
    visitChildren((RenderObject renderObjectChild) {
      final child = renderObjectChild as RenderBox;
      final pd = child.parentData! as ToolbarItemsParentData;
      i++;
      if (renderObjectChild == navButton) return;
      if (!_shouldPaintChild(i)) {
        pd.shouldPaint = false;
        return;
      }
      pd.shouldPaint = true;
      pd.offset = Offset(0.0, currentY);
      currentY += child.size.height;
      maxWidth = math.max(maxWidth, child.size.width);
    });

    if (isAbove && navPd.shouldPaint) {
      navPd.offset = Offset(0.0, currentY);
      currentY += navButton.size.height;
      maxWidth = math.max(maxWidth, navButton.size.width);
    }

    return Size(maxWidth, currentY);
  }

  void _resizeOverflowChildren(RenderBox navButton) {
    visitChildren((RenderObject renderObjectChild) {
      final child = renderObjectChild as RenderBox;
      final pd = child.parentData! as ToolbarItemsParentData;
      if (renderObjectChild == navButton || !pd.shouldPaint) return;
      child.layout(
        BoxConstraints.tightFor(width: size.width),
        parentUsesSize: true,
      );
    });
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    visitChildren((RenderObject renderObjectChild) {
      final child = renderObjectChild as RenderBox;
      final pd = child.parentData! as ToolbarItemsParentData;
      if (!pd.shouldPaint) return;
      context.paintChild(child, pd.offset + offset);
    });
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    var child = lastChild;
    while (child != null) {
      final pd = child.parentData! as ToolbarItemsParentData;
      if (!pd.shouldPaint) {
        child = pd.previousSibling;
        continue;
      }
      final hit = result.addWithPaintOffset(
        offset: pd.offset,
        position: position,
        hitTest: (BoxHitTestResult result, Offset transformed) =>
            child!.hitTest(result, position: transformed),
      );
      if (hit) return true;
      child = pd.previousSibling;
    }
    return false;
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    visitChildren((RenderObject renderObjectChild) {
      final child = renderObjectChild as RenderBox;
      final pd = child.parentData! as ToolbarItemsParentData;
      if (pd.shouldPaint) {
        visitor(renderObjectChild);
      }
    });
  }
}

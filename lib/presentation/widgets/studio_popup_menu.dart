import 'package:flutter/material.dart';
import 'package:nai_huishi/presentation/app_theme.dart';

/// Inset divider matching [StudioPopupMenuButton] menu items.
const studioPopupMenuDivider = PopupMenuDivider(
  height: 10,
  thickness: 1,
  indent: 12,
  endIndent: 12,
);

/// Popup menu button configured with rounded menu corners, anti-aliased
/// clipping, and theme-matched borders/shadows.
class StudioPopupMenuButton<T> extends StatelessWidget {
  const StudioPopupMenuButton({
    super.key,
    required this.itemBuilder,
    this.initialValue,
    this.onOpened,
    this.onSelected,
    this.onCanceled,
    this.tooltip,
    this.elevation,
    this.shadowColor,
    this.surfaceTintColor = Colors.transparent,
    this.padding = const EdgeInsets.all(8.0),
    this.menuPadding,
    this.child,
    this.borderRadius,
    this.splashRadius,
    this.icon,
    this.iconSize,
    this.offset = Offset.zero,
    this.enabled = true,
    this.shape,
    this.color,
    this.iconColor,
    this.enableFeedback,
    this.constraints,
    this.position = PopupMenuPosition.under,
    this.clipBehavior = Clip.antiAlias,
    this.useRootNavigator = false,
    this.popUpAnimationStyle,
    this.routeSettings,
    this.style,
    this.requestFocus,
  }) : assert(
          !(child != null && icon != null),
          'You can only pass [child] or [icon], not both.',
        );

  final PopupMenuItemBuilder<T> itemBuilder;
  final T? initialValue;
  final VoidCallback? onOpened;
  final PopupMenuItemSelected<T>? onSelected;
  final PopupMenuCanceled? onCanceled;
  final String? tooltip;
  final double? elevation;
  final Color? shadowColor;
  final Color? surfaceTintColor;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? menuPadding;
  final Widget? child;
  final BorderRadius? borderRadius;
  final double? splashRadius;
  final Widget? icon;
  final double? iconSize;
  final Offset offset;
  final bool enabled;
  final ShapeBorder? shape;
  final Color? color;
  final Color? iconColor;
  final bool? enableFeedback;
  final BoxConstraints? constraints;
  final PopupMenuPosition? position;
  final Clip clipBehavior;
  final bool useRootNavigator;
  final AnimationStyle? popUpAnimationStyle;
  final RouteSettings? routeSettings;
  final ButtonStyle? style;
  final bool? requestFocus;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final popupTheme = theme.popupMenuTheme;
    final glass = FrostedTheme.of(context);

    final resolvedShape = shape ??
        popupTheme.shape ??
        RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: glass.border),
        );

    return PopupMenuButton<T>(
      itemBuilder: itemBuilder,
      initialValue: initialValue,
      onOpened: onOpened,
      onSelected: onSelected,
      onCanceled: onCanceled,
      tooltip: tooltip,
      elevation: elevation ?? popupTheme.elevation,
      shadowColor: shadowColor ?? popupTheme.shadowColor,
      surfaceTintColor: surfaceTintColor ?? popupTheme.surfaceTintColor,
      padding: padding,
      menuPadding:
          menuPadding ?? popupTheme.menuPadding ?? const EdgeInsets.symmetric(vertical: 6),
      borderRadius: borderRadius ?? (child != null ? BorderRadius.circular(12) : null),
      splashRadius: splashRadius,
      icon: icon,
      iconSize: iconSize,
      offset: offset,
      enabled: enabled,
      shape: resolvedShape,
      color: color ?? popupTheme.color,
      iconColor: iconColor,
      enableFeedback: enableFeedback,
      constraints: constraints,
      position: position,
      clipBehavior: clipBehavior,
      useRootNavigator: useRootNavigator,
      popUpAnimationStyle: popUpAnimationStyle,
      routeSettings: routeSettings,
      style: style,
      requestFocus: requestFocus,
      child: child,
    );
  }
}

/// Popup menu item whose hover, focus, press, and active selection highlights
/// render inside an inset rounded rectangle rather than sharp box edges.
class StudioPopupMenuItem<T> extends PopupMenuItem<T> {
  const StudioPopupMenuItem({
    super.key,
    super.value,
    super.onTap,
    super.enabled = true,
    super.height = kMinInteractiveDimension,
    super.padding,
    super.textStyle,
    super.labelTextStyle,
    super.mouseCursor,
    this.selected = false,
    this.borderRadius = 10.0,
    this.itemMargin = const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    required super.child,
  });

  final bool selected;
  final double borderRadius;
  final EdgeInsetsGeometry itemMargin;

  @override
  PopupMenuItemState<T, StudioPopupMenuItem<T>> createState() =>
      _StudioPopupMenuItemState<T>();
}

class _StudioPopupMenuItemState<T>
    extends PopupMenuItemState<T, StudioPopupMenuItem<T>> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final popupMenuTheme = PopupMenuTheme.of(context);
    final states = <WidgetState>{
      if (!widget.enabled) WidgetState.disabled,
      if (widget.selected) WidgetState.selected,
    };

    final fallbackLabelStyle = theme.textTheme.labelLarge ?? const TextStyle();
    final baseStyle = theme.useMaterial3
        ? (widget.labelTextStyle?.resolve(states) ??
            popupMenuTheme.labelTextStyle?.resolve(states) ??
            fallbackLabelStyle.apply(
              color: widget.enabled
                  ? theme.colorScheme.onSurface
                  : theme.colorScheme.onSurface.withValues(alpha: 0.38),
            ))
        : (widget.textStyle ??
            popupMenuTheme.textStyle ??
            theme.textTheme.titleMedium ??
            const TextStyle());

    final style = (!widget.enabled && !theme.useMaterial3)
        ? baseStyle.copyWith(color: theme.disabledColor)
        : baseStyle;

    final innerPadding =
        widget.padding ?? const EdgeInsets.symmetric(horizontal: 10);
    final minHeight = (widget.height - 4).clamp(36.0, double.infinity);

    Widget item = AnimatedDefaultTextStyle(
      style: style,
      duration: kThemeChangeDuration,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: minHeight),
        child: Padding(
          padding: innerPadding,
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: buildChild(),
          ),
        ),
      ),
    );

    final isDark = theme.brightness == Brightness.dark;
    if (!widget.enabled) {
      item = IconTheme.merge(
        data: IconThemeData(opacity: isDark ? 0.5 : 0.38),
        child: item,
      );
    }

    final radius = BorderRadius.circular(widget.borderRadius);
    final selectedBg = widget.selected
        ? theme.colorScheme.onSurface.withValues(alpha: isDark ? 0.12 : 0.08)
        : Colors.transparent;
    final highlightColor = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : theme.colorScheme.onSurface.withValues(alpha: 0.10);
    final hoverColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : theme.colorScheme.onSurface.withValues(alpha: 0.06);
    final focusColor = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : theme.colorScheme.onSurface.withValues(alpha: 0.08);
    final splashColor = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : theme.colorScheme.onSurface.withValues(alpha: 0.08);

    return MergeSemantics(
      child: buildSemantics(
        child: Padding(
          padding: widget.itemMargin,
          child: Material(
            color: selectedBg,
            borderRadius: radius,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              borderRadius: radius,
              customBorder: RoundedRectangleBorder(borderRadius: radius),
              splashFactory: InkRipple.splashFactory,
              highlightColor: highlightColor,
              hoverColor: hoverColor,
              focusColor: focusColor,
              splashColor: splashColor,
              onTap: widget.enabled ? handleTap : null,
              canRequestFocus: widget.enabled,
              mouseCursor: widget.mouseCursor ??
                  popupMenuTheme.mouseCursor?.resolve(states) ??
                  (widget.enabled
                      ? SystemMouseCursors.click
                      : SystemMouseCursors.basic),
              child: ListTileTheme.merge(
                contentPadding: EdgeInsets.zero,
                titleTextStyle: style,
                child: item,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:nai_huishi/presentation/app_theme.dart';

/// 屏幕中央悬浮 Toast，淡入淡出 + 自动消失。
/// 使用 Overlay，不阻塞用户操作，不依赖 Scaffold。
void showFloatingToast(
  BuildContext context,
  String text, {
  Duration duration = const Duration(milliseconds: 1400),
  IconData? icon,
}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;

  late OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _FloatingToastOverlay(
      text: text,
      duration: duration,
      icon: icon,
      onFinished: () {
        if (entry.mounted) entry.remove();
      },
    ),
  );

  overlay.insert(entry);
}

class _FloatingToastOverlay extends StatefulWidget {
  const _FloatingToastOverlay({
    required this.text,
    required this.duration,
    required this.onFinished,
    this.icon,
  });

  final String text;
  final Duration duration;
  final IconData? icon;
  final VoidCallback onFinished;

  @override
  State<_FloatingToastOverlay> createState() => _FloatingToastOverlayState();
}

class _FloatingToastOverlayState extends State<_FloatingToastOverlay> {
  double _opacity = 0;
  Timer? _hideTimer;
  Timer? _removeTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _opacity = 1);
    });
    _hideTimer = Timer(widget.duration, () {
      if (!mounted) return;
      setState(() => _opacity = 0);
      _removeTimer = Timer(const Duration(milliseconds: 220), () {
        if (mounted) widget.onFinished();
      });
    });
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _removeTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final glass = FrostedTheme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isCoffeePaper = glass.appearanceMode == AppearanceMode.coffeePaper;
    final bgColor = isCoffeePaper
        ? theme.colorScheme.inverseSurface
        : Colors.black.withValues(alpha: isDark ? 0.78 : 0.72);
    final textColor =
        isCoffeePaper ? theme.colorScheme.onInverseSurface : Colors.white;
    final borderColor = textColor.withValues(alpha: isDark ? 0.08 : 0.12);

    return Center(
      child: IgnorePointer(
        child: AnimatedOpacity(
          opacity: _opacity,
          duration: const Duration(milliseconds: 180),
          child: Material(
            color: Colors.transparent,
            child: Container(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width - 32,
              ),
              padding: const EdgeInsets.symmetric(
                horizontal: 18,
                vertical: 12,
              ),
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: borderColor),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.icon != null) ...[
                    Icon(widget.icon, size: 16, color: textColor),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Text(
                      widget.text,
                      style: TextStyle(
                        fontSize: 14,
                        color: textColor,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:nai_huishi/presentation/app_theme.dart';

/// Multi-pass ungrouped progressive top blur driven by vertical [scrollOffset].
class ProgressiveTopBlur extends StatelessWidget {
  const ProgressiveTopBlur({
    super.key,
    required this.scrollOffset,
  });

  static const fullBlurOffset = 32.0;
  final ValueListenable<double> scrollOffset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final glass = FrostedTheme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isCoffeePaper = glass.appearanceMode == AppearanceMode.coffeePaper;
    final highContrast = MediaQuery.highContrastOf(context);
    final blurEnabled = glass.blurEnabled && !highContrast;
    final baseTint = isDark
        ? const Color(0xFF1A1A1A)
        : (isCoffeePaper ? const Color(0xFFFAF9F5) : const Color(0xFFF3F6FA));

    return ValueListenableBuilder<double>(
      valueListenable: scrollOffset,
      builder: (context, offset, _) {
        final t =
            Curves.easeOut.transform((offset / fullBlurOffset).clamp(0.0, 1.0));
        if (t <= 0.005) return const SizedBox.shrink();

        final passes = [
          (fadeEnd: 1.0, sigma: 1.5 * t),
          (fadeEnd: 0.84, sigma: 3.2 * t),
          (fadeEnd: 0.66, sigma: 6.5 * t),
          (fadeEnd: 0.46, sigma: 12.0 * t),
        ];

        final topAlpha = blurEnabled
            ? (isDark ? 0.52 : (isCoffeePaper ? 0.66 : 0.60)) * t
            : 0.94 * t;
        final midAlpha = blurEnabled
            ? (isDark ? 0.28 : (isCoffeePaper ? 0.38 : 0.34)) * t
            : 0.72 * t;
        final lowAlpha = blurEnabled
            ? (isDark ? 0.08 : (isCoffeePaper ? 0.11 : 0.09)) * t
            : 0.24 * t;

        return IgnorePointer(
          child: ExcludeSemantics(
            child: ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (blurEnabled)
                    for (final pass in passes)
                      if (pass.sigma > 0.15)
                        BackdropFilter(
                          filter: ui.ImageFilter.blur(
                            sigmaX: pass.sigma,
                            sigmaY: pass.sigma,
                          ),
                          child: CustomPaint(
                            painter: _ProgressiveTopBlurMask(end: pass.fadeEnd),
                          ),
                        ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0.0, 0.42, 0.78, 1.0],
                        colors: [
                          baseTint.withValues(alpha: topAlpha),
                          baseTint.withValues(alpha: midAlpha),
                          baseTint.withValues(alpha: lowAlpha),
                          baseTint.withValues(alpha: 0.0),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ProgressiveTopBlurMask extends CustomPainter {
  const _ProgressiveTopBlurMask({required this.end});

  final double end;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: [
            0.0,
            0.25 * end,
            0.42 * end,
            0.60 * end,
            0.78 * end,
            end,
          ],
          colors: const [
            Colors.white,
            Colors.white,
            Color(0xE8FFFFFF),
            Color(0x9EFFFFFF),
            Color(0x3DFFFFFF),
            Color(0x00FFFFFF),
          ],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_ProgressiveTopBlurMask oldDelegate) =>
      oldDelegate.end != end;
}

/// Circular translucent glass icon button for floating scroll-under top bars.
class TopBarGlassIconButton extends StatelessWidget {
  const TopBarGlassIconButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final glass = FrostedTheme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isCoffeePaper = glass.appearanceMode == AppearanceMode.coffeePaper;
    final highContrast = MediaQuery.highContrastOf(context);
    final blurEnabled = glass.blurEnabled && !highContrast;
    final fill = isDark
        ? Color.fromRGBO(38, 38, 42, blurEnabled ? 0.72 : 0.92)
        : (isCoffeePaper
            ? Colors.white.withValues(alpha: blurEnabled ? 0.82 : 0.96)
            : Colors.white.withValues(alpha: blurEnabled ? 0.76 : 0.94));
    final border = isDark ? Colors.white.withValues(alpha: 0.14) : glass.border;
    final enabled = onPressed != null;

    return Tooltip(
      message: tooltip,
      child: ClipOval(
        child: BackdropFilter.grouped(
          enabled: blurEnabled,
          filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: Material(
            color: fill,
            shape: CircleBorder(side: BorderSide(color: border)),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onPressed,
              child: SizedBox(
                width: 36,
                height: 36,
                child: Icon(
                  icon,
                  size: 19,
                  color: enabled
                      ? colors.onSurface
                      : colors.onSurface.withValues(alpha: 0.38),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:nai_huishi/presentation/app_theme.dart';

class FrostedSurface extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final double blur;
  final Color? color;
  final Color? borderColor;
  final List<BoxShadow>? shadows;
  final bool topHighlight;

  const FrostedSurface({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.radius = 18,
    this.blur = 18,
    this.color,
    this.borderColor,
    this.shadows,
    this.topHighlight = false,
  });

  /// Theme-calibrated multi-layer elevation shadows for floating studio cards.
  static List<BoxShadow> cardShadows(
    BuildContext context, {
    bool subtle = false,
  }) {
    if (MediaQuery.highContrastOf(context)) return const [];
    final mode = FrostedTheme.of(context).appearanceMode;
    return switch (mode) {
      AppearanceMode.dark => subtle
          ? const [
              BoxShadow(
                color: Color(0x52000000),
                blurRadius: 14,
                offset: Offset(0, 6),
                spreadRadius: -3,
              ),
              BoxShadow(
                color: Color(0x3D000000),
                blurRadius: 4,
                offset: Offset(0, 1.5),
                spreadRadius: -1,
              ),
            ]
          : const [
              BoxShadow(
                color: Color(0x7A000000),
                blurRadius: 22,
                offset: Offset(0, 10),
                spreadRadius: -4,
              ),
              BoxShadow(
                color: Color(0x57000000),
                blurRadius: 6,
                offset: Offset(0, 2.5),
                spreadRadius: -1,
              ),
            ],
      AppearanceMode.light => subtle
          ? const [
              BoxShadow(
                color: Color(0x1624344D),
                blurRadius: 14,
                offset: Offset(0, 5),
                spreadRadius: -4,
              ),
              BoxShadow(
                color: Color(0x0F24344D),
                blurRadius: 4,
                offset: Offset(0, 1.5),
                spreadRadius: -1,
              ),
            ]
          : const [
              BoxShadow(
                color: Color(0x1F24344D),
                blurRadius: 20,
                offset: Offset(0, 8),
                spreadRadius: -5,
              ),
              BoxShadow(
                color: Color(0x1424344D),
                blurRadius: 6,
                offset: Offset(0, 2),
                spreadRadius: -1,
              ),
            ],
      AppearanceMode.coffeePaper => subtle
          ? const [
              BoxShadow(
                color: Color(0x12141413),
                blurRadius: 12,
                offset: Offset(0, 4),
                spreadRadius: -4,
              ),
              BoxShadow(
                color: Color(0x0A141413),
                blurRadius: 3.5,
                offset: Offset(0, 1.5),
                spreadRadius: -1,
              ),
            ]
          : const [
              BoxShadow(
                color: Color(0x1A141413),
                blurRadius: 18,
                offset: Offset(0, 7),
                spreadRadius: -5,
              ),
              BoxShadow(
                color: Color(0x10141413),
                blurRadius: 5,
                offset: Offset(0, 2),
                spreadRadius: -1,
              ),
            ],
    };
  }

  @override
  Widget build(BuildContext context) {
    final glass = FrostedTheme.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final borderRadius = BorderRadius.circular(radius);
    final baseColor = highContrast
        ? Theme.of(context).colorScheme.surface
        : color ?? glass.surface;

    LinearGradient? sheenGradient;
    if (topHighlight && !highContrast) {
      final topSheen = switch (glass.appearanceMode) {
        AppearanceMode.dark => Colors.white.withValues(alpha: 0.055),
        AppearanceMode.light => Colors.white.withValues(alpha: 0.40),
        AppearanceMode.coffeePaper => Colors.white.withValues(alpha: 0.55),
      };
      final bottomTint = switch (glass.appearanceMode) {
        AppearanceMode.dark => Colors.black.withValues(alpha: 0.08),
        AppearanceMode.light => const Color(0x0524344D),
        AppearanceMode.coffeePaper => const Color(0x06141413),
      };
      sheenGradient = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.0, 0.36, 1.0],
        colors: [
          Color.alphaBlend(topSheen, baseColor),
          baseColor,
          Color.alphaBlend(bottomTint, baseColor),
        ],
      );
    }

    final content = DecoratedBox(
      decoration: BoxDecoration(
        color: sheenGradient == null ? baseColor : null,
        gradient: sheenGradient,
        borderRadius: borderRadius,
        border: Border.all(color: borderColor ?? glass.border),
      ),
      child: Material(
        color: Colors.transparent,
        child: Padding(padding: padding, child: child),
      ),
    );
    final clipped = ClipRRect(
      borderRadius: borderRadius,
      child: blur <= 0 || highContrast
          ? content
          : BackdropFilter.grouped(
              enabled: glass.blurEnabled,
              filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
              child: content,
            ),
    );
    if (shadows == null || shadows!.isEmpty || highContrast) {
      return clipped;
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: shadows,
      ),
      child: clipped,
    );
  }
}

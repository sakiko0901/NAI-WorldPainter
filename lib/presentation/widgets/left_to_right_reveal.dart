import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Reveals [child] with a smooth left-to-right horizontal wipe, slide, and fade
/// driven by [animation] between [start] and [end].
class LeftToRightReveal extends StatelessWidget {
  const LeftToRightReveal({
    super.key,
    required this.animation,
    required this.start,
    required this.end,
    required this.reduceMotion,
    required this.child,
    this.slideDistance = 18.0,
  });

  final Animation<double> animation;
  final double start;
  final double end;
  final bool reduceMotion;
  final double slideDistance;
  final Widget child;

  /// Wraps a grid item in a staggered left-to-right entrance animation for the
  /// first [maxAnimatedCount] items.
  static Widget gridItem({
    required Animation<double> animation,
    required int index,
    required bool reduceMotion,
    required Widget child,
    int crossAxisCount = 2,
    int maxAnimatedCount = 8,
    double slideDistance = 20.0,
  }) {
    if (reduceMotion || index >= maxAnimatedCount) return child;
    final row = index ~/ math.max(1, crossAxisCount);
    final col = index % math.max(1, crossAxisCount);
    final start = (row * 0.14 + col * 0.09).clamp(0.0, 0.50);
    final end = (start + 0.48).clamp(0.0, 1.0);
    return LeftToRightReveal(
      animation: animation,
      start: start,
      end: end,
      reduceMotion: reduceMotion,
      slideDistance: slideDistance,
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (reduceMotion) return child;
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, builtChild) {
        final span = math.max(0.001, end - start);
        final rawT = ((animation.value - start) / span).clamp(0.0, 1.0);
        final t = Curves.easeOutCubic.transform(rawT);
        if (t >= 0.999) return builtChild!;

        final edge = (t * 1.24).clamp(0.0, 1.24);
        final softStart = (edge - 0.24).clamp(0.0, 1.0);
        final softEnd = edge.clamp(0.0, 1.0);
        final revealed = ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (bounds) {
            if (bounds.isEmpty || softEnd <= 0.001) {
              return const LinearGradient(
                colors: [Colors.transparent, Colors.transparent],
              ).createShader(bounds);
            }
            if (softStart >= 0.999) {
              return const LinearGradient(
                colors: [Colors.white, Colors.white],
              ).createShader(bounds);
            }
            return LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              stops: [0.0, softStart, softEnd, 1.0],
              colors: const [
                Colors.white,
                Colors.white,
                Colors.transparent,
                Colors.transparent,
              ],
            ).createShader(bounds);
          },
          child: builtChild,
        );
        return Opacity(
          opacity: (t / 0.45).clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(-slideDistance * (1.0 - t), 0),
            child: revealed,
          ),
        );
      },
    );
  }
}

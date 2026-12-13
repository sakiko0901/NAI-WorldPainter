import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Reveals [child] with a left-to-right clip and slide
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
    final key = child.key;
    return LeftToRightReveal(
      key: key is ValueKey<String> ? _GridKey(key.value) : null,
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
        // Keep the same element tree through the final frame. Removing a
        // ShaderMask wrapper used to remount every card and focused field.
        final complete = t >= 0.999;
        return ClipRect(
          clipBehavior: complete ? Clip.none : Clip.hardEdge,
          clipper: complete ? null : _RevealClipper(t),
          child: Transform.translate(
            offset: Offset(complete ? 0 : -slideDistance * (1 - t), 0),
            child: builtChild,
          ),
        );
      },
    );
  }
}

// The sliver needs the same lookup value as the card, without duplicating
// the card's own ValueKey for finders or descendants.
class _GridKey extends ValueKey<String> {
  const _GridKey(super.value);
}

class _RevealClipper extends CustomClipper<Rect> {
  const _RevealClipper(this.progress);
  final double progress;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * progress, size.height);

  @override
  bool shouldReclip(_RevealClipper oldClipper) =>
      oldClipper.progress != progress;
}

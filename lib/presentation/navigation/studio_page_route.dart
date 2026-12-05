import 'package:flutter/material.dart';
import 'package:nai_huishi/presentation/widgets/studio_entrance.dart';

/// Shared, directional transitions for sub-pages across the studio.
Route<T> studioPageRoute<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  String? name,
  bool fromLeft = false,
}) {
  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  return PageRouteBuilder<T>(
    settings: name == null ? null : RouteSettings(name: name),
    transitionDuration:
        reduceMotion ? Duration.zero : const Duration(milliseconds: 320),
    reverseTransitionDuration:
        reduceMotion ? Duration.zero : const Duration(milliseconds: 260),
    pageBuilder: (pageContext, animation, _) => StudioEntranceScope(
      animation: reduceMotion
          ? const AlwaysStoppedAnimation<double>(1)
          : animation,
      direction: fromLeft ? -1 : 1,
      child: builder(pageContext),
    ),
    transitionsBuilder: (context, animation, secondaryAnimation, child) =>
        _buildStudioPageTransition(
      context,
      animation,
      secondaryAnimation,
      child,
      fromLeft: fromLeft,
    ),
  );
}

/// Theme-level [PageTransitionsBuilder] matching [studioPageRoute].
class StudioPageTransitionsBuilder extends PageTransitionsBuilder {
  const StudioPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) =>
      _buildStudioPageTransition(
        context,
        animation,
        secondaryAnimation,
        child,
        fromLeft: false,
      );
}

Widget _buildStudioPageTransition(
  BuildContext context,
  Animation<double> animation,
  Animation<double> secondaryAnimation,
  Widget child, {
  required bool fromLeft,
}) {
  if (MediaQuery.disableAnimationsOf(context)) return child;
  return _StudioPageTransitionShell(
    animation: animation,
    secondaryAnimation: secondaryAnimation,
    fromLeft: fromLeft,
    child: child,
  );
}

class _StudioPageTransitionShell extends StatefulWidget {
  const _StudioPageTransitionShell({
    required this.animation,
    required this.secondaryAnimation,
    required this.fromLeft,
    required this.child,
  });

  final Animation<double> animation;
  final Animation<double> secondaryAnimation;
  final bool fromLeft;
  final Widget child;

  @override
  State<_StudioPageTransitionShell> createState() =>
      _StudioPageTransitionShellState();
}

class _StudioPageTransitionShellState
    extends State<_StudioPageTransitionShell> {
  late CurvedAnimation _slideCurve;
  late CurvedAnimation _fadeCurve;
  late CurvedAnimation _secondaryCurve;

  @override
  void initState() {
    super.initState();
    _initCurves();
  }

  void _initCurves() {
    _slideCurve = CurvedAnimation(
      parent: widget.animation,
      curve: const Cubic(0.22, 1.0, 0.36, 1.0),
      reverseCurve: Curves.easeInCubic,
    );
    _fadeCurve = CurvedAnimation(
      parent: widget.animation,
      curve: const Interval(0.0, 0.58, curve: Curves.easeOut),
      reverseCurve: const Interval(0.30, 1.0, curve: Curves.easeIn),
    );
    _secondaryCurve = CurvedAnimation(
      parent: widget.secondaryAnimation,
      curve: const Cubic(0.22, 1.0, 0.36, 1.0),
      reverseCurve: Curves.easeInCubic,
    );
  }

  void _disposeCurves() {
    _slideCurve.dispose();
    _fadeCurve.dispose();
    _secondaryCurve.dispose();
  }

  @override
  void didUpdateWidget(covariant _StudioPageTransitionShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation ||
        oldWidget.secondaryAnimation != widget.secondaryAnimation) {
      _disposeCurves();
      _initCurves();
    }
  }

  @override
  void dispose() {
    _disposeCurves();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryChild = FadeTransition(
      opacity: _fadeCurve,
      child: SlideTransition(
        position: _slideCurve.drive(
          Tween<Offset>(
            begin: Offset(widget.fromLeft ? -0.14 : 0.14, 0),
            end: Offset.zero,
          ),
        ),
        child: widget.child,
      ),
    );

    return AnimatedBuilder(
      animation: _secondaryCurve,
      child: primaryChild,
      builder: (context, builtPrimary) {
        final secT = _secondaryCurve.value;
        if (secT <= 0.001) return builtPrimary!;
        final shiftX = (widget.fromLeft ? 0.05 : -0.05) * secT;
        final dimAlpha = (isDark ? 0.18 : 0.08) * secT;
        return FractionalTranslation(
          translation: Offset(shiftX, 0),
          child: ColorFiltered(
            colorFilter: ColorFilter.mode(
              Colors.black.withValues(alpha: dimAlpha),
              BlendMode.srcATop,
            ),
            child: builtPrimary,
          ),
        );
      },
    );
  }
}

import 'dart:async';
import 'dart:math' as math;

/// Returns the inter-request cooldown duration for the next batch step.
typedef BatchDelayProvider = Duration Function();

/// Generates randomized inter-request cooldowns for batch image generation.
///
/// By default, 85% of intervals fall uniformly within 1000–2500 ms and 15%
/// fall within 3000–4000 ms at 1 ms granularity using [math.Random.secure],
/// avoiding fixed-cadence request patterns.
class BatchDelayStrategy {
  static const int defaultNormalMinMs = 1000;
  static const int defaultNormalMaxMs = 2500;
  static const int defaultLongMinMs = 3000;
  static const int defaultLongMaxMs = 4000;
  static const double defaultLongPauseProbability = 0.15;

  /// Default shared strategy used by production batch generation loops.
  static final BatchDelayStrategy standard = BatchDelayStrategy();

  final int normalMinMs;
  final int normalMaxMs;
  final int longMinMs;
  final int longMaxMs;
  final double longPauseProbability;
  final math.Random _random;

  BatchDelayStrategy({
    this.normalMinMs = defaultNormalMinMs,
    this.normalMaxMs = defaultNormalMaxMs,
    this.longMinMs = defaultLongMinMs,
    this.longMaxMs = defaultLongMaxMs,
    this.longPauseProbability = defaultLongPauseProbability,
    math.Random? random,
  })  : assert(normalMinMs >= 0 && normalMinMs <= normalMaxMs),
        assert(longMinMs >= 0 && longMinMs <= longMaxMs),
        assert(longPauseProbability >= 0.0 && longPauseProbability <= 1.0),
        _random = random ?? _createSecureRandom();

  static math.Random _createSecureRandom() {
    try {
      return math.Random.secure();
    } on UnsupportedError {
      return math.Random();
    }
  }

  /// Samples the next inter-request delay duration.
  Duration nextDelay() {
    final bool useLongPause;
    if (longPauseProbability <= 0) {
      useLongPause = false;
    } else if (longPauseProbability >= 1) {
      useLongPause = true;
    } else {
      useLongPause = _random.nextDouble() < longPauseProbability;
    }

    final minMs = useLongPause ? longMinMs : normalMinMs;
    final maxMs = useLongPause ? longMaxMs : normalMaxMs;
    final span = maxMs - minMs;
    final ms = span == 0 ? minMs : minMs + _random.nextInt(span + 1);
    return Duration(milliseconds: ms);
  }
}

/// Awaits a delay [Timer] that can be interrupted immediately via [cancel].
class CancellableDelay {
  Completer<void>? _active;

  /// Waits for [duration] unless [isCancelled] is true or [cancel] is called.
  Future<void> wait(
    Duration duration, {
    bool Function()? isCancelled,
  }) async {
    if (duration <= Duration.zero || (isCancelled?.call() ?? false)) {
      return;
    }

    final completer = Completer<void>();
    _active = completer;
    Timer? timer;
    try {
      timer = Timer(duration, () {
        if (!completer.isCompleted) {
          completer.complete();
        }
      });
      await completer.future;
    } finally {
      timer?.cancel();
      if (identical(_active, completer)) {
        _active = null;
      }
    }
  }

  /// Completes any active [wait] call immediately.
  void cancel() {
    final active = _active;
    if (active != null && !active.isCompleted) {
      active.complete();
    }
  }
}

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:nai_huishi/core/utils/batch_delay_strategy.dart';

void main() {
  group('BatchDelayStrategy', () {
    test('samples strictly inside [1000, 2500] or [3000, 4000] ms', () {
      final seeded = BatchDelayStrategy(random: math.Random(2026));
      for (var i = 0; i < 2000; i++) {
        final ms = seeded.nextDelay().inMilliseconds;
        final inNormal = ms >= 1000 && ms <= 2500;
        final inLong = ms >= 3000 && ms <= 4000;
        expect(
          inNormal || inLong,
          isTrue,
          reason: 'Unexpected seeded delay: $ms ms',
        );
      }

      for (var i = 0; i < 200; i++) {
        final ms = BatchDelayStrategy.standard.nextDelay().inMilliseconds;
        final inNormal = ms >= 1000 && ms <= 2500;
        final inLong = ms >= 3000 && ms <= 4000;
        expect(
          inNormal || inLong,
          isTrue,
          reason: 'Unexpected standard delay: $ms ms',
        );
      }
    });

    test('balances ~85% normal intervals and ~15% long pauses', () {
      final strategy = BatchDelayStrategy(random: math.Random(42));
      const total = 4000;
      var normalCount = 0;
      var longCount = 0;

      for (var i = 0; i < total; i++) {
        final ms = strategy.nextDelay().inMilliseconds;
        if (ms >= 1000 && ms <= 2500) {
          normalCount++;
        } else if (ms >= 3000 && ms <= 4000) {
          longCount++;
        } else {
          fail('Delay out of bounds: $ms ms');
        }
      }

      final normalRatio = normalCount / total;
      final longRatio = longCount / total;
      expect(normalRatio, inInclusiveRange(0.80, 0.90));
      expect(longRatio, inInclusiveRange(0.10, 0.20));
    });

    test('produces high-randomness millisecond-granular intervals across bands',
        () {
      final strategy = BatchDelayStrategy(random: math.Random(999));
      final normalValues = <int>{};
      final longValues = <int>{};
      var hasLowerNormal = false;
      var hasUpperNormal = false;
      var hasLowerLong = false;
      var hasUpperLong = false;
      var nonQuantizedCount = 0;

      for (var i = 0; i < 3000; i++) {
        final ms = strategy.nextDelay().inMilliseconds;
        if (ms % 100 != 0) nonQuantizedCount++;
        if (ms <= 2500) {
          normalValues.add(ms);
          if (ms < 1750) hasLowerNormal = true;
          if (ms > 1750) hasUpperNormal = true;
        } else {
          longValues.add(ms);
          if (ms < 3500) hasLowerLong = true;
          if (ms > 3500) hasUpperLong = true;
        }
      }

      expect(hasLowerNormal, isTrue);
      expect(hasUpperNormal, isTrue);
      expect(hasLowerLong, isTrue);
      expect(hasUpperLong, isTrue);
      expect(normalValues.length, greaterThan(1000));
      expect(longValues.length, greaterThan(300));
      expect(nonQuantizedCount, greaterThan(2800));
    });

    test('respects boundary configurations', () {
      final normalOnly = BatchDelayStrategy(
        longPauseProbability: 0.0,
        random: math.Random(1),
      );
      for (var i = 0; i < 200; i++) {
        expect(
          normalOnly.nextDelay().inMilliseconds,
          inInclusiveRange(1000, 2500),
        );
      }

      final longOnly = BatchDelayStrategy(
        longPauseProbability: 1.0,
        random: math.Random(1),
      );
      for (var i = 0; i < 200; i++) {
        expect(
          longOnly.nextDelay().inMilliseconds,
          inInclusiveRange(3000, 4000),
        );
      }

      final fixedEndpoints = BatchDelayStrategy(
        normalMinMs: 1500,
        normalMaxMs: 1500,
        longMinMs: 3500,
        longMaxMs: 3500,
        longPauseProbability: 0.0,
        random: math.Random(1),
      );
      expect(fixedEndpoints.nextDelay(), const Duration(milliseconds: 1500));
    });
  });

  group('CancellableDelay', () {
    test('completes normally after the requested duration', () async {
      final delay = CancellableDelay();
      final sw = Stopwatch()..start();
      await delay.wait(const Duration(milliseconds: 40));
      sw.stop();

      expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(25));
    });

    test('interrupts immediately when cancel is called', () async {
      final delay = CancellableDelay();
      final sw = Stopwatch()..start();
      final future = delay.wait(const Duration(seconds: 10));

      await Future<void>.delayed(const Duration(milliseconds: 20));
      delay.cancel();
      await future;
      sw.stop();

      expect(sw.elapsedMilliseconds, lessThan(500));
    });

    test('returns immediately when already cancelled or duration is non-positive',
        () async {
      final delay = CancellableDelay();
      final sw = Stopwatch()..start();
      await delay.wait(Duration.zero);
      await delay.wait(const Duration(milliseconds: -5));
      await delay.wait(
        const Duration(seconds: 10),
        isCancelled: () => true,
      );
      sw.stop();

      expect(sw.elapsedMilliseconds, lessThan(200));
    });

    test('cancel is safe and idempotent when idle or called repeatedly',
        () async {
      final delay = CancellableDelay();
      delay.cancel();
      delay.cancel();

      final completer = Completer<void>();
      unawaited(
        delay.wait(const Duration(seconds: 5)).then((_) => completer.complete()),
      );
      await Future<void>.delayed(Duration.zero);
      delay.cancel();
      delay.cancel();
      await completer.future.timeout(const Duration(milliseconds: 500));
    });
  });
}

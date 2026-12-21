import 'dart:ui' show Offset;

import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/shortcuts/gamepad_analog_math.dart';

void main() {
  group('GamepadAnalogMath', () {
    test(
      'radial deadzone filters drift and smoothly rescales post-deadzone',
      () {
        expect(
          GamepadAnalogMath.cursorVector(0.15, 0.15, deadzone: 0.24).isNeutral,
          isTrue,
        );
        final AnalogStickVector mid = GamepadAnalogMath.cursorVector(
          0.62,
          0,
          deadzone: 0.24,
        );
        expect(mid.isNeutral, isFalse);
        expect(mid.x, greaterThan(0));
        expect(mid.x, lessThan(0.5)); // curved for fine precision near center
        expect(mid.y, closeTo(0, 1e-9));

        final AnalogStickVector full = GamepadAnalogMath.cursorVector(
          1.0,
          0,
          deadzone: 0.24,
        );
        expect(full.magnitude, closeTo(1.0, 1e-6));
      },
    );

    test('dominant-axis lock holds direction until returning to neutral', () {
      final AnalogStickVector horiz = GamepadAnalogMath.scrollVector(
        0.9,
        0.2,
        deadzone: 0.24,
      );
      final AnalogScrollAxisLock locked = GamepadAnalogMath.updateAxisLock(
        AnalogScrollAxisLock.none,
        horiz,
      );
      expect(locked, AnalogScrollAxisLock.horizontal);

      // Even if user tilts mostly vertically while still deflected, lock holds.
      final AnalogStickVector vert = GamepadAnalogMath.scrollVector(
        0.2,
        0.9,
        deadzone: 0.24,
      );
      expect(
        GamepadAnalogMath.updateAxisLock(locked, vert),
        AnalogScrollAxisLock.horizontal,
      );
      final Offset delta = GamepadAnalogMath.scrollDelta(
        vert,
        locked,
        speedPxPerSec: 1000,
        dtSeconds: 0.01,
      );
      expect(delta.dy, 0);

      // Returning to neutral releases the lock.
      expect(
        GamepadAnalogMath.updateAxisLock(locked, AnalogStickVector.zero),
        AnalogScrollAxisLock.none,
      );
    });

    test(
      'sub-pixel accumulator preserves fractional movement across 120 Hz frames',
      () {
        final SubPixelAccumulator accum = SubPixelAccumulator();
        expect(accum.consumeWhole(0.4, 0.3), Offset.zero);
        expect(accum.consumeWhole(0.4, 0.3), Offset.zero);
        expect(accum.consumeWhole(0.4, 0.5), const Offset(1, 1));
        expect(accum.remainderX, closeTo(0.2, 1e-9));
        expect(accum.remainderY, closeTo(0.1, 1e-9));
        accum.reset();
        expect(accum.remainderX, 0);
        expect(accum.remainderY, 0);
      },
    );

    test(
      'consumeStep emits immediately at 1 physical pixel (1 / dpr) on Galaxy S25+',
      () {
        final SubPixelAccumulator accum = SubPixelAccumulator();
        const double stepSize = 1.0 / 3.5;
        final Offset first = accum.consumeStep(0.32, 0.0, stepSize: stepSize);
        expect(first.dx, closeTo(stepSize, 1e-9));
        expect(first.dy, 0.0);
        expect(accum.remainderX, closeTo(0.32 - stepSize, 1e-9));
        // Invalid stepSize falls back safely to 1.0.
        accum.reset();
        expect(accum.consumeStep(0.6, 0.0, stepSize: 0.0), Offset.zero);
        expect(
          accum.consumeStep(0.6, 0.0, stepSize: double.nan),
          const Offset(1, 0),
        );
      },
    );
  });
}

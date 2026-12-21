import 'dart:math' as math;
import 'dart:ui' show Offset;

/// Locked axis choice for continuous analog scrolling so diagonal tilt does not
/// fight horizontal shelves vs vertical lists.
enum AnalogScrollAxisLock { none, horizontal, vertical }

/// Result of transforming one raw stick sample `(x, y)` through a radial
/// deadzone, smooth rescaling, and non-linear acceleration curve.
class AnalogStickVector {
  const AnalogStickVector({
    required this.x,
    required this.y,
    required this.magnitude,
  });

  static const AnalogStickVector zero = AnalogStickVector(
    x: 0,
    y: 0,
    magnitude: 0,
  );

  final double x;
  final double y;
  final double magnitude;

  bool get isNeutral => magnitude <= 0.0;
}

/// Pure stick ergonomics ported from Harbor's `sticks.ts`:
/// radial deadzone, smooth post-deadzone rescaling, acceleration curve,
/// dominant-axis lock with hysteresis, and sub-pixel accumulation.
abstract final class GamepadAnalogMath {
  /// Acceleration curve exponents tuned for fine precision near center and
  /// crisp traversal at full tilt.
  static const double cursorCurveExponent = 1.65;
  static const double scrollCurveExponent = 1.5;

  /// Ratio required to commit a dominant scroll axis when unlocked.
  static const double axisLockRatio = 1.25;

  /// Applies radial deadzone, rescales `[deadzone..1]` to `[0..1]`, and raises
  /// magnitude to [curveExponent] while preserving unit direction.
  static AnalogStickVector applyRadialCurve(
    double rawX,
    double rawY, {
    required double deadzone,
    required double curveExponent,
  }) {
    final double x = rawX.isFinite ? rawX : 0.0;
    final double y = rawY.isFinite ? rawY : 0.0;
    final double mag = math.sqrt(x * x + y * y);
    final double dz = deadzone.clamp(0.0, 0.9);
    if (mag <= dz || mag <= 0.0) return AnalogStickVector.zero;

    final double normalized = ((mag - dz) / (1.0 - dz)).clamp(0.0, 1.0);
    final double curved = math.pow(normalized, curveExponent).toDouble();
    final double scale = curved / mag;
    return AnalogStickVector(x: x * scale, y: y * scale, magnitude: curved);
  }

  /// Convenience curve for virtual cursor velocity direction.
  static AnalogStickVector cursorVector(
    double rawX,
    double rawY, {
    required double deadzone,
  }) => applyRadialCurve(
    rawX,
    rawY,
    deadzone: deadzone,
    curveExponent: cursorCurveExponent,
  );

  /// Convenience curve for continuous analog scroll velocity direction.
  static AnalogStickVector scrollVector(
    double rawX,
    double rawY, {
    required double deadzone,
  }) => applyRadialCurve(
    rawX,
    rawY,
    deadzone: deadzone,
    curveExponent: scrollCurveExponent,
  );

  /// Returns cursor velocity delta in logical pixels for [dtSeconds].
  static Offset cursorDelta(
    AnalogStickVector vector, {
    required double speedPxPerSec,
    required double dtSeconds,
  }) {
    if (vector.isNeutral || dtSeconds <= 0.0) return Offset.zero;
    final double clampedDt = dtSeconds.clamp(0.0, 0.05);
    return Offset(
      vector.x * speedPxPerSec * clampedDt,
      vector.y * speedPxPerSec * clampedDt,
    );
  }

  /// Updates dominant-axis lock for analog scrolling. Returns [AnalogScrollAxisLock.none]
  /// once the stick returns to neutral.
  static AnalogScrollAxisLock updateAxisLock(
    AnalogScrollAxisLock current,
    AnalogStickVector vector,
  ) {
    if (vector.isNeutral) return AnalogScrollAxisLock.none;
    if (current != AnalogScrollAxisLock.none) return current;
    final double ax = vector.x.abs();
    final double ay = vector.y.abs();
    if (ax > ay * axisLockRatio) return AnalogScrollAxisLock.horizontal;
    if (ay > ax * axisLockRatio) return AnalogScrollAxisLock.vertical;
    return ay >= ax
        ? AnalogScrollAxisLock.vertical
        : AnalogScrollAxisLock.horizontal;
  }

  /// Projects a curved scroll vector onto the locked axis and converts to
  /// logical-pixel scroll delta for [dtSeconds].
  static Offset scrollDelta(
    AnalogStickVector vector,
    AnalogScrollAxisLock lock, {
    required double speedPxPerSec,
    required double dtSeconds,
  }) {
    if (vector.isNeutral ||
        lock == AnalogScrollAxisLock.none ||
        dtSeconds <= 0.0) {
      return Offset.zero;
    }
    final double clampedDt = dtSeconds.clamp(0.0, 0.05);
    final double scale = speedPxPerSec * clampedDt;
    return switch (lock) {
      AnalogScrollAxisLock.horizontal => Offset(vector.x * scale, 0),
      AnalogScrollAxisLock.vertical => Offset(0, vector.y * scale),
      AnalogScrollAxisLock.none => Offset.zero,
    };
  }
}

/// Accumulates fractional sub-pixel movement so slow 120 Hz stick deflections
/// glide smoothly instead of truncating to zero on every frame.
class SubPixelAccumulator {
  double _rx = 0.0;
  double _ry = 0.0;

  double get remainderX => _rx;
  double get remainderY => _ry;

  /// Adds `(dx, dy)` and returns the whole-pixel step (keeping fractional remainder).
  Offset consumeWhole(double dx, double dy) {
    _rx += dx;
    _ry += dy;
    final double wx = _rx.truncateToDouble();
    final double wy = _ry.truncateToDouble();
    _rx -= wx;
    _ry -= wy;
    return Offset(wx, wy);
  }

  /// Adds `(dx, dy)` and returns a step snapped to multiples of [stepSize]
  /// (e.g. `1 / devicePixelRatio` for crisp physical-pixel cursor motion).
  Offset consumeStep(double dx, double dy, {double stepSize = 1.0}) {
    final double step = (!stepSize.isFinite || stepSize <= 0.0)
        ? 1.0
        : stepSize;
    _rx += dx;
    _ry += dy;
    final double sx = (_rx / step).truncateToDouble() * step;
    final double sy = (_ry / step).truncateToDouble() * step;
    _rx -= sx;
    _ry -= sy;
    return Offset(sx, sy);
  }

  /// Clears accumulated remainder (call on stick release or reset).
  void reset() {
    _rx = 0.0;
    _ry = 0.0;
  }
}

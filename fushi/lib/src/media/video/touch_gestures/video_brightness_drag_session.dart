import 'package:fushi/src/media/video/touch_gestures/video_touch_continuous_session.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_catalog.dart';

/// Pure-Dart continuous session for screen brightness adjustment with an extra
/// overscroll step past `0%` that hands brightness back to system `Auto`.
///
/// Behavior:
/// - Dragging in the decrease direction clamps at `0%` until the pointer moves
///   an additional [enterAutoThresholdDp] logical pixels past `0%`, then enters
///   `Auto` once (firing [onBoundaryHaptic] and [onEnterAuto]).
/// - While staying in `Auto`, [onEnterAuto] is never repeated at 120 Hz; only
///   [onKeepHudAlive] is invoked so the HUD timer stays refreshed.
/// - Reversing by [exitAutoHysteresisDp] from the deepest point reached in
///   `Auto` exits back to manual anchored at `0%` (`0% -> 1% -> ...`), firing
///   [onBoundaryHaptic] once and preventing edge flicker.
/// - Cancelling restores the exact pre-drag state: [onRevertAuto] when
///   [startedInAuto] is `true`, otherwise [onRevertManual] with the clamped
///   [startBrightness].
class VideoTouchBrightnessSession implements VideoTouchContinuousSession {
  VideoTouchBrightnessSession({
    required this.startBrightness,
    this.startedInAuto = false,
    required this.sensitivityPx,
    this.enterAutoThresholdDp = kDefaultEnterAutoThresholdDp,
    this.exitAutoHysteresisDp = kDefaultExitAutoHysteresisDp,
    this.invertDirection = false,
    required this.onManualChanged,
    required this.onEnterAuto,
    this.onKeepHudAlive,
    this.onBoundaryHaptic,
    this.onCommit,
    required this.onRevertManual,
    required this.onRevertAuto,
  }) : assert(sensitivityPx > 0, 'sensitivityPx must be > 0');

  static const double kDefaultEnterAutoThresholdDp = 28.0;
  static const double kMinEnterAutoThresholdDp = 20.0;
  static const double kMaxEnterAutoThresholdDp = 40.0;
  static const double kDefaultExitAutoHysteresisDp = 14.0;
  static const double kMinExitAutoHysteresisDp = 10.0;
  static const double kMaxExitAutoHysteresisDp = 20.0;
  static const double _kManualEpsilon = 1e-6;
  static const double _kDpEpsilon = 1e-6;

  static double _clampMultiplier(double multiplier) {
    if (!multiplier.isFinite) return 1.0;
    return multiplier.clamp(0.2, 3.0).toDouble();
  }

  /// Scaled overscroll distance past `0%` required to enter `Auto`.
  static double enterAutoThresholdDpFor(double multiplier) {
    final double safe = _clampMultiplier(multiplier);
    return (kDefaultEnterAutoThresholdDp / safe)
        .clamp(kMinEnterAutoThresholdDp, kMaxEnterAutoThresholdDp)
        .toDouble();
  }

  /// Scaled return distance from the deepest point in `Auto` to return to `0%`.
  static double exitAutoHysteresisDpFor(double multiplier) {
    final double safe = _clampMultiplier(multiplier);
    return (kDefaultExitAutoHysteresisDp / safe)
        .clamp(kMinExitAutoHysteresisDp, kMaxExitAutoHysteresisDp)
        .toDouble();
  }

  final double startBrightness;
  final bool startedInAuto;
  final double sensitivityPx;
  final double enterAutoThresholdDp;
  final double exitAutoHysteresisDp;
  final bool invertDirection;
  final void Function(double level) onManualChanged;
  final void Function() onEnterAuto;
  final void Function(bool isAuto, double manualLevel)? onKeepHudAlive;
  final void Function()? onBoundaryHaptic;
  final void Function(bool endedInAuto, double lastManualLevel)? onCommit;
  final void Function(double level) onRevertManual;
  final void Function() onRevertAuto;

  VideoTouchAxis _axis = VideoTouchAxis.vertical;
  bool _isAuto = false;
  late double _anchorBrightness = startBrightness.clamp(0.0, 1.0).toDouble();
  double _anchorLogicalPx = 0.0;
  double _autoExtremeLogicalPx = 0.0;
  double? _lastEmittedManual;
  late double _lastManualLevel = _anchorBrightness;

  @override
  void onStart(VideoTouchContinuousStart event) {
    _axis = event.axis;
    _anchorBrightness = startBrightness.clamp(0.0, 1.0).toDouble();
    _anchorLogicalPx = 0.0;
    _autoExtremeLogicalPx = 0.0;
    _isAuto = false;
    _lastEmittedManual = null;
    _lastManualLevel = _anchorBrightness;
  }

  @override
  void onUpdate(VideoTouchContinuousUpdate event) {
    final double baseSign = _axis == VideoTouchAxis.vertical ? -1.0 : 1.0;
    final double sign = invertDirection ? -baseSign : baseSign;
    final double logicalPx = sign * event.cumulativePrimary;

    if (!_isAuto) {
      final double raw =
          _anchorBrightness + (logicalPx - _anchorLogicalPx) / sensitivityPx;
      if (raw <= 0.0) {
        final double overshootDp = -raw * sensitivityPx;
        if (overshootDp + _kDpEpsilon >= enterAutoThresholdDp) {
          _isAuto = true;
          _autoExtremeLogicalPx = logicalPx;
          _lastManualLevel = 0.0;
          _lastEmittedManual = null;
          onBoundaryHaptic?.call();
          onEnterAuto();
          return;
        }
        _lastManualLevel = 0.0;
        if (_lastEmittedManual == null ||
            (_lastEmittedManual! - 0.0).abs() > _kManualEpsilon) {
          _lastEmittedManual = 0.0;
          onManualChanged(0.0);
        } else {
          onKeepHudAlive?.call(false, 0.0);
        }
        return;
      }

      final double clamped = raw.clamp(0.0, 1.0).toDouble();
      _lastManualLevel = clamped;
      if (_lastEmittedManual == null ||
          (_lastEmittedManual! - clamped).abs() > _kManualEpsilon) {
        _lastEmittedManual = clamped;
        onManualChanged(clamped);
      } else {
        onKeepHudAlive?.call(false, clamped);
      }
      return;
    }

    if (logicalPx < _autoExtremeLogicalPx) {
      _autoExtremeLogicalPx = logicalPx;
      onKeepHudAlive?.call(true, 0.0);
      return;
    }

    final double returnDp = logicalPx - _autoExtremeLogicalPx;
    if (returnDp + _kDpEpsilon >= exitAutoHysteresisDp) {
      _isAuto = false;
      _anchorBrightness = 0.0;
      _anchorLogicalPx = logicalPx;
      _lastManualLevel = 0.0;
      _lastEmittedManual = 0.0;
      onBoundaryHaptic?.call();
      onManualChanged(0.0);
    } else {
      onKeepHudAlive?.call(true, 0.0);
    }
  }

  @override
  void onEnd(VideoTouchContinuousEnd event) {
    onCommit?.call(_isAuto, _lastManualLevel);
  }

  @override
  void onCancel() {
    if (startedInAuto) {
      onRevertAuto();
    } else {
      onRevertManual(startBrightness.clamp(0.0, 1.0).toDouble());
    }
  }
}

import 'package:meta/meta.dart';

import 'package:fushi/src/media/touch_gestures/touch_gesture_types.dart';

/// Pure-Dart 2D coordinate (in logical pixels) for continuous touch sessions.
@immutable
class TouchPoint {
  const TouchPoint(this.x, this.y);

  static const TouchPoint zero = TouchPoint(0.0, 0.0);

  final double x;
  final double y;

  @override
  bool operator ==(Object other) =>
      other is TouchPoint && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);

  @override
  String toString() => 'TouchPoint($x, $y)';
}

/// Pure-Dart surface dimensions (in logical pixels) for continuous touch sessions.
@immutable
class TouchSize {
  const TouchSize(this.width, this.height);

  static const TouchSize zero = TouchSize(0.0, 0.0);

  final double width;
  final double height;

  bool get isValid => width > 0.0 && height > 0.0;

  @override
  bool operator ==(Object other) =>
      other is TouchSize && other.width == width && other.height == height;

  @override
  int get hashCode => Object.hash(width, height);

  @override
  String toString() => 'TouchSize(${width}x$height)';
}

/// Snapshot emitted when a continuous gesture session starts.
@immutable
class TouchContinuousStart<TAction> {
  TouchContinuousStart({
    required this.gestureId,
    required this.action,
    required this.trigger,
    required this.axis,
    Map<String, Object?> params = const <String, Object?>{},
    this.initialDeltaPrimary = 0.0,
    required this.localPos,
    required this.globalPos,
    required this.surfaceSize,
    required this.timestamp,
  }) : params = Map<String, Object?>.unmodifiable(params);

  final String gestureId;
  final TAction action;
  final TouchTrigger trigger;
  final TouchAxis axis;
  final Map<String, Object?> params;
  final double initialDeltaPrimary;
  final TouchPoint localPos;
  final TouchPoint globalPos;
  final TouchSize surfaceSize;
  final Duration timestamp;
}

/// High-frequency 2-axis + velocity update frame emitted by a touch engine.
///
/// Both single-axis controls (volume, brightness, scrub seek, modulated hold
/// speed) and 2-axis interactions (Swipe-to-Lookup: slide along words on the
/// primary axis, cancel/peek on the perpendicular axis) consume this single
/// contract without refactoring.
@immutable
class TouchContinuousUpdate {
  const TouchContinuousUpdate({
    required this.deltaPrimary,
    required this.cumulativePrimary,
    required this.velocityPrimary,
    required this.deltaPerpendicular,
    required this.cumulativePerpendicular,
    required this.velocityPerpendicular,
    required this.localPos,
    required this.globalPos,
    required this.surfaceSize,
    required this.timestamp,
  });

  final double deltaPrimary;
  final double cumulativePrimary;
  final double velocityPrimary;
  final double deltaPerpendicular;
  final double cumulativePerpendicular;
  final double velocityPerpendicular;
  final TouchPoint localPos;
  final TouchPoint globalPos;
  final TouchSize surfaceSize;
  final Duration timestamp;
}

/// Snapshot emitted when a continuous gesture session finishes normally.
@immutable
class TouchContinuousEnd {
  const TouchContinuousEnd({
    required this.cumulativePrimary,
    required this.cumulativePerpendicular,
    required this.velocityPrimary,
    required this.velocityPerpendicular,
    required this.localPos,
    required this.globalPos,
    required this.timestamp,
  });

  final double cumulativePrimary;
  final double cumulativePerpendicular;
  final double velocityPrimary;
  final double velocityPerpendicular;
  final TouchPoint localPos;
  final TouchPoint globalPos;
  final Duration timestamp;
}

/// Pure-Dart consumer contract for continuous 2-axis touch gestures.
abstract interface class TouchContinuousSession<TAction> {
  void onStart(TouchContinuousStart<TAction> event);
  void onUpdate(TouchContinuousUpdate event);
  void onEnd(TouchContinuousEnd event);
  void onCancel();
}

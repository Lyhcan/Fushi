import 'package:meta/meta.dart';

import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_catalog.dart';

/// Pure-Dart 2D coordinate (in logical pixels) for continuous touch sessions.
@immutable
class VideoTouchPoint {
  const VideoTouchPoint(this.x, this.y);

  static const VideoTouchPoint zero = VideoTouchPoint(0.0, 0.0);

  final double x;
  final double y;

  @override
  bool operator ==(Object other) =>
      other is VideoTouchPoint && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);

  @override
  String toString() => 'VideoTouchPoint($x, $y)';
}

/// Pure-Dart surface dimensions (in logical pixels) for continuous touch sessions.
@immutable
class VideoTouchSize {
  const VideoTouchSize(this.width, this.height);

  static const VideoTouchSize zero = VideoTouchSize(0.0, 0.0);

  final double width;
  final double height;

  bool get isValid => width > 0.0 && height > 0.0;

  @override
  bool operator ==(Object other) =>
      other is VideoTouchSize && other.width == width && other.height == height;

  @override
  int get hashCode => Object.hash(width, height);

  @override
  String toString() => 'VideoTouchSize(${width}x$height)';
}

/// Snapshot emitted when a continuous gesture session starts.
@immutable
class VideoTouchContinuousStart {
  VideoTouchContinuousStart({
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
  final VideoTouchAction action;
  final VideoTouchTrigger trigger;
  final VideoTouchAxis axis;
  final Map<String, Object?> params;
  final double initialDeltaPrimary;
  final VideoTouchPoint localPos;
  final VideoTouchPoint globalPos;
  final VideoTouchSize surfaceSize;
  final Duration timestamp;
}

/// High-frequency 2-axis + velocity update frame emitted by the G2 touch engine.
///
/// Both single-axis controls (volume, brightness, scrub seek, modulated hold
/// speed) and 2-axis interactions (Phase G4 Swipe-to-Lookup: slide along words
/// on primary axis, scroll/dismiss popup on perpendicular axis) consume this
/// single contract without refactoring.
@immutable
class VideoTouchContinuousUpdate {
  const VideoTouchContinuousUpdate({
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
  final VideoTouchPoint localPos;
  final VideoTouchPoint globalPos;
  final VideoTouchSize surfaceSize;
  final Duration timestamp;
}

/// Snapshot emitted when a continuous gesture session finishes normally.
@immutable
class VideoTouchContinuousEnd {
  const VideoTouchContinuousEnd({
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
  final VideoTouchPoint localPos;
  final VideoTouchPoint globalPos;
  final Duration timestamp;
}

/// Pure-Dart consumer contract for continuous 2-axis video touch gestures.
abstract interface class VideoTouchContinuousSession {
  void onStart(VideoTouchContinuousStart event);
  void onUpdate(VideoTouchContinuousUpdate event);
  void onEnd(VideoTouchContinuousEnd event);
  void onCancel();
}

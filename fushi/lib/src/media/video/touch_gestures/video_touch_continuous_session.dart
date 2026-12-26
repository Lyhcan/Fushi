export 'package:fushi/src/media/touch_gestures/touch_continuous_session.dart'
    show
        TouchContinuousEnd,
        TouchContinuousSession,
        TouchContinuousStart,
        TouchContinuousUpdate,
        TouchPoint,
        TouchSize;

import 'package:fushi/src/media/touch_gestures/touch_continuous_session.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_catalog.dart';

/// Backwards-compatible aliases pointing to the neutral shared core.
typedef VideoTouchPoint = TouchPoint;
typedef VideoTouchSize = TouchSize;
typedef VideoTouchContinuousStart = TouchContinuousStart<VideoTouchAction>;
typedef VideoTouchContinuousUpdate = TouchContinuousUpdate;
typedef VideoTouchContinuousEnd = TouchContinuousEnd;
typedef VideoTouchContinuousSession = TouchContinuousSession<VideoTouchAction>;

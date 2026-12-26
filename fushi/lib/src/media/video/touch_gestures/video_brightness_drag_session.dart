export 'package:fushi/src/media/touch_gestures/touch_brightness_drag_session.dart'
    show TouchBrightnessDragSession;

import 'package:fushi/src/media/touch_gestures/touch_brightness_drag_session.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_catalog.dart';

/// Backwards-compatible alias pointing to the neutral shared core.
typedef VideoTouchBrightnessSession =
    TouchBrightnessDragSession<VideoTouchAction>;

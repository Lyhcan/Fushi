/// Neutral, pure-Dart touch gesture core shared across Video and Reader domains.
///
/// Contains ZERO Flutter, `dart:ui`, `dart:io`, or `Platform.isIOS` imports.
///
/// Note: `swipe_lookup_tokens.dart` is intentionally NOT exported from this
/// pure-Dart barrel because `fushi_dictionary` transitively imports `dart:ui`;
/// import `swipe_lookup_tokens.dart` directly from lookup/runtime layers.
library;

export 'swipe_lookup_physics.dart';
export 'touch_brightness_drag_session.dart';
export 'touch_continuous_session.dart';
export 'touch_gesture_area.dart';
export 'touch_gesture_config.dart';
export 'touch_gesture_conflicts.dart';
export 'touch_gesture_types.dart';

import 'package:material_ui/material_ui.dart';

import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_area_preview.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gestures.dart';

/// Video player wrapper around the shared [TouchGestureAreaPreview].
class VideoTouchGestureAreaPreview extends StatelessWidget {
  const VideoTouchGestureAreaPreview({
    super.key,
    required this.area,
    required this.orientation,
    this.enabled = true,
    this.severity,
    this.isGlobal = false,
  });

  static const Size slotSize = TouchGestureAreaPreview.slotSize;

  final VideoTouchGestureArea area;
  final VideoTouchOrientation orientation;
  final bool enabled;
  final VideoTouchDiagnosticSeverity? severity;
  final bool isGlobal;

  @override
  Widget build(BuildContext context) => TouchGestureAreaPreview(
    area: area,
    orientation: orientation,
    enabled: enabled,
    severity: severity,
    isGlobal: isGlobal,
  );
}

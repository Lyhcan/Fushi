import 'package:material_ui/material_ui.dart';

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_area_editor.dart';
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_ui_types.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_advanced_sheet.dart'
    show VideoTouchUiDelegate;
import 'package:fushi/src/media/video/touch_gestures/video_touch_gestures.dart';
import 'package:fushi/src/media/video/video_subtitle_style.dart';

export 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_advanced_sheet.dart'
    show paintVideoTouchAreaGuides;

export 'package:fushi/src/media/touch_gestures_ui/touch_gesture_ui_types.dart'
    show
        GhostLabelCandidate,
        GhostLabelPlacement,
        planGhostLabelPlacements,
        shouldPaintDiagnosticOverlay;

/// Backwards-compatible aliases for Video touch gesture editor types.
typedef VideoTouchGhostMode = TouchGhostMode;
typedef VideoTouchConflictSaveChoice = TouchConflictSaveChoice;
typedef VideoTouchGestureRef = TouchGestureRef;
typedef VideoTouchAreaEditorResult = TouchAreaEditorResult;

/// Input payload passed from the Video manager to the live player overlay or
/// the standalone simulated editor route.
@immutable
class VideoTouchAreaEditorRequest {
  const VideoTouchAreaEditorRequest({
    required this.config,
    required this.profileId,
    required this.orientation,
    required this.gesture,
    required this.scope,
    required this.platform,
    required this.subtitleStyle,
    this.isNewDraft = false,
  });

  final VideoTouchGestureConfig config;
  final String profileId;
  final VideoTouchOrientation orientation;
  final VideoTouchGesture gesture;
  final VideoTouchGestureScope scope;
  final VideoTouchPlatform platform;
  final VideoSubtitleStyle subtitleStyle;
  final bool isNewDraft;
}

/// Video player wrapper around the shared [TouchGestureAreaEditor].
class VideoTouchGestureAreaEditor extends StatelessWidget {
  const VideoTouchGestureAreaEditor({
    super.key,
    required this.config,
    required this.profileId,
    required this.orientation,
    required this.gesture,
    required this.scope,
    required this.platform,
    required this.subtitleStyle,
    required this.onCancel,
    required this.onSave,
    this.liveVideoOverlay = false,
    this.liveVideoRect,
  });

  final VideoTouchGestureConfig config;
  final String profileId;
  final VideoTouchOrientation orientation;
  final VideoTouchGesture gesture;
  final VideoTouchGestureScope scope;
  final VideoTouchPlatform platform;
  final VideoSubtitleStyle subtitleStyle;
  final bool liveVideoOverlay;
  final Rect? liveVideoRect;
  final VoidCallback onCancel;
  final ValueChanged<VideoTouchAreaEditorResult> onSave;

  @override
  Widget build(BuildContext context) {
    final VideoTouchUiDelegate delegate = VideoTouchUiDelegate(
      subtitleStyle: subtitleStyle,
      subtitleGuideLabel: t.video_touch_editor_guides_subtitles,
      systemEdgeLabel: t.video_touch_editor_guides_system_edges,
    );
    return TouchGestureAreaEditor<VideoTouchAction>(
      core: config.core,
      delegate: delegate,
      profileId: profileId,
      orientation: orientation,
      gesture: gesture,
      scope: scope,
      platform: platform,
      liveOverlay: liveVideoOverlay,
      liveOverlayRect: liveVideoRect,
      onCancel: onCancel,
      onSave: onSave,
    );
  }
}

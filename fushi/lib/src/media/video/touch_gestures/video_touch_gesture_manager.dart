import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_manager.dart';
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_ui_types.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_advanced_sheet.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_area_editor.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gestures.dart';
import 'package:fushi/src/media/video/video_subtitle_style.dart';

/// Video player wrapper around the shared [TouchGestureManager].
class VideoTouchGestureManager extends StatefulWidget {
  const VideoTouchGestureManager({
    super.key,
    required this.configListenable,
    required this.onConfigChanged,
    required this.subtitleStyle,
    this.initialOrientation,
    this.platform,
    this.onOpenAreaEditor,
  });

  final ValueListenable<VideoTouchGestureConfig> configListenable;
  final FutureOr<void> Function(VideoTouchGestureConfig next) onConfigChanged;
  final VideoSubtitleStyle subtitleStyle;
  final VideoTouchOrientation? initialOrientation;
  final VideoTouchPlatform? platform;
  final Future<VideoTouchAreaEditorResult?> Function(
    VideoTouchAreaEditorRequest request,
  )?
  onOpenAreaEditor;

  @override
  State<VideoTouchGestureManager> createState() =>
      _VideoTouchGestureManagerState();
}

class _VideoTouchGestureManagerState extends State<VideoTouchGestureManager> {
  late final ValueNotifier<TouchGestureConfigCore<VideoTouchAction>> _core =
      ValueNotifier<TouchGestureConfigCore<VideoTouchAction>>(
        widget.configListenable.value.core,
      );

  @override
  void initState() {
    super.initState();
    widget.configListenable.addListener(_syncFromConfig);
  }

  @override
  void didUpdateWidget(VideoTouchGestureManager oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.configListenable, widget.configListenable)) {
      oldWidget.configListenable.removeListener(_syncFromConfig);
      widget.configListenable.addListener(_syncFromConfig);
      _syncFromConfig();
    }
  }

  @override
  void dispose() {
    widget.configListenable.removeListener(_syncFromConfig);
    _core.dispose();
    super.dispose();
  }

  void _syncFromConfig() {
    final TouchGestureConfigCore<VideoTouchAction> next =
        widget.configListenable.value.core;
    if (_core.value != next) _core.value = next;
  }

  FutureOr<void> _onCoreChanged(TouchGestureConfigCore<VideoTouchAction> next) {
    final VideoTouchGestureConfig wrapped = VideoTouchGestureConfig.fromCore(
      next,
    );
    return widget.onConfigChanged(wrapped);
  }

  @override
  Widget build(BuildContext context) {
    final VideoTouchUiDelegate delegate = VideoTouchUiDelegate(
      subtitleStyle: widget.subtitleStyle,
      subtitleGuideLabel: t.video_touch_editor_guides_subtitles,
      systemEdgeLabel: t.video_touch_editor_guides_system_edges,
    );
    return TouchGestureManager<VideoTouchAction>(
      coreListenable: _core,
      onCoreChanged: _onCoreChanged,
      delegate: delegate,
      initialOrientation: widget.initialOrientation,
      platform: widget.platform,
      onOpenAreaEditor: widget.onOpenAreaEditor == null
          ? null
          : (TouchAreaEditorRequest<VideoTouchAction> req) =>
                widget.onOpenAreaEditor!(
                  VideoTouchAreaEditorRequest(
                    config: VideoTouchGestureConfig.fromCore(req.core),
                    profileId: req.profileId,
                    orientation: req.orientation,
                    gesture: req.gesture,
                    scope: req.scope,
                    platform: req.platform,
                    subtitleStyle: widget.subtitleStyle,
                    isNewDraft: req.isNewDraft,
                  ),
                ),
    );
  }
}

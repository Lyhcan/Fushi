import 'package:material_ui/material_ui.dart';

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_labels_shared.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gestures.dart';
import 'package:fushi/src/media/video/video_horizontal_seek_gesture.dart';
import 'package:fushi/src/shortcuts/shortcut_labels.dart';

/// Maps Flutter's [TargetPlatform] to the pure-Dart [VideoTouchPlatform]
/// without importing `dart:io` or checking `Platform.isIOS`.
VideoTouchPlatform videoTouchPlatformFromTarget(TargetPlatform target) =>
    touchPlatformFromTarget(target);

/// Localized label for a [VideoTouchOrientation].
String videoTouchOrientationLabel(VideoTouchOrientation orientation) =>
    touchOrientationLabel(orientation);

/// Localized label for a [VideoTouchTriggerKind] group.
String videoTouchTriggerKindLabel(VideoTouchTriggerKind kind) =>
    touchTriggerKindLabel(kind);

/// Localized label for a [VideoTouchTrigger].
String videoTouchTriggerLabel(VideoTouchTrigger trigger) =>
    touchTriggerLabel(trigger);

/// Semantic [FushiIcons] icon for a [VideoTouchTrigger].
IconData videoTouchTriggerIcon(VideoTouchTrigger trigger) =>
    touchTriggerIcon(trigger);

/// Localized label for a [VideoTouchActionCategory].
String videoTouchActionCategoryLabel(VideoTouchActionCategory category) =>
    switch (category) {
      VideoTouchActionCategory.system => t.video_touch_cat_system,
      VideoTouchActionCategory.playback => t.video_touch_cat_playback,
      VideoTouchActionCategory.speed => t.video_touch_cat_speed,
      VideoTouchActionCategory.subtitle => t.video_touch_cat_subtitle,
      VideoTouchActionCategory.chapter => t.video_touch_cat_chapter,
      VideoTouchActionCategory.audio => t.video_touch_cat_audio,
      VideoTouchActionCategory.view => t.video_touch_cat_view,
      VideoTouchActionCategory.study => t.video_touch_cat_study,
      VideoTouchActionCategory.continuous => t.video_touch_cat_continuous,
      VideoTouchActionCategory.holdAndRelease => t.video_touch_cat_hold,
      VideoTouchActionCategory.lookup => t.video_touch_cat_study,
    };

/// Localized label for a [VideoTouchAction].
///
/// Reuses [ShortcutActionLabel.label] for every action backed by a player
/// shortcut so all 17 languages stay consistent with zero duplication.
String videoTouchActionLabel(VideoTouchAction action) {
  if (action.shortcutAction != null) {
    return action.shortcutAction!.label;
  }
  return switch (action) {
    VideoTouchAction.adjustVolume => t.video_touch_action_adjust_volume,
    VideoTouchAction.adjustBrightness => t.video_touch_action_adjust_brightness,
    VideoTouchAction.scrubSeek => t.video_touch_action_scrub_seek,
    VideoTouchAction.scrubSpeed => t.video_touch_action_scrub_speed,
    VideoTouchAction.swipeToLookup => t.video_touch_action_swipe_to_lookup,
    VideoTouchAction.temporarySpeed => t.video_touch_action_temp_speed,
    VideoTouchAction.temporaryMute => t.video_touch_action_temp_mute,
    VideoTouchAction.temporaryPause => t.video_touch_action_temp_pause,
    VideoTouchAction.temporaryRevealSubtitle =>
      t.video_touch_action_temp_reveal_subtitle,
    VideoTouchAction.temporaryRevealSecondarySubtitle =>
      t.video_touch_action_temp_reveal_secondary_subtitle,
    VideoTouchAction.none => t.video_touch_action_none,
    VideoTouchAction.toggleControls => t.video_touch_action_toggle_controls,
    VideoTouchAction.switchGestureProfile =>
      t.video_touch_action_switch_profile,
    VideoTouchAction.toggleOrientation =>
      t.video_touch_action_toggle_orientation,
    VideoTouchAction.cycleVideoFitMode => t.video_touch_action_cycle_fit_mode,
    VideoTouchAction.toggleDanmaku => t.video_touch_action_toggle_danmaku,
    VideoTouchAction.toggleLiveChat => t.video_touch_action_toggle_live_chat,
    VideoTouchAction.openMineQueue => t.video_touch_action_open_mine_queue,
    VideoTouchAction.setSpeedPreset => t.video_touch_action_set_speed_preset,
    _ => action.wire,
  };
}

/// Localized label for a [VideoSwipeLookupStartMode].
String videoSwipeLookupStartModeLabel(VideoSwipeLookupStartMode mode) =>
    switch (mode) {
      VideoSwipeLookupStartMode.directional =>
        t.video_touch_param_swipe_start_directional,
      VideoSwipeLookupStartMode.firstWord =>
        t.video_touch_param_swipe_start_first,
    };

/// Localized label for a [VideoSwipeLookupSpeedCurve].
String videoSwipeLookupSpeedCurveLabel(VideoSwipeLookupSpeedCurve curve) =>
    switch (curve) {
      VideoSwipeLookupSpeedCurve.linear =>
        t.video_touch_param_swipe_curve_linear,
      VideoSwipeLookupSpeedCurve.balanced =>
        t.video_touch_param_swipe_curve_balanced,
      VideoSwipeLookupSpeedCurve.expressive =>
        t.video_touch_param_swipe_curve_expressive,
    };

/// Localized label for a [VideoSwipeLookupEdgeNavigationMode].
String videoSwipeLookupEdgeNavigationModeLabel(
  VideoSwipeLookupEdgeNavigationMode mode,
) => switch (mode) {
  VideoSwipeLookupEdgeNavigationMode.peek =>
    t.video_touch_param_swipe_edge_mode_peek,
  VideoSwipeLookupEdgeNavigationMode.seek =>
    t.video_touch_param_swipe_edge_mode_seek,
};

/// Localized label for a [VideoSwipeLookupHighlightStyle].
String videoSwipeLookupHighlightStyleLabel(
  VideoSwipeLookupHighlightStyle style,
) => switch (style) {
  VideoSwipeLookupHighlightStyle.pill => t.video_touch_param_swipe_style_pill,
  VideoSwipeLookupHighlightStyle.underline =>
    t.video_touch_param_swipe_style_underline,
  VideoSwipeLookupHighlightStyle.outline =>
    t.video_touch_param_swipe_style_outline,
  VideoSwipeLookupHighlightStyle.textColor =>
    t.video_touch_param_swipe_style_color,
};

/// Localized label for a [VideoSwipeLookupHighlightColor].
String videoSwipeLookupHighlightColorLabel(
  VideoSwipeLookupHighlightColor color,
) => switch (color) {
  VideoSwipeLookupHighlightColor.amber => t.video_touch_param_swipe_color_amber,
  VideoSwipeLookupHighlightColor.accent =>
    t.video_touch_param_swipe_color_accent,
  VideoSwipeLookupHighlightColor.cyan => t.video_touch_param_swipe_color_cyan,
  VideoSwipeLookupHighlightColor.lime => t.video_touch_param_swipe_color_lime,
  VideoSwipeLookupHighlightColor.magenta =>
    t.video_touch_param_swipe_color_magenta,
  VideoSwipeLookupHighlightColor.white => t.video_touch_param_swipe_color_white,
};

/// Returns all user-selectable actions compatible with [trigger].
List<VideoTouchAction> videoTouchSelectableActionsFor(
  VideoTouchTrigger trigger,
) => <VideoTouchAction>[
  for (final VideoTouchAction action in VideoTouchAction.values)
    if (!action.isReservedFutureAction &&
        isTriggerCompatibleWithAction(trigger, action))
      action,
];

/// Returns a sensible default action when switching a gesture's trigger kind.
VideoTouchAction defaultVideoTouchActionFor(VideoTouchTrigger trigger) =>
    switch (trigger.kind) {
      VideoTouchTriggerKind.discrete => VideoTouchAction.togglePlayPause,
      VideoTouchTriggerKind.continuous =>
        trigger.axis == VideoTouchAxis.horizontal
            ? VideoTouchAction.scrubSeek
            : VideoTouchAction.adjustVolume,
      VideoTouchTriggerKind.holdAndRelease => VideoTouchAction.temporarySpeed,
    };

/// Concise action summary appending active contextual parameters.
String videoTouchGestureActionSummary(
  VideoTouchGesture gesture,
  VideoTouchGestureConfig config,
) {
  final String base = videoTouchActionLabel(gesture.action);
  switch (gesture.action) {
    case VideoTouchAction.seekBackward:
    case VideoTouchAction.seekForward:
      final int? sec = gesture.seekSecondsParam;
      return sec != null ? '$base · ${sec}s' : base;
    case VideoTouchAction.temporarySpeed:
    case VideoTouchAction.setSpeedPreset:
      return '$base · ${touchFormatSpeed(gesture.holdSpeedParam)}';
    case VideoTouchAction.switchGestureProfile:
      if (gesture.switchProfileModeParam ==
          VideoTouchSwitchProfileMode.specific) {
        final String? id = gesture.targetProfileIdParam;
        final VideoTouchGestureProfile? target = id == null
            ? null
            : config.profileById(id);
        return target != null ? '$base · ${target.name}' : base;
      }
      return '$base · ${t.video_touch_param_profile_cycle}';
    case VideoTouchAction.scrubSeek:
      final int? custom = gesture.scrubSeekCustomSecondsParam;
      if (custom != null) return '$base · ${custom}s';
      final String tier = switch (gesture.dragSeekSensitivityParam) {
        VideoSeekSensitivity.low => t.video_setting_drag_seek_sensitivity_low,
        VideoSeekSensitivity.medium =>
          t.video_setting_drag_seek_sensitivity_medium,
        VideoSeekSensitivity.high => t.video_setting_drag_seek_sensitivity_high,
      };
      return '$base · $tier';
    case VideoTouchAction.swipeToLookup:
      return '$base · '
          '${videoSwipeLookupHighlightStyleLabel(gesture.swipeLookupHighlightStyleParam)}';
    default:
      return base;
  }
}

/// Short readable label for a gesture (`Trigger · Action`).
String videoTouchGestureDisplayTitle(
  VideoTouchGesture gesture,
  VideoTouchGestureConfig config,
) =>
    '${videoTouchTriggerLabel(gesture.trigger)} · '
    '${videoTouchGestureActionSummary(gesture, config)}';

/// Finds a gesture by ID across global and profile lists.
VideoTouchGesture? findVideoTouchGestureById(
  VideoTouchGestureConfig config, {
  required String profileId,
  required VideoTouchOrientation orientation,
  required String gestureId,
  VideoTouchGestureScope? preferredScope,
}) => findTouchGestureById<VideoTouchAction>(
  config.core,
  profileId: profileId,
  orientation: orientation,
  gestureId: gestureId,
  preferredScope: preferredScope,
);

/// Concise opposing action label for compact status pills inside the Visual
/// Area Editor.
String videoTouchDiagnosticOtherLabel(
  VideoTouchGestureDiagnostic diagnostic,
  VideoTouchGestureConfig config, {
  required String focusGestureId,
}) {
  final String otherId = diagnostic.primaryGestureId == focusGestureId
      ? (diagnostic.secondaryGestureId ?? '')
      : diagnostic.primaryGestureId;
  final VideoTouchGestureScope? otherScope =
      diagnostic.primaryGestureId == focusGestureId
      ? diagnostic.secondaryScope
      : diagnostic.primaryScope;
  final String profileId = diagnostic.profileId ?? config.activeProfileId;
  final VideoTouchGesture? other = otherId.isEmpty
      ? null
      : findVideoTouchGestureById(
          config,
          profileId: profileId,
          orientation: diagnostic.orientation,
          gestureId: otherId,
          preferredScope: otherScope,
        );
  return other != null ? videoTouchActionLabel(other.action) : otherId;
}

/// Localized diagnostic explanation relative to [focusGestureId].
String videoTouchDiagnosticMessage(
  VideoTouchGestureDiagnostic diagnostic,
  VideoTouchGestureConfig config, {
  required String focusGestureId,
  bool includeProfileName = false,
}) => formatTouchDiagnosticMessage<VideoTouchAction>(
  diagnostic,
  config.core,
  focusGestureId: focusGestureId,
  formatOther: (VideoTouchGesture other) =>
      videoTouchGestureDisplayTitle(other, config),
  includeProfileName: includeProfileName,
);

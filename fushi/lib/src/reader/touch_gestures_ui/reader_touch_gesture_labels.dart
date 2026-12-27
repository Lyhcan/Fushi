import 'package:material_ui/material_ui.dart';

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_labels_shared.dart';
import 'package:fushi/src/reader/touch_gestures/reader_touch_gestures.dart';
import 'package:fushi/src/utils/fushi_icons.dart';

/// Maps Flutter's [TargetPlatform] to the pure-Dart [TouchPlatform] without
/// importing `dart:io` or checking `Platform.isIOS`.
TouchPlatform readerTouchPlatformFromTarget(TargetPlatform target) =>
    touchPlatformFromTarget(target);

/// Localized label for a [TouchOrientation].
String readerTouchOrientationLabel(TouchOrientation orientation) =>
    touchOrientationLabel(orientation);

/// Localized label for a [TouchTriggerKind] group.
String readerTouchTriggerKindLabel(TouchTriggerKind kind) =>
    touchTriggerKindLabel(kind);

/// Localized label for a [TouchTrigger].
String readerTouchTriggerLabel(TouchTrigger trigger) =>
    touchTriggerLabel(trigger);

/// Semantic [FushiIcons] icon for a [TouchTrigger].
IconData readerTouchTriggerIcon(TouchTrigger trigger) =>
    touchTriggerIcon(trigger);

/// Localized label for a [ReaderTouchActionCategory].
String readerTouchActionCategoryLabel(ReaderTouchActionCategory category) =>
    switch (category) {
      ReaderTouchActionCategory.system => t.video_touch_cat_system,
      ReaderTouchActionCategory.audiobook => t.section_audiobook,
      ReaderTouchActionCategory.reader => t.reader_touch_cat_reader,
      ReaderTouchActionCategory.continuous => t.video_touch_cat_continuous,
      ReaderTouchActionCategory.holdAndRelease => t.video_touch_cat_hold,
      ReaderTouchActionCategory.lookup => t.video_touch_cat_study,
    };

/// Localized label for every [ReaderTouchAction], reusing existing shortcut and
/// shared touch-gesture strings wherever available.
String readerTouchActionLabel(ReaderTouchAction action) => switch (action) {
  ReaderTouchAction.toggleControls => t.video_touch_action_toggle_controls,
  ReaderTouchAction.dismissDictionary => t.shortcut_action_reader_dismiss_dict,
  ReaderTouchAction.switchGestureProfile => t.video_touch_action_switch_profile,
  ReaderTouchAction.togglePlayPause => t.shortcut_action_audiobook_play_pause,
  ReaderTouchAction.previousSentence =>
    t.shortcut_action_audiobook_prev_sentence,
  ReaderTouchAction.nextSentence => t.shortcut_action_audiobook_next_sentence,
  ReaderTouchAction.replaySentence =>
    t.shortcut_action_audiobook_replay_sentence,
  ReaderTouchAction.rewindAudio => t.shortcut_action_audiobook_seek_backward,
  ReaderTouchAction.forwardAudio => t.shortcut_action_audiobook_seek_forward,
  ReaderTouchAction.toggleCustomSpeed =>
    t.shortcut_action_audiobook_toggle_custom_speed,
  ReaderTouchAction.resetSpeed => t.shortcut_action_audiobook_reset_speed,
  ReaderTouchAction.speedUp => t.shortcut_action_audiobook_speed_up,
  ReaderTouchAction.speedDown => t.shortcut_action_audiobook_speed_down,
  ReaderTouchAction.toggleFollowAudio =>
    t.shortcut_action_audiobook_toggle_follow,
  ReaderTouchAction.audioDelayDecrease =>
    t.shortcut_action_audiobook_delay_decrease,
  ReaderTouchAction.audioDelayIncrease =>
    t.shortcut_action_audiobook_delay_increase,
  ReaderTouchAction.toggleLyricsMode =>
    t.shortcut_action_audiobook_toggle_lyrics_mode,
  ReaderTouchAction.toggleLyricsMask =>
    t.shortcut_action_audiobook_toggle_lyrics_mask,
  ReaderTouchAction.openAudiobookPanel =>
    t.shortcut_action_reader_open_audiobook,
  ReaderTouchAction.previousPage => t.shortcut_action_reader_page_backward,
  ReaderTouchAction.nextPage => t.shortcut_action_reader_page_forward,
  ReaderTouchAction.previousChapter => t.shortcut_action_reader_prev_chapter,
  ReaderTouchAction.nextChapter => t.shortcut_action_reader_next_chapter,
  ReaderTouchAction.addBookmark => t.shortcut_action_reader_add_bookmark,
  ReaderTouchAction.jumpHistoryBack =>
    t.shortcut_action_reader_jump_history_back,
  ReaderTouchAction.jumpHistoryForward =>
    t.shortcut_action_reader_jump_history_forward,
  ReaderTouchAction.toggleFurigana => t.shortcut_action_reader_toggle_furigana,
  ReaderTouchAction.openNavigation => t.shortcut_action_reader_open_navigation,
  ReaderTouchAction.openBookmarks => t.reader_control_bookmarks,
  ReaderTouchAction.openStatistics => t.shortcut_action_reader_open_statistics,
  ReaderTouchAction.toggleStudyTimer =>
    t.shortcut_action_reader_toggle_study_clock,
  ReaderTouchAction.openGallery => t.shortcut_action_reader_open_gallery,
  ReaderTouchAction.openSettings => t.reader_settings_section,
  ReaderTouchAction.swipeToLookup => t.video_touch_action_swipe_to_lookup,
  ReaderTouchAction.adjustBrightness => t.video_touch_action_adjust_brightness,
  ReaderTouchAction.adjustAudiobookVolume =>
    t.reader_touch_action_adjust_audiobook_volume,
  ReaderTouchAction.audiobookScrubSeek =>
    t.reader_touch_action_audiobook_scrub_seek,
  ReaderTouchAction.scrubSpeed => t.video_touch_action_scrub_speed,
  ReaderTouchAction.temporarySpeed => t.video_touch_action_temp_speed,
  ReaderTouchAction.temporaryPause => t.video_touch_action_temp_pause,
  ReaderTouchAction.temporaryMute => t.video_touch_action_temp_mute,
};

/// Semantic [FushiIcons] icon for every [ReaderTouchAction].
IconData readerTouchActionIcon(ReaderTouchAction action) => switch (action) {
  ReaderTouchAction.toggleControls => FushiIcons.webAsset,
  ReaderTouchAction.dismissDictionary => FushiIcons.close,
  ReaderTouchAction.switchGestureProfile => FushiIcons.profiles,
  ReaderTouchAction.togglePlayPause => FushiIcons.play,
  ReaderTouchAction.previousSentence => FushiIcons.skipPrevious,
  ReaderTouchAction.nextSentence => FushiIcons.skipNext,
  ReaderTouchAction.replaySentence => FushiIcons.replay,
  ReaderTouchAction.rewindAudio => FushiIcons.fastRewind,
  ReaderTouchAction.forwardAudio => FushiIcons.fastForward,
  ReaderTouchAction.toggleCustomSpeed => FushiIcons.speed,
  ReaderTouchAction.resetSpeed => FushiIcons.restart,
  ReaderTouchAction.speedUp => FushiIcons.addCircle,
  ReaderTouchAction.speedDown => FushiIcons.removeCircle,
  ReaderTouchAction.toggleFollowAudio => FushiIcons.link,
  ReaderTouchAction.audioDelayDecrease => FushiIcons.undo,
  ReaderTouchAction.audioDelayIncrease => FushiIcons.redo,
  ReaderTouchAction.toggleLyricsMode => FushiIcons.lyrics,
  ReaderTouchAction.toggleLyricsMask => FushiIcons.subtitleMask,
  ReaderTouchAction.openAudiobookPanel => FushiIcons.audiobook,
  ReaderTouchAction.previousPage => FushiIcons.chevronLeft,
  ReaderTouchAction.nextPage => FushiIcons.chevronRight,
  ReaderTouchAction.previousChapter => FushiIcons.doubleChevronLeft,
  ReaderTouchAction.nextChapter => FushiIcons.doubleChevronRight,
  ReaderTouchAction.addBookmark => FushiIcons.bookmarkAdd,
  ReaderTouchAction.jumpHistoryBack => FushiIcons.history,
  ReaderTouchAction.jumpHistoryForward => FushiIcons.forward,
  ReaderTouchAction.toggleFurigana => FushiIcons.textFields,
  ReaderTouchAction.openNavigation => FushiIcons.bulletList,
  ReaderTouchAction.openBookmarks => FushiIcons.bookmark,
  ReaderTouchAction.openStatistics => FushiIcons.statistics,
  ReaderTouchAction.toggleStudyTimer => FushiIcons.timer,
  ReaderTouchAction.openGallery => FushiIcons.collections,
  ReaderTouchAction.openSettings => FushiIcons.settings,
  ReaderTouchAction.swipeToLookup => FushiIcons.search,
  ReaderTouchAction.adjustBrightness => FushiIcons.brightnessAuto,
  ReaderTouchAction.adjustAudiobookVolume => FushiIcons.volumeUp,
  ReaderTouchAction.audiobookScrubSeek => FushiIcons.swap,
  ReaderTouchAction.scrubSpeed => FushiIcons.speed,
  ReaderTouchAction.temporarySpeed => FushiIcons.speed,
  ReaderTouchAction.temporaryPause => FushiIcons.pause,
  ReaderTouchAction.temporaryMute => FushiIcons.volumeOff,
};

/// Localized label for a [SwipeLookupOffscreenSource].
String readerSwipeLookupOffscreenSourceLabel(
  SwipeLookupOffscreenSource source,
) => switch (source) {
  SwipeLookupOffscreenSource.smartByAudioState =>
    t.reader_touch_param_swipe_offscreen_smart,
  SwipeLookupOffscreenSource.alwaysAudiobook =>
    t.reader_touch_param_swipe_offscreen_audiobook,
  SwipeLookupOffscreenSource.alwaysUnderFinger =>
    t.reader_touch_param_swipe_offscreen_finger,
};

/// Localized description for a [SwipeLookupOffscreenSource].
String readerSwipeLookupOffscreenSourceDescription(
  SwipeLookupOffscreenSource source,
) => switch (source) {
  SwipeLookupOffscreenSource.smartByAudioState =>
    t.reader_touch_param_swipe_offscreen_smart_desc,
  SwipeLookupOffscreenSource.alwaysAudiobook =>
    t.reader_touch_param_swipe_offscreen_audiobook_desc,
  SwipeLookupOffscreenSource.alwaysUnderFinger =>
    t.reader_touch_param_swipe_offscreen_finger_desc,
};

/// Localized label for a [SwipeLookupFloatingStripPosition].
String readerSwipeLookupFloatingStripPositionLabel(
  SwipeLookupFloatingStripPosition position,
) => switch (position) {
  SwipeLookupFloatingStripPosition.upperThird =>
    t.reader_touch_param_swipe_strip_upper_third,
  SwipeLookupFloatingStripPosition.center =>
    t.reader_touch_param_swipe_strip_center,
  SwipeLookupFloatingStripPosition.bottom =>
    t.reader_touch_param_swipe_strip_bottom,
};

/// Returns all user-selectable actions compatible with [trigger].
List<ReaderTouchAction> readerTouchSelectableActionsFor(TouchTrigger trigger) =>
    <ReaderTouchAction>[
      for (final ReaderTouchAction action in ReaderTouchAction.values)
        if (isReaderTriggerCompatibleWithAction(trigger, action)) action,
    ];

/// Sensible default action when switching a gesture's trigger kind.
ReaderTouchAction defaultReaderTouchActionFor(TouchTrigger trigger) =>
    switch (trigger.kind) {
      TouchTriggerKind.discrete => ReaderTouchAction.togglePlayPause,
      TouchTriggerKind.continuous =>
        trigger.axis == TouchAxis.horizontal
            ? ReaderTouchAction.audiobookScrubSeek
            : ReaderTouchAction.adjustBrightness,
      TouchTriggerKind.holdAndRelease => ReaderTouchAction.temporarySpeed,
    };

/// Concise action summary appending active contextual parameters.
String readerTouchGestureActionSummary(
  ReaderTouchGesture gesture,
  ReaderTouchGestureConfig config,
) {
  final String base = readerTouchActionLabel(gesture.action);
  switch (gesture.action) {
    case ReaderTouchAction.rewindAudio:
    case ReaderTouchAction.forwardAudio:
      final int? sec = gesture.seekSecondsParam;
      return sec != null ? '$base · ${sec}s' : base;
    case ReaderTouchAction.temporarySpeed:
      return '$base · ${touchFormatSpeed(gesture.holdSpeedParam)}';
    case ReaderTouchAction.audiobookScrubSeek:
      final List<String> parts = <String>[base];
      final int? custom = gesture.scrubSeekCustomSecondsParam;
      if (custom != null) {
        parts.add('${custom}s');
      } else {
        parts.add('${gesture.continuousSensitivityParam.toStringAsFixed(1)}×');
      }
      if (gesture.invertDirectionParam) {
        parts.add(t.reader_touch_summary_inverted);
      }
      return parts.join(' · ');
    case ReaderTouchAction.adjustBrightness:
    case ReaderTouchAction.adjustAudiobookVolume:
    case ReaderTouchAction.scrubSpeed:
      final List<String> parts = <String>[base];
      final double sens = gesture.continuousSensitivityParam;
      if ((sens - 1.0).abs() >= 0.05) {
        parts.add('${sens.toStringAsFixed(1)}×');
      }
      if (gesture.invertDirectionParam) {
        parts.add(t.reader_touch_summary_inverted);
      }
      return parts.join(' · ');
    case ReaderTouchAction.switchGestureProfile:
      if (gesture.switchProfileModeParam == TouchSwitchProfileMode.specific) {
        final String? id = gesture.targetProfileIdParam;
        final ReaderTouchGestureProfile? target = id == null
            ? null
            : config.profileById(id);
        return target != null ? '$base · ${target.name}' : base;
      }
      return '$base · ${t.video_touch_param_profile_cycle}';
    case ReaderTouchAction.previousPage:
    case ReaderTouchAction.nextPage:
      return gesture.respectsRtlParam
          ? '$base · ${t.reader_touch_summary_rtl}'
          : base;
    case ReaderTouchAction.swipeToLookup:
      final SwipeLookupSettings s = gesture.swipeLookupSettingsParam;
      final List<String> parts = <String>[
        base,
        swipeLookupHighlightStyleLabel(s.highlightStyle),
      ];
      if (s.edgeNavigation) {
        parts.add(
          swipeLookupEdgeNavigationModeLabel(
            s.edgeNavigationMode,
            seekLabel: t.reader_touch_param_swipe_edge_mode_seek,
          ),
        );
      }
      return parts.join(' · ');
    default:
      return base;
  }
}

/// Short readable label for a gesture (`Trigger · Action`).
String readerTouchGestureDisplayTitle(
  ReaderTouchGesture gesture,
  ReaderTouchGestureConfig config,
) =>
    '${readerTouchTriggerLabel(gesture.trigger)} · '
    '${readerTouchGestureActionSummary(gesture, config)}';

/// Concise opposing action label for compact status pills.
String readerTouchDiagnosticOtherLabel(
  ReaderTouchGestureDiagnostic diagnostic,
  ReaderTouchGestureConfig config, {
  required String focusGestureId,
}) {
  final String otherId = diagnostic.primaryGestureId == focusGestureId
      ? (diagnostic.secondaryGestureId ?? '')
      : diagnostic.primaryGestureId;
  final TouchGestureScope? otherScope =
      diagnostic.primaryGestureId == focusGestureId
      ? diagnostic.secondaryScope
      : diagnostic.primaryScope;
  final ReaderTouchGesture? other = otherId.isEmpty
      ? null
      : findTouchGestureById<ReaderTouchAction>(
          config.core,
          profileId: diagnostic.profileId ?? config.activeProfileId,
          orientation: diagnostic.orientation,
          gestureId: otherId,
          preferredScope: otherScope,
        );
  return other != null ? readerTouchActionLabel(other.action) : otherId;
}

/// Localized explanation of [diagnostic] relative to [focusGestureId].
String readerTouchDiagnosticMessage(
  ReaderTouchGestureDiagnostic diagnostic,
  ReaderTouchGestureConfig config, {
  required String focusGestureId,
  bool includeProfileName = false,
}) => formatTouchDiagnosticMessage<ReaderTouchAction>(
  diagnostic,
  config.core,
  focusGestureId: focusGestureId,
  formatOther: (ReaderTouchGesture other) =>
      readerTouchGestureDisplayTitle(other, config),
  includeProfileName: includeProfileName,
);

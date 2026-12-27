import 'package:fushi/src/media/touch_gestures/touch_gesture_types.dart';

/// Functional category for grouping EPUB Reader / Audiobook gesture actions.
enum ReaderTouchActionCategory {
  system,
  audiobook,
  reader,
  continuous,
  holdAndRelease,
  lookup,
}

/// Complete catalog of real actions assignable to EPUB Reader & Audiobook touch
/// gestures (respects `feature-blacklist.md`: zero morphological tokenizers,
/// zero auto-furigana, zero auto-pause-at-cue-end control button).
enum ReaderTouchAction {
  // ── System / control actions (discrete) ───────────────────────────────────
  toggleControls(
    'toggle_controls',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.system,
  ),
  dismissDictionary(
    'dismiss_dictionary',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.system,
  ),
  switchGestureProfile(
    'switch_gesture_profile',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.system,
  ),

  // ── Audiobook actions (discrete) ──────────────────────────────────────────
  togglePlayPause(
    'toggle_play_pause',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.audiobook,
  ),
  previousSentence(
    'previous_sentence',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.audiobook,
  ),
  nextSentence(
    'next_sentence',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.audiobook,
  ),
  replaySentence(
    'replay_sentence',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.audiobook,
  ),
  rewindAudio(
    'rewind_audio',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.audiobook,
  ),
  forwardAudio(
    'forward_audio',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.audiobook,
  ),
  toggleCustomSpeed(
    'toggle_custom_speed',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.audiobook,
  ),
  resetSpeed(
    'reset_speed',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.audiobook,
  ),
  speedUp(
    'speed_up',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.audiobook,
  ),
  speedDown(
    'speed_down',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.audiobook,
  ),
  toggleFollowAudio(
    'toggle_follow_audio',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.audiobook,
  ),
  audioDelayDecrease(
    'audio_delay_decrease',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.audiobook,
  ),
  audioDelayIncrease(
    'audio_delay_increase',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.audiobook,
  ),
  toggleLyricsMode(
    'toggle_lyrics_mode',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.audiobook,
  ),
  toggleLyricsMask(
    'toggle_lyrics_mask',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.audiobook,
  ),
  openAudiobookPanel(
    'open_audiobook_panel',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.audiobook,
  ),

  // ── Reader navigation & panel actions (discrete) ──────────────────────────
  previousPage(
    'previous_page',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.reader,
  ),
  nextPage(
    'next_page',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.reader,
  ),
  previousChapter(
    'previous_chapter',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.reader,
  ),
  nextChapter(
    'next_chapter',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.reader,
  ),
  addBookmark(
    'add_bookmark',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.reader,
  ),
  jumpHistoryBack(
    'jump_history_back',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.reader,
  ),
  jumpHistoryForward(
    'jump_history_forward',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.reader,
  ),

  /// Toggles source-embedded `<ruby>` furigana only (never machine-generated).
  toggleFurigana(
    'toggle_furigana',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.reader,
  ),
  openNavigation(
    'open_navigation',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.reader,
  ),
  openBookmarks(
    'open_bookmarks',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.reader,
  ),
  openStatistics(
    'open_statistics',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.reader,
  ),
  toggleStudyTimer(
    'toggle_study_timer',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.reader,
  ),
  openGallery(
    'open_gallery',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.reader,
  ),
  openSettings(
    'open_settings',
    TouchActionKind.discrete,
    ReaderTouchActionCategory.reader,
  ),

  // ── Continuous 120 Hz actions ─────────────────────────────────────────────
  swipeToLookup(
    'swipe_to_lookup',
    TouchActionKind.continuous,
    ReaderTouchActionCategory.lookup,
  ),
  adjustBrightness(
    'adjust_brightness',
    TouchActionKind.continuous,
    ReaderTouchActionCategory.continuous,
  ),

  /// Adjusts audiobook volume when an audiobook is loaded (no-op otherwise).
  adjustAudiobookVolume(
    'adjust_audiobook_volume',
    TouchActionKind.continuous,
    ReaderTouchActionCategory.continuous,
  ),
  audiobookScrubSeek(
    'audiobook_scrub_seek',
    TouchActionKind.continuous,
    ReaderTouchActionCategory.continuous,
  ),
  scrubSpeed(
    'scrub_speed',
    TouchActionKind.continuous,
    ReaderTouchActionCategory.continuous,
  ),

  // ── Hold & Release actions ────────────────────────────────────────────────
  temporarySpeed(
    'temporary_speed',
    TouchActionKind.holdAndRelease,
    ReaderTouchActionCategory.holdAndRelease,
  ),
  temporaryPause(
    'temporary_pause',
    TouchActionKind.holdAndRelease,
    ReaderTouchActionCategory.holdAndRelease,
  ),
  temporaryMute(
    'temporary_mute',
    TouchActionKind.holdAndRelease,
    ReaderTouchActionCategory.holdAndRelease,
  );

  const ReaderTouchAction(this.wire, this.kind, this.category);

  final String wire;
  final TouchActionKind kind;
  final ReaderTouchActionCategory category;

  static final Map<String, ReaderTouchAction> _byWire =
      <String, ReaderTouchAction>{
        for (final ReaderTouchAction action in ReaderTouchAction.values)
          action.wire: action,
      };

  static ReaderTouchAction? fromWire(String? wire) =>
      wire == null ? null : _byWire[wire];
}

/// Extensible parameter keys stored in `ReaderTouchGesture.params`.
abstract final class ReaderTouchParamKeys {
  static const String seconds = TouchParamKeys.seconds;
  static const String speed = TouchParamKeys.speed;
  static const String dragModulatesSpeed = TouchParamKeys.dragModulatesSpeed;
  static const String sensitivity = TouchParamKeys.sensitivity;
  static const String invertDirection = TouchParamKeys.invertDirection;
  static const String mode = TouchParamKeys.mode;
  static const String targetProfileId = TouchParamKeys.targetProfileId;

  // Swipe-to-Lookup parameters.
  static const String autoPauseOnStart = TouchParamKeys.autoPauseOnStart;
  static const String startMode = TouchParamKeys.startMode;
  static const String speedCurve = TouchParamKeys.speedCurve;
  static const String edgeNavigation = TouchParamKeys.edgeNavigation;
  static const String edgeNavigationMode = TouchParamKeys.edgeNavigationMode;
  static const String edgeResistanceDp = TouchParamKeys.edgeResistanceDp;
  static const String cancelThresholdDp = TouchParamKeys.cancelThresholdDp;
  static const String highlightStyle = TouchParamKeys.highlightStyle;
  static const String highlightColor = TouchParamKeys.highlightColor;
  static const String showPeekOffsetBadge = TouchParamKeys.showPeekOffsetBadge;
  static const String showEdgeIndicator = TouchParamKeys.showEdgeIndicator;
  static const String showCancelPill = TouchParamKeys.showCancelPill;
  static const String hapticOnWord = TouchParamKeys.hapticOnWord;
  static const String hapticOnEdgeAndCancel =
      TouchParamKeys.hapticOnEdgeAndCancel;
  static const String fallbackToVisibleSentence =
      TouchParamKeys.fallbackToVisibleSentence;
  static const String offscreenSource = TouchParamKeys.offscreenSource;
  static const String autoScrollOnPeek = TouchParamKeys.autoScrollOnPeek;
  static const String floatingStripPosition =
      TouchParamKeys.floatingStripPosition;

  /// Marks visual left/right page-turn zones migrated from legacy
  /// `tap_zone_layout = left_right` so `vertical-rl` books flip direction.
  static const String respectsRtl = 'respectsRtl';
}

/// Whether [trigger] and [action] share a compatible execution kind.
bool isReaderTriggerCompatibleWithAction(
  TouchTrigger trigger,
  ReaderTouchAction action,
) => switch (trigger.kind) {
  TouchTriggerKind.discrete => action.kind == TouchActionKind.discrete,
  TouchTriggerKind.continuous => action.kind == TouchActionKind.continuous,
  TouchTriggerKind.holdAndRelease =>
    action.kind == TouchActionKind.holdAndRelease,
};

/// Reason why a [ReaderTouchAction] is unavailable on a given [TouchPlatform].
enum ReaderTouchPlatformUnavailableReason { desktopNoBrightness }

/// Returns the platform unavailability reason for [action] on [platform], or
/// `null` when fully supported.
ReaderTouchPlatformUnavailableReason? readerTouchActionUnavailableReason(
  ReaderTouchAction action,
  TouchPlatform platform,
) => switch (action) {
  ReaderTouchAction.adjustBrightness when platform.isDesktop =>
    ReaderTouchPlatformUnavailableReason.desktopNoBrightness,
  _ => null,
};

/// Whether [action] is available on [platform].
bool isReaderTouchActionAvailableOn(
  ReaderTouchAction action,
  TouchPlatform platform,
) => readerTouchActionUnavailableReason(action, platform) == null;

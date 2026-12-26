import 'package:fushi/src/shortcuts/shortcut_action.dart';

/// Pure-Dart platform enumeration for gesture capability diagnostics.
///
/// Deliberately avoids `dart:io` and `Platform.isIOS` so the domain layer
/// remains 100% pure Dart and compliant with `ios_store_compliance_guard_test`.
enum VideoTouchPlatform {
  android,
  ios,
  windows,
  macos,
  linux;

  bool get isMobile => this == android || this == ios;
  bool get isDesktop => this == windows || this == macos || this == linux;
}

/// High-level execution kind of a touch trigger.
enum VideoTouchTriggerKind { discrete, continuous, holdAndRelease }

/// Primary movement axis of a touch trigger (used for conflict detection).
enum VideoTouchAxis { none, horizontal, vertical }

/// All supported video touch gesture triggers.
enum VideoTouchTrigger {
  singleTap(
    'single_tap',
    VideoTouchTriggerKind.discrete,
    VideoTouchAxis.none,
    tapCount: 1,
  ),
  doubleTap(
    'double_tap',
    VideoTouchTriggerKind.discrete,
    VideoTouchAxis.none,
    tapCount: 2,
  ),
  tripleTap(
    'triple_tap',
    VideoTouchTriggerKind.discrete,
    VideoTouchAxis.none,
    tapCount: 3,
  ),
  longPress('long_press', VideoTouchTriggerKind.discrete, VideoTouchAxis.none),
  holdAndRelease(
    'hold_and_release',
    VideoTouchTriggerKind.holdAndRelease,
    VideoTouchAxis.none,
  ),
  swipeLeft(
    'swipe_left',
    VideoTouchTriggerKind.discrete,
    VideoTouchAxis.horizontal,
  ),
  swipeRight(
    'swipe_right',
    VideoTouchTriggerKind.discrete,
    VideoTouchAxis.horizontal,
  ),
  swipeUp('swipe_up', VideoTouchTriggerKind.discrete, VideoTouchAxis.vertical),
  swipeDown(
    'swipe_down',
    VideoTouchTriggerKind.discrete,
    VideoTouchAxis.vertical,
  ),
  dragHorizontal(
    'drag_horizontal',
    VideoTouchTriggerKind.continuous,
    VideoTouchAxis.horizontal,
  ),
  dragVertical(
    'drag_vertical',
    VideoTouchTriggerKind.continuous,
    VideoTouchAxis.vertical,
  );

  const VideoTouchTrigger(this.wire, this.kind, this.axis, {this.tapCount = 0});

  final String wire;
  final VideoTouchTriggerKind kind;
  final VideoTouchAxis axis;

  /// Number of taps for multi-tap triggers (`1`, `2`, `3`), or `0` otherwise.
  final int tapCount;

  bool get isMultiTapFamily => tapCount > 0;
  bool get isDiscreteSwipe =>
      this == swipeLeft ||
      this == swipeRight ||
      this == swipeUp ||
      this == swipeDown;
  bool get isContinuousDrag => kind == VideoTouchTriggerKind.continuous;
  bool get isHoldTrigger => this == longPress || this == holdAndRelease;

  /// Swaps `swipeLeft ↔ swipeRight`; leaves all other triggers unchanged.
  VideoTouchTrigger mirrorHorizontally() => switch (this) {
    VideoTouchTrigger.swipeLeft => VideoTouchTrigger.swipeRight,
    VideoTouchTrigger.swipeRight => VideoTouchTrigger.swipeLeft,
    _ => this,
  };

  static final Map<String, VideoTouchTrigger> _byWire =
      <String, VideoTouchTrigger>{
        for (final VideoTouchTrigger trigger in VideoTouchTrigger.values)
          trigger.wire: trigger,
      };

  static VideoTouchTrigger? fromWire(String? wire) =>
      wire == null ? null : _byWire[wire];
}

/// Functional category for grouping actions in editors/diagnostics.
enum VideoTouchActionCategory {
  system,
  playback,
  speed,
  subtitle,
  chapter,
  audio,
  view,
  study,
  continuous,
  holdAndRelease,
  lookup,
}

/// Execution kind of a touch action (must match its trigger's kind).
enum VideoTouchActionKind { discrete, continuous, holdAndRelease }

/// Switch mode for [VideoTouchAction.switchGestureProfile].
enum VideoTouchSwitchProfileMode {
  cycle('cycle'),
  specific('specific');

  const VideoTouchSwitchProfileMode(this.wire);

  final String wire;

  static VideoTouchSwitchProfileMode fromWire(String? wire) =>
      wire == specific.wire ? specific : cycle;
}

/// Initial word selection mode for Phase G4 Swipe-to-Lookup.
enum VideoSwipeLookupStartMode {
  directional('directional'),
  firstWord('first_word');

  const VideoSwipeLookupStartMode(this.wire);

  final String wire;

  static VideoSwipeLookupStartMode fromWire(String? wire) =>
      wire == firstWord.wire ? firstWord : directional;
}

/// Velocity-adaptive acceleration curve for Phase G4 Swipe-to-Lookup.
enum VideoSwipeLookupSpeedCurve {
  linear('linear', 1.0),
  balanced('balanced', 2.4),
  expressive('expressive', 3.5);

  const VideoSwipeLookupSpeedCurve(this.wire, this.maxGain);

  final String wire;
  final double maxGain;

  static VideoSwipeLookupSpeedCurve fromWire(String? wire) => switch (wire) {
    'linear' => linear,
    'expressive' => expressive,
    _ => balanced,
  };
}

/// Visual highlight style rendered during Phase G4 Swipe-to-Lookup.
enum VideoSwipeLookupHighlightStyle {
  pill('pill'),
  underline('underline'),
  outline('outline'),
  textColor('text_color');

  const VideoSwipeLookupHighlightStyle(this.wire);

  final String wire;

  static VideoSwipeLookupHighlightStyle fromWire(String? wire) =>
      switch (wire) {
        'underline' => underline,
        'outline' => outline,
        'text_color' => textColor,
        _ => pill,
      };
}

/// Curated high-contrast highlight colors for Phase G4 Swipe-to-Lookup.
enum VideoSwipeLookupHighlightColor {
  amber('amber'),
  accent('accent'),
  cyan('cyan'),
  lime('lime'),
  magenta('magenta'),
  white('white');

  const VideoSwipeLookupHighlightColor(this.wire);

  final String wire;

  static VideoSwipeLookupHighlightColor fromWire(String? wire) =>
      switch (wire) {
        'accent' => accent,
        'cyan' => cyan,
        'lime' => lime,
        'magenta' => magenta,
        'white' => white,
        _ => amber,
      };
}

/// Pure-Dart wire representation for Swipe-to-Lookup highlight color: either
/// one of the 6 curated [VideoSwipeLookupHighlightColor] presets or a custom
/// opaque `#RRGGBB` color stored in the same `highlightColor` parameter key.
class VideoSwipeLookupHighlightColorSpec {
  const VideoSwipeLookupHighlightColorSpec.preset(
    VideoSwipeLookupHighlightColor this.preset,
  ) : customArgb = null;

  const VideoSwipeLookupHighlightColorSpec._custom(int this.customArgb)
    : preset = null;

  factory VideoSwipeLookupHighlightColorSpec.custom(int argb) =>
      VideoSwipeLookupHighlightColorSpec._custom(
        0xFF000000 | (argb & 0x00FFFFFF),
      );

  static const VideoSwipeLookupHighlightColorSpec defaultSpec =
      VideoSwipeLookupHighlightColorSpec.preset(
        VideoSwipeLookupHighlightColor.amber,
      );

  static final RegExp _strictHexPattern = RegExp(r'^#([0-9a-fA-F]{6})$');

  final VideoSwipeLookupHighlightColor? preset;
  final int? customArgb;

  bool get isCustom => customArgb != null;

  String get wire {
    final VideoSwipeLookupHighlightColor? p = preset;
    if (p != null) return p.wire;
    final int rgb = customArgb! & 0x00FFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }

  static VideoSwipeLookupHighlightColorSpec fromWire(String? wire) {
    if (wire == null) return defaultSpec;
    final String trimmed = wire.trim();
    for (final VideoSwipeLookupHighlightColor p
        in VideoSwipeLookupHighlightColor.values) {
      if (trimmed == p.wire) {
        return VideoSwipeLookupHighlightColorSpec.preset(p);
      }
    }
    final RegExpMatch? match = _strictHexPattern.firstMatch(trimmed);
    if (match != null) {
      final int rgb = int.parse(match.group(1)!, radix: 16);
      return VideoSwipeLookupHighlightColorSpec._custom(0xFF000000 | rgb);
    }
    return defaultSpec;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is VideoSwipeLookupHighlightColorSpec &&
          preset == other.preset &&
          customArgb == other.customArgb;

  @override
  int get hashCode => Object.hash(preset, customArgb);
}

/// Behavior when pushing past the first/last word of a subtitle cue.
enum VideoSwipeLookupEdgeNavigationMode {
  peek('peek'),
  seek('seek');

  const VideoSwipeLookupEdgeNavigationMode(this.wire);

  final String wire;

  static VideoSwipeLookupEdgeNavigationMode fromWire(String? wire) =>
      wire == seek.wire ? seek : peek;
}

/// Standard extensible parameter keys stored in `VideoTouchGesture.params`.
abstract final class VideoTouchParamKeys {
  static const String seconds = 'seconds';
  static const String speed = 'speed';
  static const String dragModulatesSpeed = 'dragModulatesSpeed';
  static const String sensitivity = 'sensitivity';
  static const String invertDirection = 'invertDirection';
  static const String mode = 'mode';
  static const String targetProfileId = 'targetProfileId';

  // Phase G4 Swipe-to-Lookup parameters.
  static const String autoPauseOnStart = 'autoPauseOnStart';
  static const String resumeOnRelease = 'resumeOnRelease';
  static const String dismissOnRelease = 'dismissOnRelease';
  static const String wordStepPixels = 'wordStepPixels';
  static const String startMode = 'startMode';
  static const String speedCurve = 'speedCurve';
  static const String edgeNavigation = 'edgeNavigation';
  static const String edgeNavigationMode = 'edgeNavigationMode';
  static const String edgeResistanceDp = 'edgeResistanceDp';
  static const String cancelThresholdDp = 'cancelThresholdDp';
  static const String highlightStyle = 'highlightStyle';
  static const String highlightColor = 'highlightColor';
  static const String showPeekOffsetBadge = 'showPeekOffsetBadge';
  static const String showEdgeIndicator = 'showEdgeIndicator';
  static const String showCancelPill = 'showCancelPill';
  static const String hapticOnWord = 'hapticOnWord';
  static const String hapticOnEdgeAndCancel = 'hapticOnEdgeAndCancel';
}

/// Complete catalog of actions assignable to video touch gestures.
enum VideoTouchAction {
  // ── Continuous actions ────────────────────────────────────────────────────
  adjustVolume(
    'adjust_volume',
    VideoTouchActionKind.continuous,
    VideoTouchActionCategory.continuous,
  ),
  adjustBrightness(
    'adjust_brightness',
    VideoTouchActionKind.continuous,
    VideoTouchActionCategory.continuous,
  ),
  scrubSeek(
    'scrub_seek',
    VideoTouchActionKind.continuous,
    VideoTouchActionCategory.continuous,
  ),
  scrubSpeed(
    'scrub_speed',
    VideoTouchActionKind.continuous,
    VideoTouchActionCategory.continuous,
  ),

  /// Continuous 120 Hz Swipe-to-Lookup word scrubbing (Phase G4).
  swipeToLookup(
    'swipe_to_lookup',
    VideoTouchActionKind.continuous,
    VideoTouchActionCategory.lookup,
  ),

  // ── Hold & Release actions ────────────────────────────────────────────────
  temporarySpeed(
    'temporary_speed',
    VideoTouchActionKind.holdAndRelease,
    VideoTouchActionCategory.holdAndRelease,
  ),
  temporaryMute(
    'temporary_mute',
    VideoTouchActionKind.holdAndRelease,
    VideoTouchActionCategory.holdAndRelease,
  ),
  temporaryPause(
    'temporary_pause',
    VideoTouchActionKind.holdAndRelease,
    VideoTouchActionCategory.holdAndRelease,
  ),
  temporaryRevealSubtitle(
    'temporary_reveal_subtitle',
    VideoTouchActionKind.holdAndRelease,
    VideoTouchActionCategory.holdAndRelease,
  ),
  temporaryRevealSecondarySubtitle(
    'temporary_reveal_secondary_subtitle',
    VideoTouchActionKind.holdAndRelease,
    VideoTouchActionCategory.holdAndRelease,
  ),

  // ── Discrete touch/system/extended actions ────────────────────────────────
  none('none', VideoTouchActionKind.discrete, VideoTouchActionCategory.system),
  toggleControls(
    'toggle_controls',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.system,
  ),
  switchGestureProfile(
    'switch_gesture_profile',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.system,
  ),
  toggleOrientation(
    'toggle_orientation',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.view,
  ),
  cycleVideoFitMode(
    'cycle_video_fit_mode',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.view,
  ),
  toggleDanmaku(
    'toggle_danmaku',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.view,
  ),
  toggleLiveChat(
    'toggle_live_chat',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.view,
  ),
  openMineQueue(
    'open_mine_queue',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.study,
  ),
  setSpeedPreset(
    'set_speed_preset',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.speed,
  ),
  dismissDictionary(
    'dismiss_dictionary',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.study,
    shortcutAction: ShortcutAction.videoDismissDict,
  ),

  // ── Discrete playback control actions (mapped to ShortcutAction) ──────────
  togglePlayPause(
    'toggle_play_pause',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.playback,
    shortcutAction: ShortcutAction.videoTogglePlayPause,
  ),
  play(
    'play',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.playback,
    shortcutAction: ShortcutAction.videoPlay,
  ),
  pause(
    'pause',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.playback,
    shortcutAction: ShortcutAction.videoPause,
  ),
  seekBackward(
    'seek_backward',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.playback,
    shortcutAction: ShortcutAction.videoSeekBackward,
  ),
  seekForward(
    'seek_forward',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.playback,
    shortcutAction: ShortcutAction.videoSeekForward,
  ),
  longSeekBackward(
    'long_seek_backward',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.playback,
    shortcutAction: ShortcutAction.videoLongSeekBackward,
  ),
  longSeekForward(
    'long_seek_forward',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.playback,
    shortcutAction: ShortcutAction.videoLongSeekForward,
  ),
  previousFrame(
    'previous_frame',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.playback,
    shortcutAction: ShortcutAction.videoPreviousFrame,
  ),
  nextFrame(
    'next_frame',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.playback,
    shortcutAction: ShortcutAction.videoNextFrame,
  ),

  // ── Discrete speed actions ────────────────────────────────────────────────
  speedUp(
    'speed_up',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.speed,
    shortcutAction: ShortcutAction.videoSpeedUp,
  ),
  speedDown(
    'speed_down',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.speed,
    shortcutAction: ShortcutAction.videoSpeedDown,
  ),
  resetSpeed(
    'reset_speed',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.speed,
    shortcutAction: ShortcutAction.videoResetSpeed,
  ),
  toggleCustomSpeed(
    'toggle_custom_speed',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.speed,
    shortcutAction: ShortcutAction.videoToggleCustomSpeed,
  ),

  // ── Discrete subtitle jump / replay / loop actions ────────────────────────
  previousSubtitle(
    'previous_subtitle',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.subtitle,
    shortcutAction: ShortcutAction.videoPreviousSubtitle,
  ),
  nextSubtitle(
    'next_subtitle',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.subtitle,
    shortcutAction: ShortcutAction.videoNextSubtitle,
  ),
  replayCurrentSubtitle(
    'replay_current_subtitle',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.subtitle,
    shortcutAction: ShortcutAction.videoReplayCurrentSubtitle,
  ),
  replayPreviousSubtitle(
    'replay_previous_subtitle',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.subtitle,
    shortcutAction: ShortcutAction.videoReplayPreviousSubtitle,
  ),
  copyCurrentSubtitle(
    'copy_current_subtitle',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.subtitle,
    shortcutAction: ShortcutAction.videoCopyCurrentSubtitle,
  ),
  copyCurrentSecondarySubtitle(
    'copy_current_secondary_subtitle',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.subtitle,
    shortcutAction: ShortcutAction.videoCopyCurrentSecondarySubtitle,
  ),
  toggleLoopCurrentSubtitle(
    'toggle_loop_current_subtitle',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.subtitle,
    shortcutAction: ShortcutAction.videoToggleLoopCurrentSubtitle,
  ),
  replayCueThenPause(
    'replay_cue_then_pause',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.subtitle,
    shortcutAction: ShortcutAction.videoReplayCueThenPause,
  ),
  toggleAutoPauseAtCueEnd(
    'toggle_auto_pause_at_cue_end',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.subtitle,
    shortcutAction: ShortcutAction.videoToggleAutoPauseAtCueEnd,
  ),
  toggleAbLoop(
    'toggle_ab_loop',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.subtitle,
    shortcutAction: ShortcutAction.videoToggleAbLoop,
  ),

  // ── Discrete chapter actions ──────────────────────────────────────────────
  previousChapter(
    'previous_chapter',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.chapter,
    shortcutAction: ShortcutAction.videoPreviousChapter,
  ),
  nextChapter(
    'next_chapter',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.chapter,
    shortcutAction: ShortcutAction.videoNextChapter,
  ),
  toggleChapterList(
    'toggle_chapter_list',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.chapter,
    shortcutAction: ShortcutAction.videoToggleChapterList,
  ),

  // ── Discrete subtitle display / obscure / align actions ───────────────────
  toggleSubtitleList(
    'toggle_subtitle_list',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.subtitle,
    shortcutAction: ShortcutAction.videoToggleSubtitleList,
  ),
  searchSubtitleList(
    'search_subtitle_list',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.subtitle,
    shortcutAction: ShortcutAction.videoSearchSubtitleList,
  ),
  toggleSubtitleBlur(
    'toggle_subtitle_blur',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.subtitle,
    shortcutAction: ShortcutAction.videoToggleSubtitleBlur,
  ),
  cycleSubtitleObscure(
    'cycle_subtitle_obscure',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.subtitle,
    shortcutAction: ShortcutAction.videoCycleSubtitleObscure,
  ),
  toggleSubtitleHide(
    'toggle_subtitle_hide',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.subtitle,
    shortcutAction: ShortcutAction.videoToggleSubtitleHide,
  ),
  cycleSecondarySubtitleObscure(
    'cycle_secondary_subtitle_obscure',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.subtitle,
    shortcutAction: ShortcutAction.videoCycleSecondarySubtitleObscure,
  ),
  toggleSecondarySubtitleHide(
    'toggle_secondary_subtitle_hide',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.subtitle,
    shortcutAction: ShortcutAction.videoToggleSecondarySubtitleHide,
  ),
  openSubtitleAlign(
    'open_subtitle_align',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.subtitle,
    shortcutAction: ShortcutAction.videoOpenSubtitleAlign,
  ),
  subtitleDelayIncrease(
    'subtitle_delay_increase',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.subtitle,
    shortcutAction: ShortcutAction.videoSubtitleDelayIncrease,
  ),
  subtitleDelayDecrease(
    'subtitle_delay_decrease',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.subtitle,
    shortcutAction: ShortcutAction.videoSubtitleDelayDecrease,
  ),
  alignSubtitleToPrev(
    'align_subtitle_to_prev',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.subtitle,
    shortcutAction: ShortcutAction.videoAlignSubtitleToPrev,
  ),
  alignSubtitleToNext(
    'align_subtitle_to_next',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.subtitle,
    shortcutAction: ShortcutAction.videoAlignSubtitleToNext,
  ),

  // ── Discrete audio actions ────────────────────────────────────────────────
  volumeUp(
    'volume_up',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.audio,
    shortcutAction: ShortcutAction.videoVolumeUp,
  ),
  volumeDown(
    'volume_down',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.audio,
    shortcutAction: ShortcutAction.videoVolumeDown,
  ),
  toggleMute(
    'toggle_mute',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.audio,
    shortcutAction: ShortcutAction.videoToggleMute,
  ),

  // ── Discrete view / episode / track actions ───────────────────────────────
  toggleFullscreen(
    'toggle_fullscreen',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.view,
    shortcutAction: ShortcutAction.videoToggleFullscreen,
  ),
  toggleMiniWindow(
    'toggle_mini_window',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.view,
    shortcutAction: ShortcutAction.videoToggleMiniWindow,
  ),
  toggleMiniChrome(
    'toggle_mini_chrome',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.view,
    shortcutAction: ShortcutAction.videoToggleMiniChrome,
  ),
  screenshot(
    'screenshot',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.view,
    shortcutAction: ShortcutAction.videoScreenshot,
  ),
  screenshotSubtitled(
    'screenshot_subtitled',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.view,
    shortcutAction: ShortcutAction.videoScreenshotSubtitled,
  ),
  ocrFrame(
    'ocr_frame',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.study,
    shortcutAction: ShortcutAction.videoOcrFrame,
  ),
  toggleShaderCompare(
    'toggle_shader_compare',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.view,
    shortcutAction: ShortcutAction.videoToggleShaderCompare,
  ),
  toggleImmersiveLock(
    'toggle_immersive_lock',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.view,
    shortcutAction: ShortcutAction.videoToggleImmersiveLock,
  ),
  toggleFavoriteSentence(
    'toggle_favorite_sentence',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.study,
    shortcutAction: ShortcutAction.videoToggleFavoriteSentence,
  ),
  enterCaret(
    'enter_caret',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.study,
    shortcutAction: ShortcutAction.videoEnterCaret,
  ),
  openStatistics(
    'open_statistics',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.study,
    shortcutAction: ShortcutAction.videoOpenStatistics,
  ),
  toggleStudyClock(
    'toggle_study_clock',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.study,
    shortcutAction: ShortcutAction.videoToggleStudyClock,
  ),
  toggleEpisodeList(
    'toggle_episode_list',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.view,
    shortcutAction: ShortcutAction.videoToggleEpisodeList,
  ),
  previousEpisode(
    'previous_episode',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.playback,
    shortcutAction: ShortcutAction.videoPreviousEpisode,
  ),
  nextEpisode(
    'next_episode',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.playback,
    shortcutAction: ShortcutAction.videoNextEpisode,
  ),
  openSubtitleTrack(
    'open_subtitle_track',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.subtitle,
    shortcutAction: ShortcutAction.videoOpenSubtitleTrack,
  ),
  openAudioTrack(
    'open_audio_track',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.audio,
    shortcutAction: ShortcutAction.videoOpenAudioTrack,
  ),
  openSettings(
    'open_settings',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.system,
    shortcutAction: ShortcutAction.videoOpenSettings,
  ),
  back(
    'back',
    VideoTouchActionKind.discrete,
    VideoTouchActionCategory.system,
    shortcutAction: ShortcutAction.globalBack,
  );

  const VideoTouchAction(
    this.wire,
    this.kind,
    this.category, {
    this.shortcutAction,
  });

  final String wire;
  final VideoTouchActionKind kind;
  final VideoTouchActionCategory category;

  /// Matching [ShortcutAction] when backed by an existing player shortcut.
  final ShortcutAction? shortcutAction;

  /// Retained getter for picker filters; `false` once Phase G4 shipped.
  bool get isReservedFutureAction => false;

  static final Map<String, VideoTouchAction> _byWire =
      <String, VideoTouchAction>{
        for (final VideoTouchAction action in VideoTouchAction.values)
          action.wire: action,
      };

  static VideoTouchAction? fromWire(String? wire) =>
      wire == null ? null : _byWire[wire];
}

/// Actions in `kVideoAssignableActions` intentionally superseded/deduplicated
/// in the touch gesture catalog:
/// - `globalToggleFullscreen`: duplicates `videoToggleFullscreen`.
/// - `videoHoldSpeed`: superseded by `VideoTouchAction.temporarySpeed` on
///   `VideoTouchTrigger.holdAndRelease`.
const Set<ShortcutAction> kVideoTouchSupersededShortcutActions =
    <ShortcutAction>{
      ShortcutAction.globalToggleFullscreen,
      ShortcutAction.videoHoldSpeed,
    };

/// Whether [trigger] and [action] share a compatible execution kind.
bool isTriggerCompatibleWithAction(
  VideoTouchTrigger trigger,
  VideoTouchAction action,
) => switch (trigger.kind) {
  VideoTouchTriggerKind.discrete =>
    action.kind == VideoTouchActionKind.discrete,
  VideoTouchTriggerKind.continuous =>
    action.kind == VideoTouchActionKind.continuous,
  VideoTouchTriggerKind.holdAndRelease =>
    action.kind == VideoTouchActionKind.holdAndRelease,
};

/// Reason why a [VideoTouchAction] is unavailable on a given [VideoTouchPlatform].
enum VideoTouchPlatformUnavailableReason {
  desktopNoBrightness,
  desktopNoOrientationToggle,
  iosNoPictureInPicture,
  mobileNoFrameStep,
  mobileNoMiniChrome,
}

/// Returns the platform unavailability reason for [action] on [platform], or
/// `null` when fully supported.
VideoTouchPlatformUnavailableReason? videoTouchActionUnavailableReason(
  VideoTouchAction action,
  VideoTouchPlatform platform,
) => switch (action) {
  VideoTouchAction.adjustBrightness when platform.isDesktop =>
    VideoTouchPlatformUnavailableReason.desktopNoBrightness,
  VideoTouchAction.toggleOrientation when platform.isDesktop =>
    VideoTouchPlatformUnavailableReason.desktopNoOrientationToggle,
  VideoTouchAction.toggleMiniWindow when platform == VideoTouchPlatform.ios =>
    VideoTouchPlatformUnavailableReason.iosNoPictureInPicture,
  VideoTouchAction.previousFrame || VideoTouchAction.nextFrame
      when platform.isMobile =>
    VideoTouchPlatformUnavailableReason.mobileNoFrameStep,
  VideoTouchAction.toggleMiniChrome when platform.isMobile =>
    VideoTouchPlatformUnavailableReason.mobileNoMiniChrome,
  _ => null,
};

/// Whether [action] is available on [platform].
bool isVideoTouchActionAvailableOn(
  VideoTouchAction action,
  VideoTouchPlatform platform,
) => videoTouchActionUnavailableReason(action, platform) == null;

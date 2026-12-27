/// Pure-Dart media-neutral platform, trigger, orientation, scope, parameter,
/// and Swipe-to-Lookup style specifications shared by Video and Reader touch
/// gesture systems.
///
/// Deliberately avoids `package:flutter/*`, `dart:ui`, `dart:io`, and
/// `Platform.isIOS` so domain layers remain 100% pure Dart and compliant with
/// `ios_store_compliance_guard_test`.
library;

/// Pure-Dart platform enumeration for gesture capability diagnostics.
enum TouchPlatform {
  android,
  ios,
  windows,
  macos,
  linux;

  bool get isMobile => this == android || this == ios;
  bool get isDesktop => this == windows || this == macos || this == linux;
}

/// High-level execution kind of a touch trigger.
enum TouchTriggerKind { discrete, continuous, holdAndRelease }

/// Primary movement axis of a touch trigger (used for conflict detection).
enum TouchAxis { none, horizontal, vertical }

/// All supported touch gesture triggers shared across media surfaces.
enum TouchTrigger {
  singleTap(
    'single_tap',
    TouchTriggerKind.discrete,
    TouchAxis.none,
    tapCount: 1,
  ),
  doubleTap(
    'double_tap',
    TouchTriggerKind.discrete,
    TouchAxis.none,
    tapCount: 2,
  ),
  tripleTap(
    'triple_tap',
    TouchTriggerKind.discrete,
    TouchAxis.none,
    tapCount: 3,
  ),
  longPress('long_press', TouchTriggerKind.discrete, TouchAxis.none),
  holdAndRelease(
    'hold_and_release',
    TouchTriggerKind.holdAndRelease,
    TouchAxis.none,
  ),
  swipeLeft('swipe_left', TouchTriggerKind.discrete, TouchAxis.horizontal),
  swipeRight('swipe_right', TouchTriggerKind.discrete, TouchAxis.horizontal),
  swipeUp('swipe_up', TouchTriggerKind.discrete, TouchAxis.vertical),
  swipeDown('swipe_down', TouchTriggerKind.discrete, TouchAxis.vertical),
  dragHorizontal(
    'drag_horizontal',
    TouchTriggerKind.continuous,
    TouchAxis.horizontal,
  ),
  dragVertical(
    'drag_vertical',
    TouchTriggerKind.continuous,
    TouchAxis.vertical,
  );

  const TouchTrigger(this.wire, this.kind, this.axis, {this.tapCount = 0});

  final String wire;
  final TouchTriggerKind kind;
  final TouchAxis axis;

  /// Number of taps for multi-tap triggers (`1`, `2`, `3`), or `0` otherwise.
  final int tapCount;

  bool get isMultiTapFamily => tapCount > 0;
  bool get isDiscreteSwipe =>
      this == swipeLeft ||
      this == swipeRight ||
      this == swipeUp ||
      this == swipeDown;
  bool get isContinuousDrag => kind == TouchTriggerKind.continuous;
  bool get isHoldTrigger => this == longPress || this == holdAndRelease;

  /// Swaps `swipeLeft ↔ swipeRight`; leaves all other triggers unchanged.
  TouchTrigger mirrorHorizontally() => switch (this) {
    TouchTrigger.swipeLeft => TouchTrigger.swipeRight,
    TouchTrigger.swipeRight => TouchTrigger.swipeLeft,
    _ => this,
  };

  static final Map<String, TouchTrigger> _byWire = <String, TouchTrigger>{
    for (final TouchTrigger trigger in TouchTrigger.values)
      trigger.wire: trigger,
  };

  static TouchTrigger? fromWire(String? wire) =>
      wire == null ? null : _byWire[wire];
}

/// Execution kind of a touch action (must match its trigger's kind).
enum TouchActionKind { discrete, continuous, holdAndRelease }

/// Switch mode for profile-switching actions.
enum TouchSwitchProfileMode {
  cycle('cycle'),
  specific('specific');

  const TouchSwitchProfileMode(this.wire);

  final String wire;

  static TouchSwitchProfileMode fromWire(String? wire) =>
      wire == specific.wire ? specific : cycle;
}

/// Orientation slot for touch gesture bindings.
enum TouchOrientation {
  landscape('landscape'),
  portrait('portrait');

  const TouchOrientation(this.wire);

  final String wire;

  TouchOrientation get opposite => this == landscape ? portrait : landscape;

  static TouchOrientation? fromWire(String? wire) {
    if (wire == null) return null;
    for (final TouchOrientation o in TouchOrientation.values) {
      if (o.wire == wire) return o;
    }
    return null;
  }
}

/// Scope owning a gesture binding.
enum TouchGestureScope { global, profile }

/// Initial word selection mode for Swipe-to-Lookup.
enum SwipeLookupStartMode {
  directional('directional'),
  firstWord('first_word');

  const SwipeLookupStartMode(this.wire);

  final String wire;

  static SwipeLookupStartMode fromWire(String? wire) =>
      wire == firstWord.wire ? firstWord : directional;
}

/// Velocity-adaptive acceleration curve for Swipe-to-Lookup.
enum SwipeLookupSpeedCurve {
  linear('linear', 1.0),
  balanced('balanced', 2.4),
  expressive('expressive', 3.5);

  const SwipeLookupSpeedCurve(this.wire, this.maxGain);

  final String wire;
  final double maxGain;

  static SwipeLookupSpeedCurve fromWire(String? wire) => switch (wire) {
    'linear' => linear,
    'expressive' => expressive,
    _ => balanced,
  };
}

/// Visual highlight style rendered during Swipe-to-Lookup.
enum SwipeLookupHighlightStyle {
  pill('pill'),
  underline('underline'),
  outline('outline'),
  textColor('text_color');

  const SwipeLookupHighlightStyle(this.wire);

  final String wire;

  static SwipeLookupHighlightStyle fromWire(String? wire) => switch (wire) {
    'underline' => underline,
    'outline' => outline,
    'text_color' => textColor,
    _ => pill,
  };
}

/// Curated high-contrast highlight colors for Swipe-to-Lookup.
enum SwipeLookupHighlightColor {
  amber('amber'),
  accent('accent'),
  cyan('cyan'),
  lime('lime'),
  magenta('magenta'),
  white('white');

  const SwipeLookupHighlightColor(this.wire);

  final String wire;

  static SwipeLookupHighlightColor fromWire(String? wire) => switch (wire) {
    'accent' => accent,
    'cyan' => cyan,
    'lime' => lime,
    'magenta' => magenta,
    'white' => white,
    _ => amber,
  };
}

/// Pure-Dart wire representation for Swipe-to-Lookup highlight color: either
/// one of the 6 curated [SwipeLookupHighlightColor] presets or a custom opaque
/// `#RRGGBB` color stored in the same `highlightColor` parameter key.
class SwipeLookupHighlightColorSpec {
  const SwipeLookupHighlightColorSpec.preset(
    SwipeLookupHighlightColor this.preset,
  ) : customArgb = null;

  const SwipeLookupHighlightColorSpec._custom(int this.customArgb)
    : preset = null;

  factory SwipeLookupHighlightColorSpec.custom(int argb) =>
      SwipeLookupHighlightColorSpec._custom(0xFF000000 | (argb & 0x00FFFFFF));

  static const SwipeLookupHighlightColorSpec defaultSpec =
      SwipeLookupHighlightColorSpec.preset(SwipeLookupHighlightColor.amber);

  static final RegExp _strictHexPattern = RegExp(r'^#([0-9a-fA-F]{6})$');

  final SwipeLookupHighlightColor? preset;
  final int? customArgb;

  bool get isCustom => customArgb != null;

  String get wire {
    final SwipeLookupHighlightColor? p = preset;
    if (p != null) return p.wire;
    final int rgb = customArgb! & 0x00FFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }

  static SwipeLookupHighlightColorSpec fromWire(String? wire) {
    if (wire == null) return defaultSpec;
    final String trimmed = wire.trim();
    for (final SwipeLookupHighlightColor p
        in SwipeLookupHighlightColor.values) {
      if (trimmed == p.wire) {
        return SwipeLookupHighlightColorSpec.preset(p);
      }
    }
    final RegExpMatch? match = _strictHexPattern.firstMatch(trimmed);
    if (match != null) {
      final int rgb = int.parse(match.group(1)!, radix: 16);
      return SwipeLookupHighlightColorSpec._custom(0xFF000000 | rgb);
    }
    return defaultSpec;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SwipeLookupHighlightColorSpec &&
          preset == other.preset &&
          customArgb == other.customArgb;

  @override
  int get hashCode => Object.hash(preset, customArgb);
}

/// Behavior when pushing past the first/last word of a sentence/cue.
enum SwipeLookupEdgeNavigationMode {
  peek('peek'),
  seek('seek');

  const SwipeLookupEdgeNavigationMode(this.wire);

  final String wire;

  static SwipeLookupEdgeNavigationMode fromWire(String? wire) =>
      wire == seek.wire ? seek : peek;
}

/// Target selection policy when the active audiobook cue is off-screen.
enum SwipeLookupOffscreenSource {
  smartByAudioState('smart_by_audio_state'),
  alwaysAudiobook('always_audiobook'),
  alwaysUnderFinger('always_under_finger');

  const SwipeLookupOffscreenSource(this.wire);

  final String wire;

  static SwipeLookupOffscreenSource fromWire(String? wire) {
    if (wire == alwaysAudiobook.wire) return alwaysAudiobook;
    if (wire == alwaysUnderFinger.wire) return alwaysUnderFinger;
    return smartByAudioState;
  }
}

/// Vertical anchor position for the Reader floating Swipe-to-Lookup strip.
enum SwipeLookupFloatingStripPosition {
  upperThird('upper_third'),
  center('center'),
  bottom('bottom');

  const SwipeLookupFloatingStripPosition(this.wire);

  final String wire;

  static SwipeLookupFloatingStripPosition fromWire(String? wire) {
    if (wire == center.wire) return center;
    if (wire == bottom.wire) return bottom;
    return upperThird;
  }
}

/// Standard extensible parameter keys stored in `TouchGesture.params`.
abstract final class TouchParamKeys {
  static const String seconds = 'seconds';
  static const String speed = 'speed';
  static const String dragModulatesSpeed = 'dragModulatesSpeed';
  static const String sensitivity = 'sensitivity';
  static const String invertDirection = 'invertDirection';
  static const String mode = 'mode';
  static const String targetProfileId = 'targetProfileId';

  // Swipe-to-Lookup parameters.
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

  /// Reader extension: when `true` (default), Swipe-to-Lookup on a book
  /// without synchronized audiobook targets the visible sentence at touch Y.
  static const String fallbackToVisibleSentence = 'fallbackToVisibleSentence';

  /// Reader extension: target selection when the active audiobook cue is
  /// outside the viewport (`smart_by_audio_state` default).
  static const String offscreenSource = 'offscreenSource';

  /// Reader extension: when `true` in `peek` mode, smoothly scroll within the
  /// same chapter to reveal off-screen peeked sentences (never across chapters).
  static const String autoScrollOnPeek = 'autoScrollOnPeek';

  /// Reader extension: vertical placement for the floating mini-strip
  /// (`upper_third` default).
  static const String floatingStripPosition = 'floatingStripPosition';
}

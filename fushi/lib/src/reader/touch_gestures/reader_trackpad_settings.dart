import 'dart:math' as math;

import 'package:meta/meta.dart';

import 'package:fushi/src/media/touch_gestures/touch_gesture_area.dart';
import 'package:fushi/src/media/touch_gestures/touch_gesture_types.dart';
import 'package:fushi/src/reader/touch_gestures/reader_touch_gesture_catalog.dart';
import 'package:fushi/src/reader/touch_gestures/reader_touch_gesture_config.dart';
import 'package:fushi/src/reader/touch_gestures/reader_touch_gesture_engine.dart';

/// Vertical placement mode for the Reader bottom thumb trackpad.
enum ReaderTrackpadMode {
  /// Dedicated space strictly below `InAppWebView` (0 px overlap = 0 `ImageReader`
  /// overlay cost in Android Hybrid Composition).
  reservedSpace('reserved'),

  /// Floating touch strip overlaid on top of the reading surface.
  overlay('overlay');

  const ReaderTrackpadMode(this.wire);
  final String wire;

  static ReaderTrackpadMode fromWire(Object? raw) {
    if (raw is String) {
      for (final ReaderTrackpadMode value in values) {
        if (value.wire == raw) return value;
      }
    }
    return ReaderTrackpadMode.reservedSpace;
  }
}

/// Adaptation policy for Landscape when [ReaderTrackpadMode.reservedSpace] is selected.
enum ReaderTrackpadLandscapeBehavior {
  /// Keep reserved space below the WebView using a tighter compact strip (`<= 44 dp`).
  compactReserved('compact_reserved'),

  /// Automatically switch to overlay in Landscape to maximize reading height.
  overlayInLandscape('overlay_in_landscape');

  const ReaderTrackpadLandscapeBehavior(this.wire);
  final String wire;

  static ReaderTrackpadLandscapeBehavior fromWire(Object? raw) {
    if (raw is String) {
      for (final ReaderTrackpadLandscapeBehavior value in values) {
        if (value.wire == raw) return value;
      }
    }
    return ReaderTrackpadLandscapeBehavior.compactReserved;
  }
}

/// Visibility policy for subtle ghost markers inside the Reader trackpad.
enum ReaderTrackpadMarkerVisibility {
  /// Completely invisible (0 marker paint cost).
  off('off'),

  /// Shown briefly on book open or toolbar dismissal (~1.8 s), then fades out.
  onOpenAndBars('on_open_and_bars'),

  /// Always subtly visible inside the trackpad.
  alwaysSubtle('always_subtle');

  const ReaderTrackpadMarkerVisibility(this.wire);
  final String wire;

  static ReaderTrackpadMarkerVisibility fromWire(Object? raw) {
    if (raw is String) {
      for (final ReaderTrackpadMarkerVisibility value in values) {
        if (value.wire == raw) return value;
      }
    }
    return ReaderTrackpadMarkerVisibility.onOpenAndBars;
  }
}

/// Visual rendering style for trackpad ghost markers.
enum ReaderTrackpadMarkerStyle {
  minimalIcons('minimal_icons'),
  dots('dots'),
  thinDividers('thin_dividers'),
  outlines('outlines');

  const ReaderTrackpadMarkerStyle(this.wire);
  final String wire;

  static ReaderTrackpadMarkerStyle fromWire(Object? raw) {
    if (raw is String) {
      for (final ReaderTrackpadMarkerStyle value in values) {
        if (value.wire == raw) return value;
      }
    }
    return ReaderTrackpadMarkerStyle.minimalIcons;
  }
}

/// Which gesture triggers emit haptic feedback when global haptics are enabled.
enum ReaderTouchHapticScope {
  /// Executable trackpad taps, discrete swipes, multi-taps, hold starts, and
  /// brightness `Auto` boundary crossings.
  trackpadAndGestures('trackpad_and_gestures'),

  /// Only `longPress`/`holdAndRelease` starts and brightness `Auto` crossings.
  holdAndBoundariesOnly('hold_and_boundaries_only');

  const ReaderTouchHapticScope(this.wire);
  final String wire;

  static ReaderTouchHapticScope fromWire(Object? raw) {
    if (raw is String) {
      for (final ReaderTouchHapticScope value in values) {
        if (value.wire == raw) return value;
      }
    }
    return ReaderTouchHapticScope.trackpadAndGestures;
  }
}

/// Tactile strength for Reader gesture haptics.
enum ReaderTouchHapticStrength {
  light('light'),
  medium('medium');

  const ReaderTouchHapticStrength(this.wire);
  final String wire;

  static ReaderTouchHapticStrength fromWire(Object? raw) {
    if (raw is String) {
      for (final ReaderTouchHapticStrength value in values) {
        if (value.wire == raw) return value;
      }
    }
    return ReaderTouchHapticStrength.light;
  }
}

/// Normalizes a `#RRGGBB` hex string to uppercase, or returns `null` if invalid.
String? normalizeReaderTrackpadColorHex(Object? raw) {
  if (raw is! String) return null;
  final String trimmed = raw.trim();
  if (!RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(trimmed)) return null;
  return trimmed.toUpperCase();
}

/// Pure-Dart preferences for the Reader bottom thumb trackpad, ghost markers,
/// tap pulse, and haptic feedback.
///
/// Stored forward-compatibly inside
/// `TouchGestureGlobalSettings.unknownFields['readerTrackpad']` so schema `v: 1`
/// remains 100% compatible with R1/R2 and Video JSON never receives these keys.
@immutable
class ReaderTrackpadSettings {
  const ReaderTrackpadSettings._({
    required this.mode,
    required this.heightDp,
    required this.landscapeHeightDp,
    required this.landscapeBehavior,
    required this.markerVisibility,
    required this.markerStyle,
    required this.markerOpacity,
    required this.markerColorHex,
    required this.tapPulseEnabled,
    required this.hapticScope,
    required this.hapticStrength,
    required this.unknownFields,
  });

  factory ReaderTrackpadSettings({
    ReaderTrackpadMode mode = ReaderTrackpadMode.reservedSpace,
    int heightDp = defaultHeightDp,
    int landscapeHeightDp = defaultLandscapeHeightDp,
    ReaderTrackpadLandscapeBehavior landscapeBehavior =
        ReaderTrackpadLandscapeBehavior.compactReserved,
    ReaderTrackpadMarkerVisibility markerVisibility =
        ReaderTrackpadMarkerVisibility.onOpenAndBars,
    ReaderTrackpadMarkerStyle markerStyle =
        ReaderTrackpadMarkerStyle.minimalIcons,
    double markerOpacity = defaultMarkerOpacity,
    String? markerColorHex,
    bool tapPulseEnabled = true,
    ReaderTouchHapticScope hapticScope =
        ReaderTouchHapticScope.trackpadAndGestures,
    ReaderTouchHapticStrength hapticStrength = ReaderTouchHapticStrength.light,
    Map<String, Object?> unknownFields = const <String, Object?>{},
  }) {
    final double clampedOpacity = markerOpacity.isFinite
        ? (markerOpacity.clamp(minMarkerOpacity, maxMarkerOpacity) * 100.0)
                  .round() /
              100.0
        : defaultMarkerOpacity;
    return ReaderTrackpadSettings._(
      mode: mode,
      heightDp: heightDp.clamp(minHeightDp, maxHeightDp),
      landscapeHeightDp: landscapeHeightDp.clamp(
        minLandscapeHeightDp,
        maxLandscapeHeightDp,
      ),
      landscapeBehavior: landscapeBehavior,
      markerVisibility: markerVisibility,
      markerStyle: markerStyle,
      markerOpacity: clampedOpacity,
      markerColorHex: normalizeReaderTrackpadColorHex(markerColorHex),
      tapPulseEnabled: tapPulseEnabled,
      hapticScope: hapticScope,
      hapticStrength: hapticStrength,
      unknownFields: _freezeTrackpadMap(unknownFields),
    );
  }

  static const String kStorageKey = 'readerTrackpad';

  static const int minHeightDp = 44;
  static const int maxHeightDp = 76;
  static const int defaultHeightDp = 56;
  static const int minLandscapeHeightDp = 36;
  static const int maxLandscapeHeightDp = 64;
  static const int defaultLandscapeHeightDp = 44;
  static const int landscapeCompactHeightDp = defaultLandscapeHeightDp;

  static const double minMarkerOpacity = 0.05;
  static const double maxMarkerOpacity = 1.0;
  static const double defaultMarkerOpacity = 0.28;

  static const ReaderTrackpadSettings defaults = ReaderTrackpadSettings._(
    mode: ReaderTrackpadMode.reservedSpace,
    heightDp: defaultHeightDp,
    landscapeHeightDp: defaultLandscapeHeightDp,
    landscapeBehavior: ReaderTrackpadLandscapeBehavior.compactReserved,
    markerVisibility: ReaderTrackpadMarkerVisibility.onOpenAndBars,
    markerStyle: ReaderTrackpadMarkerStyle.minimalIcons,
    markerOpacity: defaultMarkerOpacity,
    markerColorHex: null,
    tapPulseEnabled: true,
    hapticScope: ReaderTouchHapticScope.trackpadAndGestures,
    hapticStrength: ReaderTouchHapticStrength.light,
    unknownFields: <String, Object?>{},
  );

  static const Set<String> _knownKeys = <String>{
    'mode',
    'heightDp',
    'landscapeHeightDp',
    'landscapeBehavior',
    'markerVisibility',
    'markerStyle',
    'markerOpacity',
    'markerColorHex',
    'tapPulseEnabled',
    'hapticScope',
    'hapticStrength',
  };

  final ReaderTrackpadMode mode;
  final int heightDp;
  final int landscapeHeightDp;
  final ReaderTrackpadLandscapeBehavior landscapeBehavior;
  final ReaderTrackpadMarkerVisibility markerVisibility;
  final ReaderTrackpadMarkerStyle markerStyle;
  final double markerOpacity;
  final String? markerColorHex;
  final bool tapPulseEnabled;
  final ReaderTouchHapticScope hapticScope;
  final ReaderTouchHapticStrength hapticStrength;
  final Map<String, Object?> unknownFields;

  bool get isDefault => this == defaults;

  ReaderTrackpadSettings copyWith({
    ReaderTrackpadMode? mode,
    int? heightDp,
    int? landscapeHeightDp,
    ReaderTrackpadLandscapeBehavior? landscapeBehavior,
    ReaderTrackpadMarkerVisibility? markerVisibility,
    ReaderTrackpadMarkerStyle? markerStyle,
    double? markerOpacity,
    String? markerColorHex,
    bool clearMarkerColor = false,
    bool? tapPulseEnabled,
    ReaderTouchHapticScope? hapticScope,
    ReaderTouchHapticStrength? hapticStrength,
    Map<String, Object?>? unknownFields,
  }) => ReaderTrackpadSettings(
    mode: mode ?? this.mode,
    heightDp: heightDp ?? this.heightDp,
    landscapeHeightDp: landscapeHeightDp ?? this.landscapeHeightDp,
    landscapeBehavior: landscapeBehavior ?? this.landscapeBehavior,
    markerVisibility: markerVisibility ?? this.markerVisibility,
    markerStyle: markerStyle ?? this.markerStyle,
    markerOpacity: markerOpacity ?? this.markerOpacity,
    markerColorHex: clearMarkerColor
        ? null
        : (markerColorHex ?? this.markerColorHex),
    tapPulseEnabled: tapPulseEnabled ?? this.tapPulseEnabled,
    hapticScope: hapticScope ?? this.hapticScope,
    hapticStrength: hapticStrength ?? this.hapticStrength,
    unknownFields: unknownFields ?? this.unknownFields,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    ..._deepCloneTrackpadMap(unknownFields),
    'mode': mode.wire,
    'heightDp': heightDp,
    'landscapeHeightDp': landscapeHeightDp,
    'landscapeBehavior': landscapeBehavior.wire,
    'markerVisibility': markerVisibility.wire,
    'markerStyle': markerStyle.wire,
    'markerOpacity': markerOpacity,
    if (markerColorHex != null) 'markerColorHex': markerColorHex,
    'tapPulseEnabled': tapPulseEnabled,
    'hapticScope': hapticScope.wire,
    'hapticStrength': hapticStrength.wire,
  };

  static ReaderTrackpadSettings fromJson(Object? raw) {
    if (raw is! Map) return defaults;
    final Map<String, Object?> unknown = <String, Object?>{};
    raw.forEach((Object? key, Object? value) {
      if (key is String && !_knownKeys.contains(key)) {
        unknown[key] = _deepCloneTrackpadValue(value);
      }
    });
    final Object? rawHeight = raw['heightDp'];
    final Object? rawLandscapeHeight = raw['landscapeHeightDp'];
    final Object? rawOpacity = raw['markerOpacity'];
    final Object? rawPulse = raw['tapPulseEnabled'];
    return ReaderTrackpadSettings(
      mode: ReaderTrackpadMode.fromWire(raw['mode']),
      heightDp: rawHeight is num && rawHeight.isFinite
          ? rawHeight.round()
          : defaultHeightDp,
      landscapeHeightDp:
          rawLandscapeHeight is num && rawLandscapeHeight.isFinite
          ? rawLandscapeHeight.round()
          : defaultLandscapeHeightDp,
      landscapeBehavior: ReaderTrackpadLandscapeBehavior.fromWire(
        raw['landscapeBehavior'],
      ),
      markerVisibility: ReaderTrackpadMarkerVisibility.fromWire(
        raw['markerVisibility'],
      ),
      markerStyle: ReaderTrackpadMarkerStyle.fromWire(raw['markerStyle']),
      markerOpacity: rawOpacity is num && rawOpacity.isFinite
          ? rawOpacity.toDouble()
          : defaultMarkerOpacity,
      markerColorHex: normalizeReaderTrackpadColorHex(raw['markerColorHex']),
      tapPulseEnabled: rawPulse is bool ? rawPulse : true,
      hapticScope: ReaderTouchHapticScope.fromWire(raw['hapticScope']),
      hapticStrength: ReaderTouchHapticStrength.fromWire(raw['hapticStrength']),
      unknownFields: unknown,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ReaderTrackpadSettings &&
          other.mode == mode &&
          other.heightDp == heightDp &&
          other.landscapeHeightDp == landscapeHeightDp &&
          other.landscapeBehavior == landscapeBehavior &&
          other.markerVisibility == markerVisibility &&
          other.markerStyle == markerStyle &&
          other.markerOpacity == markerOpacity &&
          other.markerColorHex == markerColorHex &&
          other.tapPulseEnabled == tapPulseEnabled &&
          other.hapticScope == hapticScope &&
          other.hapticStrength == hapticStrength &&
          _deepTrackpadEquals(other.unknownFields, unknownFields));

  @override
  int get hashCode => Object.hash(
    mode,
    heightDp,
    landscapeHeightDp,
    landscapeBehavior,
    markerVisibility,
    markerStyle,
    markerOpacity,
    markerColorHex,
    tapPulseEnabled,
    hapticScope,
    hapticStrength,
    _deepTrackpadHash(unknownFields),
  );
}

/// Stabilizes bottom safe inset for `Reserved space` so transiently showing or
/// hiding Android's navigation bar alongside reader controls NEVER resizes
/// `InAppWebView` or triggers text reflow.
double resolveStableTrackpadBottomInset({
  required double currentStableInset,
  required double viewPaddingBottom,
  required bool orientationChanged,
  required bool chromeTransientlyRevealed,
}) {
  final double safeCurrent =
      currentStableInset.isFinite && currentStableInset > 0
      ? currentStableInset
      : 0.0;
  final double safeView = viewPaddingBottom.isFinite && viewPaddingBottom > 0
      ? viewPaddingBottom
      : 0.0;
  if (orientationChanged) return safeView;
  if (chromeTransientlyRevealed) return safeCurrent;
  if (safeCurrent > 0.0) return safeCurrent;
  return safeView;
}

/// Resolved runtime geometry for the Reader bottom thumb trackpad.
@immutable
class ReaderTrackpadResolvedLayout {
  const ReaderTrackpadResolvedLayout({
    required this.active,
    required this.isReservedSpace,
    required this.stripHeightDp,
    required this.bottomSafeDp,
    required this.reservedBottomBandDp,
    required this.anchorTopNormalized,
  });

  final bool active;
  final bool isReservedSpace;
  final double stripHeightDp;
  final double bottomSafeDp;
  final double reservedBottomBandDp;
  final double anchorTopNormalized;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ReaderTrackpadResolvedLayout &&
          other.active == active &&
          other.isReservedSpace == isReservedSpace &&
          other.stripHeightDp == stripHeightDp &&
          other.bottomSafeDp == bottomSafeDp &&
          other.reservedBottomBandDp == reservedBottomBandDp &&
          other.anchorTopNormalized == anchorTopNormalized);

  @override
  int get hashCode => Object.hash(
    active,
    isReservedSpace,
    stripHeightDp,
    bottomSafeDp,
    reservedBottomBandDp,
    anchorTopNormalized,
  );
}

/// Computes the exact runtime layout of the Reader bottom trackpad strip.
ReaderTrackpadResolvedLayout resolveReaderTrackpadLayout({
  required ReaderTouchGestureConfig config,
  required TouchOrientation orientation,
  required TouchPlatform platform,
  required ReaderTouchModeContext mode,
  required double stableBottomInset,
}) {
  final double anchorTop = readerTrackpadTopNormalized(orientation);
  final double safeBottom = stableBottomInset.isFinite && stableBottomInset > 0
      ? stableBottomInset
      : 0.0;
  final bool active =
      platform.isMobile &&
      !mode.isLyricsMode &&
      hasExecutableReaderTrackpadGestures(
        config: config,
        orientation: orientation,
        mode: mode,
      );
  if (!active) {
    return ReaderTrackpadResolvedLayout(
      active: false,
      isReservedSpace: false,
      stripHeightDp: 0.0,
      bottomSafeDp: safeBottom,
      reservedBottomBandDp: 0.0,
      anchorTopNormalized: anchorTop,
    );
  }
  final ReaderTrackpadSettings ts = config.trackpadSettings;
  final bool isReserved =
      ts.mode == ReaderTrackpadMode.reservedSpace &&
      (orientation == TouchOrientation.portrait ||
          ts.landscapeBehavior ==
              ReaderTrackpadLandscapeBehavior.compactReserved);
  final double stripHeight = orientation == TouchOrientation.portrait
      ? ts.heightDp.toDouble()
      : ts.landscapeHeightDp.toDouble();
  return ReaderTrackpadResolvedLayout(
    active: true,
    isReservedSpace: isReserved,
    stripHeightDp: stripHeight,
    bottomSafeDp: safeBottom,
    reservedBottomBandDp: isReserved ? (stripHeight + safeBottom) : 0.0,
    anchorTopNormalized: anchorTop,
  );
}

/// Pure-Dart single source of truth for horizontal and vertical geometry inside
/// the Reader bottom thumb trackpad strip.
///
/// Shared by the live trackpad painter, pointer hit-testing, Visual Area Editor
/// guide/coordinate transform, and the embedded mini-preview so visual zones
/// and touch hit-testing remain 1:1 symmetric across Portrait/Landscape, camera
/// cutouts, `Reserved space`/`Overlay`, and short/wide/absent footer pills.
@immutable
class ReaderTrackpadStripGeometry {
  const ReaderTrackpadStripGeometry({
    required this.stripWidth,
    required this.stripHeight,
    required this.symmetricSideInset,
    required this.contentLeft,
    required this.contentRight,
    required this.activeLeft,
    required this.activeRight,
    required this.topBreathDp,
    required this.bottomPadDp,
    required this.hasPill,
    required this.pillTop,
    required this.pillHeight,
    required this.pillRight,
    required this.pillLeft,
    required this.markerLaneTop,
    required this.markerLaneBottom,
  });

  final double stripWidth;
  final double stripHeight;
  final double symmetricSideInset;
  final double contentLeft;
  final double contentRight;
  final double activeLeft;
  final double activeRight;
  final double topBreathDp;
  final double bottomPadDp;
  final bool hasPill;
  final double pillTop;
  final double pillHeight;
  final double pillRight;
  final double pillLeft;
  final double markerLaneTop;
  final double markerLaneBottom;

  double get contentWidth => math.max(1.0, contentRight - contentLeft);
  double get activeWidth => math.max(1.0, activeRight - activeLeft);
  double get markerLaneHeight =>
      math.max(1.0, markerLaneBottom - markerLaneTop);
  double get markerLaneCenterY => (markerLaneTop + markerLaneBottom) * 0.5;
  double get pillBottom => hasPill ? pillTop + pillHeight : 0.0;

  /// Maps a physical horizontal coordinate inside `[0..stripWidth]` to `[0..1]`
  /// within the symmetric active zone band `[activeLeft..activeRight]`.
  double physicalXToNormalized(double physicalX) =>
      ((physicalX - activeLeft) / activeWidth).clamp(0.0, 1.0);

  /// Inverse of [physicalXToNormalized]: maps normalized `nx` to physical `x`.
  double normalizedXToPhysical(double nx) =>
      activeLeft + nx.clamp(0.0, 1.0) * activeWidth;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ReaderTrackpadStripGeometry &&
          other.stripWidth == stripWidth &&
          other.stripHeight == stripHeight &&
          other.symmetricSideInset == symmetricSideInset &&
          other.contentLeft == contentLeft &&
          other.contentRight == contentRight &&
          other.activeLeft == activeLeft &&
          other.activeRight == activeRight &&
          other.topBreathDp == topBreathDp &&
          other.bottomPadDp == bottomPadDp &&
          other.hasPill == hasPill &&
          other.pillTop == pillTop &&
          other.pillHeight == pillHeight &&
          other.pillRight == pillRight &&
          other.pillLeft == pillLeft &&
          other.markerLaneTop == markerLaneTop &&
          other.markerLaneBottom == markerLaneBottom);

  @override
  int get hashCode => Object.hash(
    stripWidth,
    stripHeight,
    symmetricSideInset,
    contentLeft,
    contentRight,
    activeLeft,
    activeRight,
    topBreathDp,
    bottomPadDp,
    hasPill,
    pillTop,
    pillHeight,
    pillRight,
    pillLeft,
    markerLaneTop,
    markerLaneBottom,
  );
}

/// Computes the exact symmetric geometry for a Reader trackpad strip.
///
/// Edge cases handled deterministically:
/// - Unilateral camera cutout (left OR right): mirrors `max(left, right)` on
///   both sides while the outer strip background spans `0..stripWidth`.
/// - Portrait WITH pill at minimum `44 dp`: uses compact top lane (`2 + 16 + 2
///   = 20 dp`) so the lower marker lane (`20..42 dp = 22 dp`) never clips,
///   never goes negative, and never collides with the pill in `Outlines`.
/// - Landscape WITH pill (short or wide): anchors the pill inside the symmetric
///   right margin and evenly redistributes all zones inside the free space to
///   its left with a clean `10 dp` gap.
ReaderTrackpadStripGeometry computeReaderTrackpadStripGeometry({
  required double stripWidth,
  required double stripHeight,
  required double viewPaddingLeft,
  required double viewPaddingRight,
  required bool isPortrait,
  required bool isReservedSpace,
  required bool hasPill,
  required double pillWidth,
}) {
  final double w = stripWidth.isFinite && stripWidth > 0 ? stripWidth : 1.0;
  final double h = stripHeight.isFinite && stripHeight > 0 ? stripHeight : 1.0;
  final double rawLeft = viewPaddingLeft.isFinite && viewPaddingLeft > 0
      ? viewPaddingLeft
      : 0.0;
  final double rawRight = viewPaddingRight.isFinite && viewPaddingRight > 0
      ? viewPaddingRight
      : 0.0;
  final double rawSym = math.max(rawLeft, rawRight);
  final double maxSym = w >= 120.0 ? math.max(0.0, (w - 120.0) * 0.5) : 0.0;
  final double symInset = math.min(rawSym, maxSym);
  final double contentLeft = symInset;
  final double contentRight = math.max(contentLeft + 1.0, w - symInset);
  final double safePillWidth = pillWidth.isFinite && pillWidth > 0
      ? math.min(pillWidth, (contentRight - contentLeft) * 0.6)
      : 0.0;

  if (isPortrait) {
    final double pillRight = math.max(contentLeft, contentRight - 10.0);
    final double pillLeft = math.max(contentLeft, pillRight - safePillWidth);
    if (hasPill) {
      final bool compact = h <= 48.0;
      final double topBreath = compact ? 2.0 : 3.0;
      final double pillH = compact ? 16.0 : 18.0;
      final double laneGap = compact ? 2.0 : 3.0;
      final double bottomPad = compact ? 2.0 : 3.0;
      final double laneTop = topBreath + pillH + laneGap;
      final double laneBottom = math.max(laneTop + 12.0, h - bottomPad);
      return ReaderTrackpadStripGeometry(
        stripWidth: w,
        stripHeight: h,
        symmetricSideInset: symInset,
        contentLeft: contentLeft,
        contentRight: contentRight,
        activeLeft: contentLeft,
        activeRight: contentRight,
        topBreathDp: topBreath,
        bottomPadDp: bottomPad,
        hasPill: true,
        pillTop: topBreath,
        pillHeight: pillH,
        pillRight: pillRight,
        pillLeft: pillLeft,
        markerLaneTop: laneTop,
        markerLaneBottom: laneBottom,
      );
    }
    return ReaderTrackpadStripGeometry(
      stripWidth: w,
      stripHeight: h,
      symmetricSideInset: symInset,
      contentLeft: contentLeft,
      contentRight: contentRight,
      activeLeft: contentLeft,
      activeRight: contentRight,
      topBreathDp: 4.0,
      bottomPadDp: 4.0,
      hasPill: false,
      pillTop: 0.0,
      pillHeight: 0.0,
      pillRight: pillRight,
      pillLeft: pillRight,
      markerLaneTop: 4.0,
      markerLaneBottom: math.max(16.0, h - 4.0),
    );
  }

  // Landscape (with or without pill).
  const double topBreath = 3.0;
  const double bottomPad = 3.0;
  const double laneTop = topBreath;
  final double laneBottom = math.max(laneTop + 12.0, h - bottomPad);
  final double pillRight = math.max(contentLeft, contentRight - 8.0);
  final double pillLeft = math.max(contentLeft, pillRight - safePillWidth);
  final double pillH = math.min(22.0, math.max(16.0, h - 8.0));
  final double pillTop = topBreath + ((laneBottom - laneTop) - pillH) * 0.5;
  const double pillGap = 10.0;
  final double activeRight = hasPill && safePillWidth > 0
      ? math.min(contentRight, math.max(contentLeft + 60.0, pillLeft - pillGap))
      : contentRight;
  return ReaderTrackpadStripGeometry(
    stripWidth: w,
    stripHeight: h,
    symmetricSideInset: symInset,
    contentLeft: contentLeft,
    contentRight: contentRight,
    activeLeft: contentLeft,
    activeRight: activeRight,
    topBreathDp: topBreath,
    bottomPadDp: bottomPad,
    hasPill: hasPill,
    pillTop: math.max(0.0, pillTop),
    pillHeight: pillH,
    pillRight: pillRight,
    pillLeft: pillLeft,
    markerLaneTop: laneTop,
    markerLaneBottom: laneBottom,
  );
}

/// Piecewise-linear vertical & optional symmetric horizontal bijection aligning
/// normalized `[0.0 .. 1.0]` gesture coordinates with both `Reserved space`
/// (WebView + strip strictly stacked) and `Overlay` (strip floating over
/// WebView) as well as the Visual Area Editor.
@immutable
class ReaderTrackpadCoordinateMapper {
  const ReaderTrackpadCoordinateMapper({
    required this.screenHeight,
    required this.bottomSafeDp,
    required this.stripHeightDp,
    required this.anchorTopNormalized,
    required this.isReservedSpace,
    this.screenWidth = 0.0,
    this.horizontalSafeInset = 0.0,
    this.trackpadRightReservedDp = 0.0,
  });

  final double screenHeight;
  final double bottomSafeDp;
  final double stripHeightDp;
  final double anchorTopNormalized;
  final bool isReservedSpace;
  final double screenWidth;
  final double horizontalSafeInset;
  final double trackpadRightReservedDp;

  double get trackpadActiveLeft =>
      horizontalSafeInset.isFinite && horizontalSafeInset > 0
      ? horizontalSafeInset
      : 0.0;

  double get trackpadActiveRight {
    if (screenWidth <= 0) return 0.0;
    final double sym = trackpadActiveLeft;
    final double rightReserved =
        trackpadRightReservedDp.isFinite && trackpadRightReservedDp > 0
        ? trackpadRightReservedDp
        : 0.0;
    return math.max(
      trackpadActiveLeft + 1.0,
      screenWidth - sym - rightReserved,
    );
  }

  /// Maps a physical horizontal coordinate inside the trackpad strip to `[0..1]`.
  double trackpadPhysicalXToNormalized(double physicalX, {double? width}) {
    final double w = width != null && width > 0 ? width : screenWidth;
    if (w <= 0) return 0.5;
    final double left = trackpadActiveLeft.clamp(0.0, w * 0.4);
    final double right = math.max(
      left + 1.0,
      w -
          left -
          (trackpadRightReservedDp.isFinite && trackpadRightReservedDp > 0
              ? trackpadRightReservedDp
              : 0.0),
    );
    return ((physicalX - left) / (right - left)).clamp(0.0, 1.0);
  }

  /// Inverse of [trackpadPhysicalXToNormalized].
  double trackpadNormalizedXToPhysical(double nx, {double? width}) {
    final double w = width != null && width > 0 ? width : screenWidth;
    if (w <= 0) return nx.clamp(0.0, 1.0);
    final double left = trackpadActiveLeft.clamp(0.0, w * 0.4);
    final double right = math.max(
      left + 1.0,
      w -
          left -
          (trackpadRightReservedDp.isFinite && trackpadRightReservedDp > 0
              ? trackpadRightReservedDp
              : 0.0),
    );
    return left + nx.clamp(0.0, 1.0) * (right - left);
  }

  double get usableHeight => math.max(1.0, screenHeight - bottomSafeDp);

  double get splitY =>
      math.max(1.0, math.min(usableHeight - 1.0, usableHeight - stripHeightDp));

  /// Maps a physical vertical coordinate inside `[0..usableHeight]` to `[0..1]`.
  double physicalYToNormalized(double physicalY) {
    if (stripHeightDp <= 0.0) {
      return (physicalY / usableHeight).clamp(0.0, 1.0);
    }
    final double clampedY = physicalY.clamp(0.0, usableHeight);
    if (clampedY <= splitY) {
      return ((clampedY / splitY) * anchorTopNormalized).clamp(
        0.0,
        anchorTopNormalized,
      );
    }
    final double trackSpan = math.max(1.0, usableHeight - splitY);
    final double frac = ((clampedY - splitY) / trackSpan).clamp(0.0, 1.0);
    return (anchorTopNormalized + frac * (1.0 - anchorTopNormalized)).clamp(
      anchorTopNormalized,
      1.0,
    );
  }

  /// Inverse of [physicalYToNormalized]: maps normalized `ny` back to physical `y`.
  double normalizedYToPhysical(double ny) {
    final double clamped = ny.clamp(0.0, 1.0);
    if (stripHeightDp <= 0.0) {
      return clamped * usableHeight;
    }
    if (clamped <= anchorTopNormalized) {
      final double safeAnchor = math.max(0.001, anchorTopNormalized);
      return (clamped / safeAnchor) * splitY;
    }
    final double normSpan = math.max(0.001, 1.0 - anchorTopNormalized);
    final double frac = (clamped - anchorTopNormalized) / normSpan;
    return splitY + frac * (usableHeight - splitY);
  }

  /// Maps a local `y` inside the reading WebView host to `[0..anchorTopNormalized]`
  /// when `Reserved space` is active, or maps through [physicalYToNormalized]
  /// when `Overlay` is active so touches strictly above `splitY` never hit
  /// trackpad zones (`ny < anchorTopNormalized`).
  double pageLocalYToNormalized(double localY, double pageHeight) {
    final double h = pageHeight > 0 ? pageHeight : usableHeight;
    if (stripHeightDp <= 0.0) {
      return (localY / h).clamp(0.0, 1.0);
    }
    if (isReservedSpace) {
      return ((localY / h) * anchorTopNormalized).clamp(
        0.0,
        anchorTopNormalized,
      );
    }
    final double scaledY = h > 0 ? (localY / h) * screenHeight : localY;
    if (scaledY < splitY) {
      return ((scaledY / splitY) * anchorTopNormalized).clamp(
        0.0,
        math.max(0.0, anchorTopNormalized - 0.0001),
      );
    }
    return physicalYToNormalized(scaledY);
  }

  /// Maps a local `y` inside the bottom trackpad strip to `[anchorTopNormalized..1.0]`.
  double trackpadLocalYToNormalized(double localY) {
    final double h = stripHeightDp > 0 ? stripHeightDp : 1.0;
    final double frac = (localY / h).clamp(0.0, 1.0);
    return (anchorTopNormalized + frac * (1.0 - anchorTopNormalized)).clamp(
      anchorTopNormalized,
      1.0,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ReaderTrackpadCoordinateMapper &&
          other.screenHeight == screenHeight &&
          other.bottomSafeDp == bottomSafeDp &&
          other.stripHeightDp == stripHeightDp &&
          other.anchorTopNormalized == anchorTopNormalized &&
          other.isReservedSpace == isReservedSpace &&
          other.screenWidth == screenWidth &&
          other.horizontalSafeInset == horizontalSafeInset &&
          other.trackpadRightReservedDp == trackpadRightReservedDp);

  @override
  int get hashCode => Object.hash(
    screenHeight,
    bottomSafeDp,
    stripHeightDp,
    anchorTopNormalized,
    isReservedSpace,
    screenWidth,
    horizontalSafeInset,
    trackpadRightReservedDp,
  );
}

/// Visual descriptor for a single executable trackpad zone derived dynamically
/// from the user's active profile (never hard-coded to the default preset).
@immutable
class ReaderTrackpadMarkerZone {
  const ReaderTrackpadMarkerZone({
    required this.gestureId,
    required this.action,
    required this.trigger,
    required this.leftNormalized,
    required this.rightNormalized,
  });

  final String gestureId;
  final ReaderTouchAction action;
  final TouchTrigger trigger;
  final double leftNormalized;
  final double rightNormalized;

  double get centerNormalized => (leftNormalized + rightNormalized) * 0.5;
  double get widthNormalized => rightNormalized - leftNormalized;
}

/// Extracts enabled, executable trackpad tap zones sorted left-to-right for
/// ghost marker rendering. Falls back to horizontal/hold trackpad gestures if
/// no `singleTap` zones live inside the strip.
List<ReaderTrackpadMarkerZone> resolveReaderTrackpadMarkerZones({
  required ReaderTouchGestureConfig config,
  required TouchOrientation orientation,
  required ReaderTouchModeContext mode,
}) {
  if (mode.isLyricsMode) return const <ReaderTrackpadMarkerZone>[];
  final double stripTop = readerTrackpadTopNormalized(orientation);
  final List<ReaderTrackpadMarkerZone> tapZones = <ReaderTrackpadMarkerZone>[];
  final List<ReaderTrackpadMarkerZone> fallbackZones =
      <ReaderTrackpadMarkerZone>[];

  for (final ReaderTouchScopedGesture scoped in config.effectiveGesturesFor(
    orientation: orientation,
    enabledOnly: true,
  )) {
    final ReaderTouchGesture g = scoped.gesture;
    if (!isReaderTriggerCompatibleWithAction(g.trigger, g.action)) continue;
    if (!isReaderTouchActionExecutable(g.action, mode)) continue;
    final List<NormalizedRect> rects = g.area.toRects();
    if (rects.every((NormalizedRect r) => r.top < stripTop - 0.01)) continue;
    NormalizedRect best = rects.first;
    double bestWidth = best.width;
    for (int i = 1; i < rects.length; i++) {
      if (rects[i].width > bestWidth) {
        best = rects[i];
        bestWidth = best.width;
      }
    }
    final ReaderTrackpadMarkerZone zone = ReaderTrackpadMarkerZone(
      gestureId: g.id,
      action: g.action,
      trigger: g.trigger,
      leftNormalized: best.left.clamp(0.0, 1.0),
      rightNormalized: best.right.clamp(0.0, 1.0),
    );
    if (g.trigger == TouchTrigger.singleTap) {
      tapZones.add(zone);
    } else if (g.trigger.isHoldTrigger ||
        g.trigger == TouchTrigger.dragHorizontal) {
      fallbackZones.add(zone);
    }
  }

  final List<ReaderTrackpadMarkerZone> chosen = tapZones.isNotEmpty
      ? tapZones
      : fallbackZones;
  chosen.sort(
    (ReaderTrackpadMarkerZone a, ReaderTrackpadMarkerZone b) =>
        a.leftNormalized.compareTo(b.leftNormalized),
  );
  return chosen;
}

Map<String, Object?> _freezeTrackpadMap(Map<String, Object?> map) {
  if (map.isEmpty) return const <String, Object?>{};
  final Map<String, Object?> copy = <String, Object?>{};
  map.forEach((String k, Object? v) {
    copy[k] = _freezeTrackpadValue(v);
  });
  return Map<String, Object?>.unmodifiable(copy);
}

Object? _freezeTrackpadValue(Object? value) {
  if (value is Map) {
    final Map<String, Object?> copy = <String, Object?>{};
    value.forEach((Object? k, Object? v) {
      if (k is String) copy[k] = _freezeTrackpadValue(v);
    });
    return Map<String, Object?>.unmodifiable(copy);
  }
  if (value is List) {
    return List<Object?>.unmodifiable(value.map(_freezeTrackpadValue));
  }
  return value;
}

Map<String, Object?> _deepCloneTrackpadMap(Map<String, Object?> map) {
  final Map<String, Object?> copy = <String, Object?>{};
  map.forEach((String k, Object? v) {
    copy[k] = _deepCloneTrackpadValue(v);
  });
  return copy;
}

Object? _deepCloneTrackpadValue(Object? value) {
  if (value is Map) {
    final Map<String, Object?> copy = <String, Object?>{};
    value.forEach((Object? k, Object? v) {
      if (k is String) copy[k] = _deepCloneTrackpadValue(v);
    });
    return copy;
  }
  if (value is List) {
    return <Object?>[
      for (final Object? item in value) _deepCloneTrackpadValue(item),
    ];
  }
  return value;
}

bool _deepTrackpadEquals(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final MapEntry<Object?, Object?> entry in a.entries) {
      if (!b.containsKey(entry.key)) return false;
      if (!_deepTrackpadEquals(entry.value, b[entry.key])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (!_deepTrackpadEquals(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

int _deepTrackpadHash(Object? value) {
  if (value is Map) {
    return Object.hashAllUnordered(
      value.entries.map(
        (MapEntry<Object?, Object?> e) =>
            Object.hash(e.key, _deepTrackpadHash(e.value)),
      ),
    );
  }
  if (value is List) {
    return Object.hashAll(value.map(_deepTrackpadHash));
  }
  return value.hashCode;
}

import 'dart:convert';

import 'package:fushi/src/media/video/video_horizontal_seek_gesture.dart';
import 'package:fushi/src/utils/misc/playback_speed.dart'
    show kVideoPlaybackSpeedMax, kVideoPlaybackSpeedMin, snapVideoPlaybackSpeed;
import 'package:meta/meta.dart';

import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_area.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_catalog.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_presets.dart';

/// Default vertical drag distance (dp) representing a full 0–100% range.
const double kVideoTouchDefaultVerticalRangeDp = 320.0;

/// Minimum customizable vertical drag distance (dp).
const double kVideoTouchMinVerticalRangeDp = 120.0;

/// Maximum customizable vertical drag distance (dp).
const double kVideoTouchMaxVerticalRangeDp = 640.0;

/// Converts a user-friendly vertical drag distance in `dp` (for 0–100%) to the
/// engine's sensitivity multiplier (`320 / dp`).
double videoTouchDpToSensitivity(double dp) {
  final double safeDp = dp.isFinite
      ? dp.clamp(kVideoTouchMinVerticalRangeDp, kVideoTouchMaxVerticalRangeDp)
      : kVideoTouchDefaultVerticalRangeDp;
  return (kVideoTouchDefaultVerticalRangeDp / safeDp).clamp(0.2, 3.0);
}

/// Converts the engine's sensitivity multiplier back to vertical drag `dp`.
double videoTouchSensitivityToDp(double sensitivity) {
  final double safe = sensitivity.isFinite ? sensitivity.clamp(0.5, 2.67) : 1.0;
  return (kVideoTouchDefaultVerticalRangeDp / safe).roundToDouble().clamp(
    kVideoTouchMinVerticalRangeDp,
    kVideoTouchMaxVerticalRangeDp,
  );
}

/// Video player orientation slot for touch gesture bindings.
enum VideoTouchOrientation {
  landscape('landscape'),
  portrait('portrait');

  const VideoTouchOrientation(this.wire);

  final String wire;

  VideoTouchOrientation get opposite =>
      this == landscape ? portrait : landscape;

  static VideoTouchOrientation? fromWire(String? wire) {
    if (wire == null) return null;
    for (final VideoTouchOrientation o in VideoTouchOrientation.values) {
      if (o.wire == wire) return o;
    }
    return null;
  }
}

/// Scope owning a gesture binding.
enum VideoTouchGestureScope { global, profile }

/// Global timing, threshold, and feedback preferences for touch gestures.
@immutable
class VideoTouchGestureGlobalSettings {
  const VideoTouchGestureGlobalSettings._({
    required this.longPressDurationMs,
    required this.multiTapWindowMs,
    required this.singleTapHidesControlsWhenOpen,
    required this.minSwipeDistanceDp,
    required this.minDragDistanceDp,
    required this.hapticFeedbackEnabled,
    required this.osdFeedbackEnabled,
    required this.unknownFields,
  });

  factory VideoTouchGestureGlobalSettings({
    int longPressDurationMs = longPressDurationMsDefault,
    int multiTapWindowMs = multiTapWindowMsDefault,
    bool singleTapHidesControlsWhenOpen = true,
    double minSwipeDistanceDp = minSwipeDistanceDpDefault,
    double minDragDistanceDp = minDragDistanceDpDefault,
    bool hapticFeedbackEnabled = true,
    bool osdFeedbackEnabled = true,
    Map<String, Object?> unknownFields = const <String, Object?>{},
  }) {
    return VideoTouchGestureGlobalSettings._(
      longPressDurationMs: longPressDurationMs.clamp(
        longPressDurationMsMin,
        longPressDurationMsMax,
      ),
      multiTapWindowMs: multiTapWindowMs.clamp(
        multiTapWindowMsMin,
        multiTapWindowMsMax,
      ),
      singleTapHidesControlsWhenOpen: singleTapHidesControlsWhenOpen,
      minSwipeDistanceDp: _clampDouble(
        minSwipeDistanceDp,
        minSwipeDistanceDpMin,
        minSwipeDistanceDpMax,
        minSwipeDistanceDpDefault,
      ),
      minDragDistanceDp: _clampDouble(
        minDragDistanceDp,
        minDragDistanceDpMin,
        minDragDistanceDpMax,
        minDragDistanceDpDefault,
      ),
      hapticFeedbackEnabled: hapticFeedbackEnabled,
      osdFeedbackEnabled: osdFeedbackEnabled,
      unknownFields: _freezeMap(unknownFields),
    );
  }

  static const int longPressDurationMsMin = 300;
  static const int longPressDurationMsMax = 700;
  static const int longPressDurationMsDefault = 450;

  static const int multiTapWindowMsMin = 200;
  static const int multiTapWindowMsMax = 450;
  static const int multiTapWindowMsDefault = 300;

  static const double minSwipeDistanceDpMin = 20.0;
  static const double minSwipeDistanceDpMax = 120.0;
  static const double minSwipeDistanceDpDefault = 48.0;

  static const double minDragDistanceDpMin = 4.0;
  static const double minDragDistanceDpMax = 48.0;
  static const double minDragDistanceDpDefault = 12.0;

  static const VideoTouchGestureGlobalSettings defaults =
      VideoTouchGestureGlobalSettings._(
        longPressDurationMs: longPressDurationMsDefault,
        multiTapWindowMs: multiTapWindowMsDefault,
        singleTapHidesControlsWhenOpen: true,
        minSwipeDistanceDp: minSwipeDistanceDpDefault,
        minDragDistanceDp: minDragDistanceDpDefault,
        hapticFeedbackEnabled: true,
        osdFeedbackEnabled: true,
        unknownFields: <String, Object?>{},
      );

  final int longPressDurationMs;
  final int multiTapWindowMs;
  final bool singleTapHidesControlsWhenOpen;
  final double minSwipeDistanceDp;
  final double minDragDistanceDp;
  final bool hapticFeedbackEnabled;
  final bool osdFeedbackEnabled;
  final Map<String, Object?> unknownFields;

  VideoTouchGestureGlobalSettings copyWith({
    int? longPressDurationMs,
    int? multiTapWindowMs,
    bool? singleTapHidesControlsWhenOpen,
    double? minSwipeDistanceDp,
    double? minDragDistanceDp,
    bool? hapticFeedbackEnabled,
    bool? osdFeedbackEnabled,
    Map<String, Object?>? unknownFields,
  }) => VideoTouchGestureGlobalSettings(
    longPressDurationMs: longPressDurationMs ?? this.longPressDurationMs,
    multiTapWindowMs: multiTapWindowMs ?? this.multiTapWindowMs,
    singleTapHidesControlsWhenOpen:
        singleTapHidesControlsWhenOpen ?? this.singleTapHidesControlsWhenOpen,
    minSwipeDistanceDp: minSwipeDistanceDp ?? this.minSwipeDistanceDp,
    minDragDistanceDp: minDragDistanceDp ?? this.minDragDistanceDp,
    hapticFeedbackEnabled: hapticFeedbackEnabled ?? this.hapticFeedbackEnabled,
    osdFeedbackEnabled: osdFeedbackEnabled ?? this.osdFeedbackEnabled,
    unknownFields: unknownFields ?? this.unknownFields,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    ..._deepCloneMap(unknownFields),
    'longPressDurationMs': longPressDurationMs,
    'multiTapWindowMs': multiTapWindowMs,
    'singleTapHidesControlsWhenOpen': singleTapHidesControlsWhenOpen,
    'minSwipeDistanceDp': minSwipeDistanceDp,
    'minDragDistanceDp': minDragDistanceDp,
    'hapticFeedbackEnabled': hapticFeedbackEnabled,
    'osdFeedbackEnabled': osdFeedbackEnabled,
  };

  static VideoTouchGestureGlobalSettings fromJson(Object? raw) {
    if (raw is! Map) return defaults;
    final Map<String, Object?> unknown = _extractUnknown(raw, const <String>{
      'longPressDurationMs',
      'multiTapWindowMs',
      'singleTapHidesControlsWhenOpen',
      'minSwipeDistanceDp',
      'minDragDistanceDp',
      'hapticFeedbackEnabled',
      'osdFeedbackEnabled',
    });
    return VideoTouchGestureGlobalSettings(
      longPressDurationMs: _readInt(
        raw['longPressDurationMs'],
        defaults.longPressDurationMs,
      ),
      multiTapWindowMs: _readInt(
        raw['multiTapWindowMs'],
        defaults.multiTapWindowMs,
      ),
      singleTapHidesControlsWhenOpen: _readBool(
        raw['singleTapHidesControlsWhenOpen'],
        defaults.singleTapHidesControlsWhenOpen,
      ),
      minSwipeDistanceDp: _readDouble(
        raw['minSwipeDistanceDp'],
        defaults.minSwipeDistanceDp,
      ),
      minDragDistanceDp: _readDouble(
        raw['minDragDistanceDp'],
        defaults.minDragDistanceDp,
      ),
      hapticFeedbackEnabled: _readBool(
        raw['hapticFeedbackEnabled'],
        defaults.hapticFeedbackEnabled,
      ),
      osdFeedbackEnabled: _readBool(
        raw['osdFeedbackEnabled'],
        defaults.osdFeedbackEnabled,
      ),
      unknownFields: unknown,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is VideoTouchGestureGlobalSettings &&
          other.longPressDurationMs == longPressDurationMs &&
          other.multiTapWindowMs == multiTapWindowMs &&
          other.singleTapHidesControlsWhenOpen ==
              singleTapHidesControlsWhenOpen &&
          other.minSwipeDistanceDp == minSwipeDistanceDp &&
          other.minDragDistanceDp == minDragDistanceDp &&
          other.hapticFeedbackEnabled == hapticFeedbackEnabled &&
          other.osdFeedbackEnabled == osdFeedbackEnabled &&
          _deepEquals(other.unknownFields, unknownFields));

  @override
  int get hashCode => Object.hash(
    longPressDurationMs,
    multiTapWindowMs,
    singleTapHidesControlsWhenOpen,
    minSwipeDistanceDp,
    minDragDistanceDp,
    hapticFeedbackEnabled,
    osdFeedbackEnabled,
    _deepHash(unknownFields),
  );
}

/// Single immutable gesture rule binding a trigger + normalized area to an action.
@immutable
class VideoTouchGesture {
  VideoTouchGesture({
    required this.id,
    this.enabled = true,
    required this.trigger,
    required this.action,
    required this.area,
    Map<String, Object?> params = const <String, Object?>{},
    Map<String, Object?> unknownFields = const <String, Object?>{},
  }) : params = _freezeMap(params),
       unknownFields = _freezeMap(unknownFields);

  final String id;
  final bool enabled;
  final VideoTouchTrigger trigger;
  final VideoTouchAction action;
  final VideoTouchGestureArea area;
  final Map<String, Object?> params;
  final Map<String, Object?> unknownFields;

  // ── Typed parameter accessors ─────────────────────────────────────────────

  /// Optional seek step override in seconds (`1..300`).
  int? get seekSecondsParam {
    final Object? raw = params[VideoTouchParamKeys.seconds];
    if (raw is! num) return null;
    return raw.round().clamp(1, 300);
  }

  /// Optional full-width scrub seek span override in seconds (`15..600`).
  ///
  /// When `null`, `scrubSeek` uses [dragSeekSensitivityParam] (`low`/`medium`/`high`).
  int? get scrubSeekCustomSecondsParam {
    final Object? raw = params[VideoTouchParamKeys.seconds];
    if (raw is! num || !raw.isFinite) return null;
    return raw.round().clamp(15, 600);
  }

  /// Whether a continuous volume/brightness drag direction is inverted.
  bool get invertDirectionParam {
    final Object? raw = params[VideoTouchParamKeys.invertDirection];
    return raw is bool ? raw : false;
  }

  /// Temporary speed multiplier for `temporarySpeed` (`0.25..4.0`, default `2.0`).
  double get holdSpeedParam {
    final Object? raw = params[VideoTouchParamKeys.speed];
    if (raw is! num || !raw.isFinite) return 2.0;
    return snapVideoPlaybackSpeed(
      raw.toDouble().clamp(kVideoPlaybackSpeedMin, kVideoPlaybackSpeedMax),
    );
  }

  /// Whether dragging while holding modulates temporary speed (default `true`).
  bool get dragModulatesSpeedParam {
    final Object? raw = params[VideoTouchParamKeys.dragModulatesSpeed];
    return raw is bool ? raw : true;
  }

  /// Numeric sensitivity multiplier for volume/brightness/speed drags (`0.2..3.0`).
  double get continuousSensitivityParam {
    final Object? raw = params[VideoTouchParamKeys.sensitivity];
    if (raw is! num || !raw.isFinite) return 1.0;
    return raw.toDouble().clamp(0.2, 3.0);
  }

  /// Named sensitivity tier for `scrubSeek` drags.
  VideoSeekSensitivity get dragSeekSensitivityParam {
    final Object? raw = params[VideoTouchParamKeys.sensitivity];
    return raw is String
        ? VideoSeekSensitivity.fromName(raw)
        : VideoSeekSensitivity.medium;
  }

  /// Profile switch mode for `switchGestureProfile`.
  VideoTouchSwitchProfileMode get switchProfileModeParam {
    final Object? raw = params[VideoTouchParamKeys.mode];
    return VideoTouchSwitchProfileMode.fromWire(raw is String ? raw : null);
  }

  /// Target profile ID for `switchGestureProfile` in `specific` mode.
  String? get targetProfileIdParam {
    final Object? raw = params[VideoTouchParamKeys.targetProfileId];
    if (raw is! String) return null;
    final String trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  // ── Phase G4 Swipe-to-Lookup typed accessors ──────────────────────────────

  /// Whether Swipe-to-Lookup pauses playback on start (default `true`).
  bool get swipeLookupAutoPauseParam {
    final Object? raw = params[VideoTouchParamKeys.autoPauseOnStart];
    return raw is bool ? raw : true;
  }

  /// Starting word strategy for Swipe-to-Lookup (default `directional`).
  VideoSwipeLookupStartMode get swipeLookupStartModeParam {
    final Object? raw = params[VideoTouchParamKeys.startMode];
    return VideoSwipeLookupStartMode.fromWire(raw is String ? raw : null);
  }

  /// Sensitivity multiplier for Swipe-to-Lookup (`0.5..2.0`, default `1.0`).
  double get swipeLookupSensitivityParam {
    final Object? raw = params[VideoTouchParamKeys.sensitivity];
    if (raw is! num || !raw.isFinite) return 1.0;
    return raw.toDouble().clamp(0.5, 2.0);
  }

  /// Velocity-adaptive speed curve for Swipe-to-Lookup (default `balanced`).
  VideoSwipeLookupSpeedCurve get swipeLookupSpeedCurveParam {
    final Object? raw = params[VideoTouchParamKeys.speedCurve];
    return VideoSwipeLookupSpeedCurve.fromWire(raw is String ? raw : null);
  }

  /// Whether continuing past the first/last word jumps cues (default `true`).
  bool get swipeLookupEdgeNavigationParam {
    final Object? raw = params[VideoTouchParamKeys.edgeNavigation];
    return raw is bool ? raw : true;
  }

  /// Edge subtitle navigation mode: peek only or seek video (default `peek`).
  VideoSwipeLookupEdgeNavigationMode get swipeLookupEdgeNavigationModeParam {
    final Object? raw = params[VideoTouchParamKeys.edgeNavigationMode];
    return VideoSwipeLookupEdgeNavigationMode.fromWire(
      raw is String ? raw : null,
    );
  }

  /// Edge resistance distance in dp (`24..120`, default `56.0`).
  double get swipeLookupEdgeResistanceDpParam {
    final Object? raw = params[VideoTouchParamKeys.edgeResistanceDp];
    if (raw is! num || !raw.isFinite) return 56.0;
    return raw.toDouble().clamp(24.0, 120.0);
  }

  /// Perpendicular cancel distance threshold in dp (`36..100`, default `56.0`).
  double get swipeLookupCancelThresholdDpParam {
    final Object? raw = params[VideoTouchParamKeys.cancelThresholdDp];
    if (raw is! num || !raw.isFinite) return 56.0;
    return raw.toDouble().clamp(36.0, 100.0);
  }

  /// Visual highlight style for Swipe-to-Lookup (default `pill`).
  VideoSwipeLookupHighlightStyle get swipeLookupHighlightStyleParam {
    final Object? raw = params[VideoTouchParamKeys.highlightStyle];
    return VideoSwipeLookupHighlightStyle.fromWire(raw is String ? raw : null);
  }

  /// Visual highlight color token for Swipe-to-Lookup (default `amber`).
  VideoSwipeLookupHighlightColor get swipeLookupHighlightColorParam {
    final Object? raw = params[VideoTouchParamKeys.highlightColor];
    return VideoSwipeLookupHighlightColor.fromWire(raw is String ? raw : null);
  }

  /// Visual highlight color spec (curated preset or custom `#RRGGBB`).
  VideoSwipeLookupHighlightColorSpec get swipeLookupHighlightColorSpecParam {
    final Object? raw = params[VideoTouchParamKeys.highlightColor];
    return VideoSwipeLookupHighlightColorSpec.fromWire(
      raw is String ? raw : null,
    );
  }

  /// Whether the peek offset badge (`-1` / `+1`) is shown during edge peek.
  bool get swipeLookupShowPeekOffsetBadgeParam {
    final Object? raw = params[VideoTouchParamKeys.showPeekOffsetBadge];
    return raw is bool ? raw : true;
  }

  /// Whether the edge tension chevron/meter indicator is shown during dragging.
  bool get swipeLookupShowEdgeIndicatorParam {
    final Object? raw = params[VideoTouchParamKeys.showEdgeIndicator];
    return raw is bool ? raw : true;
  }

  /// Whether the "Release to cancel" pill is shown when crossing cancel distance.
  bool get swipeLookupShowCancelPillParam {
    final Object? raw = params[VideoTouchParamKeys.showCancelPill];
    return raw is bool ? raw : true;
  }

  /// Whether changing the highlighted word triggers a light haptic tick.
  bool get swipeLookupHapticOnWordParam {
    final Object? raw = params[VideoTouchParamKeys.hapticOnWord];
    return raw is bool ? raw : true;
  }

  /// Whether edge cue jumps and cancel enter/exit trigger haptic feedback.
  bool get swipeLookupHapticOnEdgeAndCancelParam {
    final Object? raw = params[VideoTouchParamKeys.hapticOnEdgeAndCancel];
    return raw is bool ? raw : true;
  }

  /// Returns a horizontally mirrored copy of this gesture.
  ///
  /// Mirrors [area], and optionally swaps `swipeLeft ↔ swipeRight` on [trigger]
  /// when [flipHorizontalSwipeDirections] is `true`. Semantic [action] and
  /// [params] (e.g. `seekForward` / `seekBackward`) are NEVER altered.
  VideoTouchGesture mirrorHorizontally({
    String? newId,
    bool flipHorizontalSwipeDirections = true,
  }) => VideoTouchGesture(
    id: newId ?? id,
    enabled: enabled,
    trigger: flipHorizontalSwipeDirections
        ? trigger.mirrorHorizontally()
        : trigger,
    action: action,
    area: area.mirrorHorizontally(),
    params: params,
    unknownFields: unknownFields,
  );

  VideoTouchGesture copyWith({
    String? id,
    bool? enabled,
    VideoTouchTrigger? trigger,
    VideoTouchAction? action,
    VideoTouchGestureArea? area,
    Map<String, Object?>? params,
    Map<String, Object?>? unknownFields,
  }) => VideoTouchGesture(
    id: id ?? this.id,
    enabled: enabled ?? this.enabled,
    trigger: trigger ?? this.trigger,
    action: action ?? this.action,
    area: area ?? this.area,
    params: params ?? this.params,
    unknownFields: unknownFields ?? this.unknownFields,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    ..._deepCloneMap(unknownFields),
    'id': id,
    'enabled': enabled,
    'trigger': trigger.wire,
    'action': action.wire,
    'area': area.toJson(),
    if (params.isNotEmpty) 'params': _deepCloneMap(params),
  };

  /// Returns `null` when the entry is malformed or contains an unknown future
  /// `trigger`/`action` wire name (caller preserves the raw map verbatim).
  static VideoTouchGesture? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final Object? idRaw = raw['id'];
    final Object? triggerRaw = raw['trigger'];
    final Object? actionRaw = raw['action'];
    if (idRaw is! String || idRaw.trim().isEmpty) return null;
    if (triggerRaw is! String || actionRaw is! String) return null;
    final VideoTouchTrigger? trigger = VideoTouchTrigger.fromWire(triggerRaw);
    final VideoTouchAction? action = VideoTouchAction.fromWire(actionRaw);
    if (trigger == null || action == null) return null;
    final Map<String, Object?> params = <String, Object?>{};
    final Object? paramsRaw = raw['params'];
    if (paramsRaw is Map) {
      paramsRaw.forEach((Object? key, Object? value) {
        if (key is String) {
          params[key] = _deepCloneValue(value);
        }
      });
    }
    final Map<String, Object?> unknown = _extractUnknown(raw, const <String>{
      'id',
      'enabled',
      'trigger',
      'action',
      'area',
      'params',
    });
    return VideoTouchGesture(
      id: idRaw,
      enabled: _readBool(raw['enabled'], true),
      trigger: trigger,
      action: action,
      area: VideoTouchGestureArea.fromJson(raw['area']),
      params: params,
      unknownFields: unknown,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is VideoTouchGesture &&
          other.id == id &&
          other.enabled == enabled &&
          other.trigger == trigger &&
          other.action == action &&
          other.area == area &&
          _deepEquals(other.params, params) &&
          _deepEquals(other.unknownFields, unknownFields));

  @override
  int get hashCode => Object.hash(
    id,
    enabled,
    trigger,
    action,
    area,
    _deepHash(params),
    _deepHash(unknownFields),
  );
}

/// Pair of orientation-specific gesture lists (`landscape` + `portrait`).
@immutable
class VideoTouchGestureOrientationSet {
  const VideoTouchGestureOrientationSet._({
    required this.landscape,
    required this.portrait,
    required this.unknownLandscape,
    required this.unknownPortrait,
    required this.unknownFields,
  });

  factory VideoTouchGestureOrientationSet({
    List<VideoTouchGesture> landscape = const <VideoTouchGesture>[],
    List<VideoTouchGesture> portrait = const <VideoTouchGesture>[],
    List<Map<String, Object?>> unknownLandscape =
        const <Map<String, Object?>>[],
    List<Map<String, Object?>> unknownPortrait = const <Map<String, Object?>>[],
    Map<String, Object?> unknownFields = const <String, Object?>{},
  }) => VideoTouchGestureOrientationSet._(
    landscape: List<VideoTouchGesture>.unmodifiable(landscape),
    portrait: List<VideoTouchGesture>.unmodifiable(portrait),
    unknownLandscape: List<Map<String, Object?>>.unmodifiable(
      unknownLandscape.map(_freezeMap),
    ),
    unknownPortrait: List<Map<String, Object?>>.unmodifiable(
      unknownPortrait.map(_freezeMap),
    ),
    unknownFields: _freezeMap(unknownFields),
  );

  static const VideoTouchGestureOrientationSet empty =
      VideoTouchGestureOrientationSet._(
        landscape: <VideoTouchGesture>[],
        portrait: <VideoTouchGesture>[],
        unknownLandscape: <Map<String, Object?>>[],
        unknownPortrait: <Map<String, Object?>>[],
        unknownFields: <String, Object?>{},
      );

  final List<VideoTouchGesture> landscape;
  final List<VideoTouchGesture> portrait;

  /// Raw gesture maps with unknown future triggers/actions kept verbatim.
  final List<Map<String, Object?>> unknownLandscape;
  final List<Map<String, Object?>> unknownPortrait;

  final Map<String, Object?> unknownFields;

  List<VideoTouchGesture> gesturesFor(VideoTouchOrientation orientation) =>
      orientation == VideoTouchOrientation.landscape ? landscape : portrait;

  List<Map<String, Object?>> unknownGesturesFor(
    VideoTouchOrientation orientation,
  ) => orientation == VideoTouchOrientation.landscape
      ? unknownLandscape
      : unknownPortrait;

  VideoTouchGestureOrientationSet withGestures(
    VideoTouchOrientation orientation,
    List<VideoTouchGesture> gestures,
  ) => orientation == VideoTouchOrientation.landscape
      ? VideoTouchGestureOrientationSet(
          landscape: gestures,
          portrait: portrait,
          unknownLandscape: unknownLandscape,
          unknownPortrait: unknownPortrait,
          unknownFields: unknownFields,
        )
      : VideoTouchGestureOrientationSet(
          landscape: landscape,
          portrait: gestures,
          unknownLandscape: unknownLandscape,
          unknownPortrait: unknownPortrait,
          unknownFields: unknownFields,
        );

  /// Copies the gesture list from [from] orientation to [to] orientation with
  /// fresh deterministic IDs.
  VideoTouchGestureOrientationSet copyLayout({
    required VideoTouchOrientation from,
    required VideoTouchOrientation to,
    String Function(String oldId, int index)? idMapper,
  }) {
    if (from == to) return this;
    final List<VideoTouchGesture> source = gesturesFor(from);
    final Set<String> used = <String>{};
    final List<VideoTouchGesture> copied = <VideoTouchGesture>[];
    for (int i = 0; i < source.length; i++) {
      final VideoTouchGesture g = source[i];
      final String candidate = idMapper != null
          ? idMapper(g.id, i)
          : '${to.wire}_${g.id}';
      final String uniqueId = _ensureUniqueId(candidate, used);
      used.add(uniqueId);
      copied.add(g.copyWith(id: uniqueId));
    }
    return withGestures(to, copied);
  }

  Map<String, Object?> toJson() => <String, Object?>{
    ..._deepCloneMap(unknownFields),
    'landscape': <Map<String, Object?>>[
      for (final VideoTouchGesture g in landscape) g.toJson(),
      for (final Map<String, Object?> raw in unknownLandscape)
        _deepCloneMap(raw),
    ],
    'portrait': <Map<String, Object?>>[
      for (final VideoTouchGesture g in portrait) g.toJson(),
      for (final Map<String, Object?> raw in unknownPortrait)
        _deepCloneMap(raw),
    ],
  };

  static VideoTouchGestureOrientationSet fromJson(Object? raw) {
    if (raw is! Map) return empty;
    final ({List<VideoTouchGesture> known, List<Map<String, Object?>> unknown})
    land = _parseGestureList(raw['landscape']);
    final ({List<VideoTouchGesture> known, List<Map<String, Object?>> unknown})
    port = _parseGestureList(raw['portrait']);
    final Map<String, Object?> unknown = _extractUnknown(raw, const <String>{
      'landscape',
      'portrait',
    });
    return VideoTouchGestureOrientationSet(
      landscape: land.known,
      portrait: port.known,
      unknownLandscape: land.unknown,
      unknownPortrait: port.unknown,
      unknownFields: unknown,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is VideoTouchGestureOrientationSet &&
          _listEquals(other.landscape, landscape) &&
          _listEquals(other.portrait, portrait) &&
          _deepEquals(other.unknownLandscape, unknownLandscape) &&
          _deepEquals(other.unknownPortrait, unknownPortrait) &&
          _deepEquals(other.unknownFields, unknownFields));

  @override
  int get hashCode => Object.hash(
    Object.hashAll(landscape),
    Object.hashAll(portrait),
    _deepHash(unknownLandscape),
    _deepHash(unknownPortrait),
    _deepHash(unknownFields),
  );
}

/// Named touch gesture profile with independent `landscape` and `portrait` sets.
@immutable
class VideoTouchGestureProfile {
  VideoTouchGestureProfile({
    required this.id,
    required this.name,
    List<VideoTouchGesture> landscape = const <VideoTouchGesture>[],
    List<VideoTouchGesture> portrait = const <VideoTouchGesture>[],
    List<Map<String, Object?>> unknownLandscape =
        const <Map<String, Object?>>[],
    List<Map<String, Object?>> unknownPortrait = const <Map<String, Object?>>[],
    Map<String, Object?> unknownFields = const <String, Object?>{},
  }) : landscape = List<VideoTouchGesture>.unmodifiable(landscape),
       portrait = List<VideoTouchGesture>.unmodifiable(portrait),
       unknownLandscape = List<Map<String, Object?>>.unmodifiable(
         unknownLandscape.map(_freezeMap),
       ),
       unknownPortrait = List<Map<String, Object?>>.unmodifiable(
         unknownPortrait.map(_freezeMap),
       ),
       unknownFields = _freezeMap(unknownFields);

  final String id;
  final String name;
  final List<VideoTouchGesture> landscape;
  final List<VideoTouchGesture> portrait;

  /// Raw gesture maps with unknown future triggers/actions kept verbatim.
  final List<Map<String, Object?>> unknownLandscape;
  final List<Map<String, Object?>> unknownPortrait;

  final Map<String, Object?> unknownFields;

  List<VideoTouchGesture> gesturesFor(VideoTouchOrientation orientation) =>
      orientation == VideoTouchOrientation.landscape ? landscape : portrait;

  List<Map<String, Object?>> unknownGesturesFor(
    VideoTouchOrientation orientation,
  ) => orientation == VideoTouchOrientation.landscape
      ? unknownLandscape
      : unknownPortrait;

  VideoTouchGestureProfile copyWith({
    String? id,
    String? name,
    List<VideoTouchGesture>? landscape,
    List<VideoTouchGesture>? portrait,
    List<Map<String, Object?>>? unknownLandscape,
    List<Map<String, Object?>>? unknownPortrait,
    Map<String, Object?>? unknownFields,
  }) => VideoTouchGestureProfile(
    id: id ?? this.id,
    name: name ?? this.name,
    landscape: landscape ?? this.landscape,
    portrait: portrait ?? this.portrait,
    unknownLandscape: unknownLandscape ?? this.unknownLandscape,
    unknownPortrait: unknownPortrait ?? this.unknownPortrait,
    unknownFields: unknownFields ?? this.unknownFields,
  );

  VideoTouchGestureProfile withGestures(
    VideoTouchOrientation orientation,
    List<VideoTouchGesture> gestures,
  ) => orientation == VideoTouchOrientation.landscape
      ? copyWith(landscape: gestures)
      : copyWith(portrait: gestures);

  /// Creates a duplicate profile with fresh gesture IDs (does not mirror).
  VideoTouchGestureProfile duplicate({
    required String newId,
    required String newName,
  }) => VideoTouchGestureProfile(
    id: newId,
    name: newName,
    landscape: <VideoTouchGesture>[
      for (final VideoTouchGesture g in landscape)
        g.copyWith(id: '${newId}_${g.id}'),
    ],
    portrait: <VideoTouchGesture>[
      for (final VideoTouchGesture g in portrait)
        g.copyWith(id: '${newId}_${g.id}'),
    ],
    unknownLandscape: unknownLandscape,
    unknownPortrait: unknownPortrait,
    unknownFields: unknownFields,
  );

  /// Creates a horizontally mirrored duplicate profile with fresh gesture IDs.
  ///
  /// When [flipHorizontalSwipeDirections] is `true`, swaps `swipeLeft ↔ swipeRight`
  /// while never altering semantic actions (such as `seekForward`/`seekBackward`).
  VideoTouchGestureProfile mirrorHorizontally({
    required String newId,
    required String newName,
    bool flipHorizontalSwipeDirections = true,
  }) => VideoTouchGestureProfile(
    id: newId,
    name: newName,
    landscape: <VideoTouchGesture>[
      for (final VideoTouchGesture g in landscape)
        g.mirrorHorizontally(
          newId: '${newId}_${g.id}',
          flipHorizontalSwipeDirections: flipHorizontalSwipeDirections,
        ),
    ],
    portrait: <VideoTouchGesture>[
      for (final VideoTouchGesture g in portrait)
        g.mirrorHorizontally(
          newId: '${newId}_${g.id}',
          flipHorizontalSwipeDirections: flipHorizontalSwipeDirections,
        ),
    ],
    unknownLandscape: unknownLandscape,
    unknownPortrait: unknownPortrait,
    unknownFields: unknownFields,
  );

  /// Copies gestures from [from] orientation into [to] orientation.
  VideoTouchGestureProfile copyLayout({
    required VideoTouchOrientation from,
    required VideoTouchOrientation to,
  }) {
    if (from == to) return this;
    final List<VideoTouchGesture> source = gesturesFor(from);
    final Set<String> used = <String>{};
    final List<VideoTouchGesture> copied = <VideoTouchGesture>[];
    for (int i = 0; i < source.length; i++) {
      final VideoTouchGesture g = source[i];
      final String uniqueId = _ensureUniqueId(
        '${id}_${to.wire}_${i + 1}',
        used,
      );
      used.add(uniqueId);
      copied.add(g.copyWith(id: uniqueId));
    }
    return withGestures(to, copied);
  }

  Map<String, Object?> toJson() => <String, Object?>{
    ..._deepCloneMap(unknownFields),
    'id': id,
    'name': name,
    'landscape': <Map<String, Object?>>[
      for (final VideoTouchGesture g in landscape) g.toJson(),
      for (final Map<String, Object?> raw in unknownLandscape)
        _deepCloneMap(raw),
    ],
    'portrait': <Map<String, Object?>>[
      for (final VideoTouchGesture g in portrait) g.toJson(),
      for (final Map<String, Object?> raw in unknownPortrait)
        _deepCloneMap(raw),
    ],
  };

  static VideoTouchGestureProfile? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final Object? idRaw = raw['id'];
    if (idRaw is! String || idRaw.trim().isEmpty) return null;
    final Object? nameRaw = raw['name'];
    final String name = nameRaw is String && nameRaw.trim().isNotEmpty
        ? nameRaw
        : idRaw;
    final ({List<VideoTouchGesture> known, List<Map<String, Object?>> unknown})
    land = _parseGestureList(raw['landscape']);
    final ({List<VideoTouchGesture> known, List<Map<String, Object?>> unknown})
    port = _parseGestureList(raw['portrait']);
    final Map<String, Object?> unknown = _extractUnknown(raw, const <String>{
      'id',
      'name',
      'landscape',
      'portrait',
    });
    return VideoTouchGestureProfile(
      id: idRaw,
      name: name,
      landscape: land.known,
      portrait: port.known,
      unknownLandscape: land.unknown,
      unknownPortrait: port.unknown,
      unknownFields: unknown,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is VideoTouchGestureProfile &&
          other.id == id &&
          other.name == name &&
          _listEquals(other.landscape, landscape) &&
          _listEquals(other.portrait, portrait) &&
          _deepEquals(other.unknownLandscape, unknownLandscape) &&
          _deepEquals(other.unknownPortrait, unknownPortrait) &&
          _deepEquals(other.unknownFields, unknownFields));

  @override
  int get hashCode => Object.hash(
    id,
    name,
    Object.hashAll(landscape),
    Object.hashAll(portrait),
    _deepHash(unknownLandscape),
    _deepHash(unknownPortrait),
    _deepHash(unknownFields),
  );
}

/// Gesture paired with whether it originates from `globalGestures` or a profile.
@immutable
class VideoTouchScopedGesture {
  const VideoTouchScopedGesture({required this.scope, required this.gesture});

  final VideoTouchGestureScope scope;
  final VideoTouchGesture gesture;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is VideoTouchScopedGesture &&
          other.scope == scope &&
          other.gesture == gesture);

  @override
  int get hashCode => Object.hash(scope, gesture);
}

/// Outcome of executing a [VideoTouchAction.switchGestureProfile] gesture.
@immutable
class VideoTouchSwitchProfileResult {
  const VideoTouchSwitchProfileResult({
    required this.config,
    required this.switchedTo,
    required this.didSwitch,
    this.missingTargetProfileId,
  });

  final VideoTouchGestureConfig config;
  final VideoTouchGestureProfile? switchedTo;
  final bool didSwitch;
  final String? missingTargetProfileId;
}

/// Root versioned (`v: 1`) configuration for customizable video touch gestures.
///
/// Invariants:
/// - `profiles.isNotEmpty` (always at least 1 profile).
/// - All profile IDs are unique.
/// - `activeProfileId` always matches a profile in `profiles`.
@immutable
class VideoTouchGestureConfig {
  factory VideoTouchGestureConfig({
    required String activeProfileId,
    VideoTouchGestureGlobalSettings settings =
        VideoTouchGestureGlobalSettings.defaults,
    VideoTouchGestureOrientationSet globalGestures =
        VideoTouchGestureOrientationSet.empty,
    required List<VideoTouchGestureProfile> profiles,
    Map<String, Object?> unknownFields = const <String, Object?>{},
    String defaultProfileName = kDefaultVideoTouchProfileName,
  }) {
    final List<VideoTouchGestureProfile> normalized = _normalizeProfiles(
      profiles,
      defaultProfileName: defaultProfileName,
    );
    final bool hasActive = normalized.any(
      (VideoTouchGestureProfile p) => p.id == activeProfileId,
    );
    return VideoTouchGestureConfig._(
      activeProfileId: hasActive ? activeProfileId : normalized.first.id,
      settings: settings,
      globalGestures: globalGestures,
      profiles: List<VideoTouchGestureProfile>.unmodifiable(normalized),
      unknownFields: _freezeMap(unknownFields),
    );
  }

  const VideoTouchGestureConfig._({
    required this.activeProfileId,
    required this.settings,
    required this.globalGestures,
    required this.profiles,
    required this.unknownFields,
  });

  static const int currentVersion = 1;

  final String activeProfileId;
  final VideoTouchGestureGlobalSettings settings;
  final VideoTouchGestureOrientationSet globalGestures;
  final List<VideoTouchGestureProfile> profiles;
  final Map<String, Object?> unknownFields;

  /// Guaranteed non-null active profile.
  VideoTouchGestureProfile get activeProfile =>
      profileById(activeProfileId) ?? profiles.first;

  bool get canDeleteProfile => profiles.length > 1;

  VideoTouchGestureProfile? profileById(String id) {
    for (final VideoTouchGestureProfile profile in profiles) {
      if (profile.id == id) return profile;
    }
    return null;
  }

  /// Effective gesture list for [orientation] (`globalGestures + profile`).
  List<VideoTouchScopedGesture> effectiveGesturesFor({
    String? profileId,
    required VideoTouchOrientation orientation,
    bool enabledOnly = false,
  }) {
    final VideoTouchGestureProfile profile =
        (profileId != null ? profileById(profileId) : null) ?? activeProfile;
    final List<VideoTouchScopedGesture> out = <VideoTouchScopedGesture>[];
    for (final VideoTouchGesture g in globalGestures.gesturesFor(orientation)) {
      if (!enabledOnly || g.enabled) {
        out.add(
          VideoTouchScopedGesture(
            scope: VideoTouchGestureScope.global,
            gesture: g,
          ),
        );
      }
    }
    for (final VideoTouchGesture g in profile.gesturesFor(orientation)) {
      if (!enabledOnly || g.enabled) {
        out.add(
          VideoTouchScopedGesture(
            scope: VideoTouchGestureScope.profile,
            gesture: g,
          ),
        );
      }
    }
    return out;
  }

  /// Zero-allocation hit-test returning the first matching gesture for `(nx, ny)`.
  ///
  /// Checks `globalGestures` first, then the resolved profile's gestures.
  VideoTouchScopedGesture? hitTestFirst(
    double nx,
    double ny, {
    String? profileId,
    required VideoTouchOrientation orientation,
    VideoTouchTrigger? trigger,
    bool enabledOnly = true,
  }) {
    final List<VideoTouchGesture> globals = globalGestures.gesturesFor(
      orientation,
    );
    for (int i = 0; i < globals.length; i++) {
      final VideoTouchGesture g = globals[i];
      if (enabledOnly && !g.enabled) continue;
      if (trigger != null && g.trigger != trigger) continue;
      if (g.area.containsPoint(nx, ny)) {
        return VideoTouchScopedGesture(
          scope: VideoTouchGestureScope.global,
          gesture: g,
        );
      }
    }
    final VideoTouchGestureProfile profile =
        (profileId != null ? profileById(profileId) : null) ?? activeProfile;
    final List<VideoTouchGesture> locals = profile.gesturesFor(orientation);
    for (int i = 0; i < locals.length; i++) {
      final VideoTouchGesture g = locals[i];
      if (enabledOnly && !g.enabled) continue;
      if (trigger != null && g.trigger != trigger) continue;
      if (g.area.containsPoint(nx, ny)) {
        return VideoTouchScopedGesture(
          scope: VideoTouchGestureScope.profile,
          gesture: g,
        );
      }
    }
    return null;
  }

  /// Returns all matching gestures at `(nx, ny)` in effective priority order.
  List<VideoTouchScopedGesture> hitTestAll(
    double nx,
    double ny, {
    String? profileId,
    required VideoTouchOrientation orientation,
    VideoTouchTrigger? trigger,
    bool enabledOnly = true,
  }) {
    final List<VideoTouchScopedGesture> out = <VideoTouchScopedGesture>[];
    for (final VideoTouchScopedGesture entry in effectiveGesturesFor(
      profileId: profileId,
      orientation: orientation,
      enabledOnly: enabledOnly,
    )) {
      if (trigger != null && entry.gesture.trigger != trigger) continue;
      if (entry.gesture.area.containsPoint(nx, ny)) {
        out.add(entry);
      }
    }
    return out;
  }

  // ── Profile & orientation operations ──────────────────────────────────────

  VideoTouchGestureConfig copyWith({
    String? activeProfileId,
    VideoTouchGestureGlobalSettings? settings,
    VideoTouchGestureOrientationSet? globalGestures,
    List<VideoTouchGestureProfile>? profiles,
    Map<String, Object?>? unknownFields,
  }) => VideoTouchGestureConfig(
    activeProfileId: activeProfileId ?? this.activeProfileId,
    settings: settings ?? this.settings,
    globalGestures: globalGestures ?? this.globalGestures,
    profiles: profiles ?? this.profiles,
    unknownFields: unknownFields ?? this.unknownFields,
  );

  VideoTouchGestureConfig selectProfile(String profileId) {
    if (profileId == activeProfileId) return this;
    if (profileById(profileId) == null) return this;
    return copyWith(activeProfileId: profileId);
  }

  VideoTouchGestureConfig cycleActiveProfile() {
    if (profiles.length <= 1) return this;
    final int idx = profiles.indexWhere(
      (VideoTouchGestureProfile p) => p.id == activeProfileId,
    );
    final int nextIdx = (idx + 1) % profiles.length;
    return copyWith(activeProfileId: profiles[nextIdx].id);
  }

  /// Resolves a [VideoTouchAction.switchGestureProfile] gesture safely.
  ///
  /// Missing target profiles degrade to a safe no-op with
  /// [VideoTouchSwitchProfileResult.missingTargetProfileId] populated.
  VideoTouchSwitchProfileResult resolveSwitchProfileAction(
    VideoTouchGesture gesture,
  ) {
    if (gesture.action != VideoTouchAction.switchGestureProfile) {
      return VideoTouchSwitchProfileResult(
        config: this,
        switchedTo: null,
        didSwitch: false,
      );
    }
    final VideoTouchSwitchProfileMode mode = gesture.switchProfileModeParam;
    if (mode == VideoTouchSwitchProfileMode.cycle) {
      if (profiles.length <= 1) {
        return VideoTouchSwitchProfileResult(
          config: this,
          switchedTo: activeProfile,
          didSwitch: false,
        );
      }
      final VideoTouchGestureConfig next = cycleActiveProfile();
      return VideoTouchSwitchProfileResult(
        config: next,
        switchedTo: next.activeProfile,
        didSwitch: next.activeProfileId != activeProfileId,
      );
    }
    final String? targetId = gesture.targetProfileIdParam;
    final VideoTouchGestureProfile? target = targetId != null
        ? profileById(targetId)
        : null;
    if (target == null) {
      return VideoTouchSwitchProfileResult(
        config: this,
        switchedTo: null,
        didSwitch: false,
        missingTargetProfileId: targetId ?? '',
      );
    }
    final VideoTouchGestureConfig next = selectProfile(target.id);
    return VideoTouchSwitchProfileResult(
      config: next,
      switchedTo: target,
      didSwitch: next.activeProfileId != activeProfileId,
    );
  }

  VideoTouchGestureConfig createProfile({
    required String name,
    String? id,
    List<VideoTouchGesture> landscape = const <VideoTouchGesture>[],
    List<VideoTouchGesture> portrait = const <VideoTouchGesture>[],
    bool activate = false,
  }) {
    final String cleanName = name.trim().isEmpty
        ? kDefaultVideoTouchProfileName
        : name.trim();
    final String uniqueId = _nextUniqueProfileId(id ?? _slugify(cleanName));
    final VideoTouchGestureProfile created = VideoTouchGestureProfile(
      id: uniqueId,
      name: cleanName,
      landscape: landscape,
      portrait: portrait,
    );
    return copyWith(
      activeProfileId: activate ? uniqueId : activeProfileId,
      profiles: <VideoTouchGestureProfile>[...profiles, created],
    );
  }

  VideoTouchGestureConfig renameProfile(String profileId, String newName) {
    final String trimmed = newName.trim();
    if (trimmed.isEmpty) return this;
    return _updateProfile(
      profileId,
      (VideoTouchGestureProfile p) => p.copyWith(name: trimmed),
    );
  }

  VideoTouchGestureConfig duplicateProfile(
    String sourceProfileId, {
    required String newName,
    String? newId,
    bool activate = false,
  }) {
    final VideoTouchGestureProfile? source = profileById(sourceProfileId);
    if (source == null) return this;
    final String uniqueId = _nextUniqueProfileId(newId ?? '${source.id}_copy');
    final VideoTouchGestureProfile dup = source.duplicate(
      newId: uniqueId,
      newName: newName.trim().isEmpty ? source.name : newName.trim(),
    );
    return copyWith(
      activeProfileId: activate ? uniqueId : activeProfileId,
      profiles: <VideoTouchGestureProfile>[...profiles, dup],
    );
  }

  /// Duplicates [sourceProfileId] mirrored horizontally.
  ///
  /// NEVER modifies [globalGestures]. Optionally flips `swipeLeft ↔ swipeRight`
  /// when [flipHorizontalSwipeDirections] is `true`, without ever flipping
  /// semantic actions such as `seekForward`/`seekBackward`.
  VideoTouchGestureConfig duplicateProfileMirroredHorizontally(
    String sourceProfileId, {
    required String newName,
    String? newId,
    bool flipHorizontalSwipeDirections = true,
    bool activate = false,
  }) {
    final VideoTouchGestureProfile? source = profileById(sourceProfileId);
    if (source == null) return this;
    final String uniqueId = _nextUniqueProfileId(
      newId ?? '${source.id}_mirrored',
    );
    final VideoTouchGestureProfile mirrored = source.mirrorHorizontally(
      newId: uniqueId,
      newName: newName.trim().isEmpty ? source.name : newName.trim(),
      flipHorizontalSwipeDirections: flipHorizontalSwipeDirections,
    );
    return copyWith(
      activeProfileId: activate ? uniqueId : activeProfileId,
      profiles: <VideoTouchGestureProfile>[...profiles, mirrored],
    );
  }

  VideoTouchGestureConfig copyOrientationLayout({
    required String profileId,
    required VideoTouchOrientation from,
    required VideoTouchOrientation to,
  }) => _updateProfile(
    profileId,
    (VideoTouchGestureProfile p) => p.copyLayout(from: from, to: to),
  );

  VideoTouchGestureConfig copyGlobalOrientationLayout({
    required VideoTouchOrientation from,
    required VideoTouchOrientation to,
  }) => copyWith(
    globalGestures: globalGestures.copyLayout(
      from: from,
      to: to,
      idMapper: (_, int index) => 'global_${to.wire}_${index + 1}',
    ),
  );

  /// Deletes [profileId], protecting the last remaining profile.
  ///
  /// If deleting the active profile, switches `activeProfileId` to the
  /// adjacent remaining profile. References from `switchGestureProfile` remain
  /// untouched so diagnostics flag them and runtime degrades to no-op.
  VideoTouchGestureConfig deleteProfile(String profileId) {
    if (profiles.length <= 1) return this;
    final int idx = profiles.indexWhere(
      (VideoTouchGestureProfile p) => p.id == profileId,
    );
    if (idx < 0) return this;
    final List<VideoTouchGestureProfile> remaining = <VideoTouchGestureProfile>[
      ...profiles.sublist(0, idx),
      ...profiles.sublist(idx + 1),
    ];
    final String nextActive = activeProfileId == profileId
        ? remaining[idx > 0 ? idx - 1 : 0].id
        : activeProfileId;
    return copyWith(activeProfileId: nextActive, profiles: remaining);
  }

  // ── Profile & global gesture CRUD ─────────────────────────────────────────

  VideoTouchGestureConfig addGesture({
    required String profileId,
    required VideoTouchOrientation orientation,
    required VideoTouchGesture gesture,
  }) => _updateProfile(profileId, (VideoTouchGestureProfile p) {
    final List<VideoTouchGesture> list = <VideoTouchGesture>[
      ...p.gesturesFor(orientation),
      gesture,
    ];
    return p.withGestures(orientation, list);
  });

  VideoTouchGestureConfig updateGesture({
    required String profileId,
    required VideoTouchOrientation orientation,
    required VideoTouchGesture gesture,
  }) => _updateProfile(profileId, (VideoTouchGestureProfile p) {
    final List<VideoTouchGesture> list = <VideoTouchGesture>[
      for (final VideoTouchGesture existing in p.gesturesFor(orientation))
        if (existing.id == gesture.id) gesture else existing,
    ];
    return p.withGestures(orientation, list);
  });

  VideoTouchGestureConfig removeGesture({
    required String profileId,
    required VideoTouchOrientation orientation,
    required String gestureId,
  }) => _updateProfile(profileId, (VideoTouchGestureProfile p) {
    final List<VideoTouchGesture> list = <VideoTouchGesture>[
      for (final VideoTouchGesture existing in p.gesturesFor(orientation))
        if (existing.id != gestureId) existing,
    ];
    return p.withGestures(orientation, list);
  });

  VideoTouchGestureConfig setGestureEnabled({
    required String profileId,
    required VideoTouchOrientation orientation,
    required String gestureId,
    required bool enabled,
  }) => _updateProfile(profileId, (VideoTouchGestureProfile p) {
    final List<VideoTouchGesture> list = <VideoTouchGesture>[
      for (final VideoTouchGesture existing in p.gesturesFor(orientation))
        if (existing.id == gestureId)
          existing.copyWith(enabled: enabled)
        else
          existing,
    ];
    return p.withGestures(orientation, list);
  });

  VideoTouchGestureConfig addGlobalGesture({
    required VideoTouchOrientation orientation,
    required VideoTouchGesture gesture,
  }) => copyWith(
    globalGestures: globalGestures.withGestures(
      orientation,
      <VideoTouchGesture>[...globalGestures.gesturesFor(orientation), gesture],
    ),
  );

  VideoTouchGestureConfig updateGlobalGesture({
    required VideoTouchOrientation orientation,
    required VideoTouchGesture gesture,
  }) => copyWith(
    globalGestures: globalGestures
        .withGestures(orientation, <VideoTouchGesture>[
          for (final VideoTouchGesture existing in globalGestures.gesturesFor(
            orientation,
          ))
            if (existing.id == gesture.id) gesture else existing,
        ]),
  );

  VideoTouchGestureConfig removeGlobalGesture({
    required VideoTouchOrientation orientation,
    required String gestureId,
  }) => copyWith(
    globalGestures: globalGestures
        .withGestures(orientation, <VideoTouchGesture>[
          for (final VideoTouchGesture existing in globalGestures.gesturesFor(
            orientation,
          ))
            if (existing.id != gestureId) existing,
        ]),
  );

  VideoTouchGestureConfig setGlobalGestureEnabled({
    required VideoTouchOrientation orientation,
    required String gestureId,
    required bool enabled,
  }) => copyWith(
    globalGestures: globalGestures
        .withGestures(orientation, <VideoTouchGesture>[
          for (final VideoTouchGesture existing in globalGestures.gesturesFor(
            orientation,
          ))
            if (existing.id == gestureId)
              existing.copyWith(enabled: enabled)
            else
              existing,
        ]),
  );

  VideoTouchGestureConfig _updateProfile(
    String profileId,
    VideoTouchGestureProfile Function(VideoTouchGestureProfile profile) update,
  ) {
    bool changed = false;
    final List<VideoTouchGestureProfile> next = <VideoTouchGestureProfile>[];
    for (final VideoTouchGestureProfile profile in profiles) {
      if (profile.id == profileId) {
        final VideoTouchGestureProfile updated = update(profile);
        next.add(updated);
        changed = true;
      } else {
        next.add(profile);
      }
    }
    if (!changed) return this;
    return copyWith(profiles: next);
  }

  String _nextUniqueProfileId(String seed) {
    final Set<String> used = <String>{
      for (final VideoTouchGestureProfile p in profiles) p.id,
    };
    return _ensureUniqueId(seed.trim().isEmpty ? 'profile' : seed.trim(), used);
  }

  // ── Versioned JSON codec ──────────────────────────────────────────────────

  Map<String, Object?> toJson() => <String, Object?>{
    ..._deepCloneMap(unknownFields),
    'v': currentVersion,
    'activeProfileId': activeProfileId,
    'settings': settings.toJson(),
    'globalGestures': globalGestures.toJson(),
    'profiles': <Map<String, Object?>>[
      for (final VideoTouchGestureProfile p in profiles) p.toJson(),
    ],
  };

  String encode() => jsonEncode(toJson());

  /// Returns `null` when [raw] is empty, invalid JSON, or not a JSON object.
  ///
  /// Preserves unknown fields and unknown gesture maps (for forward
  /// compatibility across versions/backups) and enforces all invariants.
  static VideoTouchGestureConfig? tryDecode(
    String raw, {
    String defaultProfileName = kDefaultVideoTouchProfileName,
  }) {
    if (raw.trim().isEmpty) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return null;
    }
    if (decoded is! Map) return null;
    final VideoTouchGestureGlobalSettings settings =
        VideoTouchGestureGlobalSettings.fromJson(decoded['settings']);
    final VideoTouchGestureOrientationSet globalGestures =
        VideoTouchGestureOrientationSet.fromJson(decoded['globalGestures']);
    final List<VideoTouchGestureProfile> parsedProfiles =
        <VideoTouchGestureProfile>[];
    final Object? profilesRaw = decoded['profiles'];
    if (profilesRaw is List) {
      for (final Object? entry in profilesRaw) {
        final VideoTouchGestureProfile? profile =
            VideoTouchGestureProfile.tryFromJson(entry);
        if (profile != null) parsedProfiles.add(profile);
      }
    }
    final Object? activeRaw = decoded['activeProfileId'];
    final String activeId = activeRaw is String ? activeRaw : '';
    final Map<String, Object?> unknown = _extractUnknown(
      decoded,
      const <String>{
        'v',
        'activeProfileId',
        'settings',
        'globalGestures',
        'profiles',
      },
    );
    return VideoTouchGestureConfig(
      activeProfileId: activeId,
      settings: settings,
      globalGestures: globalGestures,
      profiles: parsedProfiles,
      unknownFields: unknown,
      defaultProfileName: defaultProfileName,
    );
  }

  /// Tolerant decode with fallback to [fallback] or
  /// [VideoTouchGesturePresets.fushiDefault].
  static VideoTouchGestureConfig decode(
    String raw, {
    VideoTouchGestureConfig? fallback,
    String defaultProfileName = kDefaultVideoTouchProfileName,
  }) =>
      tryDecode(raw, defaultProfileName: defaultProfileName) ??
      fallback ??
      VideoTouchGesturePresets.fushiDefault(
        defaultProfileName: defaultProfileName,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is VideoTouchGestureConfig &&
          other.activeProfileId == activeProfileId &&
          other.settings == settings &&
          other.globalGestures == globalGestures &&
          _listEquals(other.profiles, profiles) &&
          _deepEquals(other.unknownFields, unknownFields));

  @override
  int get hashCode => Object.hash(
    activeProfileId,
    settings,
    globalGestures,
    Object.hashAll(profiles),
    _deepHash(unknownFields),
  );
}

// ── Internal helpers ──────────────────────────────────────────────────────────

({List<VideoTouchGesture> known, List<Map<String, Object?>> unknown})
_parseGestureList(Object? raw) {
  final List<VideoTouchGesture> known = <VideoTouchGesture>[];
  final List<Map<String, Object?>> unknown = <Map<String, Object?>>[];
  if (raw is! List) return (known: known, unknown: unknown);
  for (final Object? entry in raw) {
    final VideoTouchGesture? parsed = VideoTouchGesture.tryFromJson(entry);
    if (parsed != null) {
      known.add(parsed);
    } else if (entry is Map) {
      final Map<String, Object?> preserved = <String, Object?>{};
      entry.forEach((Object? k, Object? v) {
        if (k is String) preserved[k] = _deepCloneValue(v);
      });
      if (preserved.isNotEmpty) unknown.add(preserved);
    }
  }
  return (known: known, unknown: unknown);
}

List<VideoTouchGestureProfile> _normalizeProfiles(
  List<VideoTouchGestureProfile> input, {
  required String defaultProfileName,
}) {
  if (input.isEmpty) {
    return <VideoTouchGestureProfile>[
      VideoTouchGestureProfile(
        id: kDefaultVideoTouchProfileId,
        name: defaultProfileName,
      ),
    ];
  }
  final Set<String> used = <String>{};
  final List<VideoTouchGestureProfile> out = <VideoTouchGestureProfile>[];
  for (final VideoTouchGestureProfile profile in input) {
    final String base = profile.id.trim().isEmpty
        ? 'profile'
        : profile.id.trim();
    final String uniqueId = _ensureUniqueId(base, used);
    used.add(uniqueId);
    out.add(uniqueId == profile.id ? profile : profile.copyWith(id: uniqueId));
  }
  return out;
}

String _ensureUniqueId(String seed, Set<String> used) {
  if (!used.contains(seed)) return seed;
  int suffix = 2;
  while (used.contains('${seed}_$suffix')) {
    suffix++;
  }
  return '${seed}_$suffix';
}

String _slugify(String name) {
  final String lower = name.toLowerCase().trim();
  final String cleaned = lower
      .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  return cleaned.isEmpty ? 'profile' : cleaned;
}

Map<String, Object?> _extractUnknown(
  Map<dynamic, dynamic> raw,
  Set<String> knownKeys,
) {
  final Map<String, Object?> out = <String, Object?>{};
  raw.forEach((Object? key, Object? value) {
    if (key is String && !knownKeys.contains(key)) {
      out[key] = _deepCloneValue(value);
    }
  });
  return out;
}

int _readInt(Object? raw, int fallback) =>
    raw is num && raw.isFinite ? raw.round() : fallback;

double _readDouble(Object? raw, double fallback) =>
    raw is num && raw.isFinite ? raw.toDouble() : fallback;

bool _readBool(Object? raw, bool fallback) => raw is bool ? raw : fallback;

double _clampDouble(double value, double min, double max, double fallback) =>
    value.isFinite ? value.clamp(min, max) : fallback;

Map<String, Object?> _freezeMap(Map<String, Object?> map) {
  if (map.isEmpty) return const <String, Object?>{};
  final Map<String, Object?> copy = <String, Object?>{};
  map.forEach((String k, Object? v) {
    copy[k] = _freezeValue(v);
  });
  return Map<String, Object?>.unmodifiable(copy);
}

Object? _freezeValue(Object? value) {
  if (value is Map) {
    final Map<String, Object?> copy = <String, Object?>{};
    value.forEach((Object? k, Object? v) {
      if (k is String) copy[k] = _freezeValue(v);
    });
    return Map<String, Object?>.unmodifiable(copy);
  }
  if (value is List) {
    return List<Object?>.unmodifiable(value.map(_freezeValue));
  }
  return value;
}

Map<String, Object?> _deepCloneMap(Map<String, Object?> map) {
  final Map<String, Object?> copy = <String, Object?>{};
  map.forEach((String k, Object? v) {
    copy[k] = _deepCloneValue(v);
  });
  return copy;
}

Object? _deepCloneValue(Object? value) {
  if (value is Map) {
    final Map<String, Object?> copy = <String, Object?>{};
    value.forEach((Object? k, Object? v) {
      if (k is String) copy[k] = _deepCloneValue(v);
    });
    return copy;
  }
  if (value is List) {
    return <Object?>[for (final Object? item in value) _deepCloneValue(item)];
  }
  return value;
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _deepEquals(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final MapEntry<Object?, Object?> entry in a.entries) {
      if (!b.containsKey(entry.key)) return false;
      if (!_deepEquals(entry.value, b[entry.key])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (!_deepEquals(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

int _deepHash(Object? value) {
  if (value is Map) {
    return Object.hashAllUnordered(
      value.entries.map(
        (MapEntry<Object?, Object?> e) =>
            Object.hash(e.key, _deepHash(e.value)),
      ),
    );
  }
  if (value is List) {
    return Object.hashAll(value.map(_deepHash));
  }
  return value.hashCode;
}

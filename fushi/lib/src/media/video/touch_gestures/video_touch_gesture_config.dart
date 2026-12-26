export 'package:fushi/src/media/touch_gestures/touch_gesture_config.dart'
    show
        TouchGesture,
        TouchGestureConfigCore,
        TouchGestureGlobalSettings,
        TouchGestureOrientationSet,
        TouchGestureProfile,
        TouchScopedGesture;
export 'package:fushi/src/media/touch_gestures/touch_gesture_types.dart'
    show TouchGestureScope, TouchOrientation;

import 'package:fushi/src/media/touch_gestures/touch_gesture_config.dart';
import 'package:fushi/src/media/touch_gestures/touch_gesture_types.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_area.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_catalog.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_presets.dart';
import 'package:fushi/src/media/video/video_horizontal_seek_gesture.dart';
import 'package:fushi/src/utils/misc/playback_speed.dart'
    show kVideoPlaybackSpeedMax, kVideoPlaybackSpeedMin, snapVideoPlaybackSpeed;
import 'package:meta/meta.dart';

/// Default vertical drag distance (dp) representing a full 0–100% range.
const double kVideoTouchDefaultVerticalRangeDp = kTouchDefaultVerticalRangeDp;

/// Minimum customizable vertical drag distance (dp).
const double kVideoTouchMinVerticalRangeDp = kTouchMinVerticalRangeDp;

/// Maximum customizable vertical drag distance (dp).
const double kVideoTouchMaxVerticalRangeDp = kTouchMaxVerticalRangeDp;

/// Converts a user-friendly vertical drag distance in `dp` (for 0–100%) to the
/// engine's sensitivity multiplier (`320 / dp`).
double videoTouchDpToSensitivity(double dp) => touchDpToSensitivity(dp);

/// Converts the engine's sensitivity multiplier back to vertical drag `dp`.
double videoTouchSensitivityToDp(double sensitivity) =>
    touchSensitivityToDp(sensitivity);

/// Backwards-compatible aliases pointing to the neutral shared core.
typedef VideoTouchOrientation = TouchOrientation;
typedef VideoTouchGestureScope = TouchGestureScope;
typedef VideoTouchGestureGlobalSettings = TouchGestureGlobalSettings;
typedef VideoTouchGesture = TouchGesture<VideoTouchAction>;
typedef VideoTouchGestureOrientationSet =
    TouchGestureOrientationSet<VideoTouchAction>;
typedef VideoTouchGestureProfile = TouchGestureProfile<VideoTouchAction>;
typedef VideoTouchScopedGesture = TouchScopedGesture<VideoTouchAction>;

/// Video-specific typed parameter accessors on [VideoTouchGesture].
extension VideoTouchGestureParams on VideoTouchGesture {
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

  bool get swipeLookupAutoPauseParam {
    final Object? raw = params[VideoTouchParamKeys.autoPauseOnStart];
    return raw is bool ? raw : true;
  }

  VideoSwipeLookupStartMode get swipeLookupStartModeParam {
    final Object? raw = params[VideoTouchParamKeys.startMode];
    return VideoSwipeLookupStartMode.fromWire(raw is String ? raw : null);
  }

  double get swipeLookupSensitivityParam {
    final Object? raw = params[VideoTouchParamKeys.sensitivity];
    if (raw is! num || !raw.isFinite) return 1.0;
    return raw.toDouble().clamp(0.5, 2.0);
  }

  VideoSwipeLookupSpeedCurve get swipeLookupSpeedCurveParam {
    final Object? raw = params[VideoTouchParamKeys.speedCurve];
    return VideoSwipeLookupSpeedCurve.fromWire(raw is String ? raw : null);
  }

  bool get swipeLookupEdgeNavigationParam {
    final Object? raw = params[VideoTouchParamKeys.edgeNavigation];
    return raw is bool ? raw : true;
  }

  VideoSwipeLookupEdgeNavigationMode get swipeLookupEdgeNavigationModeParam {
    final Object? raw = params[VideoTouchParamKeys.edgeNavigationMode];
    return VideoSwipeLookupEdgeNavigationMode.fromWire(
      raw is String ? raw : null,
    );
  }

  double get swipeLookupEdgeResistanceDpParam {
    final Object? raw = params[VideoTouchParamKeys.edgeResistanceDp];
    if (raw is! num || !raw.isFinite) return 56.0;
    return raw.toDouble().clamp(24.0, 120.0);
  }

  double get swipeLookupCancelThresholdDpParam {
    final Object? raw = params[VideoTouchParamKeys.cancelThresholdDp];
    if (raw is! num || !raw.isFinite) return 56.0;
    return raw.toDouble().clamp(36.0, 100.0);
  }

  VideoSwipeLookupHighlightStyle get swipeLookupHighlightStyleParam {
    final Object? raw = params[VideoTouchParamKeys.highlightStyle];
    return VideoSwipeLookupHighlightStyle.fromWire(raw is String ? raw : null);
  }

  VideoSwipeLookupHighlightColor get swipeLookupHighlightColorParam {
    final Object? raw = params[VideoTouchParamKeys.highlightColor];
    return VideoSwipeLookupHighlightColor.fromWire(raw is String ? raw : null);
  }

  VideoSwipeLookupHighlightColorSpec get swipeLookupHighlightColorSpecParam {
    final Object? raw = params[VideoTouchParamKeys.highlightColor];
    return VideoSwipeLookupHighlightColorSpec.fromWire(
      raw is String ? raw : null,
    );
  }

  bool get swipeLookupShowPeekOffsetBadgeParam {
    final Object? raw = params[VideoTouchParamKeys.showPeekOffsetBadge];
    return raw is bool ? raw : true;
  }

  bool get swipeLookupShowEdgeIndicatorParam {
    final Object? raw = params[VideoTouchParamKeys.showEdgeIndicator];
    return raw is bool ? raw : true;
  }

  bool get swipeLookupShowCancelPillParam {
    final Object? raw = params[VideoTouchParamKeys.showCancelPill];
    return raw is bool ? raw : true;
  }

  bool get swipeLookupHapticOnWordParam {
    final Object? raw = params[VideoTouchParamKeys.hapticOnWord];
    return raw is bool ? raw : true;
  }

  bool get swipeLookupHapticOnEdgeAndCancelParam {
    final Object? raw = params[VideoTouchParamKeys.hapticOnEdgeAndCancel];
    return raw is bool ? raw : true;
  }

  Map<String, Object?> toJson() => toJsonWith((VideoTouchAction a) => a.wire);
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
/// Thin wrapper delegating all storage, profile management, mirroring, and JSON
/// persistence to [TouchGestureConfigCore] with `minFreeRectSpan = 0.08`.
@immutable
class VideoTouchGestureConfig {
  factory VideoTouchGestureConfig({
    required String activeProfileId,
    VideoTouchGestureGlobalSettings settings =
        VideoTouchGestureGlobalSettings.defaults,
    VideoTouchGestureOrientationSet? globalGestures,
    required List<VideoTouchGestureProfile> profiles,
    Map<String, Object?> unknownFields = const <String, Object?>{},
    String defaultProfileName = kDefaultVideoTouchProfileName,
  }) => VideoTouchGestureConfig._(
    TouchGestureConfigCore<VideoTouchAction>(
      activeProfileId: activeProfileId,
      settings: settings,
      globalGestures:
          globalGestures ??
          TouchGestureOrientationSet.emptyOf<VideoTouchAction>(),
      profiles: profiles,
      unknownFields: unknownFields,
      defaultProfileName: defaultProfileName,
    ),
  );

  const VideoTouchGestureConfig._(this.core);

  /// Wraps an already-validated neutral [TouchGestureConfigCore].
  factory VideoTouchGestureConfig.fromCore(
    TouchGestureConfigCore<VideoTouchAction> core,
  ) => VideoTouchGestureConfig._(core);

  static const int currentVersion = kTouchGestureSchemaVersion;

  static String _actionToWire(VideoTouchAction action) => action.wire;

  /// Underlying neutral config core shared with diagnostics & engines.
  final TouchGestureConfigCore<VideoTouchAction> core;

  String get activeProfileId => core.activeProfileId;
  VideoTouchGestureGlobalSettings get settings => core.settings;
  VideoTouchGestureOrientationSet get globalGestures => core.globalGestures;
  List<VideoTouchGestureProfile> get profiles => core.profiles;
  Map<String, Object?> get unknownFields => core.unknownFields;

  VideoTouchGestureProfile get activeProfile => core.activeProfile;
  bool get canDeleteProfile => core.canDeleteProfile;

  VideoTouchGestureProfile? profileById(String id) => core.profileById(id);

  List<VideoTouchScopedGesture> effectiveGesturesFor({
    String? profileId,
    required VideoTouchOrientation orientation,
    bool enabledOnly = false,
  }) => core.effectiveGesturesFor(
    profileId: profileId,
    orientation: orientation,
    enabledOnly: enabledOnly,
  );

  VideoTouchScopedGesture? hitTestFirst(
    double nx,
    double ny, {
    String? profileId,
    required VideoTouchOrientation orientation,
    VideoTouchTrigger? trigger,
    bool enabledOnly = true,
  }) => core.hitTestFirst(
    nx,
    ny,
    profileId: profileId,
    orientation: orientation,
    trigger: trigger,
    enabledOnly: enabledOnly,
  );

  List<VideoTouchScopedGesture> hitTestAll(
    double nx,
    double ny, {
    String? profileId,
    required VideoTouchOrientation orientation,
    VideoTouchTrigger? trigger,
    bool enabledOnly = true,
  }) => core.hitTestAll(
    nx,
    ny,
    profileId: profileId,
    orientation: orientation,
    trigger: trigger,
    enabledOnly: enabledOnly,
  );

  VideoTouchGestureConfig copyWith({
    String? activeProfileId,
    VideoTouchGestureGlobalSettings? settings,
    VideoTouchGestureOrientationSet? globalGestures,
    List<VideoTouchGestureProfile>? profiles,
    Map<String, Object?>? unknownFields,
  }) => VideoTouchGestureConfig._(
    core.copyWith(
      activeProfileId: activeProfileId,
      settings: settings,
      globalGestures: globalGestures,
      profiles: profiles,
      unknownFields: unknownFields,
    ),
  );

  VideoTouchGestureConfig selectProfile(String profileId) =>
      VideoTouchGestureConfig._(core.selectProfile(profileId));

  VideoTouchGestureConfig cycleActiveProfile() =>
      VideoTouchGestureConfig._(core.cycleActiveProfile());

  VideoTouchSwitchProfileResult resolveSwitchProfileAction(
    VideoTouchGesture gesture,
  ) {
    final TouchSwitchProfileResult<VideoTouchAction> res = core
        .resolveSwitchProfileAction(
          gesture,
          isSwitchProfileAction: (VideoTouchAction a) =>
              a == VideoTouchAction.switchGestureProfile,
        );
    return VideoTouchSwitchProfileResult(
      config: VideoTouchGestureConfig._(res.config),
      switchedTo: res.switchedTo,
      didSwitch: res.didSwitch,
      missingTargetProfileId: res.missingTargetProfileId,
    );
  }

  VideoTouchGestureConfig createProfile({
    required String name,
    String? id,
    List<VideoTouchGesture> landscape = const <VideoTouchGesture>[],
    List<VideoTouchGesture> portrait = const <VideoTouchGesture>[],
    bool activate = false,
  }) => VideoTouchGestureConfig._(
    core.createProfile(
      name: name,
      id: id,
      landscape: landscape,
      portrait: portrait,
      activate: activate,
      defaultProfileName: kDefaultVideoTouchProfileName,
    ),
  );

  VideoTouchGestureConfig renameProfile(String profileId, String newName) =>
      VideoTouchGestureConfig._(core.renameProfile(profileId, newName));

  VideoTouchGestureConfig duplicateProfile(
    String sourceProfileId, {
    required String newName,
    String? newId,
    bool activate = false,
  }) => VideoTouchGestureConfig._(
    core.duplicateProfile(
      sourceProfileId,
      newName: newName,
      newId: newId,
      activate: activate,
    ),
  );

  VideoTouchGestureConfig duplicateProfileMirroredHorizontally(
    String sourceProfileId, {
    required String newName,
    String? newId,
    bool flipHorizontalSwipeDirections = true,
    bool activate = false,
  }) => VideoTouchGestureConfig._(
    core.duplicateProfileMirroredHorizontally(
      sourceProfileId,
      newName: newName,
      newId: newId,
      flipHorizontalSwipeDirections: flipHorizontalSwipeDirections,
      activate: activate,
    ),
  );

  VideoTouchGestureConfig copyOrientationLayout({
    required String profileId,
    required VideoTouchOrientation from,
    required VideoTouchOrientation to,
  }) => VideoTouchGestureConfig._(
    core.copyOrientationLayout(profileId: profileId, from: from, to: to),
  );

  VideoTouchGestureConfig copyGlobalOrientationLayout({
    required VideoTouchOrientation from,
    required VideoTouchOrientation to,
  }) => VideoTouchGestureConfig._(
    core.copyGlobalOrientationLayout(from: from, to: to),
  );

  VideoTouchGestureConfig deleteProfile(String profileId) =>
      VideoTouchGestureConfig._(core.deleteProfile(profileId));

  VideoTouchGestureConfig addGesture({
    required String profileId,
    required VideoTouchOrientation orientation,
    required VideoTouchGesture gesture,
  }) => VideoTouchGestureConfig._(
    core.addGesture(
      profileId: profileId,
      orientation: orientation,
      gesture: gesture,
    ),
  );

  VideoTouchGestureConfig updateGesture({
    required String profileId,
    required VideoTouchOrientation orientation,
    required VideoTouchGesture gesture,
  }) => VideoTouchGestureConfig._(
    core.updateGesture(
      profileId: profileId,
      orientation: orientation,
      gesture: gesture,
    ),
  );

  VideoTouchGestureConfig removeGesture({
    required String profileId,
    required VideoTouchOrientation orientation,
    required String gestureId,
  }) => VideoTouchGestureConfig._(
    core.removeGesture(
      profileId: profileId,
      orientation: orientation,
      gestureId: gestureId,
    ),
  );

  VideoTouchGestureConfig setGestureEnabled({
    required String profileId,
    required VideoTouchOrientation orientation,
    required String gestureId,
    required bool enabled,
  }) => VideoTouchGestureConfig._(
    core.setGestureEnabled(
      profileId: profileId,
      orientation: orientation,
      gestureId: gestureId,
      enabled: enabled,
    ),
  );

  VideoTouchGestureConfig addGlobalGesture({
    required VideoTouchOrientation orientation,
    required VideoTouchGesture gesture,
  }) => VideoTouchGestureConfig._(
    core.addGlobalGesture(orientation: orientation, gesture: gesture),
  );

  VideoTouchGestureConfig updateGlobalGesture({
    required VideoTouchOrientation orientation,
    required VideoTouchGesture gesture,
  }) => VideoTouchGestureConfig._(
    core.updateGlobalGesture(orientation: orientation, gesture: gesture),
  );

  VideoTouchGestureConfig removeGlobalGesture({
    required VideoTouchOrientation orientation,
    required String gestureId,
  }) => VideoTouchGestureConfig._(
    core.removeGlobalGesture(orientation: orientation, gestureId: gestureId),
  );

  VideoTouchGestureConfig setGlobalGestureEnabled({
    required VideoTouchOrientation orientation,
    required String gestureId,
    required bool enabled,
  }) => VideoTouchGestureConfig._(
    core.setGlobalGestureEnabled(
      orientation: orientation,
      gestureId: gestureId,
      enabled: enabled,
    ),
  );

  Map<String, Object?> toJson() => core.toJsonWith(_actionToWire);

  String encode() => core.encodeWith(_actionToWire);

  static VideoTouchGestureConfig? tryDecode(
    String raw, {
    String defaultProfileName = kDefaultVideoTouchProfileName,
  }) {
    final TouchGestureConfigCore<VideoTouchAction>? decoded =
        TouchGestureConfigCore.tryDecodeWith<VideoTouchAction>(
          raw,
          actionFromWire: VideoTouchAction.fromWire,
          defaultProfileName: defaultProfileName,
          minFreeRectSpan: kVideoTouchMinFreeRectSpan,
        );
    return decoded == null ? null : VideoTouchGestureConfig._(decoded);
  }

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
      (other is VideoTouchGestureConfig && other.core == core);

  @override
  int get hashCode => core.hashCode;
}

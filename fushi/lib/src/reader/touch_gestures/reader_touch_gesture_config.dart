import 'package:meta/meta.dart';

import 'package:fushi/src/media/touch_gestures/swipe_lookup_physics.dart';
import 'package:fushi/src/media/touch_gestures/touch_gesture_config.dart';
import 'package:fushi/src/media/touch_gestures/touch_gesture_types.dart';
import 'package:fushi/src/reader/touch_gestures/reader_touch_gesture_catalog.dart';
import 'package:fushi/src/reader/touch_gestures/reader_touch_gesture_presets.dart';
import 'package:fushi/src/reader/touch_gestures/reader_trackpad_settings.dart';

/// Minimum normalized free-rectangle span for EPUB Reader touch areas.
///
/// Tighter than Video's `0.08` so a compact ~58–62 dp Portrait thumb trackpad
/// (`y: 0.93..1.00`, height `0.07`) round-trips exactly without expanding.
const double kReaderTouchMinFreeRectSpan = 0.06;

/// Stable profile ID for the built-in default Reader touch gesture profile.
const String kDefaultReaderTouchProfileId = kDefaultTouchProfileId;

/// Default domain-level profile name (English; UI layers may localize display).
const String kDefaultReaderTouchProfileName = kDefaultTouchProfileName;

/// Minimum allowed temporary audiobook speed multiplier (`Hold & Release`).
const double kReaderHoldSpeedMin = 0.25;

/// Maximum allowed temporary audiobook speed multiplier (`Hold & Release`).
const double kReaderHoldSpeedMax = 3.0;

typedef ReaderTouchGesture = TouchGesture<ReaderTouchAction>;
typedef ReaderTouchGestureProfile = TouchGestureProfile<ReaderTouchAction>;
typedef ReaderTouchGestureOrientationSet =
    TouchGestureOrientationSet<ReaderTouchAction>;
typedef ReaderTouchScopedGesture = TouchScopedGesture<ReaderTouchAction>;

double _snapReaderHoldSpeed(double value) => ((value * 20.0).round() / 20.0)
    .clamp(kReaderHoldSpeedMin, kReaderHoldSpeedMax);

/// Reader-specific typed parameter accessors on [ReaderTouchGesture].
extension ReaderTouchGestureParams on ReaderTouchGesture {
  /// Optional seek step override in seconds (`1..300`).
  /// When `null`, uses the 2.4 separate `audiobookRewindSeconds`/`audiobookForwardSeconds`.
  int? get seekSecondsParam {
    final Object? raw = params[ReaderTouchParamKeys.seconds];
    if (raw is! num || !raw.isFinite) return null;
    return raw.round().clamp(1, 300);
  }

  /// Optional full-width audiobook scrub seek span override in seconds (`15..600`).
  int? get scrubSeekCustomSecondsParam {
    final Object? raw = params[ReaderTouchParamKeys.seconds];
    if (raw is! num || !raw.isFinite) return null;
    return raw.round().clamp(15, 600);
  }

  /// Temporary speed multiplier for `temporarySpeed` (`0.25..3.0`, default `2.0`).
  double get holdSpeedParam {
    final Object? raw = params[ReaderTouchParamKeys.speed];
    if (raw is! num || !raw.isFinite) return 2.0;
    return _snapReaderHoldSpeed(
      raw.toDouble().clamp(kReaderHoldSpeedMin, kReaderHoldSpeedMax),
    );
  }

  /// Whether dragging horizontally while holding modulates temporary speed.
  bool get dragModulatesSpeedParam {
    final Object? raw = params[ReaderTouchParamKeys.dragModulatesSpeed];
    return raw is bool ? raw : true;
  }

  /// Whether a continuous drag direction is inverted.
  bool get invertDirectionParam {
    final Object? raw = params[ReaderTouchParamKeys.invertDirection];
    return raw is bool ? raw : false;
  }

  /// Numeric sensitivity multiplier for continuous drags (`0.2..3.0`).
  double get continuousSensitivityParam {
    final Object? raw = params[ReaderTouchParamKeys.sensitivity];
    if (raw is! num || !raw.isFinite) return 1.0;
    return raw.toDouble().clamp(0.2, 3.0);
  }

  /// Whether migrated visual left/right page-turn zones flip in `vertical-rl`.
  bool get respectsRtlParam {
    final Object? raw = params[ReaderTouchParamKeys.respectsRtl];
    return raw is bool ? raw : false;
  }

  /// Resolved Swipe-to-Lookup settings (includes `fallbackToVisibleSentence`
  /// defaulting to `true` and free `#RRGGBB` `highlightColor`).
  SwipeLookupSettings get swipeLookupSettingsParam =>
      SwipeLookupSettings.fromParams(params);

  /// Profile switch mode for `switchGestureProfile`.
  TouchSwitchProfileMode get switchProfileModeParam {
    final Object? raw = params[ReaderTouchParamKeys.mode];
    return TouchSwitchProfileMode.fromWire(raw is String ? raw : null);
  }

  /// Target profile ID for `switchGestureProfile` in `specific` mode.
  String? get targetProfileIdParam {
    final Object? raw = params[ReaderTouchParamKeys.targetProfileId];
    if (raw is! String) return null;
    final String trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  Map<String, Object?> toJson() => toJsonWith((ReaderTouchAction a) => a.wire);
}

/// Outcome of executing a [ReaderTouchAction.switchGestureProfile] gesture.
@immutable
class ReaderTouchSwitchProfileResult {
  const ReaderTouchSwitchProfileResult({
    required this.config,
    required this.switchedTo,
    required this.didSwitch,
    this.missingTargetProfileId,
  });

  final ReaderTouchGestureConfig config;
  final ReaderTouchGestureProfile? switchedTo;
  final bool didSwitch;
  final String? missingTargetProfileId;
}

/// Root versioned (`v: 1`) configuration for customizable EPUB Reader &
/// Audiobook touch gestures.
///
/// Delegates profile management, mirroring, hit-testing, and forward-compatible
/// JSON serialization to [TouchGestureConfigCore] using
/// [kReaderTouchMinFreeRectSpan] (`0.06`).
@immutable
class ReaderTouchGestureConfig {
  factory ReaderTouchGestureConfig({
    required String activeProfileId,
    TouchGestureGlobalSettings settings = TouchGestureGlobalSettings.defaults,
    ReaderTouchGestureOrientationSet? globalGestures,
    required List<ReaderTouchGestureProfile> profiles,
    Map<String, Object?> unknownFields = const <String, Object?>{},
    String defaultProfileName = kDefaultReaderTouchProfileName,
  }) => ReaderTouchGestureConfig._(
    TouchGestureConfigCore<ReaderTouchAction>(
      activeProfileId: activeProfileId,
      settings: settings,
      globalGestures:
          globalGestures ??
          TouchGestureOrientationSet.emptyOf<ReaderTouchAction>(),
      profiles: profiles,
      unknownFields: unknownFields,
      defaultProfileName: defaultProfileName,
    ),
  );

  const ReaderTouchGestureConfig._(this.core);

  factory ReaderTouchGestureConfig.fromCore(
    TouchGestureConfigCore<ReaderTouchAction> core,
  ) => ReaderTouchGestureConfig._(core);

  static const int currentVersion = kTouchGestureSchemaVersion;

  static String _actionToWire(ReaderTouchAction action) => action.wire;

  final TouchGestureConfigCore<ReaderTouchAction> core;

  String get activeProfileId => core.activeProfileId;
  TouchGestureGlobalSettings get settings => core.settings;
  ReaderTouchGestureOrientationSet get globalGestures => core.globalGestures;
  List<ReaderTouchGestureProfile> get profiles => core.profiles;
  Map<String, Object?> get unknownFields => core.unknownFields;

  ReaderTouchGestureProfile get activeProfile => core.activeProfile;
  bool get canDeleteProfile => core.canDeleteProfile;

  /// Storage key inside `settings.unknownFields` for directional system-edge
  /// protection (defaults to `true` when omitted for full backwards compatibility).
  static const String kAvoidSystemEdgesKey = 'avoidSystemEdges';

  /// Whether edge drags competing with OS gestures yield to the system.
  ///
  /// Filtered strictly by direction (`left → dx > 0`, `right → dx < 0`,
  /// `top → dy > 0`, `bottom → dy < 0`). Vertical drags along side edges,
  /// horizontal drags along top/bottom edges, and taps/holds always remain free.
  bool get avoidSystemEdges {
    final Object? raw = settings.unknownFields[kAvoidSystemEdgesKey];
    return raw is bool ? raw : true;
  }

  /// Returns a copy with [enabled] stored under
  /// `settings.unknownFields['avoidSystemEdges']` (removed cleanly when `true`
  /// so default JSON remains unchanged and backwards-compatible).
  ReaderTouchGestureConfig withAvoidSystemEdges(bool enabled) {
    final Map<String, Object?> nextUnknown = Map<String, Object?>.of(
      settings.unknownFields,
    );
    if (enabled) {
      nextUnknown.remove(kAvoidSystemEdgesKey);
    } else {
      nextUnknown[kAvoidSystemEdgesKey] = false;
    }
    return copyWith(settings: settings.copyWith(unknownFields: nextUnknown));
  }

  /// Resolved Reader trackpad, ghost marker, tap pulse, and haptic preferences.
  ReaderTrackpadSettings get trackpadSettings =>
      ReaderTrackpadSettings.fromJson(
        settings.unknownFields[ReaderTrackpadSettings.kStorageKey],
      );

  /// Returns a copy with [next] stored under `settings.unknownFields['readerTrackpad']`
  /// (removed cleanly when equal to defaults with no unknown fields).
  ReaderTouchGestureConfig withTrackpadSettings(ReaderTrackpadSettings next) {
    final Map<String, Object?> nextUnknown = Map<String, Object?>.of(
      settings.unknownFields,
    );
    if (next == ReaderTrackpadSettings.defaults && next.unknownFields.isEmpty) {
      nextUnknown.remove(ReaderTrackpadSettings.kStorageKey);
    } else {
      nextUnknown[ReaderTrackpadSettings.kStorageKey] = next.toJson();
    }
    return copyWith(settings: settings.copyWith(unknownFields: nextUnknown));
  }

  ReaderTouchGestureProfile? profileById(String id) => core.profileById(id);

  List<ReaderTouchScopedGesture> effectiveGesturesFor({
    String? profileId,
    required TouchOrientation orientation,
    bool enabledOnly = false,
  }) => core.effectiveGesturesFor(
    profileId: profileId,
    orientation: orientation,
    enabledOnly: enabledOnly,
  );

  ReaderTouchScopedGesture? hitTestFirst(
    double nx,
    double ny, {
    String? profileId,
    required TouchOrientation orientation,
    TouchTrigger? trigger,
    bool enabledOnly = true,
  }) => core.hitTestFirst(
    nx,
    ny,
    profileId: profileId,
    orientation: orientation,
    trigger: trigger,
    enabledOnly: enabledOnly,
  );

  List<ReaderTouchScopedGesture> hitTestAll(
    double nx,
    double ny, {
    String? profileId,
    required TouchOrientation orientation,
    TouchTrigger? trigger,
    bool enabledOnly = true,
  }) => core.hitTestAll(
    nx,
    ny,
    profileId: profileId,
    orientation: orientation,
    trigger: trigger,
    enabledOnly: enabledOnly,
  );

  ReaderTouchGestureConfig copyWith({
    String? activeProfileId,
    TouchGestureGlobalSettings? settings,
    ReaderTrackpadSettings? trackpadSettings,
    ReaderTouchGestureOrientationSet? globalGestures,
    List<ReaderTouchGestureProfile>? profiles,
    Map<String, Object?>? unknownFields,
  }) {
    TouchGestureGlobalSettings? nextSettings = settings;
    if (trackpadSettings != null) {
      final TouchGestureGlobalSettings baseSettings = settings ?? this.settings;
      final Map<String, Object?> nextUnknown = Map<String, Object?>.of(
        baseSettings.unknownFields,
      );
      if (trackpadSettings == ReaderTrackpadSettings.defaults &&
          trackpadSettings.unknownFields.isEmpty) {
        nextUnknown.remove(ReaderTrackpadSettings.kStorageKey);
      } else {
        nextUnknown[ReaderTrackpadSettings.kStorageKey] = trackpadSettings
            .toJson();
      }
      nextSettings = baseSettings.copyWith(unknownFields: nextUnknown);
    }
    return ReaderTouchGestureConfig._(
      core.copyWith(
        activeProfileId: activeProfileId,
        settings: nextSettings,
        globalGestures: globalGestures,
        profiles: profiles,
        unknownFields: unknownFields,
      ),
    );
  }

  ReaderTouchGestureConfig selectProfile(String profileId) =>
      ReaderTouchGestureConfig._(core.selectProfile(profileId));

  ReaderTouchGestureConfig cycleActiveProfile() =>
      ReaderTouchGestureConfig._(core.cycleActiveProfile());

  ReaderTouchSwitchProfileResult resolveSwitchProfileAction(
    ReaderTouchGesture gesture,
  ) {
    final TouchSwitchProfileResult<ReaderTouchAction> res = core
        .resolveSwitchProfileAction(
          gesture,
          isSwitchProfileAction: (ReaderTouchAction a) =>
              a == ReaderTouchAction.switchGestureProfile,
        );
    return ReaderTouchSwitchProfileResult(
      config: ReaderTouchGestureConfig._(res.config),
      switchedTo: res.switchedTo,
      didSwitch: res.didSwitch,
      missingTargetProfileId: res.missingTargetProfileId,
    );
  }

  ReaderTouchGestureConfig createProfile({
    required String name,
    String? id,
    List<ReaderTouchGesture> landscape = const <ReaderTouchGesture>[],
    List<ReaderTouchGesture> portrait = const <ReaderTouchGesture>[],
    bool activate = false,
  }) => ReaderTouchGestureConfig._(
    core.createProfile(
      name: name,
      id: id,
      landscape: landscape,
      portrait: portrait,
      activate: activate,
      defaultProfileName: kDefaultReaderTouchProfileName,
    ),
  );

  ReaderTouchGestureConfig renameProfile(String profileId, String newName) =>
      ReaderTouchGestureConfig._(core.renameProfile(profileId, newName));

  ReaderTouchGestureConfig duplicateProfile(
    String sourceProfileId, {
    required String newName,
    String? newId,
    bool activate = false,
  }) => ReaderTouchGestureConfig._(
    core.duplicateProfile(
      sourceProfileId,
      newName: newName,
      newId: newId,
      activate: activate,
    ),
  );

  ReaderTouchGestureConfig duplicateProfileMirroredHorizontally(
    String sourceProfileId, {
    required String newName,
    String? newId,
    bool flipHorizontalSwipeDirections = true,
    bool activate = false,
  }) => ReaderTouchGestureConfig._(
    core.duplicateProfileMirroredHorizontally(
      sourceProfileId,
      newName: newName,
      newId: newId,
      flipHorizontalSwipeDirections: flipHorizontalSwipeDirections,
      activate: activate,
    ),
  );

  ReaderTouchGestureConfig copyOrientationLayout({
    required String profileId,
    required TouchOrientation from,
    required TouchOrientation to,
  }) => ReaderTouchGestureConfig._(
    core.copyOrientationLayout(profileId: profileId, from: from, to: to),
  );

  ReaderTouchGestureConfig copyGlobalOrientationLayout({
    required TouchOrientation from,
    required TouchOrientation to,
  }) => ReaderTouchGestureConfig._(
    core.copyGlobalOrientationLayout(from: from, to: to),
  );

  ReaderTouchGestureConfig deleteProfile(String profileId) =>
      ReaderTouchGestureConfig._(core.deleteProfile(profileId));

  ReaderTouchGestureConfig addGesture({
    required String profileId,
    required TouchOrientation orientation,
    required ReaderTouchGesture gesture,
  }) => ReaderTouchGestureConfig._(
    core.addGesture(
      profileId: profileId,
      orientation: orientation,
      gesture: gesture,
    ),
  );

  ReaderTouchGestureConfig updateGesture({
    required String profileId,
    required TouchOrientation orientation,
    required ReaderTouchGesture gesture,
  }) => ReaderTouchGestureConfig._(
    core.updateGesture(
      profileId: profileId,
      orientation: orientation,
      gesture: gesture,
    ),
  );

  ReaderTouchGestureConfig removeGesture({
    required String profileId,
    required TouchOrientation orientation,
    required String gestureId,
  }) => ReaderTouchGestureConfig._(
    core.removeGesture(
      profileId: profileId,
      orientation: orientation,
      gestureId: gestureId,
    ),
  );

  ReaderTouchGestureConfig setGestureEnabled({
    required String profileId,
    required TouchOrientation orientation,
    required String gestureId,
    required bool enabled,
  }) => ReaderTouchGestureConfig._(
    core.setGestureEnabled(
      profileId: profileId,
      orientation: orientation,
      gestureId: gestureId,
      enabled: enabled,
    ),
  );

  ReaderTouchGestureConfig reorderGestures({
    required String profileId,
    required TouchOrientation orientation,
    required List<String> orderedGestureIds,
  }) => ReaderTouchGestureConfig._(
    core.reorderGestures(
      profileId: profileId,
      orientation: orientation,
      orderedGestureIds: orderedGestureIds,
    ),
  );

  ReaderTouchGestureConfig addGlobalGesture({
    required TouchOrientation orientation,
    required ReaderTouchGesture gesture,
  }) => ReaderTouchGestureConfig._(
    core.addGlobalGesture(orientation: orientation, gesture: gesture),
  );

  ReaderTouchGestureConfig updateGlobalGesture({
    required TouchOrientation orientation,
    required ReaderTouchGesture gesture,
  }) => ReaderTouchGestureConfig._(
    core.updateGlobalGesture(orientation: orientation, gesture: gesture),
  );

  ReaderTouchGestureConfig removeGlobalGesture({
    required TouchOrientation orientation,
    required String gestureId,
  }) => ReaderTouchGestureConfig._(
    core.removeGlobalGesture(orientation: orientation, gestureId: gestureId),
  );

  ReaderTouchGestureConfig setGlobalGestureEnabled({
    required TouchOrientation orientation,
    required String gestureId,
    required bool enabled,
  }) => ReaderTouchGestureConfig._(
    core.setGlobalGestureEnabled(
      orientation: orientation,
      gestureId: gestureId,
      enabled: enabled,
    ),
  );

  Map<String, Object?> toJson() => core.toJsonWith(_actionToWire);

  String encode() => core.encodeWith(_actionToWire);

  static ReaderTouchGestureConfig? tryDecode(
    String raw, {
    String defaultProfileName = kDefaultReaderTouchProfileName,
  }) {
    final TouchGestureConfigCore<ReaderTouchAction>? decoded =
        TouchGestureConfigCore.tryDecodeWith<ReaderTouchAction>(
          raw,
          actionFromWire: ReaderTouchAction.fromWire,
          defaultProfileName: defaultProfileName,
          minFreeRectSpan: kReaderTouchMinFreeRectSpan,
        );
    return decoded == null ? null : ReaderTouchGestureConfig._(decoded);
  }

  static ReaderTouchGestureConfig decode(
    String raw, {
    ReaderTouchGestureConfig? fallback,
    String defaultProfileName = kDefaultReaderTouchProfileName,
  }) =>
      tryDecode(raw, defaultProfileName: defaultProfileName) ??
      fallback ??
      ReaderTouchGesturePresets.fushiDefault(
        defaultProfileName: defaultProfileName,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ReaderTouchGestureConfig && other.core == core);

  @override
  int get hashCode => core.hashCode;
}

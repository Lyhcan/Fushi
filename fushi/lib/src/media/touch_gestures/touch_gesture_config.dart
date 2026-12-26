import 'dart:convert';

import 'package:meta/meta.dart';

import 'package:fushi/src/media/touch_gestures/touch_gesture_area.dart';
import 'package:fushi/src/media/touch_gestures/touch_gesture_types.dart';

/// Current schema version for serialized touch gesture configs.
const int kTouchGestureSchemaVersion = 1;

/// Default vertical drag distance (dp) representing a full 0–100% range.
const double kTouchDefaultVerticalRangeDp = 320.0;

/// Minimum customizable vertical drag distance (dp).
const double kTouchMinVerticalRangeDp = 120.0;

/// Maximum customizable vertical drag distance (dp).
const double kTouchMaxVerticalRangeDp = 640.0;

/// Stable profile ID for the built-in default touch gesture profile.
const String kDefaultTouchProfileId = 'default';

/// Default domain-level profile name (English; UI layers may localize display).
const String kDefaultTouchProfileName = 'Default';

/// Converts a user-friendly vertical drag distance in `dp` (for 0–100%) to the
/// engine's sensitivity multiplier (`320 / dp`).
double touchDpToSensitivity(double dp) {
  final double safeDp = dp.isFinite
      ? dp.clamp(kTouchMinVerticalRangeDp, kTouchMaxVerticalRangeDp)
      : kTouchDefaultVerticalRangeDp;
  return (kTouchDefaultVerticalRangeDp / safeDp).clamp(0.2, 3.0);
}

/// Converts the engine's sensitivity multiplier back to vertical drag `dp`.
double touchSensitivityToDp(double sensitivity) {
  final double safe = sensitivity.isFinite ? sensitivity.clamp(0.5, 2.67) : 1.0;
  return (kTouchDefaultVerticalRangeDp / safe).roundToDouble().clamp(
    kTouchMinVerticalRangeDp,
    kTouchMaxVerticalRangeDp,
  );
}

/// Global timing, threshold, and feedback preferences for touch gestures.
@immutable
class TouchGestureGlobalSettings {
  const TouchGestureGlobalSettings._({
    required this.longPressDurationMs,
    required this.multiTapWindowMs,
    required this.singleTapHidesControlsWhenOpen,
    required this.minSwipeDistanceDp,
    required this.minDragDistanceDp,
    required this.hapticFeedbackEnabled,
    required this.osdFeedbackEnabled,
    required this.unknownFields,
  });

  factory TouchGestureGlobalSettings({
    int longPressDurationMs = longPressDurationMsDefault,
    int multiTapWindowMs = multiTapWindowMsDefault,
    bool singleTapHidesControlsWhenOpen = true,
    double minSwipeDistanceDp = minSwipeDistanceDpDefault,
    double minDragDistanceDp = minDragDistanceDpDefault,
    bool hapticFeedbackEnabled = true,
    bool osdFeedbackEnabled = true,
    Map<String, Object?> unknownFields = const <String, Object?>{},
  }) {
    return TouchGestureGlobalSettings._(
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

  static const TouchGestureGlobalSettings defaults =
      TouchGestureGlobalSettings._(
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

  TouchGestureGlobalSettings copyWith({
    int? longPressDurationMs,
    int? multiTapWindowMs,
    bool? singleTapHidesControlsWhenOpen,
    double? minSwipeDistanceDp,
    double? minDragDistanceDp,
    bool? hapticFeedbackEnabled,
    bool? osdFeedbackEnabled,
    Map<String, Object?>? unknownFields,
  }) => TouchGestureGlobalSettings(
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

  static TouchGestureGlobalSettings fromJson(Object? raw) {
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
    return TouchGestureGlobalSettings(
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
      (other is TouchGestureGlobalSettings &&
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

/// Single immutable gesture rule binding a trigger + normalized area to [TAction].
@immutable
class TouchGesture<TAction> {
  TouchGesture({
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
  final TouchTrigger trigger;
  final TAction action;
  final TouchGestureArea area;
  final Map<String, Object?> params;
  final Map<String, Object?> unknownFields;

  /// Returns a horizontally mirrored copy of this gesture.
  ///
  /// Mirrors [area], and optionally swaps `swipeLeft ↔ swipeRight` on [trigger]
  /// when [flipHorizontalSwipeDirections] is `true`. Semantic [action] and
  /// [params] are NEVER altered.
  TouchGesture<TAction> mirrorHorizontally({
    String? newId,
    bool flipHorizontalSwipeDirections = true,
  }) => TouchGesture<TAction>(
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

  TouchGesture<TAction> copyWith({
    String? id,
    bool? enabled,
    TouchTrigger? trigger,
    TAction? action,
    TouchGestureArea? area,
    Map<String, Object?>? params,
    Map<String, Object?>? unknownFields,
  }) => TouchGesture<TAction>(
    id: id ?? this.id,
    enabled: enabled ?? this.enabled,
    trigger: trigger ?? this.trigger,
    action: action ?? this.action,
    area: area ?? this.area,
    params: params ?? this.params,
    unknownFields: unknownFields ?? this.unknownFields,
  );

  Map<String, Object?> toJsonWith(
    String Function(TAction action) actionToWire,
  ) => <String, Object?>{
    ..._deepCloneMap(unknownFields),
    'id': id,
    'enabled': enabled,
    'trigger': trigger.wire,
    'action': actionToWire(action),
    'area': area.toJson(),
    if (params.isNotEmpty) 'params': _deepCloneMap(params),
  };

  /// Returns `null` when the entry is malformed or contains an unknown future
  /// `trigger`/`action` wire name (caller preserves the raw map verbatim).
  static TouchGesture<TAction>? tryFromJsonWith<TAction>(
    Object? raw, {
    required TAction? Function(String? wire) actionFromWire,
    double minFreeRectSpan = kTouchMinFreeRectSpan,
  }) {
    if (raw is! Map) return null;
    final Object? idRaw = raw['id'];
    final Object? triggerRaw = raw['trigger'];
    final Object? actionRaw = raw['action'];
    if (idRaw is! String || idRaw.trim().isEmpty) return null;
    if (triggerRaw is! String || actionRaw is! String) return null;
    final TouchTrigger? trigger = TouchTrigger.fromWire(triggerRaw);
    final TAction? action = actionFromWire(actionRaw);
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
    return TouchGesture<TAction>(
      id: idRaw,
      enabled: _readBool(raw['enabled'], true),
      trigger: trigger,
      action: action,
      area: TouchGestureArea.fromJson(raw['area'], minSpan: minFreeRectSpan),
      params: params,
      unknownFields: unknown,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TouchGesture<TAction> &&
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

/// Pair of `landscape` and `portrait` gesture lists (used for `globalGestures`).
@immutable
class TouchGestureOrientationSet<TAction> {
  const TouchGestureOrientationSet._({
    required this.landscape,
    required this.portrait,
    required this.unknownLandscape,
    required this.unknownPortrait,
    required this.unknownFields,
  });

  factory TouchGestureOrientationSet({
    List<TouchGesture<TAction>> landscape = const <TouchGesture<Never>>[],
    List<TouchGesture<TAction>> portrait = const <TouchGesture<Never>>[],
    List<Map<String, Object?>> unknownLandscape =
        const <Map<String, Object?>>[],
    List<Map<String, Object?>> unknownPortrait = const <Map<String, Object?>>[],
    Map<String, Object?> unknownFields = const <String, Object?>{},
  }) => TouchGestureOrientationSet<TAction>._(
    landscape: List<TouchGesture<TAction>>.unmodifiable(landscape),
    portrait: List<TouchGesture<TAction>>.unmodifiable(portrait),
    unknownLandscape: List<Map<String, Object?>>.unmodifiable(
      unknownLandscape.map(_freezeMap),
    ),
    unknownPortrait: List<Map<String, Object?>>.unmodifiable(
      unknownPortrait.map(_freezeMap),
    ),
    unknownFields: _freezeMap(unknownFields),
  );

  static TouchGestureOrientationSet<TAction> emptyOf<TAction>() =>
      TouchGestureOrientationSet<TAction>._(
        landscape: const <TouchGesture<Never>>[],
        portrait: const <TouchGesture<Never>>[],
        unknownLandscape: const <Map<String, Object?>>[],
        unknownPortrait: const <Map<String, Object?>>[],
        unknownFields: const <String, Object?>{},
      );

  final List<TouchGesture<TAction>> landscape;
  final List<TouchGesture<TAction>> portrait;

  /// Raw gesture maps with unknown future triggers/actions kept verbatim.
  final List<Map<String, Object?>> unknownLandscape;
  final List<Map<String, Object?>> unknownPortrait;

  final Map<String, Object?> unknownFields;

  List<TouchGesture<TAction>> gesturesFor(TouchOrientation orientation) =>
      orientation == TouchOrientation.landscape ? landscape : portrait;

  List<Map<String, Object?>> unknownGesturesFor(TouchOrientation orientation) =>
      orientation == TouchOrientation.landscape
      ? unknownLandscape
      : unknownPortrait;

  TouchGestureOrientationSet<TAction> withGestures(
    TouchOrientation orientation,
    List<TouchGesture<TAction>> gestures,
  ) => orientation == TouchOrientation.landscape
      ? TouchGestureOrientationSet<TAction>(
          landscape: gestures,
          portrait: portrait,
          unknownLandscape: unknownLandscape,
          unknownPortrait: unknownPortrait,
          unknownFields: unknownFields,
        )
      : TouchGestureOrientationSet<TAction>(
          landscape: landscape,
          portrait: gestures,
          unknownLandscape: unknownLandscape,
          unknownPortrait: unknownPortrait,
          unknownFields: unknownFields,
        );

  /// Copies the gesture list from [from] orientation to [to] orientation with
  /// fresh deterministic IDs.
  TouchGestureOrientationSet<TAction> copyLayout({
    required TouchOrientation from,
    required TouchOrientation to,
    String Function(String oldId, int index)? idMapper,
  }) {
    if (from == to) return this;
    final List<TouchGesture<TAction>> source = gesturesFor(from);
    final Set<String> used = <String>{};
    final List<TouchGesture<TAction>> copied = <TouchGesture<TAction>>[];
    for (int i = 0; i < source.length; i++) {
      final TouchGesture<TAction> g = source[i];
      final String candidate = idMapper != null
          ? idMapper(g.id, i)
          : '${to.wire}_${g.id}';
      final String uniqueId = _ensureUniqueId(candidate, used);
      used.add(uniqueId);
      copied.add(g.copyWith(id: uniqueId));
    }
    return withGestures(to, copied);
  }

  Map<String, Object?> toJsonWith(
    String Function(TAction action) actionToWire,
  ) => <String, Object?>{
    ..._deepCloneMap(unknownFields),
    'landscape': <Map<String, Object?>>[
      for (final TouchGesture<TAction> g in landscape)
        g.toJsonWith(actionToWire),
      for (final Map<String, Object?> raw in unknownLandscape)
        _deepCloneMap(raw),
    ],
    'portrait': <Map<String, Object?>>[
      for (final TouchGesture<TAction> g in portrait)
        g.toJsonWith(actionToWire),
      for (final Map<String, Object?> raw in unknownPortrait)
        _deepCloneMap(raw),
    ],
  };

  static TouchGestureOrientationSet<TAction> fromJsonWith<TAction>(
    Object? raw, {
    required TAction? Function(String? wire) actionFromWire,
    double minFreeRectSpan = kTouchMinFreeRectSpan,
  }) {
    if (raw is! Map) return emptyOf<TAction>();
    final ({
      List<TouchGesture<TAction>> known,
      List<Map<String, Object?>> unknown,
    })
    land = _parseGestureList<TAction>(
      raw['landscape'],
      actionFromWire: actionFromWire,
      minFreeRectSpan: minFreeRectSpan,
    );
    final ({
      List<TouchGesture<TAction>> known,
      List<Map<String, Object?>> unknown,
    })
    port = _parseGestureList<TAction>(
      raw['portrait'],
      actionFromWire: actionFromWire,
      minFreeRectSpan: minFreeRectSpan,
    );
    final Map<String, Object?> unknown = _extractUnknown(raw, const <String>{
      'landscape',
      'portrait',
    });
    return TouchGestureOrientationSet<TAction>(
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
      (other is TouchGestureOrientationSet<TAction> &&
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
class TouchGestureProfile<TAction> {
  TouchGestureProfile({
    required this.id,
    required this.name,
    List<TouchGesture<TAction>> landscape = const <TouchGesture<Never>>[],
    List<TouchGesture<TAction>> portrait = const <TouchGesture<Never>>[],
    List<Map<String, Object?>> unknownLandscape =
        const <Map<String, Object?>>[],
    List<Map<String, Object?>> unknownPortrait = const <Map<String, Object?>>[],
    Map<String, Object?> unknownFields = const <String, Object?>{},
  }) : landscape = List<TouchGesture<TAction>>.unmodifiable(landscape),
       portrait = List<TouchGesture<TAction>>.unmodifiable(portrait),
       unknownLandscape = List<Map<String, Object?>>.unmodifiable(
         unknownLandscape.map(_freezeMap),
       ),
       unknownPortrait = List<Map<String, Object?>>.unmodifiable(
         unknownPortrait.map(_freezeMap),
       ),
       unknownFields = _freezeMap(unknownFields);

  final String id;
  final String name;
  final List<TouchGesture<TAction>> landscape;
  final List<TouchGesture<TAction>> portrait;

  /// Raw gesture maps with unknown future triggers/actions kept verbatim.
  final List<Map<String, Object?>> unknownLandscape;
  final List<Map<String, Object?>> unknownPortrait;

  final Map<String, Object?> unknownFields;

  List<TouchGesture<TAction>> gesturesFor(TouchOrientation orientation) =>
      orientation == TouchOrientation.landscape ? landscape : portrait;

  List<Map<String, Object?>> unknownGesturesFor(TouchOrientation orientation) =>
      orientation == TouchOrientation.landscape
      ? unknownLandscape
      : unknownPortrait;

  TouchGestureProfile<TAction> copyWith({
    String? id,
    String? name,
    List<TouchGesture<TAction>>? landscape,
    List<TouchGesture<TAction>>? portrait,
    List<Map<String, Object?>>? unknownLandscape,
    List<Map<String, Object?>>? unknownPortrait,
    Map<String, Object?>? unknownFields,
  }) => TouchGestureProfile<TAction>(
    id: id ?? this.id,
    name: name ?? this.name,
    landscape: landscape ?? this.landscape,
    portrait: portrait ?? this.portrait,
    unknownLandscape: unknownLandscape ?? this.unknownLandscape,
    unknownPortrait: unknownPortrait ?? this.unknownPortrait,
    unknownFields: unknownFields ?? this.unknownFields,
  );

  TouchGestureProfile<TAction> withGestures(
    TouchOrientation orientation,
    List<TouchGesture<TAction>> gestures,
  ) => orientation == TouchOrientation.landscape
      ? copyWith(landscape: gestures)
      : copyWith(portrait: gestures);

  /// Creates a duplicate profile with fresh gesture IDs (does not mirror).
  TouchGestureProfile<TAction> duplicate({
    required String newId,
    required String newName,
  }) => TouchGestureProfile<TAction>(
    id: newId,
    name: newName,
    landscape: <TouchGesture<TAction>>[
      for (final TouchGesture<TAction> g in landscape)
        g.copyWith(id: '${newId}_${g.id}'),
    ],
    portrait: <TouchGesture<TAction>>[
      for (final TouchGesture<TAction> g in portrait)
        g.copyWith(id: '${newId}_${g.id}'),
    ],
    unknownLandscape: unknownLandscape,
    unknownPortrait: unknownPortrait,
    unknownFields: unknownFields,
  );

  /// Creates a horizontally mirrored duplicate profile with fresh gesture IDs.
  ///
  /// When [flipHorizontalSwipeDirections] is `true`, swaps `swipeLeft ↔ swipeRight`
  /// while never altering semantic actions.
  TouchGestureProfile<TAction> mirrorHorizontally({
    required String newId,
    required String newName,
    bool flipHorizontalSwipeDirections = true,
  }) => TouchGestureProfile<TAction>(
    id: newId,
    name: newName,
    landscape: <TouchGesture<TAction>>[
      for (final TouchGesture<TAction> g in landscape)
        g.mirrorHorizontally(
          newId: '${newId}_${g.id}',
          flipHorizontalSwipeDirections: flipHorizontalSwipeDirections,
        ),
    ],
    portrait: <TouchGesture<TAction>>[
      for (final TouchGesture<TAction> g in portrait)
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
  TouchGestureProfile<TAction> copyLayout({
    required TouchOrientation from,
    required TouchOrientation to,
  }) {
    if (from == to) return this;
    final List<TouchGesture<TAction>> source = gesturesFor(from);
    final Set<String> used = <String>{};
    final List<TouchGesture<TAction>> copied = <TouchGesture<TAction>>[];
    for (int i = 0; i < source.length; i++) {
      final TouchGesture<TAction> g = source[i];
      final String uniqueId = _ensureUniqueId(
        '${id}_${to.wire}_${i + 1}',
        used,
      );
      used.add(uniqueId);
      copied.add(g.copyWith(id: uniqueId));
    }
    return withGestures(to, copied);
  }

  Map<String, Object?> toJsonWith(
    String Function(TAction action) actionToWire,
  ) => <String, Object?>{
    ..._deepCloneMap(unknownFields),
    'id': id,
    'name': name,
    'landscape': <Map<String, Object?>>[
      for (final TouchGesture<TAction> g in landscape)
        g.toJsonWith(actionToWire),
      for (final Map<String, Object?> raw in unknownLandscape)
        _deepCloneMap(raw),
    ],
    'portrait': <Map<String, Object?>>[
      for (final TouchGesture<TAction> g in portrait)
        g.toJsonWith(actionToWire),
      for (final Map<String, Object?> raw in unknownPortrait)
        _deepCloneMap(raw),
    ],
  };

  static TouchGestureProfile<TAction>? tryFromJsonWith<TAction>(
    Object? raw, {
    required TAction? Function(String? wire) actionFromWire,
    double minFreeRectSpan = kTouchMinFreeRectSpan,
  }) {
    if (raw is! Map) return null;
    final Object? idRaw = raw['id'];
    if (idRaw is! String || idRaw.trim().isEmpty) return null;
    final Object? nameRaw = raw['name'];
    final String name = nameRaw is String && nameRaw.trim().isNotEmpty
        ? nameRaw
        : idRaw;
    final ({
      List<TouchGesture<TAction>> known,
      List<Map<String, Object?>> unknown,
    })
    land = _parseGestureList<TAction>(
      raw['landscape'],
      actionFromWire: actionFromWire,
      minFreeRectSpan: minFreeRectSpan,
    );
    final ({
      List<TouchGesture<TAction>> known,
      List<Map<String, Object?>> unknown,
    })
    port = _parseGestureList<TAction>(
      raw['portrait'],
      actionFromWire: actionFromWire,
      minFreeRectSpan: minFreeRectSpan,
    );
    final Map<String, Object?> unknown = _extractUnknown(raw, const <String>{
      'id',
      'name',
      'landscape',
      'portrait',
    });
    return TouchGestureProfile<TAction>(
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
      (other is TouchGestureProfile<TAction> &&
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
class TouchScopedGesture<TAction> {
  const TouchScopedGesture({required this.scope, required this.gesture});

  final TouchGestureScope scope;
  final TouchGesture<TAction> gesture;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TouchScopedGesture<TAction> &&
          other.scope == scope &&
          other.gesture == gesture);

  @override
  int get hashCode => Object.hash(scope, gesture);
}

/// Outcome of executing a `switchGestureProfile` gesture on a config core.
@immutable
class TouchSwitchProfileResult<TAction> {
  const TouchSwitchProfileResult({
    required this.config,
    required this.switchedTo,
    required this.didSwitch,
    this.missingTargetProfileId,
  });

  final TouchGestureConfigCore<TAction> config;
  final TouchGestureProfile<TAction>? switchedTo;
  final bool didSwitch;
  final String? missingTargetProfileId;
}

/// Media-neutral versioned (`v: 1`) configuration core for customizable touch
/// gestures.
///
/// Invariants:
/// - `profiles.isNotEmpty` (always at least 1 profile).
/// - All profile IDs are unique.
/// - `activeProfileId` always matches a profile in `profiles`.
@immutable
class TouchGestureConfigCore<TAction> {
  factory TouchGestureConfigCore({
    required String activeProfileId,
    TouchGestureGlobalSettings settings = TouchGestureGlobalSettings.defaults,
    TouchGestureOrientationSet<TAction>? globalGestures,
    required List<TouchGestureProfile<TAction>> profiles,
    Map<String, Object?> unknownFields = const <String, Object?>{},
    String defaultProfileName = kDefaultTouchProfileName,
  }) {
    final List<TouchGestureProfile<TAction>> normalized =
        _normalizeProfiles<TAction>(
          profiles,
          defaultProfileName: defaultProfileName,
        );
    final bool hasActive = normalized.any(
      (TouchGestureProfile<TAction> p) => p.id == activeProfileId,
    );
    return TouchGestureConfigCore<TAction>._(
      activeProfileId: hasActive ? activeProfileId : normalized.first.id,
      settings: settings,
      globalGestures:
          globalGestures ?? TouchGestureOrientationSet.emptyOf<TAction>(),
      profiles: List<TouchGestureProfile<TAction>>.unmodifiable(normalized),
      unknownFields: _freezeMap(unknownFields),
    );
  }

  const TouchGestureConfigCore._({
    required this.activeProfileId,
    required this.settings,
    required this.globalGestures,
    required this.profiles,
    required this.unknownFields,
  });

  static const int currentVersion = kTouchGestureSchemaVersion;

  final String activeProfileId;
  final TouchGestureGlobalSettings settings;
  final TouchGestureOrientationSet<TAction> globalGestures;
  final List<TouchGestureProfile<TAction>> profiles;
  final Map<String, Object?> unknownFields;

  /// Guaranteed non-null active profile.
  TouchGestureProfile<TAction> get activeProfile =>
      profileById(activeProfileId) ?? profiles.first;

  bool get canDeleteProfile => profiles.length > 1;

  TouchGestureProfile<TAction>? profileById(String id) {
    for (final TouchGestureProfile<TAction> profile in profiles) {
      if (profile.id == id) return profile;
    }
    return null;
  }

  /// Effective gesture list for [orientation] (`globalGestures + profile`).
  List<TouchScopedGesture<TAction>> effectiveGesturesFor({
    String? profileId,
    required TouchOrientation orientation,
    bool enabledOnly = false,
  }) {
    final TouchGestureProfile<TAction> profile =
        (profileId != null ? profileById(profileId) : null) ?? activeProfile;
    final List<TouchScopedGesture<TAction>> out =
        <TouchScopedGesture<TAction>>[];
    for (final TouchGesture<TAction> g in globalGestures.gesturesFor(
      orientation,
    )) {
      if (!enabledOnly || g.enabled) {
        out.add(
          TouchScopedGesture<TAction>(
            scope: TouchGestureScope.global,
            gesture: g,
          ),
        );
      }
    }
    for (final TouchGesture<TAction> g in profile.gesturesFor(orientation)) {
      if (!enabledOnly || g.enabled) {
        out.add(
          TouchScopedGesture<TAction>(
            scope: TouchGestureScope.profile,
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
  TouchScopedGesture<TAction>? hitTestFirst(
    double nx,
    double ny, {
    String? profileId,
    required TouchOrientation orientation,
    TouchTrigger? trigger,
    bool enabledOnly = true,
  }) {
    final List<TouchGesture<TAction>> globals = globalGestures.gesturesFor(
      orientation,
    );
    for (int i = 0; i < globals.length; i++) {
      final TouchGesture<TAction> g = globals[i];
      if (enabledOnly && !g.enabled) continue;
      if (trigger != null && g.trigger != trigger) continue;
      if (g.area.containsPoint(nx, ny)) {
        return TouchScopedGesture<TAction>(
          scope: TouchGestureScope.global,
          gesture: g,
        );
      }
    }
    final TouchGestureProfile<TAction> profile =
        (profileId != null ? profileById(profileId) : null) ?? activeProfile;
    final List<TouchGesture<TAction>> locals = profile.gesturesFor(orientation);
    for (int i = 0; i < locals.length; i++) {
      final TouchGesture<TAction> g = locals[i];
      if (enabledOnly && !g.enabled) continue;
      if (trigger != null && g.trigger != trigger) continue;
      if (g.area.containsPoint(nx, ny)) {
        return TouchScopedGesture<TAction>(
          scope: TouchGestureScope.profile,
          gesture: g,
        );
      }
    }
    return null;
  }

  /// Returns all matching gestures at `(nx, ny)` in effective priority order.
  List<TouchScopedGesture<TAction>> hitTestAll(
    double nx,
    double ny, {
    String? profileId,
    required TouchOrientation orientation,
    TouchTrigger? trigger,
    bool enabledOnly = true,
  }) {
    final List<TouchScopedGesture<TAction>> out =
        <TouchScopedGesture<TAction>>[];
    for (final TouchScopedGesture<TAction> entry in effectiveGesturesFor(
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

  TouchGestureConfigCore<TAction> copyWith({
    String? activeProfileId,
    TouchGestureGlobalSettings? settings,
    TouchGestureOrientationSet<TAction>? globalGestures,
    List<TouchGestureProfile<TAction>>? profiles,
    Map<String, Object?>? unknownFields,
  }) => TouchGestureConfigCore<TAction>(
    activeProfileId: activeProfileId ?? this.activeProfileId,
    settings: settings ?? this.settings,
    globalGestures: globalGestures ?? this.globalGestures,
    profiles: profiles ?? this.profiles,
    unknownFields: unknownFields ?? this.unknownFields,
  );

  TouchGestureConfigCore<TAction> selectProfile(String profileId) {
    if (profileId == activeProfileId) return this;
    if (profileById(profileId) == null) return this;
    return copyWith(activeProfileId: profileId);
  }

  TouchGestureConfigCore<TAction> cycleActiveProfile() {
    if (profiles.length <= 1) return this;
    final int idx = profiles.indexWhere(
      (TouchGestureProfile<TAction> p) => p.id == activeProfileId,
    );
    final int nextIdx = (idx + 1) % profiles.length;
    return copyWith(activeProfileId: profiles[nextIdx].id);
  }

  /// Resolves a profile-switching gesture safely.
  ///
  /// Missing target profiles degrade to a safe no-op with
  /// [TouchSwitchProfileResult.missingTargetProfileId] populated.
  TouchSwitchProfileResult<TAction> resolveSwitchProfileAction(
    TouchGesture<TAction> gesture, {
    required bool Function(TAction action) isSwitchProfileAction,
  }) {
    if (!isSwitchProfileAction(gesture.action)) {
      return TouchSwitchProfileResult<TAction>(
        config: this,
        switchedTo: null,
        didSwitch: false,
      );
    }
    final Object? modeRaw = gesture.params[TouchParamKeys.mode];
    final TouchSwitchProfileMode mode = TouchSwitchProfileMode.fromWire(
      modeRaw is String ? modeRaw : null,
    );
    if (mode == TouchSwitchProfileMode.cycle) {
      if (profiles.length <= 1) {
        return TouchSwitchProfileResult<TAction>(
          config: this,
          switchedTo: activeProfile,
          didSwitch: false,
        );
      }
      final TouchGestureConfigCore<TAction> next = cycleActiveProfile();
      return TouchSwitchProfileResult<TAction>(
        config: next,
        switchedTo: next.activeProfile,
        didSwitch: next.activeProfileId != activeProfileId,
      );
    }
    final Object? rawTarget = gesture.params[TouchParamKeys.targetProfileId];
    final String? targetId = rawTarget is String && rawTarget.trim().isNotEmpty
        ? rawTarget.trim()
        : null;
    final TouchGestureProfile<TAction>? target = targetId != null
        ? profileById(targetId)
        : null;
    if (target == null) {
      return TouchSwitchProfileResult<TAction>(
        config: this,
        switchedTo: null,
        didSwitch: false,
        missingTargetProfileId: targetId ?? '',
      );
    }
    final TouchGestureConfigCore<TAction> next = selectProfile(target.id);
    return TouchSwitchProfileResult<TAction>(
      config: next,
      switchedTo: target,
      didSwitch: next.activeProfileId != activeProfileId,
    );
  }

  TouchGestureConfigCore<TAction> createProfile({
    required String name,
    String? id,
    List<TouchGesture<TAction>> landscape = const <TouchGesture<Never>>[],
    List<TouchGesture<TAction>> portrait = const <TouchGesture<Never>>[],
    bool activate = false,
    String defaultProfileName = kDefaultTouchProfileName,
  }) {
    final String cleanName = name.trim().isEmpty
        ? defaultProfileName
        : name.trim();
    final String uniqueId = _nextUniqueProfileId(id ?? _slugify(cleanName));
    final TouchGestureProfile<TAction> created = TouchGestureProfile<TAction>(
      id: uniqueId,
      name: cleanName,
      landscape: landscape,
      portrait: portrait,
    );
    return copyWith(
      activeProfileId: activate ? uniqueId : activeProfileId,
      profiles: <TouchGestureProfile<TAction>>[...profiles, created],
    );
  }

  TouchGestureConfigCore<TAction> renameProfile(
    String profileId,
    String newName,
  ) {
    final String trimmed = newName.trim();
    if (trimmed.isEmpty) return this;
    return _updateProfile(
      profileId,
      (TouchGestureProfile<TAction> p) => p.copyWith(name: trimmed),
    );
  }

  TouchGestureConfigCore<TAction> duplicateProfile(
    String sourceProfileId, {
    required String newName,
    String? newId,
    bool activate = false,
  }) {
    final TouchGestureProfile<TAction>? source = profileById(sourceProfileId);
    if (source == null) return this;
    final String uniqueId = _nextUniqueProfileId(newId ?? '${source.id}_copy');
    final TouchGestureProfile<TAction> dup = source.duplicate(
      newId: uniqueId,
      newName: newName.trim().isEmpty ? source.name : newName.trim(),
    );
    return copyWith(
      activeProfileId: activate ? uniqueId : activeProfileId,
      profiles: <TouchGestureProfile<TAction>>[...profiles, dup],
    );
  }

  /// Duplicates [sourceProfileId] mirrored horizontally.
  ///
  /// NEVER modifies [globalGestures]. Optionally flips `swipeLeft ↔ swipeRight`
  /// when [flipHorizontalSwipeDirections] is `true`, without ever flipping
  /// semantic actions.
  TouchGestureConfigCore<TAction> duplicateProfileMirroredHorizontally(
    String sourceProfileId, {
    required String newName,
    String? newId,
    bool flipHorizontalSwipeDirections = true,
    bool activate = false,
  }) {
    final TouchGestureProfile<TAction>? source = profileById(sourceProfileId);
    if (source == null) return this;
    final String uniqueId = _nextUniqueProfileId(
      newId ?? '${source.id}_mirrored',
    );
    final TouchGestureProfile<TAction> mirrored = source.mirrorHorizontally(
      newId: uniqueId,
      newName: newName.trim().isEmpty ? source.name : newName.trim(),
      flipHorizontalSwipeDirections: flipHorizontalSwipeDirections,
    );
    return copyWith(
      activeProfileId: activate ? uniqueId : activeProfileId,
      profiles: <TouchGestureProfile<TAction>>[...profiles, mirrored],
    );
  }

  TouchGestureConfigCore<TAction> copyOrientationLayout({
    required String profileId,
    required TouchOrientation from,
    required TouchOrientation to,
  }) => _updateProfile(
    profileId,
    (TouchGestureProfile<TAction> p) => p.copyLayout(from: from, to: to),
  );

  TouchGestureConfigCore<TAction> copyGlobalOrientationLayout({
    required TouchOrientation from,
    required TouchOrientation to,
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
  TouchGestureConfigCore<TAction> deleteProfile(String profileId) {
    if (profiles.length <= 1) return this;
    final int idx = profiles.indexWhere(
      (TouchGestureProfile<TAction> p) => p.id == profileId,
    );
    if (idx < 0) return this;
    final List<TouchGestureProfile<TAction>> remaining =
        <TouchGestureProfile<TAction>>[
          ...profiles.sublist(0, idx),
          ...profiles.sublist(idx + 1),
        ];
    final String nextActive = activeProfileId == profileId
        ? remaining[idx > 0 ? idx - 1 : 0].id
        : activeProfileId;
    return copyWith(activeProfileId: nextActive, profiles: remaining);
  }

  // ── Profile & global gesture CRUD ─────────────────────────────────────────

  TouchGestureConfigCore<TAction> addGesture({
    required String profileId,
    required TouchOrientation orientation,
    required TouchGesture<TAction> gesture,
  }) => _updateProfile(profileId, (TouchGestureProfile<TAction> p) {
    final List<TouchGesture<TAction>> list = <TouchGesture<TAction>>[
      ...p.gesturesFor(orientation),
      gesture,
    ];
    return p.withGestures(orientation, list);
  });

  TouchGestureConfigCore<TAction> updateGesture({
    required String profileId,
    required TouchOrientation orientation,
    required TouchGesture<TAction> gesture,
  }) => _updateProfile(profileId, (TouchGestureProfile<TAction> p) {
    final List<TouchGesture<TAction>> list = <TouchGesture<TAction>>[
      for (final TouchGesture<TAction> existing in p.gesturesFor(orientation))
        if (existing.id == gesture.id) gesture else existing,
    ];
    return p.withGestures(orientation, list);
  });

  TouchGestureConfigCore<TAction> removeGesture({
    required String profileId,
    required TouchOrientation orientation,
    required String gestureId,
  }) => _updateProfile(profileId, (TouchGestureProfile<TAction> p) {
    final List<TouchGesture<TAction>> list = <TouchGesture<TAction>>[
      for (final TouchGesture<TAction> existing in p.gesturesFor(orientation))
        if (existing.id != gestureId) existing,
    ];
    return p.withGestures(orientation, list);
  });

  TouchGestureConfigCore<TAction> setGestureEnabled({
    required String profileId,
    required TouchOrientation orientation,
    required String gestureId,
    required bool enabled,
  }) => _updateProfile(profileId, (TouchGestureProfile<TAction> p) {
    final List<TouchGesture<TAction>> list = <TouchGesture<TAction>>[
      for (final TouchGesture<TAction> existing in p.gesturesFor(orientation))
        if (existing.id == gestureId)
          existing.copyWith(enabled: enabled)
        else
          existing,
    ];
    return p.withGestures(orientation, list);
  });

  TouchGestureConfigCore<TAction> reorderGestures({
    required String profileId,
    required TouchOrientation orientation,
    required List<String> orderedGestureIds,
  }) => _updateProfile(profileId, (TouchGestureProfile<TAction> p) {
    final List<TouchGesture<TAction>> existing = p.gesturesFor(orientation);
    final Map<String, TouchGesture<TAction>> byId =
        <String, TouchGesture<TAction>>{
          for (final TouchGesture<TAction> g in existing) g.id: g,
        };
    final List<TouchGesture<TAction>> reordered = <TouchGesture<TAction>>[];
    final Set<String> seen = <String>{};
    for (final String id in orderedGestureIds) {
      final TouchGesture<TAction>? found = byId[id];
      if (found != null && seen.add(id)) {
        reordered.add(found);
      }
    }
    for (final TouchGesture<TAction> g in existing) {
      if (seen.add(g.id)) {
        reordered.add(g);
      }
    }
    return p.withGestures(orientation, reordered);
  });

  TouchGestureConfigCore<TAction> addGlobalGesture({
    required TouchOrientation orientation,
    required TouchGesture<TAction> gesture,
  }) => copyWith(
    globalGestures: globalGestures.withGestures(
      orientation,
      <TouchGesture<TAction>>[
        ...globalGestures.gesturesFor(orientation),
        gesture,
      ],
    ),
  );

  TouchGestureConfigCore<TAction> updateGlobalGesture({
    required TouchOrientation orientation,
    required TouchGesture<TAction> gesture,
  }) => copyWith(
    globalGestures: globalGestures
        .withGestures(orientation, <TouchGesture<TAction>>[
          for (final TouchGesture<TAction> existing
              in globalGestures.gesturesFor(orientation))
            if (existing.id == gesture.id) gesture else existing,
        ]),
  );

  TouchGestureConfigCore<TAction> removeGlobalGesture({
    required TouchOrientation orientation,
    required String gestureId,
  }) => copyWith(
    globalGestures: globalGestures
        .withGestures(orientation, <TouchGesture<TAction>>[
          for (final TouchGesture<TAction> existing
              in globalGestures.gesturesFor(orientation))
            if (existing.id != gestureId) existing,
        ]),
  );

  TouchGestureConfigCore<TAction> setGlobalGestureEnabled({
    required TouchOrientation orientation,
    required String gestureId,
    required bool enabled,
  }) => copyWith(
    globalGestures: globalGestures
        .withGestures(orientation, <TouchGesture<TAction>>[
          for (final TouchGesture<TAction> existing
              in globalGestures.gesturesFor(orientation))
            if (existing.id == gestureId)
              existing.copyWith(enabled: enabled)
            else
              existing,
        ]),
  );

  TouchGestureConfigCore<TAction> _updateProfile(
    String profileId,
    TouchGestureProfile<TAction> Function(TouchGestureProfile<TAction> profile)
    update,
  ) {
    bool changed = false;
    final List<TouchGestureProfile<TAction>> next =
        <TouchGestureProfile<TAction>>[];
    for (final TouchGestureProfile<TAction> profile in profiles) {
      if (profile.id == profileId) {
        next.add(update(profile));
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
      for (final TouchGestureProfile<TAction> p in profiles) p.id,
    };
    return _ensureUniqueId(seed.trim().isEmpty ? 'profile' : seed.trim(), used);
  }

  // ── Versioned JSON codec ──────────────────────────────────────────────────

  Map<String, Object?> toJsonWith(
    String Function(TAction action) actionToWire,
  ) => <String, Object?>{
    ..._deepCloneMap(unknownFields),
    'v': currentVersion,
    'activeProfileId': activeProfileId,
    'settings': settings.toJson(),
    'globalGestures': globalGestures.toJsonWith(actionToWire),
    'profiles': <Map<String, Object?>>[
      for (final TouchGestureProfile<TAction> p in profiles)
        p.toJsonWith(actionToWire),
    ],
  };

  String encodeWith(String Function(TAction action) actionToWire) =>
      jsonEncode(toJsonWith(actionToWire));

  /// Returns `null` when [raw] is empty, invalid JSON, or not a JSON object.
  ///
  /// Preserves unknown fields and unknown gesture maps (for forward
  /// compatibility across versions/backups) and enforces all invariants.
  static TouchGestureConfigCore<TAction>? tryDecodeWith<TAction>(
    String raw, {
    required TAction? Function(String? wire) actionFromWire,
    String defaultProfileName = kDefaultTouchProfileName,
    double minFreeRectSpan = kTouchMinFreeRectSpan,
  }) {
    if (raw.trim().isEmpty) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return null;
    }
    if (decoded is! Map) return null;
    final TouchGestureGlobalSettings settings =
        TouchGestureGlobalSettings.fromJson(decoded['settings']);
    final TouchGestureOrientationSet<TAction> globalGestures =
        TouchGestureOrientationSet.fromJsonWith<TAction>(
          decoded['globalGestures'],
          actionFromWire: actionFromWire,
          minFreeRectSpan: minFreeRectSpan,
        );
    final List<TouchGestureProfile<TAction>> parsedProfiles =
        <TouchGestureProfile<TAction>>[];
    final Object? profilesRaw = decoded['profiles'];
    if (profilesRaw is List) {
      for (final Object? entry in profilesRaw) {
        final TouchGestureProfile<TAction>? profile =
            TouchGestureProfile.tryFromJsonWith<TAction>(
              entry,
              actionFromWire: actionFromWire,
              minFreeRectSpan: minFreeRectSpan,
            );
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
    return TouchGestureConfigCore<TAction>(
      activeProfileId: activeId,
      settings: settings,
      globalGestures: globalGestures,
      profiles: parsedProfiles,
      unknownFields: unknown,
      defaultProfileName: defaultProfileName,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TouchGestureConfigCore<TAction> &&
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

({List<TouchGesture<TAction>> known, List<Map<String, Object?>> unknown})
_parseGestureList<TAction>(
  Object? raw, {
  required TAction? Function(String? wire) actionFromWire,
  required double minFreeRectSpan,
}) {
  final List<TouchGesture<TAction>> known = <TouchGesture<TAction>>[];
  final List<Map<String, Object?>> unknown = <Map<String, Object?>>[];
  if (raw is! List) return (known: known, unknown: unknown);
  for (final Object? entry in raw) {
    final TouchGesture<TAction>? parsed = TouchGesture.tryFromJsonWith<TAction>(
      entry,
      actionFromWire: actionFromWire,
      minFreeRectSpan: minFreeRectSpan,
    );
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

List<TouchGestureProfile<TAction>> _normalizeProfiles<TAction>(
  List<TouchGestureProfile<TAction>> input, {
  required String defaultProfileName,
}) {
  if (input.isEmpty) {
    return <TouchGestureProfile<TAction>>[
      TouchGestureProfile<TAction>(
        id: kDefaultTouchProfileId,
        name: defaultProfileName,
      ),
    ];
  }
  final Set<String> used = <String>{};
  final List<TouchGestureProfile<TAction>> out =
      <TouchGestureProfile<TAction>>[];
  for (final TouchGestureProfile<TAction> profile in input) {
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

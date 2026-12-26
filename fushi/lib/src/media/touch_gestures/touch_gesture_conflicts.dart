import 'package:meta/meta.dart';

import 'package:fushi/src/media/touch_gestures/touch_gesture_area.dart';
import 'package:fushi/src/media/touch_gestures/touch_gesture_config.dart';
import 'package:fushi/src/media/touch_gestures/touch_gesture_types.dart';

/// Diagnostic severity for touch gesture validation.
enum TouchDiagnosticSeverity {
  /// Hard conflict (Red): gestures directly compete and cannot both fire.
  error,

  /// Advisory warning (Amber): latency trade-off, platform limit, or dangling target.
  warning,
}

/// Specific diagnostic category emitted by [TouchGestureDiagnosticsCore].
enum TouchDiagnosticKind {
  /// Two overlapping gestures share the exact same trigger.
  sameTriggerOverlap,

  /// A continuous drag overlaps a discrete swipe on the same axis.
  continuousVsSwipeSameAxisOverlap,

  /// A `longPress` overlaps a `holdAndRelease` in the same orientation.
  longPressVsHoldAndReleaseOverlap,

  /// A gesture pairs an incompatible trigger kind with its action kind.
  incompatibleTriggerAction,

  /// Overlapping multi-tap triggers introduce `multiTapWindowMs` latency.
  multiTapLatency,

  /// Action is unavailable on the queried platform.
  platformUnavailableAction,

  /// `switchGestureProfile` (specific mode) points to a missing/deleted profile.
  danglingProfileTarget,
}

/// Immutable diagnostic finding produced by [TouchGestureDiagnosticsCore].
@immutable
class TouchGestureDiagnostic<TReason> {
  TouchGestureDiagnostic({
    required this.severity,
    required this.kind,
    required this.orientation,
    required this.profileId,
    required this.primaryGestureId,
    required this.primaryScope,
    this.secondaryGestureId,
    this.secondaryScope,
    List<NormalizedRect> intersections = const <NormalizedRect>[],
    this.latencyWindowMs,
    this.platform,
    this.unavailableReason,
    this.missingTargetProfileId,
  }) : intersections = List<NormalizedRect>.unmodifiable(intersections);

  final TouchDiagnosticSeverity severity;
  final TouchDiagnosticKind kind;
  final TouchOrientation orientation;
  final String? profileId;
  final String primaryGestureId;
  final TouchGestureScope primaryScope;
  final String? secondaryGestureId;
  final TouchGestureScope? secondaryScope;
  final List<NormalizedRect> intersections;
  final int? latencyWindowMs;
  final TouchPlatform? platform;
  final TReason? unavailableReason;
  final String? missingTargetProfileId;

  bool get isError => severity == TouchDiagnosticSeverity.error;
  bool get isWarning => severity == TouchDiagnosticSeverity.warning;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! TouchGestureDiagnostic<TReason>) return false;
    if (severity != other.severity ||
        kind != other.kind ||
        orientation != other.orientation ||
        profileId != other.profileId ||
        primaryGestureId != other.primaryGestureId ||
        primaryScope != other.primaryScope ||
        secondaryGestureId != other.secondaryGestureId ||
        secondaryScope != other.secondaryScope ||
        latencyWindowMs != other.latencyWindowMs ||
        platform != other.platform ||
        unavailableReason != other.unavailableReason ||
        missingTargetProfileId != other.missingTargetProfileId ||
        intersections.length != other.intersections.length) {
      return false;
    }
    for (int i = 0; i < intersections.length; i++) {
      if (intersections[i] != other.intersections[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    severity,
    kind,
    orientation,
    profileId,
    primaryGestureId,
    primaryScope,
    secondaryGestureId,
    secondaryScope,
    Object.hashAll(intersections),
    latencyWindowMs,
    platform,
    unavailableReason,
    missingTargetProfileId,
  );

  @override
  String toString() =>
      'TouchGestureDiagnostic(${severity.name}, ${kind.name}, '
      'orientation: ${orientation.wire}, profile: $profileId, '
      'primary: $primaryGestureId, secondary: $secondaryGestureId, '
      'intersections: $intersections)';
}

/// Pure conflict, latency, compatibility, dangling-target, and anti-lockout engine.
abstract final class TouchGestureDiagnosticsCore {
  /// Evaluates effective enabled gestures (`globalGestures + profile`) for a
  /// single [orientation] and [platform].
  static List<TouchGestureDiagnostic<TReason>>
  analyzeOrientation<TAction, TReason>({
    required TouchGestureConfigCore<TAction> config,
    String? profileId,
    required TouchOrientation orientation,
    required TouchPlatform platform,
    required bool Function(TouchTrigger trigger, TAction action)
    isTriggerCompatible,
    required TReason? Function(TAction action, TouchPlatform platform)
    unavailableReason,
    required bool Function(TAction action) isSwitchProfileAction,
  }) {
    final TouchGestureProfile<TAction> profile =
        (profileId != null ? config.profileById(profileId) : null) ??
        config.activeProfile;
    final List<TouchScopedGesture<TAction>> effective = config
        .effectiveGesturesFor(
          profileId: profile.id,
          orientation: orientation,
          enabledOnly: true,
        );
    final List<TouchGestureDiagnostic<TReason>> out =
        <TouchGestureDiagnostic<TReason>>[];

    // Per-gesture checks.
    for (final TouchScopedGesture<TAction> scoped in effective) {
      final TouchGesture<TAction> g = scoped.gesture;
      if (!isTriggerCompatible(g.trigger, g.action)) {
        out.add(
          TouchGestureDiagnostic<TReason>(
            severity: TouchDiagnosticSeverity.error,
            kind: TouchDiagnosticKind.incompatibleTriggerAction,
            orientation: orientation,
            profileId: profile.id,
            primaryGestureId: g.id,
            primaryScope: scoped.scope,
          ),
        );
      }

      final TReason? reason = unavailableReason(g.action, platform);
      if (reason != null) {
        out.add(
          TouchGestureDiagnostic<TReason>(
            severity: TouchDiagnosticSeverity.warning,
            kind: TouchDiagnosticKind.platformUnavailableAction,
            orientation: orientation,
            profileId: profile.id,
            primaryGestureId: g.id,
            primaryScope: scoped.scope,
            platform: platform,
            unavailableReason: reason,
          ),
        );
      }

      if (isSwitchProfileAction(g.action)) {
        final Object? modeRaw = g.params[TouchParamKeys.mode];
        final TouchSwitchProfileMode mode = TouchSwitchProfileMode.fromWire(
          modeRaw is String ? modeRaw : null,
        );
        if (mode == TouchSwitchProfileMode.specific) {
          final Object? rawTarget = g.params[TouchParamKeys.targetProfileId];
          final String? targetId =
              rawTarget is String && rawTarget.trim().isNotEmpty
              ? rawTarget.trim()
              : null;
          if (targetId == null || config.profileById(targetId) == null) {
            out.add(
              TouchGestureDiagnostic<TReason>(
                severity: TouchDiagnosticSeverity.warning,
                kind: TouchDiagnosticKind.danglingProfileTarget,
                orientation: orientation,
                profileId: profile.id,
                primaryGestureId: g.id,
                primaryScope: scoped.scope,
                missingTargetProfileId: targetId ?? '',
              ),
            );
          }
        }
      }
    }

    // Pairwise overlap checks.
    for (int i = 0; i < effective.length; i++) {
      final TouchScopedGesture<TAction> a = effective[i];
      for (int j = i + 1; j < effective.length; j++) {
        final TouchScopedGesture<TAction> b = effective[j];
        final _PairClassification? pair = _classifyTriggerPair(
          a.gesture.trigger,
          b.gesture.trigger,
        );
        if (pair == null) continue;
        final List<NormalizedRect> intersections = a.gesture.area
            .intersectionsWith(b.gesture.area);
        if (intersections.isEmpty) continue;
        out.add(
          TouchGestureDiagnostic<TReason>(
            severity: pair.severity,
            kind: pair.kind,
            orientation: orientation,
            profileId: profile.id,
            primaryGestureId: a.gesture.id,
            primaryScope: a.scope,
            secondaryGestureId: b.gesture.id,
            secondaryScope: b.scope,
            intersections: intersections,
            latencyWindowMs: pair.kind == TouchDiagnosticKind.multiTapLatency
                ? config.settings.multiTapWindowMs
                : null,
          ),
        );
      }
    }

    return out;
  }

  /// Evaluates global gesture(s) against **every** saved profile (including
  /// inactive ones) for [orientation] and [platform].
  static List<TouchGestureDiagnostic<TReason>>
  analyzeGlobalGestureAcrossAllProfiles<TAction, TReason>({
    required TouchGestureConfigCore<TAction> config,
    required TouchOrientation orientation,
    required TouchPlatform platform,
    String? focusGlobalGestureId,
    required bool Function(TouchTrigger trigger, TAction action)
    isTriggerCompatible,
    required TReason? Function(TAction action, TouchPlatform platform)
    unavailableReason,
    required bool Function(TAction action) isSwitchProfileAction,
  }) {
    final List<TouchGestureDiagnostic<TReason>> out =
        <TouchGestureDiagnostic<TReason>>[];
    final Set<String> seenGlobalSelfKeys = <String>{};

    for (final TouchGestureProfile<TAction> profile in config.profiles) {
      final List<TouchGestureDiagnostic<TReason>> profileDiags =
          analyzeOrientation<TAction, TReason>(
            config: config,
            profileId: profile.id,
            orientation: orientation,
            platform: platform,
            isTriggerCompatible: isTriggerCompatible,
            unavailableReason: unavailableReason,
            isSwitchProfileAction: isSwitchProfileAction,
          );
      for (final TouchGestureDiagnostic<TReason> diag in profileDiags) {
        final bool involvesGlobal =
            diag.primaryScope == TouchGestureScope.global ||
            diag.secondaryScope == TouchGestureScope.global;
        if (!involvesGlobal) continue;
        if (focusGlobalGestureId != null) {
          final bool matchesFocus =
              (diag.primaryScope == TouchGestureScope.global &&
                  diag.primaryGestureId == focusGlobalGestureId) ||
              (diag.secondaryScope == TouchGestureScope.global &&
                  diag.secondaryGestureId == focusGlobalGestureId);
          if (!matchesFocus) continue;
        }
        final bool isGlobalOnly =
            diag.primaryScope == TouchGestureScope.global &&
            (diag.secondaryScope == null ||
                diag.secondaryScope == TouchGestureScope.global);
        if (isGlobalOnly) {
          final String key =
              '${diag.kind.name}|${diag.primaryGestureId}|'
              '${diag.secondaryGestureId ?? ''}|${diag.orientation.wire}';
          if (!seenGlobalSelfKeys.add(key)) continue;
        }
        out.add(diag);
      }
    }
    return out;
  }

  /// Evaluates every profile across both orientations.
  static List<TouchGestureDiagnostic<TReason>> analyzeConfig<TAction, TReason>({
    required TouchGestureConfigCore<TAction> config,
    required TouchPlatform platform,
    required bool Function(TouchTrigger trigger, TAction action)
    isTriggerCompatible,
    required TReason? Function(TAction action, TouchPlatform platform)
    unavailableReason,
    required bool Function(TAction action) isSwitchProfileAction,
  }) {
    final List<TouchGestureDiagnostic<TReason>> out =
        <TouchGestureDiagnostic<TReason>>[];
    for (final TouchGestureProfile<TAction> profile in config.profiles) {
      for (final TouchOrientation orientation in TouchOrientation.values) {
        out.addAll(
          analyzeOrientation<TAction, TReason>(
            config: config,
            profileId: profile.id,
            orientation: orientation,
            platform: platform,
            isTriggerCompatible: isTriggerCompatible,
            unavailableReason: unavailableReason,
            isSwitchProfileAction: isSwitchProfileAction,
          ),
        );
      }
    }
    return out;
  }

  static _PairClassification? _classifyTriggerPair(
    TouchTrigger a,
    TouchTrigger b,
  ) {
    // 1. Exact same trigger overlapping -> Red error.
    if (a == b) {
      return const _PairClassification(
        TouchDiagnosticSeverity.error,
        TouchDiagnosticKind.sameTriggerOverlap,
      );
    }

    // 2. Continuous drag vs discrete swipe on same axis -> Red error.
    final bool continuousVsSwipeSameAxis =
        a.axis != TouchAxis.none &&
        a.axis == b.axis &&
        ((a.isContinuousDrag && b.isDiscreteSwipe) ||
            (b.isContinuousDrag && a.isDiscreteSwipe));
    if (continuousVsSwipeSameAxis) {
      return const _PairClassification(
        TouchDiagnosticSeverity.error,
        TouchDiagnosticKind.continuousVsSwipeSameAxisOverlap,
      );
    }

    // 3. longPress vs holdAndRelease overlapping -> Red error.
    if ((a == TouchTrigger.longPress && b == TouchTrigger.holdAndRelease) ||
        (a == TouchTrigger.holdAndRelease && b == TouchTrigger.longPress)) {
      return const _PairClassification(
        TouchDiagnosticSeverity.error,
        TouchDiagnosticKind.longPressVsHoldAndReleaseOverlap,
      );
    }

    // 4. Multi-tap family (different tap counts) overlapping -> Amber latency warning.
    if (a.isMultiTapFamily && b.isMultiTapFamily) {
      return const _PairClassification(
        TouchDiagnosticSeverity.warning,
        TouchDiagnosticKind.multiTapLatency,
      );
    }

    // Opposite discrete swipes and perpendicular axes do NOT conflict.
    return null;
  }
}

/// Shared anti-lockout predicate: whether at least one enabled effective
/// gesture (`globalGestures + profile`) satisfies [isTargetAction] with a
/// compatible trigger.
bool hasEffectiveActionGesture<TAction>(
  TouchGestureConfigCore<TAction> config, {
  String? profileId,
  required TouchOrientation orientation,
  required bool Function(TAction action) isTargetAction,
  required bool Function(TouchTrigger trigger, TAction action)
  isTriggerCompatible,
}) {
  final List<TouchGesture<TAction>> globals = config.globalGestures.gesturesFor(
    orientation,
  );
  for (int i = 0; i < globals.length; i++) {
    final TouchGesture<TAction> g = globals[i];
    if (g.enabled &&
        isTargetAction(g.action) &&
        isTriggerCompatible(g.trigger, g.action)) {
      return true;
    }
  }
  final TouchGestureProfile<TAction> profile =
      (profileId != null ? config.profileById(profileId) : null) ??
      config.activeProfile;
  final List<TouchGesture<TAction>> locals = profile.gesturesFor(orientation);
  for (int i = 0; i < locals.length; i++) {
    final TouchGesture<TAction> g = locals[i];
    if (g.enabled &&
        isTargetAction(g.action) &&
        isTriggerCompatible(g.trigger, g.action)) {
      return true;
    }
  }
  return false;
}

@immutable
class _PairClassification {
  const _PairClassification(this.severity, this.kind);

  final TouchDiagnosticSeverity severity;
  final TouchDiagnosticKind kind;
}

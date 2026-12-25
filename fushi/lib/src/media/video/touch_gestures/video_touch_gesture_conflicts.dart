import 'package:meta/meta.dart';

import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_area.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_catalog.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_config.dart';

/// Diagnostic severity for touch gesture validation.
enum VideoTouchDiagnosticSeverity {
  /// Hard conflict (Red): gestures directly compete and cannot both fire.
  error,

  /// Advisory warning (Amber): latency trade-off, platform limit, or dangling target.
  warning,
}

/// Specific diagnostic category emitted by [VideoTouchGestureDiagnostics].
enum VideoTouchDiagnosticKind {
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

/// Immutable diagnostic finding produced by [VideoTouchGestureDiagnostics].
@immutable
class VideoTouchGestureDiagnostic {
  VideoTouchGestureDiagnostic({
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

  final VideoTouchDiagnosticSeverity severity;
  final VideoTouchDiagnosticKind kind;
  final VideoTouchOrientation orientation;
  final String? profileId;
  final String primaryGestureId;
  final VideoTouchGestureScope primaryScope;
  final String? secondaryGestureId;
  final VideoTouchGestureScope? secondaryScope;
  final List<NormalizedRect> intersections;
  final int? latencyWindowMs;
  final VideoTouchPlatform? platform;
  final VideoTouchPlatformUnavailableReason? unavailableReason;
  final String? missingTargetProfileId;

  bool get isError => severity == VideoTouchDiagnosticSeverity.error;
  bool get isWarning => severity == VideoTouchDiagnosticSeverity.warning;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! VideoTouchGestureDiagnostic) return false;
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
      'VideoTouchGestureDiagnostic(${severity.name}, ${kind.name}, '
      'orientation: ${orientation.wire}, profile: $profileId, '
      'primary: $primaryGestureId, secondary: $secondaryGestureId, '
      'intersections: $intersections)';
}

/// Pure conflict, latency, compatibility, dangling-target, and anti-lockout engine.
abstract final class VideoTouchGestureDiagnostics {
  /// Evaluates effective enabled gestures (`globalGestures + profile`) for a
  /// single [orientation] and [platform].
  static List<VideoTouchGestureDiagnostic> analyzeOrientation({
    required VideoTouchGestureConfig config,
    String? profileId,
    required VideoTouchOrientation orientation,
    required VideoTouchPlatform platform,
  }) {
    final VideoTouchGestureProfile profile =
        (profileId != null ? config.profileById(profileId) : null) ??
        config.activeProfile;
    final List<VideoTouchScopedGesture> effective = config.effectiveGesturesFor(
      profileId: profile.id,
      orientation: orientation,
      enabledOnly: true,
    );
    final List<VideoTouchGestureDiagnostic> out =
        <VideoTouchGestureDiagnostic>[];

    // Per-gesture checks.
    for (final VideoTouchScopedGesture scoped in effective) {
      final VideoTouchGesture g = scoped.gesture;
      if (!isTriggerCompatibleWithAction(g.trigger, g.action)) {
        out.add(
          VideoTouchGestureDiagnostic(
            severity: VideoTouchDiagnosticSeverity.error,
            kind: VideoTouchDiagnosticKind.incompatibleTriggerAction,
            orientation: orientation,
            profileId: profile.id,
            primaryGestureId: g.id,
            primaryScope: scoped.scope,
          ),
        );
      }

      final VideoTouchPlatformUnavailableReason? reason =
          videoTouchActionUnavailableReason(g.action, platform);
      if (reason != null) {
        out.add(
          VideoTouchGestureDiagnostic(
            severity: VideoTouchDiagnosticSeverity.warning,
            kind: VideoTouchDiagnosticKind.platformUnavailableAction,
            orientation: orientation,
            profileId: profile.id,
            primaryGestureId: g.id,
            primaryScope: scoped.scope,
            platform: platform,
            unavailableReason: reason,
          ),
        );
      }

      if (g.action == VideoTouchAction.switchGestureProfile &&
          g.switchProfileModeParam == VideoTouchSwitchProfileMode.specific) {
        final String? targetId = g.targetProfileIdParam;
        if (targetId == null || config.profileById(targetId) == null) {
          out.add(
            VideoTouchGestureDiagnostic(
              severity: VideoTouchDiagnosticSeverity.warning,
              kind: VideoTouchDiagnosticKind.danglingProfileTarget,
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

    // Pairwise overlap checks.
    for (int i = 0; i < effective.length; i++) {
      final VideoTouchScopedGesture a = effective[i];
      for (int j = i + 1; j < effective.length; j++) {
        final VideoTouchScopedGesture b = effective[j];
        final _PairClassification? pair = _classifyTriggerPair(
          a.gesture.trigger,
          b.gesture.trigger,
        );
        if (pair == null) continue;
        final List<NormalizedRect> intersections = a.gesture.area
            .intersectionsWith(b.gesture.area);
        if (intersections.isEmpty) continue;
        out.add(
          VideoTouchGestureDiagnostic(
            severity: pair.severity,
            kind: pair.kind,
            orientation: orientation,
            profileId: profile.id,
            primaryGestureId: a.gesture.id,
            primaryScope: a.scope,
            secondaryGestureId: b.gesture.id,
            secondaryScope: b.scope,
            intersections: intersections,
            latencyWindowMs:
                pair.kind == VideoTouchDiagnosticKind.multiTapLatency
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
  static List<VideoTouchGestureDiagnostic>
  analyzeGlobalGestureAcrossAllProfiles({
    required VideoTouchGestureConfig config,
    required VideoTouchOrientation orientation,
    required VideoTouchPlatform platform,
    String? focusGlobalGestureId,
  }) {
    final List<VideoTouchGestureDiagnostic> out =
        <VideoTouchGestureDiagnostic>[];
    final Set<String> seenGlobalSelfKeys = <String>{};

    for (final VideoTouchGestureProfile profile in config.profiles) {
      final List<VideoTouchGestureDiagnostic> profileDiags = analyzeOrientation(
        config: config,
        profileId: profile.id,
        orientation: orientation,
        platform: platform,
      );
      for (final VideoTouchGestureDiagnostic diag in profileDiags) {
        final bool involvesGlobal =
            diag.primaryScope == VideoTouchGestureScope.global ||
            diag.secondaryScope == VideoTouchGestureScope.global;
        if (!involvesGlobal) continue;
        if (focusGlobalGestureId != null) {
          final bool matchesFocus =
              (diag.primaryScope == VideoTouchGestureScope.global &&
                  diag.primaryGestureId == focusGlobalGestureId) ||
              (diag.secondaryScope == VideoTouchGestureScope.global &&
                  diag.secondaryGestureId == focusGlobalGestureId);
          if (!matchesFocus) continue;
        }
        // Deduplicate global-only diagnostics across profiles.
        final bool isGlobalOnly =
            diag.primaryScope == VideoTouchGestureScope.global &&
            (diag.secondaryScope == null ||
                diag.secondaryScope == VideoTouchGestureScope.global);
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
  static List<VideoTouchGestureDiagnostic> analyzeConfig({
    required VideoTouchGestureConfig config,
    required VideoTouchPlatform platform,
  }) {
    final List<VideoTouchGestureDiagnostic> out =
        <VideoTouchGestureDiagnostic>[];
    for (final VideoTouchGestureProfile profile in config.profiles) {
      for (final VideoTouchOrientation orientation
          in VideoTouchOrientation.values) {
        out.addAll(
          analyzeOrientation(
            config: config,
            profileId: profile.id,
            orientation: orientation,
            platform: platform,
          ),
        );
      }
    }
    return out;
  }

  static _PairClassification? _classifyTriggerPair(
    VideoTouchTrigger a,
    VideoTouchTrigger b,
  ) {
    // 1. Exact same trigger overlapping -> Red error.
    if (a == b) {
      return const _PairClassification(
        VideoTouchDiagnosticSeverity.error,
        VideoTouchDiagnosticKind.sameTriggerOverlap,
      );
    }

    // 2. Continuous drag vs discrete swipe on same axis -> Red error.
    final bool continuousVsSwipeSameAxis =
        a.axis != VideoTouchAxis.none &&
        a.axis == b.axis &&
        ((a.isContinuousDrag && b.isDiscreteSwipe) ||
            (b.isContinuousDrag && a.isDiscreteSwipe));
    if (continuousVsSwipeSameAxis) {
      return const _PairClassification(
        VideoTouchDiagnosticSeverity.error,
        VideoTouchDiagnosticKind.continuousVsSwipeSameAxisOverlap,
      );
    }

    // 3. longPress vs holdAndRelease overlapping -> Red error.
    if ((a == VideoTouchTrigger.longPress &&
            b == VideoTouchTrigger.holdAndRelease) ||
        (a == VideoTouchTrigger.holdAndRelease &&
            b == VideoTouchTrigger.longPress)) {
      return const _PairClassification(
        VideoTouchDiagnosticSeverity.error,
        VideoTouchDiagnosticKind.longPressVsHoldAndReleaseOverlap,
      );
    }

    // 4. Multi-tap family (different tap counts) overlapping -> Amber latency warning.
    if (a.isMultiTapFamily && b.isMultiTapFamily) {
      return const _PairClassification(
        VideoTouchDiagnosticSeverity.warning,
        VideoTouchDiagnosticKind.multiTapLatency,
      );
    }

    // Opposite discrete swipes (swipeLeft + swipeRight, swipeUp + swipeDown)
    // and perpendicular axes do NOT conflict.
    return null;
  }
}

/// Anti-lockout guard: whether at least one enabled effective gesture
/// (`globalGestures + profile`) can toggle the player controls HUD.
bool hasControlsToggleGesture(
  VideoTouchGestureConfig config, {
  String? profileId,
  required VideoTouchOrientation orientation,
}) {
  final List<VideoTouchGesture> globals = config.globalGestures.gesturesFor(
    orientation,
  );
  for (int i = 0; i < globals.length; i++) {
    final VideoTouchGesture g = globals[i];
    if (g.enabled &&
        g.action == VideoTouchAction.toggleControls &&
        isTriggerCompatibleWithAction(g.trigger, g.action)) {
      return true;
    }
  }
  final VideoTouchGestureProfile profile =
      (profileId != null ? config.profileById(profileId) : null) ??
      config.activeProfile;
  final List<VideoTouchGesture> locals = profile.gesturesFor(orientation);
  for (int i = 0; i < locals.length; i++) {
    final VideoTouchGesture g = locals[i];
    if (g.enabled &&
        g.action == VideoTouchAction.toggleControls &&
        isTriggerCompatibleWithAction(g.trigger, g.action)) {
      return true;
    }
  }
  return false;
}

/// Whether the runtime player must arm an emergency HUD-reveal fallback.
bool needsEmergencyControlsFallback(
  VideoTouchGestureConfig config, {
  String? profileId,
  required VideoTouchOrientation orientation,
}) => !hasControlsToggleGesture(
  config,
  profileId: profileId,
  orientation: orientation,
);

@immutable
class _PairClassification {
  const _PairClassification(this.severity, this.kind);

  final VideoTouchDiagnosticSeverity severity;
  final VideoTouchDiagnosticKind kind;
}

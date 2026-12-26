export 'package:fushi/src/media/touch_gestures/touch_gesture_conflicts.dart'
    show TouchDiagnosticKind, TouchDiagnosticSeverity, TouchGestureDiagnostic;

import 'package:fushi/src/media/touch_gestures/touch_gesture_conflicts.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_catalog.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_config.dart';

/// Backwards-compatible aliases pointing to the neutral shared core.
typedef VideoTouchDiagnosticSeverity = TouchDiagnosticSeverity;
typedef VideoTouchDiagnosticKind = TouchDiagnosticKind;
typedef VideoTouchGestureDiagnostic =
    TouchGestureDiagnostic<VideoTouchPlatformUnavailableReason>;

bool _isVideoSwitchProfileAction(VideoTouchAction action) =>
    action == VideoTouchAction.switchGestureProfile;

bool _isVideoToggleControlsAction(VideoTouchAction action) =>
    action == VideoTouchAction.toggleControls;

/// Pure conflict, latency, compatibility, dangling-target, and anti-lockout
/// engine for Video touch gestures (delegates to [TouchGestureDiagnosticsCore]).
abstract final class VideoTouchGestureDiagnostics {
  static List<VideoTouchGestureDiagnostic> analyzeOrientation({
    required VideoTouchGestureConfig config,
    String? profileId,
    required VideoTouchOrientation orientation,
    required VideoTouchPlatform platform,
  }) =>
      TouchGestureDiagnosticsCore.analyzeOrientation<
        VideoTouchAction,
        VideoTouchPlatformUnavailableReason
      >(
        config: config.core,
        profileId: profileId,
        orientation: orientation,
        platform: platform,
        isTriggerCompatible: isTriggerCompatibleWithAction,
        unavailableReason: videoTouchActionUnavailableReason,
        isSwitchProfileAction: _isVideoSwitchProfileAction,
      );

  static List<VideoTouchGestureDiagnostic>
  analyzeGlobalGestureAcrossAllProfiles({
    required VideoTouchGestureConfig config,
    required VideoTouchOrientation orientation,
    required VideoTouchPlatform platform,
    String? focusGlobalGestureId,
  }) =>
      TouchGestureDiagnosticsCore.analyzeGlobalGestureAcrossAllProfiles<
        VideoTouchAction,
        VideoTouchPlatformUnavailableReason
      >(
        config: config.core,
        orientation: orientation,
        platform: platform,
        focusGlobalGestureId: focusGlobalGestureId,
        isTriggerCompatible: isTriggerCompatibleWithAction,
        unavailableReason: videoTouchActionUnavailableReason,
        isSwitchProfileAction: _isVideoSwitchProfileAction,
      );

  static List<VideoTouchGestureDiagnostic> analyzeConfig({
    required VideoTouchGestureConfig config,
    required VideoTouchPlatform platform,
  }) =>
      TouchGestureDiagnosticsCore.analyzeConfig<
        VideoTouchAction,
        VideoTouchPlatformUnavailableReason
      >(
        config: config.core,
        platform: platform,
        isTriggerCompatible: isTriggerCompatibleWithAction,
        unavailableReason: videoTouchActionUnavailableReason,
        isSwitchProfileAction: _isVideoSwitchProfileAction,
      );
}

/// Anti-lockout guard: whether at least one enabled effective gesture
/// (`globalGestures + profile`) can toggle the player controls HUD.
bool hasControlsToggleGesture(
  VideoTouchGestureConfig config, {
  String? profileId,
  required VideoTouchOrientation orientation,
}) => hasEffectiveActionGesture<VideoTouchAction>(
  config.core,
  profileId: profileId,
  orientation: orientation,
  isTargetAction: _isVideoToggleControlsAction,
  isTriggerCompatible: isTriggerCompatibleWithAction,
);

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

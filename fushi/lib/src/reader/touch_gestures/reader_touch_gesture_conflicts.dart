import 'package:fushi/src/media/touch_gestures/touch_gesture_conflicts.dart';
import 'package:fushi/src/media/touch_gestures/touch_gesture_types.dart';
import 'package:fushi/src/reader/touch_gestures/reader_touch_gesture_catalog.dart';
import 'package:fushi/src/reader/touch_gestures/reader_touch_gesture_config.dart';

typedef ReaderTouchGestureDiagnostic =
    TouchGestureDiagnostic<ReaderTouchPlatformUnavailableReason>;

bool _isReaderSwitchProfileAction(ReaderTouchAction action) =>
    action == ReaderTouchAction.switchGestureProfile;

bool _isReaderToggleControlsAction(ReaderTouchAction action) =>
    action == ReaderTouchAction.toggleControls;

/// Pure conflict, latency, compatibility, dangling-target, and anti-lockout
/// engine for EPUB Reader & Audiobook touch gestures.
abstract final class ReaderTouchGestureDiagnostics {
  static List<ReaderTouchGestureDiagnostic> analyzeOrientation({
    required ReaderTouchGestureConfig config,
    String? profileId,
    required TouchOrientation orientation,
    required TouchPlatform platform,
  }) =>
      TouchGestureDiagnosticsCore.analyzeOrientation<
        ReaderTouchAction,
        ReaderTouchPlatformUnavailableReason
      >(
        config: config.core,
        profileId: profileId,
        orientation: orientation,
        platform: platform,
        isTriggerCompatible: isReaderTriggerCompatibleWithAction,
        unavailableReason: readerTouchActionUnavailableReason,
        isSwitchProfileAction: _isReaderSwitchProfileAction,
      );

  static List<ReaderTouchGestureDiagnostic>
  analyzeGlobalGestureAcrossAllProfiles({
    required ReaderTouchGestureConfig config,
    required TouchOrientation orientation,
    required TouchPlatform platform,
    String? focusGlobalGestureId,
  }) =>
      TouchGestureDiagnosticsCore.analyzeGlobalGestureAcrossAllProfiles<
        ReaderTouchAction,
        ReaderTouchPlatformUnavailableReason
      >(
        config: config.core,
        orientation: orientation,
        platform: platform,
        focusGlobalGestureId: focusGlobalGestureId,
        isTriggerCompatible: isReaderTriggerCompatibleWithAction,
        unavailableReason: readerTouchActionUnavailableReason,
        isSwitchProfileAction: _isReaderSwitchProfileAction,
      );

  static List<ReaderTouchGestureDiagnostic> analyzeConfig({
    required ReaderTouchGestureConfig config,
    required TouchPlatform platform,
  }) =>
      TouchGestureDiagnosticsCore.analyzeConfig<
        ReaderTouchAction,
        ReaderTouchPlatformUnavailableReason
      >(
        config: config.core,
        platform: platform,
        isTriggerCompatible: isReaderTriggerCompatibleWithAction,
        unavailableReason: readerTouchActionUnavailableReason,
        isSwitchProfileAction: _isReaderSwitchProfileAction,
      );
}

/// Anti-lockout guard: whether at least one enabled effective gesture
/// (`globalGestures + profile`) can toggle the reader controls chrome.
bool hasReaderControlsToggleGesture(
  ReaderTouchGestureConfig config, {
  String? profileId,
  required TouchOrientation orientation,
}) => hasEffectiveActionGesture<ReaderTouchAction>(
  config.core,
  profileId: profileId,
  orientation: orientation,
  isTargetAction: _isReaderToggleControlsAction,
  isTriggerCompatible: isReaderTriggerCompatibleWithAction,
);

/// Whether the reader runtime must arm an emergency chrome-reveal fallback.
///
/// When [hideToolbarsEnabled] is `true`, the Floating Ball already keeps Back,
/// Settings, and Show Toolbars reachable, so no emergency fallback is needed.
bool needsReaderEmergencyControlsFallback(
  ReaderTouchGestureConfig config, {
  String? profileId,
  required TouchOrientation orientation,
  bool hideToolbarsEnabled = false,
}) {
  if (hideToolbarsEnabled) return false;
  return !hasReaderControlsToggleGesture(
    config,
    profileId: profileId,
    orientation: orientation,
  );
}

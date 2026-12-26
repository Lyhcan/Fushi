import 'package:fushi/src/media/video/video_asbplayer_config.dart';
import 'package:fushi/src/utils/misc/playback_speed.dart'
    show snapVideoPlaybackSpeed;

import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_area.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_catalog.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_config.dart';

/// Stable profile ID for the built-in default touch gesture profile.
const String kDefaultVideoTouchProfileId = 'default';

/// Default domain-level profile name (English, UI layers may localize display).
const String kDefaultVideoTouchProfileName = 'Default';

/// Built-in presets and deterministic migration from legacy [VideoAsbplayerConfig].
abstract final class VideoTouchGesturePresets {
  /// Minimal empty preset (1 empty profile) to start building from scratch.
  ///
  /// Intentionally has no `toggleControls` gesture so anti-lockout diagnostics
  /// immediately flag that the emergency HUD fallback must be armed.
  static VideoTouchGestureConfig empty({
    String defaultProfileName = kDefaultVideoTouchProfileName,
  }) => VideoTouchGestureConfig(
    activeProfileId: kDefaultVideoTouchProfileId,
    settings: VideoTouchGestureGlobalSettings.defaults,
    globalGestures: VideoTouchGestureOrientationSet.emptyOf<VideoTouchAction>(),
    profiles: <VideoTouchGestureProfile>[
      VideoTouchGestureProfile(
        id: kDefaultVideoTouchProfileId,
        name: defaultProfileName,
      ),
    ],
    defaultProfileName: defaultProfileName,
  );

  /// Classic Fushi touch gestures translated into explicit editable rules for
  /// both `landscape` and `portrait`, including Hold & Release temporary speed
  /// with horizontal drag modulation enabled by default.
  static VideoTouchGestureConfig fushiDefault({
    String defaultProfileName = kDefaultVideoTouchProfileName,
  }) => migrateFromAsbplayerConfig(
    VideoAsbplayerConfig.defaults,
    defaultProfileName: defaultProfileName,
  );

  /// Deterministic migration from legacy [VideoAsbplayerConfig].
  ///
  /// Preserves:
  /// - `doubleTapSeekSeconds` (`0`, `3`, `5`, `10`, or `kDoubleTapSubtitle`)
  /// - `doubleTapTogglesPlayback`
  /// - `brightnessSwipeGesture`
  /// - `volumeSwipeGesture`
  /// - `longPressSpeed`
  /// - `dragSeekSensitivity`
  ///
  /// **BUG-3310:** NEVER reads `asb.tapTogglesPlayback` (desktop mouse click only).
  static VideoTouchGestureConfig migrateFromAsbplayerConfig(
    VideoAsbplayerConfig asb, {
    String defaultProfileName = kDefaultVideoTouchProfileName,
  }) {
    final List<VideoTouchGesture> landscape = _buildGestures(
      prefix: 'default_land',
      asb: asb,
    );
    final List<VideoTouchGesture> portrait = _buildGestures(
      prefix: 'default_port',
      asb: asb,
    );
    return VideoTouchGestureConfig(
      activeProfileId: kDefaultVideoTouchProfileId,
      settings: VideoTouchGestureGlobalSettings.defaults,
      globalGestures:
          VideoTouchGestureOrientationSet.emptyOf<VideoTouchAction>(),
      profiles: <VideoTouchGestureProfile>[
        VideoTouchGestureProfile(
          id: kDefaultVideoTouchProfileId,
          name: defaultProfileName,
          landscape: landscape,
          portrait: portrait,
        ),
      ],
      defaultProfileName: defaultProfileName,
    );
  }

  static List<VideoTouchGesture> _buildGestures({
    required String prefix,
    required VideoAsbplayerConfig asb,
  }) {
    final List<VideoTouchGesture> gestures = <VideoTouchGesture>[
      // 1. Single tap anywhere -> toggle controls HUD.
      VideoTouchGesture(
        id: '${prefix}_single_tap_controls',
        trigger: VideoTouchTrigger.singleTap,
        action: VideoTouchAction.toggleControls,
        area: VideoTouchGestureArea.fullScreen,
      ),
    ];

    // 2. Double tap (strictly respects BUG-3310: NEVER reads tapTogglesPlayback).
    final int doubleTapSeek = asb.doubleTapSeekSeconds;
    if (doubleTapSeek == 0) {
      if (asb.doubleTapTogglesPlayback) {
        gestures.add(
          VideoTouchGesture(
            id: '${prefix}_double_tap_play_pause',
            trigger: VideoTouchTrigger.doubleTap,
            action: VideoTouchAction.togglePlayPause,
            area: VideoTouchGestureArea.fullScreen,
          ),
        );
      }
    } else if (doubleTapSeek == VideoAsbplayerConfig.kDoubleTapSubtitle) {
      gestures.add(
        VideoTouchGesture(
          id: '${prefix}_double_tap_prev_subtitle',
          trigger: VideoTouchTrigger.doubleTap,
          action: VideoTouchAction.previousSubtitle,
          area: VideoTouchGestureArea.grid(
            rows: 1,
            cols: 3,
            cells: const <VideoTouchGridCell>[VideoTouchGridCell(0, 0)],
          ),
        ),
      );
      if (asb.doubleTapTogglesPlayback) {
        gestures.add(
          VideoTouchGesture(
            id: '${prefix}_double_tap_play_pause',
            trigger: VideoTouchTrigger.doubleTap,
            action: VideoTouchAction.togglePlayPause,
            area: VideoTouchGestureArea.grid(
              rows: 1,
              cols: 3,
              cells: const <VideoTouchGridCell>[VideoTouchGridCell(0, 1)],
            ),
          ),
        );
      }
      gestures.add(
        VideoTouchGesture(
          id: '${prefix}_double_tap_next_subtitle',
          trigger: VideoTouchTrigger.doubleTap,
          action: VideoTouchAction.nextSubtitle,
          area: VideoTouchGestureArea.grid(
            rows: 1,
            cols: 3,
            cells: const <VideoTouchGridCell>[VideoTouchGridCell(0, 2)],
          ),
        ),
      );
    } else {
      final int seconds = doubleTapSeek.clamp(1, 300);
      gestures.add(
        VideoTouchGesture(
          id: '${prefix}_double_tap_seek_back',
          trigger: VideoTouchTrigger.doubleTap,
          action: VideoTouchAction.seekBackward,
          area: VideoTouchGestureArea.grid(
            rows: 1,
            cols: 3,
            cells: const <VideoTouchGridCell>[VideoTouchGridCell(0, 0)],
          ),
          params: <String, Object?>{VideoTouchParamKeys.seconds: seconds},
        ),
      );
      if (asb.doubleTapTogglesPlayback) {
        gestures.add(
          VideoTouchGesture(
            id: '${prefix}_double_tap_play_pause',
            trigger: VideoTouchTrigger.doubleTap,
            action: VideoTouchAction.togglePlayPause,
            area: VideoTouchGestureArea.grid(
              rows: 1,
              cols: 3,
              cells: const <VideoTouchGridCell>[VideoTouchGridCell(0, 1)],
            ),
          ),
        );
      }
      gestures.add(
        VideoTouchGesture(
          id: '${prefix}_double_tap_seek_forward',
          trigger: VideoTouchTrigger.doubleTap,
          action: VideoTouchAction.seekForward,
          area: VideoTouchGestureArea.grid(
            rows: 1,
            cols: 3,
            cells: const <VideoTouchGridCell>[VideoTouchGridCell(0, 2)],
          ),
          params: <String, Object?>{VideoTouchParamKeys.seconds: seconds},
        ),
      );
    }

    // 3. Hold & Release anywhere -> temporary speed (with drag modulation on).
    gestures.add(
      VideoTouchGesture(
        id: '${prefix}_hold_temp_speed',
        trigger: VideoTouchTrigger.holdAndRelease,
        action: VideoTouchAction.temporarySpeed,
        area: VideoTouchGestureArea.fullScreen,
        params: <String, Object?>{
          VideoTouchParamKeys.speed: snapVideoPlaybackSpeed(asb.longPressSpeed),
          VideoTouchParamKeys.dragModulatesSpeed: true,
        },
      ),
    );

    // 4. Horizontal drag (Proposal A): top half -> scrub seek, bottom half ->
    //    Swipe-to-Lookup (1:1 left-right reading axis, zero red conflicts).
    gestures.add(
      VideoTouchGesture(
        id: '${prefix}_drag_seek',
        trigger: VideoTouchTrigger.dragHorizontal,
        action: VideoTouchAction.scrubSeek,
        area: VideoTouchGestureArea.grid(
          rows: 2,
          cols: 1,
          cells: const <VideoTouchGridCell>[VideoTouchGridCell(0, 0)],
        ),
        params: <String, Object?>{
          VideoTouchParamKeys.sensitivity: asb.dragSeekSensitivity.name,
        },
      ),
    );
    gestures.add(
      VideoTouchGesture(
        id: '${prefix}_drag_swipe_lookup',
        trigger: VideoTouchTrigger.dragHorizontal,
        action: VideoTouchAction.swipeToLookup,
        area: VideoTouchGestureArea.grid(
          rows: 2,
          cols: 1,
          cells: const <VideoTouchGridCell>[VideoTouchGridCell(1, 0)],
        ),
      ),
    );

    // 5. Left-half vertical drag -> brightness.
    if (asb.brightnessSwipeGesture) {
      gestures.add(
        VideoTouchGesture(
          id: '${prefix}_drag_brightness',
          trigger: VideoTouchTrigger.dragVertical,
          action: VideoTouchAction.adjustBrightness,
          area: VideoTouchGestureArea.grid(
            rows: 1,
            cols: 2,
            cells: const <VideoTouchGridCell>[VideoTouchGridCell(0, 0)],
          ),
          params: const <String, Object?>{VideoTouchParamKeys.sensitivity: 1.0},
        ),
      );
    }

    // 6. Right-half vertical drag -> volume.
    if (asb.volumeSwipeGesture) {
      gestures.add(
        VideoTouchGesture(
          id: '${prefix}_drag_volume',
          trigger: VideoTouchTrigger.dragVertical,
          action: VideoTouchAction.adjustVolume,
          area: VideoTouchGestureArea.grid(
            rows: 1,
            cols: 2,
            cells: const <VideoTouchGridCell>[VideoTouchGridCell(0, 1)],
          ),
          params: const <String, Object?>{VideoTouchParamKeys.sensitivity: 1.0},
        ),
      );
    }

    return gestures;
  }
}

/// Resolves persisted [rawJson] into a [VideoTouchGestureConfig], migrating
/// deterministically from [legacyAsbConfig] when unset or unparseable.
VideoTouchGestureConfig resolveVideoTouchGestureConfig({
  required String rawJson,
  required VideoAsbplayerConfig legacyAsbConfig,
  String defaultProfileName = kDefaultVideoTouchProfileName,
}) {
  final VideoTouchGestureConfig migrated =
      VideoTouchGesturePresets.migrateFromAsbplayerConfig(
        legacyAsbConfig,
        defaultProfileName: defaultProfileName,
      );
  if (rawJson.trim().isEmpty) return migrated;
  return VideoTouchGestureConfig.decode(
    rawJson,
    fallback: migrated,
    defaultProfileName: defaultProfileName,
  );
}

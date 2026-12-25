import 'package:fushi/src/media/video/touch_gestures/video_touch_gestures.dart';
import 'package:fushi/src/media/video/video_asbplayer_config.dart';
import 'package:fushi/src/media/video/video_horizontal_seek_gesture.dart';
import 'package:test/test.dart';

void main() {
  group('Built-in presets', () {
    test(
      'fushiDefault uses id "default", name "Default", zero red conflicts, and satisfies anti-lockout',
      () {
        final VideoTouchGestureConfig config =
            VideoTouchGesturePresets.fushiDefault();
        expect(config.activeProfileId, 'default');
        expect(config.activeProfile.name, 'Default');
        expect(config.profiles.length, 1);

        final VideoTouchGestureConfig customNamed =
            VideoTouchGesturePresets.fushiDefault(
              defaultProfileName: 'Standard',
            );
        expect(customNamed.activeProfile.name, 'Standard');

        for (final VideoTouchOrientation orientation
            in VideoTouchOrientation.values) {
          expect(
            hasControlsToggleGesture(config, orientation: orientation),
            isTrue,
          );
          final List<VideoTouchGestureDiagnostic> errors =
              VideoTouchGestureDiagnostics.analyzeOrientation(
                config: config,
                orientation: orientation,
                platform: VideoTouchPlatform.android,
              ).where((VideoTouchGestureDiagnostic d) => d.isError).toList();
          expect(errors, isEmpty);

          final VideoTouchGesture hold = config.activeProfile
              .gesturesFor(orientation)
              .singleWhere(
                (VideoTouchGesture g) =>
                    g.trigger == VideoTouchTrigger.holdAndRelease,
              );
          expect(hold.action, VideoTouchAction.temporarySpeed);
          expect(hold.holdSpeedParam, 2.0);
          expect(hold.dragModulatesSpeedParam, isTrue);

          final List<VideoTouchGesture> horiz = config.activeProfile
              .gesturesFor(orientation)
              .where(
                (VideoTouchGesture g) =>
                    g.trigger == VideoTouchTrigger.dragHorizontal,
              )
              .toList();
          expect(horiz.length, 2);
          expect(
            horiz.any(
              (VideoTouchGesture g) =>
                  g.action == VideoTouchAction.scrubSeek &&
                  g.area ==
                      VideoTouchGestureArea.grid(
                        rows: 2,
                        cols: 1,
                        cells: const <VideoTouchGridCell>[
                          VideoTouchGridCell(0, 0),
                        ],
                      ),
            ),
            isTrue,
          );
          expect(
            horiz.any(
              (VideoTouchGesture g) =>
                  g.action == VideoTouchAction.swipeToLookup &&
                  g.area ==
                      VideoTouchGestureArea.grid(
                        rows: 2,
                        cols: 1,
                        cells: const <VideoTouchGridCell>[
                          VideoTouchGridCell(1, 0),
                        ],
                      ),
            ),
            isTrue,
          );
        }
      },
    );

    test(
      'empty preset has 1 empty Default profile and arms emergency fallback',
      () {
        final VideoTouchGestureConfig config = VideoTouchGesturePresets.empty();
        expect(config.activeProfileId, 'default');
        expect(config.activeProfile.name, 'Default');
        expect(config.activeProfile.landscape, isEmpty);
        expect(config.activeProfile.portrait, isEmpty);
        expect(
          needsEmergencyControlsFallback(
            config,
            orientation: VideoTouchOrientation.landscape,
          ),
          isTrue,
        );
        expect(
          needsEmergencyControlsFallback(
            config,
            orientation: VideoTouchOrientation.portrait,
          ),
          isTrue,
        );
      },
    );
  });

  group('Legacy migration from VideoAsbplayerConfig', () {
    test(
      'BUG-3310: ignores desktop tapTogglesPlayback=false and preserves doubleTapTogglesPlayback=true',
      () {
        final VideoTouchGestureConfig migrated =
            VideoTouchGesturePresets.migrateFromAsbplayerConfig(
              VideoAsbplayerConfig.defaults.copyWith(
                tapTogglesPlayback: false,
                doubleTapTogglesPlayback: true,
                doubleTapSeekSeconds: 0,
              ),
            );
        final VideoTouchGesture doubleTap = migrated.activeProfile.landscape
            .singleWhere(
              (VideoTouchGesture g) => g.trigger == VideoTouchTrigger.doubleTap,
            );
        expect(doubleTap.action, VideoTouchAction.togglePlayPause);
        expect(doubleTap.area, VideoTouchGestureArea.fullScreen);
      },
    );

    test('migrates doubleTapSeekSeconds = 3 / 5 / 10 into 3-column zones', () {
      for (final int seconds in <int>[3, 5, 10]) {
        final VideoTouchGestureConfig migrated =
            VideoTouchGesturePresets.migrateFromAsbplayerConfig(
              VideoAsbplayerConfig.defaults.copyWith(
                doubleTapSeekSeconds: seconds,
                doubleTapTogglesPlayback: true,
              ),
            );
        final List<VideoTouchGesture> doubleTaps = migrated
            .activeProfile
            .landscape
            .where(
              (VideoTouchGesture g) => g.trigger == VideoTouchTrigger.doubleTap,
            )
            .toList();
        expect(doubleTaps.length, 3);
        expect(doubleTaps[0].action, VideoTouchAction.seekBackward);
        expect(doubleTaps[0].seekSecondsParam, seconds);
        expect(doubleTaps[1].action, VideoTouchAction.togglePlayPause);
        expect(doubleTaps[2].action, VideoTouchAction.seekForward);
        expect(doubleTaps[2].seekSecondsParam, seconds);
      }
    });

    test(
      'migrates doubleTapSeekSeconds = -1 (subtitle cue jump) and respects doubleTapTogglesPlayback=false',
      () {
        final VideoTouchGestureConfig migrated =
            VideoTouchGesturePresets.migrateFromAsbplayerConfig(
              VideoAsbplayerConfig.defaults.copyWith(
                doubleTapSeekSeconds: VideoAsbplayerConfig.kDoubleTapSubtitle,
                doubleTapTogglesPlayback: false,
              ),
            );
        final List<VideoTouchGesture> doubleTaps = migrated
            .activeProfile
            .landscape
            .where(
              (VideoTouchGesture g) => g.trigger == VideoTouchTrigger.doubleTap,
            )
            .toList();
        expect(doubleTaps.length, 2);
        expect(doubleTaps[0].action, VideoTouchAction.previousSubtitle);
        expect(doubleTaps[1].action, VideoTouchAction.nextSubtitle);
      },
    );

    test(
      'migrates brightness/volume switches independently, longPressSpeed, and dragSeekSensitivity',
      () {
        final VideoTouchGestureConfig noBrightness =
            VideoTouchGesturePresets.migrateFromAsbplayerConfig(
              VideoAsbplayerConfig.defaults.copyWith(
                brightnessSwipeGesture: false,
                volumeSwipeGesture: true,
                longPressSpeed: 1.75,
                dragSeekSensitivity: VideoSeekSensitivity.low,
              ),
            );
        final List<VideoTouchGesture> land =
            noBrightness.activeProfile.landscape;
        expect(
          land.any(
            (VideoTouchGesture g) =>
                g.action == VideoTouchAction.adjustBrightness,
          ),
          isFalse,
        );
        expect(
          land.any(
            (VideoTouchGesture g) => g.action == VideoTouchAction.adjustVolume,
          ),
          isTrue,
        );
        expect(
          land
              .singleWhere(
                (VideoTouchGesture g) =>
                    g.trigger == VideoTouchTrigger.holdAndRelease,
              )
              .holdSpeedParam,
          1.75,
        );
        expect(
          land
              .singleWhere(
                (VideoTouchGesture g) =>
                    g.trigger == VideoTouchTrigger.dragHorizontal &&
                    g.action == VideoTouchAction.scrubSeek,
              )
              .dragSeekSensitivityParam,
          VideoSeekSensitivity.low,
        );

        final VideoTouchGestureConfig noVolume =
            VideoTouchGesturePresets.migrateFromAsbplayerConfig(
              VideoAsbplayerConfig.defaults.copyWith(
                brightnessSwipeGesture: true,
                volumeSwipeGesture: false,
                dragSeekSensitivity: VideoSeekSensitivity.high,
              ),
            );
        final List<VideoTouchGesture> vLand = noVolume.activeProfile.landscape;
        expect(
          vLand.any(
            (VideoTouchGesture g) =>
                g.action == VideoTouchAction.adjustBrightness,
          ),
          isTrue,
        );
        expect(
          vLand.any(
            (VideoTouchGesture g) => g.action == VideoTouchAction.adjustVolume,
          ),
          isFalse,
        );
        expect(
          vLand
              .singleWhere(
                (VideoTouchGesture g) =>
                    g.trigger == VideoTouchTrigger.dragHorizontal &&
                    g.action == VideoTouchAction.scrubSeek,
              )
              .dragSeekSensitivityParam,
          VideoSeekSensitivity.high,
        );
      },
    );
  });
}

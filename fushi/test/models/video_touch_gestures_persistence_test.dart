import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gestures.dart';
import 'package:fushi/src/media/video/video_asbplayer_config.dart';
import 'package:fushi/src/media/video/video_horizontal_seek_gesture.dart';
import 'package:fushi/src/media/video/video_player_shortcuts.dart';
import 'package:fushi/src/models/preference_keys.dart';
import 'package:fushi/src/models/preferences_repository.dart';
import 'package:fushi/src/profile/profile_keys.dart';
import 'package:fushi/src/shortcuts/shortcut_action.dart';
import 'package:fushi/src/sync/settings_sync.dart';
import 'package:fushi_core/fushi_core.dart';

FushiDatabase _testDb() =>
    FushiDatabase.forTesting(DatabaseConnection(NativeDatabase.memory()));

void main() {
  group('PreferencesRepository persistence and migration', () {
    late FushiDatabase db;
    late PreferencesRepository repo;

    setUp(() async {
      db = _testDb();
      repo = PreferencesRepository(db);
      await repo.loadFromDb();
    });

    tearDown(() async {
      repo.dispose();
      await db.close();
    });

    test(
      'unset video_touch_gestures auto-migrates from video_asbplayer_config (BUG-3310 safe)',
      () async {
        await repo.setVideoAsbplayerConfig(
          VideoAsbplayerConfig.encode(
            VideoAsbplayerConfig.defaults.copyWith(
              tapTogglesPlayback: false,
              doubleTapTogglesPlayback: true,
              doubleTapSeekSeconds: 5,
              longPressSpeed: 3.0,
              brightnessSwipeGesture: false,
              dragSeekSensitivity: VideoSeekSensitivity.high,
            ),
          ),
        );

        expect(repo.videoTouchGesturesRaw, isEmpty);
        final VideoTouchGestureConfig migrated = repo.videoTouchGestures;
        expect(migrated.activeProfile.name, 'Default');

        final List<VideoTouchGesture> land = migrated.activeProfile.landscape;
        expect(
          land.any(
            (VideoTouchGesture g) =>
                g.trigger == VideoTouchTrigger.doubleTap &&
                g.action == VideoTouchAction.togglePlayPause,
          ),
          isTrue,
        );
        expect(
          land.any(
            (VideoTouchGesture g) =>
                g.trigger == VideoTouchTrigger.doubleTap &&
                g.action == VideoTouchAction.seekForward &&
                g.seekSecondsParam == 5,
          ),
          isTrue,
        );
        expect(
          land.any(
            (VideoTouchGesture g) =>
                g.action == VideoTouchAction.adjustBrightness,
          ),
          isFalse,
        );
        expect(
          land
              .singleWhere(
                (VideoTouchGesture g) =>
                    g.trigger == VideoTouchTrigger.holdAndRelease,
              )
              .holdSpeedParam,
          3.0,
        );
        expect(
          land
              .singleWhere(
                (VideoTouchGesture g) =>
                    g.trigger == VideoTouchTrigger.dragHorizontal,
              )
              .dragSeekSensitivityParam,
          VideoSeekSensitivity.high,
        );
      },
    );

    test(
      'setVideoTouchGestures persists v1 JSON across repository reload',
      () async {
        final VideoTouchGestureConfig saved = VideoTouchGesturePresets.empty()
            .createProfile(id: 'lefty', name: 'Left Hand', activate: true)
            .addGesture(
              profileId: 'lefty',
              orientation: VideoTouchOrientation.landscape,
              gesture: VideoTouchGesture(
                id: 'l_controls',
                trigger: VideoTouchTrigger.singleTap,
                action: VideoTouchAction.toggleControls,
                area: VideoTouchGestureArea.fullScreen,
              ),
            );

        await repo.setVideoTouchGestures(saved);
        expect(repo.videoTouchGesturesRaw, isNotEmpty);

        final PreferencesRepository reloaded = PreferencesRepository(db);
        addTearDown(reloaded.dispose);
        await reloaded.loadFromDb();
        expect(reloaded.videoTouchGestures, saved);
      },
    );

    test(
      'corrupt stored video_touch_gestures JSON falls back safely without throwing',
      () async {
        await repo.setPref(kVideoTouchGesturesPrefKey, '{invalid json');
        final VideoTouchGestureConfig resolved = repo.videoTouchGestures;
        expect(resolved.profiles, isNotEmpty);
        expect(resolved.activeProfileId, 'default');
      },
    );
  });

  group('Portability, profile snapshot, and shortcut catalog parity', () {
    test(
      'video_touch_gestures is portable and included in profile snapshots',
      () {
        expect(kVideoTouchGesturesPrefKey, 'video_touch_gestures');
        expect(
          PortableSettingsPolicy.isPortable(kVideoTouchGesturesPrefKey),
          isTrue,
        );
        expect(
          PortableSettingsPolicy.exclusionReason(kVideoTouchGesturesPrefKey),
          isNull,
        );
        expect(ProfileKeys.isExcludedPref(kVideoTouchGesturesPrefKey), isFalse);
      },
    );

    test(
      'every kVideoAssignableActions entry is mapped or explicitly superseded',
      () {
        final Set<ShortcutAction> mapped = <ShortcutAction>{
          for (final VideoTouchAction action in VideoTouchAction.values)
            if (action.shortcutAction != null) action.shortcutAction!,
        };
        final List<ShortcutAction> missing = <ShortcutAction>[
          for (final ShortcutAction action in kVideoAssignableActions)
            if (!mapped.contains(action) &&
                !kVideoTouchSupersededShortcutActions.contains(action))
              action,
        ];
        expect(
          missing,
          isEmpty,
          reason:
              'Unmapped kVideoAssignableActions entries in VideoTouchAction: $missing',
        );
      },
    );
  });
}

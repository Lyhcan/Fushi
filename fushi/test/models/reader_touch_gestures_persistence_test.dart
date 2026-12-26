import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/models/preference_keys.dart';
import 'package:fushi/src/models/preferences_repository.dart';
import 'package:fushi/src/profile/profile_keys.dart';
import 'package:fushi/src/reader/reader_settings.dart';
import 'package:fushi/src/reader/touch_gestures/reader_touch_gestures.dart';
import 'package:fushi/src/sync/settings_sync.dart';
import 'package:fushi_core/fushi_core.dart';
import 'package:fushi_engine/media/media_pref_keys.dart'
    show dbSourcePrefKey, kReaderSourcePersistedKey;

FushiDatabase _testDb() =>
    FushiDatabase.forTesting(DatabaseConnection(NativeDatabase.memory()));

void main() {
  group('reader_touch_gestures persistence, migration & sync', () {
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

    test('registered, portable, and included in profile snapshots', () {
      expect(
        kKnownPreferenceKeys.contains(kReaderTouchGesturesPrefKey),
        isTrue,
      );
      expect(
        PortableSettingsPolicy.isPortable(kReaderTouchGesturesPrefKey),
        isTrue,
      );
      expect(ProfileKeys.isExcludedPref(kReaderTouchGesturesPrefKey), isFalse);
    });

    test(
      'auto-migrates from legacy src:reader_fushi:tap_zone_layout on first read',
      () async {
        final String legacyKey = dbSourcePrefKey(
          kReaderSourcePersistedKey,
          ReaderSettings.tapZoneLayoutKey,
        );
        await repo.setPref(legacyKey, 'left_right');

        expect(repo.readerTouchGesturesRaw, isEmpty);
        final ReaderTouchGestureConfig migrated = repo.readerTouchGestures;
        expect(migrated.activeProfile.id, 'default');
        expect(migrated.activeProfile.name, 'Default');
        expect(
          migrated
              .hitTestFirst(
                0.1,
                0.5,
                orientation: TouchOrientation.portrait,
                trigger: TouchTrigger.singleTap,
              )!
              .gesture
              .action,
          ReaderTouchAction.previousPage,
        );
        expect(
          ReaderTouchGestureDiagnostics.analyzeConfig(
            config: migrated,
            platform: TouchPlatform.android,
          ),
          isEmpty,
        );
      },
    );

    test(
      'persists v1 JSON across reload preserving exact 0.93..1.00 (0.07) strip',
      () async {
        final ReaderTouchGestureConfig saved =
            ReaderTouchGesturePresets.fushiDefault().createProfile(
              id: 'study',
              name: 'Study',
              activate: true,
            );
        await repo.setReaderTouchGestures(saved);
        expect(repo.readerTouchGesturesRaw, isNotEmpty);

        final PreferencesRepository reloaded = PreferencesRepository(db);
        addTearDown(reloaded.dispose);
        await reloaded.loadFromDb();

        final ReaderTouchGestureConfig got = reloaded.readerTouchGestures;
        expect(got, saved);
        final ReaderTouchGesture trackpad = got
            .profileById('default')!
            .portrait
            .singleWhere(
              (ReaderTouchGesture g) =>
                  g.action == ReaderTouchAction.audiobookScrubSeek,
            );
        expect(trackpad.area.freeRect!.top, closeTo(0.93, 1e-9));
        expect(trackpad.area.freeRect!.bottom, closeTo(1.0, 1e-9));
        expect(trackpad.area.freeRect!.height, closeTo(0.07, 1e-9));
        expect(
          ReaderTouchGestureDiagnostics.analyzeConfig(
            config: got,
            platform: TouchPlatform.android,
          ).where((ReaderTouchGestureDiagnostic d) => d.isError),
          isEmpty,
        );
      },
    );

    test('corrupt JSON falls back safely without throwing', () async {
      await repo.setPref(kReaderTouchGesturesPrefKey, '{not-valid-json');
      final ReaderTouchGestureConfig resolved = repo.readerTouchGestures;
      expect(resolved.activeProfile.name, 'Default');
      expect(
        ReaderTouchGestureDiagnostics.analyzeConfig(
          config: resolved,
          platform: TouchPlatform.android,
        ),
        isEmpty,
      );
    });
  });
}

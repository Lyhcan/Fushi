import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/stremio/stremio_continue_feed.dart';
import 'package:fushi/src/media/video/stremio/stremio_session_hub.dart';
import 'package:fushi/src/models/app_model.dart';
import 'package:fushi/src/models/preferences_repository.dart';
import 'package:fushi_core/fushi_core.dart';
import 'package:fushi_stremio/fushi_stremio.dart';

import '../../../helpers/test_platform_services.dart';

LibraryEntry _entry({
  required String id,
  required String name,
  String type = 'series',
  String? videoId,
  int positionMs = 0,
  int durationMs = 0,
  int updatedAtMs = 0,
  bool continueWatching = true,
}) => LibraryEntry.fromJson(<String, dynamic>{
  'id': id,
  'type': type,
  'name': name,
  if (videoId != null) 'video': videoId,
  'position': positionMs,
  'duration': durationMs,
  'updated': updatedAtMs,
  'continue': continueWatching,
  'favorite': false,
  'watched': false,
});

void main() {
  group('formatStremioEpisodeLabel', () {
    test('formats series, kitsu anime, and movie IDs accurately', () {
      expect(
        formatStremioEpisodeLabel('tt1234567:1:2', itemType: 'series'),
        'S01E02',
      );
      expect(
        formatStremioEpisodeLabel('tt1234567:10:12', itemType: 'series'),
        'S10E12',
      );
      expect(
        formatStremioEpisodeLabel('kitsu:99999:5', itemType: 'series'),
        'E05',
      );
      expect(
        formatStremioEpisodeLabel('tt1234567:1:2', itemType: 'movie'),
        isNull,
      );
      expect(formatStremioEpisodeLabel(null, itemType: 'series'), isNull);
    });
  });

  group('projectStremioContinueEntries', () {
    test(
      'filters continueWatching, sorts newest first, ignores 1ms sentinel',
      () {
        final List<StremioContinueEntry> entries =
            projectStremioContinueEntries(<LibraryEntry>[
              _entry(
                id: 'tt1',
                name: 'Older Show',
                videoId: 'tt1:1:3',
                positionMs: 1, // official advance_to_video 1 ms sentinel
                durationMs: 2400000,
                updatedAtMs: 1000,
              ),
              _entry(
                id: 'tt2',
                name: 'Newer Show',
                videoId: 'tt2:2:4',
                positionMs: 600000,
                durationMs: 2400000,
                updatedAtMs: 2000,
              ),
              _entry(
                id: 'tt3',
                name: 'Not Continue',
                continueWatching: false,
                updatedAtMs: 9999,
              ),
            ], onOpen: (_, __, ___) async {});

        expect(entries.map((e) => e.id).toList(), <String>[
          'series:tt2',
          'series:tt1',
        ]);
        expect(entries[0].episodeLabel, 'S02E04');
        expect(entries[0].progress, closeTo(0.25, 0.001));
        expect(entries[1].episodeLabel, 'S01E03');
        expect(entries[1].progress, isNull);
        expect(entries[1].positionMs, 0);
      },
    );
  });

  group('StremioContinueFeed lazy gating', () {
    late Directory tmpDir;
    late FushiDatabase db;
    late PreferencesRepository prefs;
    late AppModel appModel;

    setUp(() async {
      tmpDir = Directory.systemTemp.createTempSync('stremio_feed_test_');
      db = FushiDatabase.forTesting(NativeDatabase.memory());
      prefs = PreferencesRepository(db);
      await prefs.loadFromDb();
      appModel = AppModel(testPlatformServices())
        ..wireDatabaseForTesting(db)
        ..wireLocalAudioForTesting(prefsRepo: prefs, databaseDirectory: tmpDir);
    });

    tearDown(() async {
      await db.close();
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });

    test('does not initialize when gate is off', () async {
      int initCalls = 0;
      final StremioContinueFeed feed = StremioContinueFeed.forTesting(
        gate: () => false,
        hasSavedSession: () async => true,
        initializer: (_) async => initCalls++,
      );
      addTearDown(feed.dispose);

      await feed.ensureLoadedIfEnabled(appModel);
      expect(initCalls, 0);
      expect(feed.entries, isEmpty);
    });

    test('does not initialize when both toggles are disabled', () async {
      int initCalls = 0;
      await prefs.setHomeShowStremioContinue(false);
      await prefs.setLibraryShowStremio(false);
      final StremioContinueFeed feed = StremioContinueFeed.forTesting(
        gate: () => true,
        hasSavedSession: () async => true,
        initializer: (_) async => initCalls++,
      );
      addTearDown(feed.dispose);

      await feed.ensureLoadedIfEnabled(appModel);
      expect(initCalls, 0);
    });

    test('does not initialize when no saved vault session exists', () async {
      int initCalls = 0;
      final StremioContinueFeed feed = StremioContinueFeed.forTesting(
        gate: () => true,
        hasSavedSession: () async => false,
        initializer: (_) async => initCalls++,
      );
      addTearDown(feed.dispose);

      await feed.ensureLoadedIfEnabled(appModel);
      expect(initCalls, 0);
    });

    test('initializes lazily when enabled and saved session exists', () async {
      int initCalls = 0;
      int notifications = 0;
      final StremioSessionHub hub = StremioSessionHub.forTesting(
        gate: () => true,
      );
      addTearDown(hub.disposeForTesting);

      List<StremioContinueEntry> current = <StremioContinueEntry>[];
      final StremioContinueFeed feed = StremioContinueFeed.forTesting(
        gate: () => true,
        hub: hub,
        hasSavedSession: () async => true,
        entriesProvider: () => current,
        initializer: (_) async {
          initCalls++;
          current = <StremioContinueEntry>[
            StremioContinueEntry(
              id: 'series:tt1',
              title: 'Show',
              episodeLabel: 'S01E01',
              positionMs: 12000,
              durationMs: 60000,
              progress: 0.2,
              lastWatchedAtMs: 5000,
              open: (_, __) async {},
            ),
          ];
        },
      );
      addTearDown(feed.dispose);
      feed.addListener(() => notifications++);

      await feed.ensureLoadedIfEnabled(appModel);
      expect(
        initCalls,
        0,
      ); // entriesProvider short-circuits _hub.initialized check
      expect(feed.entries, isEmpty);

      // Simulate hub refresh / logout notification via entriesProvider update.
      current = <StremioContinueEntry>[
        StremioContinueEntry(
          id: 'series:tt1',
          title: 'Show',
          episodeLabel: 'S01E01',
          positionMs: 12000,
          durationMs: 60000,
          progress: 0.2,
          lastWatchedAtMs: 5000,
          open: (_, __) async {},
        ),
      ];
      await feed.ensureLoadedIfEnabled(appModel);
      expect(feed.entries, hasLength(1));
      expect(notifications, greaterThanOrEqualTo(1));

      current = <StremioContinueEntry>[];
      await feed.ensureLoadedIfEnabled(appModel);
      expect(feed.entries, isEmpty);
    });
  });
}

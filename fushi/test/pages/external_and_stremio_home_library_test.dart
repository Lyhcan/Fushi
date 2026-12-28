import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/video/external/external_video_history_store.dart';
import 'package:fushi/src/media/video/external/external_video_launcher.dart';
import 'package:fushi/src/media/video/external/external_video_request.dart';
import 'package:fushi/src/models/app_model.dart';
import 'package:fushi/src/models/preference_keys.dart';
import 'package:fushi/src/models/preferences_repository.dart';
import 'package:fushi/src/profile/profile_keys.dart';
import 'package:fushi/src/sync/settings_sync.dart' show PortableSettingsPolicy;
import 'package:fushi_core/fushi_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../helpers/test_platform_services.dart';

void main() {
  group('Sub-etapa 3.1b preferences & portability', () {
    late FushiDatabase db;
    late PreferencesRepository prefs;

    setUp(() async {
      db = FushiDatabase.forTesting(NativeDatabase.memory());
      prefs = PreferencesRepository(db);
      await prefs.loadFromDb();
    });

    tearDown(() async {
      await db.close();
    });

    test('all 6 keys are registered, portable, and not profile-excluded', () {
      const List<String> keys = <String>[
        'home_show_stremio_continue',
        'home_show_external_video_continue',
        'library_show_stremio',
        'library_show_external_video',
        'external_video_history_enabled',
        'external_video_history_limit',
      ];
      for (final String key in keys) {
        expect(kKnownPreferenceKeys, contains(key), reason: key);
        expect(
          PortableSettingsPolicy.isPortable(key),
          isTrue,
          reason:
              '$key excluded: ${PortableSettingsPolicy.exclusionReason(key)}',
        );
        expect(ProfileKeys.isExcludedPref(key), isFalse, reason: key);
      }
    });

    test('defaults and persistence round-trip cleanly', () async {
      expect(prefs.homeShowStremioContinue, isTrue);
      expect(prefs.homeShowExternalVideoContinue, isTrue);
      expect(prefs.libraryShowStremio, isTrue);
      expect(prefs.libraryShowExternalVideo, isTrue);
      expect(prefs.externalVideoHistoryEnabled, isTrue);
      expect(prefs.externalVideoHistoryLimit, 50);

      await prefs.setHomeShowStremioContinue(false);
      await prefs.setHomeShowExternalVideoContinue(false);
      await prefs.setLibraryShowStremio(false);
      await prefs.setLibraryShowExternalVideo(false);
      await prefs.setExternalVideoHistoryEnabled(false);
      await prefs.setExternalVideoHistoryLimit(100);

      expect(prefs.homeShowStremioContinue, isFalse);
      expect(prefs.homeShowExternalVideoContinue, isFalse);
      expect(prefs.libraryShowStremio, isFalse);
      expect(prefs.libraryShowExternalVideo, isFalse);
      expect(prefs.externalVideoHistoryEnabled, isFalse);
      expect(prefs.externalVideoHistoryLimit, 100);
    });
  });

  group('ExternalVideoLaunchPage expired link UX', () {
    late Directory tempDir;
    late FushiDatabase db;
    late PreferencesRepository prefs;
    late AppModel appModel;
    late ExternalVideoHistoryStore store;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('ext_launch_page_test_');
      db = FushiDatabase.forTesting(NativeDatabase.memory());
      prefs = PreferencesRepository(db);
      await prefs.loadFromDb();
      appModel = AppModel(testPlatformServices())
        ..wireDatabaseForTesting(db)
        ..wireLocalAudioForTesting(
          prefsRepo: prefs,
          databaseDirectory: tempDir,
        );
      store = ExternalVideoHistoryStore(
        file: File(p.join(tempDir.path, 'history.json')),
      );
    });

    tearDown(() async {
      await db.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    testWidgets(
      'shows expired copy and removes saved item on quick button tap',
      (WidgetTester tester) async {
        final ExternalVideoRequest req = ExternalVideoRequest(
          id: 'url:expired_saved',
          kind: ExternalVideoKind.directStream,
          origin: ExternalVideoOrigin.androidView,
          canonicalUrl: 'https://cdn.example.com/expired.mp4',
          playbackUrl: 'https://cdn.example.com/expired.mp4',
          isTemporaryStream: true,
          returnToCallerOnExit: false,
        );
        await tester.runAsync(() => store.recordOpen(req));
        await tester.runAsync(() => store.ensureLoaded());
        expect(store.getById(req.id), isNotNull);

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (BuildContext context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () {
                      Navigator.of(context).push<void>(
                        buildExternalVideoPageRoute(
                          request: req,
                          appModel: appModel,
                          historyStore: store,
                          temporaryStreamProbe: (_, __) async => 403,
                        ),
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        await tester.pumpAndSettle();

        expect(find.text(t.external_video_expired_message), findsOneWidget);
        expect(find.text(t.external_video_remove_from_history), findsOneWidget);

        await tester.tap(find.text(t.external_video_remove_from_history));
        for (int i = 0; i < 40; i++) {
          await tester.pump();
          if (find.text('Open').evaluate().isNotEmpty) break;
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
        }
        await tester.pumpAndSettle();

        expect(store.getById(req.id), isNull);
        expect(find.text('Open'), findsOneWidget);
      },
    );

    testWidgets(
      'hides Remove from history button for unsaved expired link (410)',
      (WidgetTester tester) async {
        await tester.runAsync(() => store.ensureLoaded());
        final ExternalVideoRequest req = ExternalVideoRequest(
          id: 'url:expired_new',
          kind: ExternalVideoKind.directStream,
          origin: ExternalVideoOrigin.androidView,
          canonicalUrl: 'https://cdn.example.com/expired_new.mp4',
          playbackUrl: 'https://cdn.example.com/expired_new.mp4',
          isTemporaryStream: true,
          returnToCallerOnExit: false,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (BuildContext context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () {
                      Navigator.of(context).push<void>(
                        buildExternalVideoPageRoute(
                          request: req,
                          appModel: appModel,
                          historyStore: store,
                          temporaryStreamProbe: (_, __) async => 410,
                        ),
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        await tester.pumpAndSettle();

        expect(find.text(t.external_video_expired_message), findsOneWidget);
        expect(find.text(t.external_video_remove_from_history), findsNothing);
        expect(store.getById(req.id), isNull);
      },
    );
  });
}

import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/anki/source_review_navigation.dart';
import 'package:fushi/src/media/video/external/external_video_history_store.dart';
import 'package:fushi/src/media/video/external/external_video_launcher.dart';
import 'package:fushi/src/media/video/external/external_video_request.dart';
import 'package:fushi/src/media/video/video_exit_flush.dart';
import 'package:fushi/src/media/video/video_player_controller.dart';
import 'package:fushi/src/models/app_model.dart';
import 'package:fushi/src/models/preferences_repository.dart';
import 'package:fushi/src/platform/mobile/android_picture_in_picture.dart';
import 'package:fushi/src/utils/misc/channel_constants.dart';
import 'package:fushi_core/fushi_core.dart';
import 'package:fushi_engine/media/video/youtube_source_resolver.dart'
    show YoutubeClientFailure, YoutubeManifestException;
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yt;

import '../../../helpers/fake_platform_services.dart';

void main() {
  group('describeExternalVideoLaunchError', () {
    test('maps typed failures to existing localized messages', () {
      expect(
        describeExternalVideoLaunchError(
          const ExternalVideoExpiredException(
            url: 'https://cdn.example.com/a.mp4?token=secret',
            statusCode: 403,
          ),
        ),
        t.external_video_expired_message,
      );
      expect(
        describeExternalVideoLaunchError(TimeoutException('slow')),
        t.video_load_failed_timeout,
      );
      expect(
        describeExternalVideoLaunchError(
          const SocketException('network unreachable'),
        ),
        t.video_load_failed_network,
      );
      expect(
        describeExternalVideoLaunchError(const HandshakeException('tls')),
        t.video_load_failed_network,
      );
      expect(
        describeExternalVideoLaunchError(const HttpException('bad')),
        t.video_load_failed_network,
      );
      expect(
        describeExternalVideoLaunchError(http.ClientException('reset')),
        t.video_load_failed_network,
      );
      expect(
        describeExternalVideoLaunchError(
          YoutubeManifestException('dQw4w9WgXcQ', <YoutubeClientFailure>[
            const YoutubeClientFailure('VISIONOS', SocketException('timeout')),
            YoutubeClientFailure('ANDROID_VR', TimeoutException('timeout')),
          ]),
        ),
        t.video_load_failed_network,
      );
      expect(
        describeExternalVideoLaunchError(
          YoutubeManifestException('dQw4w9WgXcQ', <YoutubeClientFailure>[
            YoutubeClientFailure(
              'VISIONOS',
              yt.VideoUnavailableException('removed'),
            ),
          ]),
        ),
        t.video_load_failed_unavailable,
      );
      expect(
        describeExternalVideoLaunchError(StateError('unexpected')),
        t.video_load_failed_generic,
      );
    });
  });

  group('exitExternalVideoToCaller', () {
    testWidgets(
      'waits for onStop signal and removes only captured route even if new route arrives',
      (WidgetTester tester) async {
        final Completer<bool> stopped = Completer<bool>();
        bool released = false;
        ModalRoute<dynamic>? oldRoute;
        late NavigatorState nav;

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (BuildContext context) =>
                  const Scaffold(body: Center(child: Text('EPUB Underneath'))),
            ),
          ),
        );
        nav = Navigator.of(tester.element(find.text('EPUB Underneath')));

        unawaited(
          nav.push<void>(
            PageRouteBuilder<void>(
              settings: const RouteSettings(name: '/external-old'),
              transitionDuration: Duration.zero,
              reverseTransitionDuration: Duration.zero,
              pageBuilder: (BuildContext context, _, __) {
                oldRoute = ModalRoute.of(context);
                return const Scaffold(body: Center(child: Text('Old Video')));
              },
            ),
          ),
        );
        await tester.pump();
        expect(find.text('Old Video'), findsOneWidget);
        expect(oldRoute, isNotNull);

        final Future<void> exitFuture = exitExternalVideoToCaller(
          moveToBackUntilStopped: () => stopped.future,
          navigator: nav,
          route: oldRoute,
          releaseAfterStopped: () => released = true,
        );

        await tester.pump();
        // While moveTaskToBackUntilStopped() is still pending, neither release
        // nor route removal may happen (no EPUB flash during TO_BACK).
        expect(released, isFalse);
        expect(oldRoute!.isActive, isTrue);
        expect(find.text('Old Video'), findsOneWidget);

        // Simulate a fast incoming share pushing a NEW route before onStop().
        unawaited(
          nav.push<void>(
            PageRouteBuilder<void>(
              settings: const RouteSettings(name: '/external-new'),
              transitionDuration: Duration.zero,
              reverseTransitionDuration: Duration.zero,
              pageBuilder: (_, __, ___) =>
                  const Scaffold(body: Center(child: Text('New Video'))),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('New Video'), findsOneWidget);

        // Now Android fires onStop().
        stopped.complete(true);
        await exitFuture;
        await tester.pump();

        expect(released, isTrue);
        expect(oldRoute!.isActive, isFalse);
        // The newly pushed route must remain alive on top (never popped!).
        expect(find.text('New Video'), findsOneWidget);
      },
    );
  });

  group('ExternalVideoLaunchPage stack & caller exit', () {
    late Directory tempDir;
    late FushiDatabase db;
    late PreferencesRepository prefs;
    late FakeLifecycleService lifecycle;
    late AppModel appModel;
    late ExternalVideoHistoryStore store;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('ext_launch_exit_test_');
      db = FushiDatabase.forTesting(NativeDatabase.memory());
      prefs = PreferencesRepository(db);
      await prefs.loadFromDb();
      lifecycle = FakeLifecycleService();
      appModel = AppModel(fakePlatformServices(lifecycle: lifecycle))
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
      'registers in ExternalMediaNavigation while loading and closes cleanly on new launch',
      (WidgetTester tester) async {
        await tester.runAsync(() => store.ensureLoaded());
        final ExternalMediaNavigation media =
            ExternalMediaNavigation.forTesting();
        final Completer<int?> firstProbe = Completer<int?>();
        final Completer<int?> secondProbe = Completer<int?>();

        final ExternalVideoRequest req1 = ExternalVideoRequest(
          id: 'url:first_loading',
          kind: ExternalVideoKind.directStream,
          origin: ExternalVideoOrigin.androidView,
          canonicalUrl: 'https://cdn.example.com/1.mp4',
          playbackUrl: 'https://cdn.example.com/1.mp4',
          isTemporaryStream: true,
          title: 'First Video',
          returnToCallerOnExit: true,
        );
        final ExternalVideoRequest req2 = ExternalVideoRequest(
          id: 'url:second_loading',
          kind: ExternalVideoKind.directStream,
          origin: ExternalVideoOrigin.androidView,
          canonicalUrl: 'https://cdn.example.com/2.mp4',
          playbackUrl: 'https://cdn.example.com/2.mp4',
          isTemporaryStream: true,
          title: 'Second Video',
          returnToCallerOnExit: true,
        );

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: appModel.navigatorKey,
            home: const Scaffold(body: Center(child: Text('Home'))),
          ),
        );

        // Push first launcher (stays loading on pending probe).
        unawaited(
          appModel.navigatorKey.currentState!.push<void>(
            buildExternalVideoPageRoute(
              request: req1,
              appModel: appModel,
              historyStore: store,
              temporaryStreamProbe: (_, __) => firstProbe.future,
              navigation: media,
            ),
          ),
        );
        await tester.pump();
        expect(media.stackDepth, 1);
        expect(media.isActiveVideoPlayer, isTrue);
        expect(media.activeRemoteVideoId, req1.id);
        expect(find.text('First Video'), findsOneWidget);

        // Launch a second video via ExternalMediaNavigation -> closes first cleanly.
        final Future<void> launchFuture = launchExternalVideoRequest(
          request: req2,
          appModel: appModel,
          historyStore: store,
          temporaryStreamProbe: (_, __) => secondProbe.future,
          navigation: media,
        );
        // Pump frames so route.completed finishes during closeActive() before
        // awaiting launchFuture.
        await tester.pump();
        await tester.pump();
        await launchFuture;
        await tester.pump();
        await tester.pump();

        expect(media.stackDepth, 1);
        expect(media.activeRemoteVideoId, req2.id);
        expect(find.text('First Video'), findsNothing);
        expect(find.text('Second Video'), findsOneWidget);

        // Completing the cancelled first probe must not throw or re-open anything.
        firstProbe.complete(403);
        secondProbe.complete(403);
        await tester.pump();
      },
    );

    testWidgets(
      'error screen back button with returnToCallerOnExit waits for moveTaskToBackUntilStopped',
      (WidgetTester tester) async {
        await tester.runAsync(() => store.ensureLoaded());
        final ExternalMediaNavigation media =
            ExternalMediaNavigation.forTesting();
        final Completer<bool> stopped = Completer<bool>();
        lifecycle.onMoveTaskToBackUntilStopped = () => stopped.future;

        final ExternalVideoRequest req = ExternalVideoRequest(
          id: 'url:error_return',
          kind: ExternalVideoKind.directStream,
          origin: ExternalVideoOrigin.androidView,
          canonicalUrl: 'https://cdn.example.com/expired.mp4',
          playbackUrl: 'https://cdn.example.com/expired.mp4',
          isTemporaryStream: true,
          returnToCallerOnExit: true,
        );

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: appModel.navigatorKey,
            home: const Scaffold(body: Center(child: Text('EPUB'))),
          ),
        );

        unawaited(
          appModel.navigatorKey.currentState!.push<void>(
            buildExternalVideoPageRoute(
              request: req,
              appModel: appModel,
              historyStore: store,
              temporaryStreamProbe: (_, __) async => 410,
              navigation: media,
            ),
          ),
        );
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(find.text(t.external_video_expired_message), findsOneWidget);
        expect(media.stackDepth, 1);

        // Tap Back button on error screen.
        await tester.tap(find.text(t.video_load_failed_back));
        await tester.pump();

        // Immediately unregistered and awaiting onStop(), keeping dark error screen visible.
        expect(lifecycle.moveTaskToBackUntilStoppedCalled, isTrue);
        expect(media.stackDepth, 0);
        expect(find.text(t.external_video_expired_message), findsOneWidget);

        // Complete onStop() -> route is removed.
        stopped.complete(true);
        await tester.pumpAndSettle();
        expect(find.text(t.external_video_expired_message), findsNothing);
        expect(find.text('EPUB'), findsOneWidget);
      },
    );

    testWidgets('ExternalVideoLaunchPage disarms Auto-PiP on entry and exit', (
      WidgetTester tester,
    ) async {
      final List<MethodCall> pipCalls = <MethodCall>[];
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        AndroidPictureInPicture.resetForTesting();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(FushiChannels.pictureInPicture, (
              MethodCall call,
            ) async {
              pipCalls.add(call);
              if (call.method == 'isSupported') return true;
              return null;
            });

        // Simulate an already-armed Auto-PiP from a previous video.
        await AndroidPictureInPicture.update(
          aspectRatio: 16 / 9,
          controls: const PictureInPictureControls(
            playing: true,
            playPauseLabel: 'Play',
          ),
          autoEnter: true,
        );
        pipCalls.clear();

        await tester.runAsync(() => store.ensureLoaded());
        final ExternalMediaNavigation media =
            ExternalMediaNavigation.forTesting();
        final ExternalVideoRequest req = ExternalVideoRequest(
          id: 'url:disarm_pip',
          kind: ExternalVideoKind.directStream,
          origin: ExternalVideoOrigin.androidView,
          canonicalUrl: 'https://cdn.example.com/clip.mp4',
          playbackUrl: 'https://cdn.example.com/clip.mp4',
          title: 'Clip',
          isTemporaryStream: true,
          returnToCallerOnExit: true,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (BuildContext context) =>
                    const Text('EPUB Underneath'),
              ),
            ),
          ),
        );
        final NavigatorState nav = Navigator.of(
          tester.element(find.text('EPUB Underneath')),
        );
        unawaited(
          nav.push<void>(
            buildExternalVideoPageRoute(
              request: req,
              appModel: appModel,
              historyStore: store,
              temporaryStreamProbe: (_, __) async => 410,
              navigation: media,
            ),
          ),
        );
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        final List<MethodCall> updates = pipCalls
            .where((MethodCall c) => c.method == 'update')
            .toList();
        expect(updates, isNotEmpty);
        expect(
          (updates.first.arguments as Map<Object?, Object?>)['autoEnter'],
          isFalse,
        );
        expect(find.text(t.external_video_expired_message), findsOneWidget);
        expect(
          find.text('EPUB Underneath', skipOffstage: false),
          findsOneWidget,
        );
      } finally {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(FushiChannels.pictureInPicture, null);
        AndroidPictureInPicture.resetForTesting();
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  group('VideoPlayerController.releaseNativePlayer idempotency', () {
    test(
      'double releaseNativePlayer followed by dispose is a safe no-op',
      () async {
        final VideoPlayerController controller = VideoPlayerController();
        await controller.releaseNativePlayer();
        await controller.releaseNativePlayer();
        expect(() => controller.dispose(), returnsNormally);
      },
    );
  });
}

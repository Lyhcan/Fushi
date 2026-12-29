import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/anki/source_review_navigation.dart';
import 'package:fushi/src/media/video/video_control_customization.dart';
import 'package:fushi/src/media/video/video_control_item_presentation.dart';
import 'package:fushi/src/models/preference_keys.dart';
import 'package:fushi/src/platform/mobile/android_picture_in_picture.dart';
import 'package:fushi/src/settings/settings_destination.dart';
import 'package:fushi/src/settings/settings_schema_video.dart';
import 'package:fushi/src/sync/settings_sync.dart' show PortableSettingsPolicy;
import 'package:fushi/src/utils/fushi_icons.dart';
import 'package:fushi/src/utils/misc/channel_constants.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/source_guard.dart';

class _FakePlayback extends ChangeNotifier {
  bool playing = true;
  double? aspectRatio = 16 / 9;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PiP-b VideoControlItems (pictureInPicture & goToHome)', () {
    test('round-trip storage ids and icons match FushiIcons', () {
      expect(
        VideoControlItem.pictureInPicture.storageValue,
        'pictureInPicture',
      );
      expect(
        VideoControlItem.fromStorage('pictureInPicture'),
        VideoControlItem.pictureInPicture,
      );
      expect(
        videoControlItemIcon(VideoControlItem.pictureInPicture),
        FushiIcons.pictureInPicture,
      );

      expect(VideoControlItem.goToHome.storageValue, 'goToHome');
      expect(
        VideoControlItem.fromStorage('goToHome'),
        VideoControlItem.goToHome,
      );
      expect(videoControlItemIcon(VideoControlItem.goToHome), FushiIcons.home);
    });

    test('both items are hidden by default in fresh and migrated layouts', () {
      for (final VideoControlItem item in const <VideoControlItem>[
        VideoControlItem.pictureInPicture,
        VideoControlItem.goToHome,
      ]) {
        expect(item.isChipRenderable, isTrue);
        expect(VideoControlItem.customizableItems, contains(item));
        expect(item.canRemoveFromPlayer(), isTrue);
        expect(item.canRemoveFromPlayer(isTouchControls: true), isTrue);

        expect(VideoControlLayout.defaults.isOnPlayer(item), isFalse);
        final VideoControlLayout fresh = VideoControlLayout.decode('');
        expect(fresh.isOnPlayer(item), isFalse);
        expect(fresh.removedItems, contains(item));

        final VideoControlLayout decodedV3 = VideoControlLayout.decode(
          jsonEncode(<String, Object>{
            'version': 3,
            'slots': <String, List<String>>{
              'bottomCenter': <String>['playPause'],
              'bottomRight': <String>['volume', 'fullscreen'],
            },
          }),
        );
        expect(decodedV3.isOnPlayer(item), isFalse);

        final VideoControlLayout decodedV1 = VideoControlLayout.decode(
          jsonEncode(<String, Object>{
            'version': 1,
            'placements': <String, String>{'speed': 'bottom'},
          }),
        );
        expect(decodedV1.isOnPlayer(item), isFalse);

        final VideoControlLayout placed = VideoControlLayout.currentChrome
            .moveItem(item, VideoControlSlot.topRight);
        expect(
          VideoControlLayout.decode(
            placed.encode(),
          ).itemsIn(VideoControlSlot.topRight),
          contains(item),
        );
      }
    });

    test('both items stay out of the ⋯ overflow menu and web gates PiP', () {
      final String page = maskComments(
        File(
          'lib/src/pages/implementations/video_fushi_page.dart',
        ).readAsStringSync(),
      );
      final String folded = methodBody(
        page,
        'List<VideoBarEntry> _foldedBarEntries(',
      );
      expect(folded, contains('item != VideoControlItem.pictureInPicture'));
      expect(folded, contains('item != VideoControlItem.goToHome'));

      final String web = maskComments(
        File(
          'lib/src/pages/implementations/video_fushi/web_source.part.dart',
        ).readAsStringSync(),
      );
      expect(web, contains('case VideoControlItem.pictureInPicture:'));
    });

    test(
      'goToHome never calls moveTaskToBack and cleans stack + listeners',
      () {
        final String page = maskComments(
          File(
            'lib/src/pages/implementations/video_fushi_page.dart',
          ).readAsStringSync(),
        );
        final String goToHome = methodBody(page, 'void _goToFushiHome()');
        expect(goToHome, isNot(contains('await ')));
        expect(goToHome, isNot(contains('moveTaskToBack')));
        expect(goToHome, isNot(contains('exitExternalVideoToCaller')));
        expect(goToHome, contains('AndroidPictureInPicture.disarmAutoEnter()'));
        expect(
          goToHome,
          contains('ExternalMediaNavigation.instance.unregister(this);'),
        );
        expect(goToHome, contains('_releaseVideoDisplayClaim();'));
        expect(
          goToHome,
          contains('ExternalMediaNavigation.instance.hasActive'),
        );
        expect(goToHome, contains('nav.removeRoute(route);'));
        expect(
          goToHome,
          contains('ExternalMediaNavigation.instance.closeActive()'),
        );
        expect(goToHome, contains('if (nav.mounted)'));
        expect(
          goToHome,
          contains('nav.popUntil((Route<dynamic> r) => r.isFirst);'),
        );

        final String dispose = methodBody(page, 'void dispose()');
        expect(dispose, contains('removeListener(_onPipPrefsChanged)'));
        expect(dispose, contains('_pipSyncSignal.dispose()'));
      },
    );
  });

  group('ExternalMediaNavigation.hasActive + goToHome stack semantics', () {
    testWidgets(
      'without underlying EPUB pops straight to Home; with EPUB closes EPUB then pops to Home',
      (WidgetTester tester) async {
        final ExternalMediaNavigation navState =
            ExternalMediaNavigation.forTesting();
        expect(navState.hasActive, isFalse);

        final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: Text('HOME')),
          ),
        );

        // Case 1: Home -> Details -> Video (no EPUB underneath)
        final Object videoOwner1 = Object();
        navState.register(videoOwner1, () async => true, isVideoPlayer: true);
        unawaited(
          navKey.currentState!.push<void>(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('DETAILS')),
            ),
          ),
        );
        unawaited(
          navKey.currentState!.push<void>(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('VIDEO1')),
            ),
          ),
        );
        await tester.pumpAndSettle();

        navState.unregister(videoOwner1);
        expect(navState.hasActive, isFalse);
        navKey.currentState!.popUntil((Route<dynamic> r) => r.isFirst);
        await tester.pumpAndSettle();
        expect(find.text('HOME'), findsOneWidget);

        // Case 2: Home -> EPUB -> Video
        bool epubClosed = false;
        final Object epubOwner = Object();
        final Object videoOwner2 = Object();
        final Route<void> epubRoute = MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('EPUB')),
        );
        final Route<void> videoRoute = MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('VIDEO2')),
        );
        navState.register(epubOwner, () async {
          epubClosed = true;
          navState.unregister(epubOwner);
          navKey.currentState!.pop();
          return true;
        }, ownsRoute: (Route<dynamic> r) => identical(r, epubRoute));
        navState.register(videoOwner2, () async => true, isVideoPlayer: true);
        unawaited(navKey.currentState!.push<void>(epubRoute));
        unawaited(navKey.currentState!.push<void>(videoRoute));
        await tester.pumpAndSettle();

        navState.unregister(videoOwner2);
        expect(navState.hasActive, isTrue);
        navKey.currentState!.removeRoute(videoRoute);
        await navState.closeActive();
        if (navKey.currentState!.mounted) {
          navKey.currentState!.popUntil((Route<dynamic> r) => r.isFirst);
        }
        await tester.pumpAndSettle();

        expect(epubClosed, isTrue);
        expect(navState.hasActive, isFalse);
        expect(find.text('HOME'), findsOneWidget);
      },
    );
  });

  group('PiP-b preferences, schema visibility, and live autoEnter sync', () {
    test('keys are registered, sorted, and portable', () {
      const List<String> keys = <String>[
        'video_auto_enter_pip',
        'video_back_enters_pip_while_playing',
      ];
      for (final String key in keys) {
        expect(kKnownPreferenceKeys, contains(key));
        expect(
          PortableSettingsPolicy.isPortable(key),
          isTrue,
          reason:
              '$key excluded: ${PortableSettingsPolicy.exclusionReason(key)}',
        );
      }
      final List<String> all = kKnownPreferenceKeys.toList();
      final List<String> sorted = List<String>.from(all)..sort();
      expect(all, sorted);
    });

    test(
      'schema exposes both switches only on Android with increasing order',
      () {
        final SettingsDestination dest = buildVideoDestination();
        final SettingsSection playback = dest.sections.firstWhere(
          (SettingsSection s) => s.id == 'video.section.playback',
        );
        final SettingsSwitchItem autoEnter =
            playback.items.firstWhere(
                  (SettingsItem i) => i.id == 'video.playback.auto_enter_pip',
                )
                as SettingsSwitchItem;
        final SettingsSwitchItem backPip =
            playback.items.firstWhere(
                  (SettingsItem i) =>
                      i.id == 'video.playback.back_enters_pip_while_playing',
                )
                as SettingsSwitchItem;

        expect(autoEnter.defaultValue, isTrue);
        expect(autoEnter.icon, FushiIcons.pictureInPicture);
        expect(autoEnter.video?.group, VideoGroup.playback);
        expect(autoEnter.video?.order, 45);

        expect(backPip.defaultValue, isFalse);
        expect(backPip.icon, FushiIcons.pictureInPicture);
        expect(backPip.video?.group, VideoGroup.playback);
        expect(backPip.video?.order, 46);

        // Verify Android-only visibility without using Platform.isIOS.
        final String schemaSrc = File(
          'lib/src/settings/settings_schema_video.dart',
        ).readAsStringSync();
        expect(
          schemaSrc,
          contains(
            'visible: (_) => defaultTargetPlatform == TargetPlatform.android',
          ),
        );
      },
    );

    testWidgets(
      'toggling autoEnter signal immediately pushes updated autoEnter to native',
      (WidgetTester tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        final List<MethodCall> calls = <MethodCall>[];
        AndroidPictureInPicture.resetForTesting();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(FushiChannels.pictureInPicture, (
              MethodCall call,
            ) async {
              calls.add(call);
              return call.method == 'isSupported' ? true : null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(FushiChannels.pictureInPicture, null);
          AndroidPictureInPicture.resetForTesting();
        });

        final _FakePlayback playback = _FakePlayback();
        final ValueNotifier<int> pipSyncSignal = ValueNotifier<int>(0);
        bool autoEnter = true;
        addTearDown(playback.dispose);
        addTearDown(pipSyncSignal.dispose);

        await tester.pumpWidget(
          AndroidPictureInPicturePlaybackSync(
            playback: Listenable.merge(<Listenable>[playback, pipSyncSignal]),
            isPlaying: () => playback.playing,
            aspectRatio: () => playback.aspectRatio,
            autoEnterEnabled: () => autoEnter,
            playPauseLabel: 'Play / pause',
            onPlayPause: () {},
          ),
        );
        await tester.pump();

        List<bool?> autoEnterUpdates() => calls
            .where((MethodCall c) => c.method == 'update')
            .map(
              (MethodCall c) =>
                  (c.arguments as Map<Object?, Object?>)['autoEnter'] as bool?,
            )
            .toList();

        expect(autoEnterUpdates(), <bool?>[true]);

        // Live toggle OFF via _pipSyncSignal (no playback state change).
        autoEnter = false;
        pipSyncSignal.value++;
        await tester.pump();
        expect(autoEnterUpdates(), <bool?>[true, false]);

        // Live toggle ON again.
        autoEnter = true;
        pipSyncSignal.value++;
        await tester.pump();
        expect(autoEnterUpdates(), <bool?>[true, false, true]);
      },
    );
  });
}

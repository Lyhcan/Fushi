import 'package:flutter/services.dart' hide ModifierKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fushi/src/media/audiobook/audiobook_seek_button_spec.dart';
import 'package:fushi/src/media/video/video_asbplayer_config.dart';
import 'package:fushi/src/media/video/video_horizontal_seek_gesture.dart';
import 'package:fushi/src/media/video/video_player_shortcuts.dart';
import 'package:fushi/src/shortcuts/dictionary_popup_gamepad.dart';
import 'package:fushi/src/shortcuts/gamepad_service.dart'
    show dispatchDictionaryPopupGamepadButton;
import 'package:fushi/src/shortcuts/input_binding.dart';
import 'package:fushi/src/shortcuts/shortcut_action.dart';
import 'package:fushi/src/shortcuts/shortcut_registry.dart';
import 'package:fushi/src/utils/components/fushi_m3e_player.dart';
import 'package:fushi/src/utils/components/glass/fushi_icon.dart';
import 'package:fushi/src/utils/fushi_icons.dart';
import 'package:fushi/src/utils/misc/playback_speed.dart';

void main() {
  tearDown(DictionaryPopupGamepadRegistry.debugClear);

  group('resolveCustomSpeedToggle', () {
    test('defaults 1.0x <-> 0.5x and returns exact 1.0', () {
      final double toB = resolveCustomSpeedToggle(
        current: 1.0,
        speedA: 1.0,
        speedB: 0.5,
        min: kPlaybackSpeedMin,
        max: kPlaybackSpeedMax,
      );
      expect(toB, 0.5);

      final double backToA = resolveCustomSpeedToggle(
        current: 0.5,
        speedA: 1.0,
        speedB: 0.5,
        min: kPlaybackSpeedMin,
        max: kPlaybackSpeedMax,
      );
      expect(backToA, equals(1.0));
      expect(identical(backToA, 1.0), isTrue);

      // Slightly noisy float near 0.5x or 1.0x still snaps cleanly to exact 1.0.
      final double noisyBack = resolveCustomSpeedToggle(
        current: 0.51,
        speedA: 1.0002,
        speedB: 0.5,
        min: kPlaybackSpeedMin,
        max: kPlaybackSpeedMax,
      );
      expect(noisyBack, equals(1.0));
    });

    test('manual speed (1.25x) goes deterministically to Speed A', () {
      expect(
        resolveCustomSpeedToggle(
          current: 1.25,
          speedA: 1.0,
          speedB: 0.5,
          min: kPlaybackSpeedMin,
          max: kPlaybackSpeedMax,
        ),
        1.0,
      );
      expect(
        resolveCustomSpeedToggle(
          current: 1.25,
          speedA: 1.5,
          speedB: 0.75,
          min: kVideoPlaybackSpeedMin,
          max: kVideoPlaybackSpeedMax,
        ),
        1.5,
      );
    });

    test('Speed A == Speed B returns normalized A safely without looping', () {
      expect(
        resolveCustomSpeedToggle(
          current: 1.0,
          speedA: 1.0,
          speedB: 1.0,
          min: kPlaybackSpeedMin,
          max: kPlaybackSpeedMax,
        ),
        1.0,
      );
      expect(
        resolveCustomSpeedToggle(
          current: 1.25,
          speedA: 0.85,
          speedB: 0.86,
          min: kPlaybackSpeedMin,
          max: kPlaybackSpeedMax,
        ),
        0.85,
      );
    });

    test('clamps to audiobook (0.25..3.0) and video (0.25..4.0) bounds', () {
      expect(
        resolveCustomSpeedToggle(
          current: 0.25,
          speedA: 0.1,
          speedB: 5.0,
          min: kPlaybackSpeedMin,
          max: kPlaybackSpeedMax,
        ),
        3.0,
      );
      expect(
        resolveCustomSpeedToggle(
          current: 0.25,
          speedA: 0.1,
          speedB: 5.0,
          min: kVideoPlaybackSpeedMin,
          max: kVideoPlaybackSpeedMax,
        ),
        4.0,
      );
    });

    test(
      'hold-speed coexistence: toggling from temporary 2.0x resolves cleanly to Speed A (1.0x)',
      () {
        final double fromHold = resolveCustomSpeedToggle(
          current: 2.0,
          speedA: 1.0,
          speedB: 0.5,
          min: kVideoPlaybackSpeedMin,
          max: kVideoPlaybackSpeedMax,
        );
        expect(fromHold, equals(1.0));
        expect(identical(fromHold, 1.0), isTrue);

        final double nextPress = resolveCustomSpeedToggle(
          current: fromHold,
          speedA: 1.0,
          speedB: 0.5,
          min: kVideoPlaybackSpeedMin,
          max: kVideoPlaybackSpeedMax,
        );
        expect(nextPress, equals(0.5));
      },
    );
  });

  group('VideoAsbplayerConfig customSpeedA/B', () {
    test('round-trips and falls back cleanly for legacy JSON', () {
      const VideoAsbplayerConfig cfg = VideoAsbplayerConfig(
        seekSeconds: 5,
        longSeekSeconds: 30,
        speedStep: 0.1,
        doubleTapSeekSeconds: 0,
        longPressSpeed: 2.0,
        customSpeedA: 1.25,
        customSpeedB: 0.65,
        dragSeekSensitivity: VideoSeekSensitivity.medium,
        tapTogglesPlayback: true,
        doubleTapTogglesPlayback: true,
        brightnessSwipeGesture: true,
        volumeSwipeGesture: true,
      );
      final VideoAsbplayerConfig decoded = VideoAsbplayerConfig.decode(
        VideoAsbplayerConfig.encode(cfg),
      );
      expect(decoded.customSpeedA, 1.25);
      expect(decoded.customSpeedB, 0.65);

      // Legacy JSON without customSpeedA / customSpeedB falls back to 1.0 / 0.5.
      final VideoAsbplayerConfig legacy = VideoAsbplayerConfig.decode(
        '{"seekSeconds":3}',
      );
      expect(legacy.customSpeedA, 1.0);
      expect(legacy.customSpeedB, 0.5);
    });
  });

  group('Audiobook seek spec & FushiTransportGroup', () {
    test(
      'uses numbered 10s icons only for 10s and fastRewind/Forward otherwise',
      () {
        expect(
          audiobookSeekIcon(forward: false, seconds: 10),
          FushiIcons.replay10,
        );
        expect(
          audiobookSeekIcon(forward: true, seconds: 10),
          FushiIcons.forward10,
        );
        for (final int s in <int>[1, 3, 5, 7, 15, 30, 60]) {
          expect(
            audiobookSeekIcon(forward: false, seconds: s),
            FushiIcons.fastRewind,
          );
          expect(
            audiobookSeekIcon(forward: true, seconds: s),
            FushiIcons.fastForward,
          );
          expect(audiobookSeekTooltip(forward: false, seconds: s), '-${s}s');
          expect(audiobookSeekTooltip(forward: true, seconds: s), '+${s}s');
        }
        expect(clampAudiobookSeekSeconds(0), 1);
        expect(clampAudiobookSeekSeconds(99), 60);
      },
    );

    testWidgets('FushiTransportGroup dispatches asymmetric rewind/forward', (
      WidgetTester tester,
    ) async {
      final List<int> seeks = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FushiTransportGroup(
              isPlaying: false,
              onPlayPause: () {},
              onPrevious: () {},
              onNext: () {},
              onSeekRelative: seeks.add,
              rewindSeconds: 3,
              forwardSeconds: 15,
              playSize: 56,
              sideSize: ButtonSizeVariant.medium,
              sideWidth: IconButtonWidthVariant.narrow,
            ),
          ),
        ),
      );
      expect(find.byTooltip('-3s'), findsOneWidget);
      expect(find.byTooltip('+15s'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('lyrics_seek_back_button')),
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('lyrics_seek_forward_button')),
      );
      expect(seeks, <int>[-3, 15]);
      final List<FushiIcon> icons = tester
          .widgetList<FushiIcon>(find.byType(FushiIcon))
          .toList();
      expect(
        icons.any((FushiIcon i) => i.icon == FushiIcons.fastRewind),
        isTrue,
      );
      expect(
        icons.any((FushiIcon i) => i.icon == FushiIcons.fastForward),
        isTrue,
      );
    });
  });

  group('popupAiExplain nested stack & visibility guard', () {
    test(
      'targets strictly the top-most visible popup and ignores when hidden',
      () {
        final FushiShortcutRegistry registry = FushiShortcutRegistry()
          ..loadDefaults(TargetPlatform.android);
        registry.updateBinding(
          ShortcutAction.popupAiExplain,
          const ShortcutBindingSet(
            gamepadBindings: <GamepadBinding>[GamepadBinding(GamepadButton.rb)],
          ),
        );

        final List<String> calls = <String>[];
        final DictionaryPopupGamepadHooks bottom = DictionaryPopupGamepadHooks(
          hasVisiblePopup: () => true,
          entryMove: (_) async {},
          mineFirstEntry: () async {},
          playFirstAudio: () async {},
          scrollBy: (_) async {},
          triggerAiExplain: () async => calls.add('bottom'),
        );
        final DictionaryPopupGamepadHooks top = DictionaryPopupGamepadHooks(
          hasVisiblePopup: () => true,
          entryMove: (_) async {},
          mineFirstEntry: () async {},
          playFirstAudio: () async {},
          scrollBy: (_) async {},
          triggerAiExplain: () async => calls.add('top'),
        );
        final DictionaryPopupGamepadHooks hidden = DictionaryPopupGamepadHooks(
          hasVisiblePopup: () => false,
          entryMove: (_) async {},
          mineFirstEntry: () async {},
          playFirstAudio: () async {},
          scrollBy: (_) async {},
          triggerAiExplain: () async => calls.add('hidden'),
        );

        // No visible popup registered -> does not consume.
        expect(DictionaryPopupGamepadRegistry.current, isNull);
        DictionaryPopupGamepadRegistry.push(hidden);
        expect(DictionaryPopupGamepadRegistry.current, isNull);

        // Two visible popups + one hidden above -> strictly top visible wins.
        DictionaryPopupGamepadRegistry.debugClear();
        DictionaryPopupGamepadRegistry.push(bottom);
        DictionaryPopupGamepadRegistry.push(top);
        DictionaryPopupGamepadRegistry.push(hidden);
        final DictionaryPopupGamepadHooks? resolved =
            DictionaryPopupGamepadRegistry.current;
        expect(resolved, same(top));
        expect(
          dispatchDictionaryPopupGamepadButton(
            resolved!,
            registry,
            GamepadButton.rb,
          ),
          isTrue,
        );
        expect(calls, <String>['top']);
      },
    );

    test('channels exclude wheel for popupAiExplain', () {
      expect(
        ShortcutAction.popupAiExplain.channels,
        equals(const <ShortcutChannel>{
          ShortcutChannel.keyboard,
          ShortcutChannel.gamepad,
        }),
      );
    });
  });

  group('VideoPlayerShortcutActions new callbacks', () {
    test('buildVideoPlayerShortcuts dispatches all 8 new video actions', () {
      final List<String> fired = <String>[];
      final VideoPlayerShortcutActions actions = VideoPlayerShortcutActions(
        togglePlayPause: () {},
        play: () {},
        pause: () {},
        previousSubtitle: () {},
        nextSubtitle: () {},
        seekBackward: () {},
        seekForward: () {},
        toggleShaderCompare: () {},
        volumeUp: () {},
        volumeDown: () {},
        toggleMute: () {},
        speedUp: () {},
        speedDown: () {},
        resetSpeed: () {},
        toggleHoldSpeed: () {},
        previousFrame: () {},
        nextFrame: () {},
        screenshot: () {},
        screenshotSubtitled: () {},
        ocrFrame: () {},
        toggleFullscreen: () {},
        toggleMiniWindow: () {},
        toggleMiniChrome: () {},
        toggleSubtitleList: () {},
        searchSubtitleList: () {},
        toggleImmersiveLock: () {},
        toggleSubtitleBlur: () {},
        cycleSubtitleObscure: () {},
        toggleSubtitleHide: () {},
        cycleSecondarySubtitleObscure: () {},
        toggleSecondarySubtitleHide: () {},
        toggleFavoriteSentence: () {},
        replayCurrentSubtitle: () {},
        replayPreviousSubtitle: () {},
        copyCurrentSubtitle: () {},
        copyCurrentSecondarySubtitle: () {},
        toggleLoopCurrentSubtitle: () {},
        previousChapter: () {},
        nextChapter: () {},
        openSubtitleAlign: () {},
        subtitleDelayIncrease: () {},
        subtitleDelayDecrease: () {},
        alignSubtitleToPrev: () {},
        alignSubtitleToNext: () {},
        enterCaret: () {},
        openStudyStatistics: () {},
        toggleStudyClock: () {},
        toggleCustomSpeed: () => fired.add('customSpeed'),
        toggleEpisodeList: () => fired.add('episodeList'),
        previousEpisode: () => fired.add('prevEp'),
        nextEpisode: () => fired.add('nextEp'),
        openSubtitleTrack: () => fired.add('subTrack'),
        openAudioTrack: () => fired.add('audioTrack'),
        openSettings: () => fired.add('settings'),
        toggleChapterList: () => fired.add('chapters'),
        escape: () {},
      );
      final FushiShortcutRegistry registry = FushiShortcutRegistry()
        ..loadDefaults(TargetPlatform.windows);
      final List<(ShortcutAction, LogicalKeyboardKey)> pairs =
          <(ShortcutAction, LogicalKeyboardKey)>[
            (ShortcutAction.videoToggleCustomSpeed, LogicalKeyboardKey.f1),
            (ShortcutAction.videoToggleEpisodeList, LogicalKeyboardKey.f2),
            (ShortcutAction.videoPreviousEpisode, LogicalKeyboardKey.f3),
            (ShortcutAction.videoNextEpisode, LogicalKeyboardKey.f4),
            (ShortcutAction.videoOpenSubtitleTrack, LogicalKeyboardKey.f5),
            (ShortcutAction.videoOpenAudioTrack, LogicalKeyboardKey.f6),
            (ShortcutAction.videoOpenSettings, LogicalKeyboardKey.f7),
            (ShortcutAction.videoToggleChapterList, LogicalKeyboardKey.f8),
          ];
      for (final (ShortcutAction action, LogicalKeyboardKey key) in pairs) {
        registry.updateBinding(
          action,
          ShortcutBindingSet(
            keyboardBindings: <InputBinding>[InputBinding(key: key)],
          ),
        );
      }
      final Map<ShortcutActivator, VoidCallback> map =
          buildVideoPlayerShortcutsFromRegistry(registry, actions);
      for (final VoidCallback cb in map.values) {
        cb();
      }
      expect(
        fired,
        containsAll(<String>[
          'customSpeed',
          'episodeList',
          'prevEp',
          'nextEp',
          'subTrack',
          'audioTrack',
          'settings',
          'chapters',
        ]),
      );
    });
  });
}

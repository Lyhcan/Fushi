import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class _FakePlayer extends Fake implements Player {
  int toggles = 0;

  @override
  PlayerState get state => const PlayerState();

  @override
  PlayerStream get stream => PlayerStream(
    const Stream<Playlist>.empty(),
    const Stream<bool>.empty(),
    const Stream<bool>.empty(),
    const Stream<Duration>.empty(),
    const Stream<Duration>.empty(),
    const Stream<double>.empty(),
    const Stream<double>.empty(),
    const Stream<double>.empty(),
    const Stream<bool>.empty(),
    const Stream<double>.empty(),
    const Stream<Duration>.empty(),
    const Stream<PlaylistMode>.empty(),
    const Stream<bool>.empty(),
    const Stream<AudioParams>.empty(),
    const Stream<VideoParams>.empty(),
    const Stream<double?>.empty(),
    const Stream<AudioDevice>.empty(),
    const Stream<List<AudioDevice>>.empty(),
    const Stream<Track>.empty(),
    const Stream<Tracks>.empty(),
    const Stream<int?>.empty(),
    const Stream<int?>.empty(),
    const Stream<List<String>>.empty(),
    const Stream<PlayerLog>.empty(),
    const Stream<String>.empty(),
  );

  @override
  // ignore: type_annotate_public_apis, prefer_typing_uninitialized_variables
  var platform;

  @override
  Future<void> playOrPause() async => toggles++;
}

class _FakeVideoController extends Fake implements VideoController {
  _FakeVideoController(this.player);

  @override
  final Player player;

  @override
  final ValueNotifier<PlatformVideoController?> notifier =
      ValueNotifier<PlatformVideoController?>(null);

  @override
  final ValueNotifier<int?> id = ValueNotifier<int?>(null);

  @override
  final ValueNotifier<Rect?> rect = ValueNotifier<Rect?>(null);
}

void main() {
  testWidgets(
    'MaterialVideoControls(externalTouchGestures: true) omits surface detectors '
    'and obeys controlsCommandSignal while preserving fade builder',
    (WidgetTester tester) async {
      final _FakePlayer player = _FakePlayer();
      final ValueNotifier<bool> visibility = ValueNotifier<bool>(false);
      final VideoControlsCommandSignal cmd = VideoControlsCommandSignal();
      int fadeBuilderCalls = 0;

      addTearDown(visibility.dispose);
      addTearDown(cmd.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          home: Scaffold(
            body: Video(
              controller: _FakeVideoController(player),
              wakelock: false,
              pauseUponEnteringBackgroundMode: false,
              subtitleViewConfiguration: const SubtitleViewConfiguration(
                visible: false,
              ),
              controls: (VideoState state) => MaterialVideoControlsTheme(
                normal: MaterialVideoControlsThemeData(
                  externalTouchGestures: true,
                  controlsCommandSignal: cmd,
                  visibilityNotifier: visibility,
                  controlsFadeBuilder:
                      (BuildContext _, double opacity, Widget child) {
                        fadeBuilderCalls++;
                        return child;
                      },
                  visibleOnMount: false,
                  controlsHoverDuration: const Duration(milliseconds: 500),
                  controlsTransitionDuration: const Duration(milliseconds: 50),
                ),
                fullscreen: const MaterialVideoControlsThemeData(),
                child: AdaptiveVideoControls(state),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(GestureDetector), findsNothing);
      expect(fadeBuilderCalls, greaterThan(0));
      expect(visibility.value, isFalse);

      cmd.show();
      await tester.pump();
      expect(visibility.value, isTrue);

      cmd.keepAlive();
      await tester.pump(const Duration(milliseconds: 300));
      expect(visibility.value, isTrue);

      cmd.hide();
      await tester.pump();
      expect(visibility.value, isFalse);

      cmd.toggle();
      await tester.pump();
      expect(visibility.value, isTrue);

      cmd.toggle();
      await tester.pump();
      expect(visibility.value, isFalse);
    },
  );

  testWidgets(
    'MaterialDesktopVideoControls(externalTouchGestures: true) ignores touch '
    'while preserving mouse click play/pause and controlsCommandSignal',
    (WidgetTester tester) async {
      final _FakePlayer player = _FakePlayer();
      final ValueNotifier<bool> visibility = ValueNotifier<bool>(false);
      final VideoControlsCommandSignal cmd = VideoControlsCommandSignal();

      addTearDown(visibility.dispose);
      addTearDown(cmd.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.windows),
          home: Scaffold(
            body: Video(
              controller: _FakeVideoController(player),
              wakelock: false,
              pauseUponEnteringBackgroundMode: false,
              subtitleViewConfiguration: const SubtitleViewConfiguration(
                visible: false,
              ),
              controls: (VideoState state) => MaterialDesktopVideoControlsTheme(
                normal: MaterialDesktopVideoControlsThemeData(
                  externalTouchGestures: true,
                  controlsCommandSignal: cmd,
                  visibilityNotifier: visibility,
                  playAndPauseOnTap: true,
                  touchTapTogglesControls: true,
                  touchSeekGesture: true,
                  touchVolumeGesture: true,
                  controlsHoverDuration: const Duration(milliseconds: 500),
                  controlsTransitionDuration: const Duration(milliseconds: 50),
                ),
                fullscreen: const MaterialDesktopVideoControlsThemeData(),
                child: AdaptiveVideoControls(state),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // TouchSwipeGestureLayer must not be mounted.
      expect(find.byType(TouchSwipeGestureLayer), findsNothing);

      // Touch tap must NOT toggle play/pause or visibility.
      await tester.tapAt(const Offset(200, 200), kind: PointerDeviceKind.touch);
      await tester.pump();
      expect(player.toggles, 0);
      expect(visibility.value, isFalse);

      // Mouse click MUST still toggle play/pause.
      await tester.tapAt(const Offset(200, 200), kind: PointerDeviceKind.mouse);
      await tester.pump();
      expect(player.toggles, 1);

      // controlsCommandSignal drives desktop visibility too.
      cmd.show();
      await tester.pump();
      expect(visibility.value, isTrue);

      cmd.hide();
      await tester.pump();
      expect(visibility.value, isFalse);

      // Flush desktop auto-hide timer before teardown.
      await tester.pump(const Duration(seconds: 4));
    },
  );
}

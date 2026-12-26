import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/audiobook/audiobook_volume_slider.dart';
import 'package:fushi/src/reader/reader_chrome_hit_test.dart';
import 'package:fushi/src/reader/reader_touch_gesture_surface.dart';
import 'package:fushi/src/reader/touch_gestures/reader_touch_gestures.dart';
import 'package:fushi/src/reader/reader_touch_osd_overlay.dart';
import 'package:fushi/src/utils/fushi_icons.dart';
import 'package:material_ui/material_ui.dart';

const ReaderTouchModeContext _kAudioMode = ReaderTouchModeContext(
  isContinuous: false,
  isVerticalWriting: true,
  isPaginatedOrCurl: true,
  isVnMode: false,
  isLyricsMode: false,
  hasAudiobook: true,
  canControlBrightness: true,
);

const ReaderTouchModeContext _kSilentMode = ReaderTouchModeContext(
  isContinuous: false,
  isVerticalWriting: true,
  isPaginatedOrCurl: true,
  isVnMode: false,
  isLyricsMode: false,
  hasAudiobook: false,
  canControlBrightness: true,
);

class _FakeSession implements TouchContinuousSession<ReaderTouchAction> {
  _FakeSession(this.action, this.onEvent);

  final ReaderTouchAction action;
  final void Function(String) onEvent;

  @override
  void onStart(TouchContinuousStart<ReaderTouchAction> event) =>
      onEvent('start:${action.wire}');

  @override
  void onUpdate(TouchContinuousUpdate event) =>
      onEvent('update:${event.cumulativePrimary.round()}');

  @override
  void onEnd(TouchContinuousEnd event) => onEvent('end');

  @override
  void onCancel() => onEvent('cancel');
}

void main() {
  test('AudiobookVolumeSlider exposes verified 0.0..2.0 real range', () {
    expect(AudiobookVolumeSlider.maxVolume, 2.0);
    expect(AudiobookVolumeSlider.format(2.0), '200%');
  });

  testWidgets(
    'ReaderPageSelectiveGestureHost ignores desktop mouse and synthetic pointers',
    (WidgetTester tester) async {
      final ValueNotifier<ReaderTouchGestureConfig> config =
          ValueNotifier<ReaderTouchGestureConfig>(
            ReaderTouchGesturePresets.fushiDefault(),
          );
      addTearDown(config.dispose);
      final List<String> events = <String>[];

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: Size(400, 860)),
            child: ReaderPageSelectiveGestureHost(
              configListenable: config,
              platform: TouchPlatform.android,
              modeResolver: () => _kAudioMode,
              isSuspended: () => false,
              isSyntheticPointer: (int id) => id == 99,
              hitsChrome: (_, _) => false,
              onDiscreteAction:
                  (
                    ReaderTouchGesture g, {
                    required TouchPoint localPos,
                    required TouchPoint globalPos,
                    required TouchSize surfaceSize,
                  }) => events.add('discrete:${g.action.wire}'),
              onHoldStart:
                  (
                    ReaderTouchGesture g, {
                    required TouchPoint localPos,
                    required TouchPoint globalPos,
                    required TouchSize surfaceSize,
                  }) => events.add('hold:${g.action.wire}'),
              onHoldMove:
                  (
                    _, {
                    required double dxFromAnchor,
                    required double dyFromAnchor,
                    required TouchPoint localPos,
                    required TouchPoint globalPos,
                  }) {},
              onHoldEnd: (_, {required bool cancelled}) {},
              createContinuousSession:
                  (TouchContinuousStart<ReaderTouchAction> start) =>
                      _FakeSession(start.action, events.add),
              onHapticFeedback: () {},
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );

      // Mouse drag on left brightness rail must be ignored completely.
      final TestGesture mouse = await tester.startGesture(
        const Offset(36, 280),
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveBy(const Offset(0, -40));
      await mouse.up();

      // GameSir X5 synthetic pointer (id == 99) must be ignored completely.
      final TestGesture synth = await tester.startGesture(
        const Offset(36, 280),
        pointer: 99,
        kind: PointerDeviceKind.touch,
      );
      await synth.moveBy(const Offset(0, -40));
      await synth.up();

      expect(events, isEmpty);

      // Real touch drag on upper left brightness rail enters and wins.
      final TestGesture touch = await tester.startGesture(
        const Offset(36, 280),
        pointer: 7,
        kind: PointerDeviceKind.touch,
      );
      await touch.moveBy(const Offset(0, -40));
      await touch.up();

      expect(events, contains('start:adjust_brightness'));
      expect(events, contains('end'));
    },
  );

  testWidgets(
    'ReaderBottomTrackpadStrip hides on silent books and yields to ReaderTouchChromeRegion',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(400, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final ValueNotifier<ReaderTouchGestureConfig> config =
          ValueNotifier<ReaderTouchGestureConfig>(
            ReaderTouchGesturePresets.fushiDefault(),
          );
      addTearDown(config.dispose);
      final List<String> actions = <String>[];
      int chromeTaps = 0;

      // Silent book -> strip collapses to SizedBox.shrink().
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(400, 860),
              systemGestureInsets: EdgeInsets.only(bottom: 24),
            ),
            child: Stack(
              children: <Widget>[
                ReaderBottomTrackpadStrip(
                  enabled: true,
                  configListenable: config,
                  platform: TouchPlatform.android,
                  modeResolver: () => _kSilentMode,
                  isSuspended: () => false,
                  isSyntheticPointer: (_) => false,
                  hitsChrome: (Offset globalPosition, int viewId) =>
                      readerPointerHitsChrome(
                        globalPosition: globalPosition,
                        viewId: viewId,
                      ),
                  onDiscreteAction:
                      (
                        ReaderTouchGesture g, {
                        required TouchPoint localPos,
                        required TouchPoint globalPos,
                        required TouchSize surfaceSize,
                      }) => actions.add(g.action.wire),
                  onHoldStart:
                      (
                        _, {
                        required TouchPoint localPos,
                        required TouchPoint globalPos,
                        required TouchSize surfaceSize,
                      }) {},
                  onHoldMove:
                      (
                        _, {
                        required double dxFromAnchor,
                        required double dyFromAnchor,
                        required TouchPoint localPos,
                        required TouchPoint globalPos,
                      }) {},
                  onHoldEnd: (_, {required bool cancelled}) {},
                  createContinuousSession: (_) => null,
                  onHapticFeedback: () {},
                ),
              ],
            ),
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey<String>('reader_bottom_trackpad_strip')),
        findsNothing,
      );

      // Audiobook loaded -> strip renders above systemGestureInsets.bottom and
      // yields direct taps inside ReaderTouchChromeRegion.
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(400, 860),
              systemGestureInsets: EdgeInsets.only(bottom: 24),
            ),
            child: Stack(
              children: <Widget>[
                ReaderBottomTrackpadStrip(
                  enabled: true,
                  configListenable: config,
                  platform: TouchPlatform.android,
                  modeResolver: () => _kAudioMode,
                  isSuspended: () => false,
                  isSyntheticPointer: (_) => false,
                  hitsChrome: (Offset globalPosition, int viewId) =>
                      readerPointerHitsChrome(
                        globalPosition: globalPosition,
                        viewId: viewId,
                      ),
                  onDiscreteAction:
                      (
                        ReaderTouchGesture g, {
                        required TouchPoint localPos,
                        required TouchPoint globalPos,
                        required TouchSize surfaceSize,
                      }) => actions.add(g.action.wire),
                  onHoldStart:
                      (
                        _, {
                        required TouchPoint localPos,
                        required TouchPoint globalPos,
                        required TouchSize surfaceSize,
                      }) {},
                  onHoldMove:
                      (
                        _, {
                        required double dxFromAnchor,
                        required double dyFromAnchor,
                        required TouchPoint localPos,
                        required TouchPoint globalPos,
                      }) {},
                  onHoldEnd: (_, {required bool cancelled}) {},
                  createContinuousSession: (_) => null,
                  onHapticFeedback: () {},
                ),
                Positioned(
                  right: 16,
                  bottom: 24,
                  width: 110,
                  height: 44,
                  child: ReaderTouchChromeRegion(
                    child: GestureDetector(
                      key: const ValueKey<String>('mock_footer_pill'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => chromeTaps++,
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      final Finder strip = find.byKey(
        const ValueKey<String>('reader_bottom_trackpad_strip'),
      );
      expect(strip, findsOneWidget);
      final Rect stripRect = tester.getRect(strip);
      expect(stripRect.bottom, closeTo(860 - 24, 0.5));

      // Tap on chrome pill yields to pill (no trackpad nextSentence).
      await tester.tap(find.byKey(const ValueKey<String>('mock_footer_pill')));
      expect(chromeTaps, 1);
      expect(actions, isEmpty);

      // Tap left/center of invisible strip triggers trackpad togglePlayPause.
      await tester.tapAt(Offset(stripRect.center.dx, stripRect.center.dy));
      expect(actions, <String>[ReaderTouchAction.togglePlayPause.wire]);
    },
  );

  testWidgets(
    'ReaderTouchOsdOverlay collapses when null and renders inside IgnorePointer + RepaintBoundary',
    (WidgetTester tester) async {
      final ValueNotifier<ReaderTouchOsdState?> osd =
          ValueNotifier<ReaderTouchOsdState?>(null);
      addTearDown(osd.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Stack(
            children: <Widget>[ReaderTouchOsdOverlay(stateListenable: osd)],
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey<String>('reader_touch_osd_capsule')),
        findsNothing,
      );

      osd.value = const ReaderTouchOsdState(
        label: 'Auto',
        icon: FushiIcons.brightnessAuto,
        progress: 0.4,
        alignment: Alignment.centerLeft,
      );
      await tester.pump();

      expect(
        find.byKey(const ValueKey<String>('reader_touch_osd_capsule')),
        findsOneWidget,
      );
      expect(find.text('Auto'), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byKey(const ValueKey<String>('reader_touch_osd_capsule')),
          matching: find.byType(IgnorePointer),
        ),
        findsWidgets,
      );
    },
  );
}

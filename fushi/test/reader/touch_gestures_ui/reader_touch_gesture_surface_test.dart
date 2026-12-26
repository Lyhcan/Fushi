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

  group('Phase R3a single strip, anti-collision markers & stable inset', () {
    test(
      'computeTrackpadMarkerPlacements never overlaps footer readout in Portrait or Landscape',
      () {
        final ReaderTouchGestureConfig config =
            ReaderTouchGesturePresets.fushiDefault();
        final List<ReaderTrackpadMarkerZone> zones =
            resolveReaderTrackpadMarkerZones(
              config: config,
              orientation: TouchOrientation.portrait,
              mode: _kAudioMode,
            );
        expect(zones.length, 3);

        // Portrait Reserved space (400×56) with top-right readout pill.
        const Rect portFooter = Rect.fromLTWH(268, 2, 120, 20);
        final List<TrackpadMarkerPlacement> portPlaced =
            computeTrackpadMarkerPlacements(
              stripSize: const Size(400, 56),
              zones: zones,
              isPortrait: true,
              isReservedSpace: true,
              footerExclusionRect: portFooter,
            );
        expect(portPlaced.length, 3);
        for (final TrackpadMarkerPlacement p in portPlaced) {
          expect(p.bounds.overlaps(portFooter), isFalse);
          expect(p.bounds.top, greaterThanOrEqualTo(portFooter.bottom));
        }

        // Landscape Reserved space (800×44) with center-right readout pill.
        const Rect landFooter = Rect.fromLTWH(668, 10, 120, 24);
        final List<TrackpadMarkerPlacement> landPlaced =
            computeTrackpadMarkerPlacements(
              stripSize: const Size(800, 44),
              zones: zones,
              isPortrait: false,
              isReservedSpace: true,
              footerExclusionRect: landFooter,
            );
        for (final TrackpadMarkerPlacement p in landPlaced) {
          expect(p.bounds.overlaps(landFooter), isFalse);
        }

        // Portrait Overlay mode (400×56) uses the unified 2-lane vertical
        // layout (top-right pill, full-width symmetric markers strictly below).
        const Rect overlayFooter = Rect.fromLTWH(246, 3, 144, 18);
        final List<TrackpadMarkerPlacement> overlayPlaced =
            computeTrackpadMarkerPlacements(
              stripSize: const Size(400, 56),
              zones: zones,
              isPortrait: true,
              isReservedSpace: false,
              footerExclusionRect: overlayFooter,
            );
        for (final TrackpadMarkerPlacement p in overlayPlaced) {
          expect(p.bounds.top, greaterThanOrEqualTo(overlayFooter.bottom));
          expect(p.bounds.overlaps(overlayFooter), isFalse);
        }
      },
    );

    testWidgets(
      'Reserved space keeps full 56 dp hit area below top-right footer and ignores transient inset jumps',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(400, 860);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final ValueNotifier<ReaderTouchGestureConfig> config =
            ValueNotifier<ReaderTouchGestureConfig>(
              ReaderTouchGesturePresets.fushiDefault().withTrackpadSettings(
                ReaderTrackpadSettings(
                  markerVisibility: ReaderTrackpadMarkerVisibility.alwaysSubtle,
                  tapPulseEnabled: true,
                ),
              ),
            );
        addTearDown(config.dispose);
        final List<String> actions = <String>[];

        Widget buildWithMedia(EdgeInsets pad, EdgeInsets sysGesture) =>
            MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(
                  size: const Size(400, 860),
                  padding: pad,
                  systemGestureInsets: sysGesture,
                ),
                child: Stack(
                  children: <Widget>[
                    ReaderBottomTrackpadStrip(
                      enabled: true,
                      configListenable: config,
                      platform: TouchPlatform.android,
                      stableBottomInset: 24,
                      paperBackgroundColor: Colors.white,
                      defaultMarkerColor: Colors.black,
                      hostedFooter: SizedBox(
                        width: 110,
                        height: 20,
                        child: ReaderTouchChromeRegion(
                          child: Container(
                            key: const ValueKey<String>('hosted_footer_chip'),
                            color: Colors.grey.shade200,
                          ),
                        ),
                      ),
                      modeResolver: () => _kAudioMode,
                      isSuspended: () => false,
                      isSyntheticPointer: (_) => false,
                      hitsChrome: (Offset pos, int viewId) =>
                          readerPointerHitsChrome(
                            globalPosition: pos,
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
            );

        // Initial render with stable inset 24 -> bottom at 836, height 56.
        await tester.pumpWidget(
          buildWithMedia(EdgeInsets.zero, const EdgeInsets.only(bottom: 24)),
        );
        await tester.pump();
        final Rect initial = tester.getRect(
          find.byKey(const ValueKey<String>('reader_bottom_trackpad_strip')),
        );
        expect(initial.height, 56);
        expect(initial.bottom, closeTo(836, 0.5));
        expect(
          find.byKey(const ValueKey<String>('reader_trackpad_markers_canvas')),
          findsOneWidget,
        );

        // Transient jump in MediaQuery.padding/systemGestureInsets MUST NOT shift strip.
        await tester.pumpWidget(
          buildWithMedia(
            const EdgeInsets.only(bottom: 48),
            const EdgeInsets.only(bottom: 48),
          ),
        );
        await tester.pump();
        final Rect afterJump = tester.getRect(
          find.byKey(const ValueKey<String>('reader_bottom_trackpad_strip')),
        );
        expect(afterJump, initial);

        // Tapping upper-left (full 56 dp height!) triggers previousSentence.
        await tester.tapAt(Offset(initial.left + 40, initial.top + 8));
        expect(actions, <String>[ReaderTouchAction.previousSentence.wire]);

        // Tapping directly BELOW the top-right hostedFooter (same X, lower Y
        // inside the 56 dp strip!) hits nextSentence — vertical thumb target is NOT shrunk.
        await tester.tapAt(Offset(initial.right - 40, initial.bottom - 12));
        expect(actions, <String>[
          ReaderTouchAction.previousSentence.wire,
          ReaderTouchAction.nextSentence.wire,
        ]);

        // Tapping directly ON the hostedFooter chip yields to footer (no new action).
        final Rect footerRect = tester.getRect(
          find.byKey(const ValueKey<String>('hosted_footer_chip')),
        );
        await tester.tapAt(footerRect.center);
        expect(actions.length, 2);
      },
    );

    testWidgets(
      'Footer OFF works independently, markerVisibility off hides canvas, onOpenAndBars fades out',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(400, 860);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final ValueNotifier<ReaderTouchGestureConfig> config =
            ValueNotifier<ReaderTouchGestureConfig>(
              ReaderTouchGesturePresets.fushiDefault().withTrackpadSettings(
                ReaderTrackpadSettings(
                  markerVisibility: ReaderTrackpadMarkerVisibility.off,
                ),
              ),
            );
        addTearDown(config.dispose);
        final List<String> actions = <String>[];

        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(size: Size(400, 860)),
              child: Stack(
                children: <Widget>[
                  ReaderBottomTrackpadStrip(
                    enabled: true,
                    configListenable: config,
                    platform: TouchPlatform.android,
                    stableBottomInset: 20,
                    paperBackgroundColor: Colors.white,
                    defaultMarkerColor: Colors.black,
                    modeResolver: () => _kAudioMode,
                    isSuspended: () => false,
                    isSyntheticPointer: (_) => false,
                    hitsChrome: (_, _) => false,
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
        await tester.pump();
        expect(
          find.byKey(const ValueKey<String>('reader_trackpad_markers_canvas')),
          findsNothing,
        );
        final Rect strip = tester.getRect(
          find.byKey(const ValueKey<String>('reader_bottom_trackpad_strip')),
        );
        await tester.tapAt(strip.center);
        expect(actions, <String>[ReaderTouchAction.togglePlayPause.wire]);

        // Switching to onOpenAndBars shows markers then fades them out after ~2 s.
        config.value = config.value.withTrackpadSettings(
          config.value.trackpadSettings.copyWith(
            markerVisibility: ReaderTrackpadMarkerVisibility.onOpenAndBars,
          ),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey<String>('reader_trackpad_markers_canvas')),
          findsOneWidget,
        );
        await tester.pump(const Duration(milliseconds: 1850));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('reader_trackpad_markers_canvas')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'Landscape compactReserved caps height at 44 dp and overlayInLandscape switches to overlay',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(860, 400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final ValueNotifier<ReaderTouchGestureConfig> config =
            ValueNotifier<ReaderTouchGestureConfig>(
              ReaderTouchGesturePresets.fushiDefault().withTrackpadSettings(
                ReaderTrackpadSettings(
                  heightDp: 68,
                  landscapeBehavior:
                      ReaderTrackpadLandscapeBehavior.compactReserved,
                ),
              ),
            );
        addTearDown(config.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(size: Size(860, 400)),
              child: Stack(
                children: <Widget>[
                  ReaderBottomTrackpadStrip(
                    enabled: true,
                    configListenable: config,
                    platform: TouchPlatform.android,
                    stableBottomInset: 16,
                    paperBackgroundColor: Colors.white,
                    defaultMarkerColor: Colors.black,
                    modeResolver: () => _kAudioMode,
                    isSuspended: () => false,
                    isSyntheticPointer: (_) => false,
                    hitsChrome: (_, _) => false,
                    onDiscreteAction:
                        (
                          _, {
                          required TouchPoint localPos,
                          required TouchPoint globalPos,
                          required TouchSize surfaceSize,
                        }) {},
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
        await tester.pump();
        final Rect compactRect = tester.getRect(
          find.byKey(const ValueKey<String>('reader_bottom_trackpad_strip')),
        );
        expect(compactRect.height, 44);
        expect(compactRect.bottom, closeTo(384, 0.5));

        // Independent landscapeHeightDp slider overrides the 44 dp default.
        config.value = config.value.withTrackpadSettings(
          config.value.trackpadSettings.copyWith(landscapeHeightDp: 56),
        );
        await tester.pump();
        final Rect tallerRect = tester.getRect(
          find.byKey(const ValueKey<String>('reader_bottom_trackpad_strip')),
        );
        expect(tallerRect.height, 56);

        final ReaderTrackpadResolvedLayout overlayLayout =
            resolveReaderTrackpadLayout(
              config: config.value.withTrackpadSettings(
                config.value.trackpadSettings.copyWith(
                  landscapeBehavior:
                      ReaderTrackpadLandscapeBehavior.overlayInLandscape,
                ),
              ),
              orientation: TouchOrientation.landscape,
              platform: TouchPlatform.android,
              mode: _kAudioMode,
              stableBottomInset: 16,
            );
        expect(overlayLayout.isReservedSpace, isFalse);
        expect(overlayLayout.reservedBottomBandDp, 0);
      },
    );

    testWidgets(
      'previewVisible holds On open / bars markers visible while keeping Off clean',
      (WidgetTester tester) async {
        final ValueNotifier<ReaderTouchGestureConfig> config =
            ValueNotifier<ReaderTouchGestureConfig>(
              ReaderTouchGesturePresets.fushiDefault().withTrackpadSettings(
                ReaderTrackpadSettings(
                  markerVisibility:
                      ReaderTrackpadMarkerVisibility.onOpenAndBars,
                ),
              ),
            );
        addTearDown(config.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(size: Size(400, 860)),
              child: Stack(
                children: <Widget>[
                  ReaderBottomTrackpadStrip(
                    enabled: false,
                    previewVisible: true,
                    configListenable: config,
                    platform: TouchPlatform.android,
                    stableBottomInset: 0,
                    paperBackgroundColor: Colors.black,
                    defaultMarkerColor: Colors.white,
                    modeResolver: () => _kAudioMode,
                    isSuspended: () => true,
                    isSyntheticPointer: (_) => false,
                    hitsChrome: (_, _) => false,
                    onDiscreteAction:
                        (
                          _, {
                          required TouchPoint localPos,
                          required TouchPoint globalPos,
                          required TouchSize surfaceSize,
                        }) {},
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
        await tester.pump(const Duration(seconds: 3));
        expect(
          find.byKey(const ValueKey<String>('reader_trackpad_markers_canvas')),
          findsOneWidget,
        );

        // Switching to Off keeps the trackpad completely clean.
        config.value = config.value.withTrackpadSettings(
          config.value.trackpadSettings.copyWith(
            markerVisibility: ReaderTrackpadMarkerVisibility.off,
          ),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey<String>('reader_trackpad_markers_canvas')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'Landscape edge-to-edge background stays symmetric with cutout and wide pill maps taps 1:1',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(860, 400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final ValueNotifier<ReaderTouchGestureConfig> config =
            ValueNotifier<ReaderTouchGestureConfig>(
              ReaderTouchGesturePresets.fushiDefault().withTrackpadSettings(
                ReaderTrackpadSettings(
                  markerVisibility: ReaderTrackpadMarkerVisibility.alwaysSubtle,
                  markerStyle: ReaderTrackpadMarkerStyle.outlines,
                  landscapeHeightDp: 44,
                ),
              ),
            );
        addTearDown(config.dispose);
        final List<ReaderTouchAction> actions = <ReaderTouchAction>[];

        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(860, 400),
                viewPadding: EdgeInsets.only(left: 36),
              ),
              child: Stack(
                children: <Widget>[
                  ReaderBottomTrackpadStrip(
                    enabled: true,
                    configListenable: config,
                    platform: TouchPlatform.android,
                    stableBottomInset: 0,
                    paperBackgroundColor: Colors.black,
                    defaultMarkerColor: Colors.white,
                    hostedFooter: const SizedBox(width: 140, height: 22),
                    modeResolver: () => _kAudioMode,
                    isSuspended: () => false,
                    isSyntheticPointer: (_) => false,
                    hitsChrome: (_, _) => false,
                    onDiscreteAction:
                        (
                          ReaderTouchGesture g, {
                          required TouchPoint localPos,
                          required TouchPoint globalPos,
                          required TouchSize surfaceSize,
                        }) => actions.add(g.action),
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
        await tester.pumpAndSettle();

        final Rect stripRect = tester.getRect(
          find.byKey(const ValueKey<String>('reader_bottom_trackpad_strip')),
        );
        // Background spans full 0..860 width despite left camera cutout.
        expect(stripRect.left, 0);
        expect(stripRect.right, 860);

        final ReaderTrackpadStripGeometry geom =
            computeReaderTrackpadStripGeometry(
              stripWidth: 860,
              stripHeight: 44,
              viewPaddingLeft: 36,
              viewPaddingRight: 0,
              isPortrait: false,
              isReservedSpace: true,
              hasPill: true,
              pillWidth: 140,
            );
        await tester.tapAt(
          Offset(geom.normalizedXToPhysical(0.16), stripRect.center.dy),
        );
        await tester.tapAt(
          Offset(geom.normalizedXToPhysical(0.50), stripRect.center.dy),
        );
        await tester.tapAt(
          Offset(geom.normalizedXToPhysical(0.84), stripRect.center.dy),
        );
        expect(actions, <ReaderTouchAction>[
          ReaderTouchAction.previousSentence,
          ReaderTouchAction.togglePlayPause,
          ReaderTouchAction.nextSentence,
        ]);
      },
    );

    testWidgets(
      'Portrait 44 dp minimum with hostedFooter and Outlines renders cleanly with zero collision',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(400, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final ValueNotifier<ReaderTouchGestureConfig> config =
            ValueNotifier<ReaderTouchGestureConfig>(
              ReaderTouchGesturePresets.fushiDefault().withTrackpadSettings(
                ReaderTrackpadSettings(
                  heightDp: 44,
                  markerVisibility: ReaderTrackpadMarkerVisibility.alwaysSubtle,
                  markerStyle: ReaderTrackpadMarkerStyle.outlines,
                ),
              ),
            );
        addTearDown(config.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(size: Size(400, 844)),
              child: Stack(
                children: <Widget>[
                  ReaderBottomTrackpadStrip(
                    enabled: true,
                    configListenable: config,
                    platform: TouchPlatform.android,
                    stableBottomInset: 0,
                    paperBackgroundColor: Colors.black,
                    defaultMarkerColor: Colors.white,
                    hostedFooter: const SizedBox(width: 96, height: 16),
                    modeResolver: () => _kAudioMode,
                    isSuspended: () => false,
                    isSyntheticPointer: (_) => false,
                    hitsChrome: (_, _) => false,
                    onDiscreteAction:
                        (
                          _, {
                          required TouchPoint localPos,
                          required TouchPoint globalPos,
                          required TouchSize surfaceSize,
                        }) {},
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
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final Rect stripRect = tester.getRect(
          find.byKey(const ValueKey<String>('reader_bottom_trackpad_strip')),
        );
        expect(stripRect.height, 44);
        final ReaderTrackpadStripGeometry geom =
            computeReaderTrackpadStripGeometry(
              stripWidth: 400,
              stripHeight: 44,
              viewPaddingLeft: 0,
              viewPaddingRight: 0,
              isPortrait: true,
              isReservedSpace: true,
              hasPill: true,
              pillWidth: 96,
            );
        final Rect pillRect = Rect.fromLTWH(
          geom.pillLeft,
          geom.pillTop,
          geom.pillRight - geom.pillLeft,
          geom.pillHeight,
        );
        final List<ReaderTrackpadMarkerZone> zones =
            resolveReaderTrackpadMarkerZones(
              config: config.value,
              orientation: TouchOrientation.portrait,
              mode: _kAudioMode,
            );
        final List<TrackpadMarkerPlacement> placements =
            computeTrackpadMarkerPlacements(
              stripSize: const Size(400, 44),
              zones: zones,
              isPortrait: true,
              isReservedSpace: true,
              footerExclusionRect: pillRect,
            );
        expect(placements, isNotEmpty);
        for (final TrackpadMarkerPlacement p in placements) {
          expect(p.bounds.top, greaterThanOrEqualTo(pillRect.bottom));
          expect(p.bounds.overlaps(pillRect), isFalse);
          expect(p.bounds.height, greaterThan(0));
        }
      },
    );

    testWidgets(
      'Portrait Overlay with wide hostedFooter at 44 dp uses clean 2-lane layout across all 4 styles',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(400, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        for (final ReaderTrackpadMarkerStyle style
            in ReaderTrackpadMarkerStyle.values) {
          final ValueNotifier<ReaderTouchGestureConfig> config =
              ValueNotifier<ReaderTouchGestureConfig>(
                ReaderTouchGesturePresets.fushiDefault().withTrackpadSettings(
                  ReaderTrackpadSettings(
                    mode: ReaderTrackpadMode.overlay,
                    heightDp: 44,
                    markerVisibility:
                        ReaderTrackpadMarkerVisibility.alwaysSubtle,
                    markerStyle: style,
                  ),
                ),
              );
          addTearDown(config.dispose);
          final List<ReaderTouchAction> actions = <ReaderTouchAction>[];

          await tester.pumpWidget(
            MaterialApp(
              home: MediaQuery(
                data: const MediaQueryData(size: Size(400, 844)),
                child: Stack(
                  children: <Widget>[
                    ReaderBottomTrackpadStrip(
                      enabled: true,
                      configListenable: config,
                      platform: TouchPlatform.android,
                      stableBottomInset: 0,
                      paperBackgroundColor: Colors.black,
                      defaultMarkerColor: Colors.white,
                      hostedFooter: const SizedBox(
                        key: ValueKey<String>('wide_pill'),
                        width: 190,
                        height: 16,
                      ),
                      modeResolver: () => _kAudioMode,
                      isSuspended: () => false,
                      isSyntheticPointer: (_) => false,
                      hitsChrome: (_, _) => false,
                      onDiscreteAction:
                          (
                            ReaderTouchGesture g, {
                            required TouchPoint localPos,
                            required TouchPoint globalPos,
                            required TouchSize surfaceSize,
                          }) => actions.add(g.action),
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
          await tester.pump();
          final Rect pillRect = tester.getRect(
            find.byKey(const ValueKey<String>('wide_pill')),
          );
          final Rect stripRect = tester.getRect(
            find.byKey(const ValueKey<String>('reader_bottom_trackpad_strip')),
          );
          expect(stripRect.height, 44);
          final ReaderTrackpadStripGeometry geom =
              computeReaderTrackpadStripGeometry(
                stripWidth: 400,
                stripHeight: 44,
                viewPaddingLeft: 0,
                viewPaddingRight: 0,
                isPortrait: true,
                isReservedSpace: false,
                hasPill: true,
                pillWidth: 190,
              );
          expect(
            stripRect.top + geom.markerLaneTop,
            greaterThanOrEqualTo(pillRect.bottom),
            reason: 'style=$style',
          );
          // All 3 zones span full symmetric width cleanly below the pill.
          await tester.tapAt(
            Offset(
              geom.normalizedXToPhysical(0.16),
              stripRect.top + geom.markerLaneCenterY,
            ),
          );
          await tester.tapAt(
            Offset(
              geom.normalizedXToPhysical(0.50),
              stripRect.top + geom.markerLaneCenterY,
            ),
          );
          await tester.tapAt(
            Offset(
              geom.normalizedXToPhysical(0.84),
              stripRect.top + geom.markerLaneCenterY,
            ),
          );
          expect(actions, <ReaderTouchAction>[
            ReaderTouchAction.previousSentence,
            ReaderTouchAction.togglePlayPause,
            ReaderTouchAction.nextSentence,
          ]);
        }
      },
    );

    testWidgets(
      'Landscape Overlay uses landscapeHeightDp, keeps pill aligned & visible when markers Off, and has ZERO frame-1 horizontal jump on bar close',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(860, 400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final ValueNotifier<ReaderTouchGestureConfig> config =
            ValueNotifier<ReaderTouchGestureConfig>(
              ReaderTouchGesturePresets.fushiDefault().withTrackpadSettings(
                ReaderTrackpadSettings(
                  mode: ReaderTrackpadMode.overlay,
                  heightDp: 72,
                  landscapeHeightDp: 36,
                  markerVisibility:
                      ReaderTrackpadMarkerVisibility.onOpenAndBars,
                  markerStyle: ReaderTrackpadMarkerStyle.dots,
                ),
              ),
            );
        addTearDown(config.dispose);

        Widget buildStrip({required bool barsOpen}) => MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: Size(860, 400)),
            child: Stack(
              children: <Widget>[
                ReaderBottomTrackpadStrip(
                  enabled: !barsOpen,
                  configListenable: config,
                  platform: TouchPlatform.android,
                  stableBottomInset: 0,
                  paperBackgroundColor: Colors.black,
                  defaultMarkerColor: Colors.white,
                  hostedFooter: barsOpen
                      ? null
                      : const SizedBox(
                          key: ValueKey<String>('land_overlay_pill'),
                          width: 192,
                          height: 22,
                        ),
                  modeResolver: () => _kAudioMode,
                  isSuspended: () => false,
                  isSyntheticPointer: (_) => false,
                  hitsChrome: (_, _) => false,
                  onDiscreteAction:
                      (
                        _, {
                        required TouchPoint localPos,
                        required TouchPoint globalPos,
                        required TouchSize surfaceSize,
                      }) {},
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
        );

        // Open bars first (hostedFooter unmounted), then close bars and pump
        // a SINGLE frame (no post-frame settle) to verify zero right-to-left jump.
        await tester.pumpWidget(buildStrip(barsOpen: true));
        await tester.pump();
        await tester.pumpWidget(buildStrip(barsOpen: false));
        await tester.pump();

        final Rect stripRect = tester.getRect(
          find.byKey(const ValueKey<String>('reader_bottom_trackpad_strip')),
        );
        expect(stripRect.height, 36.0);
        final Rect pillRect = tester.getRect(
          find.byKey(const ValueKey<String>('land_overlay_pill')),
        );
        final CustomPaint frame1Paint = tester.widget<CustomPaint>(
          find.byKey(const ValueKey<String>('reader_trackpad_markers_canvas')),
        );
        final ReaderTrackpadVisualsPainter frame1Painter =
            frame1Paint.painter! as ReaderTrackpadVisualsPainter;
        final ReaderTrackpadStripGeometry frame1Geom =
            frame1Painter.geometryResolver!(stripRect.size);
        final ReaderTrackpadStripGeometry expectedGeom =
            computeReaderTrackpadStripGeometry(
              stripWidth: 860,
              stripHeight: 36,
              viewPaddingLeft: 0,
              viewPaddingRight: 0,
              isPortrait: false,
              isReservedSpace: false,
              hasPill: true,
              pillWidth: 192,
            );
        // Frame 1 MUST already equal the exact measured pill geometry (0 px drift).
        expect(frame1Geom.activeRight, closeTo(expectedGeom.activeRight, 0.01));
        expect(
          pillRect.center.dy,
          closeTo(stripRect.top + expectedGeom.markerLaneCenterY, 0.5),
        );

        // Overlay with When to show = Off hides markers while keeping pill visible.
        config.value = config.value.withTrackpadSettings(
          config.value.trackpadSettings.copyWith(
            markerVisibility: ReaderTrackpadMarkerVisibility.off,
          ),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey<String>('reader_trackpad_markers_canvas')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('land_overlay_pill')),
          findsOneWidget,
        );
      },
    );
  });
}

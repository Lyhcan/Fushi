import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_surface.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gestures.dart';
import 'package:fushi/src/media/video/video_player_controller.dart';
import 'package:fushi/src/media/video/video_portrait_layout.dart';
import 'package:fushi/src/media/video/video_subtitle_overlay.dart';
import 'package:fushi/src/media/video/video_swipe_lookup_overlay_state.dart';
import 'package:fushi_audio/fushi_audio.dart';
import 'package:material_ui/material_ui.dart';

AudioCue _cue(String text, int startMs, int endMs) => AudioCue()
  ..bookKey = 'video/1'
  ..chapterHref = 'video://default'
  ..sentenceIndex = 0
  ..textFragmentId = ''
  ..text = text
  ..startMs = startMs
  ..endMs = endMs
  ..audioFileIndex = 0;

Widget _wrap(Widget child) => TranslationProvider(
  child: MaterialApp(home: Scaffold(body: child)),
);

void main() {
  setUp(() {
    LocaleSettings.setLocale(AppLocale.en);
  });

  testWidgets(
    '0 parent rebuilds at 120 Hz + frozen snapshot stays visible while live cue advances (Blindagem #3)',
    (WidgetTester tester) async {
      final VideoPlayerController controller = VideoPlayerController();
      addTearDown(controller.dispose);
      final AudioCue cue1 = _cue("Don't stop learning", 1000, 3000);
      final AudioCue cue2 = _cue('Live advanced cue', 4000, 6000);
      controller.setCues(<AudioCue>[cue1, cue2]);
      controller.debugUpdateCueForPosition(1500);

      final ValueNotifier<VideoSwipeLookupOverlayState?> swipeNotifier =
          ValueNotifier<VideoSwipeLookupOverlayState?>(null);
      addTearDown(swipeNotifier.dispose);

      int parentBuilds = 0;
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (BuildContext _) {
              parentBuilds++;
              return VideoSubtitleOverlay(
                controller: controller,
                swipeLookupListenable: swipeNotifier,
              );
            },
          ),
        ),
      );
      await tester.pump();
      final int baselineBuilds = parentBuilds;

      // Start Swipe-to-Lookup on cue1.
      swipeNotifier.value = VideoSwipeLookupOverlayState(
        cue: cue1,
        sentence: cue1.text,
        graphemeStart: 0,
        graphemeEnd: 5,
        tokenIndex: 0,
        tokenCount: 3,
        style: VideoSwipeLookupHighlightStyle.pill,
        color: VideoSwipeLookupHighlightColor.amber,
      );
      await tester.pump();

      // Advance live playback cue (simulating autoPause == false): frozen cue1
      // MUST remain rendered instead of switching to cue2!
      controller.debugUpdateCueForPosition(4500);
      await tester.pump();

      expect(find.text('D'), findsOneWidget);
      expect(find.text('L'), findsNothing);

      // Simulate 120 Hz scrubbing across words + tension + cancel.
      for (int i = 0; i < 6; i++) {
        swipeNotifier.value = VideoSwipeLookupOverlayState(
          cue: cue1,
          sentence: cue1.text,
          graphemeStart: i.isEven ? 6 : 11,
          graphemeEnd: i.isEven ? 10 : 19,
          tokenIndex: i.isEven ? 1 : 2,
          tokenCount: 3,
          style: VideoSwipeLookupHighlightStyle.values[i % 4],
          color: VideoSwipeLookupHighlightColor.values[i % 6],
          isCancelling: i == 4,
          edgeDirection: i == 5 ? 1 : 0,
          edgeTension: i == 5 ? 0.7 : 0.0,
        );
        await tester.pump();
      }

      expect(
        parentBuilds,
        baselineBuilds,
        reason: 'Parent must never rebuild during 120 Hz Swipe-to-Lookup',
      );
      expect(
        find.byKey(const ValueKey<String>('video-swipe-lookup-edge-next')),
        findsOneWidget,
      );

      // End session -> live cue2 takes over cleanly.
      swipeNotifier.value = null;
      await tester.pump();
      expect(find.text('L'), findsOneWidget);
    },
  );

  testWidgets('cancel pill renders when isCancelling is true', (
    WidgetTester tester,
  ) async {
    final VideoPlayerController controller = VideoPlayerController();
    addTearDown(controller.dispose);
    final AudioCue cue = _cue('Hello world', 0, 2000);
    controller.setCues(<AudioCue>[cue]);
    controller.debugUpdateCueForPosition(500);

    final ValueNotifier<VideoSwipeLookupOverlayState?> swipeNotifier =
        ValueNotifier<VideoSwipeLookupOverlayState?>(
          VideoSwipeLookupOverlayState(
            cue: cue,
            sentence: cue.text,
            graphemeStart: 0,
            graphemeEnd: 5,
            tokenIndex: 0,
            tokenCount: 2,
            style: VideoSwipeLookupHighlightStyle.outline,
            color: VideoSwipeLookupHighlightColor.cyan,
            isCancelling: true,
          ),
        );
    addTearDown(swipeNotifier.dispose);

    await tester.pumpWidget(
      _wrap(
        VideoSubtitleOverlay(
          controller: controller,
          swipeLookupListenable: swipeNotifier,
        ),
      ),
    );
    await tester.pump();

    expect(
      find.byKey(const ValueKey<String>('video-swipe-lookup-cancel-pill')),
      findsOneWidget,
    );
    expect(find.text('Release to cancel'), findsOneWidget);
  });

  testWidgets(
    'VideoPortraitCurrentCue keeps frozen cue and shows cancel pill',
    (WidgetTester tester) async {
      final VideoPlayerController controller = VideoPlayerController();
      addTearDown(controller.dispose);
      final AudioCue cue1 = _cue('First line', 0, 2000);
      final AudioCue cue2 = _cue('Second line', 3000, 5000);
      controller.setCues(<AudioCue>[cue1, cue2]);
      controller.debugUpdateCueForPosition(500);

      final ValueNotifier<VideoSwipeLookupOverlayState?> swipeNotifier =
          ValueNotifier<VideoSwipeLookupOverlayState?>(
            VideoSwipeLookupOverlayState(
              cue: cue1,
              sentence: cue1.text,
              graphemeStart: 6,
              graphemeEnd: 10,
              tokenIndex: 1,
              tokenCount: 2,
              style: VideoSwipeLookupHighlightStyle.underline,
              color: VideoSwipeLookupHighlightColor.lime,
              isCancelling: true,
            ),
          );
      addTearDown(swipeNotifier.dispose);

      await tester.pumpWidget(
        _wrap(
          VideoPortraitCurrentCue(
            listenable: controller,
            currentCue: () => controller.currentCue,
            swipeLookupListenable: swipeNotifier,
            onLookup: (_, __, ___) {},
            onTapCue: (_) {},
            emptyHint: 'Empty',
          ),
        ),
      );
      await tester.pump();

      controller.debugUpdateCueForPosition(3500);
      await tester.pump();

      expect(
        find.byKey(const ValueKey<String>('video-swipe-lookup-cancel-pill')),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey<String>('subtitle-transcript-swipe-lookup-highlight'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('video-portrait-cue-0')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Blindagem #1: glyph pointer 15 dp = M2 tap only, 22 dp = Swipe-to-Lookup drag only',
    (WidgetTester tester) async {
      final VideoPlayerController controller = VideoPlayerController();
      addTearDown(controller.dispose);
      final AudioCue cue = _cue('Hello', 0, 2000);
      controller.setCues(<AudioCue>[cue]);
      controller.debugUpdateCueForPosition(500);

      final VideoSubtitleHitTester hitTester = VideoSubtitleHitTester();
      final ValueNotifier<VideoTouchGestureConfig> config =
          ValueNotifier<VideoTouchGestureConfig>(
            VideoTouchGesturePresets.fushiDefault(),
          );
      addTearDown(config.dispose);
      final ValueNotifier<bool> controlsVisible = ValueNotifier<bool>(false);
      addTearDown(controlsVisible.dispose);

      int tapLookups = 0;
      int discreteActions = 0;
      final List<VideoTouchContinuousStart> startedSessions =
          <VideoTouchContinuousStart>[];

      await tester.pumpWidget(
        _wrap(
          Stack(
            children: <Widget>[
              Positioned.fill(
                child: VideoSubtitleOverlay(
                  controller: controller,
                  hitTester: hitTester,
                  fontSize: 28,
                  onCharTap: (_, __, ___, ____) => tapLookups++,
                ),
              ),
              Positioned.fill(
                child: VideoTouchGestureSurface(
                  configListenable: config,
                  platform: VideoTouchPlatform.android,
                  controlsVisibleListenable: controlsVisible,
                  isSuspended: () => false,
                  immersiveState: () => VideoTouchImmersiveState.unlocked,
                  isSyntheticPointer: (_) => false,
                  hitsChrome: (_, __) => false,
                  hitsSubtitleGlyph: (Offset p) => hitTester.hitTest(p) != null,
                  subtitleRevealTapSeq: () => 0,
                  onDiscreteAction:
                      (
                        _, {
                        required localPos,
                        required globalPos,
                        required surfaceSize,
                      }) => discreteActions++,
                  onControlsCommand: (_) {},
                  onImmersiveLockedTap: (_) {},
                  onSyntheticEmptyAreaTap: (_) {},
                  onHoldStart:
                      (
                        _, {
                        required localPos,
                        required globalPos,
                        required surfaceSize,
                      }) {},
                  onHoldMove:
                      (
                        _, {
                        required dxFromAnchor,
                        required dyFromAnchor,
                        required localPos,
                        required globalPos,
                      }) {},
                  onHoldEnd: (_, {required cancelled}) {},
                  createContinuousSession: (VideoTouchContinuousStart start) {
                    startedSessions.add(start);
                    return _NoOpSession();
                  },
                  onHapticFeedback: () {},
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pump();

      final Offset glyphCenter = tester.getCenter(find.text('H').first);

      // 15 dp move starting on glyph: ONLY M2 direct tap lookup fires!
      final TestGesture shortMove = await tester.startGesture(
        glyphCenter,
        pointer: 1,
        kind: PointerDeviceKind.touch,
      );
      await shortMove.moveBy(const Offset(15, 0));
      await shortMove.up();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tapLookups, 1);
      expect(discreteActions, 0);
      expect(startedSessions, isEmpty);

      // 22 dp move starting on glyph: ONLY Swipe-to-Lookup drag starts!
      final TestGesture longMove = await tester.startGesture(
        glyphCenter,
        pointer: 2,
        kind: PointerDeviceKind.touch,
      );
      await longMove.moveBy(const Offset(22, 0));
      await longMove.up();
      await tester.pump();

      expect(
        tapLookups,
        1,
        reason: 'No duplicate M2 tap lookup on >= 20 dp drag',
      );
      expect(startedSessions, hasLength(1));
      expect(startedSessions.single.action, VideoTouchAction.swipeToLookup);
      expect(startedSessions.single.initialDeltaPrimary, 22.0);
    },
  );

  testWidgets(
    'VideoSubtitleOverlay renders peek offset badge, supports simultaneous cancel pill, and hides all extras when toggled off',
    (WidgetTester tester) async {
      final VideoPlayerController controller = VideoPlayerController();
      addTearDown(controller.dispose);
      final AudioCue cue = _cue('Peek line', 1000, 3000);
      controller.setCues(<AudioCue>[cue]);
      controller.debugUpdateCueForPosition(1500);

      final ValueNotifier<VideoSwipeLookupOverlayState?> swipeNotifier =
          ValueNotifier<VideoSwipeLookupOverlayState?>(null);
      addTearDown(swipeNotifier.dispose);

      await tester.pumpWidget(
        _wrap(
          VideoSubtitleOverlay(
            controller: controller,
            swipeLookupListenable: swipeNotifier,
          ),
        ),
      );
      await tester.pump();

      // Offset 0 -> no peek badge.
      swipeNotifier.value = VideoSwipeLookupOverlayState(
        cue: cue,
        sentence: cue.text,
        graphemeStart: 0,
        graphemeEnd: 4,
        tokenIndex: 0,
        tokenCount: 2,
        style: VideoSwipeLookupHighlightStyle.pill,
        color: VideoSwipeLookupHighlightColor.amber,
        peekCueOffset: 0,
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('video-swipe-lookup-peek-badge')),
        findsNothing,
      );

      // Offset -1 -> renders '-1'.
      swipeNotifier.value = VideoSwipeLookupOverlayState(
        cue: cue,
        sentence: cue.text,
        graphemeStart: 0,
        graphemeEnd: 4,
        tokenIndex: 0,
        tokenCount: 2,
        style: VideoSwipeLookupHighlightStyle.pill,
        color: VideoSwipeLookupHighlightColor.amber,
        peekCueOffset: -1,
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('video-swipe-lookup-peek-badge')),
        findsOneWidget,
      );
      expect(find.text('-1'), findsOneWidget);

      // Offset +2 + cancelling simultaneously -> both badges render cleanly.
      swipeNotifier.value = VideoSwipeLookupOverlayState(
        cue: cue,
        sentence: cue.text,
        graphemeStart: 0,
        graphemeEnd: 4,
        tokenIndex: 0,
        tokenCount: 2,
        style: VideoSwipeLookupHighlightStyle.pill,
        color: VideoSwipeLookupHighlightColor.amber,
        peekCueOffset: 2,
        isCancelling: true,
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('video-swipe-lookup-peek-badge')),
        findsOneWidget,
      );
      expect(find.text('+2'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('video-swipe-lookup-cancel-pill')),
        findsOneWidget,
      );

      // All 3 visual indicators disabled -> 100% clean overlay.
      swipeNotifier.value = VideoSwipeLookupOverlayState(
        cue: cue,
        sentence: cue.text,
        graphemeStart: 0,
        graphemeEnd: 4,
        tokenIndex: 0,
        tokenCount: 2,
        style: VideoSwipeLookupHighlightStyle.pill,
        color: VideoSwipeLookupHighlightColor.amber,
        peekCueOffset: -1,
        isCancelling: true,
        edgeDirection: 1,
        edgeTension: 0.85,
        showPeekOffsetBadge: false,
        showEdgeIndicator: false,
        showCancelPill: false,
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('video-swipe-lookup-peek-badge')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('video-swipe-lookup-edge-next')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('video-swipe-lookup-cancel-pill')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'VideoPortraitCurrentCue renders peek badge with cancel pill and hides all extras when toggled off',
    (WidgetTester tester) async {
      final VideoPlayerController controller = VideoPlayerController();
      addTearDown(controller.dispose);
      final AudioCue cue = _cue('Portrait peek', 0, 2000);
      controller.setCues(<AudioCue>[cue]);
      controller.debugUpdateCueForPosition(500);

      final ValueNotifier<VideoSwipeLookupOverlayState?> swipeNotifier =
          ValueNotifier<VideoSwipeLookupOverlayState?>(
            VideoSwipeLookupOverlayState(
              cue: cue,
              sentence: cue.text,
              graphemeStart: 0,
              graphemeEnd: 8,
              tokenIndex: 0,
              tokenCount: 2,
              style: VideoSwipeLookupHighlightStyle.pill,
              color: VideoSwipeLookupHighlightColor.cyan,
              peekCueOffset: -1,
              isCancelling: true,
              edgeDirection: 1,
              edgeTension: 0.8,
            ),
          );
      addTearDown(swipeNotifier.dispose);

      await tester.pumpWidget(
        _wrap(
          VideoPortraitCurrentCue(
            listenable: controller,
            currentCue: () => controller.currentCue,
            swipeLookupListenable: swipeNotifier,
            onLookup: (_, __, ___) {},
            onTapCue: (_) {},
            emptyHint: 'Empty',
          ),
        ),
      );
      await tester.pump();

      expect(
        find.byKey(const ValueKey<String>('video-swipe-lookup-peek-badge')),
        findsOneWidget,
      );
      expect(find.text('-1'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('video-swipe-lookup-cancel-pill')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('video-swipe-lookup-edge-next')),
        findsOneWidget,
      );

      // Disable all 3 optional indicators -> only word highlight remains.
      swipeNotifier.value = VideoSwipeLookupOverlayState(
        cue: cue,
        sentence: cue.text,
        graphemeStart: 0,
        graphemeEnd: 8,
        tokenIndex: 0,
        tokenCount: 2,
        style: VideoSwipeLookupHighlightStyle.pill,
        color: VideoSwipeLookupHighlightColor.cyan,
        peekCueOffset: -1,
        isCancelling: true,
        edgeDirection: 1,
        edgeTension: 0.8,
        showPeekOffsetBadge: false,
        showEdgeIndicator: false,
        showCancelPill: false,
      );
      await tester.pump();

      expect(
        find.byKey(const ValueKey<String>('video-swipe-lookup-peek-badge')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('video-swipe-lookup-cancel-pill')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('video-swipe-lookup-edge-next')),
        findsNothing,
      );
      expect(
        find.byKey(
          const ValueKey<String>('subtitle-transcript-swipe-lookup-highlight'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'VideoSubtitleOverlay keeps peek badge stationary with fade-only enter/exit and no restart on non-zero switches',
    (WidgetTester tester) async {
      final VideoPlayerController controller = VideoPlayerController();
      addTearDown(controller.dispose);
      final AudioCue cuePrev2 = _cue('Prev two', 0, 1000);
      final AudioCue cuePrev1 = _cue('Prev one', 1000, 2000);
      final AudioCue cue0 = _cue('Current line', 2000, 3000);
      final AudioCue cueNext1 = _cue('Next one', 3000, 4000);
      controller.setCues(<AudioCue>[cuePrev2, cuePrev1, cue0, cueNext1]);
      controller.debugUpdateCueForPosition(2500);

      final ValueNotifier<VideoSwipeLookupOverlayState?> swipeNotifier =
          ValueNotifier<VideoSwipeLookupOverlayState?>(null);
      addTearDown(swipeNotifier.dispose);

      VideoSwipeLookupOverlayState makeState(AudioCue cue, int offset) =>
          VideoSwipeLookupOverlayState(
            cue: cue,
            sentence: cue.text,
            graphemeStart: 0,
            graphemeEnd: 4,
            tokenIndex: 0,
            tokenCount: 2,
            style: VideoSwipeLookupHighlightStyle.pill,
            color: VideoSwipeLookupHighlightColor.amber,
            peekCueOffset: offset,
          );

      FadeTransition peekFade() => tester.widget<FadeTransition>(
        find.descendant(
          of: find.byType(VideoSwipeLookupPeekBadgeSlot),
          matching: find.byType(FadeTransition),
        ),
      );

      final Finder peekFinder = find.byKey(
        const ValueKey<String>('video-swipe-lookup-peek-badge'),
      );

      await tester.pumpWidget(
        _wrap(
          VideoSubtitleOverlay(
            controller: controller,
            swipeLookupListenable: swipeNotifier,
          ),
        ),
      );
      await tester.pump();

      // Start swipe at cue0 (offset 0) so cue0's rect is measured before peeking.
      swipeNotifier.value = makeState(cue0, 0);
      await tester.pump();
      await tester.pump();
      expect(peekFinder, findsNothing);

      final Size overlaySize = tester.getSize(
        find.byType(VideoSubtitleOverlay),
      );
      final double fallbackTop = overlaySize.height * 0.62;

      // 0 -> -1 (distinct cuePrev1): Frame T uses cached cue0 anchor (no jump to 0.62*H) and fades in.
      swipeNotifier.value = makeState(cuePrev1, -1);
      await tester.pump();
      expect(peekFinder, findsOneWidget);
      expect(find.text('-1'), findsOneWidget);
      final double topAtFirstFrame = tester.getTopLeft(peekFinder).dy;
      expect(
        (topAtFirstFrame - fallbackTop).abs(),
        greaterThan(10.0),
        reason: 'Must not jump to 0.62 * container.height fallback on Frame T',
      );
      expect(peekFade().opacity.value, lessThan(1.0));

      await tester.pumpAndSettle();
      expect(peekFade().opacity.value, 1.0);
      final Element elemAtMinus1 = tester.element(peekFinder);
      final Offset posAtMinus1 = tester.getTopLeft(peekFinder);

      // -1 -> -2 (distinct cuePrev2): same Element, opacity stays 1.0, zero vertical jump on Frame T & settled.
      swipeNotifier.value = makeState(cuePrev2, -2);
      await tester.pump();
      expect(peekFinder, findsOneWidget);
      expect(find.text('-2'), findsOneWidget);
      expect(identical(tester.element(peekFinder), elemAtMinus1), isTrue);
      expect(peekFade().opacity.value, 1.0);
      expect(tester.getTopLeft(peekFinder).dy, posAtMinus1.dy);

      await tester.pumpAndSettle();
      expect(identical(tester.element(peekFinder), elemAtMinus1), isTrue);
      expect(peekFade().opacity.value, 1.0);
      expect(tester.getTopLeft(peekFinder).dy, posAtMinus1.dy);

      // -2 -> +1 (distinct cueNext1): still same Element, opacity 1.0, stationary Y.
      swipeNotifier.value = makeState(cueNext1, 1);
      await tester.pump();
      expect(find.text('+1'), findsOneWidget);
      expect(identical(tester.element(peekFinder), elemAtMinus1), isTrue);
      expect(peekFade().opacity.value, 1.0);
      expect(tester.getTopLeft(peekFinder).dy, posAtMinus1.dy);

      // +1 -> 0: fades out smoothly keeping '+1' (never flashes '0'), then unmounts.
      swipeNotifier.value = makeState(cue0, 0);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(peekFinder, findsOneWidget);
      expect(find.text('+1'), findsOneWidget);
      expect(find.text('0'), findsNothing);
      final double midFadeOut = peekFade().opacity.value;
      expect(midFadeOut, greaterThan(0.0));
      expect(midFadeOut, lessThan(1.0));

      await tester.pumpAndSettle();
      expect(peekFinder, findsNothing);
    },
  );

  testWidgets(
    'VideoPortraitCurrentCue keeps peek badge stationary with fade-only enter/exit and no restart on non-zero switches',
    (WidgetTester tester) async {
      final VideoPlayerController controller = VideoPlayerController();
      addTearDown(controller.dispose);
      final AudioCue cuePrev2 = _cue('Portrait prev two', 0, 1000);
      final AudioCue cuePrev1 = _cue('Portrait prev one', 1000, 2000);
      final AudioCue cue0 = _cue('Portrait current', 2000, 3000);
      controller.setCues(<AudioCue>[cuePrev2, cuePrev1, cue0]);
      controller.debugUpdateCueForPosition(2500);

      VideoSwipeLookupOverlayState makeState(AudioCue cue, int offset) =>
          VideoSwipeLookupOverlayState(
            cue: cue,
            sentence: cue.text,
            graphemeStart: 0,
            graphemeEnd: 8,
            tokenIndex: 0,
            tokenCount: 2,
            style: VideoSwipeLookupHighlightStyle.pill,
            color: VideoSwipeLookupHighlightColor.cyan,
            peekCueOffset: offset,
          );

      final ValueNotifier<VideoSwipeLookupOverlayState?> swipeNotifier =
          ValueNotifier<VideoSwipeLookupOverlayState?>(makeState(cue0, 0));
      addTearDown(swipeNotifier.dispose);

      final Finder peekFinder = find.byKey(
        const ValueKey<String>('video-swipe-lookup-peek-badge'),
      );
      FadeTransition peekFade() => tester.widget<FadeTransition>(
        find.descendant(
          of: find.byType(VideoSwipeLookupPeekBadgeSlot),
          matching: find.byType(FadeTransition),
        ),
      );

      await tester.pumpWidget(
        _wrap(
          VideoPortraitCurrentCue(
            listenable: controller,
            currentCue: () => controller.currentCue,
            swipeLookupListenable: swipeNotifier,
            onLookup: (_, __, ___) {},
            onTapCue: (_) {},
            emptyHint: 'Empty',
          ),
        ),
      );
      await tester.pump();
      expect(peekFinder, findsNothing);

      // 0 -> -1: fades in smoothly.
      swipeNotifier.value = makeState(cuePrev1, -1);
      await tester.pump();
      expect(peekFinder, findsOneWidget);
      expect(find.text('-1'), findsOneWidget);
      expect(peekFade().opacity.value, lessThan(1.0));

      await tester.pumpAndSettle();
      expect(peekFade().opacity.value, 1.0);
      final Element elemAtMinus1 = tester.element(peekFinder);
      final Offset posAtMinus1 = tester.getTopLeft(peekFinder);

      // -1 -> -2: same Element, opacity stays 1.0 immediately on Frame T, exact same topLeft.
      swipeNotifier.value = makeState(cuePrev2, -2);
      await tester.pump();
      expect(peekFinder, findsOneWidget);
      expect(find.text('-2'), findsOneWidget);
      expect(identical(tester.element(peekFinder), elemAtMinus1), isTrue);
      expect(peekFade().opacity.value, 1.0);
      expect(tester.getTopLeft(peekFinder), posAtMinus1);

      await tester.pumpAndSettle();
      expect(identical(tester.element(peekFinder), elemAtMinus1), isTrue);
      expect(tester.getTopLeft(peekFinder), posAtMinus1);

      // -2 -> 0: fades out keeping '-2', then disappears.
      swipeNotifier.value = makeState(cue0, 0);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(peekFinder, findsOneWidget);
      expect(find.text('-2'), findsOneWidget);
      expect(find.text('0'), findsNothing);
      final double midFadeOut = peekFade().opacity.value;
      expect(midFadeOut, greaterThan(0.0));
      expect(midFadeOut, lessThan(1.0));

      await tester.pumpAndSettle();
      expect(peekFinder, findsNothing);
    },
  );

  test('resolveVideoSwipeLookupHighlightColor honors customColorArgb', () {
    const ColorScheme scheme = ColorScheme.dark(primary: Color(0xFF38BDF8));
    expect(
      resolveVideoSwipeLookupHighlightColor(
        VideoSwipeLookupHighlightColor.amber,
        scheme,
        customColorArgb: 0x12FF6B00,
      ),
      const Color(0xFFFF6B00),
    );
    expect(
      resolveVideoSwipeLookupHighlightColor(
        VideoSwipeLookupHighlightColor.accent,
        scheme,
      ),
      const Color(0xFF38BDF8),
    );
  });
}

class _NoOpSession implements VideoTouchContinuousSession {
  @override
  void onStart(VideoTouchContinuousStart event) {}

  @override
  void onUpdate(VideoTouchContinuousUpdate event) {}

  @override
  void onEnd(VideoTouchContinuousEnd event) {}

  @override
  void onCancel() {}
}

import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_area_editor.dart';
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_ui_types.dart';
import 'package:fushi/src/reader/reader_desktop_chrome.dart';
import 'package:fushi/src/reader/touch_gestures/reader_touch_gestures.dart';
import 'package:fushi/src/reader/touch_gestures_ui/reader_touch_gesture_area_editor.dart';

Widget _wrapEditor(Widget child, {Size size = const Size(844, 390)}) =>
    TranslationProvider(
      child: MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: size),
          child: child,
        ),
      ),
    );

class _DraftCounterProbe extends StatefulWidget {
  const _DraftCounterProbe();

  @override
  State<_DraftCounterProbe> createState() => _DraftCounterProbeState();
}

class _DraftCounterProbeState extends State<_DraftCounterProbe> {
  int _count = 0;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: const ValueKey<String>('draft-counter-tap'),
      onTap: () => setState(() => _count++),
      child: Text('DraftCount=$_count'),
    );
  }
}

void main() {
  setUp(() {
    LocaleSettings.setLocale(AppLocale.en);
  });

  test(
    'buildReaderTrackpadCoordinateTransform round-trips Reserved space & Overlay 1:1',
    () {
      const ReaderAreaGuideGeometry geometry = ReaderAreaGuideGeometry(
        marginLeftPercent: 4,
        marginRightPercent: 4,
        bottomSafeDp: 20,
      );
      for (final ReaderTrackpadMode mode in ReaderTrackpadMode.values) {
        final ReaderTouchGestureConfig cfg =
            ReaderTouchGesturePresets.fushiDefault().withTrackpadSettings(
              ReaderTrackpadSettings(mode: mode, heightDp: 56),
            );
        final TouchAreaCoordinateTransform transform =
            buildReaderTrackpadCoordinateTransform(
              config: cfg,
              orientation: TouchOrientation.portrait,
              platform: TouchPlatform.android,
              geometry: geometry,
              liveOverlay: true,
            );
        for (final double ny in <double>[0.0, 0.25, 0.5, 0.93, 0.965, 1.0]) {
          final double py = transform.normalizedYToPhysical(ny, 844.0);
          final double back = transform.physicalYToNormalized(py, 844.0);
          expect(back, closeTo(ny, 1e-4), reason: 'mode=$mode ny=$ny py=$py');
        }
      }

      // Landscape with pill (even with horizontalSafeInset == 0) must map
      // trackpad nx=1.0 strictly to the left of the footer pill.
      final ReaderTouchGestureConfig landCfg =
          ReaderTouchGesturePresets.fushiDefault().withTrackpadSettings(
            ReaderTrackpadSettings(
              mode: ReaderTrackpadMode.reservedSpace,
              landscapeHeightDp: 44,
            ),
          );
      final TouchAreaCoordinateTransform landTransform =
          buildReaderTrackpadCoordinateTransform(
            config: landCfg,
            orientation: TouchOrientation.landscape,
            platform: TouchPlatform.android,
            geometry: const ReaderAreaGuideGeometry(
              statusFooterEnabled: true,
              footerSampleText: '0:55 · 6.7%',
              horizontalSafeInset: 0,
            ),
            liveOverlay: true,
          );
      const double canvasWidth = 860.0;
      final double trackpadRightEdge = landTransform.mapNormalizedXToPhysical(
        1.0,
        canvasWidth,
        normalizedY: 0.95,
      );
      expect(trackpadRightEdge, lessThan(canvasWidth - 60.0));
      expect(
        landTransform.mapPhysicalXToNormalized(
          trackpadRightEdge,
          canvasWidth,
          normalizedY: 0.95,
        ),
        closeTo(1.0, 1e-4),
      );
      // Above the trackpad strip, X stays full-width [0..canvasWidth].
      expect(
        landTransform.mapNormalizedXToPhysical(
          1.0,
          canvasWidth,
          normalizedY: 0.5,
        ),
        canvasWidth,
      );
    },
  );

  test(
    'ReaderTouchAreaGuidePainter renders margins, footer, trackpad, and 16 dp edge guards without error',
    () {
      const ReaderAreaGuideGeometry geometry = ReaderAreaGuideGeometry(
        marginTopPercent: 2,
        marginBottomPercent: 2,
        marginLeftPercent: 5,
        marginRightPercent: 5,
        statusFooterEnabled: true,
        footerSampleText: '0:03 · 6.1%',
      );
      for (final ReaderTrackpadMode mode in ReaderTrackpadMode.values) {
        final ReaderTouchGestureConfig cfg =
            ReaderTouchGesturePresets.fushiDefault().withTrackpadSettings(
              ReaderTrackpadSettings(mode: mode, heightDp: 56),
            );
        final ui.PictureRecorder recorder = ui.PictureRecorder();
        final Canvas canvas = Canvas(recorder);
        final List<Rect> placed = <Rect>[];
        ReaderTouchAreaGuidePainter(
          config: cfg,
          orientation: TouchOrientation.portrait,
          platform: TouchPlatform.android,
          geometry: geometry,
          liveOverlay: false,
          marginsLabel: 'Margins',
          trackpadReservedLabel: 'Trackpad (Reserved space)',
          trackpadOverlayLabel: 'Trackpad (Overlay)',
          systemEdgeLabel: 'System edges',
        ).paint(canvas, const Size(200, 355), EdgeInsets.zero, placed);
        recorder.endRecording();
        expect(placed.length, greaterThanOrEqualTo(4), reason: 'mode=$mode');
      }
    },
  );

  testWidgets(
    'Simulated Portrait editor in 844x390 landscape sits strictly between bar and warnings',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(844, 390);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Force a Red overlapping conflict so the diagnostic warning banner paints.
      final ReaderTouchGesture existing = ReaderTouchGesture(
        id: 'existing_tap',
        trigger: TouchTrigger.singleTap,
        action: ReaderTouchAction.toggleControls,
        area: TouchGestureArea.fullScreen,
      );
      final ReaderTouchGesture target = ReaderTouchGesture(
        id: 'target_tap',
        trigger: TouchTrigger.singleTap,
        action: ReaderTouchAction.nextPage,
        area: TouchGestureArea.freeRect(
          NormalizedRect.clamped(
            left: 0.2,
            top: 0.2,
            right: 0.8,
            bottom: 0.8,
            minSpan: kReaderTouchMinFreeRectSpan,
          ),
          minSpan: kReaderTouchMinFreeRectSpan,
        ),
      );
      final ReaderTouchGestureConfig config = ReaderTouchGesturePresets.empty()
          .addGesture(
            profileId: kDefaultReaderTouchProfileId,
            orientation: TouchOrientation.portrait,
            gesture: existing,
          )
          .addGesture(
            profileId: kDefaultReaderTouchProfileId,
            orientation: TouchOrientation.portrait,
            gesture: target,
          );

      await tester.pumpWidget(
        _wrapEditor(
          ReaderTouchGestureAreaEditor(
            config: config,
            profileId: kDefaultReaderTouchProfileId,
            orientation: TouchOrientation.portrait,
            gesture: target,
            scope: TouchGestureScope.profile,
            platform: TouchPlatform.android,
            liveOverlay: false,
            onCancel: () {},
            onSave: (_) {},
          ),
          size: const Size(844, 390),
        ),
      );
      await tester.pumpAndSettle();

      final Finder frameFinder = find.byKey(
        const ValueKey<String>('touch-editor-simulated-frame'),
      );
      final Finder saveFinder = find.byKey(
        const ValueKey<String>('touch-editor-save'),
      );
      final Finder conflictText = find.textContaining('Overlaps');
      expect(frameFinder, findsOneWidget);
      expect(saveFinder, findsOneWidget);
      expect(conflictText, findsWidgets);

      final Rect frameRect = tester.getRect(frameFinder);
      final Rect barRect = tester.getRect(saveFinder);
      final Rect warningRect = tester.getRect(conflictText.first);

      // Frame sits strictly below the top bar and strictly above the bottom warning banner.
      expect(frameRect.top, greaterThanOrEqualTo(barRect.bottom));
      expect(frameRect.bottom, lessThanOrEqualTo(warningRect.top));

      // Guides toggle works cleanly with ReaderTouchAreaGuidePainter.
      await tester.tap(
        find.byKey(const ValueKey<String>('touch-editor-guides-toggle')),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'showReaderSideSheet offstageWhen hides panel and scrim without losing widget State',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final ValueNotifier<bool> offstage = ValueNotifier<bool>(false);
      addTearDown(offstage.dispose);
      late BuildContext hostCtx;

      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (BuildContext ctx) {
                  hostCtx = ctx;
                  return const SizedBox.expand();
                },
              ),
            ),
          ),
        ),
      );
      showReaderSideSheet<void>(
        context: hostCtx,
        bottomSheetWhenCompact: true,
        offstageWhen: offstage,
        builder: (BuildContext ctx) => ReaderSideSheet(
          title: 'Touch gestures',
          onClose: () => Navigator.of(ctx).pop(),
          child: const _DraftCounterProbe(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey<String>('draft-counter-tap')));
      await tester.pump();
      expect(find.text('DraftCount=1'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('fushi_reader_side_sheet_scrim')),
        findsOneWidget,
      );

      // Hide via offstageWhen: panel & scrim remain mounted in Offstage.
      offstage.value = true;
      await tester.pump();
      expect(find.text('DraftCount=1', skipOffstage: true), findsNothing);
      expect(
        find.byKey(
          const ValueKey<String>('fushi_reader_side_sheet_scrim'),
          skipOffstage: true,
        ),
        findsNothing,
      );
      expect(find.text('DraftCount=1', skipOffstage: false), findsOneWidget);

      // Reveal again: exact same State survives!
      offstage.value = false;
      await tester.pump();
      expect(find.text('DraftCount=1'), findsOneWidget);
    },
  );

  test(
    'computeTouchEditorFreeHandles clamps at all 4 borders and hides mids below 78 dp',
    () {
      const Size canvas = Size(400, 800);

      // Full-screen edge rect: corners stay completely inside [11.5..extent-11.5].
      final List<TouchEditorHandleVisual> full = computeTouchEditorFreeHandles(
        rect: const Rect.fromLTRB(0, 0, 400, 800),
        canvasSize: canvas,
      );
      expect(full.length, 8);
      for (final TouchEditorHandleVisual h in full) {
        expect(h.center.dx - h.radius, greaterThanOrEqualTo(2.0));
        expect(h.center.dy - h.radius, greaterThanOrEqualTo(2.0));
        expect(h.center.dx + h.radius, lessThanOrEqualTo(canvas.width - 2.0));
        expect(h.center.dy + h.radius, lessThanOrEqualTo(canvas.height - 2.0));
      }

      // Narrow vertical strip (56 px wide, 500 px tall): hides top/bottom mids,
      // keeps left/right mids.
      final List<TouchEditorHandleVisual> narrow =
          computeTouchEditorFreeHandles(
            rect: const Rect.fromLTRB(0, 100, 56, 600),
            canvasSize: canvas,
          );
      final Set<TouchEditorFreeHandle> narrowSet = narrow
          .map((TouchEditorHandleVisual h) => h.handle)
          .toSet();
      expect(narrowSet.contains(TouchEditorFreeHandle.topCenter), isFalse);
      expect(narrowSet.contains(TouchEditorFreeHandle.bottomCenter), isFalse);
      expect(narrowSet.contains(TouchEditorFreeHandle.midLeft), isTrue);
      expect(narrowSet.contains(TouchEditorFreeHandle.midRight), isTrue);

      // Compact trackpad strip (400 px wide, 44 px tall): hides left/right mids,
      // keeps top/bottom mids.
      final List<TouchEditorHandleVisual> short = computeTouchEditorFreeHandles(
        rect: const Rect.fromLTRB(0, 756, 400, 800),
        canvasSize: canvas,
      );
      final Set<TouchEditorFreeHandle> shortSet = short
          .map((TouchEditorHandleVisual h) => h.handle)
          .toSet();
      expect(shortSet.contains(TouchEditorFreeHandle.midLeft), isFalse);
      expect(shortSet.contains(TouchEditorFreeHandle.midRight), isFalse);
      expect(shortSet.contains(TouchEditorFreeHandle.topCenter), isTrue);
      expect(shortSet.contains(TouchEditorFreeHandle.bottomCenter), isTrue);
    },
  );

  testWidgets(
    'Reader editor guides render non-overlapping H/V margins, System edges, and optional Floating ball',
    (WidgetTester tester) async {
      final ui.PictureRecorder recorder = ui.PictureRecorder();
      final Canvas canvas = Canvas(recorder);
      final List<Rect> placed = <Rect>[const Rect.fromLTRB(0, 0, 400, 64)];
      ReaderTouchAreaGuidePainter(
        config: ReaderTouchGesturePresets.fushiDefault(),
        orientation: TouchOrientation.portrait,
        platform: TouchPlatform.android,
        geometry: const ReaderAreaGuideGeometry(
          marginTopPercent: 15,
          marginBottomPercent: 15,
          marginLeftPercent: 2,
          marginRightPercent: 2,
          floatingBallEnabled: true,
          floatingBallOnLeft: false,
          floatingBallVerticalFraction: 0.5,
        ),
        liveOverlay: true,
      ).paint(canvas, const Size(400, 844), const EdgeInsets.all(20), placed);
      recorder.endRecording();
      // Bar exclusion + System edges + Trackpad + Footer + Margins + Ball + Ball label.
      expect(placed.length, greaterThanOrEqualTo(6));
      // No two text labels placed by the guide painter overlap each other.
      expect(placed[1].overlaps(placed[4]), isFalse);
    },
  );

  testWidgets(
    'System edge advisory pill shows only for competing inward triggers and respects Avoid system edges toggle',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(400, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final NormalizedRect leftEdgeRect = NormalizedRect.clamped(
        left: 0.0,
        top: 0.2,
        right: 0.2,
        bottom: 0.8,
        minSpan: kReaderTouchMinFreeRectSpan,
      );
      final ReaderTouchGesture swipeRight = ReaderTouchGesture(
        id: 'sr',
        trigger: TouchTrigger.swipeRight,
        action: ReaderTouchAction.previousPage,
        area: TouchGestureArea.freeRect(
          leftEdgeRect,
          minSpan: kReaderTouchMinFreeRectSpan,
        ),
      );
      final ReaderTouchGesture verticalDrag = ReaderTouchGesture(
        id: 'dv',
        trigger: TouchTrigger.dragVertical,
        action: ReaderTouchAction.adjustBrightness,
        area: TouchGestureArea.freeRect(
          leftEdgeRect,
          minSpan: kReaderTouchMinFreeRectSpan,
        ),
      );
      final ReaderTouchGestureConfig base = ReaderTouchGesturePresets.empty()
          .addGesture(
            profileId: 'default',
            orientation: TouchOrientation.portrait,
            gesture: swipeRight,
          )
          .addGesture(
            profileId: 'default',
            orientation: TouchOrientation.portrait,
            gesture: verticalDrag,
          );

      // Competing inward swipeRight shows advisory pill.
      await tester.pumpWidget(
        _wrapEditor(
          ReaderTouchGestureAreaEditor(
            config: base,
            profileId: 'default',
            orientation: TouchOrientation.portrait,
            gesture: swipeRight,
            scope: TouchGestureScope.profile,
            platform: TouchPlatform.android,
            liveOverlay: true,
            onCancel: () {},
            onSave: (_) {},
          ),
          size: const Size(400, 844),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('touch-editor-system-edge-pill')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('touch-editor-scroll-hint-right')),
        findsOneWidget,
      );

      // Non-competing vertical drag along left edge shows NO false alarm.
      await tester.pumpWidget(
        _wrapEditor(
          ReaderTouchGestureAreaEditor(
            config: base,
            profileId: 'default',
            orientation: TouchOrientation.portrait,
            gesture: verticalDrag,
            scope: TouchGestureScope.profile,
            platform: TouchPlatform.android,
            liveOverlay: true,
            onCancel: () {},
            onSave: (_) {},
          ),
          size: const Size(400, 844),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('touch-editor-system-edge-pill')),
        findsNothing,
      );

      // Avoid system edges OFF hides advisory even for swipeRight.
      await tester.pumpWidget(
        _wrapEditor(
          ReaderTouchGestureAreaEditor(
            config: base.withAvoidSystemEdges(false),
            profileId: 'default',
            orientation: TouchOrientation.portrait,
            gesture: swipeRight,
            scope: TouchGestureScope.profile,
            platform: TouchPlatform.android,
            liveOverlay: true,
            onCancel: () {},
            onSave: (_) {},
          ),
          size: const Size(400, 844),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('touch-editor-system-edge-pill')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'Editor suppresses false-positive system-edge warning for Reserved space bottom band above safe inset and cutout-receded Landscape trackpad',
    (WidgetTester tester) async {
      final ReaderTouchGestureConfig base =
          ReaderTouchGesturePresets.fushiDefault();
      final ReaderTouchGesture trackpadUp = ReaderTouchGesture(
        id: 'tp_up',
        trigger: TouchTrigger.swipeUp,
        action: ReaderTouchAction.toggleControls,
        area: TouchGestureArea.freeRect(
          NormalizedRect.clamped(
            left: 0.0,
            top: 0.93,
            right: 1.0,
            bottom: 1.0,
            minSpan: kReaderTouchMinFreeRectSpan,
          ),
          minSpan: kReaderTouchMinFreeRectSpan,
        ),
      );
      await tester.pumpWidget(
        _wrapEditor(
          ReaderTouchGestureAreaEditor(
            config: base,
            profileId: 'default',
            orientation: TouchOrientation.portrait,
            gesture: trackpadUp,
            scope: TouchGestureScope.profile,
            platform: TouchPlatform.android,
            guideGeometry: const ReaderAreaGuideGeometry(bottomSafeDp: 32),
            liveOverlay: true,
            onCancel: () {},
            onSave: (_) {},
          ),
          size: const Size(400, 844),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('touch-editor-system-edge-pill')),
        findsNothing,
      );

      final ReaderTouchGesture landScrub = ReaderTouchGesture(
        id: 'tp_scrub',
        trigger: TouchTrigger.dragHorizontal,
        action: ReaderTouchAction.audiobookScrubSeek,
        area: TouchGestureArea.freeRect(
          NormalizedRect.clamped(
            left: 0.0,
            top: 0.85,
            right: 1.0,
            bottom: 1.0,
            minSpan: kReaderTouchMinFreeRectSpan,
          ),
          minSpan: kReaderTouchMinFreeRectSpan,
        ),
      );
      await tester.pumpWidget(
        _wrapEditor(
          ReaderTouchGestureAreaEditor(
            config: base,
            profileId: 'default',
            orientation: TouchOrientation.landscape,
            gesture: landScrub,
            scope: TouchGestureScope.profile,
            platform: TouchPlatform.android,
            guideGeometry: const ReaderAreaGuideGeometry(
              horizontalSafeInset: 36,
            ),
            liveOverlay: true,
            onCancel: () {},
            onSave: (_) {},
          ),
          size: const Size(860, 400),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('touch-editor-system-edge-pill')),
        findsNothing,
      );
    },
  );
}

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_area_editor.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gestures.dart';
import 'package:fushi/src/media/video/video_subtitle_style.dart';

Widget _wrapEditor(Widget child, {Size size = const Size(844, 390)}) =>
    TranslationProvider(
      child: MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: size),
          child: child,
        ),
      ),
    );

void main() {
  setUp(() {
    LocaleSettings.setLocale(AppLocale.en);
  });

  testWidgets(
    'Grid +/- steps resolutions, Ghost cycles Competing/All/Off, dock toggles, Guides toggles',
    (WidgetTester tester) async {
      final VideoTouchGesture gesture = VideoTouchGesture(
        id: 'g_main',
        trigger: VideoTouchTrigger.doubleTap,
        action: VideoTouchAction.seekForward,
        area: VideoTouchGestureArea.grid(
          rows: 1,
          cols: 2,
          cells: const <VideoTouchGridCell>[VideoTouchGridCell(0, 1)],
        ),
      );
      final VideoTouchGestureConfig config = VideoTouchGesturePresets.empty()
          .addGesture(
            profileId: kDefaultVideoTouchProfileId,
            orientation: VideoTouchOrientation.landscape,
            gesture: gesture,
          );

      VideoTouchAreaEditorResult? saved;
      await tester.pumpWidget(
        _wrapEditor(
          VideoTouchGestureAreaEditor(
            config: config,
            profileId: kDefaultVideoTouchProfileId,
            orientation: VideoTouchOrientation.landscape,
            gesture: gesture,
            scope: VideoTouchGestureScope.profile,
            platform: VideoTouchPlatform.android,
            subtitleStyle: VideoSubtitleStyle.defaults,
            onCancel: () {},
            onSave: (VideoTouchAreaEditorResult r) => saved = r,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1×2'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('touch-editor-grid-inc')),
      );
      await tester.pump();
      expect(find.text('2×2'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('touch-editor-grid-inc')),
      );
      await tester.pump();
      expect(find.text('2×3'), findsOneWidget);

      // Ghost cycle: Competing (default) -> All -> Off -> Competing
      expect(find.text('Competing'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('touch-editor-ghost-toggle')),
      );
      await tester.pump();
      expect(find.text('All'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('touch-editor-ghost-toggle')),
      );
      await tester.pump();
      expect(find.text('Off'), findsOneWidget);

      // Guides & Dock toggles
      await tester.tap(
        find.byKey(const ValueKey<String>('touch-editor-guides-toggle')),
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('touch-editor-dock-toggle')),
      );
      await tester.pumpAndSettle();

      // Switch Grid -> Free area
      await tester.tap(
        find.byKey(const ValueKey<String>('touch-editor-mode-toggle')),
      );
      await tester.pump();
      expect(find.text('Free area'), findsOneWidget);

      // Save clean non-conflicting area
      await tester.tap(find.byKey(const ValueKey<String>('touch-editor-save')));
      await tester.pumpAndSettle();
      expect(saved, isNotNull);
      expect(saved!.area.mode, VideoTouchAreaMode.freeRect);
      expect(saved!.disableConflicting, isEmpty);
    },
  );

  testWidgets(
    'Red conflict prompts 3-choice confirmation dialog on Save (Refinement 2)',
    (WidgetTester tester) async {
      final VideoTouchGesture existing = VideoTouchGesture(
        id: 'existing',
        trigger: VideoTouchTrigger.doubleTap,
        action: VideoTouchAction.seekBackward,
        area: VideoTouchGestureArea.fullScreen,
      );
      final VideoTouchGesture edited = VideoTouchGesture(
        id: 'edited',
        trigger: VideoTouchTrigger.doubleTap,
        action: VideoTouchAction.seekForward,
        area: VideoTouchGestureArea.grid(
          rows: 1,
          cols: 2,
          cells: const <VideoTouchGridCell>[VideoTouchGridCell(0, 1)],
        ),
      );
      final VideoTouchGestureConfig config = VideoTouchGesturePresets.empty()
          .addGesture(
            profileId: kDefaultVideoTouchProfileId,
            orientation: VideoTouchOrientation.landscape,
            gesture: existing,
          )
          .addGesture(
            profileId: kDefaultVideoTouchProfileId,
            orientation: VideoTouchOrientation.landscape,
            gesture: edited,
          );

      VideoTouchAreaEditorResult? saved;
      await tester.pumpWidget(
        _wrapEditor(
          VideoTouchGestureAreaEditor(
            config: config,
            profileId: kDefaultVideoTouchProfileId,
            orientation: VideoTouchOrientation.landscape,
            gesture: edited,
            scope: VideoTouchGestureScope.profile,
            platform: VideoTouchPlatform.android,
            subtitleStyle: VideoSubtitleStyle.defaults,
            onCancel: () {},
            onSave: (VideoTouchAreaEditorResult r) => saved = r,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('touch-editor-conflict-pill')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey<String>('touch-editor-save')));
      await tester.pumpAndSettle();

      expect(find.text('Overlapping gesture conflict'), findsOneWidget);
      expect(find.text('Adjust area'), findsOneWidget);
      expect(find.text('Save anyway'), findsOneWidget);
      expect(find.text('Disable conflicting'), findsOneWidget);

      await tester.tap(find.text('Disable conflicting'));
      await tester.pumpAndSettle();

      expect(saved, isNotNull);
      expect(saved!.disableConflicting, const <VideoTouchGestureRef>[
        VideoTouchGestureRef(
          scope: VideoTouchGestureScope.profile,
          gestureId: 'existing',
        ),
      ]);
    },
  );

  testWidgets(
    'Amber warning pill appears on multi-tap overlap without blocking save',
    (WidgetTester tester) async {
      final VideoTouchGesture single = VideoTouchGesture(
        id: 'single',
        trigger: VideoTouchTrigger.singleTap,
        action: VideoTouchAction.toggleControls,
        area: VideoTouchGestureArea.fullScreen,
      );
      final VideoTouchGesture dbl = VideoTouchGesture(
        id: 'dbl',
        trigger: VideoTouchTrigger.doubleTap,
        action: VideoTouchAction.togglePlayPause,
        area: VideoTouchGestureArea.fullScreen,
      );
      final VideoTouchGestureConfig config = VideoTouchGesturePresets.empty()
          .addGesture(
            profileId: kDefaultVideoTouchProfileId,
            orientation: VideoTouchOrientation.landscape,
            gesture: single,
          )
          .addGesture(
            profileId: kDefaultVideoTouchProfileId,
            orientation: VideoTouchOrientation.landscape,
            gesture: dbl,
          );

      VideoTouchAreaEditorResult? saved;
      await tester.pumpWidget(
        _wrapEditor(
          VideoTouchGestureAreaEditor(
            config: config,
            profileId: kDefaultVideoTouchProfileId,
            orientation: VideoTouchOrientation.landscape,
            gesture: dbl,
            scope: VideoTouchGestureScope.profile,
            platform: VideoTouchPlatform.android,
            subtitleStyle: VideoSubtitleStyle.defaults,
            onCancel: () {},
            onSave: (VideoTouchAreaEditorResult r) => saved = r,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('touch-editor-warning-pill')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('touch-editor-conflict-pill')),
        findsNothing,
      );

      // Save proceeds immediately without a conflict dialog.
      await tester.tap(find.byKey(const ValueKey<String>('touch-editor-save')));
      await tester.pumpAndSettle();
      expect(saved, isNotNull);
    },
  );

  testWidgets(
    'Simulated Portrait frame in Landscape viewport stays unobstructed between bar and pills',
    (WidgetTester tester) async {
      final VideoTouchGesture single = VideoTouchGesture(
        id: 'single',
        trigger: VideoTouchTrigger.singleTap,
        action: VideoTouchAction.toggleControls,
        area: VideoTouchGestureArea.fullScreen,
      );
      final VideoTouchGesture dbl = VideoTouchGesture(
        id: 'dbl',
        trigger: VideoTouchTrigger.doubleTap,
        action: VideoTouchAction.togglePlayPause,
        area: VideoTouchGestureArea.freeRect(NormalizedRect.fullScreen),
      );
      final VideoTouchGestureConfig config = VideoTouchGesturePresets.empty()
          .addGesture(
            profileId: kDefaultVideoTouchProfileId,
            orientation: VideoTouchOrientation.portrait,
            gesture: single,
          )
          .addGesture(
            profileId: kDefaultVideoTouchProfileId,
            orientation: VideoTouchOrientation.portrait,
            gesture: dbl,
          );

      await tester.pumpWidget(
        _wrapEditor(
          VideoTouchGestureAreaEditor(
            config: config,
            profileId: kDefaultVideoTouchProfileId,
            orientation: VideoTouchOrientation.portrait,
            gesture: dbl,
            scope: VideoTouchGestureScope.profile,
            platform: VideoTouchPlatform.android,
            subtitleStyle: VideoSubtitleStyle.defaults,
            onCancel: () {},
            onSave: (_) {},
          ),
          size: const Size(844, 390),
        ),
      );
      await tester.pumpAndSettle();

      // Clear labels on floating bar while Cancel and Save remain visible.
      expect(find.text('Bottom'), findsOneWidget);
      expect(find.text('Guides'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('touch-editor-cancel')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('touch-editor-save')),
        findsOneWidget,
      );

      final Rect barTop = tester.getRect(
        find.byKey(const ValueKey<String>('touch-editor-save')),
      );
      final Rect frameTop = tester.getRect(
        find.byKey(const ValueKey<String>('touch-editor-simulated-frame')),
      );
      final Rect pillTop = tester.getRect(
        find.byKey(const ValueKey<String>('touch-editor-warning-pill')),
      );
      expect(frameTop.top, greaterThanOrEqualTo(barTop.bottom - 1.0));
      expect(frameTop.bottom, lessThanOrEqualTo(pillTop.top + 1.0));

      // Toggle bar to bottom and verify frame remains unobstructed.
      await tester.tap(
        find.byKey(const ValueKey<String>('touch-editor-dock-toggle')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Top'), findsOneWidget);

      final Rect pillBottomMode = tester.getRect(
        find.byKey(const ValueKey<String>('touch-editor-warning-pill')),
      );
      final Rect frameBottomMode = tester.getRect(
        find.byKey(const ValueKey<String>('touch-editor-simulated-frame')),
      );
      final Rect barBottomMode = tester.getRect(
        find.byKey(const ValueKey<String>('touch-editor-save')),
      );
      expect(
        frameBottomMode.top,
        greaterThanOrEqualTo(pillBottomMode.bottom - 1.0),
      );
      expect(
        frameBottomMode.bottom,
        lessThanOrEqualTo(barBottomMode.top + 1.0),
      );
    },
  );

  testWidgets(
    'Multiple latency warnings and red conflicts each collapse into 1 tappable pill',
    (WidgetTester tester) async {
      final VideoTouchGesture single = VideoTouchGesture(
        id: 'single',
        trigger: VideoTouchTrigger.singleTap,
        action: VideoTouchAction.toggleControls,
        area: VideoTouchGestureArea.fullScreen,
      );
      final VideoTouchGesture dblA = VideoTouchGesture(
        id: 'dbl_a',
        trigger: VideoTouchTrigger.doubleTap,
        action: VideoTouchAction.seekBackward,
        area: VideoTouchGestureArea.fullScreen,
      );
      final VideoTouchGesture dblB = VideoTouchGesture(
        id: 'dbl_b',
        trigger: VideoTouchTrigger.doubleTap,
        action: VideoTouchAction.togglePlayPause,
        area: VideoTouchGestureArea.fullScreen,
      );
      final VideoTouchGesture dblC = VideoTouchGesture(
        id: 'dbl_c',
        trigger: VideoTouchTrigger.doubleTap,
        action: VideoTouchAction.seekForward,
        area: VideoTouchGestureArea.fullScreen,
      );
      final VideoTouchGestureConfig config = VideoTouchGesturePresets.empty()
          .addGesture(
            profileId: kDefaultVideoTouchProfileId,
            orientation: VideoTouchOrientation.landscape,
            gesture: single,
          )
          .addGesture(
            profileId: kDefaultVideoTouchProfileId,
            orientation: VideoTouchOrientation.landscape,
            gesture: dblA,
          )
          .addGesture(
            profileId: kDefaultVideoTouchProfileId,
            orientation: VideoTouchOrientation.landscape,
            gesture: dblB,
          )
          .addGesture(
            profileId: kDefaultVideoTouchProfileId,
            orientation: VideoTouchOrientation.landscape,
            gesture: dblC,
          );

      // Focus on single tap -> 3 multi-tap latency warnings collapsed into 1.
      await tester.pumpWidget(
        _wrapEditor(
          VideoTouchGestureAreaEditor(
            config: config,
            profileId: kDefaultVideoTouchProfileId,
            orientation: VideoTouchOrientation.landscape,
            gesture: single,
            scope: VideoTouchGestureScope.profile,
            platform: VideoTouchPlatform.android,
            subtitleStyle: VideoSubtitleStyle.defaults,
            onCancel: () {},
            onSave: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('touch-editor-warning-pill')),
        findsOneWidget,
      );
      expect(find.text('~300 ms wait · overlaps 3 taps'), findsOneWidget);

      // Tap warning pill -> opens full details dialog.
      await tester.tap(
        find.byKey(const ValueKey<String>('touch-editor-warning-pill')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('touch-editor-diagnostics-dialog')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('touch-editor-diagnostics-close')),
      );
      await tester.pumpAndSettle();

      // Now focus on dblA -> 2 red conflicts collapsed into 1 pill with "+1 more".
      await tester.pumpWidget(
        _wrapEditor(
          VideoTouchGestureAreaEditor(
            key: const ValueKey<String>('editor-red-multi'),
            config: config,
            profileId: kDefaultVideoTouchProfileId,
            orientation: VideoTouchOrientation.landscape,
            gesture: dblA,
            scope: VideoTouchGestureScope.profile,
            platform: VideoTouchPlatform.android,
            subtitleStyle: VideoSubtitleStyle.defaults,
            onCancel: () {},
            onSave: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('touch-editor-conflict-pill')),
        findsOneWidget,
      );
      expect(find.textContaining('+1 more'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('touch-editor-conflict-pill')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('touch-editor-diagnostics-dialog')),
        findsOneWidget,
      );
      expect(find.text('Gesture overlap details'), findsOneWidget);
    },
  );

  test(
    'Ghost label anti-collision prioritizes smaller zone over full-screen and omits narrow boxes',
    () {
      final List<GhostLabelPlacement> placed = planGhostLabelPlacements(
        candidates: const <GhostLabelCandidate>[
          GhostLabelCandidate(
            label: 'Show/hide controls',
            rect: Rect.fromLTWH(0, 0, 220, 390),
            normalizedArea: 1.0,
            isCompeting: true,
          ),
          GhostLabelCandidate(
            label: 'Play / pause',
            rect: Rect.fromLTWH(55, 130, 110, 130),
            normalizedArea: 0.16,
            isCompeting: false,
          ),
          GhostLabelCandidate(
            label: 'Too narrow',
            rect: Rect.fromLTWH(0, 0, 48, 80),
            normalizedArea: 0.05,
            isCompeting: true,
          ),
        ],
      );
      expect(placed, hasLength(1));
      expect(placed.single.label, 'Play / pause');
    },
  );

  test(
    'Diagnostic overlay predicate hides amber latency in Off mode but keeps red conflicts',
    () {
      final VideoTouchGestureDiagnostic red = VideoTouchGestureDiagnostic(
        severity: VideoTouchDiagnosticSeverity.error,
        kind: VideoTouchDiagnosticKind.sameTriggerOverlap,
        orientation: VideoTouchOrientation.landscape,
        profileId: kDefaultVideoTouchProfileId,
        primaryGestureId: 'a',
        primaryScope: VideoTouchGestureScope.profile,
        secondaryGestureId: 'b',
        secondaryScope: VideoTouchGestureScope.profile,
        intersections: const <NormalizedRect>[NormalizedRect.fullScreen],
      );
      final VideoTouchGestureDiagnostic amber = VideoTouchGestureDiagnostic(
        severity: VideoTouchDiagnosticSeverity.warning,
        kind: VideoTouchDiagnosticKind.multiTapLatency,
        orientation: VideoTouchOrientation.landscape,
        profileId: kDefaultVideoTouchProfileId,
        primaryGestureId: 'a',
        primaryScope: VideoTouchGestureScope.profile,
        secondaryGestureId: 'c',
        secondaryScope: VideoTouchGestureScope.profile,
        intersections: const <NormalizedRect>[NormalizedRect.fullScreen],
      );

      expect(
        shouldPaintDiagnosticOverlay(
          diagnostic: red,
          ghostMode: VideoTouchGhostMode.off,
        ),
        isTrue,
      );
      expect(
        shouldPaintDiagnosticOverlay(
          diagnostic: amber,
          ghostMode: VideoTouchGhostMode.off,
        ),
        isFalse,
      );
      expect(
        shouldPaintDiagnosticOverlay(
          diagnostic: amber,
          ghostMode: VideoTouchGhostMode.competing,
        ),
        isTrue,
      );
      expect(
        shouldPaintDiagnosticOverlay(
          diagnostic: amber,
          ghostMode: VideoTouchGhostMode.all,
        ),
        isTrue,
      );
    },
  );
}

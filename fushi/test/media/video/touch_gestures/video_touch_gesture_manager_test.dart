import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_labels.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_manager.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gestures.dart';
import 'package:fushi/src/media/video/video_subtitle_style.dart';

Widget _wrap(Widget child, {Size size = const Size(400, 760)}) =>
    TranslationProvider(
      child: MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(size: size),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: child,
            ),
          ),
        ),
      ),
    );

void main() {
  setUp(() {
    LocaleSettings.setLocale(AppLocale.en);
  });

  test('swipeToLookup is selectable for continuous triggers only', () {
    for (final VideoTouchTrigger trigger in VideoTouchTrigger.values) {
      final List<VideoTouchAction> selectable = videoTouchSelectableActionsFor(
        trigger,
      );
      if (trigger.kind == VideoTouchTriggerKind.continuous) {
        expect(
          selectable,
          contains(VideoTouchAction.swipeToLookup),
          reason: 'swipeToLookup must be selectable on $trigger',
        );
      } else {
        expect(
          selectable,
          isNot(contains(VideoTouchAction.swipeToLookup)),
          reason: 'swipeToLookup is continuous-only ($trigger)',
        );
      }
    }
  });

  testWidgets(
    'Empty state shows Add your first gesture, Load defaults, and anti-lockout notice',
    (WidgetTester tester) async {
      final ValueNotifier<VideoTouchGestureConfig> config =
          ValueNotifier<VideoTouchGestureConfig>(
            VideoTouchGesturePresets.empty(),
          );
      addTearDown(config.dispose);

      await tester.pumpWidget(
        _wrap(
          VideoTouchGestureManager(
            configListenable: config,
            onConfigChanged: (VideoTouchGestureConfig next) =>
                config.value = next,
            subtitleStyle: VideoSubtitleStyle.defaults,
            initialOrientation: VideoTouchOrientation.landscape,
            platform: VideoTouchPlatform.android,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('touch-empty-state')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('touch-anti-lockout-notice')),
        findsOneWidget,
      );
      expect(find.text('Add your first gesture'), findsOneWidget);
      expect(find.text('Load Fushi defaults'), findsOneWidget);

      // Refinement 1: canceling new draft saves ZERO junk gestures.
      await tester.tap(
        find.byKey(const ValueKey<String>('touch-add-first-button')),
      );
      await tester.pumpAndSettle();
      expect(find.text('New gesture'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('touch-advanced-cancel')),
      );
      await tester.pumpAndSettle();
      expect(config.value.activeProfile.landscape, isEmpty);

      // Load Fushi defaults populates gestures and clears anti-lockout warning.
      await tester.tap(
        find.byKey(const ValueKey<String>('touch-load-defaults-button')),
      );
      await tester.pumpAndSettle();
      expect(config.value.activeProfile.landscape, isNotEmpty);
      expect(
        find.byKey(const ValueKey<String>('touch-anti-lockout-notice')),
        findsNothing,
      );
    },
  );

  testWidgets('Compact 400dp landscape sheet renders cards without overflow', (
    WidgetTester tester,
  ) async {
    final ValueNotifier<VideoTouchGestureConfig> config =
        ValueNotifier<VideoTouchGestureConfig>(
          VideoTouchGesturePresets.fushiDefault(),
        );
    addTearDown(config.dispose);

    await tester.pumpWidget(
      _wrap(
        SizedBox(
          width: 368, // 400dp side sheet minus horizontal padding
          child: VideoTouchGestureManager(
            configListenable: config,
            onConfigChanged: (VideoTouchGestureConfig next) =>
                config.value = next,
            subtitleStyle: VideoSubtitleStyle.defaults,
            initialOrientation: VideoTouchOrientation.landscape,
            platform: VideoTouchPlatform.android,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Single tap'), findsOneWidget);
    expect(find.text('Hold & release'), findsOneWidget);
  });

  testWidgets(
    'Duplicate mirrored creates flipped profile and preserves global gestures',
    (WidgetTester tester) async {
      final VideoTouchGestureConfig seed = VideoTouchGesturePresets.empty()
          .addGesture(
            profileId: kDefaultVideoTouchProfileId,
            orientation: VideoTouchOrientation.landscape,
            gesture: VideoTouchGesture(
              id: 'left_swipe',
              trigger: VideoTouchTrigger.swipeLeft,
              action: VideoTouchAction.seekForward,
              area: VideoTouchGestureArea.grid(
                rows: 1,
                cols: 3,
                cells: const <VideoTouchGridCell>[VideoTouchGridCell(0, 0)],
              ),
            ),
          )
          .addGlobalGesture(
            orientation: VideoTouchOrientation.landscape,
            gesture: VideoTouchGesture(
              id: 'global_controls',
              trigger: VideoTouchTrigger.singleTap,
              action: VideoTouchAction.toggleControls,
              area: VideoTouchGestureArea.fullScreen,
            ),
          );
      final ValueNotifier<VideoTouchGestureConfig> config =
          ValueNotifier<VideoTouchGestureConfig>(seed);
      addTearDown(config.dispose);

      await tester.pumpWidget(
        _wrap(
          VideoTouchGestureManager(
            configListenable: config,
            onConfigChanged: (VideoTouchGestureConfig next) =>
                config.value = next,
            subtitleStyle: VideoSubtitleStyle.defaults,
            initialOrientation: VideoTouchOrientation.landscape,
            platform: VideoTouchPlatform.android,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey<String>('touch-profile-menu')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Duplicate mirrored'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('touch-mirror-confirm')),
      );
      await tester.pumpAndSettle();

      expect(config.value.profiles, hasLength(2));
      expect(config.value.globalGestures.landscape, hasLength(1));
      final VideoTouchGesture mirrored =
          config.value.activeProfile.landscape.single;
      expect(mirrored.trigger, VideoTouchTrigger.swipeRight);
      expect(mirrored.action, VideoTouchAction.seekForward);
      expect(mirrored.area.containsCell(0, 2), isTrue);
    },
  );

  testWidgets('Global switch warns about conflict in an inactive profile', (
    WidgetTester tester,
  ) async {
    final VideoTouchGestureConfig seed = VideoTouchGesturePresets.empty()
        .addGesture(
          profileId: kDefaultVideoTouchProfileId,
          orientation: VideoTouchOrientation.landscape,
          gesture: VideoTouchGesture(
            id: 'p1_double',
            trigger: VideoTouchTrigger.doubleTap,
            action: VideoTouchAction.togglePlayPause,
            area: VideoTouchGestureArea.fullScreen,
          ),
        )
        .createProfile(
          name: 'Left Hand',
          landscape: <VideoTouchGesture>[
            VideoTouchGesture(
              id: 'p2_double',
              trigger: VideoTouchTrigger.doubleTap,
              action: VideoTouchAction.nextSubtitle,
              area: VideoTouchGestureArea.fullScreen,
            ),
          ],
          activate: false,
        );
    final ValueNotifier<VideoTouchGestureConfig> config =
        ValueNotifier<VideoTouchGestureConfig>(seed);
    addTearDown(config.dispose);

    await tester.pumpWidget(
      _wrap(
        VideoTouchGestureManager(
          configListenable: config,
          onConfigChanged: (VideoTouchGestureConfig next) =>
              config.value = next,
          subtitleStyle: VideoSubtitleStyle.defaults,
          initialOrientation: VideoTouchOrientation.landscape,
          platform: VideoTouchPlatform.android,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('touch-gesture-settings-p1_double')),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('touch-advanced-global-switch')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('touch-advanced-global-conflict')),
      findsOneWidget,
    );
    expect(find.textContaining('Left Hand'), findsOneWidget);
  });

  test(
    'Sentence-saving, mining, and subtitle copy actions are selectable for double tap',
    () {
      final List<VideoTouchAction> selectable = videoTouchSelectableActionsFor(
        VideoTouchTrigger.doubleTap,
      );
      expect(
        selectable,
        containsAll(<VideoTouchAction>[
          VideoTouchAction.toggleFavoriteSentence,
          VideoTouchAction.openMineQueue,
          VideoTouchAction.copyCurrentSubtitle,
          VideoTouchAction.copyCurrentSecondarySubtitle,
        ]),
      );
    },
  );

  testWidgets(
    'Latency-only gesture card shows calm ~ms badge instead of Warning and updates with slider value',
    (WidgetTester tester) async {
      final VideoTouchGestureConfig seed = VideoTouchGesturePresets.empty()
          .addGesture(
            profileId: kDefaultVideoTouchProfileId,
            orientation: VideoTouchOrientation.landscape,
            gesture: VideoTouchGesture(
              id: 'tap_single',
              trigger: VideoTouchTrigger.singleTap,
              action: VideoTouchAction.toggleControls,
              area: VideoTouchGestureArea.fullScreen,
            ),
          )
          .addGesture(
            profileId: kDefaultVideoTouchProfileId,
            orientation: VideoTouchOrientation.landscape,
            gesture: VideoTouchGesture(
              id: 'tap_double',
              trigger: VideoTouchTrigger.doubleTap,
              action: VideoTouchAction.togglePlayPause,
              area: VideoTouchGestureArea.fullScreen,
            ),
          );
      final ValueNotifier<VideoTouchGestureConfig> config =
          ValueNotifier<VideoTouchGestureConfig>(seed);
      addTearDown(config.dispose);

      await tester.pumpWidget(
        _wrap(
          VideoTouchGestureManager(
            configListenable: config,
            onConfigChanged: (VideoTouchGestureConfig next) =>
                config.value = next,
            subtitleStyle: VideoSubtitleStyle.defaults,
            initialOrientation: VideoTouchOrientation.landscape,
            platform: VideoTouchPlatform.android,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(
          const ValueKey<String>('touch-gesture-latency-badge-tap_single'),
        ),
        findsOneWidget,
      );
      expect(find.text('~300 ms'), findsNWidgets(2));
      expect(find.text('Warning'), findsNothing);

      // Update multiTapWindowMs -> calm badge reflects live value.
      config.value = config.value.copyWith(
        settings: config.value.settings.copyWith(multiTapWindowMs: 200),
      );
      await tester.pumpAndSettle();
      expect(find.text('~200 ms'), findsNWidgets(2));
      expect(find.text('Warning'), findsNothing);
    },
  );

  testWidgets(
    'Real warning (dangling profile target) keeps Warning badge; red conflict keeps Conflict badge',
    (WidgetTester tester) async {
      final VideoTouchGestureConfig seed = VideoTouchGesturePresets.empty()
          .addGesture(
            profileId: kDefaultVideoTouchProfileId,
            orientation: VideoTouchOrientation.landscape,
            gesture: VideoTouchGesture(
              id: 'dangling_switch',
              trigger: VideoTouchTrigger.tripleTap,
              action: VideoTouchAction.switchGestureProfile,
              area: VideoTouchGestureArea.fullScreen,
              params: const <String, Object?>{
                VideoTouchParamKeys.mode: 'specific',
                VideoTouchParamKeys.targetProfileId: 'deleted_profile_id',
              },
            ),
          )
          .addGesture(
            profileId: kDefaultVideoTouchProfileId,
            orientation: VideoTouchOrientation.landscape,
            gesture: VideoTouchGesture(
              id: 'red_a',
              trigger: VideoTouchTrigger.doubleTap,
              action: VideoTouchAction.seekBackward,
              area: VideoTouchGestureArea.fullScreen,
            ),
          )
          .addGesture(
            profileId: kDefaultVideoTouchProfileId,
            orientation: VideoTouchOrientation.landscape,
            gesture: VideoTouchGesture(
              id: 'red_b',
              trigger: VideoTouchTrigger.doubleTap,
              action: VideoTouchAction.seekForward,
              area: VideoTouchGestureArea.fullScreen,
            ),
          );
      final ValueNotifier<VideoTouchGestureConfig> config =
          ValueNotifier<VideoTouchGestureConfig>(seed);
      addTearDown(config.dispose);

      await tester.pumpWidget(
        _wrap(
          VideoTouchGestureManager(
            configListenable: config,
            onConfigChanged: (VideoTouchGestureConfig next) =>
                config.value = next,
            subtitleStyle: VideoSubtitleStyle.defaults,
            initialOrientation: VideoTouchOrientation.landscape,
            platform: VideoTouchPlatform.android,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Warning'), findsOneWidget);
      expect(find.text('Conflict'), findsNWidgets(2));
    },
  );

  testWidgets(
    'Swipe-to-Lookup advanced sheet toggles peek mode and visual indicator options conditionally',
    (WidgetTester tester) async {
      final VideoTouchGestureConfig seed = VideoTouchGesturePresets.empty()
          .addGesture(
            profileId: kDefaultVideoTouchProfileId,
            orientation: VideoTouchOrientation.landscape,
            gesture: VideoTouchGesture(
              id: 'swipe_lookup_1',
              trigger: VideoTouchTrigger.dragHorizontal,
              action: VideoTouchAction.swipeToLookup,
              area: VideoTouchGestureArea.fullScreen,
            ),
          );
      final ValueNotifier<VideoTouchGestureConfig> config =
          ValueNotifier<VideoTouchGestureConfig>(seed);
      addTearDown(config.dispose);

      await tester.pumpWidget(
        _wrap(
          VideoTouchGestureManager(
            configListenable: config,
            onConfigChanged: (VideoTouchGestureConfig next) =>
                config.value = next,
            subtitleStyle: VideoSubtitleStyle.defaults,
            initialOrientation: VideoTouchOrientation.landscape,
            platform: VideoTouchPlatform.android,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(
          const ValueKey<String>('touch-gesture-settings-swipe_lookup_1'),
        ),
      );
      await tester.pumpAndSettle();

      // Default: edgeNavigation = ON, mode = peek -> all controls visible.
      expect(
        find.byKey(const ValueKey<String>('touch-swipe-edge-mode')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('touch-swipe-show-peek-badge')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('touch-swipe-show-edge-indicator')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('touch-swipe-show-cancel-pill')),
        findsOneWidget,
      );

      // Switch to Seek mode -> peek offset badge toggle hides, edge indicator stays.
      final Finder seekSegment = find.text('Seek video');
      await tester.ensureVisible(seekSegment);
      await tester.tap(seekSegment);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('touch-swipe-show-peek-badge')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('touch-swipe-show-edge-indicator')),
        findsOneWidget,
      );

      // Disable edge navigation -> mode selector & edge toggles hide; cancel pill stays.
      final Finder edgeNavSwitch = find.byKey(
        const ValueKey<String>('touch-swipe-edge-nav'),
      );
      await tester.ensureVisible(edgeNavSwitch);
      await tester.tap(edgeNavSwitch);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('touch-swipe-edge-mode')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('touch-swipe-show-peek-badge')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('touch-swipe-show-edge-indicator')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('touch-swipe-show-cancel-pill')),
        findsOneWidget,
      );
    },
  );
}

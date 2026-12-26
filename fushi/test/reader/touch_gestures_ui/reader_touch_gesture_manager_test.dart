import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/floating_ball/floating_ball_config.dart';
import 'package:fushi/src/platform/host_platform.dart';
import 'package:fushi/src/reader/reader_control_layout.dart';
import 'package:fushi/src/reader/reader_control_layout_editor.dart';
import 'package:fushi/src/reader/reader_settings_ia.dart';
import 'package:fushi/src/reader/touch_gestures/reader_touch_gestures.dart';
import 'package:fushi/src/reader/touch_gestures_ui/reader_touch_gesture_advanced_sheet.dart';
import 'package:fushi/src/reader/touch_gestures_ui/reader_touch_gesture_labels.dart';
import 'package:fushi/src/reader/touch_gestures_ui/reader_touch_gesture_manager.dart';
import 'package:fushi/src/settings/settings_context.dart';
import 'package:fushi/src/settings/settings_destination.dart';
import 'package:fushi/src/settings/settings_schema_reading.dart';
import 'package:fushi/src/utils/components/fushi_color_preset_picker.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_toggles.dart';
import 'package:fushi/src/utils/fushi_icons.dart';

Widget _wrap(Widget child, {Size size = const Size(400, 820)}) =>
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

class _FakeSettingsContext implements SettingsContext {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Unexpected dependency: ${invocation.memberName}');
}

void main() {
  setUp(() {
    LocaleSettings.setLocale(AppLocale.en);
  });

  tearDown(() {
    debugHostPlatformOverride = null;
  });

  test('Every ReaderTouchAction has a non-empty label and FushiIcon', () {
    for (final ReaderTouchAction action in ReaderTouchAction.values) {
      expect(readerTouchActionLabel(action), isNotEmpty, reason: action.wire);
      expect(readerTouchActionIcon(action), isNotNull, reason: action.wire);
    }
    expect(
      readerTouchActionLabel(ReaderTouchAction.swipeToLookup),
      contains('Coming soon'),
    );
    expect(
      readerTouchActionLabel(ReaderTouchAction.swipeToLookup),
      isNot(contains('R4')),
    );
  });

  test(
    'ReaderControlItem.touchGestures is hidden by default and exposed to Floating Ball',
    () {
      expect(
        ReaderControlLayout.defaults.core.removedItems,
        contains(ReaderControlItem.touchGestures),
      );
      expect(
        ReaderControlLayout.compactDefaults.core.removedItems,
        contains(ReaderControlItem.touchGestures),
      );
      expect(
        ReaderControlItem.touchGestures.canMoveToSlot(
          ReaderControlSlot.topRight,
        ),
        isTrue,
      );
      expect(
        ReaderControlItem.touchGestures.canMoveToSlot(
          ReaderControlSlot.bottomRight,
        ),
        isTrue,
      );
      expect(
        ReaderControlItem.touchGestures.canMoveToSlot(
          ReaderControlSlot.topCenter,
        ),
        isFalse,
      );
      expect(
        FloatingBallScope.reader.sceneButtonIds,
        contains(ReaderControlItem.touchGestures.storageValue),
      );
      expect(
        readerControlItemIcon(ReaderControlItem.touchGestures),
        FushiIcons.touch,
      );
    },
  );

  test(
    'reading.gestures.open leads page_turn_input & gestures_common; tap_zone_layout is desktop-only',
    () {
      final SettingsDestination reading = buildReadingDestination();
      final SettingsSection pageTurn = reading.sections.singleWhere(
        (SettingsSection s) => s.id == 'reading.section.page_turn_input',
      );
      expect(pageTurn.items.first.id, 'reading.gestures.open');
      final ReaderSettingsSectionSpec gesturesCommon = kReaderSettingsSections
          .singleWhere(
            (ReaderSettingsSectionSpec s) => s.id == 'gestures_common',
          );
      expect(gesturesCommon.itemIds.first, 'reading.gestures.open');

      final SettingsItem tapZones = pageTurn.items.singleWhere(
        (SettingsItem i) => i.id == 'reading_controls.tap_zone_layout',
      );
      final SettingsContext fakeCtx = _FakeSettingsContext();
      debugHostPlatformOverride = HostPlatform.android;
      expect(tapZones.visible!(fakeCtx), isFalse);
      debugHostPlatformOverride = HostPlatform.ios;
      expect(tapZones.visible!(fakeCtx), isFalse);
      debugHostPlatformOverride = HostPlatform.windows;
      expect(tapZones.visible!(fakeCtx), isTrue);
      debugHostPlatformOverride = HostPlatform.macos;
      expect(tapZones.visible!(fakeCtx), isTrue);
    },
  );

  testWidgets(
    'Empty state respects hideToolbarsEnabled anti-lockout and canceling draft saves nothing',
    (WidgetTester tester) async {
      final ValueNotifier<ReaderTouchGestureConfig> config =
          ValueNotifier<ReaderTouchGestureConfig>(
            ReaderTouchGesturePresets.empty(),
          );
      addTearDown(config.dispose);

      await tester.pumpWidget(
        _wrap(
          ReaderTouchGestureManager(
            configListenable: config,
            onConfigChanged: (ReaderTouchGestureConfig next) =>
                config.value = next,
            hideToolbarsEnabled: false,
            initialOrientation: TouchOrientation.portrait,
            platform: TouchPlatform.android,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('touch-anti-lockout-notice')),
        findsOneWidget,
      );

      // With Hide toolbars active, Floating Ball guarantees reachability.
      await tester.pumpWidget(
        _wrap(
          ReaderTouchGestureManager(
            configListenable: config,
            onConfigChanged: (ReaderTouchGestureConfig next) =>
                config.value = next,
            hideToolbarsEnabled: true,
            initialOrientation: TouchOrientation.portrait,
            platform: TouchPlatform.android,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('touch-anti-lockout-notice')),
        findsNothing,
      );

      // Cancel new draft saves zero junk gestures.
      await tester.tap(
        find.byKey(const ValueKey<String>('touch-add-first-button')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('touch-advanced-cancel')),
      );
      await tester.pumpAndSettle();
      expect(config.value.activeProfile.portrait, isEmpty);

      // Load defaults restores full profile including swipeToLookup.
      await tester.tap(
        find.byKey(const ValueKey<String>('touch-load-defaults-button')),
      );
      await tester.pumpAndSettle();
      expect(config.value.activeProfile.portrait, isNotEmpty);
      expect(
        config.value.activeProfile.portrait.any(
          (ReaderTouchGesture g) => g.action == ReaderTouchAction.swipeToLookup,
        ),
        isTrue,
      );
    },
  );

  testWidgets(
    'Trackpad & visual aim: mode, height, honest Overlay+Always notice, FushiColorPresetPicker, feedback',
    (WidgetTester tester) async {
      final ValueNotifier<ReaderTouchGestureConfig> config =
          ValueNotifier<ReaderTouchGestureConfig>(
            ReaderTouchGesturePresets.fushiDefault(),
          );
      addTearDown(config.dispose);

      await tester.pumpWidget(
        _wrap(
          ReaderTouchGestureManager(
            configListenable: config,
            onConfigChanged: (ReaderTouchGestureConfig next) =>
                config.value = next,
            initialOrientation: TouchOrientation.portrait,
            platform: TouchPlatform.android,
          ),
          size: const Size(420, 1400),
        ),
      );
      await tester.pumpAndSettle();

      // Initially collapsed.
      expect(
        find.byKey(const ValueKey<String>('reader-trackpad-mode-segmented')),
        findsNothing,
      );

      // Expand Trackpad & visual aim.
      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('reader-trackpad-section-toggle')),
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('reader-trackpad-section-toggle')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('reader-trackpad-mode-segmented')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('reader-trackpad-height-slider')),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey<String>('reader-trackpad-landscape-segmented'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey<String>('reader-trackpad-overlay-always-notice'),
        ),
        findsNothing,
      );

      // Switch to Always subtle in Reserved space -> NO warning notice.
      await tester.ensureVisible(find.text('Always subtle'));
      await tester.tap(find.text('Always subtle'));
      await tester.pumpAndSettle();
      expect(
        config.value.trackpadSettings.markerVisibility,
        ReaderTrackpadMarkerVisibility.alwaysSubtle,
      );
      expect(
        find.byKey(
          const ValueKey<String>('reader-trackpad-overlay-always-notice'),
        ),
        findsNothing,
      );

      // Switch to Overlay while Always subtle -> shows honest notice and hides landscape behavior.
      await tester.ensureVisible(find.text('Overlay'));
      await tester.tap(find.text('Overlay'));
      await tester.pumpAndSettle();
      expect(config.value.trackpadSettings.mode, ReaderTrackpadMode.overlay);
      expect(
        find.byKey(
          const ValueKey<String>('reader-trackpad-overlay-always-notice'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey<String>('reader-trackpad-landscape-segmented'),
        ),
        findsNothing,
      );

      // FushiColorPresetPicker updates and clears markerColorHex.
      expect(find.byType(FushiColorPresetPicker), findsOneWidget);
      final Finder amberPreset = find.byKey(
        const ValueKey<String>('reader-trackpad-color-preset-amber'),
      );
      await tester.ensureVisible(amberPreset);
      await tester.tap(amberPreset);
      await tester.pumpAndSettle();
      expect(config.value.trackpadSettings.markerColorHex, '#F59E0B');

      final Finder themePreset = find.byKey(
        const ValueKey<String>('reader-trackpad-color-preset-theme'),
      );
      await tester.ensureVisible(themePreset);
      await tester.tap(themePreset);
      await tester.pumpAndSettle();
      expect(config.value.trackpadSettings.markerColorHex, isNull);

      // Switch to Custom HSV/Hex dialog.
      final Finder customSwatch = find.byKey(
        const ValueKey<String>('reader-trackpad-color-custom'),
      );
      await tester.ensureVisible(customSwatch);
      await tester.tap(customSwatch);
      await tester.pumpAndSettle();
      expect(find.text('Marker color'), findsWidgets);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Switch markers to Off -> hides style, opacity, color picker & honest notice.
      await tester.ensureVisible(find.text('Off'));
      await tester.tap(find.text('Off'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey<String>('reader-trackpad-marker-style-dropdown'),
        ),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('reader-trackpad-opacity-slider')),
        findsNothing,
      );
      expect(find.byType(FushiColorPresetPicker), findsNothing);
      expect(
        find.byKey(
          const ValueKey<String>('reader-trackpad-overlay-always-notice'),
        ),
        findsNothing,
      );

      // Feedback controls: tap pulse & haptics toggling scope/strength visibility.
      final Finder hapticsSwitch = find.byKey(
        const ValueKey<String>('reader-trackpad-haptics-switch'),
      );
      expect(
        find.byKey(
          const ValueKey<String>('reader-trackpad-haptic-scope-dropdown'),
        ),
        findsOneWidget,
      );
      await tester.ensureVisible(hapticsSwitch);
      await tester.tap(hapticsSwitch);
      await tester.pumpAndSettle();
      expect(config.value.settings.hapticFeedbackEnabled, isFalse);
      expect(
        find.byKey(
          const ValueKey<String>('reader-trackpad-haptic-scope-dropdown'),
        ),
        findsNothing,
      );

      // Height slider clamped strictly to 44..76 dp.
      final FushiSlider heightSlider = tester.widget<FushiSlider>(
        find.byKey(const ValueKey<String>('reader-trackpad-height-slider')),
      );
      expect(heightSlider.min, 44.0);
      expect(heightSlider.max, 76.0);
    },
  );

  testWidgets(
    'Advanced dialog shows Coming soon notice for swipeToLookup with zero dead controls',
    (WidgetTester tester) async {
      final ReaderTouchGestureConfig config =
          ReaderTouchGesturePresets.fushiDefault();
      final ReaderTouchGesture swipe = config.activeProfile.portrait.firstWhere(
        (ReaderTouchGesture g) => g.action == ReaderTouchAction.swipeToLookup,
      );
      late BuildContext hostCtx;
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (BuildContext ctx) {
              hostCtx = ctx;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      showReaderTouchGestureAdvancedDialog(
        context: hostCtx,
        config: config,
        profileId: config.activeProfileId,
        orientation: TouchOrientation.portrait,
        gesture: swipe,
        scope: TouchGestureScope.profile,
        platform: TouchPlatform.android,
        isNewDraft: false,
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(
          const ValueKey<String>('reader-touch-swipe-lookup-coming-soon'),
        ),
        findsOneWidget,
      );
      expect(find.byType(FushiSlider), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey<String>('touch-advanced-cancel')),
      );
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'Advanced dialog exposes contextual controls for rewindAudio, temporarySpeed, and audiobookScrubSeek',
    (WidgetTester tester) async {
      final ReaderTouchGestureConfig config =
          ReaderTouchGesturePresets.fushiDefault();
      late BuildContext hostCtx;
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (BuildContext ctx) {
              hostCtx = ctx;
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      // rewindAudio: default toggle -> custom 1..300 s slider.
      final ReaderTouchGesture rewind = ReaderTouchGesture(
        id: 'g_rewind',
        trigger: TouchTrigger.doubleTap,
        action: ReaderTouchAction.rewindAudio,
        area: TouchGestureArea.fullScreen,
      );
      showReaderTouchGestureAdvancedDialog(
        context: hostCtx,
        config: config,
        profileId: config.activeProfileId,
        orientation: TouchOrientation.portrait,
        gesture: rewind,
        scope: TouchGestureScope.profile,
        platform: TouchPlatform.android,
        isNewDraft: false,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey<String>('reader-advanced-seek-default-switch'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey<String>('reader-advanced-seek-seconds-slider'),
        ),
        findsNothing,
      );
      await tester.tap(
        find.byKey(
          const ValueKey<String>('reader-advanced-seek-default-switch'),
        ),
      );
      await tester.pumpAndSettle();
      final FushiSlider seekSlider = tester.widget<FushiSlider>(
        find.byKey(
          const ValueKey<String>('reader-advanced-seek-seconds-slider'),
        ),
      );
      expect(seekSlider.min, 1.0);
      expect(seekSlider.max, 300.0);
      await tester.tap(
        find.byKey(const ValueKey<String>('touch-advanced-cancel')),
      );
      await tester.pumpAndSettle();

      // temporarySpeed: 0.25..3.0x slider + dragModulatesSpeed switch.
      final ReaderTouchGesture hold = config.activeProfile.portrait.firstWhere(
        (ReaderTouchGesture g) => g.action == ReaderTouchAction.temporarySpeed,
      );
      showReaderTouchGestureAdvancedDialog(
        context: hostCtx,
        config: config,
        profileId: config.activeProfileId,
        orientation: TouchOrientation.portrait,
        gesture: hold,
        scope: TouchGestureScope.profile,
        platform: TouchPlatform.android,
        isNewDraft: false,
      );
      await tester.pumpAndSettle();
      final FushiSlider speedSlider = tester.widget<FushiSlider>(
        find.byKey(const ValueKey<String>('touch-advanced-speed-slider')),
      );
      expect(speedSlider.min, kReaderHoldSpeedMin);
      expect(speedSlider.max, kReaderHoldSpeedMax);
      expect(
        find.byKey(const ValueKey<String>('touch-advanced-drag-modulates')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('touch-advanced-cancel')),
      );
      await tester.pumpAndSettle();

      // audiobookScrubSeek: Automatic sensitivity -> Custom span 15..600 s + invert.
      final ReaderTouchGesture scrub = config.activeProfile.portrait.firstWhere(
        (ReaderTouchGesture g) =>
            g.action == ReaderTouchAction.audiobookScrubSeek,
      );
      showReaderTouchGestureAdvancedDialog(
        context: hostCtx,
        config: config,
        profileId: config.activeProfileId,
        orientation: TouchOrientation.portrait,
        gesture: scrub,
        scope: TouchGestureScope.profile,
        platform: TouchPlatform.android,
        isNewDraft: false,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey<String>('reader-advanced-scrub-sensitivity-slider'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Custom span'));
      await tester.pumpAndSettle();
      final FushiSlider customScrubSlider = tester.widget<FushiSlider>(
        find.byKey(
          const ValueKey<String>('reader-advanced-scrub-custom-slider'),
        ),
      );
      expect(customScrubSlider.min, 15.0);
      expect(customScrubSlider.max, 600.0);
      expect(
        find.byKey(const ValueKey<String>('touch-advanced-invert-switch')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('touch-advanced-cancel')),
      );
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'Trackpad & visual aim exposes live mini-preview, Landscape height slider, and Avoid system edges toggle',
    (WidgetTester tester) async {
      final ValueNotifier<ReaderTouchGestureConfig> config =
          ValueNotifier<ReaderTouchGestureConfig>(
            ReaderTouchGesturePresets.fushiDefault(),
          );
      addTearDown(config.dispose);

      await tester.pumpWidget(
        _wrap(
          ReaderTouchGestureManager(
            configListenable: config,
            initialOrientation: TouchOrientation.landscape,
            platform: TouchPlatform.android,
            onConfigChanged: (ReaderTouchGestureConfig next) =>
                config.value = next,
          ),
          size: const Size(420, 860),
        ),
      );
      await tester.pumpAndSettle();

      // Expand Trackpad & visual aim.
      final Finder trackpadToggle = find.byKey(
        const ValueKey<String>('reader-trackpad-section-toggle'),
      );
      await tester.ensureVisible(trackpadToggle);
      await tester.tap(trackpadToggle);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('reader-trackpad-live-preview')),
        findsOneWidget,
      );
      final Finder landSliderFinder = find.byKey(
        const ValueKey<String>('reader-trackpad-landscape-height-slider'),
      );
      await tester.ensureVisible(landSliderFinder);
      final FushiSlider landSlider = tester.widget<FushiSlider>(
        landSliderFinder,
      );
      expect(landSlider.min, 36.0);
      expect(landSlider.max, 64.0);
      expect(landSlider.value, 44.0);

      // Switch Landscape behavior to Overlay keeps Landscape height slider visible.
      final Finder overlayOption = find.text('Overlay in landscape');
      await tester.ensureVisible(overlayOption);
      await tester.tap(overlayOption);
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey<String>('reader-trackpad-landscape-height-slider'),
        ),
        findsOneWidget,
      );

      // Switching global Mode to Overlay hides Landscape behavior but keeps
      // BOTH Portrait height and Landscape height sliders visible, and removes
      // the amber border from the mini-preview band.
      final Finder globalOverlay = find.text('Overlay');
      await tester.ensureVisible(globalOverlay);
      await tester.tap(globalOverlay);
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey<String>('reader-trackpad-landscape-segmented'),
        ),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('reader-trackpad-height-slider')),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey<String>('reader-trackpad-landscape-height-slider'),
        ),
        findsOneWidget,
      );
      final DecoratedBox previewBand = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.byKey(
                const ValueKey<String>('reader-trackpad-live-preview-band'),
              ),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      final BoxDecoration bandDeco = previewBand.decoration as BoxDecoration;
      expect(bandDeco.color, Colors.transparent);
      expect(bandDeco.border, isNull);

      // Switch marker visibility to Off hides the preview canvas cleanly.
      final Finder offOption = find.text('Off');
      await tester.ensureVisible(offOption);
      await tester.tap(offOption);
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey<String>('reader-trackpad-live-preview-canvas'),
        ),
        findsNothing,
      );

      // Expand Engine settings and toggle Avoid system edges.
      final Finder engineToggle = find.byKey(
        const ValueKey<String>('touch-engine-settings-toggle'),
      );
      await tester.ensureVisible(engineToggle);
      await tester.tap(engineToggle);
      await tester.pumpAndSettle();
      final Finder avoidSwitch = find.byKey(
        const ValueKey<String>('reader-touch-avoid-system-edges-switch'),
      );
      await tester.ensureVisible(avoidSwitch);
      expect(config.value.avoidSystemEdges, isTrue);
      await tester.tap(avoidSwitch);
      await tester.pumpAndSettle();
      expect(config.value.avoidSystemEdges, isFalse);
    },
  );

  testWidgets(
    'respectsRtl switch renders for previousPage/nextPage in advanced dialog',
    (WidgetTester tester) async {
      final ReaderTouchGestureConfig cfg =
          ReaderTouchGesturePresets.fushiDefault().addGesture(
            profileId: kDefaultReaderTouchProfileId,
            orientation: TouchOrientation.portrait,
            gesture: ReaderTouchGesture(
              id: 'custom_next_page',
              trigger: TouchTrigger.singleTap,
              action: ReaderTouchAction.nextPage,
              area: TouchGestureArea.freeRect(
                NormalizedRect.clamped(
                  left: 0.7,
                  top: 0.2,
                  right: 1.0,
                  bottom: 0.8,
                  minSpan: kReaderTouchMinFreeRectSpan,
                ),
                minSpan: kReaderTouchMinFreeRectSpan,
              ),
            ),
          );
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (BuildContext ctx) => Center(
              child: ElevatedButton(
                onPressed: () {
                  showReaderTouchGestureAdvancedDialog(
                    context: ctx,
                    config: cfg,
                    profileId: kDefaultReaderTouchProfileId,
                    orientation: TouchOrientation.portrait,
                    gesture: cfg.activeProfile
                        .gesturesFor(TouchOrientation.portrait)
                        .last,
                    scope: TouchGestureScope.profile,
                    platform: TouchPlatform.android,
                    isNewDraft: false,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey<String>('reader-advanced-respects-rtl-switch'),
        ),
        findsOneWidget,
      );
    },
  );
}

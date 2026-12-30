import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/video/video_sidebar_customizer_panel.dart';
import 'package:fushi/src/media/video/video_sidebar_policy.dart';
import 'package:fushi/src/media/video/video_sidebar_style.dart';
import 'package:fushi/src/media/video/video_sidebar_style_theme.dart';
import 'package:fushi/src/utils/components/fushi_color_preset_picker.dart';
import 'package:fushi/src/utils/system_transparency.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrap({
  required Widget child,
  required Size size,
  Brightness brightness = Brightness.dark,
  bool highContrast = false,
}) {
  return TranslationProvider(
    child: MaterialApp(
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.blue,
          brightness: brightness,
        ),
      ),
      home: MediaQuery(
        data: MediaQueryData(size: size, highContrast: highContrast),
        child: Scaffold(
          body: SizedBox(width: size.width, height: size.height, child: child),
        ),
      ),
    ),
  );
}

void main() {
  setUp(() {
    LocaleSettings.setLocale(AppLocale.en);
    SystemTransparency.reduceTransparency.value = false;
  });

  tearDown(() {
    SystemTransparency.reduceTransparency.value = false;
  });

  testWidgets('renders cleanly in landscape (~390dp height) without overflow', (
    WidgetTester tester,
  ) async {
    VideoSidebarStyleConfig config = VideoSidebarStyleConfig.defaults;
    VideoSidebarSide side = VideoSidebarSide.right;
    int autoReturn = 5;
    VideoSidebarDefaultTab defaultTab = VideoSidebarDefaultTab.subtitles;
    bool closed = false;

    await tester.pumpWidget(
      _wrap(
        size: const Size(336, 390),
        child: StatefulBuilder(
          builder: (BuildContext context, StateSetter setState) {
            final ResolvedVideoSidebarPalette palette =
                resolveVideoSidebarPalette(context, config, isLandscape: true);
            return VideoSidebarCustomizerPanel(
              config: config,
              resolvedPalette: palette,
              side: side,
              autoReturnSeconds: autoReturn,
              defaultTab: defaultTab,
              showSideControl: true,
              onConfigChanged: (VideoSidebarStyleConfig next) =>
                  setState(() => config = next),
              onSideChanged: (VideoSidebarSide next) =>
                  setState(() => side = next),
              onAutoReturnChanged: (int next) =>
                  setState(() => autoReturn = next),
              onDefaultTabChanged: (VideoSidebarDefaultTab next) =>
                  setState(() => defaultTab = next),
              onResetToTheme: () =>
                  setState(() => config = config.resetToTheme()),
              onClose: () => closed = true,
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Customize sidebar'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('video-sidebar-customizer-side')),
      findsOneWidget,
    );

    // Switch preset to Pure OLED
    await tester.tap(
      find.byKey(const ValueKey<String>('video-sidebar-preset-pure_oled')),
    );
    await tester.pumpAndSettle();
    expect(config.preset, VideoSidebarStylePreset.pureOled);
    expect(config.surfaceColorRgb, 0x000000);

    // Switch preset to Translucent (scroll horizontally if off-screen on 336dp width)
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('video-sidebar-preset-translucent')),
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('video-sidebar-preset-translucent')),
    );
    await tester.pumpAndSettle();
    expect(config.preset, VideoSidebarStylePreset.translucent);
    expect(config.usesTranslucentOverlay, isTrue);

    // Select Left bar highlight style -> auto promotes to custom while keeping translucent
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('video-sidebar-highlight-left_bar')),
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('video-sidebar-highlight-left_bar')),
    );
    await tester.pumpAndSettle();
    expect(config.preset, VideoSidebarStylePreset.custom);
    expect(config.highlightStyle, VideoSidebarHighlightStyle.leftBar);
    expect(config.usesTranslucentOverlay, isTrue);

    // Reset button restores Follow app theme
    await tester.tap(
      find.byKey(const ValueKey<String>('video-sidebar-customizer-reset')),
    );
    await tester.pumpAndSettle();
    expect(config.preset, VideoSidebarStylePreset.followTheme);
    expect(config.usesTranslucentOverlay, isFalse);

    // Close button invokes callback
    await tester.tap(
      find.byKey(const ValueKey<String>('video-sidebar-customizer-close')),
    );
    await tester.pumpAndSettle();
    expect(closed, isTrue);
  });

  testWidgets(
    'portrait stacked (360dp, ~44% height) hides Sidebar side and supports toolbar reorder + locked customizeSidebar',
    (WidgetTester tester) async {
      VideoSidebarStyleConfig config = VideoSidebarStyleConfig.defaults;
      await tester.pumpWidget(
        _wrap(
          size: const Size(360, 340),
          child: StatefulBuilder(
            builder: (BuildContext context, StateSetter setState) {
              final ResolvedVideoSidebarPalette palette =
                  resolveVideoSidebarPalette(
                    context,
                    config,
                    isLandscape: false,
                  );
              return VideoSidebarCustomizerPanel(
                config: config,
                resolvedPalette: palette,
                side: VideoSidebarSide.right,
                autoReturnSeconds: 5,
                defaultTab: VideoSidebarDefaultTab.subtitles,
                showSideControl: false,
                compactTopSheet: true,
                onConfigChanged: (VideoSidebarStyleConfig next) =>
                    setState(() => config = next),
                onSideChanged: (_) {},
                onAutoReturnChanged: (_) {},
                onDefaultTabChanged: (_) {},
                onResetToTheme: () =>
                    setState(() => config = config.resetToTheme()),
                onClose: () {},
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey<String>('video-sidebar-customizer-side')),
        findsNothing,
      );

      // Scroll the vertical ListView down to Colors and verify FushiColorPresetPicker exists
      final Finder scrollable = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.byKey(
          const ValueKey<String>('video-sidebar-color-surface-custom'),
        ),
        120,
        scrollable: scrollable,
      );
      expect(find.byType(FushiColorPresetPicker), findsWidgets);

      // Scroll to Toolbar buttons
      await tester.scrollUntilVisible(
        find.byKey(
          const ValueKey<String>('video-sidebar-toolbar-toggle-show_effects'),
        ),
        120,
        scrollable: scrollable,
      );
      await tester.ensureVisible(
        find.byKey(
          const ValueKey<String>('video-sidebar-toolbar-toggle-show_effects'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(
          const ValueKey<String>('video-sidebar-toolbar-toggle-show_effects'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        config.hiddenToolbarActions,
        contains(VideoSubtitleToolbarAction.showEffects),
      );

      // Move Switch sidebar side up once
      final int beforeIdx = config.toolbarOrder.indexOf(
        VideoSubtitleToolbarAction.switchSide,
      );
      await tester.scrollUntilVisible(
        find.byKey(
          const ValueKey<String>('video-sidebar-toolbar-up-switch_side'),
        ),
        120,
        scrollable: scrollable,
      );
      await tester.tap(
        find.byKey(
          const ValueKey<String>('video-sidebar-toolbar-up-switch_side'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        config.toolbarOrder.indexOf(VideoSubtitleToolbarAction.switchSide),
        beforeIdx - 1,
      );

      // Verify customizeSidebar is locked ON and shows Always available
      await tester.scrollUntilVisible(
        find.byKey(
          const ValueKey<String>('video-sidebar-toolbar-row-customize_sidebar'),
        ),
        120,
        scrollable: scrollable,
      );
      expect(find.text('Always available'), findsOneWidget);
      expect(
        config.hiddenToolbarActions,
        isNot(contains(VideoSubtitleToolbarAction.customizeSidebar)),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Reduce Transparency & High Contrast disable Translucent overlayMode',
    (WidgetTester tester) async {
      final VideoSidebarStyleConfig translucent = VideoSidebarStyleConfig
          .defaults
          .applyPreset(VideoSidebarStylePreset.translucent);

      late ResolvedVideoSidebarPalette normalPalette;
      late ResolvedVideoSidebarPalette reducedPalette;
      late ResolvedVideoSidebarPalette highContrastPalette;

      await tester.pumpWidget(
        _wrap(
          size: const Size(800, 400),
          child: Builder(
            builder: (BuildContext context) {
              normalPalette = resolveVideoSidebarPalette(
                context,
                translucent,
                isLandscape: true,
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(normalPalette.usesOverlayMode, isTrue);

      SystemTransparency.reduceTransparency.value = true;
      await tester.pumpWidget(
        _wrap(
          size: const Size(800, 400),
          child: Builder(
            builder: (BuildContext context) {
              reducedPalette = resolveVideoSidebarPalette(
                context,
                translucent,
                isLandscape: true,
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(reducedPalette.usesOverlayMode, isFalse);

      SystemTransparency.reduceTransparency.value = false;
      await tester.pumpWidget(
        _wrap(
          size: const Size(800, 400),
          highContrast: true,
          child: Builder(
            builder: (BuildContext context) {
              highContrastPalette = resolveVideoSidebarPalette(
                context,
                translucent,
                isLandscape: true,
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(highContrastPalette.usesOverlayMode, isFalse);

      // Follow app theme, Minimal, and Pure OLED are strictly false even in landscape.
      await tester.pumpWidget(
        _wrap(
          size: const Size(800, 400),
          child: Builder(
            builder: (BuildContext context) {
              expect(
                resolveVideoSidebarPalette(
                  context,
                  VideoSidebarStyleConfig.defaults,
                  isLandscape: true,
                ).usesOverlayMode,
                isFalse,
              );
              expect(
                resolveVideoSidebarPalette(
                  context,
                  VideoSidebarStyleConfig.defaults.applyPreset(
                    VideoSidebarStylePreset.minimal,
                  ),
                  isLandscape: true,
                ).usesOverlayMode,
                isFalse,
              );
              expect(
                resolveVideoSidebarPalette(
                  context,
                  VideoSidebarStyleConfig.defaults.applyPreset(
                    VideoSidebarStylePreset.pureOled,
                  ),
                  isLandscape: true,
                ).usesOverlayMode,
                isFalse,
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );
    },
  );
}

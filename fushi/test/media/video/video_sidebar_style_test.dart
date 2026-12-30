import 'package:fushi/src/media/video/video_sidebar_style.dart';
import 'package:test/test.dart';

void main() {
  group('VideoSidebarStyleConfig presets & overlayMode', () {
    test('factory defaults match Follow app theme with overlay off', () {
      const VideoSidebarStyleConfig config = VideoSidebarStyleConfig.defaults;
      expect(config.isFactoryDefault, isTrue);
      expect(config.isFollowThemeAppearance, isTrue);
      expect(config.preset, VideoSidebarStylePreset.followTheme);
      expect(config.highlightStyle, VideoSidebarHighlightStyle.filledCard);
      expect(config.showTimestamps, isTrue);
      expect(config.showSubtitleToolbar, isTrue);
      expect(config.usesTranslucentOverlay, isFalse);
      expect(config.surfaceColorRgb, isNull);
      expect(config.accentColorRgb, isNull);
      expect(config.textColorRgb, isNull);
      expect(config.timestampColorRgb, isNull);
      expect(config.toolbarOrder, kDefaultVideoSubtitleToolbarOrder);
      expect(config.hiddenToolbarActions, isEmpty);
      expect(config.toStorageJson(), isEmpty);
    });

    test(
      'overlayMode is strictly false for followTheme, minimal, pureOled',
      () {
        const VideoSidebarStyleConfig base = VideoSidebarStyleConfig.defaults;
        expect(
          base
              .applyPreset(VideoSidebarStylePreset.followTheme)
              .usesTranslucentOverlay,
          isFalse,
        );
        expect(
          base
              .applyPreset(VideoSidebarStylePreset.minimal)
              .usesTranslucentOverlay,
          isFalse,
        );
        expect(
          base
              .applyPreset(VideoSidebarStylePreset.pureOled)
              .usesTranslucentOverlay,
          isFalse,
        );
        expect(
          base
              .applyPreset(VideoSidebarStylePreset.translucent)
              .usesTranslucentOverlay,
          isTrue,
        );
      },
    );

    test(
      'editing color or highlight on translucent keeps translucent flag',
      () {
        final VideoSidebarStyleConfig translucent = VideoSidebarStyleConfig
            .defaults
            .applyPreset(VideoSidebarStylePreset.translucent);
        final VideoSidebarStyleConfig customized = translucent
            .withHighlightStyle(VideoSidebarHighlightStyle.leftBar)
            .withColorOverride(accentColorRgb: 0x33AAFF);

        expect(customized.preset, VideoSidebarStylePreset.custom);
        expect(customized.usesTranslucentOverlay, isTrue);
        expect(customized.highlightStyle, VideoSidebarHighlightStyle.leftBar);
        expect(customized.accentColorRgb, 0x33AAFF);

        final VideoSidebarStyleConfig reset = customized.resetToTheme();
        expect(reset.preset, VideoSidebarStylePreset.followTheme);
        expect(reset.usesTranslucentOverlay, isFalse);
        expect(reset.accentColorRgb, isNull);
        expect(reset.highlightStyle, VideoSidebarHighlightStyle.filledCard);
      },
    );

    test('applyPreset preserves clean mode and toolbar customization', () {
      final VideoSidebarStyleConfig configured = VideoSidebarStyleConfig
          .defaults
          .copyWith(showTimestamps: false, showSubtitleToolbar: false)
          .withToolbarActionVisible(
            VideoSubtitleToolbarAction.showEffects,
            false,
          )
          .moveToolbarAction(VideoSubtitleToolbarAction.switchSide, -3);

      final VideoSidebarStyleConfig oled = configured.applyPreset(
        VideoSidebarStylePreset.pureOled,
      );
      expect(oled.preset, VideoSidebarStylePreset.pureOled);
      expect(oled.surfaceColorRgb, 0x000000);
      expect(oled.showTimestamps, isFalse);
      expect(oled.showSubtitleToolbar, isFalse);
      expect(
        oled.hiddenToolbarActions,
        contains(VideoSubtitleToolbarAction.showEffects),
      );
      expect(oled.toolbarOrder, configured.toolbarOrder);
    });
  });

  group('VideoSidebarStyleConfig JSON v1 codec', () {
    test('round-trips full custom config cleanly', () {
      final VideoSidebarStyleConfig original = VideoSidebarStyleConfig.defaults
          .applyPreset(VideoSidebarStylePreset.translucent)
          .withHighlightStyle(VideoSidebarHighlightStyle.textOnly)
          .withColorOverride(
            surfaceColorRgb: 0xFF102030, // alpha must be stripped to 24-bit
            accentColorRgb: 0x44CC88,
            textColorRgb: 0xF0F0F0,
            timestampColorRgb: 0x8899AA,
          )
          .copyWith(showTimestamps: false, showSubtitleToolbar: false)
          .withToolbarActionVisible(
            VideoSubtitleToolbarAction.showEffects,
            false,
          )
          .moveToolbarAction(VideoSubtitleToolbarAction.switchSide, -4);

      final String encoded = original.toStorageJson();
      final VideoSidebarStyleConfig decoded =
          VideoSidebarStyleConfig.fromStorageJson(encoded);

      expect(decoded, original);
      expect(decoded.surfaceColorRgb, 0x102030);
      expect(decoded.usesTranslucentOverlay, isTrue);
      expect(decoded.highlightStyle, VideoSidebarHighlightStyle.textOnly);
      expect(decoded.showTimestamps, isFalse);
      expect(decoded.showSubtitleToolbar, isFalse);
    });

    test('falls back safely on null, empty, malformed, and unknown fields', () {
      expect(
        VideoSidebarStyleConfig.fromStorageJson(null),
        VideoSidebarStyleConfig.defaults,
      );
      expect(
        VideoSidebarStyleConfig.fromStorageJson('   '),
        VideoSidebarStyleConfig.defaults,
      );
      expect(
        VideoSidebarStyleConfig.fromStorageJson('{not valid json'),
        VideoSidebarStyleConfig.defaults,
      );
      expect(
        VideoSidebarStyleConfig.fromStorageJson('[]'),
        VideoSidebarStyleConfig.defaults,
      );

      final VideoSidebarStyleConfig partial =
          VideoSidebarStyleConfig.fromStorageJson(
            '{"v":1,"p":"unknown_preset","h":"unknown_hl",'
            '"to":["switch_side","bogus","switch_side"],'
            '"th":["customize_sidebar","show_effects","bogus"],'
            '"sc":"#112233"}',
          );
      expect(partial.preset, VideoSidebarStylePreset.followTheme);
      expect(partial.highlightStyle, VideoSidebarHighlightStyle.filledCard);
      expect(partial.toolbarOrder.first, VideoSubtitleToolbarAction.switchSide);
      expect(
        partial.toolbarOrder.length,
        kDefaultVideoSubtitleToolbarOrder.length,
      );
      expect(
        partial.hiddenToolbarActions,
        isNot(contains(VideoSubtitleToolbarAction.customizeSidebar)),
      );
      expect(
        partial.hiddenToolbarActions,
        contains(VideoSubtitleToolbarAction.showEffects),
      );
      expect(partial.surfaceColorRgb, 0x112233);
    });
  });

  group('resolveVisibleSubtitleToolbarActions', () {
    test('default order has all 7 actions in canonical order', () {
      expect(kDefaultVideoSubtitleToolbarOrder, <VideoSubtitleToolbarAction>[
        VideoSubtitleToolbarAction.search,
        VideoSubtitleToolbarAction.autoScroll,
        VideoSubtitleToolbarAction.showEffects,
        VideoSubtitleToolbarAction.tapLookup,
        VideoSubtitleToolbarAction.fontSize,
        VideoSubtitleToolbarAction.switchSide,
        VideoSubtitleToolbarAction.customizeSidebar,
      ]);

      final List<VideoSubtitleToolbarAction> resolved =
          resolveVisibleSubtitleToolbarActions(
            VideoSidebarStyleConfig.defaults,
            supportsSwitchSide: true,
            supportsShowEffects: true,
            supportsTapLookup: true,
            supportsFontSize: true,
            supportsCustomize: true,
          );
      expect(resolved, kDefaultVideoSubtitleToolbarOrder);
    });

    test('hiding showEffects and promoting switchSide works in landscape', () {
      final VideoSidebarStyleConfig config = VideoSidebarStyleConfig.defaults
          .withToolbarActionVisible(
            VideoSubtitleToolbarAction.showEffects,
            false,
          )
          .moveToolbarAction(VideoSubtitleToolbarAction.switchSide, -4);

      final List<VideoSubtitleToolbarAction> landscape =
          resolveVisibleSubtitleToolbarActions(
            config,
            supportsSwitchSide: true,
            supportsShowEffects: true,
            supportsTapLookup: true,
            supportsFontSize: true,
            supportsCustomize: true,
          );
      expect(
        landscape,
        isNot(contains(VideoSubtitleToolbarAction.showEffects)),
      );
      expect(landscape.indexOf(VideoSubtitleToolbarAction.switchSide), 1);

      final List<VideoSubtitleToolbarAction> portrait =
          resolveVisibleSubtitleToolbarActions(
            config,
            supportsSwitchSide: false,
            supportsShowEffects: true,
            supportsTapLookup: true,
            supportsFontSize: true,
            supportsCustomize: true,
          );
      expect(portrait, isNot(contains(VideoSubtitleToolbarAction.switchSide)));
      expect(portrait, contains(VideoSubtitleToolbarAction.customizeSidebar));
    });

    test('customizeSidebar can never be hidden', () {
      final VideoSidebarStyleConfig config = VideoSidebarStyleConfig.defaults
          .withToolbarActionVisible(
            VideoSubtitleToolbarAction.customizeSidebar,
            false,
          )
          .withToolbarActionVisible(VideoSubtitleToolbarAction.search, false)
          .withToolbarActionVisible(
            VideoSubtitleToolbarAction.autoScroll,
            false,
          )
          .withToolbarActionVisible(
            VideoSubtitleToolbarAction.showEffects,
            false,
          )
          .withToolbarActionVisible(VideoSubtitleToolbarAction.tapLookup, false)
          .withToolbarActionVisible(VideoSubtitleToolbarAction.fontSize, false)
          .withToolbarActionVisible(
            VideoSubtitleToolbarAction.switchSide,
            false,
          );

      final List<VideoSubtitleToolbarAction> resolved =
          resolveVisibleSubtitleToolbarActions(
            config,
            supportsSwitchSide: true,
            supportsShowEffects: true,
            supportsTapLookup: true,
            supportsFontSize: true,
            supportsCustomize: true,
          );
      expect(resolved, <VideoSubtitleToolbarAction>[
        VideoSubtitleToolbarAction.customizeSidebar,
      ]);
    });
  });

  group('WCAG luminance & auto-contrast protection', () {
    test('detects and fixes extreme unreadable color pairs', () {
      // Black on black
      expect(
        needsContrastProtection(
          foregroundRgb: 0x000000,
          backgroundRgb: 0x000000,
        ),
        isTrue,
      );
      final int fixedDark = ensureReadableForegroundRgb(
        preferredRgb: 0x000000,
        backgroundRgb: 0x000000,
      );
      expect(contrastRatioRgb(fixedDark, 0x000000), greaterThanOrEqualTo(4.5));

      // White on white
      expect(
        needsContrastProtection(
          foregroundRgb: 0xFFFFFF,
          backgroundRgb: 0xFFFFFF,
        ),
        isTrue,
      );
      final int fixedLight = ensureReadableForegroundRgb(
        preferredRgb: 0xFFFFFF,
        backgroundRgb: 0xFFFFFF,
      );
      expect(contrastRatioRgb(fixedLight, 0xFFFFFF), greaterThanOrEqualTo(4.5));

      // Yellow on white
      expect(
        needsContrastProtection(
          foregroundRgb: 0xFFFF00,
          backgroundRgb: 0xFFFFFF,
        ),
        isTrue,
      );
      final int fixedYellow = ensureReadableForegroundRgb(
        preferredRgb: 0xFFFF00,
        backgroundRgb: 0xFFFFFF,
      );
      expect(
        contrastRatioRgb(fixedYellow, 0xFFFFFF),
        greaterThanOrEqualTo(4.5),
      );
    });

    test('leaves already readable colors untouched', () {
      expect(
        needsContrastProtection(
          foregroundRgb: 0xF5F5F5,
          backgroundRgb: 0x000000,
        ),
        isFalse,
      );
      expect(
        ensureReadableForegroundRgb(
          preferredRgb: 0xF5F5F5,
          backgroundRgb: 0x000000,
        ),
        0xF5F5F5,
      );
    });

    test(
      'translucent scrims achieve WCAG AA+ over both pure black and white',
      () {
        // Dark scrim #101216 @ 78% with #F5F5F5 text
        final int darkOverWhite = compositeRgbOverBackdrop(
          overlayRgb: 0x101216,
          alpha: 0.78,
          backdropRgb: 0xFFFFFF,
        );
        expect(
          contrastRatioRgb(0xF5F5F5, darkOverWhite),
          greaterThanOrEqualTo(7.0),
        );

        // Light scrim #F5F6FA @ 84% with #121212 text
        final int lightOverBlack = compositeRgbOverBackdrop(
          overlayRgb: 0xF5F6FA,
          alpha: 0.84,
          backdropRgb: 0x000000,
        );
        expect(
          contrastRatioRgb(0x121212, lightOverBlack),
          greaterThanOrEqualTo(7.0),
        );
      },
    );
  });
}

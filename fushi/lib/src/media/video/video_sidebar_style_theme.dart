import 'package:material_ui/material_ui.dart';

import 'package:fushi/src/media/video/video_sidebar_style.dart';
import 'package:fushi/src/utils/adaptive/adaptive_platform.dart';
import 'package:fushi/src/utils/components/fushi_color_preset_picker.dart'
    show fushiContrastForeground;
import 'package:fushi/src/utils/system_transparency.dart';

/// Dark-mode translucent sidebar scrim (`#101216` @ 78%).
/// Worst-case over pure white (`#FFFFFF`): `#444649`, contrast with `#F5F5F5`
/// is >= 8.6:1 (WCAG AAA).
const int kTranslucentDarkScrimRgb = 0x101216;
const double kTranslucentDarkScrimAlpha = 0.78;
const int kTranslucentDarkTextRgb = 0xF5F5F5;
const int kTranslucentDarkSecondaryRgb = 0xB8C0CC;

/// Light-mode translucent sidebar scrim (`#F5F6FA` @ 84%).
/// Worst-case over pure black (`#000000`): `#CECFD2`, contrast with `#121212`
/// is >= 12.1:1 (WCAG AAA).
const int kTranslucentLightScrimRgb = 0xF5F6FA;
const double kTranslucentLightScrimAlpha = 0.84;
const int kTranslucentLightTextRgb = 0x121212;
const int kTranslucentLightSecondaryRgb = 0x4A4F5A;

Color _rgbColor(int rgb, [double alpha = 1.0]) =>
    Color(((alpha.clamp(0.0, 1.0) * 255.0).round() << 24) | (rgb & 0x00FFFFFF));

int _colorRgb24(Color c) => c.toARGB32() & 0x00FFFFFF;

/// Resolved visual tokens for the entire player sidebar (`VideoSidebarHost`,
/// `Subtitles`, `Comments`, `Chat`, and Portrait panes).
@immutable
class ResolvedVideoSidebarPalette {
  const ResolvedVideoSidebarPalette({
    required this.isFollowTheme,
    required this.usesOverlayMode,
    required this.surfaceColor,
    required this.dividerColor,
    required this.activeFillColor,
    required this.activeIndicatorColor,
    required this.activeTextColor,
    required this.primaryTextColor,
    required this.secondaryTextColor,
    required this.accentColor,
    required this.onAccentColor,
    required this.highlightStyle,
    required this.harmonizedColorScheme,
    required this.textContrastAdjusted,
    required this.timestampContrastAdjusted,
  });

  /// Fast-path flag: when `true`, all existing widgets render their exact
  /// factory appearance without altering colors or surfaces.
  final bool isFollowTheme;

  /// Whether `VideoPushAsideRow` should float the sidebar over the full-bleed
  /// video edge in landscape (`true` ONLY for `Translucent` when transparency
  /// is permitted; strictly `false` for `followTheme`, `minimal`, `pureOled`).
  final bool usesOverlayMode;

  final Color surfaceColor;
  final Color dividerColor;
  final Color activeFillColor;
  final Color activeIndicatorColor;
  final Color activeTextColor;
  final Color primaryTextColor;
  final Color secondaryTextColor;
  final Color accentColor;
  final Color onAccentColor;
  final VideoSidebarHighlightStyle highlightStyle;
  final ColorScheme harmonizedColorScheme;

  /// True when the user's chosen text/timestamp color had to be auto-adjusted
  /// for WCAG legibility against the effective sidebar surface.
  final bool textContrastAdjusted;
  final bool timestampContrastAdjusted;
}

/// Checks whether the current environment should suppress translucent overlay
/// surfaces (Reduce Transparency, High Contrast, E-ink, or Glass disabled).
bool shouldDisableSidebarTransparency(BuildContext context) {
  if (isEinkTheme(context)) return true;
  if (MediaQuery.highContrastOf(context)) return true;
  if (SystemTransparency.reduceTransparency.value) return true;
  if (isGlassDesign(context) &&
      glassMaterialOf(context) == FushiGlassMaterial.off) {
    return true;
  }
  return false;
}

/// Resolves [config] against the active app [Theme] and accessibility settings.
ResolvedVideoSidebarPalette resolveVideoSidebarPalette(
  BuildContext context,
  VideoSidebarStyleConfig config, {
  required bool isLandscape,
}) {
  final ThemeData theme = Theme.of(context);
  final ColorScheme cs = theme.colorScheme;
  final bool isDark = cs.brightness == Brightness.dark;
  final bool glass = isGlassDesign(context);
  final bool eink = isEinkTheme(context);

  // Fast-path: 100% untouched native visual styling for factory default.
  if (config.isFollowThemeAppearance) {
    final Color defaultSurface = glass
        ? (isDark ? const Color(0xFF141416) : const Color(0xFFF6F6F8))
        : cs.surfaceContainerLow;
    return ResolvedVideoSidebarPalette(
      isFollowTheme: true,
      usesOverlayMode: false,
      surfaceColor: defaultSurface,
      dividerColor: cs.outlineVariant,
      activeFillColor: cs.secondaryContainer,
      activeIndicatorColor: cs.primary,
      activeTextColor: cs.onSecondaryContainer,
      primaryTextColor: cs.onSurface,
      secondaryTextColor: cs.onSurfaceVariant,
      accentColor: cs.primary,
      onAccentColor: cs.onPrimary,
      highlightStyle: VideoSidebarHighlightStyle.filledCard,
      harmonizedColorScheme: cs,
      textContrastAdjusted: false,
      timestampContrastAdjusted: false,
    );
  }

  final bool suppressTransparency = shouldDisableSidebarTransparency(context);
  final bool allowOverlay =
      isLandscape && config.usesTranslucentOverlay && !suppressTransparency;

  // Determine base surface color & alpha.
  int baseSurfaceRgb;
  double surfaceAlpha = 1.0;
  int defaultTextRgb;
  int defaultSecondaryRgb;
  int defaultAccentRgb = _colorRgb24(cs.primary);

  switch (config.preset) {
    case VideoSidebarStylePreset.pureOled:
      baseSurfaceRgb = config.surfaceColorRgb ?? 0x000000;
      defaultTextRgb = 0xF5F5F5;
      defaultSecondaryRgb = 0x9E9E9E;
    case VideoSidebarStylePreset.translucent:
      if (isDark) {
        baseSurfaceRgb = config.surfaceColorRgb ?? kTranslucentDarkScrimRgb;
        surfaceAlpha = allowOverlay ? kTranslucentDarkScrimAlpha : 1.0;
        defaultTextRgb = kTranslucentDarkTextRgb;
        defaultSecondaryRgb = kTranslucentDarkSecondaryRgb;
      } else {
        baseSurfaceRgb = config.surfaceColorRgb ?? kTranslucentLightScrimRgb;
        surfaceAlpha = allowOverlay ? kTranslucentLightScrimAlpha : 1.0;
        defaultTextRgb = kTranslucentLightTextRgb;
        defaultSecondaryRgb = kTranslucentLightSecondaryRgb;
      }
    case VideoSidebarStylePreset.minimal:
      baseSurfaceRgb =
          config.surfaceColorRgb ?? _colorRgb24(cs.surfaceContainerLowest);
      defaultTextRgb = _colorRgb24(cs.onSurface);
      defaultSecondaryRgb = _colorRgb24(cs.onSurfaceVariant);
    case VideoSidebarStylePreset.followTheme:
      baseSurfaceRgb =
          config.surfaceColorRgb ?? _colorRgb24(cs.surfaceContainerLow);
      defaultTextRgb = _colorRgb24(cs.onSurface);
      defaultSecondaryRgb = _colorRgb24(cs.onSurfaceVariant);
    case VideoSidebarStylePreset.custom:
      if (config.surfaceColorRgb != null) {
        baseSurfaceRgb = config.surfaceColorRgb!;
      } else if (config.translucentSurface) {
        baseSurfaceRgb = isDark
            ? kTranslucentDarkScrimRgb
            : kTranslucentLightScrimRgb;
      } else {
        baseSurfaceRgb = _colorRgb24(cs.surfaceContainerLow);
      }
      if (config.translucentSurface && allowOverlay) {
        surfaceAlpha = isDark
            ? kTranslucentDarkScrimAlpha
            : kTranslucentLightScrimAlpha;
      }
      final bool effectiveSurfaceIsDark =
          relativeLuminanceRgb(baseSurfaceRgb) < 0.45;
      defaultTextRgb = effectiveSurfaceIsDark ? 0xF5F5F5 : 0x121212;
      defaultSecondaryRgb = effectiveSurfaceIsDark ? 0xA8B0BC : 0x555B66;
  }

  // For translucent overlay mode, check contrast against BOTH pure black and
  // pure white video backdrops so text never washes out on bright/dark scenes.
  int contrastBgRgb(int preferredFg) {
    if (!allowOverlay) return baseSurfaceRgb;
    final int overBlack = compositeRgbOverBackdrop(
      overlayRgb: baseSurfaceRgb,
      alpha: surfaceAlpha,
      backdropRgb: 0x000000,
    );
    final int overWhite = compositeRgbOverBackdrop(
      overlayRgb: baseSurfaceRgb,
      alpha: surfaceAlpha,
      backdropRgb: 0xFFFFFF,
    );
    return contrastRatioRgb(preferredFg, overBlack) <=
            contrastRatioRgb(preferredFg, overWhite)
        ? overBlack
        : overWhite;
  }

  final int preferredTextRgb = config.textColorRgb ?? defaultTextRgb;
  final int textCheckBg = contrastBgRgb(preferredTextRgb);
  final bool textAdjusted =
      config.textColorRgb != null &&
      needsContrastProtection(
        foregroundRgb: preferredTextRgb,
        backgroundRgb: textCheckBg,
        minRatio: 4.5,
      );
  final int resolvedTextRgb = ensureReadableForegroundRgb(
    preferredRgb: preferredTextRgb,
    backgroundRgb: textCheckBg,
    minRatio: 4.5,
  );

  final int preferredTimestampRgb =
      config.timestampColorRgb ?? defaultSecondaryRgb;
  final int tsCheckBg = contrastBgRgb(preferredTimestampRgb);
  final bool tsAdjusted =
      config.timestampColorRgb != null &&
      needsContrastProtection(
        foregroundRgb: preferredTimestampRgb,
        backgroundRgb: tsCheckBg,
        minRatio: 3.2,
      );
  final int resolvedTimestampRgb = ensureReadableForegroundRgb(
    preferredRgb: preferredTimestampRgb,
    backgroundRgb: tsCheckBg,
    minRatio: 3.2,
  );

  final int preferredAccentRgb = config.accentColorRgb ?? defaultAccentRgb;
  final Color accentColor = _rgbColor(preferredAccentRgb);
  final Color onAccentColor = fushiContrastForeground(accentColor);

  final Color surfaceColor = _rgbColor(baseSurfaceRgb, surfaceAlpha);
  final bool surfaceIsDark = relativeLuminanceRgb(baseSurfaceRgb) < 0.45;
  final Color primaryTextColor = _rgbColor(resolvedTextRgb);
  final Color secondaryTextColor = _rgbColor(resolvedTimestampRgb);

  final Color dividerColor = config.preset == VideoSidebarStylePreset.pureOled
      ? const Color(0xFF242424)
      : (eink
            ? (surfaceIsDark ? Colors.white : Colors.black)
            : primaryTextColor.withValues(alpha: surfaceIsDark ? 0.14 : 0.12));

  final Color activeFillColor;
  final Color activeIndicatorColor = accentColor;
  final Color activeTextColor;

  switch (config.highlightStyle) {
    case VideoSidebarHighlightStyle.filledCard:
      activeFillColor = accentColor.withValues(
        alpha: surfaceIsDark ? 0.24 : 0.18,
      );
      activeTextColor = primaryTextColor;
    case VideoSidebarHighlightStyle.softTint:
      activeFillColor = accentColor.withValues(
        alpha: surfaceIsDark ? 0.16 : 0.12,
      );
      activeTextColor = primaryTextColor;
    case VideoSidebarHighlightStyle.leftBar:
      activeFillColor = Colors.transparent;
      activeTextColor = _rgbColor(
        ensureReadableForegroundRgb(
          preferredRgb: preferredAccentRgb,
          backgroundRgb: contrastBgRgb(preferredAccentRgb),
          minRatio: 3.6,
        ),
      );
    case VideoSidebarHighlightStyle.textOnly:
      activeFillColor = Colors.transparent;
      activeTextColor = _rgbColor(
        ensureReadableForegroundRgb(
          preferredRgb: preferredAccentRgb,
          backgroundRgb: contrastBgRgb(preferredAccentRgb),
          minRatio: 4.5,
        ),
      );
  }

  final ColorScheme harmonized = cs.copyWith(
    brightness: surfaceIsDark ? Brightness.dark : Brightness.light,
    surface: surfaceColor,
    surfaceContainerLowest: surfaceColor,
    surfaceContainerLow: surfaceColor,
    surfaceContainer: allowOverlay
        ? _rgbColor(baseSurfaceRgb, (surfaceAlpha + 0.08).clamp(0.0, 1.0))
        : (surfaceIsDark
              ? Color.alphaBlend(
                  Colors.white.withValues(alpha: 0.05),
                  surfaceColor,
                )
              : Color.alphaBlend(
                  Colors.black.withValues(alpha: 0.04),
                  surfaceColor,
                )),
    surfaceContainerHigh: allowOverlay
        ? _rgbColor(baseSurfaceRgb, (surfaceAlpha + 0.12).clamp(0.0, 1.0))
        : (surfaceIsDark
              ? Color.alphaBlend(
                  Colors.white.withValues(alpha: 0.08),
                  surfaceColor,
                )
              : Color.alphaBlend(
                  Colors.black.withValues(alpha: 0.06),
                  surfaceColor,
                )),
    onSurface: primaryTextColor,
    onSurfaceVariant: secondaryTextColor,
    primary: accentColor,
    onPrimary: onAccentColor,
    secondaryContainer: accentColor.withValues(
      alpha: surfaceIsDark ? 0.22 : 0.16,
    ),
    onSecondaryContainer: primaryTextColor,
    outlineVariant: dividerColor,
  );

  return ResolvedVideoSidebarPalette(
    isFollowTheme: false,
    usesOverlayMode: allowOverlay,
    surfaceColor: surfaceColor,
    dividerColor: dividerColor,
    activeFillColor: activeFillColor,
    activeIndicatorColor: activeIndicatorColor,
    activeTextColor: activeTextColor,
    primaryTextColor: primaryTextColor,
    secondaryTextColor: secondaryTextColor,
    accentColor: accentColor,
    onAccentColor: onAccentColor,
    highlightStyle: config.highlightStyle,
    harmonizedColorScheme: harmonized,
    textContrastAdjusted: textAdjusted,
    timestampContrastAdjusted: tsAdjusted,
  );
}

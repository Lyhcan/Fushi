import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/video/video_sidebar_policy.dart';
import 'package:fushi/src/media/video/video_sidebar_style.dart';
import 'package:fushi/src/media/video/video_sidebar_style_theme.dart';
import 'package:fushi/src/utils/components/fushi_color_preset_picker.dart';
import 'package:fushi/src/utils/components/fushi_press_scale.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_buttons.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_chips.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_lists.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_toggles.dart';
import 'package:fushi/src/utils/components/glass/fushi_icon.dart';
import 'package:fushi/src/utils/fushi_icons.dart';
import 'package:fushi/src/utils/misc/platform_utils.dart'
    show HorizontalDragScrollable;
import 'package:material_ui/material_ui.dart';

/// Compact live customizer panel for the player sidebar.
///
/// Designed to sit alongside the open Sidebar without covering it:
/// - In Landscape: opposite edge of the open Sidebar (`~390dp` tall).
/// - In Portrait `split`: left video column.
/// - In Portrait `stacked` (360dp phone): top sheet over the video band so the
///   bottom subtitle list remains visible live.
class VideoSidebarCustomizerPanel extends StatelessWidget {
  const VideoSidebarCustomizerPanel({
    super.key,
    required this.config,
    required this.resolvedPalette,
    required this.side,
    required this.autoReturnSeconds,
    required this.defaultTab,
    required this.onConfigChanged,
    required this.onSideChanged,
    required this.onAutoReturnChanged,
    required this.onDefaultTabChanged,
    required this.onResetToTheme,
    required this.onClose,
    this.showSideControl = true,
    this.compactTopSheet = false,
  });

  final VideoSidebarStyleConfig config;
  final ResolvedVideoSidebarPalette resolvedPalette;
  final VideoSidebarSide side;
  final int autoReturnSeconds;
  final VideoSidebarDefaultTab defaultTab;
  final ValueChanged<VideoSidebarStyleConfig> onConfigChanged;
  final ValueChanged<VideoSidebarSide> onSideChanged;
  final ValueChanged<int> onAutoReturnChanged;
  final ValueChanged<VideoSidebarDefaultTab> onDefaultTabChanged;
  final VoidCallback onResetToTheme;
  final VoidCallback onClose;

  /// Whether to show the `Sidebar side` (`Right` / `Left`) switch (`true` in
  /// landscape, `false` in portrait).
  final bool showSideControl;

  /// Tighter vertical padding for phone portrait top-anchored live sheet.
  final bool compactTopSheet;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final double hPad = compactTopSheet ? 10 : 12;
    return Material(
      type: MaterialType.transparency,
      child: Column(
        key: const ValueKey<String>('video-sidebar-customizer-panel'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _buildHeader(context, cs),
          const FushiDividerControl(height: 1),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                hPad,
                compactTopSheet ? 6 : 8,
                hPad,
                compactTopSheet ? 10 : 14,
              ),
              children: <Widget>[
                _sectionTitle(cs, t.video_sidebar_section_behavior),
                const SizedBox(height: 6),
                _buildBehaviorSection(context, cs),
                const SizedBox(height: 12),
                _sectionTitle(cs, t.video_sidebar_section_presets),
                const SizedBox(height: 6),
                _buildPresetsSection(context, cs),
                const SizedBox(height: 12),
                _sectionTitle(cs, t.video_sidebar_highlight_style),
                const SizedBox(height: 6),
                _buildHighlightSection(context, cs),
                const SizedBox(height: 12),
                _sectionTitle(cs, t.video_sidebar_section_clean_layout),
                const SizedBox(height: 4),
                _buildCleanLayoutSection(context, cs),
                const SizedBox(height: 12),
                _sectionTitle(cs, t.video_sidebar_section_colors),
                const SizedBox(height: 6),
                _buildColorsSection(context, cs),
                const SizedBox(height: 12),
                _sectionTitle(cs, t.video_sidebar_section_toolbar_buttons),
                const SizedBox(height: 4),
                _buildToolbarButtonsSection(context, cs),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context, ColorScheme cs) {
    final bool canReset = !config.isFollowThemeAppearance;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 6, 4),
      child: Row(
        children: <Widget>[
          FushiIcon(FushiIcons.appearance, size: 18, color: cs.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              t.video_sidebar_customize,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: cs.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          FushiTextButton(
            key: const ValueKey<String>('video-sidebar-customizer-reset'),
            onPressed: canReset ? onResetToTheme : null,
            child: Text(t.reset, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          FushiIconButtonControl(
            key: const ValueKey<String>('video-sidebar-customizer-close'),
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            icon: const FushiIcon(FushiIcons.close, size: 18),
            color: cs.onSurfaceVariant,
            style: IconButton.styleFrom(
              fixedSize: const Size.square(34),
              minimumSize: const Size.square(34),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: onClose,
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(ColorScheme cs, String label) => Text(
    label,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(
      color: cs.primary,
      fontSize: 12,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.2,
    ),
  );

  Widget _buildBehaviorSection(BuildContext context, ColorScheme cs) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (showSideControl) ...<Widget>[
          Text(
            t.video_setting_sidebar_side,
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
          ),
          const SizedBox(height: 4),
          FushiSegmentedButton<VideoSidebarSide>(
            key: const ValueKey<String>('video-sidebar-customizer-side'),
            showSelectedIcon: false,
            segments: <ButtonSegment<VideoSidebarSide>>[
              ButtonSegment<VideoSidebarSide>(
                value: VideoSidebarSide.right,
                label: Text(
                  t.video_setting_sidebar_side_right,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ButtonSegment<VideoSidebarSide>(
                value: VideoSidebarSide.left,
                label: Text(
                  t.video_setting_sidebar_side_left,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
            selected: <VideoSidebarSide>{side},
            onSelectionChanged: (Set<VideoSidebarSide> next) {
              if (next.isNotEmpty) onSideChanged(next.first);
            },
            style: SegmentedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
          const SizedBox(height: 8),
        ],
        Text(
          t.video_setting_sidebar_auto_return,
          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
        ),
        const SizedBox(height: 4),
        HorizontalDragScrollable(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: <Widget>[
                for (final int s
                    in kVideoSidebarAutoReturnPresetsSeconds) ...<Widget>[
                  FushiChoiceChip(
                    key: ValueKey<String>('video-sidebar-auto-return-$s'),
                    label: Text(
                      s == 0
                          ? t.video_setting_sidebar_auto_return_off
                          : t.video_setting_sidebar_auto_return_seconds(
                              seconds: s,
                            ),
                    ),
                    selected: autoReturnSeconds == s,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onSelected: (bool _) => onAutoReturnChanged(s),
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          t.video_setting_sidebar_default_tab,
          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
        ),
        const SizedBox(height: 4),
        FushiSegmentedButton<VideoSidebarDefaultTab>(
          showSelectedIcon: false,
          segments: <ButtonSegment<VideoSidebarDefaultTab>>[
            ButtonSegment<VideoSidebarDefaultTab>(
              value: VideoSidebarDefaultTab.subtitles,
              label: Text(
                t.video_setting_sidebar_default_tab_subtitles,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            ButtonSegment<VideoSidebarDefaultTab>(
              value: VideoSidebarDefaultTab.lastUsed,
              label: Text(
                t.video_setting_sidebar_default_tab_last_used,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
          selected: <VideoSidebarDefaultTab>{defaultTab},
          onSelectionChanged: (Set<VideoSidebarDefaultTab> next) {
            if (next.isNotEmpty) onDefaultTabChanged(next.first);
          },
          style: SegmentedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
      ],
    );
  }

  Widget _buildPresetsSection(BuildContext context, ColorScheme cs) {
    final List<(VideoSidebarStylePreset, String, Color, Color)> presets =
        <(VideoSidebarStylePreset, String, Color, Color)>[
          (
            VideoSidebarStylePreset.followTheme,
            t.video_sidebar_preset_follow_theme,
            cs.surfaceContainerLow,
            cs.primary,
          ),
          (
            VideoSidebarStylePreset.minimal,
            t.video_sidebar_preset_minimal,
            cs.surfaceContainerLowest,
            cs.primary,
          ),
          (
            VideoSidebarStylePreset.pureOled,
            t.video_sidebar_preset_pure_oled,
            const Color(0xFF000000),
            cs.primary,
          ),
          (
            VideoSidebarStylePreset.translucent,
            t.video_sidebar_preset_translucent,
            const Color(0xC7101216),
            cs.primary,
          ),
        ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        HorizontalDragScrollable(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: <Widget>[
                for (int i = 0; i < presets.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(width: 8),
                  _PresetPreviewCard(
                    key: ValueKey<String>(
                      'video-sidebar-preset-${presets[i].$1.storageValue}',
                    ),
                    label: presets[i].$2,
                    surface: presets[i].$3,
                    accent: presets[i].$4,
                    selected: config.preset == presets[i].$1,
                    isTranslucent:
                        presets[i].$1 == VideoSidebarStylePreset.translucent,
                    onTap: () =>
                        onConfigChanged(config.applyPreset(presets[i].$1)),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (config.preset == VideoSidebarStylePreset.custom) ...<Widget>[
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              FushiIcon(FushiIcons.check, size: 14, color: cs.primary),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  t.video_sidebar_preset_custom,
                  style: TextStyle(
                    color: cs.onSurfaceVariant,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              FushiTextButton(
                onPressed: onResetToTheme,
                child: Text(t.video_sidebar_reset_to_theme),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildHighlightSection(BuildContext context, ColorScheme cs) {
    final List<(VideoSidebarHighlightStyle, String)> styles =
        <(VideoSidebarHighlightStyle, String)>[
          (
            VideoSidebarHighlightStyle.filledCard,
            t.video_sidebar_highlight_filled_card,
          ),
          (
            VideoSidebarHighlightStyle.softTint,
            t.video_sidebar_highlight_soft_tint,
          ),
          (
            VideoSidebarHighlightStyle.leftBar,
            t.video_sidebar_highlight_left_bar,
          ),
          (
            VideoSidebarHighlightStyle.textOnly,
            t.video_sidebar_highlight_text_only,
          ),
        ];

    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: <Widget>[
        for (final (VideoSidebarHighlightStyle style, String label) in styles)
          _HighlightPreviewTile(
            key: ValueKey<String>(
              'video-sidebar-highlight-${style.storageValue}',
            ),
            style: style,
            label: label,
            selected: config.highlightStyle == style,
            accent: resolvedPalette.accentColor,
            onTap: () => onConfigChanged(config.withHighlightStyle(style)),
          ),
      ],
    );
  }

  Widget _buildCleanLayoutSection(BuildContext context, ColorScheme cs) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _toggleRow(
          key: const ValueKey<String>('video-sidebar-toggle-timestamps'),
          cs: cs,
          title: t.video_sidebar_show_timestamps,
          value: config.showTimestamps,
          onChanged: (bool v) =>
              onConfigChanged(config.copyWith(showTimestamps: v)),
        ),
        _toggleRow(
          key: const ValueKey<String>('video-sidebar-toggle-toolbar'),
          cs: cs,
          title: t.video_sidebar_show_subtitle_toolbar,
          subtitle: !config.showSubtitleToolbar
              ? t.video_sidebar_clean_mode_hint
              : null,
          value: config.showSubtitleToolbar,
          onChanged: (bool v) =>
              onConfigChanged(config.copyWith(showSubtitleToolbar: v)),
        ),
      ],
    );
  }

  Widget _toggleRow({
    Key? key,
    required ColorScheme cs,
    required String title,
    String? subtitle,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: cs.onSurface, fontSize: 13),
                ),
                if (subtitle != null)
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 11),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FushiSwitch(key: key, value: value, onChanged: onChanged),
        ],
      ),
    );
  }

  Widget _buildColorsSection(BuildContext context, ColorScheme cs) {
    final bool contrastActive =
        resolvedPalette.textContrastAdjusted ||
        resolvedPalette.timestampContrastAdjusted;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _colorRow(
          context: context,
          cs: cs,
          roleKey: 'surface',
          label: t.video_sidebar_color_surface,
          selectedRgb: config.surfaceColorRgb,
          activeColor: resolvedPalette.surfaceColor,
          swatches: const <int>[
            0x000000,
            0x121418,
            0x1D2026,
            0xF6F6F8,
            0xFFFFFF,
            0xFAF4E8,
          ],
          onSelected: (int? rgb) => onConfigChanged(
            rgb == null
                ? config.withColorOverride(clearSurfaceColor: true)
                : config.withColorOverride(surfaceColorRgb: rgb),
          ),
        ),
        const SizedBox(height: 8),
        _colorRow(
          context: context,
          cs: cs,
          roleKey: 'accent',
          label: t.video_sidebar_color_accent,
          selectedRgb: config.accentColorRgb,
          activeColor: resolvedPalette.accentColor,
          swatches: const <int>[
            0x4F8EF7,
            0x6C63FF,
            0x22B8CF,
            0x2FB344,
            0xF59F00,
            0xE64980,
          ],
          onSelected: (int? rgb) => onConfigChanged(
            rgb == null
                ? config.withColorOverride(clearAccentColor: true)
                : config.withColorOverride(accentColorRgb: rgb),
          ),
        ),
        const SizedBox(height: 8),
        _colorRow(
          context: context,
          cs: cs,
          roleKey: 'text',
          label: t.video_sidebar_color_text,
          selectedRgb: config.textColorRgb,
          activeColor: resolvedPalette.primaryTextColor,
          swatches: const <int>[
            0xFFFFFF,
            0xE6E9EF,
            0xF5EBD6,
            0x121212,
            0x2B2F36,
          ],
          onSelected: (int? rgb) => onConfigChanged(
            rgb == null
                ? config.withColorOverride(clearTextColor: true)
                : config.withColorOverride(textColorRgb: rgb),
          ),
        ),
        const SizedBox(height: 8),
        _colorRow(
          context: context,
          cs: cs,
          roleKey: 'timestamps',
          label: t.video_sidebar_color_timestamps,
          selectedRgb: config.timestampColorRgb,
          activeColor: resolvedPalette.secondaryTextColor,
          swatches: const <int>[
            0x9E9E9E,
            0xB8C0CC,
            0x8EC5FC,
            0x555B66,
            0x3D434C,
          ],
          onSelected: (int? rgb) => onConfigChanged(
            rgb == null
                ? config.withColorOverride(clearTimestampColor: true)
                : config.withColorOverride(timestampColorRgb: rgb),
          ),
        ),
        if (contrastActive) ...<Widget>[
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              FushiIcon(FushiIcons.info, size: 13, color: cs.primary),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  t.video_sidebar_auto_contrast_active,
                  style: TextStyle(color: cs.primary, fontSize: 11),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _colorRow({
    required BuildContext context,
    required ColorScheme cs,
    required String roleKey,
    required String label,
    required int? selectedRgb,
    required Color activeColor,
    required List<int> swatches,
    required ValueChanged<int?> onSelected,
  }) {
    final bool isAuto = selectedRgb == null;
    final String? matchedPresetId = isAuto
        ? 'auto'
        : swatches.contains(selectedRgb)
        ? selectedRgb.toRadixString(16)
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: cs.onSurfaceVariant,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            if (!isAuto)
              FushiTextButton(
                key: ValueKey<String>('video-sidebar-color-$roleKey-auto'),
                onPressed: () => onSelected(null),
                child: Text(t.video_sidebar_color_auto),
              ),
          ],
        ),
        const SizedBox(height: 4),
        FushiColorPresetPicker(
          swatchSize: 28,
          spacing: 6,
          runSpacing: 6,
          dialogTitle: label,
          selectedPresetId: matchedPresetId,
          activeColor: activeColor,
          customButtonKey: ValueKey<String>(
            'video-sidebar-color-$roleKey-custom',
          ),
          presets: <FushiColorPresetOption>[
            FushiColorPresetOption(
              id: 'auto',
              label: t.video_sidebar_color_auto,
              color: cs.surfaceContainerHighest,
            ),
            for (final int rgb in swatches)
              FushiColorPresetOption(
                id: rgb.toRadixString(16),
                label:
                    '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}',
                color: Color(0xFF000000 | rgb),
              ),
          ],
          onPresetSelected: (String id) {
            if (id == 'auto') {
              onSelected(null);
            } else {
              onSelected(int.parse(id, radix: 16));
            }
          },
          onCustomColorSelected: (Color c) =>
              onSelected(c.toARGB32() & 0x00FFFFFF),
        ),
      ],
    );
  }

  Widget _buildToolbarButtonsSection(BuildContext context, ColorScheme cs) {
    final List<VideoSubtitleToolbarAction> order = config.toolbarOrder;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (int i = 0; i < order.length; i++)
          _toolbarActionRow(context, cs, order[i], i, order.length),
      ],
    );
  }

  String _toolbarActionLabel(
    VideoSubtitleToolbarAction action,
  ) => switch (action) {
    VideoSubtitleToolbarAction.search => t.video_subtitle_list_search,
    VideoSubtitleToolbarAction.autoScroll => t.video_subtitle_list_auto_scroll,
    VideoSubtitleToolbarAction.showEffects =>
      t.video_subtitle_list_show_effects,
    VideoSubtitleToolbarAction.tapLookup => t.video_subtitle_list_tap_lookup,
    VideoSubtitleToolbarAction.fontSize => t.video_sidebar_action_font_size,
    VideoSubtitleToolbarAction.switchSide => t.video_sidebar_action_switch_side,
    VideoSubtitleToolbarAction.customizeSidebar => t.video_sidebar_customize,
  };

  Widget _toolbarActionRow(
    BuildContext context,
    ColorScheme cs,
    VideoSubtitleToolbarAction action,
    int index,
    int total,
  ) {
    final bool locked = action == VideoSubtitleToolbarAction.customizeSidebar;
    final bool isVisible =
        locked || !config.hiddenToolbarActions.contains(action);
    final String? subtitle = locked
        ? t.video_sidebar_always_available
        : (action == VideoSubtitleToolbarAction.switchSide && !showSideControl
              ? t.video_sidebar_landscape_only
              : null);
    return Padding(
      key: ValueKey<String>('video-sidebar-toolbar-row-${action.storageValue}'),
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: <Widget>[
          FushiIconButtonControl(
            key: ValueKey<String>(
              'video-sidebar-toolbar-up-${action.storageValue}',
            ),
            tooltip: t.video_sidebar_move_up,
            icon: const FushiIcon(FushiIcons.arrowUp, size: 16),
            color: index > 0 ? cs.onSurfaceVariant : cs.outline,
            style: IconButton.styleFrom(
              fixedSize: const Size.square(30),
              minimumSize: const Size.square(30),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: index > 0
                ? () => onConfigChanged(config.moveToolbarAction(action, -1))
                : null,
          ),
          FushiIconButtonControl(
            key: ValueKey<String>(
              'video-sidebar-toolbar-down-${action.storageValue}',
            ),
            tooltip: t.video_sidebar_move_down,
            icon: const FushiIcon(FushiIcons.arrowDown, size: 16),
            color: index < total - 1 ? cs.onSurfaceVariant : cs.outline,
            style: IconButton.styleFrom(
              fixedSize: const Size.square(30),
              minimumSize: const Size.square(30),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: index < total - 1
                ? () => onConfigChanged(config.moveToolbarAction(action, 1))
                : null,
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  _toolbarActionLabel(action),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: cs.onSurface, fontSize: 13),
                ),
                if (subtitle != null)
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: cs.onSurfaceVariant,
                      fontSize: 10.5,
                    ),
                  ),
              ],
            ),
          ),
          if (locked)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: FushiIcon(FushiIcons.lock, size: 16, color: cs.primary),
            ),
          FushiSwitch(
            key: ValueKey<String>(
              'video-sidebar-toolbar-toggle-${action.storageValue}',
            ),
            value: isVisible,
            onChanged: locked
                ? null
                : (bool v) => onConfigChanged(
                    config.withToolbarActionVisible(action, v),
                  ),
          ),
        ],
      ),
    );
  }
}

class _PresetPreviewCard extends StatelessWidget {
  const _PresetPreviewCard({
    super.key,
    required this.label,
    required this.surface,
    required this.accent,
    required this.selected,
    required this.isTranslucent,
    required this.onTap,
  });

  final String label;
  final Color surface;
  final Color accent;
  final bool selected;
  final bool isTranslucent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return FushiPressScale(
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          width: 96,
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: cs.surfaceContainer,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? cs.primary : cs.outlineVariant,
              width: selected ? 2 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Container(
                height: 28,
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: cs.outlineVariant.withValues(alpha: 0.4),
                  ),
                ),
                padding: const EdgeInsets.all(4),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Container(
                      height: 4,
                      width: isTranslucent ? 42 : 52,
                      decoration: BoxDecoration(
                        color: accent,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Container(
                      height: 3,
                      width: 34,
                      decoration: BoxDecoration(
                        color: surface.computeLuminance() < 0.45
                            ? Colors.white54
                            : Colors.black38,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? cs.primary : cs.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HighlightPreviewTile extends StatelessWidget {
  const _HighlightPreviewTile({
    super.key,
    required this.style,
    required this.label,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  final VideoSidebarHighlightStyle style;
  final String label;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final Color previewBg = switch (style) {
      VideoSidebarHighlightStyle.filledCard => accent.withValues(alpha: 0.28),
      VideoSidebarHighlightStyle.softTint => accent.withValues(alpha: 0.14),
      VideoSidebarHighlightStyle.leftBar ||
      VideoSidebarHighlightStyle.textOnly => Colors.transparent,
    };
    final bool hasBar =
        style == VideoSidebarHighlightStyle.filledCard ||
        style == VideoSidebarHighlightStyle.softTint ||
        style == VideoSidebarHighlightStyle.leftBar;
    final Color barColor = style == VideoSidebarHighlightStyle.textOnly
        ? cs.onSurface
        : accent;

    return FushiPressScale(
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: selected
                ? cs.primaryContainer.withValues(alpha: 0.45)
                : cs.surfaceContainer,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected ? cs.primary : cs.outlineVariant,
              width: selected ? 1.8 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 22,
                height: 16,
                decoration: BoxDecoration(
                  color: previewBg,
                  borderRadius: BorderRadius.circular(3),
                  border: hasBar
                      ? Border(left: BorderSide(color: accent, width: 3))
                      : null,
                ),
                alignment: Alignment.centerLeft,
                padding: EdgeInsets.only(left: hasBar ? 3 : 2, right: 2),
                child: Container(height: 3, color: barColor),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? cs.primary : cs.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/shortcuts/gamepad_cursor_controller.dart';
import 'package:fushi/src/shortcuts/gamepad_cursor_overlay.dart';
import 'package:fushi/src/shortcuts/gamepad_cursor_settings.dart';
import 'package:fushi/src/utils/adaptive/adaptive_platform.dart'
    show isCupertinoPlatform;
import 'package:fushi/src/utils/components/fushi_color_preset_picker.dart';
import 'package:fushi/src/utils/components/glass/fushi_expressive_controls.dart'
    show FushiButtonSize;
import 'package:fushi/src/utils/components/glass/fushi_glass_buttons.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_scope.dart'
    show fushiGlassFill;
import 'package:fushi/src/utils/components/glass/fushi_icon.dart';
import 'package:fushi/src/utils/components/settings_shared.dart';
import 'package:fushi/src/utils/fushi_icons.dart';

/// Split-background live preview card for virtual cursor customization.
/// Shows the exact cursor over both a light EPUB surface and a dark OLED surface
/// with a compact "Test click" button so press feedback can be verified live.
class GamepadCursorLivePreviewCard extends StatefulWidget {
  const GamepadCursorLivePreviewCard({
    super.key,
    required this.config,
    required this.title,
    required this.lightLabel,
    required this.darkLabel,
    required this.testClickLabel,
  });

  final GamepadCursorConfig config;
  final String title;
  final String lightLabel;
  final String darkLabel;
  final String testClickLabel;

  @override
  State<GamepadCursorLivePreviewCard> createState() =>
      _GamepadCursorLivePreviewCardState();
}

class _GamepadCursorLivePreviewCardState
    extends State<GamepadCursorLivePreviewCard> {
  final ValueNotifier<bool> _pressed = ValueNotifier<bool>(false);
  Timer? _releaseTimer;

  @override
  void dispose() {
    _releaseTimer?.cancel();
    _pressed.dispose();
    super.dispose();
  }

  void _triggerTapPreview() {
    _releaseTimer?.cancel();
    _pressed.value = true;
    _releaseTimer = Timer(const Duration(milliseconds: 280), () {
      if (mounted) _pressed.value = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    final bool cupertino = isCupertinoPlatform(context);
    final ResolvedGamepadCursorVisuals visuals = resolveGamepadCursorVisuals(
      style: widget.config.style,
      sizeScale: widget.config.sizeScale,
      colorPreset: widget.config.colorPreset,
      customColor: widget.config.customColor,
      opacity: widget.config.opacity,
      outline: widget.config.outline,
      clickAnimation: widget.config.clickAnimation,
      themePrimary: cs.primary,
    );

    final Widget previewArea = ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        height: 144,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Expanded(
                  child: _PreviewHalfSurface(
                    label: widget.lightLabel,
                    background: const Color(0xFFFAF8F3),
                    lineColor: const Color(0x221F2937),
                    labelColor: const Color(0xAA1F2937),
                    visuals: visuals,
                    pressedListenable: _pressed,
                  ),
                ),
                Expanded(
                  child: _PreviewHalfSurface(
                    label: widget.darkLabel,
                    background: const Color(0xFF0A0A0D),
                    lineColor: const Color(0x22FFFFFF),
                    labelColor: const Color(0xAAFFFFFF),
                    visuals: visuals,
                    pressedListenable: _pressed,
                  ),
                ),
              ],
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: Align(
                  alignment: Alignment.center,
                  child: Container(
                    width: 1,
                    color: cs.outlineVariant.withValues(alpha: 0.5),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    final Widget header = Row(
      children: <Widget>[
        FushiIcon(
          FushiIcons.visibility,
          size: 18,
          color: cupertino
              ? CupertinoColors.secondaryLabel.resolveFrom(context)
              : cs.onSurfaceVariant,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            widget.title,
            style: theme.textTheme.labelLarge?.copyWith(
              color: cs.onSurfaceVariant,
            ),
          ),
        ),
        GestureDetector(
          onTapDown: (_) {
            _releaseTimer?.cancel();
            _pressed.value = true;
          },
          onTapUp: (_) {
            _releaseTimer = Timer(const Duration(milliseconds: 180), () {
              if (mounted) _pressed.value = false;
            });
          },
          onTapCancel: () {
            _releaseTimer?.cancel();
            _pressed.value = false;
          },
          child: FushiOutlinedButton.icon(
            onPressed: _triggerTapPreview,
            icon: const FushiIcon(FushiIcons.touch, size: 15),
            label: Text(widget.testClickLabel),
            size: FushiButtonSize.s,
          ),
        ),
      ],
    );

    final Widget content = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[header, const SizedBox(height: 10), previewArea],
      ),
    );

    if (cupertino) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: fushiGlassFill(context),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: CupertinoColors.separator.resolveFrom(context),
          ),
        ),
        child: content,
      );
    }
    return Material(
      color: cs.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.55)),
      ),
      child: content,
    );
  }
}

class _PreviewHalfSurface extends StatelessWidget {
  const _PreviewHalfSurface({
    required this.label,
    required this.background,
    required this.lineColor,
    required this.labelColor,
    required this.visuals,
    required this.pressedListenable,
  });

  final String label;
  final Color background;
  final Color lineColor;
  final Color labelColor;
  final ResolvedGamepadCursorVisuals visuals;
  final ValueNotifier<bool> pressedListenable;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: background,
      child: Stack(
        alignment: Alignment.center,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Container(
                  height: 6,
                  decoration: BoxDecoration(
                    color: lineColor,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: 0.78,
                  child: Container(
                    height: 6,
                    decoration: BoxDecoration(
                      color: lineColor,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
                FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: 0.62,
                  child: Container(
                    height: 6,
                    decoration: BoxDecoration(
                      color: lineColor,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Opacity(
            opacity: visuals.opacity,
            child: SizedBox.square(
              dimension: visuals.boxSizeDp,
              child: CustomPaint(
                painter: GamepadCursorPainter(
                  visuals: visuals,
                  pressedListenable: pressedListenable,
                ),
              ),
            ),
          ),
          Positioned(
            left: 10,
            bottom: 8,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: labelColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Returns the localized display label for a [GamepadCursorColorPreset].
String gamepadCursorColorLabel(GamepadCursorColorPreset preset) =>
    switch (preset) {
      GamepadCursorColorPreset.white => t.settings_gamepad_cursor_color_white,
      GamepadCursorColorPreset.theme => t.settings_gamepad_cursor_color_theme,
      GamepadCursorColorPreset.cyan => t.settings_gamepad_cursor_color_cyan,
      GamepadCursorColorPreset.yellow => t.settings_gamepad_cursor_color_yellow,
      GamepadCursorColorPreset.green => t.settings_gamepad_cursor_color_green,
      GamepadCursorColorPreset.coral => t.settings_gamepad_cursor_color_coral,
      GamepadCursorColorPreset.purple => t.settings_gamepad_cursor_color_purple,
      GamepadCursorColorPreset.obsidian =>
        t.settings_gamepad_cursor_color_obsidian,
    };

/// Returns the localized display label for a [GamepadCursorColorSelection].
String gamepadCursorColorSelectionLabel(
  GamepadCursorColorSelection selection,
) => selection.isCustom
    ? '${t.color_picker_custom} (${selection.wireValue})'
    : gamepadCursorColorLabel(selection.preset!);

/// Adaptive color swatch row for the 8 high-contrast cursor color presets plus
/// a free HSV/Hex custom color picker.
class GamepadCursorColorRow extends StatelessWidget {
  const GamepadCursorColorRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onSelected,
    this.previewConfig,
  });

  final String title;
  final String subtitle;
  final GamepadCursorColorSelection selected;
  final ValueChanged<GamepadCursorColorSelection> onSelected;
  final GamepadCursorConfig? previewConfig;

  static final ValueNotifier<bool> _staticUnpressed = ValueNotifier<bool>(
    false,
  );

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    final Color activeColor =
        selected.customColor ??
        (selected.preset == GamepadCursorColorPreset.theme
            ? cs.primary
            : selected.preset!.fixedColor!);
    final GamepadCursorConfig baseConfig =
        previewConfig ?? const GamepadCursorConfig();

    return AdaptiveSettingsRow(
      title: title,
      subtitle: '$subtitle · ${gamepadCursorColorSelectionLabel(selected)}',
      icon: FushiIcons.outlineColor,
      showIcon: true,
      controlBelow: true,
      trailing: Padding(
        padding: const EdgeInsets.only(top: 10),
        child: FushiColorPresetPicker(
          presets: <FushiColorPresetOption>[
            for (final GamepadCursorColorPreset preset
                in GamepadCursorColorPreset.values)
              FushiColorPresetOption(
                key: ValueKey<String>(
                  'gamepad-cursor-color-${preset.wireValue}',
                ),
                id: preset.wireValue,
                label: gamepadCursorColorLabel(preset),
                color: preset == GamepadCursorColorPreset.theme
                    ? cs.primary
                    : preset.fixedColor!,
              ),
          ],
          selectedPresetId: selected.preset?.wireValue,
          activeColor: activeColor,
          customButtonKey: const ValueKey<String>(
            'gamepad-cursor-color-custom',
          ),
          dialogTitle: title,
          swatchSize: 28,
          spacing: 10,
          runSpacing: 10,
          dialogPreviewBuilder: (BuildContext _, Color draftColor) {
            final ResolvedGamepadCursorVisuals draftVisuals =
                resolveGamepadCursorVisuals(
                  style: baseConfig.style,
                  sizeScale: baseConfig.sizeScale.clamp(0.60, 1.35),
                  colorPreset: baseConfig.colorPreset,
                  customColor: draftColor,
                  opacity: baseConfig.opacity,
                  outline: baseConfig.outline,
                  clickAnimation: baseConfig.clickAnimation,
                  themePrimary: cs.primary,
                );
            return ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                height: 80,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Expanded(
                      child: _PreviewHalfSurface(
                        label: t.color_picker_preview_light,
                        background: const Color(0xFFFAF8F3),
                        lineColor: const Color(0x221F2937),
                        labelColor: const Color(0xAA1F2937),
                        visuals: draftVisuals,
                        pressedListenable: _staticUnpressed,
                      ),
                    ),
                    Expanded(
                      child: _PreviewHalfSurface(
                        label: t.color_picker_preview_dark,
                        background: const Color(0xFF0A0A0D),
                        lineColor: const Color(0x22FFFFFF),
                        labelColor: const Color(0xAAFFFFFF),
                        visuals: draftVisuals,
                        pressedListenable: _staticUnpressed,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
          onPresetSelected: (String id) => onSelected(
            GamepadCursorColorSelection.preset(
              GamepadCursorColorPreset.resolve(id),
            ),
          ),
          onCustomColorSelected: (Color color) =>
              onSelected(GamepadCursorColorSelection.custom(color)),
        ),
      ),
    );
  }
}

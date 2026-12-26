import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/utils/adaptive/adaptive_platform.dart';
import 'package:fushi/src/utils/components/fushi_dialog_color_picker.dart';
import 'package:fushi/src/utils/components/fushi_material_components.dart';
import 'package:fushi/src/utils/components/fushi_press_scale.dart';
import 'package:fushi/src/utils/components/glass/fushi_apple_palette.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_buttons.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_feedback.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_overlays.dart';
import 'package:fushi/src/utils/components/glass/fushi_icon.dart';
import 'package:fushi/src/utils/fushi_icons.dart';
import 'package:fushi/src/utils/misc/show_app_dialog.dart';

final RegExp _strictHexRgbPattern = RegExp(r'^#?([0-9a-fA-F]{6})$');

/// Formats [color] as an uppercase `#RRGGBB` string (alpha ignored).
String formatFushiHexRgb(Color color) {
  final int rgb = color.toARGB32() & 0x00FFFFFF;
  return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
}

/// Strictly parses `#RRGGBB` or `RRGGBB` (case-insensitive, trimmed).
/// Returns an opaque `Color(0xFFRRGGBB)`, or `null` for any invalid input.
Color? tryParseFushiHexRgb(String? raw) {
  if (raw == null) return null;
  final String trimmed = raw.trim();
  final RegExpMatch? match = _strictHexRgbPattern.firstMatch(trimmed);
  if (match == null) return null;
  final int rgb = int.parse(match.group(1)!, radix: 16);
  return Color(0xFF000000 | rgb);
}

/// High-contrast foreground icon/text color for a solid swatch background.
Color fushiContrastForeground(Color background) =>
    background.computeLuminance() > 0.5
    ? const Color(0xFF121212)
    : const Color(0xFFFFFFFF);

/// A single one-tap preset color option shown in [FushiColorPresetPicker].
@immutable
class FushiColorPresetOption {
  const FushiColorPresetOption({
    required this.id,
    required this.label,
    required this.color,
    this.key,
  });

  final String id;
  final String label;
  final Color color;
  final Key? key;
}

/// Builder for a custom live preview rendered above the HSV picker dialog.
typedef FushiColorPreviewBuilder =
    Widget Function(BuildContext context, Color draftColor);

/// Reusable one-tap preset color swatch row paired with a free HSV/Hex custom
/// color button (`Custom`).
///
/// Adapts across Material M3E, Cupertino / Liquid Glass (`isGlassDesign`), and
/// Pure Black dark OLED (`outlineVariant` borders on every swatch).
class FushiColorPresetPicker extends StatelessWidget {
  const FushiColorPresetPicker({
    super.key,
    required this.presets,
    required this.selectedPresetId,
    required this.activeColor,
    required this.onPresetSelected,
    required this.onCustomColorSelected,
    required this.dialogTitle,
    this.dialogPreviewBuilder,
    this.swatchSize = 36,
    this.spacing = 10,
    this.runSpacing = 10,
    this.customButtonKey,
    this.customLabel,
  });

  final List<FushiColorPresetOption> presets;

  /// The currently active preset ID, or `null` when a custom free color is active.
  final String? selectedPresetId;

  /// The currently resolved color (used to fill the active custom swatch and
  /// seed the HSV picker dialog — including when a dynamic `Theme accent` preset
  /// is currently selected).
  final Color activeColor;

  final ValueChanged<String> onPresetSelected;
  final ValueChanged<Color> onCustomColorSelected;
  final String dialogTitle;
  final FushiColorPreviewBuilder? dialogPreviewBuilder;
  final double swatchSize;
  final double spacing;
  final double runSpacing;
  final Key? customButtonKey;
  final String? customLabel;

  @override
  Widget build(BuildContext context) {
    final bool isCustomSelected = selectedPresetId == null;
    final String resolvedCustomLabel = customLabel ?? t.color_picker_custom;
    return Wrap(
      spacing: spacing,
      runSpacing: runSpacing,
      children: <Widget>[
        for (final FushiColorPresetOption preset in presets)
          _PresetDotButton(
            key: preset.key,
            color: preset.color,
            label: preset.label,
            size: swatchSize,
            selected: preset.id == selectedPresetId,
            onTap: () => onPresetSelected(preset.id),
          ),
        FushiCustomColorSwatch(
          key: customButtonKey,
          activeColor: activeColor,
          selected: isCustomSelected,
          size: swatchSize,
          label: isCustomSelected
              ? '$resolvedCustomLabel (${formatFushiHexRgb(activeColor)})'
              : resolvedCustomLabel,
          onTap: () async {
            final Color? picked = await showFushiColorPickerDialog(
              context,
              title: dialogTitle,
              initialColor: activeColor,
              previewBuilder: dialogPreviewBuilder,
            );
            if (picked == null || !context.mounted) return;
            onCustomColorSelected(picked);
          },
        ),
      ],
    );
  }
}

class _PresetDotButton extends StatelessWidget {
  const _PresetDotButton({
    super.key,
    required this.color,
    required this.label,
    required this.size,
    required this.selected,
    required this.onTap,
  });

  final Color color;
  final String label;
  final double size;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final Color ringColor = isGlassDesign(context)
        ? appleColorsOf(context).accent
        : cs.primary;
    final double outerSize = size + 6;
    final double innerSize = size - 2;
    return FushiPressScale(
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        child: FushiTooltip(
          message: label,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onTap,
              customBorder: const CircleBorder(),
              child: Container(
                width: outerSize,
                height: outerSize,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? ringColor : Colors.transparent,
                    width: 2.2,
                  ),
                ),
                child: FushiColorSwatch(
                  color: color,
                  size: innerSize,
                  shape: FushiColorSwatchShape.dot,
                  borderColor: cs.outlineVariant,
                  overlay: selected
                      ? FushiIcon(
                          FushiIcons.check,
                          size: (innerSize * 0.56).clamp(14.0, 20.0),
                          color: fushiContrastForeground(color),
                        )
                      : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Circular `Custom` trigger button shown alongside preset swatches.
///
/// - When inactive (a preset is selected): subtle spectrum ring + palette icon.
/// - When active (a custom color is selected): filled with [activeColor],
///   selection ring in theme accent, and high-contrast edit icon.
class FushiCustomColorSwatch extends StatelessWidget {
  const FushiCustomColorSwatch({
    super.key,
    required this.activeColor,
    required this.selected,
    required this.onTap,
    this.size = 36,
    this.label,
  });

  final Color activeColor;
  final bool selected;
  final VoidCallback onTap;
  final double size;
  final String? label;

  static const List<Color> _spectrumRing = <Color>[
    Color(0xFFFF5252),
    Color(0xFFFFB300),
    Color(0xFF4ADE80),
    Color(0xFF38BDF8),
    Color(0xFFC084FC),
    Color(0xFFFF4D9D),
    Color(0xFFFF5252),
  ];

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final bool glass = isGlassDesign(context);
    final Color ringColor = glass ? appleColorsOf(context).accent : cs.primary;
    final double outerSize = size + 6;
    final double innerSize = size - 2;
    final double iconSize = (innerSize * 0.54).clamp(14.0, 19.0);
    final String resolvedLabel = label ?? t.color_picker_custom;
    final Color opaqueActive = Color(
      0xFF000000 | (activeColor.toARGB32() & 0xFFFFFF),
    );

    final Widget visual = selected
        ? Container(
            width: outerSize,
            height: outerSize,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: ringColor, width: 2.2),
            ),
            child: FushiColorSwatch(
              color: opaqueActive,
              size: innerSize,
              shape: FushiColorSwatchShape.dot,
              borderColor: cs.outlineVariant,
              overlay: FushiIcon(
                FushiIcons.edit,
                size: iconSize,
                color: fushiContrastForeground(opaqueActive),
              ),
            ),
          )
        : Container(
            width: outerSize,
            height: outerSize,
            alignment: Alignment.center,
            padding: const EdgeInsets.all(2.2),
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: SweepGradient(colors: _spectrumRing),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: glass
                    ? appleColorsOf(context).secondaryFill
                    : cs.surfaceContainerHigh,
                border: Border.all(color: cs.outlineVariant, width: 0.8),
              ),
              child: Center(
                child: FushiIcon(
                  FushiIcons.appearance,
                  size: iconSize,
                  color: cs.onSurface,
                ),
              ),
            ),
          );

    return FushiPressScale(
      child: Semantics(
        button: true,
        selected: selected,
        label: resolvedLabel,
        child: FushiTooltip(
          message: resolvedCustomTooltip(resolvedLabel, selected, opaqueActive),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onTap,
              customBorder: const CircleBorder(),
              child: visual,
            ),
          ),
        ),
      ),
    );
  }

  static String resolvedCustomTooltip(
    String label,
    bool selected,
    Color activeColor,
  ) {
    if (!selected) return label;
    final String hex = formatFushiHexRgb(activeColor);
    return label.contains(hex) ? label : '$label ($hex)';
  }
}

/// Opens the adaptive free HSV + Hex color picker dialog.
///
/// Returns an opaque `Color(0xFFRRGGBB)` when the user confirms with `Done`,
/// or `null` when dismissed or cancelled.
Future<Color?> showFushiColorPickerDialog(
  BuildContext context, {
  required String title,
  required Color initialColor,
  FushiColorPreviewBuilder? previewBuilder,
}) {
  final Color opaqueInitial = Color(
    0xFF000000 | (initialColor.toARGB32() & 0xFFFFFF),
  );
  return showAppDialog<Color>(
    context: context,
    builder: (BuildContext dialogContext) => _FushiColorPickerDialog(
      title: title,
      initialColor: opaqueInitial,
      previewBuilder: previewBuilder,
    ),
  );
}

class _FushiColorPickerDialog extends StatefulWidget {
  const _FushiColorPickerDialog({
    required this.title,
    required this.initialColor,
    this.previewBuilder,
  });

  final String title;
  final Color initialColor;
  final FushiColorPreviewBuilder? previewBuilder;

  @override
  State<_FushiColorPickerDialog> createState() =>
      _FushiColorPickerDialogState();
}

class _FushiColorPickerDialogState extends State<_FushiColorPickerDialog> {
  late HSVColor _hsv = HSVColor.fromColor(widget.initialColor);
  late final TextEditingController _hexController = TextEditingController(
    text: formatFushiHexRgb(widget.initialColor),
  );
  late final FocusNode _hexFocusNode = FocusNode()
    ..addListener(_handleHexFocusChange);

  Color get _draft =>
      Color(0xFF000000 | (_hsv.toColor().toARGB32() & 0xFFFFFF));

  @override
  void dispose() {
    _hexFocusNode
      ..removeListener(_handleHexFocusChange)
      ..dispose();
    _hexController.dispose();
    super.dispose();
  }

  void _syncHexController(Color color) {
    final String formatted = formatFushiHexRgb(color);
    if (_hexController.text == formatted) return;
    _hexController.value = TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }

  void _handleHexFocusChange() {
    if (_hexFocusNode.hasFocus) return;
    if (tryParseFushiHexRgb(_hexController.text) == null) {
      _syncHexController(_draft);
    }
  }

  void _handleHsvChanged(HSVColor next) {
    final HSVColor opaque = next.withAlpha(1.0);
    if (opaque == _hsv) return;
    setState(() => _hsv = opaque);
    _syncHexController(_draft);
  }

  void _handleHexChanged(String raw) {
    final Color? parsed = tryParseFushiHexRgb(raw);
    if (parsed == null || parsed == _draft) return;
    setState(() => _hsv = HSVColor.fromColor(parsed));
  }

  Widget _buildHsvArea({required double width, required double height}) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return DecoratedBox(
      key: const ValueKey<String>('fushi-color-picker-hsv-area'),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: 0.7),
          width: 1,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(9),
        child: SizedBox(
          width: width,
          height: height,
          child: ColorPickerArea(
            _hsv,
            _handleHsvChanged,
            PaletteType.hsvWithHue,
          ),
        ),
      ),
    );
  }

  Widget _buildHueSlider({required double width, required double height}) {
    return SizedBox(
      key: const ValueKey<String>('fushi-color-picker-hue-slider'),
      width: width,
      height: height,
      child: ColorPickerSlider(
        TrackType.hue,
        _hsv,
        _handleHsvChanged,
        displayThumbColor: true,
      ),
    );
  }

  Widget _buildSwatchHexRow(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        FushiColorSwatch(
          key: const ValueKey<String>('fushi-color-picker-swatch'),
          color: _draft,
          size: 38,
          shape: FushiColorSwatchShape.dot,
          borderColor: cs.outlineVariant,
        ),
        const SizedBox(width: 10),
        Text(
          'Hex',
          style: theme.textTheme.labelLarge?.copyWith(
            color: cs.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: FushiTextField(
            key: const ValueKey<String>('fushi-color-picker-hex-input'),
            controller: _hexController,
            focusNode: _hexFocusNode,
            size: FushiInputSize.small,
            hintText: '#RRGGBB',
            showInputAssist: false,
            autocorrect: false,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
            inputFormatters: <TextInputFormatter>[
              UpperCaseTextFormatter(),
              FilteringTextInputFormatter.allow(RegExp(r'[#0-9A-Fa-f]')),
              LengthLimitingTextInputFormatter(7),
            ],
            onChanged: _handleHexChanged,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final Size screen = MediaQuery.sizeOf(context);
    final EdgeInsets viewPadding = MediaQuery.viewPaddingOf(context);
    final bool compact = FushiDialogColorPicker.compactHeight(context);
    final double usableLandscapeWidth =
        screen.width - viewPadding.horizontal - 88.0;
    final bool compactLandscape =
        screen.width > screen.height &&
        compact &&
        usableLandscapeWidth >= 420.0;
    final Widget preview =
        widget.previewBuilder?.call(context, _draft) ??
        _DefaultSplitColorPreview(color: _draft);

    const double hueSliderHeight = 40.0;
    const double sliderGap = 8.0;

    if (compactLandscape) {
      final double contentWidth = math.min(560.0, usableLandscapeWidth);
      const double columnGap = 16.0;
      final double leftWidth = ((contentWidth - columnGap) * 0.48)
          .floorToDouble();
      final double rightWidth = contentWidth - columnGap - leftWidth;
      final double usableHeight = math.max(
        240.0,
        screen.height - viewPadding.vertical,
      );
      final double hsvHeight =
          (usableHeight - 160.0 - hueSliderHeight - sliderGap).clamp(
            112.0,
            168.0,
          );
      final double maxPreviewHeight = math.max(
        96.0,
        hsvHeight + sliderGap + hueSliderHeight - 52.0,
      );

      return FushiAlertDialog(
        icon: null,
        title: Text(widget.title),
        titlePadding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
        contentPadding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
        actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
        constraints: BoxConstraints(
          minWidth: 280,
          maxWidth: math.min(
            640.0,
            math.max(320.0, screen.width - viewPadding.horizontal - 48.0),
          ),
        ),
        content: SizedBox(
          width: contentWidth,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              SizedBox(
                width: leftWidth,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    _buildHsvArea(width: leftWidth, height: hsvHeight),
                    const SizedBox(height: sliderGap),
                    _buildHueSlider(width: leftWidth, height: hueSliderHeight),
                  ],
                ),
              ),
              const SizedBox(width: columnGap),
              SizedBox(
                width: rightWidth,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: maxPreviewHeight),
                      child: preview,
                    ),
                    const SizedBox(height: 12),
                    _buildSwatchHexRow(context),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: <Widget>[
          FushiTextButton(
            key: const ValueKey<String>('fushi-color-picker-cancel'),
            onPressed: () => Navigator.of(context).pop(),
            child: Text(t.dialog_cancel),
          ),
          FushiFilledButton(
            key: const ValueKey<String>('fushi-color-picker-done'),
            onPressed: () => Navigator.of(context).pop(_draft),
            child: Text(t.dialog_done),
          ),
        ],
      );
    }

    final double portraitWidth = math.min(
      300.0,
      math.max(220.0, screen.width - viewPadding.horizontal - 128.0),
    );
    final double hsvHeight = (portraitWidth * 0.68).clamp(150.0, 204.0);

    return FushiAlertDialog(
      icon: compact ? null : const FushiIcon(FushiIcons.appearance),
      title: Text(widget.title),
      content: SizedBox(
        width: portraitWidth,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            preview,
            const SizedBox(height: 12),
            _buildHsvArea(width: portraitWidth, height: hsvHeight),
            const SizedBox(height: sliderGap),
            _buildHueSlider(width: portraitWidth, height: hueSliderHeight),
            const SizedBox(height: 10),
            _buildSwatchHexRow(context),
          ],
        ),
      ),
      actions: <Widget>[
        FushiTextButton(
          key: const ValueKey<String>('fushi-color-picker-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(t.dialog_cancel),
        ),
        FushiFilledButton(
          key: const ValueKey<String>('fushi-color-picker-done'),
          onPressed: () => Navigator.of(context).pop(_draft),
          child: Text(t.dialog_done),
        ),
      ],
    );
  }
}

class _DefaultSplitColorPreview extends StatelessWidget {
  const _DefaultSplitColorPreview({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return ClipRRect(
      key: const ValueKey<String>('fushi-color-picker-default-preview'),
      borderRadius: BorderRadius.circular(12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.7)),
        ),
        child: SizedBox(
          height: 56,
          child: Row(
            children: <Widget>[
              Expanded(
                child: _PreviewSideChip(
                  background: const Color(0xFFFAF8F3),
                  foreground: const Color(0xFF1F2937),
                  label: t.color_picker_preview_light,
                  color: color,
                ),
              ),
              Container(
                width: 1,
                color: cs.outlineVariant.withValues(alpha: 0.6),
              ),
              Expanded(
                child: _PreviewSideChip(
                  background: const Color(0xFF0A0A0D),
                  foreground: const Color(0xFFF3F4F6),
                  label: t.color_picker_preview_dark,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PreviewSideChip extends StatelessWidget {
  const _PreviewSideChip({
    required this.background,
    required this.foreground,
    required this.label,
    required this.color,
  });

  final Color background;
  final Color foreground;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: background,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: foreground.withValues(alpha: 0.25),
                    width: 1,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: foreground.withValues(alpha: 0.85),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

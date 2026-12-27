import 'package:material_ui/material_ui.dart';

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/touch_gestures/touch_gestures.dart';
import 'package:fushi/src/media/touch_gestures_ui/swipe_lookup_overlay_widgets.dart';
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_labels_shared.dart';
import 'package:fushi/src/utils/adaptive/adaptive_widgets.dart';
import 'package:fushi/src/utils/components/fushi_color_preset_picker.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_toggles.dart';

/// Complete default parameter map for a `swipeToLookup` gesture.
///
/// Video (`G4`) uses the 16 shared keys verbatim. Reader (`R4b`) passes
/// `includeReaderDefaults: true` to include its 4 additional keys.
Map<String, Object?> defaultSwipeLookupParams({
  bool includeReaderDefaults = false,
}) => <String, Object?>{
  TouchParamKeys.autoPauseOnStart: true,
  TouchParamKeys.startMode: SwipeLookupStartMode.directional.wire,
  TouchParamKeys.sensitivity: 1.0,
  TouchParamKeys.speedCurve: SwipeLookupSpeedCurve.balanced.wire,
  TouchParamKeys.invertDirection: false,
  TouchParamKeys.edgeNavigation: true,
  TouchParamKeys.edgeNavigationMode: SwipeLookupEdgeNavigationMode.peek.wire,
  TouchParamKeys.edgeResistanceDp: 56.0,
  TouchParamKeys.cancelThresholdDp: 56.0,
  TouchParamKeys.highlightStyle: SwipeLookupHighlightStyle.pill.wire,
  TouchParamKeys.highlightColor: SwipeLookupHighlightColor.amber.wire,
  TouchParamKeys.showPeekOffsetBadge: true,
  TouchParamKeys.showEdgeIndicator: true,
  TouchParamKeys.showCancelPill: true,
  TouchParamKeys.hapticOnWord: true,
  TouchParamKeys.hapticOnEdgeAndCancel: true,
  if (includeReaderDefaults) ...<String, Object?>{
    TouchParamKeys.offscreenSource:
        SwipeLookupOffscreenSource.smartByAudioState.wire,
    TouchParamKeys.autoScrollOnPeek: false,
    TouchParamKeys.floatingStripPosition:
        SwipeLookupFloatingStripPosition.upperThird.wire,
    TouchParamKeys.fallbackToVisibleSentence: true,
  },
};

/// Domain-specific wording injected into [buildSharedSwipeLookupParams] so
/// Video keeps subtitle/video labels and Reader uses sentence/audiobook labels.
@immutable
class SwipeLookupAdvancedCopy {
  const SwipeLookupAdvancedCopy({
    required this.edgeNavLabel,
    required this.edgeModePeekDesc,
    required this.edgeModeSeekLabel,
    required this.edgeModeSeekDesc,
  });

  factory SwipeLookupAdvancedCopy.video() => SwipeLookupAdvancedCopy(
    edgeNavLabel: t.video_touch_param_swipe_edge_nav,
    edgeModePeekDesc: t.video_touch_param_swipe_edge_mode_peek_desc,
    edgeModeSeekLabel: t.video_touch_param_swipe_edge_mode_seek,
    edgeModeSeekDesc: t.video_touch_param_swipe_edge_mode_seek_desc,
  );

  factory SwipeLookupAdvancedCopy.reader() => SwipeLookupAdvancedCopy(
    edgeNavLabel: t.reader_touch_param_swipe_edge_nav,
    edgeModePeekDesc: t.reader_touch_param_swipe_edge_mode_peek_desc,
    edgeModeSeekLabel: t.reader_touch_param_swipe_edge_mode_seek,
    edgeModeSeekDesc: t.reader_touch_param_swipe_edge_mode_seek_desc,
  );

  final String edgeNavLabel;
  final String edgeModePeekDesc;
  final String edgeModeSeekLabel;
  final String edgeModeSeekDesc;
}

/// Shared Swipe-to-Lookup contextual controls used identically by Video (`G4`)
/// and EPUB Reader (`R4b`).
///
/// Renders the live highlight preview, 4 highlight styles, free color picker
/// (`FushiColorPresetPicker`), physics/start/curve/auto-pause/invert controls,
/// `Peek` vs `Seek` edge navigation, all 3 optional visual indicators,
/// resistance/cancel thresholds, haptics, and optional domain-specific
/// [extraWidgets].
List<Widget> buildSharedSwipeLookupParams({
  required BuildContext context,
  required ColorScheme cs,
  required Map<String, Object?> params,
  required void Function(String key, Object? value) updateParam,
  SwipeLookupAdvancedCopy? copy,
  List<Widget> extraWidgets = const <Widget>[],
}) {
  final SwipeLookupAdvancedCopy resolvedCopy =
      copy ?? SwipeLookupAdvancedCopy.video();
  final TextStyle? sectionLabel = Theme.of(
    context,
  ).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant);
  final SwipeLookupSettings settings = SwipeLookupSettings.fromParams(params);
  final Object? colorRaw = params[TouchParamKeys.highlightColor];
  final SwipeLookupHighlightColorSpec colorSpec =
      SwipeLookupHighlightColorSpec.fromWire(
        colorRaw is String ? colorRaw : null,
      );

  final Color resolvedColor = resolveSwipeLookupHighlightColor(
    colorSpec.preset ?? SwipeLookupHighlightColor.amber,
    cs,
    customColorArgb: colorSpec.customArgb,
  );
  final String colorLabel = colorSpec.isCustom
      ? '${t.video_touch_param_swipe_highlight_color} · ${t.color_picker_custom} (${colorSpec.wire})'
      : t.video_touch_param_swipe_highlight_color;

  return <Widget>[
    const SizedBox(height: 14),
    SwipeLookupHighlightPreview(
      style: settings.highlightStyle,
      color: resolvedColor,
    ),
    const SizedBox(height: 14),
    Text(t.video_touch_param_swipe_highlight_style, style: sectionLabel),
    const SizedBox(height: 6),
    adaptiveSegmentedButton<SwipeLookupHighlightStyle>(
      context: context,
      segments: <ButtonSegment<SwipeLookupHighlightStyle>>[
        for (final SwipeLookupHighlightStyle s
            in SwipeLookupHighlightStyle.values)
          ButtonSegment<SwipeLookupHighlightStyle>(
            value: s,
            label: Text(swipeLookupHighlightStyleLabel(s)),
          ),
      ],
      selected: <SwipeLookupHighlightStyle>{settings.highlightStyle},
      onSelectionChanged: (Set<SwipeLookupHighlightStyle> s) {
        if (s.isNotEmpty) {
          updateParam(TouchParamKeys.highlightStyle, s.first.wire);
        }
      },
    ),
    const SizedBox(height: 12),
    Text(colorLabel, style: sectionLabel),
    const SizedBox(height: 8),
    FushiColorPresetPicker(
      presets: <FushiColorPresetOption>[
        for (final SwipeLookupHighlightColor c
            in SwipeLookupHighlightColor.values)
          FushiColorPresetOption(
            key: ValueKey<String>('touch-swipe-color-${c.wire}'),
            id: c.wire,
            label: swipeLookupHighlightColorLabel(c),
            color: resolveSwipeLookupHighlightColor(c, cs),
          ),
      ],
      selectedPresetId: colorSpec.preset?.wire,
      activeColor: resolvedColor,
      customButtonKey: const ValueKey<String>('touch-swipe-color-custom'),
      dialogTitle: t.video_touch_param_swipe_highlight_color,
      dialogPreviewBuilder: (BuildContext _, Color draftColor) =>
          SwipeLookupHighlightPreview(
            style: settings.highlightStyle,
            color: draftColor,
          ),
      swatchSize: 36,
      spacing: 10,
      runSpacing: 8,
      onPresetSelected: (String id) =>
          updateParam(TouchParamKeys.highlightColor, id),
      onCustomColorSelected: (Color color) =>
          updateParam(TouchParamKeys.highlightColor, formatFushiHexRgb(color)),
    ),
    const SizedBox(height: 14),
    Row(
      children: <Widget>[
        Expanded(
          child: Text(
            t.video_touch_param_swipe_auto_pause,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
        FushiSwitch(
          key: const ValueKey<String>('touch-swipe-auto-pause'),
          value: settings.autoPauseOnStart,
          onChanged: (bool v) =>
              updateParam(TouchParamKeys.autoPauseOnStart, v),
        ),
      ],
    ),
    const SizedBox(height: 12),
    Text(t.video_touch_param_swipe_start_mode, style: sectionLabel),
    const SizedBox(height: 6),
    adaptiveSegmentedButton<SwipeLookupStartMode>(
      context: context,
      segments: <ButtonSegment<SwipeLookupStartMode>>[
        for (final SwipeLookupStartMode m in SwipeLookupStartMode.values)
          ButtonSegment<SwipeLookupStartMode>(
            value: m,
            label: Text(swipeLookupStartModeLabel(m)),
          ),
      ],
      selected: <SwipeLookupStartMode>{settings.startMode},
      onSelectionChanged: (Set<SwipeLookupStartMode> s) {
        if (s.isNotEmpty) {
          updateParam(TouchParamKeys.startMode, s.first.wire);
        }
      },
    ),
    const SizedBox(height: 12),
    Row(
      children: <Widget>[
        Expanded(
          child: Text(
            t.video_touch_param_scrub_sensitivity,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: sectionLabel,
          ),
        ),
        const SizedBox(width: 8),
        Text('${settings.sensitivity.toStringAsFixed(1)}x'),
      ],
    ),
    FushiSlider(
      key: const ValueKey<String>('touch-swipe-sensitivity'),
      min: 0.5,
      max: 2.0,
      divisions: 15,
      value: settings.sensitivity.clamp(0.5, 2.0),
      onChanged: (double v) =>
          updateParam(TouchParamKeys.sensitivity, (v * 10).round() / 10),
    ),
    const SizedBox(height: 6),
    Text(t.video_touch_param_swipe_speed_curve, style: sectionLabel),
    const SizedBox(height: 6),
    adaptiveSegmentedButton<SwipeLookupSpeedCurve>(
      context: context,
      segments: <ButtonSegment<SwipeLookupSpeedCurve>>[
        for (final SwipeLookupSpeedCurve curve in SwipeLookupSpeedCurve.values)
          ButtonSegment<SwipeLookupSpeedCurve>(
            value: curve,
            label: Text(swipeLookupSpeedCurveLabel(curve)),
          ),
      ],
      selected: <SwipeLookupSpeedCurve>{settings.speedCurve},
      onSelectionChanged: (Set<SwipeLookupSpeedCurve> s) {
        if (s.isNotEmpty) {
          updateParam(TouchParamKeys.speedCurve, s.first.wire);
        }
      },
    ),
    const SizedBox(height: 8),
    Row(
      children: <Widget>[
        Expanded(
          child: Text(
            t.video_touch_param_invert_direction,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
        FushiSwitch(
          key: const ValueKey<String>('touch-swipe-invert'),
          value: settings.invertDirection,
          onChanged: (bool v) => updateParam(TouchParamKeys.invertDirection, v),
        ),
      ],
    ),
    const SizedBox(height: 8),
    Row(
      children: <Widget>[
        Expanded(
          child: Text(
            resolvedCopy.edgeNavLabel,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
        FushiSwitch(
          key: const ValueKey<String>('touch-swipe-edge-nav'),
          value: settings.edgeNavigation,
          onChanged: (bool v) => updateParam(TouchParamKeys.edgeNavigation, v),
        ),
      ],
    ),
    if (settings.edgeNavigation) ...<Widget>[
      const SizedBox(height: 10),
      Text(t.video_touch_param_swipe_edge_mode, style: sectionLabel),
      const SizedBox(height: 6),
      KeyedSubtree(
        key: const ValueKey<String>('touch-swipe-edge-mode'),
        child: adaptiveSegmentedButton<SwipeLookupEdgeNavigationMode>(
          context: context,
          segments: <ButtonSegment<SwipeLookupEdgeNavigationMode>>[
            for (final SwipeLookupEdgeNavigationMode mode
                in SwipeLookupEdgeNavigationMode.values)
              ButtonSegment<SwipeLookupEdgeNavigationMode>(
                value: mode,
                label: Text(
                  swipeLookupEdgeNavigationModeLabel(
                    mode,
                    seekLabel: resolvedCopy.edgeModeSeekLabel,
                  ),
                ),
              ),
          ],
          selected: <SwipeLookupEdgeNavigationMode>{
            settings.edgeNavigationMode,
          },
          onSelectionChanged: (Set<SwipeLookupEdgeNavigationMode> s) {
            if (s.isNotEmpty) {
              updateParam(TouchParamKeys.edgeNavigationMode, s.first.wire);
            }
          },
        ),
      ),
      const SizedBox(height: 4),
      Text(
        settings.edgeNavigationMode == SwipeLookupEdgeNavigationMode.peek
            ? resolvedCopy.edgeModePeekDesc
            : resolvedCopy.edgeModeSeekDesc,
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
      ),
      if (settings.edgeNavigationMode ==
          SwipeLookupEdgeNavigationMode.peek) ...<Widget>[
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                t.video_touch_param_swipe_show_peek_badge,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
            FushiSwitch(
              key: const ValueKey<String>('touch-swipe-show-peek-badge'),
              value: settings.showPeekOffsetBadge,
              onChanged: (bool v) =>
                  updateParam(TouchParamKeys.showPeekOffsetBadge, v),
            ),
          ],
        ),
      ],
      const SizedBox(height: 4),
      Row(
        children: <Widget>[
          Expanded(
            child: Text(
              t.video_touch_param_swipe_show_edge_indicator,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
          FushiSwitch(
            key: const ValueKey<String>('touch-swipe-show-edge-indicator'),
            value: settings.showEdgeIndicator,
            onChanged: (bool v) =>
                updateParam(TouchParamKeys.showEdgeIndicator, v),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Row(
        children: <Widget>[
          Expanded(
            child: Text(
              t.video_touch_param_swipe_edge_resistance,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: sectionLabel,
            ),
          ),
          const SizedBox(width: 8),
          Text('${settings.edgeResistanceDp.round()} dp'),
        ],
      ),
      FushiSlider(
        key: const ValueKey<String>('touch-swipe-edge-resistance'),
        min: 24,
        max: 120,
        divisions: 24,
        value: settings.edgeResistanceDp.clamp(24, 120),
        onChanged: (double v) =>
            updateParam(TouchParamKeys.edgeResistanceDp, v.roundToDouble()),
      ),
    ],
    const SizedBox(height: 8),
    Row(
      children: <Widget>[
        Expanded(
          child: Text(
            t.video_touch_param_swipe_cancel_threshold,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: sectionLabel,
          ),
        ),
        const SizedBox(width: 8),
        Text('${settings.cancelThresholdDp.round()} dp'),
      ],
    ),
    FushiSlider(
      key: const ValueKey<String>('touch-swipe-cancel-threshold'),
      min: 36,
      max: 100,
      divisions: 16,
      value: settings.cancelThresholdDp.clamp(36, 100),
      onChanged: (double v) =>
          updateParam(TouchParamKeys.cancelThresholdDp, v.roundToDouble()),
    ),
    const SizedBox(height: 4),
    Row(
      children: <Widget>[
        Expanded(
          child: Text(
            t.video_touch_param_swipe_show_cancel_pill,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
        FushiSwitch(
          key: const ValueKey<String>('touch-swipe-show-cancel-pill'),
          value: settings.showCancelPill,
          onChanged: (bool v) => updateParam(TouchParamKeys.showCancelPill, v),
        ),
      ],
    ),
    const SizedBox(height: 8),
    Row(
      children: <Widget>[
        Expanded(
          child: Text(
            t.video_touch_param_swipe_haptic_word,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
        FushiSwitch(
          key: const ValueKey<String>('touch-swipe-haptic-word'),
          value: settings.hapticOnWord,
          onChanged: (bool v) => updateParam(TouchParamKeys.hapticOnWord, v),
        ),
      ],
    ),
    const SizedBox(height: 4),
    Row(
      children: <Widget>[
        Expanded(
          child: Text(
            t.video_touch_param_swipe_haptic_edge,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
        FushiSwitch(
          key: const ValueKey<String>('touch-swipe-haptic-edge'),
          value: settings.hapticOnEdgeAndCancel,
          onChanged: (bool v) =>
              updateParam(TouchParamKeys.hapticOnEdgeAndCancel, v),
        ),
      ],
    ),
    ...extraWidgets,
  ];
}

/// Live preview box showing how a swipe-to-lookup highlight style/color renders
/// around a word with descenders (`g`, `p`) so clipping regressions are visible.
///
/// Design-system neutral content layer shared between Video (`G4`) and EPUB
/// Reader (`R4b`).
class SwipeLookupHighlightPreview extends StatelessWidget {
  const SwipeLookupHighlightPreview({
    super.key,
    required this.style,
    required this.color,
  });

  final SwipeLookupHighlightStyle style;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final bool isTextColor = style == SwipeLookupHighlightStyle.textColor;
    const TextStyle baseTextStyle = TextStyle(
      color: Color(0xFFFFFFFF),
      fontSize: 18,
      height: 1.35,
      fontWeight: FontWeight.w500,
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 60),
      child: DecoratedBox(
        key: const ValueKey<String>('touch-swipe-highlight-preview'),
        decoration: BoxDecoration(
          color: const Color(0xFF181A20),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.center,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const Text("Don't ", style: baseTextStyle),
                  CustomPaint(
                    painter: _SwipePreviewWordPainter(
                      style: style,
                      color: color,
                      layer: SwipeLookupPaintLayer.backdrop,
                    ),
                    foregroundPainter: _SwipePreviewWordPainter(
                      style: style,
                      color: color,
                      layer: SwipeLookupPaintLayer.foreground,
                    ),
                    child: Text(
                      'stop',
                      style: baseTextStyle.copyWith(
                        color: isTextColor ? color : const Color(0xFFFFFFFF),
                        fontWeight: isTextColor
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                  const Text(' learning', style: baseTextStyle),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SwipePreviewWordPainter extends CustomPainter {
  const _SwipePreviewWordPainter({
    required this.style,
    required this.color,
    required this.layer,
  });

  final SwipeLookupHighlightStyle style;
  final Color color;
  final SwipeLookupPaintLayer layer;

  @override
  void paint(Canvas canvas, Size size) {
    paintSwipeLookupWordRects(
      canvas: canvas,
      lineRects: <Rect>[Offset.zero & size],
      style: style,
      color: color,
      layer: layer,
    );
  }

  @override
  bool shouldRepaint(_SwipePreviewWordPainter oldDelegate) =>
      oldDelegate.style != style ||
      oldDelegate.color != color ||
      oldDelegate.layer != layer;
}

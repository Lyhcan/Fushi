import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/floating_ball/floating_ball_config.dart'
    show FloatingBallScope;
import 'package:fushi/src/floating_ball/floating_ball_scene.dart'
    show FloatingBallScene;
import 'package:fushi/src/reader/reader_desktop_chrome.dart'
    show ReaderHeaderAction;
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_area_editor.dart';
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_labels_shared.dart'
    show touchPlatformFromTarget;
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_manager.dart';
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_ui_types.dart';
import 'package:fushi/src/reader/reader_touch_gesture_surface.dart'
    show ReaderTrackpadVisualsPainter;
import 'package:fushi/src/reader/touch_gestures/reader_touch_gestures.dart';
import 'package:fushi/src/reader/touch_gestures_ui/reader_touch_gesture_area_editor.dart';
import 'package:fushi/src/reader/touch_gestures_ui/reader_touch_gesture_delegate.dart';
import 'package:fushi/src/utils/adaptive/adaptive_platform.dart';
import 'package:fushi/src/utils/adaptive/adaptive_widgets.dart';
import 'package:fushi/src/utils/components/fushi_inline_notice.dart';
import 'package:fushi/src/utils/components/glass/fushi_apple_palette.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_overlays.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_toggles.dart';
import 'package:fushi/src/utils/components/glass/fushi_icon.dart';
import 'package:fushi/src/utils/components/fushi_color_preset_picker.dart';
import 'package:fushi/src/utils/fushi_icons.dart';

/// EPUB Reader wrapper around the shared [TouchGestureManager] adding the
/// collapsible **Trackpad & visual aim** section.
class ReaderTouchGestureManager extends StatefulWidget {
  const ReaderTouchGestureManager({
    super.key,
    required this.configListenable,
    required this.onConfigChanged,
    this.guideGeometry = const ReaderAreaGuideGeometry(),
    this.hideToolbarsEnabled = false,
    this.defaultMarkerColor,
    this.paperBackgroundColor,
    this.initialOrientation,
    this.platform,
    this.onOpenAreaEditor,
  });

  final ValueListenable<ReaderTouchGestureConfig> configListenable;
  final FutureOr<void> Function(ReaderTouchGestureConfig next) onConfigChanged;
  final ReaderAreaGuideGeometry guideGeometry;
  final bool hideToolbarsEnabled;
  final Color? defaultMarkerColor;
  final Color? paperBackgroundColor;
  final TouchOrientation? initialOrientation;
  final TouchPlatform? platform;
  final Future<ReaderTouchAreaEditorResult?> Function(
    ReaderTouchAreaEditorRequest request,
  )?
  onOpenAreaEditor;

  @override
  State<ReaderTouchGestureManager> createState() =>
      _ReaderTouchGestureManagerState();
}

class _ReaderTouchGestureManagerState extends State<ReaderTouchGestureManager> {
  late final ValueNotifier<TouchGestureConfigCore<ReaderTouchAction>> _core =
      ValueNotifier<TouchGestureConfigCore<ReaderTouchAction>>(
        widget.configListenable.value.core,
      );
  bool _trackpadExpanded = false;

  @override
  void initState() {
    super.initState();
    widget.configListenable.addListener(_syncFromConfig);
  }

  @override
  void didUpdateWidget(ReaderTouchGestureManager oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.configListenable, widget.configListenable)) {
      oldWidget.configListenable.removeListener(_syncFromConfig);
      widget.configListenable.addListener(_syncFromConfig);
      _syncFromConfig();
    }
  }

  @override
  void dispose() {
    widget.configListenable.removeListener(_syncFromConfig);
    _core.dispose();
    super.dispose();
  }

  void _syncFromConfig() {
    final TouchGestureConfigCore<ReaderTouchAction> next =
        widget.configListenable.value.core;
    if (_core.value != next) _core.value = next;
  }

  FutureOr<void> _onCoreChanged(
    TouchGestureConfigCore<ReaderTouchAction> next,
  ) => widget.onConfigChanged(ReaderTouchGestureConfig.fromCore(next));

  List<Widget> _buildTrackpadSection(
    BuildContext context,
    TouchGestureConfigCore<ReaderTouchAction> core,
    TouchOrientation orientation,
    void Function(TouchGestureConfigCore<ReaderTouchAction> next) commit,
  ) {
    final ReaderTouchGestureConfig config = ReaderTouchGestureConfig.fromCore(
      core,
    );
    return <Widget>[
      _ReaderTrackpadVisualAimCard(
        expanded: _trackpadExpanded,
        onToggleExpanded: () =>
            setState(() => _trackpadExpanded = !_trackpadExpanded),
        config: config,
        orientation: orientation,
        guideGeometry: widget.guideGeometry,
        platform:
            widget.platform ??
            touchPlatformFromTarget(Theme.of(context).platform),
        defaultMarkerColor: widget.defaultMarkerColor,
        paperBackgroundColor: widget.paperBackgroundColor,
        onConfigChanged: (ReaderTouchGestureConfig next) => commit(next.core),
      ),
    ];
  }

  List<Widget> _buildEngineExtras(
    BuildContext context,
    TouchGestureConfigCore<ReaderTouchAction> core,
    void Function(TouchGestureConfigCore<ReaderTouchAction> next) commit,
  ) {
    final ReaderTouchGestureConfig config = ReaderTouchGestureConfig.fromCore(
      core,
    );
    return <Widget>[
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    t.reader_touch_setting_avoid_system_edges,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  Text(
                    t.reader_touch_setting_avoid_system_edges_hint,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            FushiSwitch(
              key: const ValueKey<String>(
                'reader-touch-avoid-system-edges-switch',
              ),
              value: config.avoidSystemEdges,
              onChanged: (bool v) =>
                  commit(config.withAvoidSystemEdges(v).core),
            ),
          ],
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final ReaderTouchUiDelegate delegate = ReaderTouchUiDelegate(
      hideToolbarsEnabled: widget.hideToolbarsEnabled,
      guideGeometry: widget.guideGeometry,
      extraSectionsBuilder: _buildTrackpadSection,
    );
    return TouchGestureManager<ReaderTouchAction>(
      coreListenable: _core,
      onCoreChanged: _onCoreChanged,
      delegate: delegate,
      initialOrientation: widget.initialOrientation,
      platform: widget.platform,
      engineExtraBuilder: _buildEngineExtras,
      onOpenAreaEditor: (TouchAreaEditorRequest<ReaderTouchAction> req) {
        final ReaderTouchAreaEditorRequest readerReq =
            ReaderTouchAreaEditorRequest(
              config: ReaderTouchGestureConfig.fromCore(req.core),
              profileId: req.profileId,
              orientation: req.orientation,
              gesture: req.gesture,
              scope: req.scope,
              platform: req.platform,
              guideGeometry: widget.guideGeometry,
              isNewDraft: req.isNewDraft,
            );
        if (widget.onOpenAreaEditor != null) {
          return widget.onOpenAreaEditor!(readerReq);
        }
        return Navigator.of(context).push<ReaderTouchAreaEditorResult>(
          MaterialPageRoute<ReaderTouchAreaEditorResult>(
            fullscreenDialog: true,
            builder: (BuildContext routeCtx) {
              final ReaderTouchGestureConfig cfg = readerReq.config;
              final ReaderTouchAreaGuidePainter guidePainter =
                  ReaderTouchAreaGuidePainter(
                    config: cfg,
                    orientation: readerReq.orientation,
                    platform: readerReq.platform,
                    geometry: readerReq.guideGeometry,
                    liveOverlay: false,
                  );
              final TouchAreaCoordinateTransform transform =
                  buildReaderTrackpadCoordinateTransform(
                    config: cfg,
                    orientation: readerReq.orientation,
                    platform: readerReq.platform,
                    geometry: readerReq.guideGeometry,
                    liveOverlay: false,
                  );
              return FloatingBallScene(
                scope: FloatingBallScope.reader,
                actions: const <String, ReaderHeaderAction>{},
                hideBall: true,
                child: TouchGestureAreaEditor<ReaderTouchAction>(
                  core: req.core,
                  delegate: ReaderTouchUiDelegate(
                    hideToolbarsEnabled: widget.hideToolbarsEnabled,
                    guideGeometry: readerReq.guideGeometry,
                    orientation: readerReq.orientation,
                    platform: readerReq.platform,
                    liveOverlay: false,
                  ),
                  profileId: readerReq.profileId,
                  orientation: readerReq.orientation,
                  gesture: readerReq.gesture,
                  scope: readerReq.scope,
                  platform: readerReq.platform,
                  liveOverlay: false,
                  guidePainter: guidePainter.paint,
                  coordinateTransform: transform,
                  onCancel: () => Navigator.of(routeCtx).maybePop(),
                  onSave: (TouchAreaEditorResult res) =>
                      Navigator.of(routeCtx).pop(res),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class _ReaderTrackpadVisualAimCard extends StatelessWidget {
  const _ReaderTrackpadVisualAimCard({
    required this.expanded,
    required this.onToggleExpanded,
    required this.config,
    required this.orientation,
    required this.guideGeometry,
    required this.platform,
    required this.onConfigChanged,
    this.defaultMarkerColor,
    this.paperBackgroundColor,
  });

  final bool expanded;
  final VoidCallback onToggleExpanded;
  final ReaderTouchGestureConfig config;
  final TouchOrientation orientation;
  final ReaderAreaGuideGeometry guideGeometry;
  final TouchPlatform platform;
  final ValueChanged<ReaderTouchGestureConfig> onConfigChanged;
  final Color? defaultMarkerColor;
  final Color? paperBackgroundColor;

  void _updateTrackpad(ReaderTrackpadSettings next) {
    onConfigChanged(config.withTrackpadSettings(next));
  }

  @override
  Widget build(BuildContext context) {
    final bool glass = isGlassDesign(context);
    final ColorScheme cs = Theme.of(context).colorScheme;
    final FushiAppleColors? apple = glass ? appleColorsOf(context) : null;
    final ReaderTrackpadSettings ts = config.trackpadSettings;
    final TouchGestureGlobalSettings gs = config.settings;

    final bool effectiveOverlay =
        ts.mode == ReaderTrackpadMode.overlay ||
        (orientation == TouchOrientation.landscape &&
            ts.landscapeBehavior ==
                ReaderTrackpadLandscapeBehavior.overlayInLandscape);
    final bool showOverlayAlwaysNotice =
        effectiveOverlay &&
        ts.markerVisibility == ReaderTrackpadMarkerVisibility.alwaysSubtle;

    final TextStyle? groupLabelStyle = Theme.of(context).textTheme.labelMedium
        ?.copyWith(
          color: glass ? apple!.secondaryLabel : cs.onSurfaceVariant,
          fontWeight: FontWeight.w700,
        );
    final TextStyle? fieldLabelStyle = Theme.of(context).textTheme.bodyMedium;

    final Color fallbackThemeColor = defaultMarkerColor ?? cs.onSurface;
    final List<FushiColorPresetOption> colorPresets = <FushiColorPresetOption>[
      FushiColorPresetOption(
        id: 'theme',
        label: t.reader_trackpad_color_theme,
        color: fallbackThemeColor,
        key: const ValueKey<String>('reader-trackpad-color-preset-theme'),
      ),
      FushiColorPresetOption(
        id: '#F59E0B',
        label: t.video_touch_param_swipe_color_amber,
        color: const Color(0xFFF59E0B),
        key: const ValueKey<String>('reader-trackpad-color-preset-amber'),
      ),
      FushiColorPresetOption(
        id: '#06B6D4',
        label: t.video_touch_param_swipe_color_cyan,
        color: const Color(0xFF06B6D4),
        key: const ValueKey<String>('reader-trackpad-color-preset-cyan'),
      ),
      FushiColorPresetOption(
        id: '#10B981',
        label: t.reader_trackpad_color_emerald,
        color: const Color(0xFF10B981),
        key: const ValueKey<String>('reader-trackpad-color-preset-emerald'),
      ),
      FushiColorPresetOption(
        id: '#F43F5E',
        label: t.reader_trackpad_color_rose,
        color: const Color(0xFFF43F5E),
        key: const ValueKey<String>('reader-trackpad-color-preset-rose'),
      ),
      FushiColorPresetOption(
        id: '#A855F7',
        label: t.reader_trackpad_color_violet,
        color: const Color(0xFFA855F7),
        key: const ValueKey<String>('reader-trackpad-color-preset-violet'),
      ),
    ];

    final String? normalizedHex = ts.markerColorHex;
    final String? selectedPresetId = normalizedHex == null
        ? 'theme'
        : colorPresets.any(
            (FushiColorPresetOption opt) => opt.id == normalizedHex,
          )
        ? normalizedHex
        : null;
    final Color activeMarkerColor =
        tryParseFushiHexRgb(normalizedHex) ?? fallbackThemeColor;

    return DecoratedBox(
      key: const ValueKey<String>('reader-trackpad-section'),
      decoration: BoxDecoration(
        color: glass ? apple!.secondaryGroupedBackground : cs.surfaceContainer,
        borderRadius: BorderRadius.circular(glass ? 12 : 16),
        border: Border.all(
          color: glass
              ? apple!.separator.withValues(alpha: 0.35)
              : cs.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          InkWell(
            key: const ValueKey<String>('reader-trackpad-section-toggle'),
            borderRadius: BorderRadius.circular(glass ? 12 : 16),
            onTap: onToggleExpanded,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: <Widget>[
                  const FushiIcon(FushiIcons.touch, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      t.reader_trackpad_section_title,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  FushiIcon(
                    expanded ? FushiIcons.expandLess : FushiIcons.expandMore,
                    size: 20,
                  ),
                ],
              ),
            ),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 2, 14, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  // ── Live mini-preview ─────────────────────────────────────
                  ReaderTrackpadLiveMiniPreview(
                    config: config,
                    orientation: orientation,
                    platform: platform,
                    guideGeometry: guideGeometry,
                    defaultMarkerColor: activeMarkerColor,
                    paperBackgroundColor: paperBackgroundColor,
                  ),
                  const SizedBox(height: 14),

                  // ── Position & size ───────────────────────────────────────
                  Text(
                    t.reader_trackpad_group_position,
                    style: groupLabelStyle,
                  ),
                  const SizedBox(height: 8),
                  Text(t.reader_trackpad_mode_label, style: fieldLabelStyle),
                  const SizedBox(height: 6),
                  KeyedSubtree(
                    key: const ValueKey<String>(
                      'reader-trackpad-mode-segmented',
                    ),
                    child: adaptiveSegmentedButton<ReaderTrackpadMode>(
                      context: context,
                      segments: <ButtonSegment<ReaderTrackpadMode>>[
                        ButtonSegment<ReaderTrackpadMode>(
                          value: ReaderTrackpadMode.reservedSpace,
                          label: Text(t.reader_trackpad_mode_reserved),
                        ),
                        ButtonSegment<ReaderTrackpadMode>(
                          value: ReaderTrackpadMode.overlay,
                          label: Text(t.reader_trackpad_mode_overlay),
                        ),
                      ],
                      selected: <ReaderTrackpadMode>{ts.mode},
                      onSelectionChanged: (Set<ReaderTrackpadMode> next) {
                        if (next.isEmpty) return;
                        _updateTrackpad(ts.copyWith(mode: next.first));
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Text(
                        t.reader_trackpad_portrait_height,
                        style: fieldLabelStyle,
                      ),
                      Text('${ts.heightDp} dp'),
                    ],
                  ),
                  FushiSlider(
                    key: const ValueKey<String>(
                      'reader-trackpad-height-slider',
                    ),
                    min: ReaderTrackpadSettings.minHeightDp.toDouble(),
                    max: ReaderTrackpadSettings.maxHeightDp.toDouble(),
                    divisions:
                        ReaderTrackpadSettings.maxHeightDp -
                        ReaderTrackpadSettings.minHeightDp,
                    value: ts.heightDp.toDouble().clamp(
                      ReaderTrackpadSettings.minHeightDp.toDouble(),
                      ReaderTrackpadSettings.maxHeightDp.toDouble(),
                    ),
                    onChanged: (double v) =>
                        _updateTrackpad(ts.copyWith(heightDp: v.round())),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Text(
                        t.reader_trackpad_landscape_height,
                        style: fieldLabelStyle,
                      ),
                      Text('${ts.landscapeHeightDp} dp'),
                    ],
                  ),
                  FushiSlider(
                    key: const ValueKey<String>(
                      'reader-trackpad-landscape-height-slider',
                    ),
                    min: ReaderTrackpadSettings.minLandscapeHeightDp.toDouble(),
                    max: ReaderTrackpadSettings.maxLandscapeHeightDp.toDouble(),
                    divisions:
                        ReaderTrackpadSettings.maxLandscapeHeightDp -
                        ReaderTrackpadSettings.minLandscapeHeightDp,
                    value: ts.landscapeHeightDp.toDouble().clamp(
                      ReaderTrackpadSettings.minLandscapeHeightDp.toDouble(),
                      ReaderTrackpadSettings.maxLandscapeHeightDp.toDouble(),
                    ),
                    onChanged: (double v) => _updateTrackpad(
                      ts.copyWith(landscapeHeightDp: v.round()),
                    ),
                  ),
                  if (ts.mode == ReaderTrackpadMode.reservedSpace) ...<Widget>[
                    const SizedBox(height: 8),
                    Text(
                      t.reader_trackpad_landscape_behavior,
                      style: fieldLabelStyle,
                    ),
                    const SizedBox(height: 6),
                    KeyedSubtree(
                      key: const ValueKey<String>(
                        'reader-trackpad-landscape-segmented',
                      ),
                      child:
                          adaptiveSegmentedButton<
                            ReaderTrackpadLandscapeBehavior
                          >(
                            context: context,
                            segments:
                                <
                                  ButtonSegment<ReaderTrackpadLandscapeBehavior>
                                >[
                                  ButtonSegment<
                                    ReaderTrackpadLandscapeBehavior
                                  >(
                                    value: ReaderTrackpadLandscapeBehavior
                                        .compactReserved,
                                    label: Text(
                                      t.reader_trackpad_landscape_compact_reserved,
                                    ),
                                  ),
                                  ButtonSegment<
                                    ReaderTrackpadLandscapeBehavior
                                  >(
                                    value: ReaderTrackpadLandscapeBehavior
                                        .overlayInLandscape,
                                    label: Text(
                                      t.reader_trackpad_landscape_overlay,
                                    ),
                                  ),
                                ],
                            selected: <ReaderTrackpadLandscapeBehavior>{
                              ts.landscapeBehavior,
                            },
                            onSelectionChanged:
                                (Set<ReaderTrackpadLandscapeBehavior> next) {
                                  if (next.isEmpty) return;
                                  _updateTrackpad(
                                    ts.copyWith(landscapeBehavior: next.first),
                                  );
                                },
                          ),
                    ),
                  ],

                  const SizedBox(height: 16),
                  Divider(
                    height: 1,
                    color: glass
                        ? apple!.separator.withValues(alpha: 0.35)
                        : cs.outlineVariant.withValues(alpha: 0.45),
                  ),
                  const SizedBox(height: 14),

                  // ── Ghost markers ─────────────────────────────────────────
                  Text(t.reader_trackpad_group_markers, style: groupLabelStyle),
                  const SizedBox(height: 8),
                  Text(
                    t.reader_trackpad_marker_visibility,
                    style: fieldLabelStyle,
                  ),
                  const SizedBox(height: 6),
                  KeyedSubtree(
                    key: const ValueKey<String>(
                      'reader-trackpad-marker-visibility-segmented',
                    ),
                    child:
                        adaptiveSegmentedButton<ReaderTrackpadMarkerVisibility>(
                          context: context,
                          segments:
                              <ButtonSegment<ReaderTrackpadMarkerVisibility>>[
                                ButtonSegment<ReaderTrackpadMarkerVisibility>(
                                  value: ReaderTrackpadMarkerVisibility.off,
                                  label: Text(t.reader_trackpad_marker_vis_off),
                                ),
                                ButtonSegment<ReaderTrackpadMarkerVisibility>(
                                  value: ReaderTrackpadMarkerVisibility
                                      .onOpenAndBars,
                                  label: Text(
                                    t.reader_trackpad_marker_vis_on_open,
                                  ),
                                ),
                                ButtonSegment<ReaderTrackpadMarkerVisibility>(
                                  value: ReaderTrackpadMarkerVisibility
                                      .alwaysSubtle,
                                  label: Text(
                                    t.reader_trackpad_marker_vis_always,
                                  ),
                                ),
                              ],
                          selected: <ReaderTrackpadMarkerVisibility>{
                            ts.markerVisibility,
                          },
                          onSelectionChanged:
                              (Set<ReaderTrackpadMarkerVisibility> next) {
                                if (next.isEmpty) return;
                                _updateTrackpad(
                                  ts.copyWith(markerVisibility: next.first),
                                );
                              },
                        ),
                  ),
                  if (showOverlayAlwaysNotice) ...<Widget>[
                    const SizedBox(height: 10),
                    FushiInlineNotice(
                      key: const ValueKey<String>(
                        'reader-trackpad-overlay-always-notice',
                      ),
                      severity: FushiNoticeSeverity.info,
                      icon: FushiIcons.info,
                      message: t.reader_trackpad_overlay_always_notice,
                    ),
                  ],
                  if (ts.markerVisibility !=
                      ReaderTrackpadMarkerVisibility.off) ...<Widget>[
                    const SizedBox(height: 12),
                    Text(
                      t.reader_trackpad_marker_style,
                      style: fieldLabelStyle,
                    ),
                    const SizedBox(height: 6),
                    FushiDropdownButton<ReaderTrackpadMarkerStyle>(
                      key: const ValueKey<String>(
                        'reader-trackpad-marker-style-dropdown',
                      ),
                      isExpanded: true,
                      value: ts.markerStyle,
                      items: <DropdownMenuItem<ReaderTrackpadMarkerStyle>>[
                        DropdownMenuItem<ReaderTrackpadMarkerStyle>(
                          value: ReaderTrackpadMarkerStyle.minimalIcons,
                          child: Text(t.reader_trackpad_marker_style_icons),
                        ),
                        DropdownMenuItem<ReaderTrackpadMarkerStyle>(
                          value: ReaderTrackpadMarkerStyle.dots,
                          child: Text(t.reader_trackpad_marker_style_dots),
                        ),
                        DropdownMenuItem<ReaderTrackpadMarkerStyle>(
                          value: ReaderTrackpadMarkerStyle.thinDividers,
                          child: Text(t.reader_trackpad_marker_style_dividers),
                        ),
                        DropdownMenuItem<ReaderTrackpadMarkerStyle>(
                          value: ReaderTrackpadMarkerStyle.outlines,
                          child: Text(t.reader_trackpad_marker_style_outlines),
                        ),
                      ],
                      onChanged: (ReaderTrackpadMarkerStyle? next) {
                        if (next != null) {
                          _updateTrackpad(ts.copyWith(markerStyle: next));
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: <Widget>[
                        Text(
                          t.reader_trackpad_marker_opacity,
                          style: fieldLabelStyle,
                        ),
                        Text('${(ts.markerOpacity * 100).round()}%'),
                      ],
                    ),
                    FushiSlider(
                      key: const ValueKey<String>(
                        'reader-trackpad-opacity-slider',
                      ),
                      min: 5,
                      max: 100,
                      divisions: 19,
                      value: (ts.markerOpacity * 100.0).clamp(5.0, 100.0),
                      onChanged: (double v) => _updateTrackpad(
                        ts.copyWith(markerOpacity: (v.round() / 100.0)),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      t.reader_trackpad_marker_color,
                      style: fieldLabelStyle,
                    ),
                    const SizedBox(height: 8),
                    FushiColorPresetPicker(
                      key: const ValueKey<String>(
                        'reader-trackpad-color-picker',
                      ),
                      customButtonKey: const ValueKey<String>(
                        'reader-trackpad-color-custom',
                      ),
                      presets: colorPresets,
                      selectedPresetId: selectedPresetId,
                      activeColor: activeMarkerColor,
                      runSpacing: 12,
                      dialogTitle: t.reader_trackpad_marker_color,
                      dialogPreviewBuilder:
                          (BuildContext context, Color draftColor) =>
                              _TrackpadMarkerColorPreview(
                                color: draftColor,
                                opacity: ts.markerOpacity,
                              ),
                      onPresetSelected: (String id) {
                        if (id == 'theme') {
                          _updateTrackpad(ts.copyWith(clearMarkerColor: true));
                        } else {
                          _updateTrackpad(ts.copyWith(markerColorHex: id));
                        }
                      },
                      onCustomColorSelected: (Color picked) => _updateTrackpad(
                        ts.copyWith(markerColorHex: formatFushiHexRgb(picked)),
                      ),
                    ),
                    const SizedBox(height: 6),
                  ],

                  const SizedBox(height: 16),
                  Divider(
                    height: 1,
                    color: glass
                        ? apple!.separator.withValues(alpha: 0.35)
                        : cs.outlineVariant.withValues(alpha: 0.45),
                  ),
                  const SizedBox(height: 14),

                  // ── Feedback ──────────────────────────────────────────────
                  Text(
                    t.reader_trackpad_group_feedback,
                    style: groupLabelStyle,
                  ),
                  const SizedBox(height: 6),
                  _TrackpadSwitchRow(
                    switchKey: const ValueKey<String>(
                      'reader-trackpad-pulse-switch',
                    ),
                    title: t.reader_trackpad_tap_pulse,
                    value: ts.tapPulseEnabled,
                    onChanged: (bool v) =>
                        _updateTrackpad(ts.copyWith(tapPulseEnabled: v)),
                  ),
                  _TrackpadSwitchRow(
                    switchKey: const ValueKey<String>(
                      'reader-trackpad-haptics-switch',
                    ),
                    title: t.video_touch_setting_haptics,
                    value: gs.hapticFeedbackEnabled,
                    onChanged: (bool v) => onConfigChanged(
                      config.copyWith(
                        settings: gs.copyWith(hapticFeedbackEnabled: v),
                      ),
                    ),
                  ),
                  if (gs.hapticFeedbackEnabled) ...<Widget>[
                    const SizedBox(height: 8),
                    Text(
                      t.reader_trackpad_haptic_scope,
                      style: fieldLabelStyle,
                    ),
                    const SizedBox(height: 6),
                    FushiDropdownButton<ReaderTouchHapticScope>(
                      key: const ValueKey<String>(
                        'reader-trackpad-haptic-scope-dropdown',
                      ),
                      isExpanded: true,
                      value: ts.hapticScope,
                      items: <DropdownMenuItem<ReaderTouchHapticScope>>[
                        DropdownMenuItem<ReaderTouchHapticScope>(
                          value: ReaderTouchHapticScope.trackpadAndGestures,
                          child: Text(t.reader_trackpad_haptic_scope_all),
                        ),
                        DropdownMenuItem<ReaderTouchHapticScope>(
                          value: ReaderTouchHapticScope.holdAndBoundariesOnly,
                          child: Text(t.reader_trackpad_haptic_scope_hold),
                        ),
                      ],
                      onChanged: (ReaderTouchHapticScope? next) {
                        if (next != null) {
                          _updateTrackpad(ts.copyWith(hapticScope: next));
                        }
                      },
                    ),
                    const SizedBox(height: 10),
                    Text(
                      t.reader_trackpad_haptic_strength,
                      style: fieldLabelStyle,
                    ),
                    const SizedBox(height: 6),
                    KeyedSubtree(
                      key: const ValueKey<String>(
                        'reader-trackpad-haptic-strength-segmented',
                      ),
                      child: adaptiveSegmentedButton<ReaderTouchHapticStrength>(
                        context: context,
                        segments: <ButtonSegment<ReaderTouchHapticStrength>>[
                          ButtonSegment<ReaderTouchHapticStrength>(
                            value: ReaderTouchHapticStrength.light,
                            label: Text(
                              t.reader_trackpad_haptic_strength_light,
                            ),
                          ),
                          ButtonSegment<ReaderTouchHapticStrength>(
                            value: ReaderTouchHapticStrength.medium,
                            label: Text(
                              t.reader_trackpad_haptic_strength_medium,
                            ),
                          ),
                        ],
                        selected: <ReaderTouchHapticStrength>{
                          ts.hapticStrength,
                        },
                        onSelectionChanged:
                            (Set<ReaderTouchHapticStrength> next) {
                              if (next.isEmpty) return;
                              _updateTrackpad(
                                ts.copyWith(hapticStrength: next.first),
                              );
                            },
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _TrackpadSwitchRow extends StatelessWidget {
  const _TrackpadSwitchRow({
    required this.switchKey,
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final Key switchKey;
  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(title, style: Theme.of(context).textTheme.bodyMedium),
          ),
          const SizedBox(width: 8),
          FushiSwitch(key: switchKey, value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

/// Compact live preview embedded in `Trackpad & visual aim` showing sample
/// book text plus the real [ReaderTrackpadVisualsPainter] reacting in real time
/// to mode, height, orientation, visibility, marker style, opacity, color, and
/// theme (Light / Dark / Pure Black OLED / Glass).
class ReaderTrackpadLiveMiniPreview extends StatelessWidget {
  const ReaderTrackpadLiveMiniPreview({
    super.key,
    required this.config,
    required this.orientation,
    required this.platform,
    required this.guideGeometry,
    required this.defaultMarkerColor,
    this.paperBackgroundColor,
  });

  final ReaderTouchGestureConfig config;
  final TouchOrientation orientation;
  final TouchPlatform platform;
  final ReaderAreaGuideGeometry guideGeometry;
  final Color defaultMarkerColor;
  final Color? paperBackgroundColor;

  @override
  Widget build(BuildContext context) {
    final bool glass = isGlassDesign(context);
    final ColorScheme cs = Theme.of(context).colorScheme;
    final FushiAppleColors? apple = glass ? appleColorsOf(context) : null;
    final ReaderTrackpadSettings ts = config.trackpadSettings;
    final bool isPortrait = orientation == TouchOrientation.portrait;
    final ReaderTrackpadResolvedLayout layout = resolveReaderTrackpadLayout(
      config: config,
      orientation: orientation,
      platform: platform,
      mode: guideGeometry.modeContext,
      stableBottomInset: 0.0,
    );
    final bool isReserved = layout.isReservedSpace;
    final double effectiveStripHeight = layout.active
        ? layout.stripHeightDp
        : 0.0;
    final double totalHeight = isPortrait
        ? math.max(118.0, effectiveStripHeight + 62.0)
        : math.max(104.0, effectiveStripHeight + 52.0);

    final Color paperBg =
        paperBackgroundColor ??
        (glass ? apple!.groupedBackground : cs.surfaceContainerLowest);
    final Color borderColor = glass
        ? apple!.separator.withValues(alpha: 0.45)
        : cs.outlineVariant.withValues(alpha: 0.65);
    final Color textColor = glass ? apple!.label : cs.onSurface;
    final Color badgeBg = (glass ? apple!.secondaryFill : cs.surfaceContainer)
        .withValues(alpha: 0.90);
    final Color pillBg =
        (glass ? apple!.secondaryFill : cs.surfaceContainerHigh).withValues(
          alpha: isReserved ? 0.85 : 0.92,
        );
    final Color markerColor =
        tryParseFushiHexRgb(ts.markerColorHex) ?? defaultMarkerColor;

    final List<ReaderTrackpadMarkerZone> zones =
        !layout.active ||
            ts.markerVisibility == ReaderTrackpadMarkerVisibility.off
        ? const <ReaderTrackpadMarkerZone>[]
        : resolveReaderTrackpadMarkerZones(
            config: config,
            orientation: orientation,
            mode: guideGeometry.modeContext,
          );
    final bool hasPill =
        layout.active &&
        guideGeometry.statusFooterEnabled &&
        guideGeometry.footerSampleText.trim().isNotEmpty;
    final String pillText = guideGeometry.footerSampleText.trim();
    final String? visibilityBadge = !layout.active
        ? t.reader_trackpad_preview_badge_inactive_no_audio
        : switch (ts.markerVisibility) {
            ReaderTrackpadMarkerVisibility.off =>
              t.reader_trackpad_preview_badge_hidden,
            ReaderTrackpadMarkerVisibility.onOpenAndBars =>
              t.reader_trackpad_preview_badge_on_open,
            ReaderTrackpadMarkerVisibility.alwaysSubtle => null,
          };

    return Container(
      key: const ValueKey<String>('reader-trackpad-live-preview'),
      height: totalHeight,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: paperBg,
        borderRadius: BorderRadius.circular(glass ? 12 : 14),
        border: Border.all(color: borderColor),
      ),
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final double width = constraints.maxWidth;
          final TextStyle pillTextStyle = TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w600,
            color: textColor.withValues(alpha: 0.78),
          );
          double previewPillWidth = 0.0;
          if (hasPill) {
            final TextPainter tp = TextPainter(
              text: TextSpan(text: pillText, style: pillTextStyle),
              textDirection: Directionality.of(context),
              maxLines: 1,
            )..layout(maxWidth: math.max(56.0, width * 0.52));
            previewPillWidth = tp.width + 15.0;
            tp.dispose();
          }
          final ReaderTrackpadStripGeometry geom =
              computeReaderTrackpadStripGeometry(
                stripWidth: width,
                stripHeight: effectiveStripHeight > 0
                    ? effectiveStripHeight
                    : 44.0,
                viewPaddingLeft: 0.0,
                viewPaddingRight: 0.0,
                isPortrait: isPortrait,
                isReservedSpace: isReserved,
                hasPill: hasPill,
                pillWidth: previewPillWidth,
              );
          final double markerAlpha =
              ts.markerVisibility == ReaderTrackpadMarkerVisibility.off
              ? 0.0
              : ts.markerOpacity;

          return Stack(
            fit: StackFit.expand,
            children: <Widget>[
              // Realistic 3-4 line sample text anchored cleanly at top:
              // stops above Reserved space, flows naturally behind Overlay.
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                bottom: isReserved ? effectiveStripHeight : 0,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    12,
                    visibilityBadge != null ? 24 : 10,
                    12,
                    6,
                  ),
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: Text(
                      t.reader_trackpad_preview_sample_text,
                      maxLines: isReserved ? 3 : 5,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: textColor.withValues(alpha: 0.78),
                        height: 1.4,
                      ),
                    ),
                  ),
                ),
              ),
              if (visibilityBadge != null)
                Positioned(
                  top: 6,
                  right: 8,
                  child: DecoratedBox(
                    key: const ValueKey<String>(
                      'reader-trackpad-live-preview-badge',
                    ),
                    decoration: BoxDecoration(
                      color: badgeBg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      child: Text(
                        visibilityBadge,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          fontSize: 9.5,
                          color: textColor.withValues(alpha: 0.74),
                        ),
                      ),
                    ),
                  ),
                ),
              // Live trackpad band using the exact shared painter.
              // Overlay has 100% transparent backing and NO amber cut line.
              if (layout.active && effectiveStripHeight > 0)
                Positioned(
                  key: const ValueKey<String>(
                    'reader-trackpad-live-preview-band',
                  ),
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: effectiveStripHeight,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: isReserved ? paperBg : Colors.transparent,
                      border: isReserved
                          ? Border(
                              top: BorderSide(
                                color: textColor.withValues(alpha: 0.10),
                                width: 0.5,
                              ),
                            )
                          : null,
                    ),
                    child: Stack(
                      fit: StackFit.expand,
                      children: <Widget>[
                        if (markerAlpha > 0.001 && zones.isNotEmpty)
                          CustomPaint(
                            key: const ValueKey<String>(
                              'reader-trackpad-live-preview-canvas',
                            ),
                            painter: ReaderTrackpadVisualsPainter(
                              zones: zones,
                              markerStyle: ts.markerStyle,
                              markerColor: markerColor,
                              markerAlpha: markerAlpha,
                              geometry: geom,
                              isPlaying: false,
                            ),
                          ),
                        if (hasPill)
                          Positioned(
                            key: const ValueKey<String>(
                              'reader-trackpad-live-preview-pill',
                            ),
                            top: geom.pillTop,
                            right: math.max(
                              0.0,
                              geom.stripWidth - geom.pillRight,
                            ),
                            height: geom.pillHeight,
                            child: DecoratedBox(
                              decoration: ShapeDecoration(
                                color: pillBg,
                                shape: StadiumBorder(
                                  side: isReserved
                                      ? BorderSide.none
                                      : BorderSide(
                                          color: textColor.withValues(
                                            alpha: 0.14,
                                          ),
                                          width: 0.5,
                                        ),
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                ),
                                child: Center(
                                  child: Text(
                                    pillText,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: pillTextStyle,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _TrackpadMarkerColorPreview extends StatelessWidget {
  const _TrackpadMarkerColorPreview({
    required this.color,
    required this.opacity,
  });

  final Color color;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    final Color tinted = color.withValues(alpha: opacity.clamp(0.15, 1.0));
    Widget chip(Color bg, Color border) => Expanded(
      child: Container(
        height: 44,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: border),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: <Widget>[
            FushiIcon(FushiIcons.skipPrevious, size: 16, color: tinted),
            FushiIcon(FushiIcons.play, size: 18, color: tinted),
            FushiIcon(FushiIcons.skipNext, size: 16, color: tinted),
          ],
        ),
      ),
    );

    final Color outline = Theme.of(context).colorScheme.outlineVariant;
    return Row(
      children: <Widget>[
        chip(const Color(0xFFF6F1E7), outline),
        const SizedBox(width: 8),
        chip(const Color(0xFF0A0A0A), outline),
      ],
    );
  }
}

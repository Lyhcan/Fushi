import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_advanced_sheet.dart';
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_ui_types.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_labels.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gestures.dart';
import 'package:fushi/src/media/video/video_horizontal_seek_gesture.dart';
import 'package:fushi/src/media/video/video_subtitle_style.dart';
import 'package:fushi/src/media/video/video_swipe_lookup_overlay_state.dart';
import 'package:fushi/src/utils/adaptive/adaptive_widgets.dart';
import 'package:fushi/src/utils/components/fushi_color_preset_picker.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_toggles.dart';
import 'package:fushi/src/utils/misc/playback_speed.dart'
    show kVideoPlaybackSpeedMax, kVideoPlaybackSpeedMin, snapVideoPlaybackSpeed;

/// Backwards-compatible aliases for Video touch gesture advanced dialog types.
typedef VideoTouchAdvancedDialogResult =
    TouchAdvancedDialogResult<VideoTouchAction>;
typedef VideoTouchAdvancedSave = TouchAdvancedSave<VideoTouchAction>;
typedef VideoTouchAdvancedEditArea = TouchAdvancedEditArea<VideoTouchAction>;
typedef VideoTouchAdvancedDuplicate = TouchAdvancedDuplicate<VideoTouchAction>;
typedef VideoTouchAdvancedDelete = TouchAdvancedDelete<VideoTouchAction>;

/// Paints Video-specific guides (Android system gesture edges + estimated
/// subtitle band derived from [subtitleStyle]) onto the shared area editor canvas.
void paintVideoTouchAreaGuides({
  required Canvas canvas,
  required Size size,
  required EdgeInsets systemEdges,
  required VideoSubtitleStyle subtitleStyle,
  required String subtitleGuideLabel,
  required String systemEdgeLabel,
  required List<Rect> placedLabels,
}) {
  final Paint edgePaint = Paint()
    ..color = Colors.cyanAccent.withValues(alpha: 0.16);
  final Paint edgeBorder = Paint()
    ..color = Colors.cyanAccent.withValues(alpha: 0.45)
    ..strokeWidth = 1.0;

  final double l = math.min(systemEdges.left, size.width * 0.2);
  final double r = math.min(systemEdges.right, size.width * 0.2);
  final double t = math.min(systemEdges.top, size.height * 0.2);
  final double b = math.min(systemEdges.bottom, size.height * 0.2);

  canvas.drawRect(Rect.fromLTWH(0, 0, l, size.height), edgePaint);
  canvas.drawRect(Rect.fromLTWH(size.width - r, 0, r, size.height), edgePaint);
  canvas.drawRect(Rect.fromLTWH(0, 0, size.width, t), edgePaint);
  canvas.drawRect(Rect.fromLTWH(0, size.height - b, size.width, b), edgePaint);
  canvas.drawLine(Offset(l, 0), Offset(l, size.height), edgeBorder);
  canvas.drawLine(
    Offset(size.width - r, 0),
    Offset(size.width - r, size.height),
    edgeBorder,
  );

  final double effFont = videoSubtitleEffectiveFontSize(
    subtitleStyle.fontSize,
    size,
  );
  final double bandHeight =
      (effFont * kVideoSubtitleLineHeight * 1.8 +
              kVideoSubtitleBoxPadding.vertical)
          .clamp(24.0, size.height * 0.32);
  final double padFraction = (subtitleStyle.bottomPadding / 720.0).clamp(
    0.02,
    0.45,
  );
  final double padPx = padFraction * size.height;
  final double topY = subtitleStyle.mainAnchor == SubtitleLayerVAnchor.top
      ? padPx
      : (size.height - padPx - bandHeight).clamp(0.0, size.height - bandHeight);

  final Rect subRect = Rect.fromLTWH(
    size.width * 0.08,
    topY,
    size.width * 0.84,
    bandHeight,
  );
  canvas.drawRRect(
    RRect.fromRectAndRadius(subRect, const Radius.circular(6)),
    Paint()..color = Colors.amberAccent.withValues(alpha: 0.18),
  );
  canvas.drawRRect(
    RRect.fromRectAndRadius(subRect, const Radius.circular(6)),
    Paint()
      ..color = Colors.amberAccent.withValues(alpha: 0.65)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2,
  );
  placedLabels.add(
    _drawVideoGuideTinyLabel(
      canvas,
      subtitleGuideLabel,
      subRect.center,
      Colors.amberAccent.withValues(alpha: 0.92),
    ).inflate(3.0),
  );
  placedLabels.add(
    _drawVideoGuideTinyLabel(
      canvas,
      systemEdgeLabel,
      Offset(size.width * 0.5, math.max(10, t * 0.5)),
      Colors.cyanAccent.withValues(alpha: 0.85),
    ).inflate(3.0),
  );
}

Rect _drawVideoGuideTinyLabel(
  Canvas canvas,
  String text,
  Offset center,
  Color color,
) {
  final TextPainter tp = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        color: color,
        fontSize: 11,
        fontWeight: FontWeight.w600,
        shadows: const <Shadow>[Shadow(color: Colors.black87, blurRadius: 3)],
      ),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
    ellipsis: '…',
  )..layout(maxWidth: 160);
  final Offset topLeft = center - Offset(tp.width * 0.5, tp.height * 0.5);
  tp.paint(canvas, topLeft);
  return topLeft & tp.size;
}

/// Video-specific delegate plugging Video labels, diagnostics, presets,
/// subtitle guides, and contextual parameters into the shared `touch_gestures_ui/`
/// widgets.
class VideoTouchUiDelegate extends TouchGestureUiDelegate<VideoTouchAction> {
  const VideoTouchUiDelegate({
    this.subtitleStyle,
    this.subtitleGuideLabel,
    this.systemEdgeLabel,
  });

  final VideoSubtitleStyle? subtitleStyle;
  final String? subtitleGuideLabel;
  final String? systemEdgeLabel;

  @override
  double get minFreeRectSpan => kVideoTouchMinFreeRectSpan;

  @override
  String actionLabel(VideoTouchAction action) => videoTouchActionLabel(action);

  @override
  Object actionCategoryKey(VideoTouchAction action) => action.category;

  @override
  String actionCategoryLabel(VideoTouchAction action) =>
      videoTouchActionCategoryLabel(action.category);

  @override
  String actionSummary(
    VideoTouchGesture gesture,
    TouchGestureConfigCore<VideoTouchAction> core,
  ) => videoTouchGestureActionSummary(
    gesture,
    VideoTouchGestureConfig.fromCore(core),
  );

  @override
  String gestureDisplayTitle(
    VideoTouchGesture gesture,
    TouchGestureConfigCore<VideoTouchAction> core,
  ) => videoTouchGestureDisplayTitle(
    gesture,
    VideoTouchGestureConfig.fromCore(core),
  );

  @override
  List<VideoTouchAction> selectableActionsFor(TouchTrigger trigger) =>
      videoTouchSelectableActionsFor(trigger);

  @override
  VideoTouchAction defaultActionFor(TouchTrigger trigger) =>
      defaultVideoTouchActionFor(trigger);

  @override
  Map<String, Object?> defaultParamsFor(
    VideoTouchAction action,
  ) => switch (action) {
    VideoTouchAction.temporarySpeed => const <String, Object?>{
      VideoTouchParamKeys.speed: 2.0,
      VideoTouchParamKeys.dragModulatesSpeed: true,
    },
    VideoTouchAction.setSpeedPreset => const <String, Object?>{
      VideoTouchParamKeys.speed: 1.5,
    },
    VideoTouchAction.scrubSeek => const <String, Object?>{
      VideoTouchParamKeys.sensitivity: 'medium',
    },
    VideoTouchAction.adjustVolume ||
    VideoTouchAction.adjustBrightness ||
    VideoTouchAction.scrubSpeed => const <String, Object?>{
      VideoTouchParamKeys.sensitivity: 1.0,
    },
    VideoTouchAction.switchGestureProfile => <String, Object?>{
      VideoTouchParamKeys.mode: VideoTouchSwitchProfileMode.cycle.wire,
    },
    VideoTouchAction.swipeToLookup => <String, Object?>{
      VideoTouchParamKeys.autoPauseOnStart: true,
      VideoTouchParamKeys.startMode: VideoSwipeLookupStartMode.directional.wire,
      VideoTouchParamKeys.sensitivity: 1.0,
      VideoTouchParamKeys.speedCurve: VideoSwipeLookupSpeedCurve.balanced.wire,
      VideoTouchParamKeys.invertDirection: false,
      VideoTouchParamKeys.edgeNavigation: true,
      VideoTouchParamKeys.edgeNavigationMode:
          VideoSwipeLookupEdgeNavigationMode.peek.wire,
      VideoTouchParamKeys.edgeResistanceDp: 56.0,
      VideoTouchParamKeys.cancelThresholdDp: 56.0,
      VideoTouchParamKeys.highlightStyle:
          VideoSwipeLookupHighlightStyle.pill.wire,
      VideoTouchParamKeys.highlightColor:
          VideoSwipeLookupHighlightColor.amber.wire,
      VideoTouchParamKeys.showPeekOffsetBadge: true,
      VideoTouchParamKeys.showEdgeIndicator: true,
      VideoTouchParamKeys.showCancelPill: true,
      VideoTouchParamKeys.hapticOnWord: true,
      VideoTouchParamKeys.hapticOnEdgeAndCancel: true,
    },
    _ => const <String, Object?>{},
  };

  @override
  bool isTriggerCompatible(TouchTrigger trigger, VideoTouchAction action) =>
      isTriggerCompatibleWithAction(trigger, action);

  @override
  bool isReservedFutureAction(VideoTouchAction action) =>
      action.isReservedFutureAction;

  @override
  bool isSwitchProfileAction(VideoTouchAction action) =>
      action == VideoTouchAction.switchGestureProfile;

  @override
  bool isActionUnavailableOnPlatform(
    VideoTouchAction action,
    TouchPlatform platform,
  ) => videoTouchActionUnavailableReason(action, platform) != null;

  @override
  List<TouchGestureDiagnostic<dynamic>> analyzeOrientation({
    required TouchGestureConfigCore<VideoTouchAction> core,
    required String profileId,
    required TouchOrientation orientation,
    required TouchPlatform platform,
  }) => VideoTouchGestureDiagnostics.analyzeOrientation(
    config: VideoTouchGestureConfig.fromCore(core),
    profileId: profileId,
    orientation: orientation,
    platform: platform,
  );

  @override
  List<TouchGestureDiagnostic<dynamic>> analyzeGlobalGestureAcrossAllProfiles({
    required TouchGestureConfigCore<VideoTouchAction> core,
    required TouchOrientation orientation,
    required TouchPlatform platform,
    required String focusGlobalGestureId,
  }) => VideoTouchGestureDiagnostics.analyzeGlobalGestureAcrossAllProfiles(
    config: VideoTouchGestureConfig.fromCore(core),
    orientation: orientation,
    platform: platform,
    focusGlobalGestureId: focusGlobalGestureId,
  );

  @override
  bool needsEmergencyControlsFallback(
    TouchGestureConfigCore<VideoTouchAction> core, {
    required String profileId,
    required TouchOrientation orientation,
  }) => _needsVideoEmergencyFallback(
    VideoTouchGestureConfig.fromCore(core),
    profileId: profileId,
    orientation: orientation,
  );

  @override
  TouchGestureConfigCore<VideoTouchAction> defaultPreset({
    required String defaultProfileName,
  }) => VideoTouchGesturePresets.fushiDefault(
    defaultProfileName: defaultProfileName,
  ).core;

  @override
  TouchGestureConfigCore<VideoTouchAction> emptyPreset({
    required String defaultProfileName,
  }) => VideoTouchGesturePresets.empty(
    defaultProfileName: defaultProfileName,
  ).core;

  @override
  VideoTouchGesture createNewGestureDraft({
    required String id,
    required TouchOrientation orientation,
  }) => VideoTouchGesture(
    id: id,
    trigger: VideoTouchTrigger.doubleTap,
    action: VideoTouchAction.togglePlayPause,
    area: VideoTouchGestureArea.grid(
      rows: 1,
      cols: 2,
      cells: const <VideoTouchGridCell>[VideoTouchGridCell(0, 0)],
    ),
  );

  @override
  String diagnosticOtherLabel(
    TouchGestureDiagnostic<dynamic> diagnostic,
    TouchGestureConfigCore<VideoTouchAction> core, {
    required String focusGestureId,
  }) => videoTouchDiagnosticOtherLabel(
    diagnostic as VideoTouchGestureDiagnostic,
    VideoTouchGestureConfig.fromCore(core),
    focusGestureId: focusGestureId,
  );

  @override
  String diagnosticMessage(
    TouchGestureDiagnostic<dynamic> diagnostic,
    TouchGestureConfigCore<VideoTouchAction> core, {
    required String focusGestureId,
    bool includeProfileName = false,
  }) => videoTouchDiagnosticMessage(
    diagnostic as VideoTouchGestureDiagnostic,
    VideoTouchGestureConfig.fromCore(core),
    focusGestureId: focusGestureId,
    includeProfileName: includeProfileName,
  );

  @override
  TouchAreaGuidePainterCallback? get guidePainter {
    final VideoSubtitleStyle? style = subtitleStyle;
    if (style == null) return null;
    return (
      Canvas canvas,
      Size size,
      EdgeInsets systemEdges,
      List<Rect> placedLabels,
    ) => paintVideoTouchAreaGuides(
      canvas: canvas,
      size: size,
      systemEdges: systemEdges,
      subtitleStyle: style,
      subtitleGuideLabel:
          subtitleGuideLabel ?? t.video_touch_editor_guides_subtitles,
      systemEdgeLabel:
          systemEdgeLabel ?? t.video_touch_editor_guides_system_edges,
      placedLabels: placedLabels,
    );
  }

  @override
  List<Widget> buildContextualParams({
    required BuildContext context,
    required TouchGestureConfigCore<VideoTouchAction> core,
    required VideoTouchGesture draft,
    required bool danglingTarget,
    required void Function(String key, Object? value) updateParam,
    required void Function(Map<String, Object?> nextParams) replaceParams,
  }) => _buildVideoContextualParams(
    context: context,
    core: core,
    draft: draft,
    danglingTarget: danglingTarget,
    updateParam: updateParam,
    replaceParams: replaceParams,
  );
}

bool _needsVideoEmergencyFallback(
  VideoTouchGestureConfig config, {
  required String profileId,
  required TouchOrientation orientation,
}) => needsEmergencyControlsFallback(
  config,
  profileId: profileId,
  orientation: orientation,
);

/// Opens the advanced configuration dialog for a Video touch gesture.
Future<VideoTouchAdvancedDialogResult?> showVideoTouchGestureAdvancedDialog({
  required BuildContext context,
  required VideoTouchGestureConfig config,
  required String profileId,
  required VideoTouchOrientation orientation,
  required VideoTouchGesture gesture,
  required VideoTouchGestureScope scope,
  required VideoTouchPlatform platform,
  required bool isNewDraft,
  List<TouchGestureRef> initialDisableConflicting = const <TouchGestureRef>[],
}) => showTouchGestureAdvancedDialog<VideoTouchAction>(
  context: context,
  core: config.core,
  delegate: const VideoTouchUiDelegate(),
  profileId: profileId,
  orientation: orientation,
  gesture: gesture,
  scope: scope,
  platform: platform,
  isNewDraft: isNewDraft,
  initialDisableConflicting: initialDisableConflicting,
);

List<Widget> _buildVideoContextualParams({
  required BuildContext context,
  required TouchGestureConfigCore<VideoTouchAction> core,
  required VideoTouchGesture draft,
  required bool danglingTarget,
  required void Function(String key, Object? value) updateParam,
  required void Function(Map<String, Object?> nextParams) replaceParams,
}) {
  final ColorScheme cs = Theme.of(context).colorScheme;
  final List<Widget> widgets = <Widget>[];

  switch (draft.action) {
    case VideoTouchAction.switchGestureProfile:
      return buildTouchSwitchProfileParams<VideoTouchAction>(
        context: context,
        core: core,
        params: draft.params,
        danglingTarget: danglingTarget,
        modeKey: VideoTouchParamKeys.mode,
        targetProfileIdKey: VideoTouchParamKeys.targetProfileId,
        updateParam: updateParam,
      );

    case VideoTouchAction.temporarySpeed:
    case VideoTouchAction.setSpeedPreset:
      final double speed = draft.holdSpeedParam;
      final bool isHold = draft.action == VideoTouchAction.temporarySpeed;
      widgets.addAll(<Widget>[
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text(
              t.video_touch_param_hold_speed,
              style: Theme.of(
                context,
              ).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
            Text('${speed.toStringAsFixed(2)}x'),
          ],
        ),
        FushiSlider(
          key: const ValueKey<String>('touch-advanced-speed-slider'),
          min: kVideoPlaybackSpeedMin,
          max: kVideoPlaybackSpeedMax,
          divisions: 75,
          value: speed.clamp(kVideoPlaybackSpeedMin, kVideoPlaybackSpeedMax),
          onChanged: (double v) =>
              updateParam(VideoTouchParamKeys.speed, snapVideoPlaybackSpeed(v)),
        ),
        if (isHold)
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  t.video_touch_param_drag_modulates_speed,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
              FushiSwitch(
                key: const ValueKey<String>('touch-advanced-drag-modulates'),
                value: draft.dragModulatesSpeedParam,
                onChanged: (bool v) =>
                    updateParam(VideoTouchParamKeys.dragModulatesSpeed, v),
              ),
            ],
          ),
      ]);

    case VideoTouchAction.seekBackward:
    case VideoTouchAction.seekForward:
      final int? customSeconds = draft.seekSecondsParam;
      final bool useDefault = customSeconds == null;
      widgets.addAll(<Widget>[
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                t.video_touch_param_seek_use_default,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
            FushiSwitch(
              value: useDefault,
              onChanged: (bool v) =>
                  updateParam(VideoTouchParamKeys.seconds, v ? null : 5),
            ),
          ],
        ),
        if (!useDefault) ...<Widget>[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(
                t.video_touch_param_seek_seconds,
                style: Theme.of(
                  context,
                ).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
              Text('${customSeconds}s'),
            ],
          ),
          FushiSlider(
            min: 1,
            max: 60,
            divisions: 59,
            value: customSeconds.toDouble().clamp(1, 60),
            onChanged: (double v) =>
                updateParam(VideoTouchParamKeys.seconds, v.round()),
          ),
        ],
      ]);

    case VideoTouchAction.scrubSeek:
      final int? customSec = draft.scrubSeekCustomSecondsParam;
      final String mode = customSec != null
          ? 'custom'
          : draft.dragSeekSensitivityParam.name;
      widgets.addAll(<Widget>[
        const SizedBox(height: 14),
        Text(
          t.video_touch_param_scrub_sensitivity,
          style: Theme.of(
            context,
          ).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 6),
        adaptiveSegmentedButton<String>(
          context: context,
          segments: <ButtonSegment<String>>[
            ButtonSegment<String>(
              value: VideoSeekSensitivity.low.name,
              label: Text(t.video_setting_drag_seek_sensitivity_low),
            ),
            ButtonSegment<String>(
              value: VideoSeekSensitivity.medium.name,
              label: Text(t.video_setting_drag_seek_sensitivity_medium),
            ),
            ButtonSegment<String>(
              value: VideoSeekSensitivity.high.name,
              label: Text(t.video_setting_drag_seek_sensitivity_high),
            ),
            ButtonSegment<String>(
              value: 'custom',
              label: Text(t.video_touch_param_scrub_custom),
            ),
          ],
          selected: <String>{mode},
          onSelectionChanged: (Set<String> s) {
            if (s.isEmpty) return;
            final String next = s.first;
            if (next == 'custom') {
              updateParam(VideoTouchParamKeys.seconds, customSec ?? 90);
            } else {
              final Map<String, Object?> p = Map<String, Object?>.of(
                draft.params,
              )..remove(VideoTouchParamKeys.seconds);
              p[VideoTouchParamKeys.sensitivity] = next;
              replaceParams(p);
            }
          },
        ),
        if (customSec != null) ...<Widget>[
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(
                t.video_touch_param_scrub_custom_seconds,
                style: Theme.of(
                  context,
                ).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
              Text('${customSec}s'),
            ],
          ),
          FushiSlider(
            key: const ValueKey<String>('touch-advanced-scrub-custom-slider'),
            min: 15,
            max: 300,
            divisions: 57,
            value: customSec.toDouble().clamp(15, 300),
            onChanged: (double v) =>
                updateParam(VideoTouchParamKeys.seconds, v.round()),
          ),
        ],
      ]);

    case VideoTouchAction.adjustVolume:
    case VideoTouchAction.adjustBrightness:
      final double dp = videoTouchSensitivityToDp(
        draft.continuousSensitivityParam,
      );
      widgets.addAll(<Widget>[
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text(
              t.video_touch_param_range_dp,
              style: Theme.of(
                context,
              ).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
            Text('${dp.round()} dp'),
          ],
        ),
        FushiSlider(
          key: const ValueKey<String>('touch-advanced-range-dp-slider'),
          min: kVideoTouchMinVerticalRangeDp,
          max: kVideoTouchMaxVerticalRangeDp,
          divisions: 26,
          value: dp,
          onChanged: (double v) => updateParam(
            VideoTouchParamKeys.sensitivity,
            videoTouchDpToSensitivity(v),
          ),
        ),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                t.video_touch_param_invert_direction,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
            FushiSwitch(
              key: const ValueKey<String>('touch-advanced-invert-switch'),
              value: draft.invertDirectionParam,
              onChanged: (bool v) =>
                  updateParam(VideoTouchParamKeys.invertDirection, v),
            ),
          ],
        ),
      ]);

    case VideoTouchAction.scrubSpeed:
      final double sens = draft.continuousSensitivityParam;
      widgets.addAll(<Widget>[
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text(
              t.video_touch_param_scrub_sensitivity,
              style: Theme.of(
                context,
              ).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
            Text('${sens.toStringAsFixed(1)}x'),
          ],
        ),
        FushiSlider(
          min: 0.5,
          max: 2.5,
          divisions: 20,
          value: sens.clamp(0.5, 2.5),
          onChanged: (double v) =>
              updateParam(VideoTouchParamKeys.sensitivity, v),
        ),
      ]);

    case VideoTouchAction.swipeToLookup:
      widgets.addAll(_buildSwipeLookupParams(context, cs, draft, updateParam));

    default:
      break;
  }

  return widgets;
}

List<Widget> _buildSwipeLookupParams(
  BuildContext context,
  ColorScheme cs,
  VideoTouchGesture draft,
  void Function(String key, Object? value) updateParam,
) {
  final TextStyle? sectionLabel = Theme.of(
    context,
  ).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant);
  final bool autoPause = draft.swipeLookupAutoPauseParam;
  final VideoSwipeLookupStartMode startMode = draft.swipeLookupStartModeParam;
  final double sensitivity = draft.swipeLookupSensitivityParam;
  final VideoSwipeLookupSpeedCurve speedCurve =
      draft.swipeLookupSpeedCurveParam;
  final bool invertDirection = draft.invertDirectionParam;
  final bool edgeNav = draft.swipeLookupEdgeNavigationParam;
  final VideoSwipeLookupEdgeNavigationMode edgeMode =
      draft.swipeLookupEdgeNavigationModeParam;
  final double edgeResistance = draft.swipeLookupEdgeResistanceDpParam;
  final double cancelThreshold = draft.swipeLookupCancelThresholdDpParam;
  final VideoSwipeLookupHighlightStyle style =
      draft.swipeLookupHighlightStyleParam;
  final VideoSwipeLookupHighlightColorSpec colorSpec =
      draft.swipeLookupHighlightColorSpecParam;
  final bool showPeekBadge = draft.swipeLookupShowPeekOffsetBadgeParam;
  final bool showEdgeIndicator = draft.swipeLookupShowEdgeIndicatorParam;
  final bool showCancelPill = draft.swipeLookupShowCancelPillParam;
  final bool hapticWord = draft.swipeLookupHapticOnWordParam;
  final bool hapticEdge = draft.swipeLookupHapticOnEdgeAndCancelParam;

  final Color resolvedColor = resolveVideoSwipeLookupHighlightColor(
    colorSpec.preset ?? VideoSwipeLookupHighlightColor.amber,
    cs,
    customColorArgb: colorSpec.customArgb,
  );
  final String colorLabel = colorSpec.isCustom
      ? '${t.video_touch_param_swipe_highlight_color} · ${t.color_picker_custom} (${colorSpec.wire})'
      : t.video_touch_param_swipe_highlight_color;

  return <Widget>[
    const SizedBox(height: 14),
    VideoSwipeLookupHighlightPreview(style: style, color: resolvedColor),
    const SizedBox(height: 14),
    Text(t.video_touch_param_swipe_highlight_style, style: sectionLabel),
    const SizedBox(height: 6),
    adaptiveSegmentedButton<VideoSwipeLookupHighlightStyle>(
      context: context,
      segments: <ButtonSegment<VideoSwipeLookupHighlightStyle>>[
        for (final VideoSwipeLookupHighlightStyle s
            in VideoSwipeLookupHighlightStyle.values)
          ButtonSegment<VideoSwipeLookupHighlightStyle>(
            value: s,
            label: Text(videoSwipeLookupHighlightStyleLabel(s)),
          ),
      ],
      selected: <VideoSwipeLookupHighlightStyle>{style},
      onSelectionChanged: (Set<VideoSwipeLookupHighlightStyle> s) {
        if (s.isNotEmpty) {
          updateParam(VideoTouchParamKeys.highlightStyle, s.first.wire);
        }
      },
    ),
    const SizedBox(height: 12),
    Text(colorLabel, style: sectionLabel),
    const SizedBox(height: 8),
    FushiColorPresetPicker(
      presets: <FushiColorPresetOption>[
        for (final VideoSwipeLookupHighlightColor c
            in VideoSwipeLookupHighlightColor.values)
          FushiColorPresetOption(
            key: ValueKey<String>('touch-swipe-color-${c.wire}'),
            id: c.wire,
            label: videoSwipeLookupHighlightColorLabel(c),
            color: resolveVideoSwipeLookupHighlightColor(c, cs),
          ),
      ],
      selectedPresetId: colorSpec.preset?.wire,
      activeColor: resolvedColor,
      customButtonKey: const ValueKey<String>('touch-swipe-color-custom'),
      dialogTitle: t.video_touch_param_swipe_highlight_color,
      dialogPreviewBuilder: (BuildContext _, Color draftColor) =>
          VideoSwipeLookupHighlightPreview(style: style, color: draftColor),
      swatchSize: 36,
      spacing: 10,
      runSpacing: 8,
      onPresetSelected: (String id) =>
          updateParam(VideoTouchParamKeys.highlightColor, id),
      onCustomColorSelected: (Color color) => updateParam(
        VideoTouchParamKeys.highlightColor,
        formatFushiHexRgb(color),
      ),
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
          value: autoPause,
          onChanged: (bool v) =>
              updateParam(VideoTouchParamKeys.autoPauseOnStart, v),
        ),
      ],
    ),
    const SizedBox(height: 12),
    Text(t.video_touch_param_swipe_start_mode, style: sectionLabel),
    const SizedBox(height: 6),
    adaptiveSegmentedButton<VideoSwipeLookupStartMode>(
      context: context,
      segments: <ButtonSegment<VideoSwipeLookupStartMode>>[
        for (final VideoSwipeLookupStartMode m
            in VideoSwipeLookupStartMode.values)
          ButtonSegment<VideoSwipeLookupStartMode>(
            value: m,
            label: Text(videoSwipeLookupStartModeLabel(m)),
          ),
      ],
      selected: <VideoSwipeLookupStartMode>{startMode},
      onSelectionChanged: (Set<VideoSwipeLookupStartMode> s) {
        if (s.isNotEmpty) {
          updateParam(VideoTouchParamKeys.startMode, s.first.wire);
        }
      },
    ),
    const SizedBox(height: 12),
    Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: <Widget>[
        Text(t.video_touch_param_scrub_sensitivity, style: sectionLabel),
        Text('${sensitivity.toStringAsFixed(1)}x'),
      ],
    ),
    FushiSlider(
      key: const ValueKey<String>('touch-swipe-sensitivity'),
      min: 0.5,
      max: 2.0,
      divisions: 15,
      value: sensitivity.clamp(0.5, 2.0),
      onChanged: (double v) =>
          updateParam(VideoTouchParamKeys.sensitivity, (v * 10).round() / 10),
    ),
    const SizedBox(height: 6),
    Text(t.video_touch_param_swipe_speed_curve, style: sectionLabel),
    const SizedBox(height: 6),
    adaptiveSegmentedButton<VideoSwipeLookupSpeedCurve>(
      context: context,
      segments: <ButtonSegment<VideoSwipeLookupSpeedCurve>>[
        for (final VideoSwipeLookupSpeedCurve curve
            in VideoSwipeLookupSpeedCurve.values)
          ButtonSegment<VideoSwipeLookupSpeedCurve>(
            value: curve,
            label: Text(videoSwipeLookupSpeedCurveLabel(curve)),
          ),
      ],
      selected: <VideoSwipeLookupSpeedCurve>{speedCurve},
      onSelectionChanged: (Set<VideoSwipeLookupSpeedCurve> s) {
        if (s.isNotEmpty) {
          updateParam(VideoTouchParamKeys.speedCurve, s.first.wire);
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
          value: invertDirection,
          onChanged: (bool v) =>
              updateParam(VideoTouchParamKeys.invertDirection, v),
        ),
      ],
    ),
    const SizedBox(height: 8),
    Row(
      children: <Widget>[
        Expanded(
          child: Text(
            t.video_touch_param_swipe_edge_nav,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
        FushiSwitch(
          key: const ValueKey<String>('touch-swipe-edge-nav'),
          value: edgeNav,
          onChanged: (bool v) =>
              updateParam(VideoTouchParamKeys.edgeNavigation, v),
        ),
      ],
    ),
    if (edgeNav) ...<Widget>[
      const SizedBox(height: 10),
      Text(t.video_touch_param_swipe_edge_mode, style: sectionLabel),
      const SizedBox(height: 6),
      KeyedSubtree(
        key: const ValueKey<String>('touch-swipe-edge-mode'),
        child: adaptiveSegmentedButton<VideoSwipeLookupEdgeNavigationMode>(
          context: context,
          segments: <ButtonSegment<VideoSwipeLookupEdgeNavigationMode>>[
            for (final VideoSwipeLookupEdgeNavigationMode mode
                in VideoSwipeLookupEdgeNavigationMode.values)
              ButtonSegment<VideoSwipeLookupEdgeNavigationMode>(
                value: mode,
                label: Text(videoSwipeLookupEdgeNavigationModeLabel(mode)),
              ),
          ],
          selected: <VideoSwipeLookupEdgeNavigationMode>{edgeMode},
          onSelectionChanged: (Set<VideoSwipeLookupEdgeNavigationMode> s) {
            if (s.isNotEmpty) {
              updateParam(VideoTouchParamKeys.edgeNavigationMode, s.first.wire);
            }
          },
        ),
      ),
      const SizedBox(height: 4),
      Text(
        edgeMode == VideoSwipeLookupEdgeNavigationMode.peek
            ? t.video_touch_param_swipe_edge_mode_peek_desc
            : t.video_touch_param_swipe_edge_mode_seek_desc,
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
      ),
      if (edgeMode == VideoSwipeLookupEdgeNavigationMode.peek) ...<Widget>[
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
              value: showPeekBadge,
              onChanged: (bool v) =>
                  updateParam(VideoTouchParamKeys.showPeekOffsetBadge, v),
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
            value: showEdgeIndicator,
            onChanged: (bool v) =>
                updateParam(VideoTouchParamKeys.showEdgeIndicator, v),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Text(t.video_touch_param_swipe_edge_resistance, style: sectionLabel),
          Text('${edgeResistance.round()} dp'),
        ],
      ),
      FushiSlider(
        key: const ValueKey<String>('touch-swipe-edge-resistance'),
        min: 24,
        max: 120,
        divisions: 24,
        value: edgeResistance.clamp(24, 120),
        onChanged: (double v) => updateParam(
          VideoTouchParamKeys.edgeResistanceDp,
          v.roundToDouble(),
        ),
      ),
    ],
    const SizedBox(height: 8),
    Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: <Widget>[
        Text(t.video_touch_param_swipe_cancel_threshold, style: sectionLabel),
        Text('${cancelThreshold.round()} dp'),
      ],
    ),
    FushiSlider(
      key: const ValueKey<String>('touch-swipe-cancel-threshold'),
      min: 36,
      max: 100,
      divisions: 16,
      value: cancelThreshold.clamp(36, 100),
      onChanged: (double v) =>
          updateParam(VideoTouchParamKeys.cancelThresholdDp, v.roundToDouble()),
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
          value: showCancelPill,
          onChanged: (bool v) =>
              updateParam(VideoTouchParamKeys.showCancelPill, v),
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
          value: hapticWord,
          onChanged: (bool v) =>
              updateParam(VideoTouchParamKeys.hapticOnWord, v),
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
          value: hapticEdge,
          onChanged: (bool v) =>
              updateParam(VideoTouchParamKeys.hapticOnEdgeAndCancel, v),
        ),
      ],
    ),
  ];
}

/// Live preview box showing how a swipe-to-lookup highlight style/color renders
/// around a word with descenders (`g`, `p`) so clipping regressions are visible.
class VideoSwipeLookupHighlightPreview extends StatelessWidget {
  const VideoSwipeLookupHighlightPreview({
    super.key,
    required this.style,
    required this.color,
  });

  final VideoSwipeLookupHighlightStyle style;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final bool isTextColor = style == VideoSwipeLookupHighlightStyle.textColor;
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
                      layer: VideoSwipeLookupPaintLayer.backdrop,
                    ),
                    foregroundPainter: _SwipePreviewWordPainter(
                      style: style,
                      color: color,
                      layer: VideoSwipeLookupPaintLayer.foreground,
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

  final VideoSwipeLookupHighlightStyle style;
  final Color color;
  final VideoSwipeLookupPaintLayer layer;

  @override
  void paint(Canvas canvas, Size size) {
    paintVideoSwipeLookupWordRects(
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

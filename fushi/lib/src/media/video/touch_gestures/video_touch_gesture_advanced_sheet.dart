import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/touch_gestures_ui/swipe_lookup_advanced_params.dart';
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_advanced_sheet.dart';
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_ui_types.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_labels.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gestures.dart';
import 'package:fushi/src/media/video/video_horizontal_seek_gesture.dart';
import 'package:fushi/src/media/video/video_subtitle_style.dart';
import 'package:fushi/src/utils/adaptive/adaptive_widgets.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_toggles.dart';
import 'package:fushi/src/utils/misc/playback_speed.dart'
    show kVideoPlaybackSpeedMax, kVideoPlaybackSpeedMin, snapVideoPlaybackSpeed;

export 'package:fushi/src/media/touch_gestures_ui/swipe_lookup_advanced_params.dart'
    show SwipeLookupHighlightPreview;

/// Backward-compatible alias for [SwipeLookupHighlightPreview].
typedef VideoSwipeLookupHighlightPreview = SwipeLookupHighlightPreview;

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
  Map<String, Object?> defaultParamsFor(VideoTouchAction action) =>
      switch (action) {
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
        VideoTouchAction.swipeToLookup => defaultSwipeLookupParams(),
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
      widgets.addAll(
        buildSharedSwipeLookupParams(
          context: context,
          cs: cs,
          params: draft.params,
          updateParam: updateParam,
          copy: SwipeLookupAdvancedCopy.video(),
        ),
      );

    default:
      break;
  }

  return widgets;
}

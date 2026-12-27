import 'package:material_ui/material_ui.dart';

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/touch_gestures_ui/swipe_lookup_advanced_params.dart';
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_advanced_sheet.dart';
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_ui_types.dart';
import 'package:fushi/src/reader/touch_gestures/reader_touch_gestures.dart';
import 'package:fushi/src/reader/touch_gestures_ui/reader_touch_gesture_delegate.dart';
import 'package:fushi/src/reader/touch_gestures_ui/reader_touch_gesture_labels.dart';
import 'package:fushi/src/utils/adaptive/adaptive_widgets.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_overlays.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_toggles.dart';

/// Backwards-compatible aliases for Reader touch gesture advanced dialog types.
typedef ReaderTouchAdvancedDialogResult =
    TouchAdvancedDialogResult<ReaderTouchAction>;
typedef ReaderTouchAdvancedSave = TouchAdvancedSave<ReaderTouchAction>;
typedef ReaderTouchAdvancedEditArea = TouchAdvancedEditArea<ReaderTouchAction>;
typedef ReaderTouchAdvancedDuplicate =
    TouchAdvancedDuplicate<ReaderTouchAction>;
typedef ReaderTouchAdvancedDelete = TouchAdvancedDelete<ReaderTouchAction>;

/// Opens the advanced configuration dialog for a Reader touch gesture.
Future<ReaderTouchAdvancedDialogResult?> showReaderTouchGestureAdvancedDialog({
  required BuildContext context,
  required ReaderTouchGestureConfig config,
  required String profileId,
  required TouchOrientation orientation,
  required ReaderTouchGesture gesture,
  required TouchGestureScope scope,
  required TouchPlatform platform,
  required bool isNewDraft,
  bool hideToolbarsEnabled = false,
  List<TouchGestureRef> initialDisableConflicting = const <TouchGestureRef>[],
}) => showTouchGestureAdvancedDialog<ReaderTouchAction>(
  context: context,
  core: config.core,
  delegate: ReaderTouchUiDelegate(hideToolbarsEnabled: hideToolbarsEnabled),
  profileId: profileId,
  orientation: orientation,
  gesture: gesture,
  scope: scope,
  platform: platform,
  isNewDraft: isNewDraft,
  initialDisableConflicting: initialDisableConflicting,
);

/// Builds contextual parameter controls for the selected [ReaderTouchAction].
List<Widget> buildReaderTouchContextualParams({
  required BuildContext context,
  required TouchGestureConfigCore<ReaderTouchAction> core,
  required ReaderTouchGesture draft,
  required bool danglingTarget,
  required void Function(String key, Object? value) updateParam,
  required void Function(Map<String, Object?> nextParams) replaceParams,
}) {
  final ColorScheme cs = Theme.of(context).colorScheme;
  final TextStyle? labelStyle = Theme.of(
    context,
  ).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant);

  switch (draft.action) {
    case ReaderTouchAction.switchGestureProfile:
      return buildTouchSwitchProfileParams<ReaderTouchAction>(
        context: context,
        core: core,
        params: draft.params,
        danglingTarget: danglingTarget,
        modeKey: ReaderTouchParamKeys.mode,
        targetProfileIdKey: ReaderTouchParamKeys.targetProfileId,
        updateParam: updateParam,
      );

    case ReaderTouchAction.rewindAudio:
    case ReaderTouchAction.forwardAudio:
      final int? customSeconds = draft.seekSecondsParam;
      final bool useDefault = customSeconds == null;
      return <Widget>[
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                t.reader_touch_param_seek_use_default,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
            FushiSwitch(
              key: const ValueKey<String>(
                'reader-advanced-seek-default-switch',
              ),
              value: useDefault,
              onChanged: (bool v) =>
                  updateParam(ReaderTouchParamKeys.seconds, v ? null : 10),
            ),
          ],
        ),
        if (!useDefault) ...<Widget>[
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(t.video_touch_param_seek_seconds, style: labelStyle),
              Text('${customSeconds}s'),
            ],
          ),
          FushiSlider(
            key: const ValueKey<String>('reader-advanced-seek-seconds-slider'),
            min: 1,
            max: 300,
            divisions: 299,
            value: customSeconds.toDouble().clamp(1, 300),
            onChanged: (double v) =>
                updateParam(ReaderTouchParamKeys.seconds, v.round()),
          ),
        ],
      ];

    case ReaderTouchAction.temporarySpeed:
      final double speed = draft.holdSpeedParam;
      return <Widget>[
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text(t.video_touch_param_hold_speed, style: labelStyle),
            Text('${speed.toStringAsFixed(2)}×'),
          ],
        ),
        FushiSlider(
          key: const ValueKey<String>('touch-advanced-speed-slider'),
          min: kReaderHoldSpeedMin,
          max: kReaderHoldSpeedMax,
          divisions: 55,
          value: speed.clamp(kReaderHoldSpeedMin, kReaderHoldSpeedMax),
          onChanged: (double v) {
            final double snapped = ((v * 20.0).round() / 20.0).clamp(
              kReaderHoldSpeedMin,
              kReaderHoldSpeedMax,
            );
            updateParam(ReaderTouchParamKeys.speed, snapped);
          },
        ),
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
                  updateParam(ReaderTouchParamKeys.dragModulatesSpeed, v),
            ),
          ],
        ),
      ];

    case ReaderTouchAction.audiobookScrubSeek:
      final int? customSec = draft.scrubSeekCustomSecondsParam;
      final bool isCustom = customSec != null;
      final double sens = draft.continuousSensitivityParam;
      return <Widget>[
        const SizedBox(height: 14),
        Text(t.video_touch_param_scrub_sensitivity, style: labelStyle),
        const SizedBox(height: 6),
        adaptiveSegmentedButton<bool>(
          context: context,
          segments: <ButtonSegment<bool>>[
            ButtonSegment<bool>(
              value: false,
              label: Text(t.reader_touch_param_scrub_mode_auto),
            ),
            ButtonSegment<bool>(
              value: true,
              label: Text(t.reader_touch_param_scrub_mode_custom),
            ),
          ],
          selected: <bool>{isCustom},
          onSelectionChanged: (Set<bool> s) {
            if (s.isEmpty) return;
            if (s.first) {
              updateParam(ReaderTouchParamKeys.seconds, customSec ?? 90);
            } else {
              final Map<String, Object?> p = Map<String, Object?>.of(
                draft.params,
              )..remove(ReaderTouchParamKeys.seconds);
              replaceParams(p);
            }
          },
        ),
        const SizedBox(height: 10),
        if (isCustom) ...<Widget>[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(t.video_touch_param_scrub_custom_seconds, style: labelStyle),
              Text('${customSec}s'),
            ],
          ),
          FushiSlider(
            key: const ValueKey<String>('reader-advanced-scrub-custom-slider'),
            min: 15,
            max: 600,
            divisions: 117,
            value: customSec.toDouble().clamp(15, 600),
            onChanged: (double v) =>
                updateParam(ReaderTouchParamKeys.seconds, v.round()),
          ),
        ] else ...<Widget>[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(t.video_touch_param_scrub_sensitivity, style: labelStyle),
              Text('${sens.toStringAsFixed(1)}×'),
            ],
          ),
          FushiSlider(
            key: const ValueKey<String>(
              'reader-advanced-scrub-sensitivity-slider',
            ),
            min: 0.5,
            max: 2.5,
            divisions: 20,
            value: sens.clamp(0.5, 2.5),
            onChanged: (double v) => updateParam(
              ReaderTouchParamKeys.sensitivity,
              (v * 10.0).round() / 10.0,
            ),
          ),
        ],
        _buildInvertDirectionRow(context, draft, updateParam),
      ];

    case ReaderTouchAction.adjustBrightness:
    case ReaderTouchAction.adjustAudiobookVolume:
      final double dp = touchSensitivityToDp(draft.continuousSensitivityParam);
      return <Widget>[
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text(t.video_touch_param_range_dp, style: labelStyle),
            Text('${dp.round()} dp'),
          ],
        ),
        FushiSlider(
          key: const ValueKey<String>('touch-advanced-range-dp-slider'),
          min: kTouchMinVerticalRangeDp,
          max: kTouchMaxVerticalRangeDp,
          divisions: 26,
          value: dp.clamp(kTouchMinVerticalRangeDp, kTouchMaxVerticalRangeDp),
          onChanged: (double v) => updateParam(
            ReaderTouchParamKeys.sensitivity,
            touchDpToSensitivity(v),
          ),
        ),
        _buildInvertDirectionRow(context, draft, updateParam),
      ];

    case ReaderTouchAction.scrubSpeed:
      final double sens = draft.continuousSensitivityParam;
      return <Widget>[
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text(t.video_touch_param_scrub_sensitivity, style: labelStyle),
            Text('${sens.toStringAsFixed(1)}×'),
          ],
        ),
        FushiSlider(
          key: const ValueKey<String>(
            'reader-advanced-speed-sensitivity-slider',
          ),
          min: 0.5,
          max: 2.5,
          divisions: 20,
          value: sens.clamp(0.5, 2.5),
          onChanged: (double v) => updateParam(
            ReaderTouchParamKeys.sensitivity,
            (v * 10.0).round() / 10.0,
          ),
        ),
        _buildInvertDirectionRow(context, draft, updateParam),
      ];

    case ReaderTouchAction.previousPage:
    case ReaderTouchAction.nextPage:
      return <Widget>[
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    t.reader_touch_param_respects_rtl,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  Text(
                    t.reader_touch_param_respects_rtl_hint,
                    style: Theme.of(
                      context,
                    ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            FushiSwitch(
              key: const ValueKey<String>(
                'reader-advanced-respects-rtl-switch',
              ),
              value: draft.respectsRtlParam,
              onChanged: (bool v) =>
                  updateParam(ReaderTouchParamKeys.respectsRtl, v),
            ),
          ],
        ),
      ];

    case ReaderTouchAction.swipeToLookup:
      return buildSharedSwipeLookupParams(
        context: context,
        cs: cs,
        params: draft.params,
        updateParam: updateParam,
        copy: SwipeLookupAdvancedCopy.reader(),
        extraWidgets: _buildReaderSwipeLookupExtras(
          context,
          cs,
          draft,
          updateParam,
        ),
      );

    default:
      return const <Widget>[];
  }
}

List<Widget> _buildReaderSwipeLookupExtras(
  BuildContext context,
  ColorScheme cs,
  ReaderTouchGesture draft,
  void Function(String key, Object? value) updateParam,
) {
  final TextTheme tt = Theme.of(context).textTheme;
  final TextStyle? labelStyle = tt.labelMedium?.copyWith(
    color: cs.onSurfaceVariant,
  );
  final TextStyle? descStyle = tt.bodySmall?.copyWith(
    color: cs.onSurfaceVariant,
  );
  final SwipeLookupSettings s = draft.swipeLookupSettingsParam;
  final bool showAutoScrollOnPeek =
      !s.edgeNavigation ||
      s.edgeNavigationMode == SwipeLookupEdgeNavigationMode.peek;

  return <Widget>[
    const SizedBox(height: 14),
    Text(t.reader_touch_param_swipe_offscreen_source, style: labelStyle),
    const SizedBox(height: 6),
    FushiDropdownButton<SwipeLookupOffscreenSource>(
      key: const ValueKey<String>('reader-swipe-offscreen-source'),
      isExpanded: true,
      value: s.offscreenSource,
      items: <DropdownMenuItem<SwipeLookupOffscreenSource>>[
        for (final SwipeLookupOffscreenSource source
            in SwipeLookupOffscreenSource.values)
          DropdownMenuItem<SwipeLookupOffscreenSource>(
            value: source,
            child: Text(
              readerSwipeLookupOffscreenSourceLabel(source),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: (SwipeLookupOffscreenSource? next) {
        if (next != null) {
          updateParam(ReaderTouchParamKeys.offscreenSource, next.wire);
        }
      },
    ),
    const SizedBox(height: 4),
    Text(
      readerSwipeLookupOffscreenSourceDescription(s.offscreenSource),
      style: descStyle,
    ),
    if (showAutoScrollOnPeek) ...<Widget>[
      const SizedBox(height: 12),
      Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  t.reader_touch_param_swipe_auto_scroll_peek,
                  style: tt.bodyMedium,
                ),
                Text(
                  t.reader_touch_param_swipe_auto_scroll_peek_desc,
                  style: descStyle,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FushiSwitch(
            key: const ValueKey<String>('reader-swipe-auto-scroll-peek'),
            value: s.autoScrollOnPeek,
            onChanged: (bool v) =>
                updateParam(ReaderTouchParamKeys.autoScrollOnPeek, v),
          ),
        ],
      ),
    ],
    const SizedBox(height: 12),
    Text(t.reader_touch_param_swipe_strip_position, style: labelStyle),
    const SizedBox(height: 6),
    KeyedSubtree(
      key: const ValueKey<String>('reader-swipe-strip-position'),
      child: adaptiveSegmentedButton<SwipeLookupFloatingStripPosition>(
        context: context,
        segments: <ButtonSegment<SwipeLookupFloatingStripPosition>>[
          for (final SwipeLookupFloatingStripPosition pos
              in SwipeLookupFloatingStripPosition.values)
            ButtonSegment<SwipeLookupFloatingStripPosition>(
              value: pos,
              label: Text(readerSwipeLookupFloatingStripPositionLabel(pos)),
            ),
        ],
        selected: <SwipeLookupFloatingStripPosition>{s.floatingStripPosition},
        onSelectionChanged: (Set<SwipeLookupFloatingStripPosition> next) {
          if (next.isNotEmpty) {
            updateParam(
              ReaderTouchParamKeys.floatingStripPosition,
              next.first.wire,
            );
          }
        },
      ),
    ),
    const SizedBox(height: 4),
    Text(t.reader_touch_param_swipe_strip_position_desc, style: descStyle),
    const SizedBox(height: 12),
    Row(
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                t.reader_touch_param_swipe_fallback_visible,
                style: tt.bodyMedium,
              ),
              Text(
                t.reader_touch_param_swipe_fallback_visible_desc,
                style: descStyle,
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        FushiSwitch(
          key: const ValueKey<String>('reader-swipe-fallback-visible'),
          value: s.fallbackToVisibleSentence,
          onChanged: (bool v) =>
              updateParam(ReaderTouchParamKeys.fallbackToVisibleSentence, v),
        ),
      ],
    ),
  ];
}

Widget _buildInvertDirectionRow(
  BuildContext context,
  ReaderTouchGesture draft,
  void Function(String key, Object? value) updateParam,
) => Row(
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
          updateParam(ReaderTouchParamKeys.invertDirection, v),
    ),
  ],
);

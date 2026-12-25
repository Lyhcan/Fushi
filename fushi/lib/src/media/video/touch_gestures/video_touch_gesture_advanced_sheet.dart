import 'package:material_ui/material_ui.dart';

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_area_editor.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_labels.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_preview.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gestures.dart';
import 'package:fushi/src/media/video/video_horizontal_seek_gesture.dart';
import 'package:fushi/src/media/video/video_swipe_lookup_overlay_state.dart';
import 'package:fushi/src/utils/adaptive/adaptive_widgets.dart';
import 'package:fushi/src/utils/components/fushi_inline_notice.dart';
import 'package:fushi/src/utils/components/fushi_m3e_overlays.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_buttons.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_overlays.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_toggles.dart';
import 'package:fushi/src/utils/components/glass/fushi_icon.dart';
import 'package:fushi/src/utils/fushi_icons.dart';
import 'package:fushi/src/utils/misc/playback_speed.dart'
    show kVideoPlaybackSpeedMax, kVideoPlaybackSpeedMin, snapVideoPlaybackSpeed;
import 'package:fushi/src/utils/misc/show_app_dialog.dart';

/// Outcome returned from [showVideoTouchGestureAdvancedDialog].
sealed class VideoTouchAdvancedDialogResult {
  const VideoTouchAdvancedDialogResult();
}

/// User confirmed saving the gesture (new draft or edited existing gesture).
final class VideoTouchAdvancedSave extends VideoTouchAdvancedDialogResult {
  const VideoTouchAdvancedSave({
    required this.gesture,
    required this.scope,
    this.disableConflicting = const <VideoTouchGestureRef>[],
  });

  final VideoTouchGesture gesture;
  final VideoTouchGestureScope scope;
  final List<VideoTouchGestureRef> disableConflicting;
}

/// User requested editing the gesture's area in the Visual Area Editor.
final class VideoTouchAdvancedEditArea extends VideoTouchAdvancedDialogResult {
  const VideoTouchAdvancedEditArea({
    required this.gesture,
    required this.scope,
    required this.disableConflicting,
  });

  final VideoTouchGesture gesture;
  final VideoTouchGestureScope scope;
  final List<VideoTouchGestureRef> disableConflicting;
}

/// User requested duplicating the gesture.
final class VideoTouchAdvancedDuplicate extends VideoTouchAdvancedDialogResult {
  const VideoTouchAdvancedDuplicate();
}

/// User confirmed deleting the gesture.
final class VideoTouchAdvancedDelete extends VideoTouchAdvancedDialogResult {
  const VideoTouchAdvancedDelete();
}

/// Opens the advanced configuration dialog for a new draft or existing gesture.
///
/// For new drafts ([isNewDraft] == `true`), nothing is saved to `config` until
/// the user explicitly presses **Save** (Refinement 1: zero junk cards).
Future<VideoTouchAdvancedDialogResult?> showVideoTouchGestureAdvancedDialog({
  required BuildContext context,
  required VideoTouchGestureConfig config,
  required String profileId,
  required VideoTouchOrientation orientation,
  required VideoTouchGesture gesture,
  required VideoTouchGestureScope scope,
  required VideoTouchPlatform platform,
  required bool isNewDraft,
  List<VideoTouchGestureRef> initialDisableConflicting =
      const <VideoTouchGestureRef>[],
}) {
  return showAppDialog<VideoTouchAdvancedDialogResult>(
    context: context,
    builder: (BuildContext dialogContext) => _VideoTouchGestureAdvancedDialog(
      config: config,
      profileId: profileId,
      orientation: orientation,
      initialGesture: gesture,
      initialScope: scope,
      platform: platform,
      isNewDraft: isNewDraft,
      initialDisableConflicting: initialDisableConflicting,
    ),
  );
}

class _VideoTouchGestureAdvancedDialog extends StatefulWidget {
  const _VideoTouchGestureAdvancedDialog({
    required this.config,
    required this.profileId,
    required this.orientation,
    required this.initialGesture,
    required this.initialScope,
    required this.platform,
    required this.isNewDraft,
    required this.initialDisableConflicting,
  });

  final VideoTouchGestureConfig config;
  final String profileId;
  final VideoTouchOrientation orientation;
  final VideoTouchGesture initialGesture;
  final VideoTouchGestureScope initialScope;
  final VideoTouchPlatform platform;
  final bool isNewDraft;
  final List<VideoTouchGestureRef> initialDisableConflicting;

  @override
  State<_VideoTouchGestureAdvancedDialog> createState() =>
      _VideoTouchGestureAdvancedDialogState();
}

class _VideoTouchGestureAdvancedDialogState
    extends State<_VideoTouchGestureAdvancedDialog> {
  late VideoTouchGesture _draft = widget.initialGesture;
  late VideoTouchGestureScope _scope = widget.initialScope;
  late final List<VideoTouchGestureRef> _disableConflicting =
      widget.initialDisableConflicting;

  VideoTouchGestureConfig _configWithDraft() {
    if (_scope == VideoTouchGestureScope.global) {
      final bool exists = widget.config.globalGestures
          .gesturesFor(widget.orientation)
          .any((VideoTouchGesture g) => g.id == _draft.id);
      return exists
          ? widget.config.updateGlobalGesture(
              orientation: widget.orientation,
              gesture: _draft,
            )
          : widget.config.addGlobalGesture(
              orientation: widget.orientation,
              gesture: _draft,
            );
    }
    final bool exists =
        widget.config
            .profileById(widget.profileId)
            ?.gesturesFor(widget.orientation)
            .any((VideoTouchGesture g) => g.id == _draft.id) ??
        false;
    return exists
        ? widget.config.updateGesture(
            profileId: widget.profileId,
            orientation: widget.orientation,
            gesture: _draft,
          )
        : widget.config.addGesture(
            profileId: widget.profileId,
            orientation: widget.orientation,
            gesture: _draft,
          );
  }

  void _setTrigger(VideoTouchTrigger trigger) {
    final VideoTouchAction nextAction =
        isTriggerCompatibleWithAction(trigger, _draft.action) &&
            !_draft.action.isReservedFutureAction
        ? _draft.action
        : defaultVideoTouchActionFor(trigger);
    setState(() {
      _draft = _draft.copyWith(
        trigger: trigger,
        action: nextAction,
        params: nextAction == _draft.action
            ? _draft.params
            : _defaultParamsFor(nextAction),
      );
    });
  }

  void _setAction(VideoTouchAction action) {
    if (action == _draft.action) return;
    setState(() {
      _draft = _draft.copyWith(
        action: action,
        params: _defaultParamsFor(action),
      );
    });
  }

  Map<String, Object?> _defaultParamsFor(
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

  void _updateParam(String key, Object? value) {
    final Map<String, Object?> next = Map<String, Object?>.of(_draft.params);
    if (value == null) {
      next.remove(key);
    } else {
      next[key] = value;
    }
    setState(() => _draft = _draft.copyWith(params: next));
  }

  void _openAreaEditor() {
    Navigator.of(context).pop(
      VideoTouchAdvancedEditArea(
        gesture: _draft,
        scope: _scope,
        disableConflicting: _disableConflicting,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final List<VideoTouchAction> selectableActions =
        videoTouchSelectableActionsFor(_draft.trigger);
    final VideoTouchGestureConfig previewConfig = _configWithDraft();
    final List<VideoTouchGestureDiagnostic> globalConflicts =
        _scope == VideoTouchGestureScope.global
        ? VideoTouchGestureDiagnostics.analyzeGlobalGestureAcrossAllProfiles(
            config: previewConfig,
            orientation: widget.orientation,
            platform: widget.platform,
            focusGlobalGestureId: _draft.id,
          ).where((VideoTouchGestureDiagnostic d) => d.isError).toList()
        : const <VideoTouchGestureDiagnostic>[];

    final bool hasCurrentDanglingProfile =
        _draft.action == VideoTouchAction.switchGestureProfile &&
        _draft.switchProfileModeParam == VideoTouchSwitchProfileMode.specific &&
        (_draft.targetProfileIdParam == null ||
            widget.config.profileById(_draft.targetProfileIdParam!) == null);

    final VideoTouchPlatformUnavailableReason? unavailableReason =
        videoTouchActionUnavailableReason(_draft.action, widget.platform);

    return FushiAlertDialog(
      title: Text(
        widget.isNewDraft
            ? t.video_touch_new_gesture_title
            : t.video_touch_advanced_title,
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // Compact preview + quick Edit Area button.
            Row(
              children: <Widget>[
                VideoTouchGestureAreaPreview(
                  area: _draft.area,
                  orientation: widget.orientation,
                  isGlobal: _scope == VideoTouchGestureScope.global,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FushiFilledButton.tonalIcon(
                    key: const ValueKey<String>('touch-advanced-edit-area'),
                    icon: const FushiIcon(FushiIcons.gridView, size: 18),
                    label: Text(t.video_touch_action_edit_area),
                    onPressed: _openAreaEditor,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Trigger selector (grouped Discrete / Continuous / Hold & Release).
            Text(
              t.video_touch_field_trigger,
              style: Theme.of(
                context,
              ).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 6),
            FushiDropdownButton<VideoTouchTrigger>(
              key: const ValueKey<String>('touch-advanced-trigger'),
              isExpanded: true,
              value: _draft.trigger,
              items: _buildGroupedTriggerItems(context),
              onChanged: (VideoTouchTrigger? value) {
                if (value != null) _setTrigger(value);
              },
            ),
            const SizedBox(height: 14),

            // Action selector (filtered by compatibility, hiding swipeToLookup).
            Text(
              t.video_touch_field_action,
              style: Theme.of(
                context,
              ).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 6),
            FushiDropdownButton<VideoTouchAction>(
              key: const ValueKey<String>('touch-advanced-action'),
              isExpanded: true,
              value: selectableActions.contains(_draft.action)
                  ? _draft.action
                  : selectableActions.first,
              items: _buildGroupedActionItems(context, selectableActions),
              onChanged: (VideoTouchAction? value) {
                if (value != null) _setAction(value);
              },
            ),

            if (unavailableReason != null) ...<Widget>[
              const SizedBox(height: 10),
              FushiInlineNotice(
                severity: FushiNoticeSeverity.warning,
                icon: FushiIcons.warning,
                message: t.video_touch_warning_platform_unavailable,
              ),
            ],

            // Contextual parameters for current action/trigger.
            ..._buildContextualParams(
              context,
              danglingTarget: hasCurrentDanglingProfile,
            ),

            const SizedBox(height: 12),
            // Active in all profiles (Global scope) switch.
            Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        t.video_touch_field_global,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      Text(
                        t.video_touch_field_global_hint,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                FushiSwitch(
                  key: const ValueKey<String>('touch-advanced-global-switch'),
                  value: _scope == VideoTouchGestureScope.global,
                  onChanged: (bool global) => setState(
                    () => _scope = global
                        ? VideoTouchGestureScope.global
                        : VideoTouchGestureScope.profile,
                  ),
                ),
              ],
            ),

            if (globalConflicts.isNotEmpty) ...<Widget>[
              const SizedBox(height: 10),
              FushiInlineNotice(
                key: const ValueKey<String>('touch-advanced-global-conflict'),
                severity: FushiNoticeSeverity.error,
                icon: FushiIcons.error,
                message: globalConflicts
                    .take(3)
                    .map(
                      (VideoTouchGestureDiagnostic d) =>
                          videoTouchDiagnosticMessage(
                            d,
                            previewConfig,
                            focusGestureId: _draft.id,
                            includeProfileName: true,
                          ),
                    )
                    .join('\n'),
              ),
            ],

            if (!widget.isNewDraft) ...<Widget>[
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  FushiOutlinedButton.icon(
                    key: const ValueKey<String>('touch-advanced-duplicate'),
                    icon: const FushiIcon(FushiIcons.copy, size: 18),
                    label: Text(t.video_touch_action_duplicate),
                    onPressed: () => Navigator.of(
                      context,
                    ).pop(const VideoTouchAdvancedDuplicate()),
                  ),
                  FushiTextButton.icon(
                    key: const ValueKey<String>('touch-advanced-delete'),
                    icon: FushiIcon(
                      FushiIcons.delete,
                      size: 18,
                      color: cs.error,
                    ),
                    label: Text(
                      t.video_touch_action_delete,
                      style: TextStyle(color: cs.error),
                    ),
                    onPressed: () async {
                      final bool ok = await showFushiConfirmDialog(
                        context: context,
                        title: t.video_touch_action_delete,
                        message: t.video_touch_delete_gesture_confirm,
                        confirmLabel: t.video_touch_action_delete,
                        destructive: true,
                        icon: FushiIcons.delete,
                      );
                      if (ok && context.mounted) {
                        Navigator.of(
                          context,
                        ).pop(const VideoTouchAdvancedDelete());
                      }
                    },
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        FushiTextButton(
          key: const ValueKey<String>('touch-advanced-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(t.cancel),
        ),
        FushiFilledButton(
          key: const ValueKey<String>('touch-advanced-save'),
          onPressed: () => Navigator.of(context).pop(
            VideoTouchAdvancedSave(
              gesture: _draft,
              scope: _scope,
              disableConflicting: _disableConflicting,
            ),
          ),
          child: Text(t.dialog_save),
        ),
      ],
    );
  }

  List<DropdownMenuItem<VideoTouchTrigger>> _buildGroupedTriggerItems(
    BuildContext context,
  ) {
    final Color muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final List<DropdownMenuItem<VideoTouchTrigger>> items =
        <DropdownMenuItem<VideoTouchTrigger>>[];
    for (final VideoTouchTriggerKind kind in VideoTouchTriggerKind.values) {
      final List<VideoTouchTrigger> group = VideoTouchTrigger.values
          .where((VideoTouchTrigger tr) => tr.kind == kind)
          .toList(growable: false);
      if (group.isEmpty) continue;
      items.add(
        DropdownMenuItem<VideoTouchTrigger>(
          enabled: false,
          child: Text(
            videoTouchTriggerKindLabel(kind),
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: muted,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      );
      for (final VideoTouchTrigger tr in group) {
        items.add(
          DropdownMenuItem<VideoTouchTrigger>(
            value: tr,
            child: Row(
              children: <Widget>[
                FushiIcon(videoTouchTriggerIcon(tr), size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    videoTouchTriggerLabel(tr),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        );
      }
    }
    return items;
  }

  List<DropdownMenuItem<VideoTouchAction>> _buildGroupedActionItems(
    BuildContext context,
    List<VideoTouchAction> selectable,
  ) {
    final Color muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final List<DropdownMenuItem<VideoTouchAction>> items =
        <DropdownMenuItem<VideoTouchAction>>[];
    final Set<VideoTouchActionCategory> seenCategories =
        <VideoTouchActionCategory>{};
    for (final VideoTouchAction action in selectable) {
      if (seenCategories.add(action.category)) {
        items.add(
          DropdownMenuItem<VideoTouchAction>(
            enabled: false,
            child: Text(
              videoTouchActionCategoryLabel(action.category),
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: muted,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        );
      }
      items.add(
        DropdownMenuItem<VideoTouchAction>(
          value: action,
          child: Text(
            videoTouchActionLabel(action),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      );
    }
    return items;
  }

  List<Widget> _buildContextualParams(
    BuildContext context, {
    required bool danglingTarget,
  }) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final List<Widget> widgets = <Widget>[];

    switch (_draft.action) {
      case VideoTouchAction.switchGestureProfile:
        final VideoTouchSwitchProfileMode mode = _draft.switchProfileModeParam;
        final String? targetId = _draft.targetProfileIdParam;
        final bool targetExists =
            targetId != null && widget.config.profileById(targetId) != null;
        widgets.addAll(<Widget>[
          const SizedBox(height: 14),
          Text(
            t.video_touch_param_profile_mode,
            style: Theme.of(
              context,
            ).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 6),
          adaptiveSegmentedButton<VideoTouchSwitchProfileMode>(
            context: context,
            segments: <ButtonSegment<VideoTouchSwitchProfileMode>>[
              ButtonSegment<VideoTouchSwitchProfileMode>(
                value: VideoTouchSwitchProfileMode.cycle,
                label: Text(t.video_touch_param_profile_cycle),
              ),
              ButtonSegment<VideoTouchSwitchProfileMode>(
                value: VideoTouchSwitchProfileMode.specific,
                label: Text(t.video_touch_param_profile_specific),
              ),
            ],
            selected: <VideoTouchSwitchProfileMode>{mode},
            onSelectionChanged: (Set<VideoTouchSwitchProfileMode> s) {
              if (s.isEmpty) return;
              final VideoTouchSwitchProfileMode next = s.first;
              _updateParam(VideoTouchParamKeys.mode, next.wire);
              if (next == VideoTouchSwitchProfileMode.specific &&
                  !targetExists) {
                _updateParam(
                  VideoTouchParamKeys.targetProfileId,
                  widget.config.profiles.first.id,
                );
              }
            },
          ),
          if (mode == VideoTouchSwitchProfileMode.specific) ...<Widget>[
            const SizedBox(height: 10),
            Text(
              t.video_touch_param_target_profile,
              style: Theme.of(
                context,
              ).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 4),
            FushiDropdownButton<String>(
              key: const ValueKey<String>('touch-advanced-target-profile'),
              isExpanded: true,
              value: targetExists ? targetId : null,
              hint: Text(t.video_touch_warning_dangling_profile),
              items: <DropdownMenuItem<String>>[
                for (final VideoTouchGestureProfile p in widget.config.profiles)
                  DropdownMenuItem<String>(value: p.id, child: Text(p.name)),
              ],
              onChanged: (String? id) {
                if (id != null) {
                  _updateParam(VideoTouchParamKeys.targetProfileId, id);
                }
              },
            ),
            if (danglingTarget) ...<Widget>[
              const SizedBox(height: 6),
              FushiInlineNotice(
                severity: FushiNoticeSeverity.warning,
                icon: FushiIcons.warning,
                message: t.video_touch_warning_dangling_profile,
              ),
            ],
          ],
        ]);

      case VideoTouchAction.temporarySpeed:
      case VideoTouchAction.setSpeedPreset:
        final double speed = _draft.holdSpeedParam;
        final bool isHold = _draft.action == VideoTouchAction.temporarySpeed;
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
            onChanged: (double v) => _updateParam(
              VideoTouchParamKeys.speed,
              snapVideoPlaybackSpeed(v),
            ),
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
                  value: _draft.dragModulatesSpeedParam,
                  onChanged: (bool v) =>
                      _updateParam(VideoTouchParamKeys.dragModulatesSpeed, v),
                ),
              ],
            ),
        ]);

      case VideoTouchAction.seekBackward:
      case VideoTouchAction.seekForward:
        final int? customSeconds = _draft.seekSecondsParam;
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
                    _updateParam(VideoTouchParamKeys.seconds, v ? null : 5),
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
                  _updateParam(VideoTouchParamKeys.seconds, v.round()),
            ),
          ],
        ]);

      case VideoTouchAction.scrubSeek:
        final int? customSec = _draft.scrubSeekCustomSecondsParam;
        final String mode = customSec != null
            ? 'custom'
            : _draft.dragSeekSensitivityParam.name;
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
                _updateParam(VideoTouchParamKeys.seconds, customSec ?? 90);
              } else {
                final Map<String, Object?> p = Map<String, Object?>.of(
                  _draft.params,
                )..remove(VideoTouchParamKeys.seconds);
                p[VideoTouchParamKeys.sensitivity] = next;
                setState(() => _draft = _draft.copyWith(params: p));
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
                  _updateParam(VideoTouchParamKeys.seconds, v.round()),
            ),
          ],
        ]);

      case VideoTouchAction.adjustVolume:
      case VideoTouchAction.adjustBrightness:
        final double dp = videoTouchSensitivityToDp(
          _draft.continuousSensitivityParam,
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
            onChanged: (double v) => _updateParam(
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
                value: _draft.invertDirectionParam,
                onChanged: (bool v) =>
                    _updateParam(VideoTouchParamKeys.invertDirection, v),
              ),
            ],
          ),
        ]);

      case VideoTouchAction.scrubSpeed:
        final double sens = _draft.continuousSensitivityParam;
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
                _updateParam(VideoTouchParamKeys.sensitivity, v),
          ),
        ]);

      case VideoTouchAction.swipeToLookup:
        widgets.addAll(_buildSwipeLookupParams(context, cs));

      default:
        break;
    }

    return widgets;
  }

  List<Widget> _buildSwipeLookupParams(BuildContext context, ColorScheme cs) {
    final TextStyle? sectionLabel = Theme.of(
      context,
    ).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant);
    final bool autoPause = _draft.swipeLookupAutoPauseParam;
    final VideoSwipeLookupStartMode startMode =
        _draft.swipeLookupStartModeParam;
    final double sensitivity = _draft.swipeLookupSensitivityParam;
    final VideoSwipeLookupSpeedCurve speedCurve =
        _draft.swipeLookupSpeedCurveParam;
    final bool invertDirection = _draft.invertDirectionParam;
    final bool edgeNav = _draft.swipeLookupEdgeNavigationParam;
    final VideoSwipeLookupEdgeNavigationMode edgeMode =
        _draft.swipeLookupEdgeNavigationModeParam;
    final double edgeResistance = _draft.swipeLookupEdgeResistanceDpParam;
    final double cancelThreshold = _draft.swipeLookupCancelThresholdDpParam;
    final VideoSwipeLookupHighlightStyle style =
        _draft.swipeLookupHighlightStyleParam;
    final VideoSwipeLookupHighlightColor colorToken =
        _draft.swipeLookupHighlightColorParam;
    final bool showPeekBadge = _draft.swipeLookupShowPeekOffsetBadgeParam;
    final bool showEdgeIndicator = _draft.swipeLookupShowEdgeIndicatorParam;
    final bool showCancelPill = _draft.swipeLookupShowCancelPillParam;
    final bool hapticWord = _draft.swipeLookupHapticOnWordParam;
    final bool hapticEdge = _draft.swipeLookupHapticOnEdgeAndCancelParam;

    final Color resolvedColor = resolveVideoSwipeLookupHighlightColor(
      colorToken,
      cs,
    );

    return <Widget>[
      const SizedBox(height: 14),
      _SwipeLookupHighlightPreview(style: style, color: resolvedColor),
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
            _updateParam(VideoTouchParamKeys.highlightStyle, s.first.wire);
          }
        },
      ),
      const SizedBox(height: 12),
      Text(t.video_touch_param_swipe_highlight_color, style: sectionLabel),
      const SizedBox(height: 8),
      Wrap(
        spacing: 10,
        runSpacing: 8,
        children: <Widget>[
          for (final VideoSwipeLookupHighlightColor c
              in VideoSwipeLookupHighlightColor.values)
            _SwipeLookupColorSwatch(
              key: ValueKey<String>('touch-swipe-color-${c.wire}'),
              color: resolveVideoSwipeLookupHighlightColor(c, cs),
              label: videoSwipeLookupHighlightColorLabel(c),
              selected: c == colorToken,
              onTap: () =>
                  _updateParam(VideoTouchParamKeys.highlightColor, c.wire),
            ),
        ],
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
                _updateParam(VideoTouchParamKeys.autoPauseOnStart, v),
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
            _updateParam(VideoTouchParamKeys.startMode, s.first.wire);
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
        onChanged: (double v) => _updateParam(
          VideoTouchParamKeys.sensitivity,
          (v * 10).round() / 10,
        ),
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
            _updateParam(VideoTouchParamKeys.speedCurve, s.first.wire);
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
                _updateParam(VideoTouchParamKeys.invertDirection, v),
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
                _updateParam(VideoTouchParamKeys.edgeNavigation, v),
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
                _updateParam(
                  VideoTouchParamKeys.edgeNavigationMode,
                  s.first.wire,
                );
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
                    _updateParam(VideoTouchParamKeys.showPeekOffsetBadge, v),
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
                  _updateParam(VideoTouchParamKeys.showEdgeIndicator, v),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text(
              t.video_touch_param_swipe_edge_resistance,
              style: sectionLabel,
            ),
            Text('${edgeResistance.round()} dp'),
          ],
        ),
        FushiSlider(
          key: const ValueKey<String>('touch-swipe-edge-resistance'),
          min: 24,
          max: 120,
          divisions: 24,
          value: edgeResistance.clamp(24, 120),
          onChanged: (double v) => _updateParam(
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
        onChanged: (double v) => _updateParam(
          VideoTouchParamKeys.cancelThresholdDp,
          v.roundToDouble(),
        ),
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
                _updateParam(VideoTouchParamKeys.showCancelPill, v),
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
                _updateParam(VideoTouchParamKeys.hapticOnWord, v),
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
                _updateParam(VideoTouchParamKeys.hapticOnEdgeAndCancel, v),
          ),
        ],
      ),
    ];
  }
}

class _SwipeLookupColorSwatch extends StatelessWidget {
  const _SwipeLookupColorSwatch({
    super.key,
    required this.color,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final Color color;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final Color checkColor = color.computeLuminance() > 0.5
        ? const Color(0xFF121212)
        : const Color(0xFFFFFFFF);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Tooltip(
        message: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox(
            width: 36,
            height: 36,
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color,
                border: Border.all(
                  color: selected ? cs.onSurface : cs.outlineVariant,
                  width: selected ? 2.5 : 1.0,
                ),
              ),
              child: selected
                  ? Center(
                      child: FushiIcon(
                        FushiIcons.check,
                        size: 18,
                        color: checkColor,
                      ),
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

class _SwipeLookupHighlightPreview extends StatelessWidget {
  const _SwipeLookupHighlightPreview({
    required this.style,
    required this.color,
  });

  final VideoSwipeLookupHighlightStyle style;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final bool isTextColor = style == VideoSwipeLookupHighlightStyle.textColor;
    return DecoratedBox(
      key: const ValueKey<String>('touch-swipe-highlight-preview'),
      decoration: BoxDecoration(
        color: const Color(0xFF181A20),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Text(
                "Don't ",
                style: TextStyle(
                  color: Color(0xFFFFFFFF),
                  fontSize: 18,
                  fontWeight: FontWeight.w500,
                ),
              ),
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
                  style: TextStyle(
                    color: isTextColor ? color : const Color(0xFFFFFFFF),
                    fontSize: 18,
                    fontWeight: isTextColor ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
              const Text(
                ' learning',
                style: TextStyle(
                  color: Color(0xFFFFFFFF),
                  fontSize: 18,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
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

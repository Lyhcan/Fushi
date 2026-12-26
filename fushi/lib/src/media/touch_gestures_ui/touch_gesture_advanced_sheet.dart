import 'package:material_ui/material_ui.dart';

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/touch_gestures/touch_gestures.dart';
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_area_preview.dart';
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_labels_shared.dart';
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_ui_types.dart';
import 'package:fushi/src/utils/adaptive/adaptive_widgets.dart';
import 'package:fushi/src/utils/components/fushi_inline_notice.dart';
import 'package:fushi/src/utils/components/fushi_m3e_overlays.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_buttons.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_overlays.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_toggles.dart';
import 'package:fushi/src/utils/components/glass/fushi_icon.dart';
import 'package:fushi/src/utils/fushi_icons.dart';
import 'package:fushi/src/utils/misc/show_app_dialog.dart';

/// Outcome returned from [showTouchGestureAdvancedDialog].
sealed class TouchAdvancedDialogResult<TAction> {
  const TouchAdvancedDialogResult();
}

/// User confirmed saving the gesture (new draft or edited existing gesture).
final class TouchAdvancedSave<TAction>
    extends TouchAdvancedDialogResult<TAction> {
  const TouchAdvancedSave({
    required this.gesture,
    required this.scope,
    this.disableConflicting = const <TouchGestureRef>[],
  });

  final TouchGesture<TAction> gesture;
  final TouchGestureScope scope;
  final List<TouchGestureRef> disableConflicting;
}

/// User requested editing the gesture's area in the Visual Area Editor.
final class TouchAdvancedEditArea<TAction>
    extends TouchAdvancedDialogResult<TAction> {
  const TouchAdvancedEditArea({
    required this.gesture,
    required this.scope,
    required this.disableConflicting,
  });

  final TouchGesture<TAction> gesture;
  final TouchGestureScope scope;
  final List<TouchGestureRef> disableConflicting;
}

/// User requested duplicating the gesture.
final class TouchAdvancedDuplicate<TAction>
    extends TouchAdvancedDialogResult<TAction> {
  const TouchAdvancedDuplicate();
}

/// User confirmed deleting the gesture.
final class TouchAdvancedDelete<TAction>
    extends TouchAdvancedDialogResult<TAction> {
  const TouchAdvancedDelete();
}

/// Opens the advanced configuration dialog for a new draft or existing gesture.
///
/// For new drafts ([isNewDraft] == `true`), nothing is saved until the user
/// explicitly presses **Save**.
Future<TouchAdvancedDialogResult<TAction>?>
showTouchGestureAdvancedDialog<TAction>({
  required BuildContext context,
  required TouchGestureConfigCore<TAction> core,
  required TouchGestureUiDelegate<TAction> delegate,
  required String profileId,
  required TouchOrientation orientation,
  required TouchGesture<TAction> gesture,
  required TouchGestureScope scope,
  required TouchPlatform platform,
  required bool isNewDraft,
  List<TouchGestureRef> initialDisableConflicting = const <TouchGestureRef>[],
}) {
  return showAppDialog<TouchAdvancedDialogResult<TAction>>(
    context: context,
    builder: (BuildContext _) => _TouchGestureAdvancedDialog<TAction>(
      core: core,
      delegate: delegate,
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

class _TouchGestureAdvancedDialog<TAction> extends StatefulWidget {
  const _TouchGestureAdvancedDialog({
    required this.core,
    required this.delegate,
    required this.profileId,
    required this.orientation,
    required this.initialGesture,
    required this.initialScope,
    required this.platform,
    required this.isNewDraft,
    required this.initialDisableConflicting,
  });

  final TouchGestureConfigCore<TAction> core;
  final TouchGestureUiDelegate<TAction> delegate;
  final String profileId;
  final TouchOrientation orientation;
  final TouchGesture<TAction> initialGesture;
  final TouchGestureScope initialScope;
  final TouchPlatform platform;
  final bool isNewDraft;
  final List<TouchGestureRef> initialDisableConflicting;

  @override
  State<_TouchGestureAdvancedDialog<TAction>> createState() =>
      _TouchGestureAdvancedDialogState<TAction>();
}

class _TouchGestureAdvancedDialogState<TAction>
    extends State<_TouchGestureAdvancedDialog<TAction>> {
  late TouchGesture<TAction> _draft = widget.initialGesture;
  late TouchGestureScope _scope = widget.initialScope;
  late final List<TouchGestureRef> _disableConflicting =
      widget.initialDisableConflicting;

  TouchGestureConfigCore<TAction> _coreWithDraft() {
    if (_scope == TouchGestureScope.global) {
      final bool exists = widget.core.globalGestures
          .gesturesFor(widget.orientation)
          .any((TouchGesture<TAction> g) => g.id == _draft.id);
      return exists
          ? widget.core.updateGlobalGesture(
              orientation: widget.orientation,
              gesture: _draft,
            )
          : widget.core.addGlobalGesture(
              orientation: widget.orientation,
              gesture: _draft,
            );
    }
    final bool exists =
        widget.core
            .profileById(widget.profileId)
            ?.gesturesFor(widget.orientation)
            .any((TouchGesture<TAction> g) => g.id == _draft.id) ??
        false;
    return exists
        ? widget.core.updateGesture(
            profileId: widget.profileId,
            orientation: widget.orientation,
            gesture: _draft,
          )
        : widget.core.addGesture(
            profileId: widget.profileId,
            orientation: widget.orientation,
            gesture: _draft,
          );
  }

  void _setTrigger(TouchTrigger trigger) {
    final TouchGestureUiDelegate<TAction> d = widget.delegate;
    final TAction nextAction =
        d.isTriggerCompatible(trigger, _draft.action) &&
            !d.isReservedFutureAction(_draft.action)
        ? _draft.action
        : d.defaultActionFor(trigger);
    setState(() {
      _draft = _draft.copyWith(
        trigger: trigger,
        action: nextAction,
        params: nextAction == _draft.action
            ? _draft.params
            : d.defaultParamsFor(nextAction),
      );
    });
  }

  void _setAction(TAction action) {
    if (action == _draft.action) return;
    setState(() {
      _draft = _draft.copyWith(
        action: action,
        params: widget.delegate.defaultParamsFor(action),
      );
    });
  }

  void _updateParam(String key, Object? value) {
    final Map<String, Object?> next = Map<String, Object?>.of(_draft.params);
    if (value == null) {
      next.remove(key);
    } else {
      next[key] = value;
    }
    setState(() => _draft = _draft.copyWith(params: next));
  }

  void _replaceParams(Map<String, Object?> nextParams) {
    setState(() => _draft = _draft.copyWith(params: nextParams));
  }

  void _openAreaEditor() {
    Navigator.of(context).pop(
      TouchAdvancedEditArea<TAction>(
        gesture: _draft,
        scope: _scope,
        disableConflicting: _disableConflicting,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final TouchGestureUiDelegate<TAction> delegate = widget.delegate;
    final List<TAction> selectableActions = delegate.selectableActionsFor(
      _draft.trigger,
    );
    final TouchGestureConfigCore<TAction> previewCore = _coreWithDraft();
    final List<TouchGestureDiagnostic<dynamic>> globalConflicts =
        _scope == TouchGestureScope.global
        ? delegate
              .analyzeGlobalGestureAcrossAllProfiles(
                core: previewCore,
                orientation: widget.orientation,
                platform: widget.platform,
                focusGlobalGestureId: _draft.id,
              )
              .where((TouchGestureDiagnostic<dynamic> d) => d.isError)
              .toList()
        : const <TouchGestureDiagnostic<dynamic>>[];

    final String? targetId = _readTargetProfileId(_draft.params);
    final bool hasCurrentDanglingProfile =
        delegate.isSwitchProfileAction(_draft.action) &&
        _readSwitchMode(_draft.params) == TouchSwitchProfileMode.specific &&
        (targetId == null || widget.core.profileById(targetId) == null);

    final bool unavailable = delegate.isActionUnavailableOnPlatform(
      _draft.action,
      widget.platform,
    );
    final Widget? actionNotice = delegate.buildActionNotice(
      context: context,
      action: _draft.action,
      platform: widget.platform,
    );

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
                TouchGestureAreaPreview(
                  area: _draft.area,
                  orientation: widget.orientation,
                  isGlobal: _scope == TouchGestureScope.global,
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
            FushiDropdownButton<TouchTrigger>(
              key: const ValueKey<String>('touch-advanced-trigger'),
              isExpanded: true,
              value: _draft.trigger,
              items: _buildGroupedTriggerItems(context),
              onChanged: (TouchTrigger? value) {
                if (value != null) _setTrigger(value);
              },
            ),
            const SizedBox(height: 14),

            // Action selector (filtered by compatibility).
            Text(
              t.video_touch_field_action,
              style: Theme.of(
                context,
              ).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 6),
            FushiDropdownButton<TAction>(
              key: const ValueKey<String>('touch-advanced-action'),
              isExpanded: true,
              value: selectableActions.contains(_draft.action)
                  ? _draft.action
                  : selectableActions.first,
              items: _buildGroupedActionItems(context, selectableActions),
              onChanged: (TAction? value) {
                if (value != null) _setAction(value);
              },
            ),

            if (unavailable) ...<Widget>[
              const SizedBox(height: 10),
              FushiInlineNotice(
                severity: FushiNoticeSeverity.warning,
                icon: FushiIcons.warning,
                message: t.video_touch_warning_platform_unavailable,
              ),
            ],

            if (actionNotice != null) ...<Widget>[
              const SizedBox(height: 10),
              actionNotice,
            ],

            // Contextual parameters for current action/trigger.
            ...delegate.buildContextualParams(
              context: context,
              core: widget.core,
              draft: _draft,
              danglingTarget: hasCurrentDanglingProfile,
              updateParam: _updateParam,
              replaceParams: _replaceParams,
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
                  value: _scope == TouchGestureScope.global,
                  onChanged: (bool global) => setState(
                    () => _scope = global
                        ? TouchGestureScope.global
                        : TouchGestureScope.profile,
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
                      (TouchGestureDiagnostic<dynamic> d) =>
                          delegate.diagnosticMessage(
                            d,
                            previewCore,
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
                    ).pop(TouchAdvancedDuplicate<TAction>()),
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
                        ).pop(TouchAdvancedDelete<TAction>());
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
            TouchAdvancedSave<TAction>(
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

  List<DropdownMenuItem<TouchTrigger>> _buildGroupedTriggerItems(
    BuildContext context,
  ) {
    final Color muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final List<DropdownMenuItem<TouchTrigger>> items =
        <DropdownMenuItem<TouchTrigger>>[];
    for (final TouchTriggerKind kind in TouchTriggerKind.values) {
      final List<TouchTrigger> group = TouchTrigger.values
          .where((TouchTrigger tr) => tr.kind == kind)
          .toList(growable: false);
      if (group.isEmpty) continue;
      items.add(
        DropdownMenuItem<TouchTrigger>(
          enabled: false,
          child: Text(
            touchTriggerKindLabel(kind),
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: muted,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      );
      for (final TouchTrigger tr in group) {
        items.add(
          DropdownMenuItem<TouchTrigger>(
            value: tr,
            child: Row(
              children: <Widget>[
                FushiIcon(touchTriggerIcon(tr), size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    touchTriggerLabel(tr),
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

  List<DropdownMenuItem<TAction>> _buildGroupedActionItems(
    BuildContext context,
    List<TAction> selectable,
  ) {
    final Color muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final TouchGestureUiDelegate<TAction> delegate = widget.delegate;
    final List<DropdownMenuItem<TAction>> items = <DropdownMenuItem<TAction>>[];
    final Set<Object> seenCategories = <Object>{};
    for (final TAction action in selectable) {
      final Object catKey = delegate.actionCategoryKey(action);
      if (seenCategories.add(catKey)) {
        items.add(
          DropdownMenuItem<TAction>(
            enabled: false,
            child: Text(
              delegate.actionCategoryLabel(action),
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: muted,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        );
      }
      items.add(
        DropdownMenuItem<TAction>(
          value: action,
          child: Text(
            delegate.actionLabel(action),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      );
    }
    return items;
  }

  static TouchSwitchProfileMode _readSwitchMode(Map<String, Object?> params) {
    final Object? raw = params['mode'];
    return TouchSwitchProfileMode.fromWire(raw is String ? raw : null);
  }

  static String? _readTargetProfileId(Map<String, Object?> params) {
    final Object? raw = params['targetProfileId'];
    if (raw is! String) return null;
    final String trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}

/// Shared parameter widget for `switchGestureProfile` (Cycle / Specific).
List<Widget> buildTouchSwitchProfileParams<TAction>({
  required BuildContext context,
  required TouchGestureConfigCore<TAction> core,
  required Map<String, Object?> params,
  required bool danglingTarget,
  required String modeKey,
  required String targetProfileIdKey,
  required void Function(String key, Object? value) updateParam,
}) {
  final ColorScheme cs = Theme.of(context).colorScheme;
  final Object? rawMode = params[modeKey];
  final TouchSwitchProfileMode mode = TouchSwitchProfileMode.fromWire(
    rawMode is String ? rawMode : null,
  );
  final Object? rawTarget = params[targetProfileIdKey];
  final String? targetId = rawTarget is String && rawTarget.trim().isNotEmpty
      ? rawTarget.trim()
      : null;
  final bool targetExists =
      targetId != null && core.profileById(targetId) != null;

  return <Widget>[
    const SizedBox(height: 14),
    Text(
      t.video_touch_param_profile_mode,
      style: Theme.of(
        context,
      ).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
    ),
    const SizedBox(height: 6),
    adaptiveSegmentedButton<TouchSwitchProfileMode>(
      context: context,
      segments: <ButtonSegment<TouchSwitchProfileMode>>[
        ButtonSegment<TouchSwitchProfileMode>(
          value: TouchSwitchProfileMode.cycle,
          label: Text(t.video_touch_param_profile_cycle),
        ),
        ButtonSegment<TouchSwitchProfileMode>(
          value: TouchSwitchProfileMode.specific,
          label: Text(t.video_touch_param_profile_specific),
        ),
      ],
      selected: <TouchSwitchProfileMode>{mode},
      onSelectionChanged: (Set<TouchSwitchProfileMode> s) {
        if (s.isEmpty) return;
        final TouchSwitchProfileMode next = s.first;
        updateParam(modeKey, next.wire);
        if (next == TouchSwitchProfileMode.specific && !targetExists) {
          updateParam(targetProfileIdKey, core.profiles.first.id);
        }
      },
    ),
    if (mode == TouchSwitchProfileMode.specific) ...<Widget>[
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
          for (final TouchGestureProfile<TAction> p in core.profiles)
            DropdownMenuItem<String>(value: p.id, child: Text(p.name)),
        ],
        onChanged: (String? id) {
          if (id != null) updateParam(targetProfileIdKey, id);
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
  ];
}

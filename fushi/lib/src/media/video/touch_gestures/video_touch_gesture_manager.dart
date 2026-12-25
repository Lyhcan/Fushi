import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_advanced_sheet.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_area_editor.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_labels.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_preview.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gestures.dart';
import 'package:fushi/src/media/video/video_subtitle_style.dart';
import 'package:fushi/src/utils/adaptive/adaptive_platform.dart';
import 'package:fushi/src/utils/adaptive/adaptive_widgets.dart';
import 'package:fushi/src/utils/components/fushi_inline_notice.dart';
import 'package:fushi/src/utils/components/fushi_press_scale.dart';
import 'package:fushi/src/utils/components/fushi_staggered_entrance.dart';
import 'package:fushi/src/utils/components/glass/fushi_apple_palette.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_buttons.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_inputs.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_overlays.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_toggles.dart';
import 'package:fushi/src/utils/components/glass/fushi_icon.dart';
import 'package:fushi/src/utils/components/fushi_m3e_overlays.dart';
import 'package:fushi/src/utils/fushi_icons.dart';
import 'package:fushi/src/utils/misc/show_app_dialog.dart';

/// Shared touch-gesture management view rendered both inside the player's
/// `Gestures` quick-settings tab and under `Settings → Video → Touch gestures`.
class VideoTouchGestureManager extends StatefulWidget {
  const VideoTouchGestureManager({
    super.key,
    required this.configListenable,
    required this.onConfigChanged,
    required this.subtitleStyle,
    this.initialOrientation,
    this.platform,
    this.onOpenAreaEditor,
  });

  final ValueListenable<VideoTouchGestureConfig> configListenable;
  final FutureOr<void> Function(VideoTouchGestureConfig next) onConfigChanged;
  final VideoSubtitleStyle subtitleStyle;
  final VideoTouchOrientation? initialOrientation;
  final VideoTouchPlatform? platform;

  /// Provided by the video player page to pause playback and open the live
  /// full-screen area editor over the paused video. When `null`, pushes a
  /// standalone fullscreen route showing a centered `16:9` / `9:16` frame.
  final Future<VideoTouchAreaEditorResult?> Function(
    VideoTouchAreaEditorRequest request,
  )?
  onOpenAreaEditor;

  @override
  State<VideoTouchGestureManager> createState() =>
      _VideoTouchGestureManagerState();
}

enum _ProfileMenuAction { create, rename, duplicate, duplicateMirrored, delete }

enum _OrientationMenuAction { copyToOther, loadDefaults, clearAll }

class _VideoTouchGestureManagerState extends State<VideoTouchGestureManager> {
  VideoTouchOrientation? _orientation;
  bool _engineExpanded = false;
  int _idSeq = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _orientation ??=
        widget.initialOrientation ??
        (MediaQuery.sizeOf(context).height > MediaQuery.sizeOf(context).width
            ? VideoTouchOrientation.portrait
            : VideoTouchOrientation.landscape);
  }

  VideoTouchPlatform get _platform =>
      widget.platform ??
      videoTouchPlatformFromTarget(Theme.of(context).platform);

  VideoTouchGestureConfig get _config => widget.configListenable.value;

  void _commit(VideoTouchGestureConfig next) {
    unawaited(Future<void>.value(widget.onConfigChanged(next)));
  }

  String _nextGestureId(VideoTouchOrientation orientation) {
    _idSeq++;
    return 'custom_${orientation.wire}_${DateTime.now().microsecondsSinceEpoch}_$_idSeq';
  }

  // ── Profile management ────────────────────────────────────────────────────

  Future<void> _handleProfileMenu(_ProfileMenuAction action) async {
    final VideoTouchGestureConfig config = _config;
    final VideoTouchGestureProfile active = config.activeProfile;
    switch (action) {
      case _ProfileMenuAction.create:
        final ({String name, bool loadDefaults})? created =
            await _showCreateProfileDialog(context);
        if (!mounted || created == null) return;
        final VideoTouchGestureConfig preset = created.loadDefaults
            ? VideoTouchGesturePresets.fushiDefault(
                defaultProfileName: created.name,
              )
            : VideoTouchGesturePresets.empty(defaultProfileName: created.name);
        final VideoTouchGestureProfile template = preset.activeProfile;
        _commit(
          config.createProfile(
            name: created.name,
            landscape: template.landscape,
            portrait: template.portrait,
            activate: true,
          ),
        );

      case _ProfileMenuAction.rename:
        final String? name = await showFushiTextInputDialog(
          context: context,
          title: t.video_touch_profile_rename,
          initialValue: active.name,
          labelText: t.video_touch_profile_name_label,
          confirmLabel: t.dialog_save,
          icon: FushiIcons.rename,
        );
        if (!mounted || name == null || name.trim().isEmpty) return;
        _commit(config.renameProfile(active.id, name.trim()));

      case _ProfileMenuAction.duplicate:
        final String? name = await showFushiTextInputDialog(
          context: context,
          title: t.video_touch_profile_duplicate,
          initialValue: t.video_touch_profile_copy_suffix(name: active.name),
          labelText: t.video_touch_profile_name_label,
          confirmLabel: t.dialog_save,
          icon: FushiIcons.copy,
        );
        if (!mounted || name == null || name.trim().isEmpty) return;
        _commit(
          config.duplicateProfile(
            active.id,
            newName: name.trim(),
            activate: true,
          ),
        );

      case _ProfileMenuAction.duplicateMirrored:
        final ({String name, bool flipSwipes})? res =
            await _showDuplicateMirroredDialog(context, active.name);
        if (!mounted || res == null) return;
        _commit(
          config.duplicateProfileMirroredHorizontally(
            active.id,
            newName: res.name,
            flipHorizontalSwipeDirections: res.flipSwipes,
            activate: true,
          ),
        );

      case _ProfileMenuAction.delete:
        if (!config.canDeleteProfile) return;
        final bool confirmed = await showFushiConfirmDialog(
          context: context,
          title: t.video_touch_profile_delete,
          message: t.video_touch_profile_delete_confirm(name: active.name),
          confirmLabel: t.video_touch_profile_delete,
          destructive: true,
          icon: FushiIcons.delete,
        );
        if (!mounted || !confirmed) return;
        _commit(config.deleteProfile(active.id));
    }
  }

  Future<({String name, bool loadDefaults})?> _showCreateProfileDialog(
    BuildContext context,
  ) => showAppDialog<({String name, bool loadDefaults})>(
    context: context,
    builder: (BuildContext _) => const _CreateProfileDialog(),
  );

  Future<({String name, bool flipSwipes})?> _showDuplicateMirroredDialog(
    BuildContext context,
    String sourceName,
  ) => showAppDialog<({String name, bool flipSwipes})>(
    context: context,
    builder: (BuildContext _) =>
        _DuplicateMirroredDialog(sourceName: sourceName),
  );

  // ── Orientation actions ───────────────────────────────────────────────────

  Future<void> _handleOrientationMenu(_OrientationMenuAction action) async {
    final VideoTouchGestureConfig config = _config;
    final VideoTouchOrientation orientation = _orientation!;
    final VideoTouchOrientation other = orientation.opposite;
    switch (action) {
      case _OrientationMenuAction.copyToOther:
        final bool confirmed = await showFushiConfirmDialog(
          context: context,
          title: orientation == VideoTouchOrientation.landscape
              ? t.video_touch_copy_to_portrait
              : t.video_touch_copy_to_landscape,
          message: t.video_touch_copy_orientation_confirm(
            source: videoTouchOrientationLabel(orientation),
            target: videoTouchOrientationLabel(other),
          ),
          confirmLabel: t.dialog_save,
          icon: FushiIcons.copyAll,
        );
        if (!mounted || !confirmed) return;
        _commit(
          config.copyOrientationLayout(
            profileId: config.activeProfileId,
            from: orientation,
            to: other,
          ),
        );

      case _OrientationMenuAction.loadDefaults:
        final bool confirmed = await showFushiConfirmDialog(
          context: context,
          title: t.video_touch_load_defaults,
          message: t.video_touch_load_defaults_confirm(
            orientation: videoTouchOrientationLabel(orientation),
          ),
          confirmLabel: t.video_touch_load_defaults,
          icon: FushiIcons.restart,
        );
        if (!mounted || !confirmed) return;
        _applyDefaultsToCurrentOrientation();

      case _OrientationMenuAction.clearAll:
        final bool confirmed = await showFushiConfirmDialog(
          context: context,
          title: t.video_touch_clear_orientation,
          message: t.video_touch_clear_orientation_confirm(
            orientation: videoTouchOrientationLabel(orientation),
          ),
          confirmLabel: t.video_touch_clear_orientation,
          destructive: true,
          icon: FushiIcons.deleteSweep,
        );
        if (!mounted || !confirmed) return;
        final List<VideoTouchGesture> toRemove = config.activeProfile
            .gesturesFor(orientation);
        VideoTouchGestureConfig next = config;
        for (final VideoTouchGesture g in toRemove) {
          next = next.removeGesture(
            profileId: config.activeProfileId,
            orientation: orientation,
            gestureId: g.id,
          );
        }
        _commit(next);
    }
  }

  void _applyDefaultsToCurrentOrientation() {
    final VideoTouchGestureConfig config = _config;
    final VideoTouchOrientation orientation = _orientation!;
    final List<VideoTouchGesture> defaults =
        VideoTouchGesturePresets.fushiDefault().activeProfile.gesturesFor(
          orientation,
        );
    final List<VideoTouchGestureProfile> updatedProfiles =
        <VideoTouchGestureProfile>[
          for (final VideoTouchGestureProfile p in config.profiles)
            if (p.id == config.activeProfileId)
              p.withGestures(orientation, defaults)
            else
              p,
        ];
    _commit(config.copyWith(profiles: updatedProfiles));
  }

  // ── Gesture CRUD & Editor launching ───────────────────────────────────────

  Future<VideoTouchAreaEditorResult?> _openEditor(
    VideoTouchGesture gesture,
    VideoTouchGestureScope scope, {
    required bool isNewDraft,
  }) async {
    final VideoTouchAreaEditorRequest request = VideoTouchAreaEditorRequest(
      config: _config,
      profileId: _config.activeProfileId,
      orientation: _orientation!,
      gesture: gesture,
      scope: scope,
      platform: _platform,
      subtitleStyle: widget.subtitleStyle,
      isNewDraft: isNewDraft,
    );
    if (widget.onOpenAreaEditor != null) {
      return widget.onOpenAreaEditor!(request);
    }
    return Navigator.of(context).push<VideoTouchAreaEditorResult>(
      MaterialPageRoute<VideoTouchAreaEditorResult>(
        fullscreenDialog: true,
        builder: (BuildContext routeCtx) => VideoTouchGestureAreaEditor(
          config: request.config,
          profileId: request.profileId,
          orientation: request.orientation,
          gesture: request.gesture,
          scope: request.scope,
          platform: request.platform,
          subtitleStyle: request.subtitleStyle,
          liveVideoOverlay: false,
          onCancel: () => Navigator.of(routeCtx).pop(),
          onSave: (VideoTouchAreaEditorResult res) =>
              Navigator.of(routeCtx).pop(res),
        ),
      ),
    );
  }

  /// Refinement 1: Draft creation — nothing is persisted until the user saves.
  Future<void> _startNewGestureDraft() async {
    final VideoTouchOrientation orientation = _orientation!;
    final VideoTouchGesture draft = VideoTouchGesture(
      id: _nextGestureId(orientation),
      trigger: VideoTouchTrigger.doubleTap,
      action: VideoTouchAction.togglePlayPause,
      area: VideoTouchGestureArea.grid(
        rows: 1,
        cols: 2,
        cells: const <VideoTouchGridCell>[VideoTouchGridCell(0, 0)],
      ),
    );
    await _openAdvancedDialog(
      gesture: draft,
      scope: VideoTouchGestureScope.profile,
      isNewDraft: true,
    );
  }

  Future<void> _editGestureArea(
    VideoTouchGesture gesture,
    VideoTouchGestureScope scope,
  ) async {
    final VideoTouchAreaEditorResult? res = await _openEditor(
      gesture,
      scope,
      isNewDraft: false,
    );
    if (!mounted || res == null) return;
    _commitGestureSave(
      gesture: gesture.copyWith(area: res.area),
      previousScope: scope,
      nextScope: scope,
      disableConflicting: res.disableConflicting,
    );
  }

  Future<void> _openAdvancedDialog({
    required VideoTouchGesture gesture,
    required VideoTouchGestureScope scope,
    required bool isNewDraft,
    VideoTouchGestureScope? originalScope,
    List<VideoTouchGestureRef> initialDisableConflicting =
        const <VideoTouchGestureRef>[],
  }) async {
    final VideoTouchGestureScope baseScope = originalScope ?? scope;
    final VideoTouchAdvancedDialogResult? res =
        await showVideoTouchGestureAdvancedDialog(
          context: context,
          config: _config,
          profileId: _config.activeProfileId,
          orientation: _orientation!,
          gesture: gesture,
          scope: scope,
          platform: _platform,
          isNewDraft: isNewDraft,
          initialDisableConflicting: initialDisableConflicting,
        );
    if (!mounted || res == null) return;

    switch (res) {
      case VideoTouchAdvancedEditArea():
        final VideoTouchAreaEditorResult? edited = await _openEditor(
          res.gesture,
          res.scope,
          isNewDraft: isNewDraft,
        );
        if (!mounted) return;
        final VideoTouchGesture nextDraft = edited != null
            ? res.gesture.copyWith(area: edited.area)
            : res.gesture;
        final List<VideoTouchGestureRef> nextDisable = edited != null
            ? edited.disableConflicting
            : res.disableConflicting;
        await _openAdvancedDialog(
          gesture: nextDraft,
          scope: res.scope,
          originalScope: baseScope,
          isNewDraft: isNewDraft,
          initialDisableConflicting: nextDisable,
        );
      case VideoTouchAdvancedSave():
        _commitGestureSave(
          gesture: res.gesture,
          previousScope: baseScope,
          nextScope: res.scope,
          disableConflicting: res.disableConflicting,
        );
      case VideoTouchAdvancedDuplicate():
        final VideoTouchGesture copy = gesture.copyWith(
          id: _nextGestureId(_orientation!),
        );
        final VideoTouchGestureConfig next =
            baseScope == VideoTouchGestureScope.global
            ? _config.addGlobalGesture(
                orientation: _orientation!,
                gesture: copy,
              )
            : _config.addGesture(
                profileId: _config.activeProfileId,
                orientation: _orientation!,
                gesture: copy,
              );
        _commit(next);
      case VideoTouchAdvancedDelete():
        final VideoTouchGestureConfig next =
            baseScope == VideoTouchGestureScope.global
            ? _config.removeGlobalGesture(
                orientation: _orientation!,
                gestureId: gesture.id,
              )
            : _config.removeGesture(
                profileId: _config.activeProfileId,
                orientation: _orientation!,
                gestureId: gesture.id,
              );
        _commit(next);
    }
  }

  void _commitGestureSave({
    required VideoTouchGesture gesture,
    required VideoTouchGestureScope previousScope,
    required VideoTouchGestureScope nextScope,
    required List<VideoTouchGestureRef> disableConflicting,
  }) {
    final VideoTouchOrientation orientation = _orientation!;
    final String profileId = _config.activeProfileId;
    VideoTouchGestureConfig next = _config;

    // 1. Disable conflicting gestures if requested from the editor confirm dialog.
    for (final VideoTouchGestureRef ref in disableConflicting) {
      if (ref.scope == VideoTouchGestureScope.global) {
        next = next.setGlobalGestureEnabled(
          orientation: orientation,
          gestureId: ref.gestureId,
          enabled: false,
        );
      } else {
        next = next.setGestureEnabled(
          profileId: profileId,
          orientation: orientation,
          gestureId: ref.gestureId,
          enabled: false,
        );
      }
    }

    // 2. If scope changed (profile <-> global), remove from previous scope.
    if (previousScope != nextScope) {
      next = previousScope == VideoTouchGestureScope.global
          ? next.removeGlobalGesture(
              orientation: orientation,
              gestureId: gesture.id,
            )
          : next.removeGesture(
              profileId: profileId,
              orientation: orientation,
              gestureId: gesture.id,
            );
    }

    // 3. Add or update inside next scope.
    if (nextScope == VideoTouchGestureScope.global) {
      final bool exists = next.globalGestures
          .gesturesFor(orientation)
          .any((VideoTouchGesture g) => g.id == gesture.id);
      next = exists
          ? next.updateGlobalGesture(orientation: orientation, gesture: gesture)
          : next.addGlobalGesture(orientation: orientation, gesture: gesture);
    } else {
      final bool exists =
          next
              .profileById(profileId)
              ?.gesturesFor(orientation)
              .any((VideoTouchGesture g) => g.id == gesture.id) ??
          false;
      next = exists
          ? next.updateGesture(
              profileId: profileId,
              orientation: orientation,
              gesture: gesture,
            )
          : next.addGesture(
              profileId: profileId,
              orientation: orientation,
              gesture: gesture,
            );
    }
    _commit(next);
  }

  void _toggleEnabled(
    VideoTouchGesture gesture,
    VideoTouchGestureScope scope,
    bool enabled,
  ) {
    final VideoTouchGestureConfig next = scope == VideoTouchGestureScope.global
        ? _config.setGlobalGestureEnabled(
            orientation: _orientation!,
            gestureId: gesture.id,
            enabled: enabled,
          )
        : _config.setGestureEnabled(
            profileId: _config.activeProfileId,
            orientation: _orientation!,
            gestureId: gesture.id,
            enabled: enabled,
          );
    _commit(next);
  }

  // ── UI Build ──────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final VideoTouchOrientation orientation = _orientation!;
    return ValueListenableBuilder<VideoTouchGestureConfig>(
      valueListenable: widget.configListenable,
      builder:
          (BuildContext context, VideoTouchGestureConfig config, Widget? _) {
            final VideoTouchGestureProfile active = config.activeProfile;
            final List<VideoTouchScopedGesture> entries = config
                .effectiveGesturesFor(
                  profileId: active.id,
                  orientation: orientation,
                );
            final List<VideoTouchGestureDiagnostic> diagnostics =
                VideoTouchGestureDiagnostics.analyzeOrientation(
                  config: config,
                  profileId: active.id,
                  orientation: orientation,
                  platform: _platform,
                );
            final bool emergencyActive = needsEmergencyControlsFallback(
              config,
              profileId: active.id,
              orientation: orientation,
            );

            return FushiEntranceScope(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  FushiStaggeredEntrance(
                    index: 0,
                    child: _buildProfileBar(context, config),
                  ),
                  const SizedBox(height: 10),
                  FushiStaggeredEntrance(
                    index: 1,
                    child: _buildOrientationBar(context, orientation),
                  ),
                  if (emergencyActive) ...<Widget>[
                    const SizedBox(height: 12),
                    FushiStaggeredEntrance(
                      index: 2,
                      child: FushiInlineNotice(
                        key: const ValueKey<String>(
                          'touch-anti-lockout-notice',
                        ),
                        severity: FushiNoticeSeverity.warning,
                        icon: FushiIcons.warning,
                        title: t.video_touch_anti_lockout_title,
                        message: t.video_touch_anti_lockout_body,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  if (entries.isEmpty)
                    FushiStaggeredEntrance(
                      index: 3,
                      child: _buildEmptyState(context),
                    )
                  else ...<Widget>[
                    for (int i = 0; i < entries.length; i++) ...<Widget>[
                      FushiStaggeredEntrance(
                        index: i + 3,
                        child: _buildGestureCard(
                          context,
                          config,
                          entries[i],
                          orientation,
                          _cardStatusFor(
                            entries[i].gesture.id,
                            diagnostics,
                            config,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    const SizedBox(height: 4),
                    FushiFilledButton.tonalIcon(
                      key: const ValueKey<String>('touch-add-gesture-button'),
                      icon: const FushiIcon(FushiIcons.add, size: 18),
                      label: Text(t.video_touch_add_gesture),
                      onPressed: _startNewGestureDraft,
                    ),
                  ],
                  const SizedBox(height: 16),
                  _buildEngineSettingsSection(context, config),
                ],
              ),
            );
          },
    );
  }

  _GestureCardStatus _cardStatusFor(
    String gestureId,
    List<VideoTouchGestureDiagnostic> diagnostics,
    VideoTouchGestureConfig config,
  ) {
    bool hasError = false;
    bool hasRealWarning = false;
    int? latencyMs;
    for (final VideoTouchGestureDiagnostic d in diagnostics) {
      if (d.primaryGestureId != gestureId &&
          d.secondaryGestureId != gestureId) {
        continue;
      }
      if (d.isError) {
        hasError = true;
      } else if (d.kind == VideoTouchDiagnosticKind.multiTapLatency) {
        latencyMs ??= d.latencyWindowMs ?? config.settings.multiTapWindowMs;
      } else {
        hasRealWarning = true;
      }
    }
    return _GestureCardStatus(
      hasError: hasError,
      hasRealWarning: hasRealWarning,
      latencyMs: latencyMs,
    );
  }

  Widget _buildProfileBar(
    BuildContext context,
    VideoTouchGestureConfig config,
  ) {
    final bool glass = isGlassDesign(context);
    final ColorScheme cs = Theme.of(context).colorScheme;
    final FushiAppleColors? apple = glass ? appleColorsOf(context) : null;

    return Row(
      children: <Widget>[
        FushiIcon(
          FushiIcons.profiles,
          size: 20,
          color: glass ? apple!.accent : cs.primary,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: FushiDropdownButton<String>(
            key: const ValueKey<String>('touch-profile-selector'),
            isExpanded: true,
            value: config.activeProfileId,
            items: <DropdownMenuItem<String>>[
              for (final VideoTouchGestureProfile p in config.profiles)
                DropdownMenuItem<String>(
                  value: p.id,
                  child: Text(p.name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (String? id) {
              if (id != null) _commit(config.selectProfile(id));
            },
          ),
        ),
        const SizedBox(width: 4),
        FushiPopupMenuButton<_ProfileMenuAction>(
          key: const ValueKey<String>('touch-profile-menu'),
          tooltip: t.video_touch_profile_new,
          icon: const FushiIcon(FushiIcons.moreHoriz),
          onSelected: _handleProfileMenu,
          itemBuilder: (BuildContext menuCtx) =>
              <PopupMenuEntry<_ProfileMenuAction>>[
                PopupMenuItem<_ProfileMenuAction>(
                  value: _ProfileMenuAction.create,
                  child: _menuRow(FushiIcons.add, t.video_touch_profile_new),
                ),
                PopupMenuItem<_ProfileMenuAction>(
                  value: _ProfileMenuAction.rename,
                  child: _menuRow(
                    FushiIcons.rename,
                    t.video_touch_profile_rename,
                  ),
                ),
                PopupMenuItem<_ProfileMenuAction>(
                  value: _ProfileMenuAction.duplicate,
                  child: _menuRow(
                    FushiIcons.copy,
                    t.video_touch_profile_duplicate,
                  ),
                ),
                PopupMenuItem<_ProfileMenuAction>(
                  value: _ProfileMenuAction.duplicateMirrored,
                  child: _menuRow(
                    FushiIcons.swap,
                    t.video_touch_profile_duplicate_mirrored,
                  ),
                ),
                const PopupMenuDivider(),
                PopupMenuItem<_ProfileMenuAction>(
                  value: _ProfileMenuAction.delete,
                  enabled: config.canDeleteProfile,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      _menuRow(
                        FushiIcons.delete,
                        t.video_touch_profile_delete,
                        color: config.canDeleteProfile ? cs.error : null,
                      ),
                      if (!config.canDeleteProfile)
                        Padding(
                          padding: const EdgeInsets.only(left: 28, top: 2),
                          child: Text(
                            t.video_touch_profile_delete_last_hint,
                            style: Theme.of(menuCtx).textTheme.labelSmall
                                ?.copyWith(color: cs.onSurfaceVariant),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
        ),
      ],
    );
  }

  Widget _buildOrientationBar(
    BuildContext context,
    VideoTouchOrientation orientation,
  ) {
    final bool isLand = orientation == VideoTouchOrientation.landscape;
    return Row(
      children: <Widget>[
        Expanded(
          child: adaptiveSegmentedButton<VideoTouchOrientation>(
            context: context,
            segments: <ButtonSegment<VideoTouchOrientation>>[
              ButtonSegment<VideoTouchOrientation>(
                value: VideoTouchOrientation.landscape,
                label: Text(
                  t.video_touch_orientation_landscape,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ButtonSegment<VideoTouchOrientation>(
                value: VideoTouchOrientation.portrait,
                label: Text(
                  t.video_touch_orientation_portrait,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
            selected: <VideoTouchOrientation>{orientation},
            onSelectionChanged: (Set<VideoTouchOrientation> s) {
              if (s.isNotEmpty) setState(() => _orientation = s.first);
            },
          ),
        ),
        const SizedBox(width: 4),
        FushiPopupMenuButton<_OrientationMenuAction>(
          key: const ValueKey<String>('touch-orientation-menu'),
          icon: const FushiIcon(FushiIcons.moreHoriz),
          onSelected: _handleOrientationMenu,
          itemBuilder: (BuildContext _) =>
              <PopupMenuEntry<_OrientationMenuAction>>[
                PopupMenuItem<_OrientationMenuAction>(
                  value: _OrientationMenuAction.copyToOther,
                  child: _menuRow(
                    FushiIcons.copyAll,
                    isLand
                        ? t.video_touch_copy_to_portrait
                        : t.video_touch_copy_to_landscape,
                  ),
                ),
                PopupMenuItem<_OrientationMenuAction>(
                  value: _OrientationMenuAction.loadDefaults,
                  child: _menuRow(
                    FushiIcons.restart,
                    t.video_touch_load_defaults,
                  ),
                ),
                const PopupMenuDivider(),
                PopupMenuItem<_OrientationMenuAction>(
                  value: _OrientationMenuAction.clearAll,
                  child: _menuRow(
                    FushiIcons.deleteSweep,
                    t.video_touch_clear_orientation,
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ],
        ),
      ],
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final bool glass = isGlassDesign(context);
    final ColorScheme cs = Theme.of(context).colorScheme;
    final FushiAppleColors? apple = glass ? appleColorsOf(context) : null;

    return Container(
      key: const ValueKey<String>('touch-empty-state'),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      decoration: BoxDecoration(
        color: glass ? apple!.secondaryGroupedBackground : cs.surfaceContainer,
        borderRadius: BorderRadius.circular(glass ? 14 : 18),
        border: Border.all(
          color: glass
              ? apple!.separator.withValues(alpha: 0.45)
              : cs.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          FushiIcon(
            FushiIcons.touch,
            size: 36,
            color: glass ? apple!.accent : cs.primary,
          ),
          const SizedBox(height: 10),
          Text(
            t.video_touch_empty_title,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            t.video_touch_empty_hint,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: glass ? apple!.secondaryLabel : cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          FushiFilledButton.icon(
            key: const ValueKey<String>('touch-add-first-button'),
            icon: const FushiIcon(FushiIcons.add, size: 18),
            label: Text(t.video_touch_add_first),
            onPressed: _startNewGestureDraft,
          ),
          const SizedBox(height: 6),
          FushiTextButton(
            key: const ValueKey<String>('touch-load-defaults-button'),
            onPressed: _applyDefaultsToCurrentOrientation,
            child: Text(t.video_touch_load_defaults),
          ),
        ],
      ),
    );
  }

  Widget _buildGestureCard(
    BuildContext context,
    VideoTouchGestureConfig config,
    VideoTouchScopedGesture scoped,
    VideoTouchOrientation orientation,
    _GestureCardStatus status,
  ) {
    final VideoTouchGesture gesture = scoped.gesture;
    final bool isGlobal = scoped.scope == VideoTouchGestureScope.global;
    final bool glass = isGlassDesign(context);
    final ColorScheme cs = Theme.of(context).colorScheme;
    final FushiAppleColors? apple = glass ? appleColorsOf(context) : null;

    final Color bg = glass
        ? apple!.secondaryGroupedBackground
        : cs.surfaceContainer;
    final Color borderCol = status.hasError
        ? (glass ? apple!.destructive : cs.error).withValues(alpha: 0.65)
        : (glass
              ? apple!.separator.withValues(alpha: 0.35)
              : cs.outlineVariant.withValues(alpha: 0.45));

    return DecoratedBox(
      key: ValueKey<String>('touch-gesture-card-${gesture.id}'),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(glass ? 12 : 16),
        border: Border.all(color: borderCol),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          children: <Widget>[
            // Direct shortcut to Visual Area Editor (compact preview + text).
            Expanded(
              child: FushiPressScale(
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => _editGestureArea(gesture, scoped.scope),
                  child: Row(
                    children: <Widget>[
                      VideoTouchGestureAreaPreview(
                        area: gesture.area,
                        orientation: orientation,
                        enabled: gesture.enabled,
                        severity: status.previewSeverity,
                        isGlobal: isGlobal,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              videoTouchTriggerLabel(gesture.trigger),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: gesture.enabled
                                        ? null
                                        : cs.onSurfaceVariant,
                                  ),
                            ),
                            Text(
                              videoTouchGestureActionSummary(gesture, config),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: cs.onSurfaceVariant),
                            ),
                            if (isGlobal || status.hasAnyBadge) ...<Widget>[
                              const SizedBox(height: 3),
                              Wrap(
                                spacing: 4,
                                runSpacing: 2,
                                children: <Widget>[
                                  if (isGlobal)
                                    _MiniBadge(
                                      icon: FushiIcons.globe,
                                      label: t.video_touch_global_badge,
                                      color: glass
                                          ? apple!.accent
                                          : cs.secondary,
                                    ),
                                  if (status.hasError)
                                    _MiniBadge(
                                      icon: FushiIcons.error,
                                      label: t.video_touch_conflict_badge,
                                      color: glass
                                          ? apple!.destructive
                                          : cs.error,
                                    )
                                  else if (status.hasRealWarning)
                                    _MiniBadge(
                                      icon: FushiIcons.warning,
                                      label: t.video_touch_warning_badge,
                                      color: const Color(0xFFD97706),
                                    )
                                  else if (status.latencyMs != null)
                                    _MiniBadge(
                                      key: ValueKey<String>(
                                        'touch-gesture-latency-badge-${gesture.id}',
                                      ),
                                      icon: FushiIcons.timer,
                                      label: t.video_touch_latency_badge(
                                        ms: status.latencyMs!.toString(),
                                      ),
                                      color: glass
                                          ? apple!.secondaryLabel
                                          : cs.onSurfaceVariant,
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            FushiSwitch(
              key: ValueKey<String>('touch-gesture-switch-${gesture.id}'),
              value: gesture.enabled,
              onChanged: (bool value) =>
                  _toggleEnabled(gesture, scoped.scope, value),
            ),
            FushiIconButtonControl(
              key: ValueKey<String>('touch-gesture-settings-${gesture.id}'),
              tooltip: t.video_touch_advanced_title,
              icon: const FushiIcon(FushiIcons.settings, size: 19),
              onPressed: () => _openAdvancedDialog(
                gesture: gesture,
                scope: scoped.scope,
                isNewDraft: false,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEngineSettingsSection(
    BuildContext context,
    VideoTouchGestureConfig config,
  ) {
    final bool glass = isGlassDesign(context);
    final ColorScheme cs = Theme.of(context).colorScheme;
    final FushiAppleColors? apple = glass ? appleColorsOf(context) : null;
    final VideoTouchGestureGlobalSettings s = config.settings;

    return DecoratedBox(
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
        children: <Widget>[
          InkWell(
            key: const ValueKey<String>('touch-engine-settings-toggle'),
            borderRadius: BorderRadius.circular(glass ? 12 : 16),
            onTap: () => setState(() => _engineExpanded = !_engineExpanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: <Widget>[
                  const FushiIcon(FushiIcons.settingsGear, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      t.video_touch_engine_settings,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  FushiIcon(
                    _engineExpanded
                        ? FushiIcons.expandLess
                        : FushiIcons.expandMore,
                    size: 20,
                  ),
                ],
              ),
            ),
          ),
          if (_engineExpanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Text(t.video_touch_setting_long_press_ms),
                      Text('${s.longPressDurationMs} ms'),
                    ],
                  ),
                  FushiSlider(
                    min: VideoTouchGestureGlobalSettings.longPressDurationMsMin
                        .toDouble(),
                    max: VideoTouchGestureGlobalSettings.longPressDurationMsMax
                        .toDouble(),
                    divisions: 16,
                    value: s.longPressDurationMs.toDouble(),
                    onChanged: (double v) => _commit(
                      config.copyWith(
                        settings: s.copyWith(longPressDurationMs: v.round()),
                      ),
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Text(t.video_touch_setting_multi_tap_ms),
                      Text('${s.multiTapWindowMs} ms'),
                    ],
                  ),
                  FushiSlider(
                    min: VideoTouchGestureGlobalSettings.multiTapWindowMsMin
                        .toDouble(),
                    max: VideoTouchGestureGlobalSettings.multiTapWindowMsMax
                        .toDouble(),
                    divisions: 10,
                    value: s.multiTapWindowMs.toDouble(),
                    onChanged: (double v) => _commit(
                      config.copyWith(
                        settings: s.copyWith(multiTapWindowMs: v.round()),
                      ),
                    ),
                  ),
                  _engineSwitchRow(
                    context,
                    title: t.video_touch_setting_single_tap_hides_controls,
                    subtitle:
                        t.video_touch_setting_single_tap_hides_controls_hint,
                    value: s.singleTapHidesControlsWhenOpen,
                    onChanged: (bool v) => _commit(
                      config.copyWith(
                        settings: s.copyWith(singleTapHidesControlsWhenOpen: v),
                      ),
                    ),
                  ),
                  _engineSwitchRow(
                    context,
                    title: t.video_touch_setting_haptics,
                    value: s.hapticFeedbackEnabled,
                    onChanged: (bool v) => _commit(
                      config.copyWith(
                        settings: s.copyWith(hapticFeedbackEnabled: v),
                      ),
                    ),
                  ),
                  _engineSwitchRow(
                    context,
                    title: t.video_touch_setting_osd,
                    value: s.osdFeedbackEnabled,
                    onChanged: (bool v) => _commit(
                      config.copyWith(
                        settings: s.copyWith(osdFeedbackEnabled: v),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _engineSwitchRow(
    BuildContext context, {
    required String title,
    String? subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title, style: Theme.of(context).textTheme.bodyMedium),
                if (subtitle != null)
                  Text(
                    subtitle,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FushiSwitch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }

  Widget _menuRow(IconData icon, String label, {Color? color}) => Row(
    mainAxisSize: MainAxisSize.min,
    children: <Widget>[
      FushiIcon(icon, size: 18, color: color),
      const SizedBox(width: 10),
      Flexible(
        child: Text(
          label,
          style: color == null ? null : TextStyle(color: color),
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ],
  );
}

class _CreateProfileDialog extends StatefulWidget {
  const _CreateProfileDialog();

  @override
  State<_CreateProfileDialog> createState() => _CreateProfileDialogState();
}

class _CreateProfileDialogState extends State<_CreateProfileDialog> {
  final TextEditingController _controller = TextEditingController();
  bool _loadDefaults = true;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FushiAlertDialog(
      title: Text(t.video_touch_profile_new),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            FushiTextFieldControl(
              key: const ValueKey<String>('touch-profile-name-field'),
              controller: _controller,
              autofocus: true,
              decoration: InputDecoration(
                labelText: t.video_touch_profile_name_label,
              ),
            ),
            const SizedBox(height: 14),
            adaptiveSegmentedButton<bool>(
              context: context,
              segments: <ButtonSegment<bool>>[
                ButtonSegment<bool>(
                  value: false,
                  label: Text(t.video_touch_profile_start_empty),
                ),
                ButtonSegment<bool>(
                  value: true,
                  label: Text(t.video_touch_profile_start_defaults),
                ),
              ],
              selected: <bool>{_loadDefaults},
              onSelectionChanged: (Set<bool> s) {
                if (s.isNotEmpty) {
                  setState(() => _loadDefaults = s.first);
                }
              },
            ),
          ],
        ),
      ),
      actions: <Widget>[
        FushiTextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(t.cancel),
        ),
        FushiFilledButton(
          key: const ValueKey<String>('touch-profile-create-confirm'),
          onPressed: () {
            final String name = _controller.text.trim();
            Navigator.of(context).pop((
              name: name.isEmpty ? t.video_touch_profile_default_name : name,
              loadDefaults: _loadDefaults,
            ));
          },
          child: Text(t.dialog_save),
        ),
      ],
    );
  }
}

class _DuplicateMirroredDialog extends StatefulWidget {
  const _DuplicateMirroredDialog({required this.sourceName});

  final String sourceName;

  @override
  State<_DuplicateMirroredDialog> createState() =>
      _DuplicateMirroredDialogState();
}

class _DuplicateMirroredDialogState extends State<_DuplicateMirroredDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: t.video_touch_profile_mirrored_suffix(name: widget.sourceName),
  );
  bool _flipSwipes = true;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FushiAlertDialog(
      title: Text(t.video_touch_profile_duplicate_mirrored),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            FushiTextFieldControl(
              key: const ValueKey<String>('touch-mirror-name-field'),
              controller: _controller,
              autofocus: true,
              decoration: InputDecoration(
                labelText: t.video_touch_profile_name_label,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              t.video_touch_profile_mirror_hint,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    t.video_touch_profile_mirror_flip_swipes,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
                const SizedBox(width: 8),
                FushiSwitch(
                  key: const ValueKey<String>(
                    'touch-mirror-flip-swipes-switch',
                  ),
                  value: _flipSwipes,
                  onChanged: (bool v) => setState(() => _flipSwipes = v),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: <Widget>[
        FushiTextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(t.cancel),
        ),
        FushiFilledButton(
          key: const ValueKey<String>('touch-mirror-confirm'),
          onPressed: () {
            final String name = _controller.text.trim();
            Navigator.of(context).pop((
              name: name.isEmpty
                  ? t.video_touch_profile_mirrored_suffix(
                      name: widget.sourceName,
                    )
                  : name,
              flipSwipes: _flipSwipes,
            ));
          },
          child: Text(t.dialog_save),
        ),
      ],
    );
  }
}

class _GestureCardStatus {
  const _GestureCardStatus({
    required this.hasError,
    required this.hasRealWarning,
    required this.latencyMs,
  });

  final bool hasError;
  final bool hasRealWarning;
  final int? latencyMs;

  bool get hasAnyBadge => hasError || hasRealWarning || latencyMs != null;

  /// Pure multi-tap latency keeps the thumbnail calm (no warning tint).
  VideoTouchDiagnosticSeverity? get previewSeverity {
    if (hasError) return VideoTouchDiagnosticSeverity.error;
    if (hasRealWarning) return VideoTouchDiagnosticSeverity.warning;
    return null;
  }
}

class _MiniBadge extends StatelessWidget {
  const _MiniBadge({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            FushiIcon(icon, size: 11, color: color),
            const SizedBox(width: 3),
            Text(
              label,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: color,
                fontSize: 10,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_labels.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gestures.dart';
import 'package:fushi/src/media/video/video_subtitle_style.dart';
import 'package:fushi/src/utils/adaptive/adaptive_platform.dart';
import 'package:fushi/src/utils/components/fushi_motion_tokens.dart';
import 'package:fushi/src/utils/components/glass/fushi_apple_palette.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_buttons.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_feedback.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_overlays.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_scope.dart';
import 'package:fushi/src/utils/components/glass/fushi_icon.dart';
import 'package:fushi/src/utils/fushi_icons.dart';
import 'package:fushi/src/utils/misc/show_app_dialog.dart';

/// Ghost overlay visibility mode inside the Visual Area Editor.
enum VideoTouchGhostMode {
  /// Default: shows only other enabled gestures that share the trigger,
  /// multi-tap family, or movement axis.
  competing,

  /// Shows every other enabled gesture in this orientation.
  all,

  /// Clean canvas with no ghost zones.
  off,
}

/// Resolution choice when saving with hard (Red) overlapping conflicts.
enum VideoTouchConflictSaveChoice { adjust, disableConflicting, saveAnyway }

/// Identifier of a conflicting gesture to disable when the user picks
/// "Disable conflicting".
@immutable
class VideoTouchGestureRef {
  const VideoTouchGestureRef({required this.scope, required this.gestureId});

  final VideoTouchGestureScope scope;
  final String gestureId;

  @override
  bool operator ==(Object other) =>
      other is VideoTouchGestureRef &&
      other.scope == scope &&
      other.gestureId == gestureId;

  @override
  int get hashCode => Object.hash(scope, gestureId);
}

/// Input payload passed from the manager to the live player overlay or the
/// standalone simulated editor route.
@immutable
class VideoTouchAreaEditorRequest {
  const VideoTouchAreaEditorRequest({
    required this.config,
    required this.profileId,
    required this.orientation,
    required this.gesture,
    required this.scope,
    required this.platform,
    required this.subtitleStyle,
    this.isNewDraft = false,
  });

  final VideoTouchGestureConfig config;
  final String profileId;
  final VideoTouchOrientation orientation;
  final VideoTouchGesture gesture;
  final VideoTouchGestureScope scope;
  final VideoTouchPlatform platform;
  final VideoSubtitleStyle subtitleStyle;
  final bool isNewDraft;
}

/// Result returned when the user saves inside [VideoTouchGestureAreaEditor].
@immutable
class VideoTouchAreaEditorResult {
  const VideoTouchAreaEditorResult({
    required this.area,
    this.disableConflicting = const <VideoTouchGestureRef>[],
  });

  final VideoTouchGestureArea area;
  final List<VideoTouchGestureRef> disableConflicting;
}

/// Input candidate passed to [planGhostLabelPlacements].
@visibleForTesting
@immutable
class GhostLabelCandidate {
  const GhostLabelCandidate({
    required this.label,
    required this.rect,
    required this.normalizedArea,
    required this.isCompeting,
  });

  final String label;
  final Rect rect;
  final double normalizedArea;
  final bool isCompeting;
}

/// Resolved ghost label placement with capsule and text metrics.
@visibleForTesting
@immutable
class GhostLabelPlacement {
  const GhostLabelPlacement({
    required this.label,
    required this.pillRect,
    required this.textCenter,
    required this.maxTextWidth,
    required this.isCompeting,
  });

  final String label;
  final Rect pillRect;
  final Offset textCenter;
  final double maxTextWidth;
  final bool isCompeting;
}

/// Determines whether a diagnostic overlay should be drawn on the canvas for
/// the current [ghostMode]. Red conflicts are always drawn; amber multi-tap
/// latency contours are hidden when [ghostMode] is [VideoTouchGhostMode.off].
@visibleForTesting
bool shouldPaintDiagnosticOverlay({
  required VideoTouchGestureDiagnostic diagnostic,
  required VideoTouchGhostMode ghostMode,
}) => diagnostic.isError || ghostMode != VideoTouchGhostMode.off;

/// Computes non-overlapping label placements for ghost zones.
///
/// Prioritizes smaller / more specific zones over full-screen (`>= 0.90`)
/// zones when they share the same center, breaks ties toward competing zones,
/// omits labels whose zone is too narrow, and skips any label whose padded
/// capsule overlaps an already placed rect (including guide labels).
@visibleForTesting
List<GhostLabelPlacement> planGhostLabelPlacements({
  required List<GhostLabelCandidate> candidates,
  List<Rect> reservedRects = const <Rect>[],
  double minZoneWidth = 68.0,
  double minZoneHeight = 26.0,
  double maxTextWidthCap = 160.0,
  TextDirection textDirection = TextDirection.ltr,
}) {
  final List<int> order = List<int>.generate(candidates.length, (int i) => i)
    ..sort((int a, int b) {
      final GhostLabelCandidate ca = candidates[a];
      final GhostLabelCandidate cb = candidates[b];
      final bool aFull = ca.normalizedArea >= 0.90;
      final bool bFull = cb.normalizedArea >= 0.90;
      if (aFull != bFull) return aFull ? 1 : -1;
      final int byArea = ca.normalizedArea.compareTo(cb.normalizedArea);
      if (byArea != 0) return byArea;
      if (ca.isCompeting != cb.isCompeting) return ca.isCompeting ? -1 : 1;
      return a.compareTo(b);
    });

  final List<Rect> occupied = List<Rect>.of(reservedRects);
  final List<GhostLabelPlacement> placements = <GhostLabelPlacement>[];

  for (final int idx in order) {
    final GhostLabelCandidate c = candidates[idx];
    if (c.rect.width < minZoneWidth || c.rect.height < minZoneHeight) {
      continue;
    }
    final double maxTextWidth = math.min(maxTextWidthCap, c.rect.width - 18.0);
    if (maxTextWidth <= 12.0) continue;

    final TextPainter tp = TextPainter(
      text: TextSpan(
        text: c.label,
        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
      ),
      textDirection: textDirection,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: maxTextWidth);

    final Rect pill = Rect.fromCenter(
      center: c.rect.center,
      width: tp.width + 12.0,
      height: tp.height + 6.0,
    );
    if (pill.width > c.rect.width - 6.0 || pill.height > c.rect.height - 4.0) {
      continue;
    }
    final Rect padded = pill.inflate(3.0);
    if (occupied.any((Rect r) => r.overlaps(padded))) {
      continue;
    }
    occupied.add(padded);
    placements.add(
      GhostLabelPlacement(
        label: c.label,
        pillRect: pill,
        textCenter: c.rect.center,
        maxTextWidth: maxTextWidth,
        isCompeting: c.isCompeting,
      ),
    );
  }

  return placements;
}

/// Full-screen 120 Hz visual area editor for a single touch gesture.
///
/// All pointer dragging (multi-cell grid paint/unpaint including L-shapes and
/// free-rectangle corners/edges/move) updates an isolated [ValueNotifier] driving
/// a [CustomPainter] inside a [RepaintBoundary] — zero widget-tree rebuilds
/// during drag frames.
///
/// When [liveVideoOverlay] is `true` and the current viewport matches
/// [orientation], the editor floats directly over the paused video surface.
/// Otherwise (outside the player or editing the opposite orientation), it
/// displays a centered proportional `16:9` / `9:16` preview frame.
class VideoTouchGestureAreaEditor extends StatefulWidget {
  const VideoTouchGestureAreaEditor({
    super.key,
    required this.config,
    required this.profileId,
    required this.orientation,
    required this.gesture,
    required this.scope,
    required this.platform,
    required this.subtitleStyle,
    required this.onCancel,
    required this.onSave,
    this.liveVideoOverlay = false,
    this.liveVideoRect,
  });

  final VideoTouchGestureConfig config;
  final String profileId;
  final VideoTouchOrientation orientation;
  final VideoTouchGesture gesture;
  final VideoTouchGestureScope scope;
  final VideoTouchPlatform platform;
  final VideoSubtitleStyle subtitleStyle;
  final bool liveVideoOverlay;
  final Rect? liveVideoRect;
  final VoidCallback onCancel;
  final ValueChanged<VideoTouchAreaEditorResult> onSave;

  @override
  State<VideoTouchGestureAreaEditor> createState() =>
      _VideoTouchGestureAreaEditorState();
}

enum _DragHandle {
  none,
  move,
  topLeft,
  topCenter,
  topRight,
  midRight,
  bottomRight,
  bottomCenter,
  bottomLeft,
  midLeft,
}

@immutable
class _GhostZone {
  const _GhostZone({
    required this.label,
    required this.area,
    required this.isCompeting,
    required this.isGlobal,
  });

  final String label;
  final VideoTouchGestureArea area;
  final bool isCompeting;
  final bool isGlobal;
}

@immutable
class _CanvasSnapshot {
  const _CanvasSnapshot({
    required this.area,
    required this.diagnostics,
    required this.ghostMode,
    required this.showGuides,
    required this.isDragging,
    required this.dragReadout,
  });

  final VideoTouchGestureArea area;
  final List<VideoTouchGestureDiagnostic> diagnostics;
  final VideoTouchGhostMode ghostMode;
  final bool showGuides;
  final bool isDragging;
  final String? dragReadout;

  bool get hasErrors =>
      diagnostics.any((VideoTouchGestureDiagnostic d) => d.isError);

  bool get hasWarnings =>
      diagnostics.any((VideoTouchGestureDiagnostic d) => d.isWarning);

  @override
  bool operator ==(Object other) =>
      other is _CanvasSnapshot &&
      other.area == area &&
      other.ghostMode == ghostMode &&
      other.showGuides == showGuides &&
      other.isDragging == isDragging &&
      other.dragReadout == dragReadout &&
      listEquals(other.diagnostics, diagnostics);

  @override
  int get hashCode => Object.hash(
    area,
    ghostMode,
    showGuides,
    isDragging,
    dragReadout,
    Object.hashAll(diagnostics),
  );
}

class _VideoTouchGestureAreaEditorState
    extends State<VideoTouchGestureAreaEditor> {
  static const double _handleHitRadius = 26.0;
  static const double _edgeInsetPx = 10.0;

  late final ValueNotifier<_CanvasSnapshot> _snapshot;
  late final List<_GhostZone> _allGhosts;
  bool _barAtTop = true;

  // Grid drag state.
  int? _activePointer;
  bool _gridPainting = true;
  VideoTouchGridCell? _lastTouchedCell;

  // Free-rect drag state.
  _DragHandle _activeHandle = _DragHandle.none;
  Offset _dragStartLocal = Offset.zero;
  NormalizedRect _dragStartRect = NormalizedRect.fullScreen;

  // Cached canvas size for handle math inside raw Listener callbacks.
  Size _canvasSize = Size.zero;

  @override
  void initState() {
    super.initState();
    _allGhosts = _buildGhostZones();
    final VideoTouchGestureArea initialArea = widget.gesture.area;
    _snapshot = ValueNotifier<_CanvasSnapshot>(
      _CanvasSnapshot(
        area: initialArea,
        diagnostics: _evaluateDiagnostics(initialArea),
        ghostMode: VideoTouchGhostMode.competing,
        showGuides: false,
        isDragging: false,
        dragReadout: null,
      ),
    );
  }

  @override
  void dispose() {
    _snapshot.dispose();
    super.dispose();
  }

  List<_GhostZone> _buildGhostZones() {
    final List<VideoTouchScopedGesture> effective = widget.config
        .effectiveGesturesFor(
          profileId: widget.profileId,
          orientation: widget.orientation,
          enabledOnly: true,
        );
    final List<_GhostZone> out = <_GhostZone>[];
    for (final VideoTouchScopedGesture scoped in effective) {
      if (scoped.gesture.id == widget.gesture.id &&
          scoped.scope == widget.scope) {
        continue;
      }
      out.add(
        _GhostZone(
          label: videoTouchActionLabel(scoped.gesture.action),
          area: scoped.gesture.area,
          isCompeting: _isCompetingTrigger(
            widget.gesture.trigger,
            scoped.gesture.trigger,
          ),
          isGlobal: scoped.scope == VideoTouchGestureScope.global,
        ),
      );
    }
    return out;
  }

  static bool _isCompetingTrigger(VideoTouchTrigger a, VideoTouchTrigger b) {
    if (a == b) return true;
    if (a.isMultiTapFamily && b.isMultiTapFamily) return true;
    if (a.axis != VideoTouchAxis.none && a.axis == b.axis) return true;
    if ((a == VideoTouchTrigger.longPress &&
            b == VideoTouchTrigger.holdAndRelease) ||
        (a == VideoTouchTrigger.holdAndRelease &&
            b == VideoTouchTrigger.longPress)) {
      return true;
    }
    return false;
  }

  VideoTouchGestureConfig _configWithDraftArea(VideoTouchGestureArea area) {
    final VideoTouchGesture updated = widget.gesture.copyWith(area: area);
    if (widget.scope == VideoTouchGestureScope.global) {
      final bool exists = widget.config.globalGestures
          .gesturesFor(widget.orientation)
          .any((VideoTouchGesture g) => g.id == updated.id);
      return exists
          ? widget.config.updateGlobalGesture(
              orientation: widget.orientation,
              gesture: updated,
            )
          : widget.config.addGlobalGesture(
              orientation: widget.orientation,
              gesture: updated,
            );
    }
    final bool exists =
        widget.config
            .profileById(widget.profileId)
            ?.gesturesFor(widget.orientation)
            .any((VideoTouchGesture g) => g.id == updated.id) ??
        false;
    return exists
        ? widget.config.updateGesture(
            profileId: widget.profileId,
            orientation: widget.orientation,
            gesture: updated,
          )
        : widget.config.addGesture(
            profileId: widget.profileId,
            orientation: widget.orientation,
            gesture: updated,
          );
  }

  List<VideoTouchGestureDiagnostic> _evaluateDiagnostics(
    VideoTouchGestureArea area,
  ) {
    final VideoTouchGestureConfig draft = _configWithDraftArea(area);
    final List<VideoTouchGestureDiagnostic> raw =
        widget.scope == VideoTouchGestureScope.global
        ? VideoTouchGestureDiagnostics.analyzeGlobalGestureAcrossAllProfiles(
            config: draft,
            orientation: widget.orientation,
            platform: widget.platform,
            focusGlobalGestureId: widget.gesture.id,
          )
        : VideoTouchGestureDiagnostics.analyzeOrientation(
            config: draft,
            profileId: widget.profileId,
            orientation: widget.orientation,
            platform: widget.platform,
          );
    return <VideoTouchGestureDiagnostic>[
      for (final VideoTouchGestureDiagnostic d in raw)
        if (d.primaryGestureId == widget.gesture.id ||
            d.secondaryGestureId == widget.gesture.id)
          d,
    ];
  }

  void _updateArea(
    VideoTouchGestureArea nextArea, {
    bool? isDragging,
    String? dragReadout,
  }) {
    final _CanvasSnapshot current = _snapshot.value;
    _snapshot.value = _CanvasSnapshot(
      area: nextArea,
      diagnostics: _evaluateDiagnostics(nextArea),
      ghostMode: current.ghostMode,
      showGuides: current.showGuides,
      isDragging: isDragging ?? current.isDragging,
      dragReadout: dragReadout,
    );
  }

  // ── Mode & preset switching ───────────────────────────────────────────────

  void _setMode(VideoTouchAreaMode mode) {
    final VideoTouchGestureArea current = _snapshot.value.area;
    if (current.mode == mode) return;
    if (mode == VideoTouchAreaMode.freeRect) {
      _updateArea(current.toFreeRectArea(), isDragging: false);
    } else {
      final VideoTouchGridPreset initial = kVideoTouchEditorGridPresets.first;
      _updateArea(
        current.resampleToGrid(rows: initial.rows, cols: initial.cols),
        isDragging: false,
      );
    }
  }

  int _nearestPresetIndex(VideoTouchGestureArea area) {
    if (area.mode != VideoTouchAreaMode.grid) return 0;
    for (int i = 0; i < kVideoTouchEditorGridPresets.length; i++) {
      final VideoTouchGridPreset p = kVideoTouchEditorGridPresets[i];
      if (p.rows == area.rows && p.cols == area.cols) return i;
    }
    final int cells = area.rows * area.cols;
    int bestIdx = 0;
    int bestDiff = 1 << 30;
    for (int i = 0; i < kVideoTouchEditorGridPresets.length; i++) {
      final int diff = (kVideoTouchEditorGridPresets[i].cellCount - cells)
          .abs();
      if (diff < bestDiff) {
        bestDiff = diff;
        bestIdx = i;
      }
    }
    return bestIdx;
  }

  void _stepGridPreset(int delta) {
    final VideoTouchGestureArea area = _snapshot.value.area;
    if (area.mode != VideoTouchAreaMode.grid) return;
    final int currentIdx = _nearestPresetIndex(area);
    final int nextIdx = (currentIdx + delta).clamp(
      0,
      kVideoTouchEditorGridPresets.length - 1,
    );
    final VideoTouchGridPreset target = kVideoTouchEditorGridPresets[nextIdx];
    if (target.rows == area.rows && target.cols == area.cols) return;
    _updateArea(
      area.resampleToGrid(rows: target.rows, cols: target.cols),
      isDragging: false,
    );
  }

  void _cycleGhostMode() {
    final _CanvasSnapshot current = _snapshot.value;
    final VideoTouchGhostMode next = switch (current.ghostMode) {
      VideoTouchGhostMode.competing => VideoTouchGhostMode.all,
      VideoTouchGhostMode.all => VideoTouchGhostMode.off,
      VideoTouchGhostMode.off => VideoTouchGhostMode.competing,
    };
    _snapshot.value = _CanvasSnapshot(
      area: current.area,
      diagnostics: current.diagnostics,
      ghostMode: next,
      showGuides: current.showGuides,
      isDragging: current.isDragging,
      dragReadout: current.dragReadout,
    );
  }

  void _toggleGuides() {
    final _CanvasSnapshot current = _snapshot.value;
    _snapshot.value = _CanvasSnapshot(
      area: current.area,
      diagnostics: current.diagnostics,
      ghostMode: current.ghostMode,
      showGuides: !current.showGuides,
      isDragging: current.isDragging,
      dragReadout: current.dragReadout,
    );
  }

  // ── Raw 120 Hz pointer handlers ───────────────────────────────────────────

  void _handlePointerDown(PointerDownEvent event) {
    if (_activePointer != null || !_canvasSizeIsValid) return;
    _activePointer = event.pointer;
    final VideoTouchGestureArea area = _snapshot.value.area;
    if (area.mode == VideoTouchAreaMode.grid) {
      final VideoTouchGridCell cell = _cellAt(event.localPosition, area);
      final bool wasSelected = area.containsCell(cell.row, cell.col);
      // Paint if tapping an unselected cell; unpaint if selected & >1 remain.
      _gridPainting = !wasSelected;
      _lastTouchedCell = cell;
      _applyGridCell(cell, paint: _gridPainting);
    } else {
      final NormalizedRect rect = area.freeRect!;
      _dragStartRect = rect;
      _dragStartLocal = event.localPosition;
      _activeHandle = _hitTestFreeHandle(event.localPosition, rect);
      if (_activeHandle != _DragHandle.none) {
        _updateArea(
          area,
          isDragging: true,
          dragReadout: _formatRectPercent(rect),
        );
      }
    }
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (event.pointer != _activePointer || !_canvasSizeIsValid) return;
    final VideoTouchGestureArea area = _snapshot.value.area;
    if (area.mode == VideoTouchAreaMode.grid) {
      final VideoTouchGridCell cell = _cellAt(event.localPosition, area);
      if (cell == _lastTouchedCell) return;
      _lastTouchedCell = cell;
      _applyGridCell(cell, paint: _gridPainting);
    } else if (_activeHandle != _DragHandle.none) {
      final NormalizedRect next = _computeDraggedRect(
        event.localPosition,
        _dragStartLocal,
        _dragStartRect,
        _activeHandle,
      );
      _updateArea(
        VideoTouchGestureArea.freeRect(next, unknownFields: area.unknownFields),
        isDragging: true,
        dragReadout: _formatRectPercent(next),
      );
    }
  }

  void _handlePointerUpOrCancel(int pointer) {
    if (pointer != _activePointer) return;
    _activePointer = null;
    _lastTouchedCell = null;
    _activeHandle = _DragHandle.none;
    if (_snapshot.value.isDragging) {
      _updateArea(_snapshot.value.area, isDragging: false, dragReadout: null);
    }
  }

  bool get _canvasSizeIsValid =>
      _canvasSize.width > 1.0 && _canvasSize.height > 1.0;

  VideoTouchGridCell _cellAt(Offset local, VideoTouchGestureArea area) {
    final double nx = (local.dx / _canvasSize.width).clamp(0.0, 1.0);
    final double ny = (local.dy / _canvasSize.height).clamp(0.0, 1.0);
    final int col = nx >= 1.0
        ? area.cols - 1
        : (nx * area.cols).floor().clamp(0, area.cols - 1);
    final int row = ny >= 1.0
        ? area.rows - 1
        : (ny * area.rows).floor().clamp(0, area.rows - 1);
    return VideoTouchGridCell(row, col);
  }

  void _applyGridCell(VideoTouchGridCell cell, {required bool paint}) {
    final VideoTouchGestureArea area = _snapshot.value.area;
    if (area.mode != VideoTouchAreaMode.grid) return;
    final Set<VideoTouchGridCell> nextCells = Set<VideoTouchGridCell>.of(
      area.cells,
    );
    if (paint) {
      if (!nextCells.add(cell)) return;
    } else {
      // Never allow unpainting the very last cell.
      if (nextCells.length <= 1 || !nextCells.remove(cell)) return;
    }
    _updateArea(
      VideoTouchGestureArea.grid(
        rows: area.rows,
        cols: area.cols,
        cells: nextCells,
        unknownFields: area.unknownFields,
      ),
      isDragging: true,
    );
  }

  /// Returns handle position slightly inset from screen edges so Android's
  /// system edge-back gesture never steals the drag.
  Offset _handleAnchor(_DragHandle handle, NormalizedRect rect) {
    final double l = rect.left * _canvasSize.width;
    final double t = rect.top * _canvasSize.height;
    final double r = rect.right * _canvasSize.width;
    final double b = rect.bottom * _canvasSize.height;
    final double cx = (l + r) * 0.5;
    final double cy = (t + b) * 0.5;
    final double safeL = rect.left <= 0.005 ? _edgeInsetPx : l;
    final double safeT = rect.top <= 0.005 ? _edgeInsetPx : t;
    final double safeR = rect.right >= 0.995
        ? math.max(_edgeInsetPx, _canvasSize.width - _edgeInsetPx)
        : r;
    final double safeB = rect.bottom >= 0.995
        ? math.max(_edgeInsetPx, _canvasSize.height - _edgeInsetPx)
        : b;
    return switch (handle) {
      _DragHandle.topLeft => Offset(safeL, safeT),
      _DragHandle.topCenter => Offset(cx, safeT),
      _DragHandle.topRight => Offset(safeR, safeT),
      _DragHandle.midRight => Offset(safeR, cy),
      _DragHandle.bottomRight => Offset(safeR, safeB),
      _DragHandle.bottomCenter => Offset(cx, safeB),
      _DragHandle.bottomLeft => Offset(safeL, safeB),
      _DragHandle.midLeft => Offset(safeL, cy),
      _ => Offset(cx, cy),
    };
  }

  _DragHandle _hitTestFreeHandle(Offset pos, NormalizedRect rect) {
    const List<_DragHandle> ordered = <_DragHandle>[
      _DragHandle.topLeft,
      _DragHandle.topRight,
      _DragHandle.bottomLeft,
      _DragHandle.bottomRight,
      _DragHandle.topCenter,
      _DragHandle.bottomCenter,
      _DragHandle.midLeft,
      _DragHandle.midRight,
    ];
    _DragHandle best = _DragHandle.none;
    double bestDist = _handleHitRadius;
    for (final _DragHandle h in ordered) {
      final Offset anchor = _handleAnchor(h, rect);
      final double d = (pos - anchor).distance;
      if (d <= bestDist) {
        bestDist = d;
        best = h;
      }
    }
    if (best != _DragHandle.none) return best;

    final double nx = (pos.dx / _canvasSize.width).clamp(0.0, 1.0);
    final double ny = (pos.dy / _canvasSize.height).clamp(0.0, 1.0);
    if (rect.containsPoint(nx, ny)) return _DragHandle.move;
    return _DragHandle.none;
  }

  NormalizedRect _computeDraggedRect(
    Offset current,
    Offset start,
    NormalizedRect base,
    _DragHandle handle,
  ) {
    final double dx = (current.dx - start.dx) / _canvasSize.width;
    final double dy = (current.dy - start.dy) / _canvasSize.height;
    double l = base.left;
    double t = base.top;
    double r = base.right;
    double b = base.bottom;
    switch (handle) {
      case _DragHandle.move:
        final double w = base.width;
        final double h = base.height;
        l = (base.left + dx).clamp(0.0, 1.0 - w);
        t = (base.top + dy).clamp(0.0, 1.0 - h);
        r = l + w;
        b = t + h;
      case _DragHandle.topLeft:
        l = (base.left + dx).clamp(
          0.0,
          base.right - kVideoTouchMinFreeRectSpan,
        );
        t = (base.top + dy).clamp(
          0.0,
          base.bottom - kVideoTouchMinFreeRectSpan,
        );
      case _DragHandle.topCenter:
        t = (base.top + dy).clamp(
          0.0,
          base.bottom - kVideoTouchMinFreeRectSpan,
        );
      case _DragHandle.topRight:
        r = (base.right + dx).clamp(
          base.left + kVideoTouchMinFreeRectSpan,
          1.0,
        );
        t = (base.top + dy).clamp(
          0.0,
          base.bottom - kVideoTouchMinFreeRectSpan,
        );
      case _DragHandle.midRight:
        r = (base.right + dx).clamp(
          base.left + kVideoTouchMinFreeRectSpan,
          1.0,
        );
      case _DragHandle.bottomRight:
        r = (base.right + dx).clamp(
          base.left + kVideoTouchMinFreeRectSpan,
          1.0,
        );
        b = (base.bottom + dy).clamp(
          base.top + kVideoTouchMinFreeRectSpan,
          1.0,
        );
      case _DragHandle.bottomCenter:
        b = (base.bottom + dy).clamp(
          base.top + kVideoTouchMinFreeRectSpan,
          1.0,
        );
      case _DragHandle.bottomLeft:
        l = (base.left + dx).clamp(
          0.0,
          base.right - kVideoTouchMinFreeRectSpan,
        );
        b = (base.bottom + dy).clamp(
          base.top + kVideoTouchMinFreeRectSpan,
          1.0,
        );
      case _DragHandle.midLeft:
        l = (base.left + dx).clamp(
          0.0,
          base.right - kVideoTouchMinFreeRectSpan,
        );
      case _DragHandle.none:
        break;
    }
    return NormalizedRect.clamped(
      left: l,
      top: t,
      right: r,
      bottom: b,
      minSpan: kVideoTouchMinFreeRectSpan,
    );
  }

  String _formatRectPercent(NormalizedRect rect) {
    final int w = (rect.width * 100).round();
    final int h = (rect.height * 100).round();
    return '$w% × $h%';
  }

  // ── Save with Red-conflict confirmation (Refinement 2) ───────────────────

  Future<void> _handleSavePressed() async {
    final _CanvasSnapshot snap = _snapshot.value;
    final List<VideoTouchGestureDiagnostic> errors = snap.diagnostics
        .where((VideoTouchGestureDiagnostic d) => d.isError)
        .toList(growable: false);

    if (errors.isEmpty) {
      widget.onSave(VideoTouchAreaEditorResult(area: snap.area));
      return;
    }

    // Build deduplicated list of conflicting gesture refs + readable names.
    final Set<VideoTouchGestureRef> refs = <VideoTouchGestureRef>{};
    final List<String> lines = <String>[];
    for (final VideoTouchGestureDiagnostic d in errors) {
      final bool selfIsPrimary = d.primaryGestureId == widget.gesture.id;
      final String? otherId = selfIsPrimary
          ? d.secondaryGestureId
          : d.primaryGestureId;
      final VideoTouchGestureScope? otherScope = selfIsPrimary
          ? d.secondaryScope
          : d.primaryScope;
      if (otherId != null && otherScope != null) {
        final VideoTouchGestureRef ref = VideoTouchGestureRef(
          scope: otherScope,
          gestureId: otherId,
        );
        if (refs.add(ref)) {
          final String msg = videoTouchDiagnosticMessage(
            d,
            widget.config,
            focusGestureId: widget.gesture.id,
            includeProfileName: widget.scope == VideoTouchGestureScope.global,
          );
          lines.add('• $msg');
        }
      } else {
        lines.add(
          '• ${videoTouchDiagnosticMessage(d, widget.config, focusGestureId: widget.gesture.id)}',
        );
      }
    }

    final VideoTouchConflictSaveChoice? choice =
        await showAppDialog<VideoTouchConflictSaveChoice>(
          context: context,
          builder: (BuildContext dialogContext) => FushiAlertDialog(
            title: Text(t.video_touch_editor_conflict_save_title),
            content: Text(
              t.video_touch_editor_conflict_save_body(list: lines.join('\n')),
            ),
            actions: <Widget>[
              FushiTextButton(
                onPressed: () => Navigator.of(
                  dialogContext,
                ).pop(VideoTouchConflictSaveChoice.adjust),
                child: Text(t.video_touch_editor_conflict_adjust),
              ),
              FushiFilledButton.tonal(
                onPressed: () => Navigator.of(
                  dialogContext,
                ).pop(VideoTouchConflictSaveChoice.saveAnyway),
                child: Text(t.video_touch_editor_conflict_save_anyway),
              ),
              if (refs.isNotEmpty)
                FushiFilledButton(
                  onPressed: () => Navigator.of(
                    dialogContext,
                  ).pop(VideoTouchConflictSaveChoice.disableConflicting),
                  child: Text(t.video_touch_editor_conflict_disable_other),
                ),
            ],
          ),
        );

    if (!mounted || choice == null) return;
    switch (choice) {
      case VideoTouchConflictSaveChoice.adjust:
        return;
      case VideoTouchConflictSaveChoice.disableConflicting:
        widget.onSave(
          VideoTouchAreaEditorResult(
            area: snap.area,
            disableConflicting: refs.toList(growable: false),
          ),
        );
      case VideoTouchConflictSaveChoice.saveAnyway:
        widget.onSave(VideoTouchAreaEditorResult(area: snap.area));
    }
  }

  Future<void> _showDiagnosticDetailsDialog(
    BuildContext context,
    List<VideoTouchGestureDiagnostic> items,
  ) async {
    final List<String> lines = <String>[
      for (final VideoTouchGestureDiagnostic d in items)
        '• ${videoTouchDiagnosticMessage(d, widget.config, focusGestureId: widget.gesture.id, includeProfileName: widget.scope == VideoTouchGestureScope.global)}',
    ];
    await showAppDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) => FushiAlertDialog(
        key: const ValueKey<String>('touch-editor-diagnostics-dialog'),
        title: Text(t.video_touch_editor_diagnostics_details_title),
        content: SingleChildScrollView(child: Text(lines.join('\n\n'))),
        actions: <Widget>[
          FushiTextButton(
            key: const ValueKey<String>('touch-editor-diagnostics-close'),
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(t.dialog_close),
          ),
        ],
      ),
    );
  }

  // ── Layout ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final Size viewport = MediaQuery.sizeOf(context);
    final VideoTouchOrientation deviceOrientation =
        viewport.height > viewport.width
        ? VideoTouchOrientation.portrait
        : VideoTouchOrientation.landscape;
    final bool useLiveVideo =
        widget.liveVideoOverlay && deviceOrientation == widget.orientation;
    final EdgeInsets sysInsets = MediaQuery.systemGestureInsetsOf(context);
    final EdgeInsets safeSysEdges = EdgeInsets.fromLTRB(
      math.max(sysInsets.left, VideoTouchGestureEngine.kMinSystemEdgeGuardDp),
      math.max(sysInsets.top, VideoTouchGestureEngine.kMinSystemEdgeGuardDp),
      math.max(sysInsets.right, VideoTouchGestureEngine.kMinSystemEdgeGuardDp),
      math.max(sysInsets.bottom, VideoTouchGestureEngine.kMinSystemEdgeGuardDp),
    );
    final ColorScheme cs = Theme.of(context).colorScheme;
    final bool glass = isGlassDesign(context);
    final FushiAppleColors? apple = glass ? appleColorsOf(context) : null;

    final Widget canvas = LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        _canvasSize = constraints.biggest;
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _handlePointerDown,
          onPointerMove: _handlePointerMove,
          onPointerUp: (PointerUpEvent e) =>
              _handlePointerUpOrCancel(e.pointer),
          onPointerCancel: (PointerCancelEvent e) =>
              _handlePointerUpOrCancel(e.pointer),
          child: RepaintBoundary(
            child: ValueListenableBuilder<_CanvasSnapshot>(
              valueListenable: _snapshot,
              builder:
                  (
                    BuildContext context,
                    _CanvasSnapshot snap,
                    Widget? _,
                  ) => CustomPaint(
                    size: constraints.biggest,
                    painter: _AreaEditorPainter(
                      snapshot: snap,
                      ghosts: _allGhosts,
                      subtitleStyle: widget.subtitleStyle,
                      systemEdges: safeSysEdges,
                      accent: glass ? apple!.accent : cs.primary,
                      errorColor: glass ? apple!.destructive : cs.error,
                      warningColor: glass
                          ? apple!.warning
                          : const Color(0xFFF59E0B),
                      surfaceDim: Colors.black.withValues(
                        alpha: useLiveVideo ? 0.30 : 0.0,
                      ),
                      subtitleGuideLabel: t.video_touch_editor_guides_subtitles,
                      systemEdgeLabel: t.video_touch_editor_guides_system_edges,
                      simulated: !useLiveVideo,
                    ),
                  ),
            ),
          ),
        );
      },
    );

    final Widget controlBarPadded = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: ValueListenableBuilder<_CanvasSnapshot>(
        valueListenable: _snapshot,
        builder: (BuildContext context, _CanvasSnapshot snap, Widget? _) =>
            _buildFloatingControlBar(context, snap, simulated: !useLiveVideo),
      ),
    );

    final Widget diagnosticBannerPadded =
        ValueListenableBuilder<_CanvasSnapshot>(
          valueListenable: _snapshot,
          builder: (BuildContext context, _CanvasSnapshot snap, Widget? _) {
            if (snap.diagnostics.isEmpty && snap.dragReadout == null) {
              return const SizedBox.shrink();
            }
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: _buildStatusPills(context, snap),
            );
          },
        );

    final bool hasSplitLiveRect =
        useLiveVideo &&
        widget.liveVideoRect != null &&
        widget.liveVideoRect!.height > 0;

    if (!useLiveVideo) {
      return Material(
        type: MaterialType.canvas,
        color: Colors.black,
        child: SafeArea(
          child: Column(
            children: <Widget>[
              if (_barAtTop) controlBarPadded else diagnosticBannerPadded,
              Expanded(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    child: AspectRatio(
                      key: const ValueKey<String>(
                        'touch-editor-simulated-frame',
                      ),
                      aspectRatio:
                          widget.orientation == VideoTouchOrientation.landscape
                          ? 16 / 9
                          : 9 / 16,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: const Color(0xFF141418),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.22),
                            width: 1.5,
                          ),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(9),
                          child: canvas,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (_barAtTop) diagnosticBannerPadded else controlBarPadded,
            ],
          ),
        ),
      );
    }

    final Widget controlBar = SafeArea(child: controlBarPadded);
    final Widget diagnosticBanner = SafeArea(child: diagnosticBannerPadded);

    return Material(
      type: MaterialType.transparency,
      color: Colors.transparent,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          if (hasSplitLiveRect) ...<Widget>[
            // Split portrait study mode: dim area below the video and keep
            // the editor strictly aligned to the paused 16:9 video box.
            Positioned(
              left: 0,
              right: 0,
              top: widget.liveVideoRect!.bottom,
              bottom: 0,
              child: ColoredBox(color: Colors.black.withValues(alpha: 0.72)),
            ),
            Positioned.fromRect(rect: widget.liveVideoRect!, child: canvas),
          ] else
            Positioned.fill(child: canvas),

          // Repositionable floating control bar (Top <-> Bottom).
          AnimatedAlign(
            duration: fushiMotionDuration(context, FushiMotion.short),
            curve: Curves.easeOutCubic,
            alignment: hasSplitLiveRect
                ? Alignment.bottomCenter
                : (_barAtTop ? Alignment.topCenter : Alignment.bottomCenter),
            child: controlBar,
          ),

          // Live conflict / latency / resize readout placed opposite the bar.
          Align(
            alignment: hasSplitLiveRect
                ? Alignment.bottomCenter
                : (_barAtTop ? Alignment.bottomCenter : Alignment.topCenter),
            child: Padding(
              padding: EdgeInsets.only(bottom: hasSplitLiveRect ? 96 : 8),
              child: diagnosticBanner,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFloatingControlBar(
    BuildContext context,
    _CanvasSnapshot snap, {
    required bool simulated,
  }) {
    final bool glass = isGlassDesign(context);
    final ColorScheme cs = Theme.of(context).colorScheme;
    final FushiAppleColors? apple = glass ? appleColorsOf(context) : null;
    final bool isGrid = snap.area.mode == VideoTouchAreaMode.grid;
    final int presetIdx = _nearestPresetIndex(snap.area);
    final bool canDec = isGrid && presetIdx > 0;
    final bool canInc =
        isGrid && presetIdx < kVideoTouchEditorGridPresets.length - 1;
    final String ghostLabel = switch (snap.ghostMode) {
      VideoTouchGhostMode.competing => t.video_touch_editor_ghost_competing,
      VideoTouchGhostMode.all => t.video_touch_editor_ghost_all,
      VideoTouchGhostMode.off => t.video_touch_editor_ghost_off,
    };
    final IconData ghostIcon = snap.ghostMode == VideoTouchGhostMode.off
        ? FushiIcons.visibilityOff
        : FushiIcons.visibility;

    final Color activeColor = glass ? apple!.accent : cs.primary;
    const ButtonStyle compactTextBtnStyle = ButtonStyle(
      padding: WidgetStatePropertyAll<EdgeInsetsGeometry>(
        EdgeInsets.symmetric(horizontal: 8),
      ),
      visualDensity: VisualDensity.compact,
    );

    final Widget middleTools = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          // Dock Top <-> Bottom
          FushiTooltip(
            message: _barAtTop
                ? t.video_touch_editor_dock_bottom
                : t.video_touch_editor_dock_top,
            child: FushiTextButton.icon(
              key: const ValueKey<String>('touch-editor-dock-toggle'),
              style: compactTextBtnStyle,
              icon: const FushiIcon(FushiIcons.swapVert, size: 18),
              label: Text(
                _barAtTop
                    ? t.video_touch_editor_dock_short_bottom
                    : t.video_touch_editor_dock_short_top,
              ),
              onPressed: () => setState(() => _barAtTop = !_barAtTop),
            ),
          ),
          const SizedBox(width: 2),
          // Grid / Free area toggle
          FushiTextButton.icon(
            key: const ValueKey<String>('touch-editor-mode-toggle'),
            style: compactTextBtnStyle,
            icon: FushiIcon(
              isGrid ? FushiIcons.gridView : FushiIcons.formatShapes,
              size: 18,
            ),
            label: Text(
              isGrid
                  ? t.video_touch_editor_mode_grid
                  : t.video_touch_editor_mode_free,
            ),
            onPressed: () => _setMode(
              isGrid ? VideoTouchAreaMode.freeRect : VideoTouchAreaMode.grid,
            ),
          ),
          // Grid - / resolution / +
          if (isGrid) ...<Widget>[
            FushiIconButtonControl(
              key: const ValueKey<String>('touch-editor-grid-dec'),
              tooltip: t.video_touch_editor_grid_decrease,
              icon: const FushiIcon(FushiIcons.remove, size: 18),
              onPressed: canDec ? () => _stepGridPreset(-1) : null,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Text(
                '${snap.area.rows}×${snap.area.cols}',
                key: const ValueKey<String>('touch-editor-grid-label'),
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ),
            FushiIconButtonControl(
              key: const ValueKey<String>('touch-editor-grid-inc'),
              tooltip: t.video_touch_editor_grid_increase,
              icon: const FushiIcon(FushiIcons.add, size: 18),
              onPressed: canInc ? () => _stepGridPreset(1) : null,
            ),
          ],
          const SizedBox(width: 2),
          // Ghost layer cycle: Competing -> All -> Off
          FushiTextButton.icon(
            key: const ValueKey<String>('touch-editor-ghost-toggle'),
            style: compactTextBtnStyle,
            icon: FushiIcon(ghostIcon, size: 18),
            label: Text(ghostLabel),
            onPressed: _cycleGhostMode,
          ),
          // Guides toggle (subtitles + system edges)
          FushiTextButton.icon(
            key: const ValueKey<String>('touch-editor-guides-toggle'),
            style: compactTextBtnStyle,
            icon: FushiIcon(
              FushiIcons.subtitles,
              size: 18,
              color: snap.showGuides ? activeColor : null,
            ),
            label: Text(
              t.video_touch_editor_guides,
              style: snap.showGuides
                  ? TextStyle(color: activeColor, fontWeight: FontWeight.w600)
                  : null,
            ),
            onPressed: _toggleGuides,
          ),
          if (simulated)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                videoTouchOrientationLabel(widget.orientation),
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: glass ? apple!.secondaryLabel : cs.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );

    // Always pin Cancel (start) and Save (end) so they stay 100% reachable on
    // any phone width in landscape or portrait while middle tools scroll.
    final Widget content = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        FushiIconButtonControl(
          key: const ValueKey<String>('touch-editor-cancel'),
          tooltip: t.cancel,
          icon: const FushiIcon(FushiIcons.close),
          onPressed: widget.onCancel,
        ),
        Flexible(child: middleTools),
        const SizedBox(width: 4),
        FushiFilledButton.icon(
          key: const ValueKey<String>('touch-editor-save'),
          icon: const FushiIcon(FushiIcons.check, size: 18),
          label: Text(t.dialog_save),
          onPressed: _handleSavePressed,
        ),
      ],
    );

    if (glass) {
      return FushiAppleFloatingSurface(
        shape: const StadiumBorder(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: content,
        ),
      );
    }

    return Material(
      color: cs.surfaceContainerHigh.withValues(alpha: 0.94),
      elevation: 4,
      borderRadius: BorderRadius.circular(24),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.4)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: content,
      ),
    );
  }

  Widget _buildStatusPills(BuildContext context, _CanvasSnapshot snap) {
    final bool glass = isGlassDesign(context);
    final ColorScheme cs = Theme.of(context).colorScheme;
    final FushiAppleColors? apple = glass ? appleColorsOf(context) : null;
    final List<Widget> pills = <Widget>[];

    if (snap.dragReadout != null) {
      pills.add(
        _StatusPill(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.92),
          foreground: cs.onSurface,
          icon: FushiIcons.formatShapes,
          text: snap.dragReadout!,
        ),
      );
    }

    final List<VideoTouchGestureDiagnostic> errors = snap.diagnostics
        .where((VideoTouchGestureDiagnostic d) => d.isError)
        .toList(growable: false);
    final List<VideoTouchGestureDiagnostic> warnings = snap.diagnostics
        .where((VideoTouchGestureDiagnostic d) => d.isWarning)
        .toList(growable: false);

    if (errors.isNotEmpty) {
      final VideoTouchGestureDiagnostic first = errors.first;
      final String firstOther = videoTouchDiagnosticOtherLabel(
        first,
        widget.config,
        focusGestureId: widget.gesture.id,
      );
      final String label;
      if (errors.length > 1) {
        label = firstOther.isNotEmpty
            ? t.video_touch_editor_conflict_pill_multi(
                other: firstOther,
                count: (errors.length - 1).toString(),
              )
            : t.video_touch_editor_warning_pill_multi(
                first: videoTouchDiagnosticMessage(
                  first,
                  widget.config,
                  focusGestureId: widget.gesture.id,
                  includeProfileName:
                      widget.scope == VideoTouchGestureScope.global,
                ),
                count: (errors.length - 1).toString(),
              );
      } else if (firstOther.isNotEmpty &&
          widget.scope != VideoTouchGestureScope.global) {
        label = t.video_touch_editor_conflict_pill_single(other: firstOther);
      } else {
        label = videoTouchDiagnosticMessage(
          first,
          widget.config,
          focusGestureId: widget.gesture.id,
          includeProfileName: widget.scope == VideoTouchGestureScope.global,
        );
      }
      pills.add(
        _StatusPill(
          key: const ValueKey<String>('touch-editor-conflict-pill'),
          color: (glass ? apple!.destructive : cs.errorContainer).withValues(
            alpha: 0.94,
          ),
          foreground: glass ? Colors.white : cs.onErrorContainer,
          icon: FushiIcons.error,
          text: label,
          onTap: () => _showDiagnosticDetailsDialog(context, errors),
        ),
      );
    }

    if (warnings.isNotEmpty) {
      final List<VideoTouchGestureDiagnostic> latencyWarnings = warnings
          .where(
            (VideoTouchGestureDiagnostic d) =>
                d.kind == VideoTouchDiagnosticKind.multiTapLatency,
          )
          .toList(growable: false);
      final List<VideoTouchGestureDiagnostic> otherWarnings = warnings
          .where(
            (VideoTouchGestureDiagnostic d) =>
                d.kind != VideoTouchDiagnosticKind.multiTapLatency,
          )
          .toList(growable: false);

      final String label;
      if (otherWarnings.isEmpty) {
        final VideoTouchGestureDiagnostic first = latencyWarnings.first;
        final int ms =
            first.latencyWindowMs ?? widget.config.settings.multiTapWindowMs;
        if (latencyWarnings.length > 1) {
          label = t.video_touch_editor_latency_pill_multi(
            ms: ms.toString(),
            count: latencyWarnings.length.toString(),
          );
        } else {
          label = t.video_touch_editor_latency_pill_single(
            ms: ms.toString(),
            other: videoTouchDiagnosticOtherLabel(
              first,
              widget.config,
              focusGestureId: widget.gesture.id,
            ),
          );
        }
      } else {
        final String firstMsg = videoTouchDiagnosticMessage(
          otherWarnings.first,
          widget.config,
          focusGestureId: widget.gesture.id,
        );
        label = warnings.length > 1
            ? t.video_touch_editor_warning_pill_multi(
                first: firstMsg,
                count: (warnings.length - 1).toString(),
              )
            : firstMsg;
      }

      pills.add(
        _StatusPill(
          key: const ValueKey<String>('touch-editor-warning-pill'),
          color: const Color(0xFF4A3500).withValues(alpha: 0.92),
          foreground: const Color(0xFFFFD166),
          icon: FushiIcons.warning,
          text: label,
          onTap: () => _showDiagnosticDetailsDialog(context, warnings),
        ),
      );
    }

    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 6,
      children: pills,
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    super.key,
    required this.color,
    required this.foreground,
    required this.icon,
    required this.text,
    this.onTap,
  });

  final Color color;
  final Color foreground;
  final IconData icon;
  final String text;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final Widget row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          FushiIcon(icon, size: 15, color: foreground),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: foreground,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (onTap != null) ...<Widget>[
            const SizedBox(width: 4),
            FushiIcon(
              FushiIcons.chevronRight,
              size: 14,
              color: foreground.withValues(alpha: 0.8),
            ),
          ],
        ],
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(16),
      ),
      child: onTap == null
          ? row
          : Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: onTap,
                child: row,
              ),
            ),
    );
  }
}

class _AreaEditorPainter extends CustomPainter {
  const _AreaEditorPainter({
    required this.snapshot,
    required this.ghosts,
    required this.subtitleStyle,
    required this.systemEdges,
    required this.accent,
    required this.errorColor,
    required this.warningColor,
    required this.surfaceDim,
    required this.subtitleGuideLabel,
    required this.systemEdgeLabel,
    required this.simulated,
  });

  final _CanvasSnapshot snapshot;
  final List<_GhostZone> ghosts;
  final VideoSubtitleStyle subtitleStyle;
  final EdgeInsets systemEdges;
  final Color accent;
  final Color errorColor;
  final Color warningColor;
  final Color surfaceDim;
  final String subtitleGuideLabel;
  final String systemEdgeLabel;
  final bool simulated;

  @override
  void paint(Canvas canvas, Size size) {
    if (surfaceDim.a > 0) {
      canvas.drawRect(Offset.zero & size, Paint()..color = surfaceDim);
    }

    final List<Rect> placedLabels = <Rect>[];

    // 1. Optional Guides (system gesture edges + estimated subtitle band).
    if (snapshot.showGuides) {
      _paintGuides(canvas, size, placedLabels);
    }

    // 2. Smart Ghost Layer geometries (Competing / All).
    if (snapshot.ghostMode != VideoTouchGhostMode.off) {
      _paintGhostGeometries(canvas, size);
    }

    // 3. Active edited gesture area (Grid or Free Area body).
    final VideoTouchGestureArea area = snapshot.area;
    if (area.mode == VideoTouchAreaMode.grid) {
      _paintGrid(canvas, size, area);
    } else {
      _paintFreeAreaBody(canvas, size, area.freeRect!);
    }

    // 4. Real-time diagnostic overlays (Red hatched conflicts always visible;
    //    subtle Amber contours only when ghostMode != Off).
    _paintDiagnostics(canvas, size);

    // 5. Ghost labels painted AFTER grid lines & diagnostic borders so no line
    //    crosses through text, with anti-collision and dark translucent pills.
    if (snapshot.ghostMode != VideoTouchGhostMode.off) {
      _paintGhostLabels(canvas, size, placedLabels);
    }

    // 6. Free-area tactile handles stay topmost so all 8 remain crisp.
    if (area.mode == VideoTouchAreaMode.freeRect) {
      _paintFreeAreaHandles(canvas, size, area.freeRect!);
    }
  }

  void _paintGuides(Canvas canvas, Size size, List<Rect> placedLabels) {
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
    canvas.drawRect(
      Rect.fromLTWH(size.width - r, 0, r, size.height),
      edgePaint,
    );
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, t), edgePaint);
    canvas.drawRect(
      Rect.fromLTWH(0, size.height - b, size.width, b),
      edgePaint,
    );
    canvas.drawLine(Offset(l, 0), Offset(l, size.height), edgeBorder);
    canvas.drawLine(
      Offset(size.width - r, 0),
      Offset(size.width - r, size.height),
      edgeBorder,
    );

    // Subtitle zone estimate derived from user's VideoSubtitleStyle.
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
        : (size.height - padPx - bandHeight).clamp(
            0.0,
            size.height - bandHeight,
          );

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
      _drawTinyLabel(
        canvas,
        subtitleGuideLabel,
        subRect.center,
        Colors.amberAccent.withValues(alpha: 0.92),
      ).inflate(3.0),
    );
    placedLabels.add(
      _drawTinyLabel(
        canvas,
        systemEdgeLabel,
        Offset(size.width * 0.5, math.max(10, t * 0.5)),
        Colors.cyanAccent.withValues(alpha: 0.85),
      ).inflate(3.0),
    );
  }

  void _paintGhostGeometries(Canvas canvas, Size size) {
    final bool onlyCompeting =
        snapshot.ghostMode == VideoTouchGhostMode.competing;
    for (final _GhostZone ghost in ghosts) {
      if (onlyCompeting && !ghost.isCompeting) continue;
      final Color fillColor = ghost.isCompeting
          ? Colors.white.withValues(alpha: 0.11)
          : Colors.white.withValues(alpha: 0.05);
      final Color strokeColor = ghost.isCompeting
          ? Colors.white.withValues(alpha: 0.38)
          : Colors.white.withValues(alpha: 0.20);
      final Paint fill = Paint()..color = fillColor;
      final Paint stroke = Paint()
        ..color = strokeColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0;

      for (final NormalizedRect r in ghost.area.toRects()) {
        final Rect rect = _denorm(r, size);
        canvas.drawRect(rect, fill);
        canvas.drawRect(rect, stroke);
      }
    }
  }

  void _paintGhostLabels(Canvas canvas, Size size, List<Rect> placedLabels) {
    final bool onlyCompeting =
        snapshot.ghostMode == VideoTouchGhostMode.competing;
    final List<GhostLabelCandidate> candidates = <GhostLabelCandidate>[];
    for (final _GhostZone ghost in ghosts) {
      if (onlyCompeting && !ghost.isCompeting) continue;
      final List<NormalizedRect> rects = ghost.area.toRects();
      if (rects.isEmpty) continue;
      // Pick the largest rect per ghost so L-shapes don't emit duplicate labels.
      NormalizedRect best = rects.first;
      double bestArea = best.width * best.height;
      for (int i = 1; i < rects.length; i++) {
        final double a = rects[i].width * rects[i].height;
        if (a > bestArea) {
          best = rects[i];
          bestArea = a;
        }
      }
      candidates.add(
        GhostLabelCandidate(
          label: ghost.label,
          rect: _denorm(best, size),
          normalizedArea: bestArea,
          isCompeting: ghost.isCompeting,
        ),
      );
    }

    final List<GhostLabelPlacement> placements = planGhostLabelPlacements(
      candidates: candidates,
      reservedRects: placedLabels,
    );
    final Paint pillBg = Paint()..color = Colors.black.withValues(alpha: 0.64);
    final Paint pillBorder = Paint()
      ..color = Colors.white.withValues(alpha: 0.16)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;

    for (final GhostLabelPlacement p in placements) {
      final RRect rrect = RRect.fromRectAndRadius(
        p.pillRect,
        const Radius.circular(6),
      );
      canvas.drawRRect(rrect, pillBg);
      canvas.drawRRect(rrect, pillBorder);
      final TextPainter tp = TextPainter(
        text: TextSpan(
          text: p.label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: p.isCompeting ? 0.92 : 0.78),
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: p.maxTextWidth);
      tp.paint(canvas, p.textCenter - Offset(tp.width * 0.5, tp.height * 0.5));
    }
  }

  void _paintGrid(Canvas canvas, Size size, VideoTouchGestureArea area) {
    final double cellW = size.width / area.cols;
    final double cellH = size.height / area.rows;
    final Paint selectedFill = Paint()..color = accent.withValues(alpha: 0.36);
    final Paint selectedBorder = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    final Paint gridLine = Paint()
      ..color = Colors.white.withValues(alpha: 0.32)
      ..strokeWidth = 1.0;

    for (int r = 0; r < area.rows; r++) {
      for (int c = 0; c < area.cols; c++) {
        final Rect rect = Rect.fromLTWH(c * cellW, r * cellH, cellW, cellH);
        if (area.containsCell(r, c)) {
          canvas.drawRect(rect, selectedFill);
        }
      }
    }

    for (int c = 1; c < area.cols; c++) {
      final double x = c * cellW;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridLine);
    }
    for (int r = 1; r < area.rows; r++) {
      final double y = r * cellH;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridLine);
    }

    for (final NormalizedRect r in area.toRects()) {
      canvas.drawRect(_denorm(r, size).deflate(1.0), selectedBorder);
    }
  }

  void _paintFreeAreaBody(Canvas canvas, Size size, NormalizedRect rectNorm) {
    final Rect rect = _denorm(rectNorm, size);
    canvas.drawRect(rect, Paint()..color = accent.withValues(alpha: 0.34));
    canvas.drawRect(
      rect.deflate(1.0),
      Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4,
    );
  }

  void _paintFreeAreaHandles(
    Canvas canvas,
    Size size,
    NormalizedRect rectNorm,
  ) {
    final Rect rect = _denorm(rectNorm, size);
    // 8 comfortable tactile handles (inset slightly on outer borders).
    const double edgeInset = 10.0;
    final double safeL = rectNorm.left <= 0.005 ? edgeInset : rect.left;
    final double safeT = rectNorm.top <= 0.005 ? edgeInset : rect.top;
    final double safeR = rectNorm.right >= 0.995
        ? math.max(edgeInset, size.width - edgeInset)
        : rect.right;
    final double safeB = rectNorm.bottom >= 0.995
        ? math.max(edgeInset, size.height - edgeInset)
        : rect.bottom;
    final List<Offset> handles = <Offset>[
      Offset(safeL, safeT),
      Offset(rect.center.dx, safeT),
      Offset(safeR, safeT),
      Offset(safeR, rect.center.dy),
      Offset(safeR, safeB),
      Offset(rect.center.dx, safeB),
      Offset(safeL, safeB),
      Offset(safeL, rect.center.dy),
    ];

    final Paint handleFill = Paint()..color = Colors.white;
    final Paint handleBorder = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;
    for (int i = 0; i < handles.length; i++) {
      final double radius = i.isEven ? 9.0 : 6.5;
      canvas.drawCircle(handles[i], radius, handleFill);
      canvas.drawCircle(handles[i], radius, handleBorder);
    }
  }

  void _paintDiagnostics(Canvas canvas, Size size) {
    for (final VideoTouchGestureDiagnostic d in snapshot.diagnostics) {
      if (d.intersections.isEmpty) continue;
      if (!shouldPaintDiagnosticOverlay(
        diagnostic: d,
        ghostMode: snapshot.ghostMode,
      )) {
        continue;
      }

      if (d.isError) {
        final Paint fill = Paint()..color = errorColor.withValues(alpha: 0.34);
        final Paint border = Paint()
          ..color = errorColor.withValues(alpha: 0.95)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5;
        final Paint hatch = Paint()
          ..color = errorColor.withValues(alpha: 0.55)
          ..strokeWidth = 1.4;

        for (final NormalizedRect r in d.intersections) {
          final Rect rect = _denorm(r, size);
          canvas.save();
          canvas.clipRect(rect);
          canvas.drawRect(rect, fill);
          const double step = 12.0;
          final double span = rect.width + rect.height;
          for (double offset = -rect.height; offset < span; offset += step) {
            canvas.drawLine(
              Offset(rect.left + offset, rect.top),
              Offset(rect.left + offset - rect.height, rect.bottom),
              hatch,
            );
          }
          canvas.restore();
          canvas.drawRect(rect.deflate(1.0), border);
        }
      } else {
        // Multi-tap latency warning: subtle amber contour only (no fill/hatch).
        final Paint border = Paint()
          ..color = warningColor.withValues(alpha: 0.65)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5;
        for (final NormalizedRect r in d.intersections) {
          canvas.drawRect(_denorm(r, size).deflate(1.5), border);
        }
      }
    }
  }

  Rect _denorm(NormalizedRect r, Size size) => Rect.fromLTRB(
    r.left * size.width,
    r.top * size.height,
    r.right * size.width,
    r.bottom * size.height,
  );

  Rect _drawTinyLabel(Canvas canvas, String text, Offset center, Color color) {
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

  @override
  bool shouldRepaint(_AreaEditorPainter oldDelegate) =>
      oldDelegate.snapshot != snapshot ||
      oldDelegate.subtitleStyle != subtitleStyle ||
      oldDelegate.systemEdges != systemEdges ||
      oldDelegate.accent != accent ||
      oldDelegate.errorColor != errorColor ||
      oldDelegate.warningColor != warningColor ||
      oldDelegate.simulated != simulated;
}

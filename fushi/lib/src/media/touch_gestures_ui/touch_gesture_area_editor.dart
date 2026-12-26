import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/touch_gestures/touch_gestures.dart';
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_labels_shared.dart';
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_ui_types.dart';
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

/// Minimum safe distance (dp) enforced on screen edges inside the area editor.
const double _kEditorMinSystemEdgeGuardDp = 16.0;

/// Minimum visual span (dp) along an axis before a midpoint handle
/// (`topCenter`/`bottomCenter` or `midLeft`/`midRight`) is rendered and
/// hit-testable, keeping 3 handles from crowding narrow edge areas.
const double kTouchEditorMinSpanForMidHandlePx = 78.0;

/// Public free-area drag handle identifier used by visual handle layout helpers
/// and tests.
enum TouchEditorFreeHandle {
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

/// Resolved visual position and radius for a single free-area drag handle.
@immutable
class TouchEditorHandleVisual {
  const TouchEditorHandleVisual({
    required this.handle,
    required this.center,
    required this.radius,
    required this.isCorner,
  });

  final TouchEditorFreeHandle handle;
  final Offset center;
  final double radius;
  final bool isCorner;
}

/// Computes clamped, non-crowding free-area handles inside [canvasSize].
///
/// - Clamps every handle center to `[radius + 2.5 .. extent - radius - 2.5]`
///   so corner and edge circles are never clipped in half on any border (while
///   dragging still allows the underlying normalized rect to reach `0.0`/`1.0`).
/// - Always emits the 4 corner handles.
/// - Emits `topCenter`/`bottomCenter` only when visual width `>= 78 dp`.
/// - Emits `midLeft`/`midRight` only when visual height `>= 78 dp`.
@visibleForTesting
List<TouchEditorHandleVisual> computeTouchEditorFreeHandles({
  required Rect rect,
  required Size canvasSize,
}) {
  const double cornerRadius = 9.0;
  const double midRadius = 6.5;
  const double strokePad = 2.5;
  const double cornerInset = cornerRadius + strokePad;
  const double midInset = midRadius + strokePad;

  double clampCoord(double v, double maxExtent, double inset) {
    if (maxExtent <= inset * 2.0) return maxExtent * 0.5;
    return v.clamp(inset, maxExtent - inset);
  }

  final double safeL = clampCoord(rect.left, canvasSize.width, cornerInset);
  final double safeR = clampCoord(rect.right, canvasSize.width, cornerInset);
  final double safeT = clampCoord(rect.top, canvasSize.height, cornerInset);
  final double safeB = clampCoord(rect.bottom, canvasSize.height, cornerInset);
  final double cx = clampCoord(
    (safeL + safeR) * 0.5,
    canvasSize.width,
    midInset,
  );
  final double cy = clampCoord(
    (safeT + safeB) * 0.5,
    canvasSize.height,
    midInset,
  );

  final double visualWidth = (safeR - safeL).abs();
  final double visualHeight = (safeB - safeT).abs();
  final bool showHorizontalMids =
      visualWidth >= kTouchEditorMinSpanForMidHandlePx;
  final bool showVerticalMids =
      visualHeight >= kTouchEditorMinSpanForMidHandlePx;

  return <TouchEditorHandleVisual>[
    TouchEditorHandleVisual(
      handle: TouchEditorFreeHandle.topLeft,
      center: Offset(safeL, safeT),
      radius: cornerRadius,
      isCorner: true,
    ),
    if (showHorizontalMids)
      TouchEditorHandleVisual(
        handle: TouchEditorFreeHandle.topCenter,
        center: Offset(cx, clampCoord(rect.top, canvasSize.height, midInset)),
        radius: midRadius,
        isCorner: false,
      ),
    TouchEditorHandleVisual(
      handle: TouchEditorFreeHandle.topRight,
      center: Offset(safeR, safeT),
      radius: cornerRadius,
      isCorner: true,
    ),
    if (showVerticalMids)
      TouchEditorHandleVisual(
        handle: TouchEditorFreeHandle.midRight,
        center: Offset(clampCoord(rect.right, canvasSize.width, midInset), cy),
        radius: midRadius,
        isCorner: false,
      ),
    TouchEditorHandleVisual(
      handle: TouchEditorFreeHandle.bottomRight,
      center: Offset(safeR, safeB),
      radius: cornerRadius,
      isCorner: true,
    ),
    if (showHorizontalMids)
      TouchEditorHandleVisual(
        handle: TouchEditorFreeHandle.bottomCenter,
        center: Offset(
          cx,
          clampCoord(rect.bottom, canvasSize.height, midInset),
        ),
        radius: midRadius,
        isCorner: false,
      ),
    TouchEditorHandleVisual(
      handle: TouchEditorFreeHandle.bottomLeft,
      center: Offset(safeL, safeB),
      radius: cornerRadius,
      isCorner: true,
    ),
    if (showVerticalMids)
      TouchEditorHandleVisual(
        handle: TouchEditorFreeHandle.midLeft,
        center: Offset(clampCoord(rect.left, canvasSize.width, midInset), cy),
        radius: midRadius,
        isCorner: false,
      ),
  ];
}

/// Full-screen 120 Hz visual area editor for a single touch gesture.
///
/// All pointer dragging (multi-cell grid paint/unpaint including L-shapes and
/// free-rectangle corners/edges/move) updates an isolated [ValueNotifier] driving
/// a [CustomPainter] inside a [RepaintBoundary] — zero widget-tree rebuilds
/// during drag frames.
///
/// When [liveOverlay] is `true` and the current viewport matches [orientation],
/// the editor floats directly over the underlying media/reader surface.
/// Otherwise (outside the player or editing the opposite orientation), it
/// displays a centered proportional `16:9` / `9:16` preview frame.
class TouchGestureAreaEditor<TAction> extends StatefulWidget {
  const TouchGestureAreaEditor({
    super.key,
    required this.core,
    required this.delegate,
    required this.profileId,
    required this.orientation,
    required this.gesture,
    required this.scope,
    required this.platform,
    required this.onCancel,
    required this.onSave,
    this.liveOverlay = false,
    this.liveOverlayRect,
    this.guidePainter,
    this.coordinateTransform,
  });

  final TouchGestureConfigCore<TAction> core;
  final TouchGestureUiDelegate<TAction> delegate;
  final String profileId;
  final TouchOrientation orientation;
  final TouchGesture<TAction> gesture;
  final TouchGestureScope scope;
  final TouchPlatform platform;
  final bool liveOverlay;
  final Rect? liveOverlayRect;
  final TouchAreaGuidePainterCallback? guidePainter;
  final TouchAreaCoordinateTransform? coordinateTransform;
  final VoidCallback onCancel;
  final ValueChanged<TouchAreaEditorResult> onSave;

  @override
  State<TouchGestureAreaEditor<TAction>> createState() =>
      _TouchGestureAreaEditorState<TAction>();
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
  final TouchGestureArea area;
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

  final TouchGestureArea area;
  final List<TouchGestureDiagnostic<dynamic>> diagnostics;
  final TouchGhostMode ghostMode;
  final bool showGuides;
  final bool isDragging;
  final String? dragReadout;

  bool get hasErrors =>
      diagnostics.any((TouchGestureDiagnostic<dynamic> d) => d.isError);

  bool get hasWarnings =>
      diagnostics.any((TouchGestureDiagnostic<dynamic> d) => d.isWarning);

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

class _TouchGestureAreaEditorState<TAction>
    extends State<TouchGestureAreaEditor<TAction>> {
  static const double _handleHitRadius = 26.0;

  late final ValueNotifier<_CanvasSnapshot> _snapshot;
  late final List<_GhostZone> _allGhosts;
  late final ScrollController _toolsScrollController;
  bool _canScrollLeft = false;
  bool _canScrollRight = false;
  bool _barAtTop = true;

  // Grid drag state.
  int? _activePointer;
  bool _gridPainting = true;
  TouchGridCell? _lastTouchedCell;

  // Free-rect drag state.
  TouchEditorFreeHandle _activeHandle = TouchEditorFreeHandle.none;
  Offset _dragStartLocal = Offset.zero;
  NormalizedRect _dragStartRect = NormalizedRect.fullScreen;

  // Cached canvas size for handle math inside raw Listener callbacks, plus a
  // notifier so frame-1 diagnostics (e.g. Avoid system edges pill) render
  // immediately after first layout without waiting for user interaction.
  Size _canvasSize = Size.zero;
  final ValueNotifier<Size> _canvasSizeNotifier = ValueNotifier<Size>(
    Size.zero,
  );

  double get _minSpan => widget.delegate.minFreeRectSpan;

  TouchAreaCoordinateTransform get _activeTransform =>
      widget.coordinateTransform ??
      widget.delegate.coordinateTransformFor(
        core: widget.core,
        orientation: widget.orientation,
        platform: widget.platform,
        liveOverlay: widget.liveOverlay,
      ) ??
      TouchAreaCoordinateTransform.identity;

  TouchAreaGuidePainterCallback? get _activeGuidePainter =>
      widget.guidePainter ?? widget.delegate.guidePainter;

  @override
  void initState() {
    super.initState();
    _toolsScrollController = ScrollController()
      ..addListener(_syncToolsScrollIndicators);
    _allGhosts = _buildGhostZones();
    final TouchGestureArea initialArea = widget.gesture.area;
    _snapshot = ValueNotifier<_CanvasSnapshot>(
      _CanvasSnapshot(
        area: initialArea,
        diagnostics: _evaluateDiagnostics(initialArea),
        ghostMode: TouchGhostMode.competing,
        showGuides: false,
        isDragging: false,
        dragReadout: null,
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _syncToolsScrollIndicators(),
    );
  }

  @override
  void dispose() {
    _toolsScrollController
      ..removeListener(_syncToolsScrollIndicators)
      ..dispose();
    _snapshot.dispose();
    _canvasSizeNotifier.dispose();
    super.dispose();
  }

  void _syncToolsScrollIndicators() {
    if (!mounted || !_toolsScrollController.hasClients) return;
    final ScrollPosition pos = _toolsScrollController.position;
    final bool canLeft = pos.pixels > pos.minScrollExtent + 1.0;
    final bool canRight = pos.pixels < pos.maxScrollExtent - 1.0;
    if (canLeft != _canScrollLeft || canRight != _canScrollRight) {
      setState(() {
        _canScrollLeft = canLeft;
        _canScrollRight = canRight;
      });
    }
  }

  List<_GhostZone> _buildGhostZones() {
    final List<TouchScopedGesture<TAction>> effective = widget.core
        .effectiveGesturesFor(
          profileId: widget.profileId,
          orientation: widget.orientation,
          enabledOnly: true,
        );
    final List<_GhostZone> out = <_GhostZone>[];
    for (final TouchScopedGesture<TAction> scoped in effective) {
      if (scoped.gesture.id == widget.gesture.id &&
          scoped.scope == widget.scope) {
        continue;
      }
      out.add(
        _GhostZone(
          label: widget.delegate.actionLabel(scoped.gesture.action),
          area: scoped.gesture.area,
          isCompeting: _isCompetingTrigger(
            widget.gesture.trigger,
            scoped.gesture.trigger,
          ),
          isGlobal: scoped.scope == TouchGestureScope.global,
        ),
      );
    }
    return out;
  }

  static bool _isCompetingTrigger(TouchTrigger a, TouchTrigger b) {
    if (a == b) return true;
    if (a.isMultiTapFamily && b.isMultiTapFamily) return true;
    if (a.axis != TouchAxis.none && a.axis == b.axis) return true;
    if ((a == TouchTrigger.longPress && b == TouchTrigger.holdAndRelease) ||
        (a == TouchTrigger.holdAndRelease && b == TouchTrigger.longPress)) {
      return true;
    }
    return false;
  }

  TouchGestureConfigCore<TAction> _coreWithDraftArea(TouchGestureArea area) {
    final TouchGesture<TAction> updated = widget.gesture.copyWith(area: area);
    if (widget.scope == TouchGestureScope.global) {
      final bool exists = widget.core.globalGestures
          .gesturesFor(widget.orientation)
          .any((TouchGesture<TAction> g) => g.id == updated.id);
      return exists
          ? widget.core.updateGlobalGesture(
              orientation: widget.orientation,
              gesture: updated,
            )
          : widget.core.addGlobalGesture(
              orientation: widget.orientation,
              gesture: updated,
            );
    }
    final bool exists =
        widget.core
            .profileById(widget.profileId)
            ?.gesturesFor(widget.orientation)
            .any((TouchGesture<TAction> g) => g.id == updated.id) ??
        false;
    return exists
        ? widget.core.updateGesture(
            profileId: widget.profileId,
            orientation: widget.orientation,
            gesture: updated,
          )
        : widget.core.addGesture(
            profileId: widget.profileId,
            orientation: widget.orientation,
            gesture: updated,
          );
  }

  List<TouchGestureDiagnostic<dynamic>> _evaluateDiagnostics(
    TouchGestureArea area,
  ) {
    final TouchGestureConfigCore<TAction> draft = _coreWithDraftArea(area);
    final List<TouchGestureDiagnostic<dynamic>> raw =
        widget.scope == TouchGestureScope.global
        ? widget.delegate.analyzeGlobalGestureAcrossAllProfiles(
            core: draft,
            orientation: widget.orientation,
            platform: widget.platform,
            focusGlobalGestureId: widget.gesture.id,
          )
        : widget.delegate.analyzeOrientation(
            core: draft,
            profileId: widget.profileId,
            orientation: widget.orientation,
            platform: widget.platform,
          );
    return <TouchGestureDiagnostic<dynamic>>[
      for (final TouchGestureDiagnostic<dynamic> d in raw)
        if (d.primaryGestureId == widget.gesture.id ||
            d.secondaryGestureId == widget.gesture.id)
          d,
    ];
  }

  void _updateArea(
    TouchGestureArea nextArea, {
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

  void _setMode(TouchAreaMode mode) {
    final TouchGestureArea current = _snapshot.value.area;
    if (current.mode == mode) return;
    if (mode == TouchAreaMode.freeRect) {
      _updateArea(current.toFreeRectArea(minSpan: _minSpan), isDragging: false);
    } else {
      final TouchGridPreset initial = kTouchEditorGridPresets.first;
      _updateArea(
        current.resampleToGrid(rows: initial.rows, cols: initial.cols),
        isDragging: false,
      );
    }
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _syncToolsScrollIndicators(),
    );
  }

  int _nearestPresetIndex(TouchGestureArea area) {
    if (area.mode != TouchAreaMode.grid) return 0;
    for (int i = 0; i < kTouchEditorGridPresets.length; i++) {
      final TouchGridPreset p = kTouchEditorGridPresets[i];
      if (p.rows == area.rows && p.cols == area.cols) return i;
    }
    final int cells = area.rows * area.cols;
    int bestIdx = 0;
    int bestDiff = 1 << 30;
    for (int i = 0; i < kTouchEditorGridPresets.length; i++) {
      final int diff = (kTouchEditorGridPresets[i].cellCount - cells).abs();
      if (diff < bestDiff) {
        bestDiff = diff;
        bestIdx = i;
      }
    }
    return bestIdx;
  }

  void _stepGridPreset(int delta) {
    final TouchGestureArea area = _snapshot.value.area;
    if (area.mode != TouchAreaMode.grid) return;
    final int currentIdx = _nearestPresetIndex(area);
    final int nextIdx = (currentIdx + delta).clamp(
      0,
      kTouchEditorGridPresets.length - 1,
    );
    final TouchGridPreset target = kTouchEditorGridPresets[nextIdx];
    if (target.rows == area.rows && target.cols == area.cols) return;
    _updateArea(
      area.resampleToGrid(rows: target.rows, cols: target.cols),
      isDragging: false,
    );
  }

  void _cycleGhostMode() {
    final _CanvasSnapshot current = _snapshot.value;
    final TouchGhostMode next = switch (current.ghostMode) {
      TouchGhostMode.competing => TouchGhostMode.all,
      TouchGhostMode.all => TouchGhostMode.off,
      TouchGhostMode.off => TouchGhostMode.competing,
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
    final TouchGestureArea area = _snapshot.value.area;
    if (area.mode == TouchAreaMode.grid) {
      final TouchGridCell cell = _cellAt(event.localPosition, area);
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
      if (_activeHandle != TouchEditorFreeHandle.none) {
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
    final TouchGestureArea area = _snapshot.value.area;
    if (area.mode == TouchAreaMode.grid) {
      final TouchGridCell cell = _cellAt(event.localPosition, area);
      if (cell == _lastTouchedCell) return;
      _lastTouchedCell = cell;
      _applyGridCell(cell, paint: _gridPainting);
    } else if (_activeHandle != TouchEditorFreeHandle.none) {
      final NormalizedRect next = _computeDraggedRect(
        event.localPosition,
        _dragStartLocal,
        _dragStartRect,
        _activeHandle,
      );
      _updateArea(
        TouchGestureArea.freeRect(
          next,
          minSpan: _minSpan,
          unknownFields: area.unknownFields,
        ),
        isDragging: true,
        dragReadout: _formatRectPercent(next),
      );
    }
  }

  void _handlePointerUpOrCancel(int pointer) {
    if (pointer != _activePointer) return;
    _activePointer = null;
    _lastTouchedCell = null;
    _activeHandle = TouchEditorFreeHandle.none;
    if (_snapshot.value.isDragging) {
      _updateArea(_snapshot.value.area, isDragging: false, dragReadout: null);
    }
  }

  bool get _canvasSizeIsValid =>
      _canvasSize.width > 1.0 && _canvasSize.height > 1.0;

  double _physYToNorm(double y) =>
      _activeTransform.physicalYToNormalized(y, _canvasSize.height);

  double _normYToPhys(double ny) =>
      _activeTransform.normalizedYToPhysical(ny, _canvasSize.height);

  double _physXToNorm(double x, {required double normalizedY}) =>
      _activeTransform.mapPhysicalXToNormalized(
        x,
        _canvasSize.width,
        normalizedY: normalizedY,
      );

  double _normXToPhys(double nx, {required double normalizedY}) =>
      _activeTransform.mapNormalizedXToPhysical(
        nx,
        _canvasSize.width,
        normalizedY: normalizedY,
      );

  TouchGridCell _cellAt(Offset local, TouchGestureArea area) {
    final double ny = _physYToNorm(local.dy);
    final double nx = _physXToNorm(local.dx, normalizedY: ny);
    final int col = nx >= 1.0
        ? area.cols - 1
        : (nx * area.cols).floor().clamp(0, area.cols - 1);
    final int row = ny >= 1.0
        ? area.rows - 1
        : (ny * area.rows).floor().clamp(0, area.rows - 1);
    return TouchGridCell(row, col);
  }

  void _applyGridCell(TouchGridCell cell, {required bool paint}) {
    final TouchGestureArea area = _snapshot.value.area;
    if (area.mode != TouchAreaMode.grid) return;
    final Set<TouchGridCell> nextCells = Set<TouchGridCell>.of(area.cells);
    if (paint) {
      if (!nextCells.add(cell)) return;
    } else {
      // Never allow unpainting the very last cell.
      if (nextCells.length <= 1 || !nextCells.remove(cell)) return;
    }
    _updateArea(
      TouchGestureArea.grid(
        rows: area.rows,
        cols: area.cols,
        cells: nextCells,
        unknownFields: area.unknownFields,
      ),
      isDragging: true,
    );
  }

  Rect _rectToCanvas(NormalizedRect rect) => Rect.fromLTRB(
    _normXToPhys(rect.left, normalizedY: rect.top),
    _normYToPhys(rect.top),
    _normXToPhys(rect.right, normalizedY: rect.top),
    _normYToPhys(rect.bottom),
  );

  TouchEditorFreeHandle _hitTestFreeHandle(Offset pos, NormalizedRect rect) {
    final List<TouchEditorHandleVisual> handles = computeTouchEditorFreeHandles(
      rect: _rectToCanvas(rect),
      canvasSize: _canvasSize,
    );
    // Prefer corner handles over midpoints on ties.
    TouchEditorFreeHandle best = TouchEditorFreeHandle.none;
    double bestDist = _handleHitRadius;
    for (final bool wantCorner in const <bool>[true, false]) {
      for (final TouchEditorHandleVisual h in handles) {
        if (h.isCorner != wantCorner) continue;
        final double d = (pos - h.center).distance;
        if (d <= bestDist) {
          bestDist = d;
          best = h.handle;
        }
      }
      if (best != TouchEditorFreeHandle.none) return best;
    }

    final double ny = _physYToNorm(pos.dy);
    final double nx = _physXToNorm(pos.dx, normalizedY: ny);
    if (rect.containsPoint(nx, ny)) return TouchEditorFreeHandle.move;
    return TouchEditorFreeHandle.none;
  }

  NormalizedRect _computeDraggedRect(
    Offset current,
    Offset start,
    NormalizedRect base,
    TouchEditorFreeHandle handle,
  ) {
    final double dx =
        _physXToNorm(current.dx, normalizedY: base.top) -
        _physXToNorm(start.dx, normalizedY: base.top);
    final double dy = _physYToNorm(current.dy) - _physYToNorm(start.dy);
    final double minSpan = _minSpan;
    double l = base.left;
    double t = base.top;
    double r = base.right;
    double b = base.bottom;
    switch (handle) {
      case TouchEditorFreeHandle.move:
        final double w = base.width;
        final double h = base.height;
        l = (base.left + dx).clamp(0.0, 1.0 - w);
        t = (base.top + dy).clamp(0.0, 1.0 - h);
        r = l + w;
        b = t + h;
      case TouchEditorFreeHandle.topLeft:
        l = (base.left + dx).clamp(0.0, base.right - minSpan);
        t = (base.top + dy).clamp(0.0, base.bottom - minSpan);
      case TouchEditorFreeHandle.topCenter:
        t = (base.top + dy).clamp(0.0, base.bottom - minSpan);
      case TouchEditorFreeHandle.topRight:
        r = (base.right + dx).clamp(base.left + minSpan, 1.0);
        t = (base.top + dy).clamp(0.0, base.bottom - minSpan);
      case TouchEditorFreeHandle.midRight:
        r = (base.right + dx).clamp(base.left + minSpan, 1.0);
      case TouchEditorFreeHandle.bottomRight:
        r = (base.right + dx).clamp(base.left + minSpan, 1.0);
        b = (base.bottom + dy).clamp(base.top + minSpan, 1.0);
      case TouchEditorFreeHandle.bottomCenter:
        b = (base.bottom + dy).clamp(base.top + minSpan, 1.0);
      case TouchEditorFreeHandle.bottomLeft:
        l = (base.left + dx).clamp(0.0, base.right - minSpan);
        b = (base.bottom + dy).clamp(base.top + minSpan, 1.0);
      case TouchEditorFreeHandle.midLeft:
        l = (base.left + dx).clamp(0.0, base.right - minSpan);
      case TouchEditorFreeHandle.none:
        break;
    }
    return NormalizedRect.clamped(
      left: l,
      top: t,
      right: r,
      bottom: b,
      minSpan: minSpan,
    );
  }

  String _formatRectPercent(NormalizedRect rect) {
    final int w = (rect.width * 100).round();
    final int h = (rect.height * 100).round();
    return '$w% × $h%';
  }

  // ── Save with Red-conflict confirmation ──────────────────────────────────

  Future<void> _handleSavePressed() async {
    final _CanvasSnapshot snap = _snapshot.value;
    final List<TouchGestureDiagnostic<dynamic>> errors = snap.diagnostics
        .where((TouchGestureDiagnostic<dynamic> d) => d.isError)
        .toList(growable: false);

    if (errors.isEmpty) {
      widget.onSave(TouchAreaEditorResult(area: snap.area));
      return;
    }

    final Set<TouchGestureRef> refs = <TouchGestureRef>{};
    final List<String> lines = <String>[];
    for (final TouchGestureDiagnostic<dynamic> d in errors) {
      final bool selfIsPrimary = d.primaryGestureId == widget.gesture.id;
      final String? otherId = selfIsPrimary
          ? d.secondaryGestureId
          : d.primaryGestureId;
      final TouchGestureScope? otherScope = selfIsPrimary
          ? d.secondaryScope
          : d.primaryScope;
      if (otherId != null && otherScope != null) {
        final TouchGestureRef ref = TouchGestureRef(
          scope: otherScope,
          gestureId: otherId,
        );
        if (refs.add(ref)) {
          final String msg = widget.delegate.diagnosticMessage(
            d,
            widget.core,
            focusGestureId: widget.gesture.id,
            includeProfileName: widget.scope == TouchGestureScope.global,
          );
          lines.add('• $msg');
        }
      } else {
        lines.add(
          '• ${widget.delegate.diagnosticMessage(d, widget.core, focusGestureId: widget.gesture.id)}',
        );
      }
    }

    final TouchConflictSaveChoice? choice =
        await showAppDialog<TouchConflictSaveChoice>(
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
                ).pop(TouchConflictSaveChoice.adjust),
                child: Text(t.video_touch_editor_conflict_adjust),
              ),
              FushiFilledButton.tonal(
                onPressed: () => Navigator.of(
                  dialogContext,
                ).pop(TouchConflictSaveChoice.saveAnyway),
                child: Text(t.video_touch_editor_conflict_save_anyway),
              ),
              if (refs.isNotEmpty)
                FushiFilledButton(
                  onPressed: () => Navigator.of(
                    dialogContext,
                  ).pop(TouchConflictSaveChoice.disableConflicting),
                  child: Text(t.video_touch_editor_conflict_disable_other),
                ),
            ],
          ),
        );

    if (!mounted || choice == null) return;
    switch (choice) {
      case TouchConflictSaveChoice.adjust:
        return;
      case TouchConflictSaveChoice.disableConflicting:
        widget.onSave(
          TouchAreaEditorResult(
            area: snap.area,
            disableConflicting: refs.toList(growable: false),
          ),
        );
      case TouchConflictSaveChoice.saveAnyway:
        widget.onSave(TouchAreaEditorResult(area: snap.area));
    }
  }

  Future<void> _showDiagnosticDetailsDialog(
    BuildContext context,
    List<TouchGestureDiagnostic<dynamic>> items,
  ) async {
    final List<String> lines = <String>[
      for (final TouchGestureDiagnostic<dynamic> d in items)
        '• ${widget.delegate.diagnosticMessage(d, widget.core, focusGestureId: widget.gesture.id, includeProfileName: widget.scope == TouchGestureScope.global)}',
    ];
    await showAppDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) => FushiAlertDialog(
        key: const ValueKey<String>('touch-editor-diagnostics-dialog'),
        title: Text(t.video_touch_editor_diagnostics_details_title),
        // FushiAlertDialog already wraps content in FushiDialogContentScroll.
        content: Text(lines.join('\n\n')),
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
    final TouchOrientation deviceOrientation = viewport.height > viewport.width
        ? TouchOrientation.portrait
        : TouchOrientation.landscape;
    final bool useLiveOverlay =
        widget.liveOverlay && deviceOrientation == widget.orientation;
    final EdgeInsets sysInsets = MediaQuery.systemGestureInsetsOf(context);
    final EdgeInsets safeSysEdges = EdgeInsets.fromLTRB(
      math.max(sysInsets.left, _kEditorMinSystemEdgeGuardDp),
      math.max(sysInsets.top, _kEditorMinSystemEdgeGuardDp),
      math.max(sysInsets.right, _kEditorMinSystemEdgeGuardDp),
      math.max(sysInsets.bottom, _kEditorMinSystemEdgeGuardDp),
    );
    final ColorScheme cs = Theme.of(context).colorScheme;
    final bool glass = isGlassDesign(context);
    final FushiAppleColors? apple = glass ? appleColorsOf(context) : null;

    final bool hasSplitLiveRect =
        useLiveOverlay &&
        widget.liveOverlayRect != null &&
        widget.liveOverlayRect!.height > 0;
    final EdgeInsets topSafeInset = MediaQuery.paddingOf(context);
    final Widget canvas = LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final Size nextSize = constraints.biggest;
        _canvasSize = nextSize;
        if (nextSize != _canvasSizeNotifier.value &&
            nextSize.width > 1.0 &&
            nextSize.height > 1.0) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            if (_canvasSizeNotifier.value != nextSize) {
              _canvasSizeNotifier.value = nextSize;
            }
          });
        }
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
                  (BuildContext context, _CanvasSnapshot snap, Widget? _) =>
                      CustomPaint(
                        size: constraints.biggest,
                        painter: _AreaEditorPainter(
                          snapshot: snap,
                          ghosts: _allGhosts,
                          guidePainter: _activeGuidePainter,
                          coordinateTransform: _activeTransform,
                          systemEdges: safeSysEdges,
                          barAtTop: _barAtTop,
                          floatingBarExclusionHeight:
                              (useLiveOverlay && !hasSplitLiveRect)
                              ? (64.0 +
                                    (_barAtTop
                                        ? topSafeInset.top
                                        : topSafeInset.bottom))
                              : 0.0,
                          diagnosticBannerExclusionHeight:
                              (useLiveOverlay && !hasSplitLiveRect)
                              ? (44.0 +
                                    (_barAtTop
                                        ? topSafeInset.bottom
                                        : topSafeInset.top))
                              : 0.0,
                          accent: glass ? apple!.accent : cs.primary,
                          errorColor: glass ? apple!.destructive : cs.error,
                          warningColor: glass
                              ? apple!.warning
                              : const Color(0xFFF59E0B),
                          surfaceDim: Colors.black.withValues(
                            alpha: useLiveOverlay ? 0.30 : 0.0,
                          ),
                          simulated: !useLiveOverlay,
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
            _buildFloatingControlBar(context, snap, simulated: !useLiveOverlay),
      ),
    );

    final Widget diagnosticBannerPadded = AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[_snapshot, _canvasSizeNotifier]),
      builder: (BuildContext context, Widget? _) {
        final _CanvasSnapshot snap = _snapshot.value;
        final Size effectiveSize = _canvasSize.width > 1.0
            ? _canvasSize
            : _canvasSizeNotifier.value;
        final ({String pillLabel, String detailMessage})? edgeAdvisory = widget
            .delegate
            .buildSystemEdgeAdvisory(
              core: _coreWithDraftArea(snap.area),
              gesture: widget.gesture,
              area: snap.area,
              canvasSize: effectiveSize,
              systemEdges: safeSysEdges,
            );
        if (snap.diagnostics.isEmpty &&
            snap.dragReadout == null &&
            edgeAdvisory == null) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: _buildStatusPills(context, snap, edgeAdvisory: edgeAdvisory),
        );
      },
    );

    if (!useLiveOverlay) {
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
                          widget.orientation == TouchOrientation.landscape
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
              top: widget.liveOverlayRect!.bottom,
              bottom: 0,
              child: ColoredBox(color: Colors.black.withValues(alpha: 0.72)),
            ),
            Positioned.fromRect(rect: widget.liveOverlayRect!, child: canvas),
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
              padding: EdgeInsets.only(
                bottom: hasSplitLiveRect ? 96 : (_barAtTop ? 12 : 0),
                top: (!hasSplitLiveRect && !_barAtTop) ? 8 : 0,
              ),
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
    final bool isGrid = snap.area.mode == TouchAreaMode.grid;
    final int presetIdx = _nearestPresetIndex(snap.area);
    final bool canDec = isGrid && presetIdx > 0;
    final bool canInc =
        isGrid && presetIdx < kTouchEditorGridPresets.length - 1;
    final String ghostLabel = switch (snap.ghostMode) {
      TouchGhostMode.competing => t.video_touch_editor_ghost_competing,
      TouchGhostMode.all => t.video_touch_editor_ghost_all,
      TouchGhostMode.off => t.video_touch_editor_ghost_off,
    };
    final IconData ghostIcon = snap.ghostMode == TouchGhostMode.off
        ? FushiIcons.visibilityOff
        : FushiIcons.visibility;

    final Color activeColor = glass ? apple!.accent : cs.primary;
    final Color chevronColor = (glass ? apple!.label : cs.onSurface).withValues(
      alpha: 0.72,
    );
    const ButtonStyle compactTextBtnStyle = ButtonStyle(
      padding: WidgetStatePropertyAll<EdgeInsetsGeometry>(
        EdgeInsets.symmetric(horizontal: 6),
      ),
      visualDensity: VisualDensity.compact,
    );

    final Widget rawMiddleScroll = SingleChildScrollView(
      key: const ValueKey<String>('touch-editor-tools-scroll'),
      controller: _toolsScrollController,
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
            onPressed: () =>
                _setMode(isGrid ? TouchAreaMode.freeRect : TouchAreaMode.grid),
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
          // Guides toggle
          if (_activeGuidePainter != null)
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
                touchOrientationLabel(widget.orientation),
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: glass ? apple!.secondaryLabel : cs.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );

    final Widget middleTools = NotificationListener<ScrollMetricsNotification>(
      onNotification: (ScrollMetricsNotification _) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _syncToolsScrollIndicators(),
        );
        return false;
      },
      child: Stack(
        alignment: Alignment.center,
        children: <Widget>[
          ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (Rect bounds) {
              if (!_canScrollLeft && !_canScrollRight) {
                return const LinearGradient(
                  colors: <Color>[Colors.white, Colors.white],
                ).createShader(bounds);
              }
              final double fadeFrac = bounds.width > 0
                  ? (18.0 / bounds.width).clamp(0.04, 0.22)
                  : 0.1;
              return LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: <Color>[
                  _canScrollLeft ? Colors.transparent : Colors.white,
                  Colors.white,
                  Colors.white,
                  _canScrollRight ? Colors.transparent : Colors.white,
                ],
                stops: <double>[0.0, fadeFrac, 1.0 - fadeFrac, 1.0],
              ).createShader(bounds);
            },
            child: rawMiddleScroll,
          ),
          if (_canScrollLeft)
            Positioned(
              left: 0,
              child: IgnorePointer(
                key: const ValueKey<String>('touch-editor-scroll-hint-left'),
                child: FushiIcon(
                  FushiIcons.chevronLeft,
                  size: 14,
                  color: chevronColor,
                ),
              ),
            ),
          if (_canScrollRight)
            Positioned(
              right: 0,
              child: IgnorePointer(
                key: const ValueKey<String>('touch-editor-scroll-hint-right'),
                child: FushiIcon(
                  FushiIcons.chevronRight,
                  size: 14,
                  color: chevronColor,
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

  Widget _buildStatusPills(
    BuildContext context,
    _CanvasSnapshot snap, {
    ({String pillLabel, String detailMessage})? edgeAdvisory,
  }) {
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

    final List<TouchGestureDiagnostic<dynamic>> errors = snap.diagnostics
        .where((TouchGestureDiagnostic<dynamic> d) => d.isError)
        .toList(growable: false);
    final List<TouchGestureDiagnostic<dynamic>> warnings = snap.diagnostics
        .where((TouchGestureDiagnostic<dynamic> d) => d.isWarning)
        .toList(growable: false);

    if (errors.isNotEmpty) {
      final TouchGestureDiagnostic<dynamic> first = errors.first;
      final String firstOther = widget.delegate.diagnosticOtherLabel(
        first,
        widget.core,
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
                first: widget.delegate.diagnosticMessage(
                  first,
                  widget.core,
                  focusGestureId: widget.gesture.id,
                  includeProfileName: widget.scope == TouchGestureScope.global,
                ),
                count: (errors.length - 1).toString(),
              );
      } else if (firstOther.isNotEmpty &&
          widget.scope != TouchGestureScope.global) {
        label = t.video_touch_editor_conflict_pill_single(other: firstOther);
      } else {
        label = widget.delegate.diagnosticMessage(
          first,
          widget.core,
          focusGestureId: widget.gesture.id,
          includeProfileName: widget.scope == TouchGestureScope.global,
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
      final List<TouchGestureDiagnostic<dynamic>> latencyWarnings = warnings
          .where(
            (TouchGestureDiagnostic<dynamic> d) =>
                d.kind == TouchDiagnosticKind.multiTapLatency,
          )
          .toList(growable: false);
      final List<TouchGestureDiagnostic<dynamic>> otherWarnings = warnings
          .where(
            (TouchGestureDiagnostic<dynamic> d) =>
                d.kind != TouchDiagnosticKind.multiTapLatency,
          )
          .toList(growable: false);

      final String label;
      if (otherWarnings.isEmpty) {
        final TouchGestureDiagnostic<dynamic> first = latencyWarnings.first;
        final int ms =
            first.latencyWindowMs ?? widget.core.settings.multiTapWindowMs;
        if (latencyWarnings.length > 1) {
          label = t.video_touch_editor_latency_pill_multi(
            ms: ms.toString(),
            count: latencyWarnings.length.toString(),
          );
        } else {
          label = t.video_touch_editor_latency_pill_single(
            ms: ms.toString(),
            other: widget.delegate.diagnosticOtherLabel(
              first,
              widget.core,
              focusGestureId: widget.gesture.id,
            ),
          );
        }
      } else {
        final String firstMsg = widget.delegate.diagnosticMessage(
          otherWarnings.first,
          widget.core,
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

    if (edgeAdvisory != null) {
      pills.add(
        _StatusPill(
          key: const ValueKey<String>('touch-editor-system-edge-pill'),
          color: const Color(0xFF0E3A4A).withValues(alpha: 0.90),
          foreground: const Color(0xFF67E8F9),
          icon: FushiIcons.info,
          text: edgeAdvisory.pillLabel,
          onTap: () => unawaited(
            showAppDialog<void>(
              context: context,
              builder: (BuildContext dialogContext) => FushiAlertDialog(
                title: Text(edgeAdvisory.pillLabel),
                content: Text(edgeAdvisory.detailMessage),
                actions: <Widget>[
                  FushiTextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: Text(t.dialog_close),
                  ),
                ],
              ),
            ),
          ),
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
    required this.guidePainter,
    required this.coordinateTransform,
    required this.systemEdges,
    required this.barAtTop,
    required this.floatingBarExclusionHeight,
    required this.diagnosticBannerExclusionHeight,
    required this.accent,
    required this.errorColor,
    required this.warningColor,
    required this.surfaceDim,
    required this.simulated,
  });

  final _CanvasSnapshot snapshot;
  final List<_GhostZone> ghosts;
  final TouchAreaGuidePainterCallback? guidePainter;
  final TouchAreaCoordinateTransform coordinateTransform;
  final EdgeInsets systemEdges;
  final bool barAtTop;
  final double floatingBarExclusionHeight;
  final double diagnosticBannerExclusionHeight;
  final Color accent;
  final Color errorColor;
  final Color warningColor;
  final Color surfaceDim;
  final bool simulated;

  @override
  void paint(Canvas canvas, Size size) {
    if (surfaceDim.a > 0) {
      canvas.drawRect(Offset.zero & size, Paint()..color = surfaceDim);
    }

    final List<Rect> placedLabels = <Rect>[];
    if (floatingBarExclusionHeight > 0) {
      final Rect barRect = barAtTop
          ? Rect.fromLTWH(0, 0, size.width, floatingBarExclusionHeight)
          : Rect.fromLTWH(
              0,
              math.max(0.0, size.height - floatingBarExclusionHeight),
              size.width,
              floatingBarExclusionHeight,
            );
      placedLabels.add(barRect);
    }
    if (diagnosticBannerExclusionHeight > 0) {
      final Rect bannerRect = barAtTop
          ? Rect.fromLTWH(
              0,
              math.max(0.0, size.height - diagnosticBannerExclusionHeight),
              size.width,
              diagnosticBannerExclusionHeight,
            )
          : Rect.fromLTWH(0, 0, size.width, diagnosticBannerExclusionHeight);
      placedLabels.add(bannerRect);
    }

    // 1. Optional domain-specific guides.
    if (snapshot.showGuides && guidePainter != null) {
      guidePainter!(canvas, size, systemEdges, placedLabels);
    }

    // 2. Smart Ghost Layer geometries (Competing / All).
    if (snapshot.ghostMode != TouchGhostMode.off) {
      _paintGhostGeometries(canvas, size);
    }

    // 3. Active edited gesture area (Grid or Free Area body).
    final TouchGestureArea area = snapshot.area;
    if (area.mode == TouchAreaMode.grid) {
      _paintGrid(canvas, size, area);
    } else {
      _paintFreeAreaBody(canvas, size, area.freeRect!);
    }

    // 4. Real-time diagnostic overlays (Red hatched conflicts always visible;
    //    subtle Amber contours only when ghostMode != Off).
    _paintDiagnostics(canvas, size);

    // 5. Ghost labels painted AFTER grid lines & diagnostic borders so no line
    //    crosses through text, with anti-collision and dark translucent pills.
    if (snapshot.ghostMode != TouchGhostMode.off) {
      _paintGhostLabels(canvas, size, placedLabels);
    }

    // 6. Free-area tactile handles stay topmost so all 8 remain crisp.
    if (area.mode == TouchAreaMode.freeRect) {
      _paintFreeAreaHandles(canvas, size, area.freeRect!);
    }
  }

  void _paintGhostGeometries(Canvas canvas, Size size) {
    final bool onlyCompeting = snapshot.ghostMode == TouchGhostMode.competing;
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
    final bool onlyCompeting = snapshot.ghostMode == TouchGhostMode.competing;
    final List<GhostLabelCandidate> candidates = <GhostLabelCandidate>[];
    for (final _GhostZone ghost in ghosts) {
      if (onlyCompeting && !ghost.isCompeting) continue;
      final List<NormalizedRect> rects = ghost.area.toRects();
      if (rects.isEmpty) continue;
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

  void _paintGrid(Canvas canvas, Size size, TouchGestureArea area) {
    final Paint selectedFill = Paint()..color = accent.withValues(alpha: 0.36);
    final Paint selectedBorder = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    final Paint gridLine = Paint()
      ..color = Colors.white.withValues(alpha: 0.32)
      ..strokeWidth = 1.0;

    for (int r = 0; r < area.rows; r++) {
      final double normTop = r / area.rows;
      final double yTop = coordinateTransform.normalizedYToPhysical(
        normTop,
        size.height,
      );
      final double yBot = coordinateTransform.normalizedYToPhysical(
        (r + 1) / area.rows,
        size.height,
      );
      for (int c = 0; c < area.cols; c++) {
        if (area.containsCell(r, c)) {
          final double xLeft = coordinateTransform.mapNormalizedXToPhysical(
            c / area.cols,
            size.width,
            normalizedY: normTop,
          );
          final double xRight = coordinateTransform.mapNormalizedXToPhysical(
            (c + 1) / area.cols,
            size.width,
            normalizedY: normTop,
          );
          canvas.drawRect(
            Rect.fromLTRB(xLeft, yTop, xRight, yBot),
            selectedFill,
          );
        }
      }
    }

    for (int r = 0; r < area.rows; r++) {
      final double normTop = r / area.rows;
      final double yTop = coordinateTransform.normalizedYToPhysical(
        normTop,
        size.height,
      );
      final double yBot = coordinateTransform.normalizedYToPhysical(
        (r + 1) / area.rows,
        size.height,
      );
      for (int c = 1; c < area.cols; c++) {
        final double x = coordinateTransform.mapNormalizedXToPhysical(
          c / area.cols,
          size.width,
          normalizedY: normTop,
        );
        canvas.drawLine(Offset(x, yTop), Offset(x, yBot), gridLine);
      }
    }
    for (int r = 1; r < area.rows; r++) {
      final double y = coordinateTransform.normalizedYToPhysical(
        r / area.rows,
        size.height,
      );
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
    final List<TouchEditorHandleVisual> handles = computeTouchEditorFreeHandles(
      rect: rect,
      canvasSize: size,
    );
    final Paint handleFill = Paint()..color = Colors.white;
    final Paint handleBorder = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;
    for (final TouchEditorHandleVisual h in handles) {
      canvas.drawCircle(h.center, h.radius, handleFill);
      canvas.drawCircle(h.center, h.radius, handleBorder);
    }
  }

  void _paintDiagnostics(Canvas canvas, Size size) {
    for (final TouchGestureDiagnostic<dynamic> d in snapshot.diagnostics) {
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
    coordinateTransform.mapNormalizedXToPhysical(
      r.left,
      size.width,
      normalizedY: r.top,
    ),
    coordinateTransform.normalizedYToPhysical(r.top, size.height),
    coordinateTransform.mapNormalizedXToPhysical(
      r.right,
      size.width,
      normalizedY: r.top,
    ),
    coordinateTransform.normalizedYToPhysical(r.bottom, size.height),
  );

  @override
  bool shouldRepaint(_AreaEditorPainter oldDelegate) =>
      oldDelegate.snapshot != snapshot ||
      oldDelegate.guidePainter != guidePainter ||
      oldDelegate.systemEdges != systemEdges ||
      oldDelegate.barAtTop != barAtTop ||
      oldDelegate.floatingBarExclusionHeight != floatingBarExclusionHeight ||
      oldDelegate.diagnosticBannerExclusionHeight !=
          diagnosticBannerExclusionHeight ||
      oldDelegate.accent != accent ||
      oldDelegate.errorColor != errorColor ||
      oldDelegate.warningColor != warningColor ||
      oldDelegate.simulated != simulated ||
      oldDelegate.coordinateTransform != coordinateTransform;
}

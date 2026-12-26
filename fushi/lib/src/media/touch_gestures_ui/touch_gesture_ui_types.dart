import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:fushi/src/media/touch_gestures/touch_gestures.dart';

/// Ghost overlay visibility mode inside the Visual Area Editor.
enum TouchGhostMode {
  /// Default: shows only other enabled gestures that share the trigger,
  /// multi-tap family, or movement axis.
  competing,

  /// Shows every other enabled gesture in this orientation.
  all,

  /// Clean canvas with no ghost zones.
  off,
}

/// Resolution choice when saving with hard (Red) overlapping conflicts.
enum TouchConflictSaveChoice { adjust, disableConflicting, saveAnyway }

/// Identifier of a conflicting gesture to disable when the user picks
/// "Disable conflicting".
@immutable
class TouchGestureRef {
  const TouchGestureRef({required this.scope, required this.gestureId});

  final TouchGestureScope scope;
  final String gestureId;

  @override
  bool operator ==(Object other) =>
      other is TouchGestureRef &&
      other.scope == scope &&
      other.gestureId == gestureId;

  @override
  int get hashCode => Object.hash(scope, gestureId);
}

/// Result returned when the user saves inside [TouchGestureAreaEditor].
@immutable
class TouchAreaEditorResult {
  const TouchAreaEditorResult({
    required this.area,
    this.disableConflicting = const <TouchGestureRef>[],
  });

  final TouchGestureArea area;
  final List<TouchGestureRef> disableConflicting;
}

/// Optional coordinate bijection used by editors whose canvas maps
/// non-uniformly to normalized coordinates (e.g. Reader `Reserved space` strip
/// and symmetric Landscape trackpad band).
@immutable
class TouchAreaCoordinateTransform {
  const TouchAreaCoordinateTransform({
    required this.physicalYToNormalized,
    required this.normalizedYToPhysical,
    this.physicalXToNormalized,
    this.normalizedXToPhysical,
  });

  final double Function(double physicalY, double canvasHeight)
  physicalYToNormalized;
  final double Function(double normalizedY, double canvasHeight)
  normalizedYToPhysical;

  /// Optional Y-aware horizontal mapping from physical X to normalized `[0..1]`.
  final double Function(
    double physicalX,
    double canvasWidth, {
    required double normalizedY,
  })?
  physicalXToNormalized;

  /// Optional Y-aware horizontal mapping from normalized `[0..1]` to physical X.
  final double Function(
    double normalizedX,
    double canvasWidth, {
    required double normalizedY,
  })?
  normalizedXToPhysical;

  double mapPhysicalXToNormalized(
    double physicalX,
    double canvasWidth, {
    required double normalizedY,
  }) {
    final double Function(
      double physicalX,
      double canvasWidth, {
      required double normalizedY,
    })?
    fn = physicalXToNormalized;
    if (fn != null) {
      return fn(physicalX, canvasWidth, normalizedY: normalizedY);
    }
    return canvasWidth > 0 ? (physicalX / canvasWidth).clamp(0.0, 1.0) : 0.0;
  }

  double mapNormalizedXToPhysical(
    double normalizedX,
    double canvasWidth, {
    required double normalizedY,
  }) {
    final double Function(
      double normalizedX,
      double canvasWidth, {
      required double normalizedY,
    })?
    fn = normalizedXToPhysical;
    if (fn != null) {
      return fn(normalizedX, canvasWidth, normalizedY: normalizedY);
    }
    return normalizedX.clamp(0.0, 1.0) * canvasWidth;
  }

  /// Identity transform mapping `[0..canvasExtent]` linearly to `[0..1]`.
  static const TouchAreaCoordinateTransform identity =
      TouchAreaCoordinateTransform(
        physicalYToNormalized: _identityToNorm,
        normalizedYToPhysical: _identityToPhys,
      );

  static double _identityToNorm(double physicalY, double canvasHeight) =>
      canvasHeight > 0 ? (physicalY / canvasHeight).clamp(0.0, 1.0) : 0.0;

  static double _identityToPhys(double normalizedY, double canvasHeight) =>
      normalizedY.clamp(0.0, 1.0) * canvasHeight;
}

/// Callback invoked when the Visual Area Editor paints optional guides.
///
/// Implementations paint directly onto [canvas] and add any placed label rects
/// (inflated for breathing room) into [placedLabels] so ghost labels dodge them.
typedef TouchAreaGuidePainterCallback =
    void Function(
      Canvas canvas,
      Size size,
      EdgeInsets systemEdges,
      List<Rect> placedLabels,
    );

/// Input candidate passed to [planGhostLabelPlacements].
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
/// latency contours are hidden when [ghostMode] is [TouchGhostMode.off].
bool shouldPaintDiagnosticOverlay({
  required TouchGestureDiagnostic<dynamic> diagnostic,
  required TouchGhostMode ghostMode,
}) => diagnostic.isError || ghostMode != TouchGhostMode.off;

/// Computes non-overlapping label placements for ghost zones.
///
/// Prioritizes smaller / more specific zones over full-screen (`>= 0.90`)
/// zones when they share the same center, breaks ties toward competing zones,
/// omits labels whose zone is too narrow, and skips any label whose padded
/// capsule overlaps an already placed rect (including guide labels).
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

/// Request passed from [TouchGestureManager] to domain-specific area editor
/// hosts (e.g., live paused video overlay or live reader page overlay).
@immutable
class TouchAreaEditorRequest<TAction> {
  const TouchAreaEditorRequest({
    required this.core,
    required this.profileId,
    required this.orientation,
    required this.gesture,
    required this.scope,
    required this.platform,
    this.isNewDraft = false,
  });

  final TouchGestureConfigCore<TAction> core;
  final String profileId;
  final TouchOrientation orientation;
  final TouchGesture<TAction> gesture;
  final TouchGestureScope scope;
  final TouchPlatform platform;
  final bool isNewDraft;
}

/// Domain adapter supplying action labels, validation, presets, and optional
/// domain-specific parameter sections to the shared `touch_gestures_ui/` widgets.
abstract class TouchGestureUiDelegate<TAction> {
  const TouchGestureUiDelegate();

  /// Minimum normalized width/height for free-rectangle areas.
  double get minFreeRectSpan => kTouchMinFreeRectSpan;

  /// Human-readable label for [action].
  String actionLabel(TAction action);

  /// Stable grouping key for [action]'s category header in dropdowns.
  Object actionCategoryKey(TAction action);

  /// Localized category header label for [action].
  String actionCategoryLabel(TAction action);

  /// Concise summary appending active contextual parameters.
  String actionSummary(
    TouchGesture<TAction> gesture,
    TouchGestureConfigCore<TAction> core,
  );

  /// Short readable label for a gesture (`Trigger · Action`).
  String gestureDisplayTitle(
    TouchGesture<TAction> gesture,
    TouchGestureConfigCore<TAction> core,
  );

  /// Returns all user-selectable actions compatible with [trigger].
  List<TAction> selectableActionsFor(TouchTrigger trigger);

  /// Returns a sensible default action when switching a gesture's trigger kind.
  TAction defaultActionFor(TouchTrigger trigger);

  /// Returns default parameter map when selecting [action].
  Map<String, Object?> defaultParamsFor(TAction action);

  /// Whether [trigger] and [action] are compatible.
  bool isTriggerCompatible(TouchTrigger trigger, TAction action);

  /// Whether [action] is reserved for a future milestone and should be swapped
  /// when changing triggers.
  bool isReservedFutureAction(TAction action) => false;

  /// Whether [action] represents `switchGestureProfile`.
  bool isSwitchProfileAction(TAction action);

  /// Returns `true` when [action] is unavailable on [platform].
  bool isActionUnavailableOnPlatform(TAction action, TouchPlatform platform);

  /// Validates a single orientation inside [core].
  List<TouchGestureDiagnostic<dynamic>> analyzeOrientation({
    required TouchGestureConfigCore<TAction> core,
    required String profileId,
    required TouchOrientation orientation,
    required TouchPlatform platform,
  });

  /// Validates a global gesture across every profile (including inactive ones).
  List<TouchGestureDiagnostic<dynamic>> analyzeGlobalGestureAcrossAllProfiles({
    required TouchGestureConfigCore<TAction> core,
    required TouchOrientation orientation,
    required TouchPlatform platform,
    required String focusGlobalGestureId,
  });

  /// Whether the runtime needs an emergency controls-reveal fallback.
  bool needsEmergencyControlsFallback(
    TouchGestureConfigCore<TAction> core, {
    required String profileId,
    required TouchOrientation orientation,
  });

  /// Built-in default preset core.
  TouchGestureConfigCore<TAction> defaultPreset({
    required String defaultProfileName,
  });

  /// Minimal empty preset core.
  TouchGestureConfigCore<TAction> emptyPreset({
    required String defaultProfileName,
  });

  /// Default new-gesture draft when tapping "Add gesture".
  TouchGesture<TAction> createNewGestureDraft({
    required String id,
    required TouchOrientation orientation,
  });

  /// Concise opposing action label for compact status pills.
  String diagnosticOtherLabel(
    TouchGestureDiagnostic<dynamic> diagnostic,
    TouchGestureConfigCore<TAction> core, {
    required String focusGestureId,
  });

  /// Localized diagnostic explanation relative to [focusGestureId].
  String diagnosticMessage(
    TouchGestureDiagnostic<dynamic> diagnostic,
    TouchGestureConfigCore<TAction> core, {
    required String focusGestureId,
    bool includeProfileName = false,
  });

  /// Optional notice widget shown inside the advanced dialog for [action].
  Widget? buildActionNotice({
    required BuildContext context,
    required TAction action,
    required TouchPlatform platform,
  }) => null;

  /// Optional contextual parameters rendered inside the advanced dialog.
  List<Widget> buildContextualParams({
    required BuildContext context,
    required TouchGestureConfigCore<TAction> core,
    required TouchGesture<TAction> draft,
    required bool danglingTarget,
    required void Function(String key, Object? value) updateParam,
    required void Function(Map<String, Object?> nextParams) replaceParams,
  }) => const <Widget>[];

  /// Optional extra sections rendered inside [TouchGestureManager] before the
  /// engine settings accordion (used by Reader `R3b` for Trackpad & Aim).
  List<Widget> buildExtraManagerSections({
    required BuildContext context,
    required TouchGestureConfigCore<TAction> core,
    required TouchOrientation orientation,
    required void Function(TouchGestureConfigCore<TAction> next) commit,
  }) => const <Widget>[];

  /// Optional guide painter callback for the Visual Area Editor.
  TouchAreaGuidePainterCallback? get guidePainter => null;

  /// Optional vertical/horizontal coordinate transform for the Visual Area Editor.
  TouchAreaCoordinateTransform? coordinateTransformFor({
    required TouchGestureConfigCore<TAction> core,
    required TouchOrientation orientation,
    required TouchPlatform platform,
    required bool liveOverlay,
  }) => null;

  /// Optional non-blocking system-edge advisory pill shown in the Area Editor
  /// when the edited gesture genuinely competes with a protected OS edge
  /// direction (returns `null` for Video or non-competing triggers).
  ({String pillLabel, String detailMessage})? buildSystemEdgeAdvisory({
    required TouchGestureConfigCore<TAction> core,
    required TouchGesture<TAction> gesture,
    required TouchGestureArea area,
    required Size canvasSize,
    required EdgeInsets systemEdges,
  }) => null;
}

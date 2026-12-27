import 'package:material_ui/material_ui.dart';

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/touch_gestures/touch_gestures.dart';
import 'package:fushi/src/utils/fushi_icons.dart';

/// Maps Flutter's [TargetPlatform] to the pure-Dart [TouchPlatform] without
/// importing `dart:io` or checking `Platform.isIOS`.
TouchPlatform touchPlatformFromTarget(TargetPlatform target) =>
    switch (target) {
      TargetPlatform.android => TouchPlatform.android,
      TargetPlatform.iOS => TouchPlatform.ios,
      TargetPlatform.windows => TouchPlatform.windows,
      TargetPlatform.macOS => TouchPlatform.macos,
      TargetPlatform.linux => TouchPlatform.linux,
      TargetPlatform.fuchsia => TouchPlatform.android,
    };

/// Localized label for a [TouchOrientation].
String touchOrientationLabel(TouchOrientation orientation) =>
    switch (orientation) {
      TouchOrientation.landscape => t.video_touch_orientation_landscape,
      TouchOrientation.portrait => t.video_touch_orientation_portrait,
    };

/// Localized label for a [TouchTriggerKind] group.
String touchTriggerKindLabel(TouchTriggerKind kind) => switch (kind) {
  TouchTriggerKind.discrete => t.video_touch_trigger_group_discrete,
  TouchTriggerKind.continuous => t.video_touch_trigger_group_continuous,
  TouchTriggerKind.holdAndRelease => t.video_touch_trigger_group_hold,
};

/// Localized label for a [TouchTrigger].
String touchTriggerLabel(TouchTrigger trigger) => switch (trigger) {
  TouchTrigger.singleTap => t.video_touch_trigger_single_tap,
  TouchTrigger.doubleTap => t.video_touch_trigger_double_tap,
  TouchTrigger.tripleTap => t.video_touch_trigger_triple_tap,
  TouchTrigger.longPress => t.video_touch_trigger_long_press,
  TouchTrigger.holdAndRelease => t.video_touch_trigger_hold_and_release,
  TouchTrigger.swipeLeft => t.video_touch_trigger_swipe_left,
  TouchTrigger.swipeRight => t.video_touch_trigger_swipe_right,
  TouchTrigger.swipeUp => t.video_touch_trigger_swipe_up,
  TouchTrigger.swipeDown => t.video_touch_trigger_swipe_down,
  TouchTrigger.dragHorizontal => t.video_touch_trigger_drag_horizontal,
  TouchTrigger.dragVertical => t.video_touch_trigger_drag_vertical,
};

/// Semantic [FushiIcons] icon for a [TouchTrigger].
IconData touchTriggerIcon(TouchTrigger trigger) => switch (trigger) {
  TouchTrigger.singleTap ||
  TouchTrigger.doubleTap ||
  TouchTrigger.tripleTap ||
  TouchTrigger.longPress ||
  TouchTrigger.holdAndRelease => FushiIcons.touch,
  TouchTrigger.swipeLeft ||
  TouchTrigger.swipeRight ||
  TouchTrigger.swipeUp ||
  TouchTrigger.swipeDown => FushiIcons.swipe,
  TouchTrigger.dragHorizontal => FushiIcons.swap,
  TouchTrigger.dragVertical => FushiIcons.swapVert,
};

/// Formats a playback speed concisely (`2x`, `1.5x`, `1.25x`).
String touchFormatSpeed(double speed) {
  final String fixed = speed.toStringAsFixed(2);
  if (fixed.endsWith('00')) return '${fixed.substring(0, fixed.length - 3)}x';
  if (fixed.endsWith('0')) return '${fixed.substring(0, fixed.length - 1)}x';
  return '${fixed}x';
}

/// Finds a gesture by ID across global and profile lists.
TouchGesture<TAction>? findTouchGestureById<TAction>(
  TouchGestureConfigCore<TAction> core, {
  required String profileId,
  required TouchOrientation orientation,
  required String gestureId,
  TouchGestureScope? preferredScope,
}) {
  if (preferredScope == TouchGestureScope.global) {
    for (final TouchGesture<TAction> g in core.globalGestures.gesturesFor(
      orientation,
    )) {
      if (g.id == gestureId) return g;
    }
  }
  final TouchGestureProfile<TAction>? profile = core.profileById(profileId);
  if (profile != null) {
    for (final TouchGesture<TAction> g in profile.gesturesFor(orientation)) {
      if (g.id == gestureId) return g;
    }
  }
  for (final TouchGesture<TAction> g in core.globalGestures.gesturesFor(
    orientation,
  )) {
    if (g.id == gestureId) return g;
  }
  return null;
}

/// Localized label for a [SwipeLookupStartMode].
String swipeLookupStartModeLabel(SwipeLookupStartMode mode) => switch (mode) {
  SwipeLookupStartMode.directional =>
    t.video_touch_param_swipe_start_directional,
  SwipeLookupStartMode.firstWord => t.video_touch_param_swipe_start_first,
};

/// Localized label for a [SwipeLookupSpeedCurve].
String swipeLookupSpeedCurveLabel(SwipeLookupSpeedCurve curve) =>
    switch (curve) {
      SwipeLookupSpeedCurve.linear => t.video_touch_param_swipe_curve_linear,
      SwipeLookupSpeedCurve.balanced =>
        t.video_touch_param_swipe_curve_balanced,
      SwipeLookupSpeedCurve.expressive =>
        t.video_touch_param_swipe_curve_expressive,
    };

/// Localized label for a [SwipeLookupEdgeNavigationMode].
String swipeLookupEdgeNavigationModeLabel(
  SwipeLookupEdgeNavigationMode mode, {
  String? seekLabel,
}) => switch (mode) {
  SwipeLookupEdgeNavigationMode.peek =>
    t.video_touch_param_swipe_edge_mode_peek,
  SwipeLookupEdgeNavigationMode.seek =>
    seekLabel ?? t.video_touch_param_swipe_edge_mode_seek,
};

/// Localized label for a [SwipeLookupHighlightStyle].
String swipeLookupHighlightStyleLabel(
  SwipeLookupHighlightStyle style,
) => switch (style) {
  SwipeLookupHighlightStyle.pill => t.video_touch_param_swipe_style_pill,
  SwipeLookupHighlightStyle.underline =>
    t.video_touch_param_swipe_style_underline,
  SwipeLookupHighlightStyle.outline => t.video_touch_param_swipe_style_outline,
  SwipeLookupHighlightStyle.textColor => t.video_touch_param_swipe_style_color,
};

/// Localized label for a [SwipeLookupHighlightColor].
String swipeLookupHighlightColorLabel(
  SwipeLookupHighlightColor color,
) => switch (color) {
  SwipeLookupHighlightColor.amber => t.video_touch_param_swipe_color_amber,
  SwipeLookupHighlightColor.accent => t.video_touch_param_swipe_color_accent,
  SwipeLookupHighlightColor.cyan => t.video_touch_param_swipe_color_cyan,
  SwipeLookupHighlightColor.lime => t.video_touch_param_swipe_color_lime,
  SwipeLookupHighlightColor.magenta => t.video_touch_param_swipe_color_magenta,
  SwipeLookupHighlightColor.white => t.video_touch_param_swipe_color_white,
};

/// Shared localized diagnostic explanation helper for domain delegates.
String formatTouchDiagnosticMessage<TAction>(
  TouchGestureDiagnostic<dynamic> diagnostic,
  TouchGestureConfigCore<TAction> core, {
  required String focusGestureId,
  required String Function(TouchGesture<TAction> other) formatOther,
  bool includeProfileName = false,
}) {
  final String otherId = diagnostic.primaryGestureId == focusGestureId
      ? (diagnostic.secondaryGestureId ?? '')
      : diagnostic.primaryGestureId;
  final TouchGestureScope? otherScope =
      diagnostic.primaryGestureId == focusGestureId
      ? diagnostic.secondaryScope
      : diagnostic.primaryScope;
  final String profileId = diagnostic.profileId ?? core.activeProfileId;
  final TouchGesture<TAction>? other = otherId.isEmpty
      ? null
      : findTouchGestureById<TAction>(
          core,
          profileId: profileId,
          orientation: diagnostic.orientation,
          gestureId: otherId,
          preferredScope: otherScope,
        );
  final String otherLabel = other != null ? formatOther(other) : otherId;

  final String body = switch (diagnostic.kind) {
    TouchDiagnosticKind.sameTriggerOverlap =>
      t.video_touch_conflict_same_trigger(other: otherLabel),
    TouchDiagnosticKind.continuousVsSwipeSameAxisOverlap =>
      t.video_touch_conflict_drag_swipe(other: otherLabel),
    TouchDiagnosticKind.longPressVsHoldAndReleaseOverlap =>
      t.video_touch_conflict_hold_longpress(other: otherLabel),
    TouchDiagnosticKind.incompatibleTriggerAction =>
      t.video_touch_conflict_incompatible,
    TouchDiagnosticKind.multiTapLatency =>
      t.video_touch_warning_multitap_latency(
        ms: (diagnostic.latencyWindowMs ?? core.settings.multiTapWindowMs)
            .toString(),
        other: otherLabel,
      ),
    TouchDiagnosticKind.danglingProfileTarget =>
      t.video_touch_warning_dangling_profile,
    TouchDiagnosticKind.platformUnavailableAction =>
      t.video_touch_warning_platform_unavailable,
  };

  if (includeProfileName &&
      diagnostic.profileId != null &&
      diagnostic.isError) {
    final String profileName =
        core.profileById(diagnostic.profileId!)?.name ?? diagnostic.profileId!;
    return t.video_touch_global_conflict_in_profile(
      profile: profileName,
      other: otherLabel,
    );
  }
  return body;
}

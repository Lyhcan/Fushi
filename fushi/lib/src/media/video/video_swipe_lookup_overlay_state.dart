import 'package:material_ui/material_ui.dart';

import 'package:fushi/src/media/touch_gestures_ui/swipe_lookup_overlay_widgets.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_catalog.dart';
import 'package:fushi_audio/fushi_audio.dart' show AudioCue;

export 'package:fushi/src/media/touch_gestures_ui/swipe_lookup_overlay_widgets.dart'
    show
        SwipeLookupCancelPill,
        SwipeLookupEdgeBadge,
        SwipeLookupPaintLayer,
        SwipeLookupPeekBadge,
        SwipeLookupPeekBadgeSlot,
        groupSwipeLookupRectsByLine,
        paintSwipeLookupWordRects,
        resolveSwipeLookupHighlightColor,
        swipeLookupRectListsEqual;

/// Backward-compatible alias for [SwipeLookupPaintLayer].
typedef VideoSwipeLookupPaintLayer = SwipeLookupPaintLayer;

/// Backward-compatible alias for [SwipeLookupPeekBadge].
typedef VideoSwipeLookupPeekBadge = SwipeLookupPeekBadge;

/// Backward-compatible alias for [SwipeLookupPeekBadgeSlot].
typedef VideoSwipeLookupPeekBadgeSlot = SwipeLookupPeekBadgeSlot;

/// Backward-compatible alias for [SwipeLookupCancelPill].
typedef VideoSwipeLookupCancelPill = SwipeLookupCancelPill;

/// Backward-compatible alias for [SwipeLookupEdgeBadge].
typedef VideoSwipeLookupEdgeBadge = SwipeLookupEdgeBadge;

/// High-frequency immutable overlay state emitted at 120 Hz during Swipe-to-Lookup.
///
/// Consumed exclusively via `ValueNotifier<VideoSwipeLookupOverlayState?>` inside
/// [VideoSubtitleOverlay] and [VideoPortraitCurrentCue] so `VideoFushiPage` performs
/// **zero rebuilds** while scrubbing across words.
@immutable
class VideoSwipeLookupOverlayState {
  const VideoSwipeLookupOverlayState({
    required this.cue,
    required this.sentence,
    required this.graphemeStart,
    required this.graphemeEnd,
    required this.tokenIndex,
    required this.tokenCount,
    required this.style,
    required this.color,
    this.customColorArgb,
    this.isCancelling = false,
    this.cancelProgress = 0.0,
    this.edgeDirection = 0,
    this.edgeTension = 0.0,
    this.fromSilence = false,
    this.peekCueOffset = 0,
    this.showPeekOffsetBadge = true,
    this.showEdgeIndicator = true,
    this.showCancelPill = true,
  });

  final AudioCue cue;
  final String sentence;
  final int graphemeStart;
  final int graphemeEnd;
  final int tokenIndex;
  final int tokenCount;
  final VideoSwipeLookupHighlightStyle style;
  final VideoSwipeLookupHighlightColor color;
  final int? customColorArgb;
  final bool isCancelling;
  final double cancelProgress;

  /// `-1` pushing left/previous cue, `+1` pushing right/next cue, `0` neutral.
  final int edgeDirection;

  /// Normalized tension `[0.0, 1.0]` before an edge cue jump triggers.
  final double edgeTension;

  /// Whether the snapshot cue was pulled from a silence gap.
  final bool fromSilence;

  /// Relative cue offset in Peek mode (`-1`, `+2`, `0` at initial cue).
  final int peekCueOffset;

  /// Whether to render [VideoSwipeLookupPeekBadge] when [peekCueOffset] != 0.
  final bool showPeekOffsetBadge;

  /// Whether to render [VideoSwipeLookupEdgeBadge] under edge tension.
  final bool showEdgeIndicator;

  /// Whether to render [VideoSwipeLookupCancelPill] when cancelling.
  final bool showCancelPill;

  @override
  bool operator ==(Object other) =>
      other is VideoSwipeLookupOverlayState &&
      identical(other.cue, cue) &&
      other.sentence == sentence &&
      other.graphemeStart == graphemeStart &&
      other.graphemeEnd == graphemeEnd &&
      other.tokenIndex == tokenIndex &&
      other.tokenCount == tokenCount &&
      other.style == style &&
      other.color == color &&
      other.customColorArgb == customColorArgb &&
      other.isCancelling == isCancelling &&
      other.cancelProgress == cancelProgress &&
      other.edgeDirection == edgeDirection &&
      other.edgeTension == edgeTension &&
      other.fromSilence == fromSilence &&
      other.peekCueOffset == peekCueOffset &&
      other.showPeekOffsetBadge == showPeekOffsetBadge &&
      other.showEdgeIndicator == showEdgeIndicator &&
      other.showCancelPill == showCancelPill;

  @override
  int get hashCode => Object.hash(
    identityHashCode(cue),
    sentence,
    graphemeStart,
    graphemeEnd,
    tokenIndex,
    tokenCount,
    style,
    color,
    customColorArgb,
    isCancelling,
    cancelProgress,
    edgeDirection,
    edgeTension,
    fromSilence,
    peekCueOffset,
    showPeekOffsetBadge,
    showEdgeIndicator,
    showCancelPill,
  );
}

/// Resolved highlight appearance descriptor for [SubtitleTranscriptText].
@immutable
class VideoSwipeLookupHighlightSpec {
  const VideoSwipeLookupHighlightSpec({
    required this.start,
    required this.count,
    required this.style,
    required this.color,
    this.dimmed = false,
  });

  final int start;
  final int count;
  final VideoSwipeLookupHighlightStyle style;
  final Color color;
  final bool dimmed;

  @override
  bool operator ==(Object other) =>
      other is VideoSwipeLookupHighlightSpec &&
      other.start == start &&
      other.count == count &&
      other.style == style &&
      other.color == color &&
      other.dimmed == dimmed;

  @override
  int get hashCode => Object.hash(start, count, style, color, dimmed);
}

/// Maps a curated [VideoSwipeLookupHighlightColor] token (or optional custom
/// opaque RGB [customColorArgb]) to a high-contrast color.
Color resolveVideoSwipeLookupHighlightColor(
  VideoSwipeLookupHighlightColor token,
  ColorScheme scheme, {
  int? customColorArgb,
}) => resolveSwipeLookupHighlightColor(
  token,
  scheme,
  customColorArgb: customColorArgb,
);

/// Shared pure-canvas renderer forwarding to [paintSwipeLookupWordRects].
void paintVideoSwipeLookupWordRects({
  required Canvas canvas,
  required List<Rect> lineRects,
  required VideoSwipeLookupHighlightStyle style,
  required Color color,
  required VideoSwipeLookupPaintLayer layer,
  bool dimmed = false,
  double bleedX = 4.0,
  double bleedY = 2.0,
}) => paintSwipeLookupWordRects(
  canvas: canvas,
  lineRects: lineRects,
  style: style,
  color: color,
  layer: layer,
  dimmed: dimmed,
  bleedX: bleedX,
  bleedY: bleedY,
);

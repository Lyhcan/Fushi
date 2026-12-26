import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_catalog.dart';
import 'package:fushi/src/utils/components/fushi_motion_tokens.dart';
import 'package:fushi/src/utils/components/glass/fushi_icon.dart';
import 'package:fushi/src/utils/fushi_icons.dart';
import 'package:fushi_audio/fushi_audio.dart' show AudioCue;

/// Visual paint pass used by Swipe-to-Lookup word highlight painters.
enum VideoSwipeLookupPaintLayer {
  /// Drawn behind glyphs and outlines (used by `pill`).
  backdrop,

  /// Drawn in front of glyphs (used by `underline`, `outline`, `textColor`).
  foreground,
}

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
}) {
  if (customColorArgb != null) {
    return Color(0xFF000000 | (customColorArgb & 0xFFFFFF));
  }
  return switch (token) {
    VideoSwipeLookupHighlightColor.amber => const Color(0xFFFFB300),
    VideoSwipeLookupHighlightColor.accent => scheme.primary,
    VideoSwipeLookupHighlightColor.cyan => const Color(0xFF00D4FF),
    VideoSwipeLookupHighlightColor.lime => const Color(0xFF7CFF5B),
    VideoSwipeLookupHighlightColor.magenta => const Color(0xFFFF4D9D),
    VideoSwipeLookupHighlightColor.white => const Color(0xFFFFFFFF),
  };
}

/// Groups per-character rectangles into contiguous visual line bands so
/// multi-line wrapped words render cleanly without internal seams.
List<Rect> groupSwipeLookupRectsByLine(List<Rect> charRects) {
  final List<Rect> bands = <Rect>[];
  for (final Rect rect in charRects) {
    if (rect.isEmpty) continue;
    if (bands.isNotEmpty &&
        (bands.last.center.dy - rect.center.dy).abs() < rect.height * 0.55) {
      bands.last = bands.last.expandToInclude(rect);
    } else {
      bands.add(rect);
    }
  }
  return bands;
}

/// Shared pure-canvas renderer for all 4 Swipe-to-Lookup highlight styles.
///
/// Used identically by `VideoSubtitleOverlay`, `SubtitleTranscriptText`
/// (Portrait study mode), and the Advanced Sheet live mini-preview.
void paintVideoSwipeLookupWordRects({
  required Canvas canvas,
  required List<Rect> lineRects,
  required VideoSwipeLookupHighlightStyle style,
  required Color color,
  required VideoSwipeLookupPaintLayer layer,
  bool dimmed = false,
  double bleedX = 4.0,
  double bleedY = 2.0,
}) {
  if (lineRects.isEmpty) return;
  final double dimFactor = dimmed ? 0.22 : 1.0;

  switch (style) {
    case VideoSwipeLookupHighlightStyle.pill:
      if (layer != VideoSwipeLookupPaintLayer.backdrop) return;
      final Paint fill = Paint()
        ..color = color.withValues(alpha: 0.42 * dimFactor);
      const Radius radius = Radius.circular(6.0);
      for (int i = 0; i < lineRects.length; i++) {
        final bool first = i == 0;
        final bool last = i == lineRects.length - 1;
        final Rect r = EdgeInsets.fromLTRB(
          first ? bleedX : 0.0,
          bleedY,
          last ? bleedX : 0.0,
          bleedY,
        ).inflateRect(lineRects[i]);
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            r,
            topLeft: first ? radius : Radius.zero,
            bottomLeft: first ? radius : Radius.zero,
            topRight: last ? radius : Radius.zero,
            bottomRight: last ? radius : Radius.zero,
          ),
          fill,
        );
      }
      return;

    case VideoSwipeLookupHighlightStyle.underline:
      if (layer != VideoSwipeLookupPaintLayer.foreground) return;
      final Paint shadowPaint = Paint()
        ..color = const Color(0xCC000000).withValues(alpha: 0.72 * dimFactor);
      final Paint barPaint = Paint()
        ..color = color.withValues(alpha: 0.96 * dimFactor);
      for (final Rect line in lineRects) {
        final Rect bar = Rect.fromLTRB(
          line.left - 1.5,
          line.bottom + 1.0,
          line.right + 1.5,
          line.bottom + 4.2,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            bar.shift(const Offset(0, 1.0)),
            const Radius.circular(2.0),
          ),
          shadowPaint,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(bar, const Radius.circular(2.0)),
          barPaint,
        );
      }
      return;

    case VideoSwipeLookupHighlightStyle.outline:
      if (layer != VideoSwipeLookupPaintLayer.foreground) return;
      final Paint haloPaint = Paint()
        ..color = const Color(0xCC000000).withValues(alpha: 0.70 * dimFactor)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.0;
      final Paint strokePaint = Paint()
        ..color = color.withValues(alpha: 0.95 * dimFactor)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0;
      const Radius radius = Radius.circular(6.0);
      for (int i = 0; i < lineRects.length; i++) {
        final bool first = i == 0;
        final bool last = i == lineRects.length - 1;
        final Rect r = EdgeInsets.fromLTRB(
          first ? bleedX : 0.0,
          bleedY,
          last ? bleedX : 0.0,
          bleedY,
        ).inflateRect(lineRects[i]);
        final RRect rr = RRect.fromRectAndCorners(
          r,
          topLeft: first ? radius : Radius.zero,
          bottomLeft: first ? radius : Radius.zero,
          topRight: last ? radius : Radius.zero,
          bottomRight: last ? radius : Radius.zero,
        );
        canvas.drawRRect(rr, haloPaint);
        canvas.drawRRect(rr, strokePaint);
      }
      return;

    case VideoSwipeLookupHighlightStyle.textColor:
      if (layer != VideoSwipeLookupPaintLayer.backdrop) return;
      // Soft high-contrast tint backing ensures colored text remains legible
      // even over bright video frames or colored `.ass` subtitles.
      final Paint backing = Paint()
        ..color = const Color(0x99000000).withValues(alpha: 0.45 * dimFactor);
      const Radius radius = Radius.circular(5.0);
      for (int i = 0; i < lineRects.length; i++) {
        final bool first = i == 0;
        final bool last = i == lineRects.length - 1;
        final Rect r = EdgeInsets.fromLTRB(
          first ? 2.5 : 0.0,
          1.0,
          last ? 2.5 : 0.0,
          1.0,
        ).inflateRect(lineRects[i]);
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            r,
            topLeft: first ? radius : Radius.zero,
            bottomLeft: first ? radius : Radius.zero,
            topRight: last ? radius : Radius.zero,
            bottomRight: last ? radius : Radius.zero,
          ),
          backing,
        );
      }
      return;
  }
}

/// Compact badge displayed when peeking adjacent subtitles without seeking.
class VideoSwipeLookupPeekBadge extends StatelessWidget {
  const VideoSwipeLookupPeekBadge({
    required this.offset,
    required this.accentColor,
    super.key,
  });

  /// Relative cue offset (e.g. `-1`, `+2`).
  final int offset;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    final String label = offset > 0 ? '+$offset' : '$offset';
    return DecoratedBox(
      key: const ValueKey<String>('video-swipe-lookup-peek-badge'),
      decoration: BoxDecoration(
        color: const Color(0xCC000000),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: accentColor.withValues(alpha: 0.65),
          width: 1.2,
        ),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x55000000),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            FushiIcon(FushiIcons.visibility, size: 14, color: accentColor),
            const SizedBox(width: 4),
            Text(
              label,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: const Color(0xFFFFFFFF),
                fontWeight: FontWeight.w700,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Stationary fade-only slot for [VideoSwipeLookupPeekBadge].
///
/// Fades smoothly in place on `0 → ±1` and out on `±N → 0`, while keeping the
/// badge mounted and stationary without restarting any animation when switching
/// between non-zero offsets (e.g. `-1 → -2 → -1 → +1`).
class VideoSwipeLookupPeekBadgeSlot extends StatefulWidget {
  const VideoSwipeLookupPeekBadgeSlot({
    required this.visible,
    required this.offset,
    required this.accentColor,
    this.padding = EdgeInsets.zero,
    super.key,
  });

  final bool visible;
  final int offset;
  final Color accentColor;
  final EdgeInsetsGeometry padding;

  @override
  State<VideoSwipeLookupPeekBadgeSlot> createState() =>
      _VideoSwipeLookupPeekBadgeSlotState();
}

class _VideoSwipeLookupPeekBadgeSlotState
    extends State<VideoSwipeLookupPeekBadgeSlot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _opacity;
  late int _displayOffset;

  @override
  void initState() {
    super.initState();
    _displayOffset = widget.offset;
    _controller = AnimationController(
      vsync: this,
      value: widget.visible ? 1.0 : 0.0,
      duration: FushiMotion.short,
      reverseDuration: FushiMotion.short,
    )..addStatusListener(_handleStatusChanged);
    _opacity = CurvedAnimation(
      parent: _controller,
      curve: FushiMotion.enter,
      reverseCurve: FushiMotion.exit,
    );
  }

  void _handleStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && mounted) {
      setState(() {});
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final Duration duration = fushiMotionDuration(context, FushiMotion.short);
    _controller.duration = duration;
    _controller.reverseDuration = duration;
  }

  @override
  void didUpdateWidget(VideoSwipeLookupPeekBadgeSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible) {
      _displayOffset = widget.offset;
      if (!oldWidget.visible) {
        if (_controller.duration == Duration.zero) {
          _controller.value = 1.0;
        } else {
          _controller.forward();
        }
      }
    } else if (oldWidget.visible) {
      if (_controller.reverseDuration == Duration.zero) {
        _controller.value = 0.0;
      } else {
        _controller.reverse();
      }
    }
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_handleStatusChanged);
    _opacity.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.visible && _controller.isDismissed) {
      return const SizedBox.shrink();
    }
    final Widget badge = FadeTransition(
      opacity: _opacity,
      child: VideoSwipeLookupPeekBadge(
        offset: _displayOffset,
        accentColor: widget.accentColor,
      ),
    );
    if (widget.padding == EdgeInsets.zero) return badge;
    return Padding(padding: widget.padding, child: badge);
  }
}

/// Compact pill displayed when perpendicular cancel threshold is crossed.
class VideoSwipeLookupCancelPill extends StatelessWidget {
  const VideoSwipeLookupCancelPill({super.key});

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return DecoratedBox(
      key: const ValueKey<String>('video-swipe-lookup-cancel-pill'),
      decoration: BoxDecoration(
        color: cs.errorContainer.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: cs.error.withValues(alpha: 0.55)),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            FushiIcon(FushiIcons.cancel, size: 15, color: cs.onErrorContainer),
            const SizedBox(width: 6),
            Text(
              t.video_touch_swipe_lookup_release_to_cancel,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: cs.onErrorContainer,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Discrete chevron + fill meter rendered beside the cue edge under tension.
class VideoSwipeLookupEdgeBadge extends StatelessWidget {
  const VideoSwipeLookupEdgeBadge({
    required this.direction,
    required this.tension,
    required this.accentColor,
    super.key,
  });

  /// `-1` previous cue (left), `+1` next cue (right).
  final int direction;
  final double tension;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    final double clamped = tension.clamp(0.0, 1.0);
    final double nudge = direction * clamped * 5.0;
    return Transform.translate(
      offset: Offset(nudge, 0),
      child: DecoratedBox(
        key: ValueKey<String>(
          direction < 0
              ? 'video-swipe-lookup-edge-prev'
              : 'video-swipe-lookup-edge-next',
        ),
        decoration: BoxDecoration(
          color: const Color(0xCC000000),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: accentColor.withValues(alpha: 0.45 + 0.55 * clamped),
            width: 1.5,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              FushiIcon(
                direction < 0
                    ? FushiIcons.chevronLeft
                    : FushiIcons.chevronRight,
                size: 18,
                color: accentColor,
              ),
              const SizedBox(height: 2),
              SizedBox(
                width: 22,
                height: 3,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: Stack(
                    children: <Widget>[
                      const ColoredBox(
                        color: Color(0x33FFFFFF),
                        child: SizedBox.expand(),
                      ),
                      FractionallySizedBox(
                        heightFactor: 1,
                        widthFactor: clamped,
                        alignment: direction < 0
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: ColoredBox(color: accentColor),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Equality check for lists of rects (used by painters if caching).
bool swipeLookupRectListsEqual(List<Rect> a, List<Rect> b) => listEquals(a, b);

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/touch_gestures/touch_gesture_types.dart';
import 'package:fushi/src/utils/components/fushi_motion_tokens.dart';
import 'package:fushi/src/utils/components/glass/fushi_icon.dart';
import 'package:fushi/src/utils/fushi_icons.dart';

/// Visual paint pass used by Swipe-to-Lookup word highlight painters.
///
/// Design-system neutral shared overlay primitives for Video (`G4`) and Reader
/// (`R4a`); kept outside `media/touch_gestures/` so the domain core remains
/// 100% pure Dart.
enum SwipeLookupPaintLayer {
  /// Drawn behind glyphs and outlines (used by `pill` and `textColor` backing).
  backdrop,

  /// Drawn in front of glyphs (used by `underline` and `outline`).
  foreground,
}

/// Maps a curated [SwipeLookupHighlightColor] token (or optional custom
/// opaque RGB [customColorArgb]) to a high-contrast color.
Color resolveSwipeLookupHighlightColor(
  SwipeLookupHighlightColor token,
  ColorScheme scheme, {
  int? customColorArgb,
}) {
  if (customColorArgb != null) {
    return Color(0xFF000000 | (customColorArgb & 0xFFFFFF));
  }
  return switch (token) {
    SwipeLookupHighlightColor.amber => const Color(0xFFFFB300),
    SwipeLookupHighlightColor.accent => scheme.primary,
    SwipeLookupHighlightColor.cyan => const Color(0xFF00D4FF),
    SwipeLookupHighlightColor.lime => const Color(0xFF7CFF5B),
    SwipeLookupHighlightColor.magenta => const Color(0xFFFF4D9D),
    SwipeLookupHighlightColor.white => const Color(0xFFFFFFFF),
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
/// Used identically by Video (`VideoSubtitleOverlay`, `SubtitleTranscriptText`,
/// Advanced Sheet preview) and Reader (`ReaderSwipeLookupOverlay` mini-strip).
void paintSwipeLookupWordRects({
  required Canvas canvas,
  required List<Rect> lineRects,
  required SwipeLookupHighlightStyle style,
  required Color color,
  required SwipeLookupPaintLayer layer,
  bool dimmed = false,
  double bleedX = 4.0,
  double bleedY = 2.0,
  bool paintTextColorBacking = true,
}) {
  if (lineRects.isEmpty) return;
  final double dimFactor = dimmed ? 0.22 : 1.0;

  switch (style) {
    case SwipeLookupHighlightStyle.pill:
      if (layer != SwipeLookupPaintLayer.backdrop) return;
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

    case SwipeLookupHighlightStyle.underline:
      if (layer != SwipeLookupPaintLayer.foreground) return;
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

    case SwipeLookupHighlightStyle.outline:
      if (layer != SwipeLookupPaintLayer.foreground) return;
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

    case SwipeLookupHighlightStyle.textColor:
      if (!paintTextColorBacking || layer != SwipeLookupPaintLayer.backdrop) {
        return;
      }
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

/// Compact badge displayed when peeking adjacent sentences/subtitles without
/// seeking.
class SwipeLookupPeekBadge extends StatelessWidget {
  const SwipeLookupPeekBadge({
    required this.offset,
    required this.accentColor,
    this.badgeKey = const ValueKey<String>('video-swipe-lookup-peek-badge'),
    super.key,
  });

  /// Relative cue offset (e.g. `-1`, `+2`).
  final int offset;
  final Color accentColor;
  final Key badgeKey;

  @override
  Widget build(BuildContext context) {
    final String label = offset > 0 ? '+$offset' : '$offset';
    return DecoratedBox(
      key: badgeKey,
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

/// Stationary fade-only slot for [SwipeLookupPeekBadge].
///
/// Fades smoothly in place on `0 → ±1` and out on `±N → 0`, while keeping the
/// badge mounted and stationary without restarting any animation when switching
/// between non-zero offsets (e.g. `-1 → -2 → -1 → +1`).
class SwipeLookupPeekBadgeSlot extends StatefulWidget {
  const SwipeLookupPeekBadgeSlot({
    required this.visible,
    required this.offset,
    required this.accentColor,
    this.padding = EdgeInsets.zero,
    this.badgeKey = const ValueKey<String>('video-swipe-lookup-peek-badge'),
    super.key,
  });

  final bool visible;
  final int offset;
  final Color accentColor;
  final EdgeInsetsGeometry padding;
  final Key badgeKey;

  @override
  State<SwipeLookupPeekBadgeSlot> createState() =>
      _SwipeLookupPeekBadgeSlotState();
}

class _SwipeLookupPeekBadgeSlotState extends State<SwipeLookupPeekBadgeSlot>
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
  void didUpdateWidget(SwipeLookupPeekBadgeSlot oldWidget) {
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
      child: SwipeLookupPeekBadge(
        offset: _displayOffset,
        accentColor: widget.accentColor,
        badgeKey: widget.badgeKey,
      ),
    );
    if (widget.padding == EdgeInsets.zero) return badge;
    return Padding(padding: widget.padding, child: badge);
  }
}

/// Compact pill displayed when perpendicular cancel threshold is crossed.
///
/// Reuses existing `t.video_touch_swipe_lookup_release_to_cancel` key so
/// Stage R4a introduces zero i18n edits.
class SwipeLookupCancelPill extends StatelessWidget {
  const SwipeLookupCancelPill({
    this.pillKey = const ValueKey<String>('video-swipe-lookup-cancel-pill'),
    super.key,
  });

  final Key pillKey;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return DecoratedBox(
      key: pillKey,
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
class SwipeLookupEdgeBadge extends StatelessWidget {
  const SwipeLookupEdgeBadge({
    required this.direction,
    required this.tension,
    required this.accentColor,
    this.prevKey = const ValueKey<String>('video-swipe-lookup-edge-prev'),
    this.nextKey = const ValueKey<String>('video-swipe-lookup-edge-next'),
    super.key,
  });

  /// `-1` previous cue (left), `+1` next cue (right).
  final int direction;
  final double tension;
  final Color accentColor;
  final Key prevKey;
  final Key nextKey;

  @override
  Widget build(BuildContext context) {
    final double clamped = tension.clamp(0.0, 1.0);
    final double nudge = direction * clamped * 5.0;
    return Transform.translate(
      offset: Offset(nudge, 0),
      child: DecoratedBox(
        key: direction < 0 ? prevKey : nextKey,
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

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import 'package:fushi/src/media/touch_gestures/touch_gesture_types.dart';
import 'package:fushi/src/media/touch_gestures_ui/swipe_lookup_overlay_widgets.dart';
import 'package:fushi/src/utils/adaptive/adaptive_platform.dart'
    show FushiGlassMaterial, glassMaterialOf, isGlassDesign;
import 'package:fushi/src/utils/components/fushi_motion_tokens.dart'
    show FushiMotion, fushiMotionDuration;

/// Immutable high-frequency state emitted at 120 Hz for Reader Swipe-to-Lookup.
///
/// Consumed exclusively through `ValueNotifier<ReaderSwipeLookupOverlayState?>`
/// so `ReaderFushiPage` performs zero rebuilds during word scrubbing.
@immutable
class ReaderSwipeLookupOverlayState {
  const ReaderSwipeLookupOverlayState({
    required this.sentence,
    required this.graphemeStart,
    required this.graphemeEnd,
    required this.tokenIndex,
    required this.tokenCount,
    required this.showMiniStrip,
    required this.style,
    required this.color,
    this.customColorArgb,
    this.stripPosition = SwipeLookupFloatingStripPosition.upperThird,
    this.pinnedForPopup = false,
    this.isCancelling = false,
    this.cancelProgress = 0.0,
    this.edgeDirection = 0,
    this.edgeTension = 0.0,
    this.peekCueOffset = 0,
    this.showPeekOffsetBadge = true,
    this.showEdgeIndicator = true,
    this.showCancelPill = true,
    this.chapterLabel,
  });

  final String sentence;
  final int graphemeStart;
  final int graphemeEnd;
  final int tokenIndex;
  final int tokenCount;
  final bool showMiniStrip;
  final bool pinnedForPopup;
  final SwipeLookupFloatingStripPosition stripPosition;
  final SwipeLookupHighlightStyle style;
  final SwipeLookupHighlightColor color;
  final int? customColorArgb;
  final bool isCancelling;
  final double cancelProgress;

  /// `-1` pushing previous cue/sentence, `+1` pushing next, `0` neutral.
  final int edgeDirection;
  final double edgeTension;
  final int peekCueOffset;
  final bool showPeekOffsetBadge;
  final bool showEdgeIndicator;
  final bool showCancelPill;
  final String? chapterLabel;

  /// Whether any Flutter widget needs to be painted over the WebView (and
  /// therefore whether `PopupBodyStaticLayerGate.gestureOsdChanged` should be
  /// active).
  bool get needsStaticLayer {
    if (showMiniStrip) return true;
    if (pinnedForPopup) return false;
    if (showPeekOffsetBadge && peekCueOffset != 0) return true;
    if (showEdgeIndicator && edgeDirection != 0 && edgeTension > 0.0) {
      return true;
    }
    if (showCancelPill && isCancelling) return true;
    return false;
  }

  @override
  bool operator ==(Object other) =>
      other is ReaderSwipeLookupOverlayState &&
      other.sentence == sentence &&
      other.graphemeStart == graphemeStart &&
      other.graphemeEnd == graphemeEnd &&
      other.tokenIndex == tokenIndex &&
      other.tokenCount == tokenCount &&
      other.showMiniStrip == showMiniStrip &&
      other.pinnedForPopup == pinnedForPopup &&
      other.stripPosition == stripPosition &&
      other.style == style &&
      other.color == color &&
      other.customColorArgb == customColorArgb &&
      other.isCancelling == isCancelling &&
      other.cancelProgress == cancelProgress &&
      other.edgeDirection == edgeDirection &&
      other.edgeTension == edgeTension &&
      other.peekCueOffset == peekCueOffset &&
      other.showPeekOffsetBadge == showPeekOffsetBadge &&
      other.showEdgeIndicator == showEdgeIndicator &&
      other.showCancelPill == showCancelPill &&
      other.chapterLabel == chapterLabel;

  @override
  int get hashCode => Object.hashAll(<Object?>[
    sentence,
    graphemeStart,
    graphemeEnd,
    tokenIndex,
    tokenCount,
    showMiniStrip,
    pinnedForPopup,
    stripPosition,
    style,
    color,
    customColorArgb,
    isCancelling,
    cancelProgress,
    edgeDirection,
    edgeTension,
    peekCueOffset,
    showPeekOffsetBadge,
    showEdgeIndicator,
    showCancelPill,
    chapterLabel,
  ]);
}

/// Pure symmetric layout geometry computed for [ReaderSwipeLookupOverlay].
@immutable
class ReaderSwipeLookupLayout {
  const ReaderSwipeLookupLayout({
    required this.stripRect,
    required this.safeTop,
    required this.safeBottom,
    required this.horizontalMargin,
    required this.isCompactHeight,
    required this.maxLines,
    required this.verticalPadding,
    required this.cancelAboveStrip,
  });

  final Rect stripRect;
  final double safeTop;
  final double safeBottom;
  final double horizontalMargin;
  final bool isCompactHeight;
  final int maxLines;
  final double verticalPadding;
  final bool cancelAboveStrip;
}

/// Computes 100% horizontally symmetric placement for the floating mini-strip
/// across Portrait, Landscape (left/right camera cutout, 180° rotation), and
/// compact-height screens.
@visibleForTesting
ReaderSwipeLookupLayout computeReaderSwipeLookupLayout({
  required Size screenSize,
  required double viewPaddingLeft,
  required double viewPaddingRight,
  required double viewPaddingTop,
  required double viewPaddingBottom,
  required double topChromeInset,
  required double bottomReserve,
  required SwipeLookupFloatingStripPosition position,
  required double estimatedStripHeight,
}) {
  final double symSide = math.max(viewPaddingLeft, viewPaddingRight);
  final double hMargin = math.max(16.0, symSide + 12.0);
  final double maxAvailW = math.max(0.0, screenSize.width - hMargin * 2.0);
  final double stripWidth = math.min(
    screenSize.width,
    math.min(maxAvailW, 640.0).clamp(math.min(160.0, screenSize.width), 640.0),
  );
  final double stripLeft = (screenSize.width - stripWidth) * 0.5;

  final double safeTop = math.max(viewPaddingTop, topChromeInset) + 10.0;
  final double safeBottom = math.max(
    safeTop + 56.0,
    screenSize.height - math.max(viewPaddingBottom, bottomReserve) - 10.0,
  );
  final double safeHeight = math.max(56.0, safeBottom - safeTop);
  final bool isCompactHeight = screenSize.height < 480.0;
  final int maxLines = isCompactHeight ? 3 : 4;
  final double verticalPadding = isCompactHeight ? 10.0 : 14.0;
  final double stripHeight = math.min(
    estimatedStripHeight,
    math.max(48.0, safeHeight - 12.0),
  );

  final double minTop = safeTop;
  final double maxTop = math.max(minTop, safeBottom - stripHeight);
  final double rawTop = switch (position) {
    SwipeLookupFloatingStripPosition.upperThird =>
      safeTop + (safeHeight - stripHeight) * 0.16,
    SwipeLookupFloatingStripPosition.center =>
      safeTop + (safeHeight - stripHeight) * 0.5,
    SwipeLookupFloatingStripPosition.bottom => safeBottom - stripHeight,
  };
  final double stripTop = rawTop.clamp(minTop, maxTop);
  final bool cancelAboveStrip =
      position == SwipeLookupFloatingStripPosition.bottom;

  return ReaderSwipeLookupLayout(
    stripRect: Rect.fromLTWH(stripLeft, stripTop, stripWidth, stripHeight),
    safeTop: safeTop,
    safeBottom: safeBottom,
    horizontalMargin: hMargin,
    isCompactHeight: isCompactHeight,
    maxLines: maxLines,
    verticalPadding: verticalPadding,
    cancelAboveStrip: cancelAboveStrip,
  );
}

/// Converts grapheme cluster offsets `[gStart, gEnd)` into UTF-16 code unit
/// offsets `[uStart, uEnd)` within [text].
({int start, int end}) graphemeRangeToUtf16(String text, int gStart, int gEnd) {
  final List<String> gs = text.characters.toList(growable: false);
  final int s = gStart.clamp(0, gs.length);
  final int e = gEnd.clamp(s, gs.length);
  int uStart = 0;
  for (int i = 0; i < s; i++) {
    uStart += gs[i].length;
  }
  int uEnd = uStart;
  for (int i = s; i < e; i++) {
    uEnd += gs[i].length;
  }
  return (start: uStart, end: uEnd);
}

/// Symmetric floating mini-strip and optional HUD overlay for Reader
/// Swipe-to-Lookup (Phase R4a).
///
/// Wrapped strictly in [IgnorePointer] so neither the active HUD nor the
/// post-commit pinned mini-strip can ever intercept taps meant to dismiss the
/// dictionary popup.
class ReaderSwipeLookupOverlay extends StatelessWidget {
  const ReaderSwipeLookupOverlay({
    required this.stateListenable,
    required this.topChromeInset,
    required this.bottomReserve,
    required this.onActiveWordRectChanged,
    super.key,
  });

  final ValueListenable<ReaderSwipeLookupOverlayState?> stateListenable;
  final double topChromeInset;
  final double bottomReserve;

  /// Reports the active word's exact visible page-space [Rect] for dictionary
  /// popup anchoring when committing from the floating mini-strip.
  final ValueChanged<Rect?> onActiveWordRectChanged;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: true,
      child: ValueListenableBuilder<ReaderSwipeLookupOverlayState?>(
        valueListenable: stateListenable,
        builder:
            (BuildContext context, ReaderSwipeLookupOverlayState? state, _) {
              if (state == null || !state.needsStaticLayer) {
                return const SizedBox.shrink();
              }
              return _ReaderSwipeLookupOverlayBody(
                state: state,
                topChromeInset: topChromeInset,
                bottomReserve: bottomReserve,
                onActiveWordRectChanged: onActiveWordRectChanged,
              );
            },
      ),
    );
  }
}

class _ReaderSwipeLookupOverlayBody extends StatelessWidget {
  const _ReaderSwipeLookupOverlayBody({
    required this.state,
    required this.topChromeInset,
    required this.bottomReserve,
    required this.onActiveWordRectChanged,
  });

  final ReaderSwipeLookupOverlayState state;
  final double topChromeInset;
  final double bottomReserve;
  final ValueChanged<Rect?> onActiveWordRectChanged;

  @override
  Widget build(BuildContext context) {
    final MediaQueryData mq = MediaQuery.of(context);
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    final Color accent = resolveSwipeLookupHighlightColor(
      state.color,
      cs,
      customColorArgb: state.customColorArgb,
    );
    final bool isDark = theme.brightness == Brightness.dark;
    final bool isOledBlack =
        isDark && theme.scaffoldBackgroundColor == Colors.black;
    final bool useGlass = isGlassDesign(context);
    final double fontSize = mq.size.height < 480.0 ? 17.0 : 19.0;
    final double lineHeight = fontSize * 1.48;
    final double estimatedMaxHeight =
        (mq.size.height < 480.0 ? 3 : 4) * lineHeight +
        (mq.size.height < 480.0 ? 20.0 : 28.0) +
        (state.chapterLabel != null && state.chapterLabel!.isNotEmpty
            ? 20.0
            : 0.0);

    final ReaderSwipeLookupLayout layout = computeReaderSwipeLookupLayout(
      screenSize: mq.size,
      viewPaddingLeft: mq.viewPadding.left,
      viewPaddingRight: mq.viewPadding.right,
      viewPaddingTop: mq.viewPadding.top,
      viewPaddingBottom: mq.viewPadding.bottom,
      topChromeInset: topChromeInset,
      bottomReserve: bottomReserve,
      position: state.stripPosition,
      estimatedStripHeight: estimatedMaxHeight,
    );

    final bool showPeek =
        !state.pinnedForPopup &&
        state.showPeekOffsetBadge &&
        state.peekCueOffset != 0;
    final bool showEdge =
        !state.pinnedForPopup &&
        state.showEdgeIndicator &&
        state.edgeDirection != 0 &&
        state.edgeTension > 0.0;
    final bool showCancel =
        !state.pinnedForPopup && state.showCancelPill && state.isCancelling;

    final double cancelTop = layout.cancelAboveStrip
        ? math.max(layout.safeTop, layout.stripRect.top - 44.0)
        : math.min(layout.safeBottom - 36.0, layout.stripRect.bottom + 10.0);
    final double peekTop = layout.cancelAboveStrip && showCancel
        ? math.max(layout.safeTop, cancelTop - 36.0)
        : math.max(layout.safeTop, layout.stripRect.top - 34.0);
    final double edgeCenterY = layout.stripRect.center.dy;

    final Widget? stripWidget = state.showMiniStrip
        ? _ReaderMiniStripCard(
            state: state,
            accentColor: accent,
            layout: layout,
            fontSize: fontSize,
            lineHeight: lineHeight,
            isDark: isDark,
            isOledBlack: isOledBlack,
            useGlass: useGlass,
            onActiveWordRectChanged: onActiveWordRectChanged,
          )
        : null;

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        if (stripWidget != null)
          Positioned(
            left: layout.stripRect.left,
            top: layout.stripRect.top,
            width: layout.stripRect.width,
            child: AnimatedOpacity(
              opacity: state.isCancelling ? 0.55 : 1.0,
              duration: fushiMotionDuration(context, FushiMotion.short),
              child: stripWidget,
            ),
          ),
        // Stationary Peek offset slot above strip (or top safe slot when inline).
        Positioned(
          left: layout.stripRect.left,
          right: layout.stripRect.left,
          top: state.showMiniStrip ? peekTop : layout.safeTop,
          child: Center(
            child: SwipeLookupPeekBadgeSlot(
              visible: showPeek,
              offset: state.peekCueOffset,
              accentColor: accent,
              badgeKey: const ValueKey<String>(
                'reader-swipe-lookup-peek-badge',
              ),
            ),
          ),
        ),
        if (showEdge)
          Positioned(
            left: state.edgeDirection < 0
                ? math.max(8.0, layout.stripRect.left - 44.0)
                : null,
            right: state.edgeDirection > 0
                ? math.max(8.0, layout.stripRect.left - 44.0)
                : null,
            top: (edgeCenterY - 22.0).clamp(
              layout.safeTop,
              math.max(layout.safeTop, layout.safeBottom - 44.0),
            ),
            child: SwipeLookupEdgeBadge(
              direction: state.edgeDirection,
              tension: state.edgeTension,
              accentColor: accent,
              prevKey: const ValueKey<String>('reader-swipe-lookup-edge-prev'),
              nextKey: const ValueKey<String>('reader-swipe-lookup-edge-next'),
            ),
          ),
        if (showCancel)
          Positioned(
            left: layout.stripRect.left,
            right: layout.stripRect.left,
            top: state.showMiniStrip
                ? cancelTop
                : math.min(layout.safeBottom - 40.0, layout.safeTop + 44.0),
            child: const Center(
              child: SwipeLookupCancelPill(
                pillKey: ValueKey<String>('reader-swipe-lookup-cancel-pill'),
              ),
            ),
          ),
      ],
    );
  }
}

class _ReaderMiniStripCard extends StatelessWidget {
  const _ReaderMiniStripCard({
    required this.state,
    required this.accentColor,
    required this.layout,
    required this.fontSize,
    required this.lineHeight,
    required this.isDark,
    required this.isOledBlack,
    required this.useGlass,
    required this.onActiveWordRectChanged,
  });

  final ReaderSwipeLookupOverlayState state;
  final Color accentColor;
  final ReaderSwipeLookupLayout layout;
  final double fontSize;
  final double lineHeight;
  final bool isDark;
  final bool isOledBlack;
  final bool useGlass;
  final ValueChanged<Rect?> onActiveWordRectChanged;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    final bool hasGlass =
        useGlass && glassMaterialOf(context) != FushiGlassMaterial.off;

    final Color background = hasGlass
        ? (isDark ? const Color(0xCC16161A) : const Color(0xDDF8F8FC))
        : isOledBlack
        ? const Color(0xFF141414)
        : cs.surfaceContainerHigh;
    final Color borderColor = isOledBlack
        ? const Color(0x26FFFFFF)
        : hasGlass
        ? (isDark ? const Color(0x2EFFFFFF) : const Color(0x22000000))
        : cs.outlineVariant.withValues(alpha: 0.72);
    final Color textColor = isOledBlack
        ? const Color(0xFFF2F2F2)
        : cs.onSurface;
    final Color chapterColor = isOledBlack
        ? const Color(0xFFB3B3B3)
        : cs.onSurfaceVariant;

    final double hPad = layout.isCompactHeight ? 14.0 : 18.0;
    final double vPad = layout.verticalPadding;
    final double headerH =
        state.chapterLabel != null && state.chapterLabel!.isNotEmpty
        ? 20.0
        : 0.0;
    final double maxViewportHeight = math.max(
      lineHeight,
      math.min(
        layout.maxLines * lineHeight,
        layout.stripRect.height - vPad * 2.0 - headerH,
      ),
    );

    final TextStyle baseStyle = (theme.textTheme.bodyLarge ?? const TextStyle())
        .copyWith(
          fontSize: fontSize,
          height: 1.48,
          color: textColor,
          fontWeight: FontWeight.w500,
        );

    return DecoratedBox(
      key: const ValueKey<String>('reader-swipe-lookup-mini-strip'),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(hasGlass ? 18.0 : 14.0),
        border: Border.all(color: borderColor, width: 1.0),
        boxShadow: isOledBlack
            ? const <BoxShadow>[]
            : <BoxShadow>[
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.14),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ],
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: hPad, vertical: vPad),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (state.chapterLabel != null && state.chapterLabel!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 4.0),
                child: Text(
                  state.chapterLabel!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: chapterColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            _AutoFramedHighlightedSentence(
              sentence: state.sentence,
              graphemeStart: state.graphemeStart,
              graphemeEnd: state.graphemeEnd,
              style: state.style,
              accentColor: accentColor,
              dimmed: state.isCancelling,
              textStyle: baseStyle,
              textDirection: Directionality.of(context),
              maxViewportHeight: maxViewportHeight,
              onActiveWordRectChanged: onActiveWordRectChanged,
            ),
          ],
        ),
      ),
    );
  }
}

class _AutoFramedHighlightedSentence extends StatefulWidget {
  const _AutoFramedHighlightedSentence({
    required this.sentence,
    required this.graphemeStart,
    required this.graphemeEnd,
    required this.style,
    required this.accentColor,
    required this.dimmed,
    required this.textStyle,
    required this.textDirection,
    required this.maxViewportHeight,
    required this.onActiveWordRectChanged,
  });

  final String sentence;
  final int graphemeStart;
  final int graphemeEnd;
  final SwipeLookupHighlightStyle style;
  final Color accentColor;
  final bool dimmed;
  final TextStyle textStyle;
  final TextDirection textDirection;
  final double maxViewportHeight;
  final ValueChanged<Rect?> onActiveWordRectChanged;

  @override
  State<_AutoFramedHighlightedSentence> createState() =>
      _AutoFramedHighlightedSentenceState();
}

class _AutoFramedHighlightedSentenceState
    extends State<_AutoFramedHighlightedSentence> {
  final GlobalKey _paintKey = GlobalKey();
  Rect? _lastLocalWordRect;

  void _scheduleReportWordRect(Rect? localRect) {
    _lastLocalWordRect = localRect;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final Rect? local = _lastLocalWordRect;
      if (local == null) {
        widget.onActiveWordRectChanged(null);
        return;
      }
      final RenderObject? ro = _paintKey.currentContext?.findRenderObject();
      if (ro is! RenderBox || !ro.hasSize || !ro.attached) return;
      final Offset globalTopLeft = ro.localToGlobal(local.topLeft);
      widget.onActiveWordRectChanged(globalTopLeft & local.size);
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double maxWidth = math.max(1.0, constraints.maxWidth);
        final ({int start, int end}) span = graphemeRangeToUtf16(
          widget.sentence,
          widget.graphemeStart,
          widget.graphemeEnd,
        );

        final TextPainter painter = TextPainter(
          text: TextSpan(text: widget.sentence, style: widget.textStyle),
          textDirection: widget.textDirection,
        )..layout(maxWidth: maxWidth);

        final List<TextBox> boxes = span.end > span.start
            ? painter.getBoxesForSelection(
                TextSelection(baseOffset: span.start, extentOffset: span.end),
              )
            : const <TextBox>[];
        final List<Rect> lineRects = groupSwipeLookupRectsByLine(
          boxes.map((TextBox b) => b.toRect()).toList(growable: false),
        );

        final double totalHeight = math.max(1.0, painter.height);
        final double viewportHeight = math.min(
          totalHeight,
          widget.maxViewportHeight,
        );
        final double maxScroll = math.max(0.0, totalHeight - viewportHeight);

        double scrollY = 0.0;
        Rect? unionRect;
        if (lineRects.isNotEmpty) {
          unionRect = lineRects.reduce(
            (Rect a, Rect b) => a.expandToInclude(b),
          );
          if (maxScroll > 0.0) {
            scrollY = (unionRect.center.dy - viewportHeight * 0.5).clamp(
              0.0,
              maxScroll,
            );
          }
        }

        final Rect? visibleLocalRect = unionRect
            ?.shift(Offset(0.0, -scrollY))
            .intersect(Rect.fromLTWH(0.0, 0.0, maxWidth, viewportHeight));
        _scheduleReportWordRect(
          visibleLocalRect != null && !visibleLocalRect.isEmpty
              ? visibleLocalRect
              : null,
        );

        final bool clippedTop = scrollY > 0.5;
        final bool clippedBottom = scrollY < maxScroll - 0.5;

        Widget content = CustomPaint(
          key: _paintKey,
          size: Size(maxWidth, viewportHeight),
          painter: _MiniStripTextPainter(
            sentence: widget.sentence,
            utf16Start: span.start,
            utf16End: span.end,
            lineRects: lineRects,
            scrollY: scrollY,
            style: widget.style,
            accentColor: widget.accentColor,
            dimmed: widget.dimmed,
            textStyle: widget.textStyle,
            textDirection: widget.textDirection,
          ),
        );

        if (clippedTop || clippedBottom) {
          content = ShaderMask(
            shaderCallback: (Rect bounds) => LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[
                clippedTop ? const Color(0x00FFFFFF) : const Color(0xFFFFFFFF),
                const Color(0xFFFFFFFF),
                const Color(0xFFFFFFFF),
                clippedBottom
                    ? const Color(0x00FFFFFF)
                    : const Color(0xFFFFFFFF),
              ],
              stops: const <double>[0.0, 0.14, 0.86, 1.0],
            ).createShader(bounds),
            blendMode: BlendMode.dstIn,
            child: content,
          );
        }

        return SizedBox(
          width: maxWidth,
          height: viewportHeight,
          child: ClipRect(child: content),
        );
      },
    );
  }
}

class _MiniStripTextPainter extends CustomPainter {
  const _MiniStripTextPainter({
    required this.sentence,
    required this.utf16Start,
    required this.utf16End,
    required this.lineRects,
    required this.scrollY,
    required this.style,
    required this.accentColor,
    required this.dimmed,
    required this.textStyle,
    required this.textDirection,
  });

  final String sentence;
  final int utf16Start;
  final int utf16End;
  final List<Rect> lineRects;
  final double scrollY;
  final SwipeLookupHighlightStyle style;
  final Color accentColor;
  final bool dimmed;
  final TextStyle textStyle;
  final TextDirection textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(0.0, -scrollY);

    paintSwipeLookupWordRects(
      canvas: canvas,
      lineRects: lineRects,
      style: style,
      color: accentColor,
      layer: SwipeLookupPaintLayer.backdrop,
      dimmed: dimmed,
      paintTextColorBacking: false,
    );

    final TextSpan span;
    if (style == SwipeLookupHighlightStyle.textColor && utf16End > utf16Start) {
      final Color hi = accentColor.withValues(alpha: dimmed ? 0.45 : 1.0);
      span = TextSpan(
        style: textStyle,
        children: <InlineSpan>[
          if (utf16Start > 0) TextSpan(text: sentence.substring(0, utf16Start)),
          TextSpan(
            text: sentence.substring(utf16Start, utf16End),
            style: textStyle.copyWith(color: hi, fontWeight: FontWeight.w700),
          ),
          if (utf16End < sentence.length)
            TextSpan(text: sentence.substring(utf16End)),
        ],
      );
    } else {
      span = TextSpan(text: sentence, style: textStyle);
    }

    final TextPainter tp = TextPainter(text: span, textDirection: textDirection)
      ..layout(maxWidth: size.width);
    tp.paint(canvas, Offset.zero);

    paintSwipeLookupWordRects(
      canvas: canvas,
      lineRects: lineRects,
      style: style,
      color: accentColor,
      layer: SwipeLookupPaintLayer.foreground,
      dimmed: dimmed,
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(_MiniStripTextPainter oldDelegate) =>
      oldDelegate.sentence != sentence ||
      oldDelegate.utf16Start != utf16Start ||
      oldDelegate.utf16End != utf16End ||
      oldDelegate.scrollY != scrollY ||
      oldDelegate.style != style ||
      oldDelegate.accentColor != accentColor ||
      oldDelegate.dimmed != dimmed ||
      oldDelegate.textStyle != textStyle ||
      oldDelegate.textDirection != textDirection ||
      !swipeLookupRectListsEqual(oldDelegate.lineRects, lineRects);
}

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_area_editor.dart';
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_ui_types.dart';
import 'package:fushi/src/reader/reader_floating_ball.dart'
    show
        ReaderFloatingBallDock,
        ReaderFloatingBallLayout,
        kReaderFloatingBallCollapsedRadius;
import 'package:fushi/src/reader/touch_gestures/reader_touch_gestures.dart';
import 'package:fushi/src/reader/touch_gestures_ui/reader_touch_gesture_delegate.dart';

export 'package:fushi/src/media/touch_gestures_ui/touch_gesture_ui_types.dart'
    show
        GhostLabelCandidate,
        GhostLabelPlacement,
        planGhostLabelPlacements,
        shouldPaintDiagnosticOverlay;

/// Backwards-compatible aliases for Reader touch gesture editor types.
typedef ReaderTouchGhostMode = TouchGhostMode;
typedef ReaderTouchConflictSaveChoice = TouchConflictSaveChoice;
typedef ReaderTouchGestureRef = TouchGestureRef;
typedef ReaderTouchAreaEditorResult = TouchAreaEditorResult;

/// Minimum One UI / Android system gesture edge guard (dp) drawn inside the
/// Reader Visual Area Editor.
const double kReaderEditorMinSystemEdgeGuardDp = 16.0;

/// Live reader geometry used to paint authentic margins, footer band, and
/// trackpad (`Reserved space` vs `Overlay`) guides inside the Visual Area Editor.
@immutable
class ReaderAreaGuideGeometry {
  const ReaderAreaGuideGeometry({
    this.marginTopPercent = 0,
    this.marginBottomPercent = 0,
    this.marginLeftPercent = 2,
    this.marginRightPercent = 2,
    this.statusFooterEnabled = true,
    this.footerSampleText = '0:03 · 6.1%',
    this.bottomSafeDp = 0,
    this.topSafeInset = 0,
    this.horizontalSafeInset = 0,
    this.floatingBallEnabled = false,
    this.floatingBallOnLeft = false,
    this.floatingBallVerticalFraction = 0.5,
    this.modeContext = const ReaderTouchModeContext(
      isContinuous: false,
      isVerticalWriting: false,
      isPaginatedOrCurl: true,
      isVnMode: false,
      isLyricsMode: false,
      hasAudiobook: true,
      canControlBrightness: true,
      swipeToLookupRuntimeEnabled: false,
    ),
  });

  final double marginTopPercent;
  final double marginBottomPercent;
  final double marginLeftPercent;
  final double marginRightPercent;
  final bool statusFooterEnabled;
  final String footerSampleText;
  final double bottomSafeDp;
  final double topSafeInset;
  final double horizontalSafeInset;
  final bool floatingBallEnabled;
  final bool floatingBallOnLeft;
  final double floatingBallVerticalFraction;
  final ReaderTouchModeContext modeContext;
}

/// Computes the exact [ReaderTrackpadCoordinateMapper] backing both the
/// editor guide painter and the vertical coordinate bijection transform.
ReaderTrackpadCoordinateMapper buildReaderEditorCoordinateMapper({
  required ReaderTouchGestureConfig config,
  required TouchOrientation orientation,
  required TouchPlatform platform,
  required ReaderAreaGuideGeometry geometry,
  required double canvasHeight,
  required bool liveOverlay,
}) {
  final double safeCanvasHeight = math.max(1.0, canvasHeight);
  final double bottomSafe = liveOverlay ? geometry.bottomSafeDp : 0.0;
  final ReaderTrackpadResolvedLayout layout = resolveReaderTrackpadLayout(
    config: config,
    orientation: orientation,
    platform: platform,
    mode: geometry.modeContext,
    stableBottomInset: bottomSafe,
  );
  final double referenceHeight = orientation == TouchOrientation.portrait
      ? 844.0
      : 390.0;
  final double scaledStripHeight = liveOverlay
      ? layout.stripHeightDp
      : (layout.stripHeightDp * (safeCanvasHeight / referenceHeight)).clamp(
          0.0,
          safeCanvasHeight * 0.35,
        );
  return ReaderTrackpadCoordinateMapper(
    screenHeight: safeCanvasHeight,
    bottomSafeDp: liveOverlay ? layout.bottomSafeDp : 0.0,
    stripHeightDp: scaledStripHeight,
    anchorTopNormalized: layout.anchorTopNormalized,
    isReservedSpace: layout.isReservedSpace,
    horizontalSafeInset: liveOverlay ? geometry.horizontalSafeInset : 0.0,
  );
}

/// Shared helper measuring the footer pill and computing the exact
/// [ReaderTrackpadStripGeometry] used by BOTH the coordinate transform and
/// [ReaderTouchAreaGuidePainter] for 1:1 visual/hit parity in the Editor.
({
  ReaderTrackpadResolvedLayout layout,
  ReaderTrackpadStripGeometry stripGeom,
  TextPainter? footerPainter,
  double measuredPillWidth,
})
_resolveEditorTrackpadStripGeometry({
  required ReaderTouchGestureConfig config,
  required TouchOrientation orientation,
  required TouchPlatform platform,
  required ReaderAreaGuideGeometry geometry,
  required double stripWidth,
  required double stripHeight,
  required bool liveOverlay,
}) {
  final ReaderTrackpadResolvedLayout layout = resolveReaderTrackpadLayout(
    config: config,
    orientation: orientation,
    platform: platform,
    mode: geometry.modeContext,
    stableBottomInset: liveOverlay ? geometry.bottomSafeDp : 0.0,
  );
  final bool hasFooterPill =
      geometry.statusFooterEnabled &&
      geometry.footerSampleText.trim().isNotEmpty;
  double measuredPillW = 0.0;
  TextPainter? footerPainter;
  if (hasFooterPill) {
    footerPainter = TextPainter(
      text: TextSpan(
        text: geometry.footerSampleText,
        style: const TextStyle(
          color: Color(0xFFFDE68A),
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: math.max(60.0, stripWidth * 0.45));
    measuredPillW = footerPainter.width + 10.0;
  }
  final double sym = liveOverlay ? geometry.horizontalSafeInset : 0.0;
  final ReaderTrackpadStripGeometry stripGeom =
      computeReaderTrackpadStripGeometry(
        stripWidth: stripWidth,
        stripHeight: stripHeight,
        viewPaddingLeft: sym,
        viewPaddingRight: sym,
        isPortrait: orientation == TouchOrientation.portrait,
        isReservedSpace: layout.isReservedSpace,
        hasPill: hasFooterPill,
        pillWidth: measuredPillW,
      );
  return (
    layout: layout,
    stripGeom: stripGeom,
    footerPainter: footerPainter,
    measuredPillWidth: measuredPillW,
  );
}

/// Builds the piecewise-linear vertical & symmetric horizontal
/// [TouchAreaCoordinateTransform] aligning the Visual Area Editor 1:1 with the
/// runtime `ReaderTrackpadCoordinateMapper` and footer pill exclusion band.
TouchAreaCoordinateTransform buildReaderTrackpadCoordinateTransform({
  required ReaderTouchGestureConfig config,
  required TouchOrientation orientation,
  required TouchPlatform platform,
  required ReaderAreaGuideGeometry geometry,
  required bool liveOverlay,
}) {
  return TouchAreaCoordinateTransform(
    physicalYToNormalized: (double physicalY, double canvasHeight) {
      final ReaderTrackpadCoordinateMapper mapper =
          buildReaderEditorCoordinateMapper(
            config: config,
            orientation: orientation,
            platform: platform,
            geometry: geometry,
            canvasHeight: canvasHeight,
            liveOverlay: liveOverlay,
          );
      return mapper.physicalYToNormalized(physicalY);
    },
    normalizedYToPhysical: (double normalizedY, double canvasHeight) {
      final ReaderTrackpadCoordinateMapper mapper =
          buildReaderEditorCoordinateMapper(
            config: config,
            orientation: orientation,
            platform: platform,
            geometry: geometry,
            canvasHeight: canvasHeight,
            liveOverlay: liveOverlay,
          );
      return mapper.normalizedYToPhysical(normalizedY);
    },
    physicalXToNormalized:
        (double physicalX, double canvasWidth, {required double normalizedY}) {
          final double anchor = readerTrackpadTopNormalized(orientation);
          if (normalizedY < anchor - 0.01) {
            return canvasWidth > 0
                ? (physicalX / canvasWidth).clamp(0.0, 1.0)
                : 0.0;
          }
          final resolved = _resolveEditorTrackpadStripGeometry(
            config: config,
            orientation: orientation,
            platform: platform,
            geometry: geometry,
            stripWidth: canvasWidth,
            stripHeight: 44.0,
            liveOverlay: liveOverlay,
          );
          if (!resolved.layout.active) {
            return canvasWidth > 0
                ? (physicalX / canvasWidth).clamp(0.0, 1.0)
                : 0.0;
          }
          return resolved.stripGeom.physicalXToNormalized(physicalX);
        },
    normalizedXToPhysical:
        (
          double normalizedX,
          double canvasWidth, {
          required double normalizedY,
        }) {
          final double anchor = readerTrackpadTopNormalized(orientation);
          if (normalizedY < anchor - 0.01) {
            return normalizedX.clamp(0.0, 1.0) * canvasWidth;
          }
          final resolved = _resolveEditorTrackpadStripGeometry(
            config: config,
            orientation: orientation,
            platform: platform,
            geometry: geometry,
            stripWidth: canvasWidth,
            stripHeight: 44.0,
            liveOverlay: liveOverlay,
          );
          if (!resolved.layout.active) {
            return normalizedX.clamp(0.0, 1.0) * canvasWidth;
          }
          return resolved.stripGeom.normalizedXToPhysical(normalizedX);
        },
  );
}

/// Paints Reader-specific guides (One UI `>= 16 dp` gesture edges, trackpad
/// `Reserved space` vs `Overlay` strip, footer readout `0:03 · 6.1%`, and real
/// `--reader-margin-*` reading bounds) onto the shared area editor canvas.
class ReaderTouchAreaGuidePainter {
  const ReaderTouchAreaGuidePainter({
    required this.config,
    required this.orientation,
    required this.platform,
    required this.geometry,
    required this.liveOverlay,
    this.marginsLabel,
    this.trackpadReservedLabel,
    this.trackpadOverlayLabel,
    this.systemEdgeLabel,
    this.floatingBallLabel,
    this.topSafeInset = 0.0,
  });

  final ReaderTouchGestureConfig config;
  final TouchOrientation orientation;
  final TouchPlatform platform;
  final ReaderAreaGuideGeometry geometry;
  final bool liveOverlay;
  final String? marginsLabel;
  final String? trackpadReservedLabel;
  final String? trackpadOverlayLabel;
  final String? systemEdgeLabel;
  final String? floatingBallLabel;
  final double topSafeInset;

  void paint(
    Canvas canvas,
    Size size,
    EdgeInsets systemEdges,
    List<Rect> placedLabels,
  ) {
    final EdgeInsets safeEdges = EdgeInsets.fromLTRB(
      math.max(systemEdges.left, kReaderEditorMinSystemEdgeGuardDp),
      math.max(systemEdges.top, kReaderEditorMinSystemEdgeGuardDp),
      math.max(systemEdges.right, kReaderEditorMinSystemEdgeGuardDp),
      math.max(systemEdges.bottom, kReaderEditorMinSystemEdgeGuardDp),
    );
    final double l = math.min(safeEdges.left, size.width * 0.2);
    final double r = math.min(safeEdges.right, size.width * 0.2);
    final double topEdge = math.min(safeEdges.top, size.height * 0.2);
    final double botEdge = math.min(safeEdges.bottom, size.height * 0.2);
    final bool avoidEdges = config.avoidSystemEdges;

    // 1. One UI / Android system gesture edge bands (>= 16 dp floor).
    final Paint edgeFill = Paint()
      ..color = Colors.cyanAccent.withValues(alpha: avoidEdges ? 0.14 : 0.06);
    final Paint edgeStroke = Paint()
      ..color = Colors.cyanAccent.withValues(alpha: avoidEdges ? 0.45 : 0.20)
      ..strokeWidth = 1.0;

    canvas.drawRect(Rect.fromLTWH(0, 0, l, size.height), edgeFill);
    canvas.drawRect(Rect.fromLTWH(size.width - r, 0, r, size.height), edgeFill);
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, topEdge), edgeFill);
    canvas.drawRect(
      Rect.fromLTWH(0, size.height - botEdge, size.width, botEdge),
      edgeFill,
    );
    canvas.drawLine(Offset(l, 0), Offset(l, size.height), edgeStroke);
    canvas.drawLine(
      Offset(size.width - r, 0),
      Offset(size.width - r, size.height),
      edgeStroke,
    );

    final double effectiveTopSafe = liveOverlay
        ? math.max(topSafeInset, geometry.topSafeInset)
        : 0.0;
    final double topClearY = _safeTopLabelY(
      placedLabels,
      canvasHeight: size.height,
      fallback: math.max(effectiveTopSafe + 6.0, math.max(12.0, topEdge * 0.5)),
    );
    final Rect sysRect = _drawReaderGuideLabelAvoiding(
      canvas,
      systemEdgeLabel ?? t.video_touch_editor_guides_system_edges,
      preferredCenter: Offset(l + 56.0, topClearY + 12.0),
      canvasSize: size,
      color: Colors.cyanAccent.withValues(alpha: avoidEdges ? 0.90 : 0.55),
      placedLabels: placedLabels,
      maxWidth: math.max(80.0, size.width * 0.45),
    );
    placedLabels.add(sysRect.inflate(4.0));

    // 2. Trackpad band (Reserved space vs Overlay) via shared strip geometry.
    final ReaderTrackpadCoordinateMapper mapper =
        buildReaderEditorCoordinateMapper(
          config: config,
          orientation: orientation,
          platform: platform,
          geometry: geometry,
          canvasHeight: size.height,
          liveOverlay: liveOverlay,
        );
    final double usableHeight = mapper.usableHeight;
    final ReaderTrackpadResolvedLayout prelimLayout =
        resolveReaderTrackpadLayout(
          config: config,
          orientation: orientation,
          platform: platform,
          mode: geometry.modeContext,
          stableBottomInset: liveOverlay ? geometry.bottomSafeDp : 0.0,
        );
    final bool hasTrackpad = prelimLayout.active && mapper.stripHeightDp > 0;
    final double trackTop = hasTrackpad ? mapper.splitY : usableHeight;
    final double readingBottom = hasTrackpad && prelimLayout.isReservedSpace
        ? trackTop
        : usableHeight;
    final resolved = _resolveEditorTrackpadStripGeometry(
      config: config,
      orientation: orientation,
      platform: platform,
      geometry: geometry,
      stripWidth: size.width,
      stripHeight: hasTrackpad ? math.max(1.0, usableHeight - trackTop) : 44,
      liveOverlay: liveOverlay,
    );
    final ReaderTrackpadResolvedLayout layout = resolved.layout;
    final ReaderTrackpadStripGeometry stripGeom = resolved.stripGeom;
    final TextPainter? footerPainter = resolved.footerPainter;
    final double measuredPillW = resolved.measuredPillWidth;

    if (hasTrackpad) {
      final Rect trackRect = Rect.fromLTRB(
        0,
        trackTop,
        size.width,
        usableHeight,
      );
      if (layout.isReservedSpace) {
        canvas.drawRect(
          trackRect,
          Paint()..color = const Color(0xFF38BDF8).withValues(alpha: 0.16),
        );
        canvas.drawLine(
          Offset(0, trackTop),
          Offset(size.width, trackTop),
          Paint()
            ..color = const Color(0xFF38BDF8).withValues(alpha: 0.90)
            ..strokeWidth = 1.6,
        );
      } else {
        canvas.drawRect(
          trackRect,
          Paint()..color = const Color(0xFFF59E0B).withValues(alpha: 0.14),
        );
        _drawDashedHorizontalLine(
          canvas,
          y: trackTop,
          width: size.width,
          color: const Color(0xFFF59E0B).withValues(alpha: 0.88),
        );
      }
      // Show symmetric inner margins when camera cutout inset is active.
      if (stripGeom.symmetricSideInset > 1.0) {
        final Paint symLine = Paint()
          ..color = const Color(0xFF7DD3FC).withValues(alpha: 0.55)
          ..strokeWidth = 1.0;
        canvas.drawLine(
          Offset(stripGeom.contentLeft, trackTop),
          Offset(stripGeom.contentLeft, usableHeight),
          symLine,
        );
        canvas.drawLine(
          Offset(stripGeom.contentRight, trackTop),
          Offset(stripGeom.contentRight, usableHeight),
          symLine,
        );
      }
      final String stripLabel = layout.isReservedSpace
          ? (trackpadReservedLabel ??
                t.reader_touch_editor_guides_trackpad_reserved)
          : (trackpadOverlayLabel ??
                t.reader_touch_editor_guides_trackpad_overlay);
      final Color stripColor = layout.isReservedSpace
          ? const Color(0xFF7DD3FC)
          : const Color(0xFFFCD34D);
      final double labelCenterY = (trackTop + stripGeom.markerLaneCenterY)
          .clamp(topEdge + 8.0, math.max(topEdge + 8.0, usableHeight - 8.0));
      placedLabels.add(
        _drawReaderGuideLabelAvoiding(
          canvas,
          stripLabel,
          preferredCenter: Offset(
            (stripGeom.activeLeft + stripGeom.activeRight) * 0.5,
            labelCenterY,
          ),
          canvasSize: size,
          color: stripColor,
          placedLabels: placedLabels,
          maxWidth: math.max(80.0, stripGeom.activeWidth - 16.0),
        ).inflate(3.0),
      );
    }

    // 3. Status footer readout band (e.g., `0:03 · 6.1%`) aligned 1:1.
    if (footerPainter != null) {
      final double pillH = footerPainter.height + 4.0;
      final double pillTop = hasTrackpad
          ? (trackTop + stripGeom.pillTop).clamp(
              0.0,
              math.max(0.0, usableHeight - pillH),
            )
          : (usableHeight - pillH - 6.0).clamp(
              0.0,
              math.max(0.0, size.height - pillH),
            );
      final Rect footerRect = Rect.fromLTWH(
        math.max(4.0, stripGeom.pillRight - measuredPillW),
        pillTop,
        measuredPillW,
        pillH,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(footerRect, const Radius.circular(4)),
        Paint()..color = const Color(0xFF1F2937).withValues(alpha: 0.72),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(footerRect, const Radius.circular(4)),
        Paint()
          ..color = const Color(0xFFFBBF24).withValues(alpha: 0.75)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.9,
      );
      footerPainter.paint(canvas, footerRect.topLeft + const Offset(5, 2));
      placedLabels.add(footerRect.inflate(3.0));
    }

    // 4. Real reading margins (`--reader-margin-*` percentages) with clear
    // H/V label guaranteed not to collide with `System edges` or floating bar.
    final double mTopPct = geometry.marginTopPercent.clamp(0.0, 40.0) / 100.0;
    final double mBotPct =
        geometry.marginBottomPercent.clamp(0.0, 40.0) / 100.0;
    final double mLeftPct = geometry.marginLeftPercent.clamp(0.0, 40.0) / 100.0;
    final double mRightPct =
        geometry.marginRightPercent.clamp(0.0, 40.0) / 100.0;
    final double mLeft = size.width * mLeftPct;
    final double mRight = size.width * mRightPct;
    final double mTop = readingBottom * mTopPct;
    final double mBot = readingBottom * mBotPct;
    final Rect contentRect = Rect.fromLTRB(
      mLeft,
      mTop,
      math.max(mLeft + 8.0, size.width - mRight),
      math.max(mTop + 8.0, readingBottom - mBot),
    );
    canvas.drawRect(
      contentRect,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.42)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
    final String hStr =
        geometry.marginLeftPercent.round() ==
            geometry.marginRightPercent.round()
        ? '${geometry.marginLeftPercent.round()}'
        : '${geometry.marginLeftPercent.round()}–${geometry.marginRightPercent.round()}';
    final String vStr =
        geometry.marginTopPercent.round() ==
            geometry.marginBottomPercent.round()
        ? '${geometry.marginTopPercent.round()}'
        : '${geometry.marginTopPercent.round()}–${geometry.marginBottomPercent.round()}';
    final String marginTag = marginsLabel != null
        ? '$marginsLabel H $hStr% / V $vStr%'
        : t.reader_touch_editor_guides_margins_hv(h: hStr, v: vStr);
    final double marginLabelY = math.max(
      topClearY + 34.0,
      math.min(contentRect.top + 14.0, contentRect.bottom - 14.0),
    );
    final Rect marginRect = _drawReaderGuideLabelAvoiding(
      canvas,
      marginTag,
      preferredCenter: Offset(contentRect.center.dx, marginLabelY),
      canvasSize: size,
      color: Colors.white.withValues(alpha: 0.85),
      placedLabels: placedLabels,
      maxWidth: math.max(80.0, contentRect.width - 16.0),
    );
    placedLabels.add(marginRect.inflate(4.0));

    // 5. Optional dotted Floating Ball reference (ONLY when the in-app Reader
    // Floating Ball is enabled; never touches external `:popup` dictionary).
    if (geometry.floatingBallEnabled) {
      final ReaderFloatingBallLayout ballLayout = ReaderFloatingBallLayout(
        viewport: Rect.fromLTRB(
          liveOverlay ? geometry.horizontalSafeInset : 0.0,
          effectiveTopSafe,
          size.width - (liveOverlay ? geometry.horizontalSafeInset : 0.0),
          usableHeight,
        ),
        dock: geometry.floatingBallOnLeft
            ? ReaderFloatingBallDock.left
            : ReaderFloatingBallDock.right,
        verticalFraction: geometry.floatingBallVerticalFraction,
        actionCount: 0,
      );
      final Rect ballRect = Rect.fromLTWH(
        ballLayout.collapsedBallLeft,
        ballLayout.ballTop,
        ballLayout.ballSize,
        ballLayout.ballSize,
      );
      final RRect ballRRect = RRect.fromRectAndRadius(
        ballRect,
        const Radius.circular(kReaderFloatingBallCollapsedRadius),
      );
      canvas.drawRRect(
        ballRRect,
        Paint()..color = const Color(0xFF94A3B8).withValues(alpha: 0.16),
      );
      _drawDashedRRect(
        canvas,
        ballRRect,
        color: Colors.white.withValues(alpha: 0.65),
      );
      final String ballTag =
          floatingBallLabel ?? t.reader_touch_editor_guides_floating_ball;
      final double tagX = geometry.floatingBallOnLeft
          ? ballRect.right + 44.0
          : ballRect.left - 44.0;
      final Rect tagRect = _drawReaderGuideLabelAvoiding(
        canvas,
        ballTag,
        preferredCenter: Offset(tagX, ballRect.center.dy),
        canvasSize: size,
        color: Colors.white.withValues(alpha: 0.78),
        placedLabels: placedLabels,
        maxWidth: 100.0,
      );
      placedLabels.add(ballRect.inflate(4.0));
      placedLabels.add(tagRect.inflate(3.0));
    }
  }
}

double _safeTopLabelY(
  List<Rect> placedLabels, {
  required double canvasHeight,
  required double fallback,
}) {
  double safeY = fallback;
  for (final Rect rect in placedLabels) {
    if (rect.top <= 4.0 && rect.bottom < canvasHeight * 0.45) {
      safeY = math.max(safeY, rect.bottom + 6.0);
    }
  }
  return safeY;
}

Rect _drawReaderGuideLabelAvoiding(
  Canvas canvas,
  String text, {
  required Offset preferredCenter,
  required Size canvasSize,
  required Color color,
  required List<Rect> placedLabels,
  double maxWidth = 180.0,
}) {
  final TextPainter tp = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        color: color,
        fontSize: 10.5,
        fontWeight: FontWeight.w600,
        shadows: const <Shadow>[Shadow(color: Colors.black87, blurRadius: 3)],
      ),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
    ellipsis: '…',
  )..layout(maxWidth: maxWidth);

  double cx = preferredCenter.dx.clamp(
    tp.width * 0.5 + 8.0,
    math.max(tp.width * 0.5 + 8.0, canvasSize.width - tp.width * 0.5 - 8.0),
  );
  double cy = preferredCenter.dy.clamp(
    tp.height * 0.5 + 6.0,
    math.max(tp.height * 0.5 + 6.0, canvasSize.height - tp.height * 0.5 - 6.0),
  );
  Rect candidate = Rect.fromCenter(
    center: Offset(cx, cy),
    width: tp.width,
    height: tp.height,
  );
  for (int attempt = 0; attempt < 6; attempt++) {
    Rect? hit;
    for (final Rect r in placedLabels) {
      if (r.overlaps(candidate.inflate(2.0))) {
        hit = r;
        break;
      }
    }
    if (hit == null) break;
    // Shift upward when colliding with bottom-anchored obstacles (e.g. the
    // floating toolbar docked at Bottom) so labels never hide inside them.
    final bool obstacleInBottomHalf = hit.center.dy > canvasSize.height * 0.5;
    if (obstacleInBottomHalf) {
      cy = math.max(tp.height * 0.5 + 8.0, hit.top - tp.height * 0.5 - 6.0);
    } else {
      cy = math.min(
        canvasSize.height - tp.height * 0.5 - 8.0,
        hit.bottom + tp.height * 0.5 + 6.0,
      );
    }
    candidate = Rect.fromCenter(
      center: Offset(cx, cy),
      width: tp.width,
      height: tp.height,
    );
  }
  tp.paint(canvas, candidate.topLeft);
  return candidate;
}

void _drawDashedRRect(
  Canvas canvas,
  RRect rrect, {
  required Color color,
  double dash = 4.0,
  double gap = 3.0,
}) {
  final Path path = Path()..addRRect(rrect);
  final Paint paint = Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.2;
  for (final metric in path.computeMetrics()) {
    double dist = 0.0;
    while (dist < metric.length) {
      final double end = math.min(metric.length, dist + dash);
      canvas.drawPath(metric.extractPath(dist, end), paint);
      dist += dash + gap;
    }
  }
}

void _drawDashedHorizontalLine(
  Canvas canvas, {
  required double y,
  required double width,
  required Color color,
  double dash = 6.0,
  double gap = 4.0,
}) {
  final Paint p = Paint()
    ..color = color
    ..strokeWidth = 1.4;
  double x = 0.0;
  while (x < width) {
    final double end = math.min(width, x + dash);
    canvas.drawLine(Offset(x, y), Offset(end, y), p);
    x += dash + gap;
  }
}

/// Input payload passed from the Reader manager to the live page overlay or the
/// standalone simulated editor route.
@immutable
class ReaderTouchAreaEditorRequest {
  const ReaderTouchAreaEditorRequest({
    required this.config,
    required this.profileId,
    required this.orientation,
    required this.gesture,
    required this.scope,
    required this.platform,
    this.guideGeometry = const ReaderAreaGuideGeometry(),
    this.isNewDraft = false,
  });

  final ReaderTouchGestureConfig config;
  final String profileId;
  final TouchOrientation orientation;
  final ReaderTouchGesture gesture;
  final TouchGestureScope scope;
  final TouchPlatform platform;
  final ReaderAreaGuideGeometry guideGeometry;
  final bool isNewDraft;
}

/// EPUB Reader wrapper around the shared [TouchGestureAreaEditor].
class ReaderTouchGestureAreaEditor extends StatelessWidget {
  const ReaderTouchGestureAreaEditor({
    super.key,
    required this.config,
    required this.profileId,
    required this.orientation,
    required this.gesture,
    required this.scope,
    required this.platform,
    required this.onCancel,
    required this.onSave,
    this.guideGeometry = const ReaderAreaGuideGeometry(),
    this.hideToolbarsEnabled = false,
    this.liveOverlay = false,
    this.liveOverlayRect,
  });

  final ReaderTouchGestureConfig config;
  final String profileId;
  final TouchOrientation orientation;
  final ReaderTouchGesture gesture;
  final TouchGestureScope scope;
  final TouchPlatform platform;
  final ReaderAreaGuideGeometry guideGeometry;
  final bool hideToolbarsEnabled;
  final bool liveOverlay;
  final Rect? liveOverlayRect;
  final VoidCallback onCancel;
  final ValueChanged<ReaderTouchAreaEditorResult> onSave;

  @override
  Widget build(BuildContext context) {
    final Size viewport = MediaQuery.sizeOf(context);
    final TouchOrientation deviceOrientation = viewport.height > viewport.width
        ? TouchOrientation.portrait
        : TouchOrientation.landscape;
    final bool effectiveLiveOverlay =
        liveOverlay && deviceOrientation == orientation;
    final double topSafeInset = effectiveLiveOverlay
        ? MediaQuery.paddingOf(context).top
        : 0.0;
    final ReaderTouchUiDelegate delegate = ReaderTouchUiDelegate(
      hideToolbarsEnabled: hideToolbarsEnabled,
      guideGeometry: guideGeometry,
      orientation: orientation,
      platform: platform,
      liveOverlay: effectiveLiveOverlay,
    );
    final ReaderTouchAreaGuidePainter guidePainter =
        ReaderTouchAreaGuidePainter(
          config: config,
          orientation: orientation,
          platform: platform,
          geometry: guideGeometry,
          liveOverlay: effectiveLiveOverlay,
          topSafeInset: topSafeInset,
        );
    final TouchAreaCoordinateTransform transform =
        buildReaderTrackpadCoordinateTransform(
          config: config,
          orientation: orientation,
          platform: platform,
          geometry: guideGeometry,
          liveOverlay: effectiveLiveOverlay,
        );
    return TouchGestureAreaEditor<ReaderTouchAction>(
      core: config.core,
      delegate: delegate,
      profileId: profileId,
      orientation: orientation,
      gesture: gesture,
      scope: scope,
      platform: platform,
      liveOverlay: effectiveLiveOverlay,
      liveOverlayRect: liveOverlayRect,
      guidePainter: guidePainter.paint,
      coordinateTransform: transform,
      onCancel: onCancel,
      onSave: onSave,
    );
  }
}

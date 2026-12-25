import 'package:material_ui/material_ui.dart';

import 'package:fushi/src/media/video/touch_gestures/video_touch_gestures.dart';
import 'package:fushi/src/utils/adaptive/adaptive_platform.dart';
import 'package:fushi/src/utils/components/glass/fushi_apple_palette.dart';

/// Compact proportional mini-preview of a gesture's normalized touch zone.
///
/// Renders inside a fixed `50 × 42 dp` bounding slot (`48 × 27 dp` for 16:9
/// landscape, `24 × 42 dp` for 9:16 portrait) so gesture list cards stay
/// spacious inside narrow ~`400 dp` landscape player panels.
///
/// Wrapped in [RepaintBoundary] so scrolling the gesture list never repaints
/// unchanged thumbnails.
class VideoTouchGestureAreaPreview extends StatelessWidget {
  const VideoTouchGestureAreaPreview({
    super.key,
    required this.area,
    required this.orientation,
    this.enabled = true,
    this.severity,
    this.isGlobal = false,
  });

  static const Size slotSize = Size(50, 42);

  final VideoTouchGestureArea area;
  final VideoTouchOrientation orientation;
  final bool enabled;
  final VideoTouchDiagnosticSeverity? severity;
  final bool isGlobal;

  @override
  Widget build(BuildContext context) {
    final bool glass = isGlassDesign(context);
    final ColorScheme cs = Theme.of(context).colorScheme;
    final FushiAppleColors? apple = glass ? appleColorsOf(context) : null;

    final Color accent = switch (severity) {
      VideoTouchDiagnosticSeverity.error =>
        glass ? apple!.destructive : cs.error,
      VideoTouchDiagnosticSeverity.warning =>
        glass ? apple!.warning : cs.tertiary,
      null when isGlobal => glass ? apple!.accent : cs.secondary,
      null => glass ? apple!.accent : cs.primary,
    };

    final Color frameBg = glass
        ? apple!.tertiaryFill
        : cs.surfaceContainerHighest;
    final Color frameBorder = glass
        ? apple!.separator
        : cs.outlineVariant.withValues(alpha: 0.7);
    final Color gridColor = glass
        ? apple!.label.withValues(alpha: 0.14)
        : cs.onSurfaceVariant.withValues(alpha: 0.18);

    final Size frameSize = orientation == VideoTouchOrientation.landscape
        ? const Size(48, 27)
        : const Size(24, 42);

    return RepaintBoundary(
      child: SizedBox(
        width: slotSize.width,
        height: slotSize.height,
        child: Center(
          child: CustomPaint(
            size: frameSize,
            painter: _AreaPreviewPainter(
              area: area,
              enabled: enabled,
              accent: accent,
              frameBg: frameBg,
              frameBorder: frameBorder,
              gridColor: gridColor,
            ),
          ),
        ),
      ),
    );
  }
}

class _AreaPreviewPainter extends CustomPainter {
  const _AreaPreviewPainter({
    required this.area,
    required this.enabled,
    required this.accent,
    required this.frameBg,
    required this.frameBorder,
    required this.gridColor,
  });

  final VideoTouchGestureArea area;
  final bool enabled;
  final Color accent;
  final Color frameBg;
  final Color frameBorder;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    final RRect frame = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(4),
    );

    canvas.save();
    canvas.clipRRect(frame);
    canvas.drawRRect(frame, Paint()..color = frameBg);

    if (area.mode == VideoTouchAreaMode.grid) {
      final Paint gridPaint = Paint()
        ..color = gridColor
        ..strokeWidth = 0.75;
      for (int c = 1; c < area.cols; c++) {
        final double x = size.width * (c / area.cols);
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
      }
      for (int r = 1; r < area.rows; r++) {
        final double y = size.height * (r / area.rows);
        canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
      }
    }

    final Paint fillPaint = Paint()
      ..color = accent.withValues(alpha: enabled ? 0.50 : 0.20);
    final Paint strokePaint = Paint()
      ..color = accent.withValues(alpha: enabled ? 0.95 : 0.45)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    for (final NormalizedRect r in area.toRects()) {
      final Rect rect = Rect.fromLTRB(
        r.left * size.width,
        r.top * size.height,
        r.right * size.width,
        r.bottom * size.height,
      );
      canvas.drawRect(rect, fillPaint);
      canvas.drawRect(rect.deflate(0.5), strokePaint);
    }

    canvas.restore();

    canvas.drawRRect(
      frame,
      Paint()
        ..color = frameBorder
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
  }

  @override
  bool shouldRepaint(_AreaPreviewPainter oldDelegate) =>
      oldDelegate.area != area ||
      oldDelegate.enabled != enabled ||
      oldDelegate.accent != accent ||
      oldDelegate.frameBg != frameBg ||
      oldDelegate.frameBorder != frameBorder ||
      oldDelegate.gridColor != gridColor;
}

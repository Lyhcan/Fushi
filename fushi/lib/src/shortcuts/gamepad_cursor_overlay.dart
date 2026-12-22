import 'dart:ui' show FlutterView;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:fushi/src/shortcuts/gamepad_cursor_controller.dart';
import 'package:fushi/src/shortcuts/gamepad_cursor_settings.dart';

/// Mounts the 120 Hz virtual cursor overlay **OUTSIDE `FushiAppUiScale`**
/// (at the top of `MaterialApp.builder`) so logical coordinates match
/// `FlutterView` 1:1 with **0 px drift** across portrait, landscape (left or
/// right camera cutout), edge-to-edge, and any `app_ui_scale`.
///
/// Uses a compact [RepaintBoundary] translated on the GPU via [Flow] so
/// moving the cursor at 120 Hz triggers zero widget rebuilds, zero reticle
/// repaints, and never allocates/destroys a full-screen overlay swapchain layer
/// over Hybrid Composition WebViews.
class GamepadVirtualCursorHost extends StatefulWidget {
  const GamepadVirtualCursorHost({
    super.key,
    required this.child,
    this.controller,
  });

  final Widget child;
  final GamepadCursorController? controller;

  @override
  State<GamepadVirtualCursorHost> createState() =>
      _GamepadVirtualCursorHostState();
}

class _GamepadVirtualCursorHostState extends State<GamepadVirtualCursorHost>
    with TickerProviderStateMixin {
  GamepadCursorController get _controller =>
      widget.controller ?? GamepadCursorController.instance;

  @override
  void initState() {
    super.initState();
    _controller.attachTickerProvider(this);
  }

  @override
  void didUpdateWidget(covariant GamepadVirtualCursorHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    final GamepadCursorController prev =
        oldWidget.controller ?? GamepadCursorController.instance;
    final GamepadCursorController next = _controller;
    if (!identical(prev, next)) {
      prev.detachTickerProvider();
      next.attachTickerProvider(this);
    }
  }

  @override
  void dispose() {
    _controller.detachTickerProvider();
    super.dispose();
  }

  void _syncViewportAndTheme(BuildContext context) {
    final FlutterView view = View.of(context);
    final double dpr = view.devicePixelRatio;
    final Size logical = Size(
      view.physicalSize.width / dpr,
      view.physicalSize.height / dpr,
    );
    _controller.updateViewport(
      size: logical,
      devicePixelRatio: dpr,
      viewId: view.viewId,
    );
    if (context.findAncestorWidgetOfExactType<Theme>() != null) {
      _controller.updateThemePrimaryColor(
        Theme.of(context).colorScheme.primary,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    _syncViewportAndTheme(context);
    // On Android, the virtual cursor lives inside an isolated native
    // TYPE_APPLICATION_PANEL sub-window so Flutter never allocates an overlay
    // surface above Hybrid Composition WebViews.
    if (_controller.usesNativeCursorOverlay) {
      return widget.child;
    }
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        widget.child,
        IgnorePointer(
          ignoring: true,
          child: ExcludeSemantics(
            child: ValueListenableBuilder<ResolvedGamepadCursorVisuals>(
              valueListenable: _controller.visualsListenable,
              builder:
                  (
                    BuildContext context,
                    ResolvedGamepadCursorVisuals visuals,
                    _,
                  ) {
                    return Flow(
                      delegate: _VirtualCursorFlowDelegate(
                        _controller,
                        boxSize: visuals.boxSizeDp,
                      ),
                      children: <Widget>[
                        RepaintBoundary(
                          child: Opacity(
                            opacity: visuals.opacity,
                            child: SizedBox.square(
                              dimension: visuals.boxSizeDp,
                              child: CustomPaint(
                                painter: GamepadCursorPainter(
                                  visuals: visuals,
                                  pressedListenable:
                                      _controller.primaryPressedListenable,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
            ),
          ),
        ),
      ],
    );
  }
}

class _VirtualCursorFlowDelegate extends FlowDelegate {
  _VirtualCursorFlowDelegate(this.controller, {required this.boxSize})
    : super(repaint: controller);

  final GamepadCursorController controller;
  final double boxSize;

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) =>
      BoxConstraints.tight(Size.square(boxSize));

  @override
  void paintChildren(FlowPaintingContext context) {
    if (!controller.visible) return;
    final Offset pos = controller.position;
    final double half = boxSize * 0.5;
    context.paintChild(
      0,
      transform: Matrix4.translationValues(pos.dx - half, pos.dy - half, 0.0),
    );
  }

  @override
  bool shouldRepaint(covariant _VirtualCursorFlowDelegate oldDelegate) =>
      !identical(oldDelegate.controller, controller) ||
      oldDelegate.boxSize != boxSize;
}

/// Shared cursor painter used by both the Desktop/iOS overlay and the live
/// preview card in Settings. Geometry matches `GamepadCursorView.java` 1:1.
class GamepadCursorPainter extends CustomPainter {
  GamepadCursorPainter({
    required this.visuals,
    this.pressedListenable,
    this.pressed = false,
  }) : super(repaint: pressedListenable);

  final ResolvedGamepadCursorVisuals visuals;
  final ValueListenable<bool>? pressedListenable;
  final bool pressed;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = Offset(size.width * 0.5, size.height * 0.5);
    final double scale = visuals.sizeScale;
    final double outlineScale = visuals.outlineScale;
    final bool isPressed =
        (pressedListenable?.value ?? pressed) && visuals.clickFeedback;

    switch (visuals.style) {
      case GamepadCursorStyleKind.dot:
        _drawDot(canvas, center, scale, outlineScale, isPressed);
      case GamepadCursorStyleKind.pointer:
        _drawPointer(canvas, center, scale, outlineScale, isPressed);
      case GamepadCursorStyleKind.crosshair:
        _drawCrosshair(canvas, center, scale, outlineScale, isPressed);
      case GamepadCursorStyleKind.ring:
        _drawRingDot(canvas, center, scale, outlineScale, isPressed);
    }
  }

  void _drawRingDot(
    Canvas canvas,
    Offset center,
    double scale,
    double outlineScale,
    bool isPressed,
  ) {
    final double outerRadius = (isPressed ? 11.0 : 13.5) * scale;
    final double innerRadius = (isPressed ? 3.5 : 2.8) * scale;

    final Paint haloPaint = Paint()
      ..color = visuals.outlineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = (isPressed ? 3.4 : 3.0) * outlineScale * scale;
    canvas.drawCircle(center, outerRadius, haloPaint);

    final Paint ringPaint = Paint()
      ..color = isPressed ? visuals.pressedColor : visuals.color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8 * scale;
    canvas.drawCircle(center, outerRadius, ringPaint);

    if (isPressed) {
      final Paint fillPaint = Paint()
        ..color = visuals.pressedFill
        ..style = PaintingStyle.fill;
      final double fillRadius = (outerRadius - 1.0 * scale).clamp(
        0.5,
        double.infinity,
      );
      canvas.drawCircle(center, fillRadius, fillPaint);
    }

    final Paint centerHalo = Paint()
      ..color = visuals.centerHaloColor
      ..style = PaintingStyle.fill;
    canvas.drawCircle(
      center,
      innerRadius + 1.1 * outlineScale * scale,
      centerHalo,
    );

    final Paint centerDot = Paint()
      ..color = visuals.centerDotColor
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, innerRadius, centerDot);
  }

  void _drawDot(
    Canvas canvas,
    Offset center,
    double scale,
    double outlineScale,
    bool isPressed,
  ) {
    final double dotRadius = (isPressed ? 7.2 : 6.0) * scale;
    if (isPressed) {
      canvas.drawCircle(
        center,
        10.5 * scale,
        Paint()
          ..color = visuals.pressedFill
          ..style = PaintingStyle.fill,
      );
    }
    canvas.drawCircle(
      center,
      dotRadius,
      Paint()
        ..color = visuals.outlineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6 * outlineScale * scale,
    );
    canvas.drawCircle(
      center,
      dotRadius,
      Paint()
        ..color = isPressed ? visuals.pressedColor : visuals.color
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      center,
      1.5 * scale,
      Paint()
        ..color = visuals.centerHaloColor
        ..style = PaintingStyle.fill,
    );
  }

  void _drawPointer(
    Canvas canvas,
    Offset center,
    double scale,
    double outlineScale,
    bool isPressed,
  ) {
    final double pScale = scale * (isPressed ? 0.90 : 1.0);
    if (isPressed) {
      canvas.drawCircle(
        center,
        6.5 * scale,
        Paint()
          ..color = visuals.pressedFill
          ..style = PaintingStyle.fill,
      );
    }
    final Path path = Path()
      ..moveTo(center.dx, center.dy)
      ..lineTo(center.dx, center.dy + 21.5 * pScale)
      ..lineTo(center.dx + 5.2 * pScale, center.dy + 16.8 * pScale)
      ..lineTo(center.dx + 8.6 * pScale, center.dy + 23.6 * pScale)
      ..lineTo(center.dx + 11.8 * pScale, center.dy + 22.1 * pScale)
      ..lineTo(center.dx + 8.4 * pScale, center.dy + 15.3 * pScale)
      ..lineTo(center.dx + 15.2 * pScale, center.dy + 14.8 * pScale)
      ..close();

    canvas.drawPath(
      path,
      Paint()
        ..color = visuals.outlineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.8 * outlineScale * scale
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = isPressed ? visuals.pressedColor : visuals.color
        ..style = PaintingStyle.fill,
    );
  }

  void _drawCrosshair(
    Canvas canvas,
    Offset center,
    double scale,
    double outlineScale,
    bool isPressed,
  ) {
    final double gap = (isPressed ? 3.2 : 4.2) * scale;
    final double end = gap + (isPressed ? 8.2 : 9.6) * scale;
    final double dotRadius = (isPressed ? 2.2 : 1.8) * scale;

    if (isPressed) {
      canvas.drawCircle(
        center,
        9.5 * scale,
        Paint()
          ..color = visuals.pressedFill
          ..style = PaintingStyle.fill,
      );
    }

    final Paint halo = Paint()
      ..color = visuals.outlineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.4 * outlineScale * scale
      ..strokeCap = StrokeCap.round;
    final Paint fg = Paint()
      ..color = isPressed ? visuals.pressedColor : visuals.color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8 * scale
      ..strokeCap = StrokeCap.round;

    for (final Paint p in <Paint>[halo, fg]) {
      canvas.drawLine(
        Offset(center.dx, center.dy - gap),
        Offset(center.dx, center.dy - end),
        p,
      );
      canvas.drawLine(
        Offset(center.dx, center.dy + gap),
        Offset(center.dx, center.dy + end),
        p,
      );
      canvas.drawLine(
        Offset(center.dx - gap, center.dy),
        Offset(center.dx - end, center.dy),
        p,
      );
      canvas.drawLine(
        Offset(center.dx + gap, center.dy),
        Offset(center.dx + end, center.dy),
        p,
      );
    }

    canvas.drawCircle(
      center,
      dotRadius + 1.0 * outlineScale * scale,
      Paint()
        ..color = visuals.centerHaloColor
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      center,
      dotRadius,
      Paint()
        ..color = visuals.centerDotColor
        ..style = PaintingStyle.fill,
    );
  }

  @override
  bool shouldRepaint(covariant GamepadCursorPainter oldDelegate) =>
      oldDelegate.visuals != visuals ||
      oldDelegate.pressed != pressed ||
      !identical(oldDelegate.pressedListenable, pressedListenable);
}

import 'dart:ui' show FlutterView;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';
import 'package:fushi/src/shortcuts/gamepad_cursor_controller.dart';

const double _kCursorBoxSize = 48.0;
const double _kCursorBoxHalf = _kCursorBoxSize / 2.0;

/// Mounts the 120 Hz virtual cursor overlay **OUTSIDE `FushiAppUiScale`**
/// (at the top of `MaterialApp.builder`) so logical coordinates match
/// `FlutterView` 1:1 with **0 px drift** across portrait, landscape (left or
/// right camera cutout), edge-to-edge, and any `app_ui_scale`.
///
/// Uses a compact 48x48 [RepaintBoundary] translated on the GPU via [Flow] so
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

  void _syncViewport(BuildContext context) {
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
  }

  @override
  Widget build(BuildContext context) {
    _syncViewport(context);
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
            child: Flow(
              delegate: _VirtualCursorFlowDelegate(_controller),
              children: <Widget>[
                RepaintBoundary(
                  child: SizedBox.square(
                    dimension: _kCursorBoxSize,
                    child: CustomPaint(
                      painter: _VirtualCursorPainter(
                        pressedListenable: _controller.primaryPressedListenable,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _VirtualCursorFlowDelegate extends FlowDelegate {
  _VirtualCursorFlowDelegate(this.controller) : super(repaint: controller);

  final GamepadCursorController controller;

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) =>
      BoxConstraints.tight(const Size.square(_kCursorBoxSize));

  @override
  void paintChildren(FlowPaintingContext context) {
    if (!controller.visible) return;
    final Offset pos = controller.position;
    context.paintChild(
      0,
      transform: Matrix4.translationValues(
        pos.dx - _kCursorBoxHalf,
        pos.dy - _kCursorBoxHalf,
        0.0,
      ),
    );
  }

  @override
  bool shouldRepaint(covariant _VirtualCursorFlowDelegate oldDelegate) =>
      !identical(oldDelegate.controller, controller);
}

class _VirtualCursorPainter extends CustomPainter {
  _VirtualCursorPainter({required this.pressedListenable})
    : super(repaint: pressedListenable);

  final ValueListenable<bool> pressedListenable;

  @override
  void paint(Canvas canvas, Size size) {
    const Offset center = Offset(_kCursorBoxHalf, _kCursorBoxHalf);
    final bool pressed = pressedListenable.value;
    final double outerRadius = pressed ? 11.0 : 13.5;
    final double innerRadius = pressed ? 3.5 : 2.8;

    // Subtle dark halo for contrast over white EPUB pages and light cards.
    final Paint haloPaint = Paint()
      ..color = const Color(0x99000000)
      ..style = PaintingStyle.stroke
      ..strokeWidth = pressed ? 3.4 : 3.0;
    canvas.drawCircle(center, outerRadius, haloPaint);

    // Crisp white outer ring for contrast over dark Stremio / OLED video.
    final Paint ringPaint = Paint()
      ..color = pressed ? const Color(0xFFE0F2FE) : const Color(0xF5FFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8;
    canvas.drawCircle(center, outerRadius, ringPaint);

    // Translucent fill when pressing A so click/long-press/drag feels tactile.
    if (pressed) {
      final Paint fillPaint = Paint()
        ..color = const Color(0x4438BDF8)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(center, outerRadius - 1.0, fillPaint);
    }

    // Center dot pinpointing the exact 0 px tap target.
    final Paint centerHalo = Paint()
      ..color = const Color(0xB3000000)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, innerRadius + 1.1, centerHalo);

    final Paint centerDot = Paint()
      ..color = const Color(0xFFFFFFFF)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, innerRadius, centerDot);
  }

  @override
  bool shouldRepaint(covariant _VirtualCursorPainter oldDelegate) =>
      !identical(oldDelegate.pressedListenable, pressedListenable);
}

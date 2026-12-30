import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:fushi/src/media/video/video_sidebar_policy.dart';
import 'package:fushi/src/utils/components/fushi_motion_tokens.dart'
    show FushiSprings;

/// Imperative handle that lets touch swipe-to-dismiss and resize-handle
/// over-drag drive [VideoPushAsideRow]'s [AnimationController] 1:1 at 120 Hz
/// without calling `setState` per frame and while preserving BUG-3888 content
/// width freezing.
class VideoPushAsideController {
  _VideoPushAsideRowState? _state;

  void _attach(_VideoPushAsideRowState state) {
    _state = state;
  }

  void _detach(_VideoPushAsideRowState state) {
    if (identical(_state, state)) {
      _state = null;
    }
  }

  /// Begins an interactive outward swipe-to-dismiss drag.
  void beginInteractiveDrag() => _state?._beginInteractiveDrag();

  /// Applies a frame-local outward delta in logical pixels (positive = closing,
  /// negative = reversing back toward open) linearly onto the panel offset.
  void updateInteractiveDrag(
    double outwardDeltaPx, {
    required double panelWidth,
  }) => _state?._updateInteractiveDrag(outwardDeltaPx, panelWidth: panelWidth);

  /// Ends an interactive body swipe, dismissing past the distance/velocity
  /// threshold or snapping smoothly back to open otherwise.
  void endInteractiveDrag({required double outwardVelocityDpPerSec}) => _state
      ?._endInteractiveDrag(outwardVelocityDpPerSec: outwardVelocityDpPerSec);

  /// Cancels an interactive body swipe and snaps smoothly back to open.
  void cancelInteractiveDrag() => _state?._cancelInteractiveDrag();

  /// Drives the panel offset during resize-handle over-drag past `minPanelWidth`.
  void updateResizeOverdrag(double overdragDp, {required double panelWidth}) =>
      _state?._updateResizeOverdrag(overdragDp, panelWidth: panelWidth);

  /// Ends a resize-handle over-drag gesture.
  void endResizeOverdrag({
    required bool dismiss,
    double outwardVelocityDpPerSec = 0.0,
  }) => _state?._endResizeOverdrag(
    dismiss: dismiss,
    outwardVelocityDpPerSec: outwardVelocityDpPerSec,
  );
}

/// 视频页 push-aside 布局：`Stack[画面格, 侧栏列]`（固定槽位顺序，切换左右零重挂）。
///
/// **侧栏列**（BUG-3888 第一段）：收起动画全程保留面板（只是不接指针），动画走完
/// （[AnimationStatus.dismissed]）才卸载。面板子树约束恒为 [width]
/// （[OverflowBox] + [ClipRect] 裁出当前列宽），动画帧里既不重建也不重新排版。
///
/// **画面格宽度在动画与拖拽期间冻结**（BUG-3888 第二段）：动画/交互拖拽开始时画面格
/// 多宽，整段就按多宽排版，结束才一次性换成新宽度：
/// - 右侧（[VideoSidebarSide.right]）：展开时画面锚定 `left: 0`；收起/拖出时 `gap`
///   填充在 `left: contentWidth..cellWidth`。
/// - 左侧（[VideoSidebarSide.left]）：展开时画面锚定 `right: 0`；收起/拖出时 `gap`
///   填充在 `left: 0..(cellWidth - contentWidth)`。
///
/// **零重挂**（BUG-3704）：固定 `[videoSlot, panelSlot]` 两个 `Positioned` 槽位，
/// 运行时切换 [VideoSidebarSide.right] ↔ [VideoSidebarSide.left] 时画面子树不换
/// 索引，WebView / 视频纹理不会重挂重载。
class VideoPushAsideRow extends StatefulWidget {
  const VideoPushAsideRow({
    super.key,
    required this.open,
    required this.width,
    required this.duration,
    required this.content,
    required this.builder,
    required this.gapColor,
    required this.curve,
    this.side = VideoSidebarSide.right,
    this.overlayMode = false,
    this.freezeContentDuringTransition = false,
    this.controller,
    this.onSwipeDismissed,
  });

  /// 侧栏是否打开（动画目标）。
  final bool open;

  /// 打开后的列宽（含安全区）。面板内容始终按这个宽度排版。
  final double width;

  /// 伸缩时长；为 [Duration.zero] 时（墨水屏 / 减弱动态效果）直接跳到终态。
  final Duration duration;

  final Curve curve;

  /// 侧栏停靠边（默认右侧）。
  final VideoSidebarSide side;

  /// When `true` (used strictly by the `Translucent` preset in landscape),
  /// Slot 0 keeps the full `rowWidth` underneath while Slot 1 floats over the
  /// docked video edge without shrinking the video.
  /// Strictly `false` for `followTheme`, `minimal`, and `pureOled`.
  final bool overlayMode;

  /// Whether to freeze content width during open/close/swipe transitions
  /// (BUG-3888 workaround for Windows ANGLE/Impeller external texture present
  /// stalls). When `false` (Android/iOS/macOS/Linux), `contentWidth` matches
  /// `cellWidth` on every frame with `gapWidth == 0` so the video resizes 1:1.
  final bool freezeContentDuringTransition;

  /// 可选的交互式拖拽 / 把手过拉控制器。
  final VideoPushAsideController? controller;

  /// 交互式滑出或过拉动画走到 [AnimationStatus.dismissed] 时回调，通知宿主同步逻辑关闭态。
  final VoidCallback? onSwipeDismissed;

  /// 画面格（视频 + 它上面的字幕 / 控制条）。
  final Widget content;

  /// 面板内容。只在本控件自身 build 时调用（父级重建 / 开关切换），动画帧不调用。
  final WidgetBuilder builder;

  /// 收起动画里画面（冻结在窄宽）与滑出中的列之间那条的填充色：传面板整列底色，
  /// 看起来就是面板还在原处。
  final Color gapColor;

  @override
  State<VideoPushAsideRow> createState() => _VideoPushAsideRowState();
}

/// 一段开 / 关动画或交互拖拽开始时的几何。行宽或面板宽度与它不符就失效。
class _FrozenContent {
  const _FrozenContent({
    required this.contentWidth,
    required this.rowWidth,
    required this.panelWidth,
  });

  final double contentWidth;
  final double rowWidth;
  final double panelWidth;

  bool matches(double row, double panel) =>
      row == rowWidth && panel == panelWidth;
}

class _VideoPushAsideRowState extends State<VideoPushAsideRow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
    value: widget.open ? 1 : 0,
  )..addStatusListener(_onStatus);

  _FrozenContent? _frozen;
  bool _interactiveDragging = false;
  bool _dismissingViaSwipe = false;

  /// 解冻信号：只让画面格那层 [AnimatedBuilder] 重排，面板不重建。
  final ValueNotifier<int> _unfrozen = ValueNotifier<int>(0);

  /// 最近一次排版时的行宽 / 画面格宽 / 面板宽：开关/拖拽那一刻据此冻结。
  double? _lastRowWidth;
  double? _lastContentWidth;
  double? _lastPanelWidth;

  @override
  void initState() {
    super.initState();
    widget.controller?._attach(this);
  }

  void _captureFrozen() {
    if (!widget.freezeContentDuringTransition) return;
    final double? row = _lastRowWidth;
    final double? content = _lastContentWidth;
    final double? panel = _lastPanelWidth;
    if (_frozen == null && row != null && content != null && panel != null) {
      _frozen = _FrozenContent(
        contentWidth: content,
        rowWidth: row,
        panelWidth: panel,
      );
    }
  }

  void _beginInteractiveDrag() {
    if (!mounted) return;
    if (!widget.open && _controller.isDismissed) return;
    _captureFrozen();
    _controller.stop();
    _dismissingViaSwipe = false;
    _interactiveDragging = true;
    _unfrozen.value++;
  }

  void _updateInteractiveDrag(
    double outwardDeltaPx, {
    required double panelWidth,
  }) {
    if (!mounted || panelWidth <= 0) return;
    if (!_interactiveDragging) {
      _beginInteractiveDrag();
    }
    final double next = (_controller.value - outwardDeltaPx / panelWidth).clamp(
      0.0,
      1.0,
    );
    _controller.value = next;
  }

  void _endInteractiveDrag({required double outwardVelocityDpPerSec}) {
    if (!mounted || !_interactiveDragging) return;
    final double dismissedFraction = 1.0 - _controller.value;
    final bool shouldDismiss = VideoSidebarSwipePhysics.shouldDismissByDrag(
      dismissedFraction: dismissedFraction,
      outwardVelocityDpPerSec: outwardVelocityDpPerSec,
    );
    _interactiveDragging = false;
    if (shouldDismiss) {
      _dismissViaSwipe(outwardVelocityDpPerSec: outwardVelocityDpPerSec);
    } else {
      _snapBackOpen(outwardVelocityDpPerSec: outwardVelocityDpPerSec);
    }
  }

  void _cancelInteractiveDrag() {
    if (!mounted || !_interactiveDragging) return;
    _interactiveDragging = false;
    _snapBackOpen();
  }

  void _updateResizeOverdrag(double overdragDp, {required double panelWidth}) {
    if (!mounted || panelWidth <= 0) return;
    if (!_interactiveDragging) {
      _captureFrozen();
      _controller.stop();
      _dismissingViaSwipe = false;
      _interactiveDragging = true;
    }
    final double next = (1.0 - overdragDp / panelWidth).clamp(0.0, 1.0);
    _controller.value = next;
  }

  void _endResizeOverdrag({
    required bool dismiss,
    double outwardVelocityDpPerSec = 0.0,
  }) {
    if (!mounted || !_interactiveDragging) return;
    _interactiveDragging = false;
    if (dismiss) {
      _dismissViaSwipe(outwardVelocityDpPerSec: outwardVelocityDpPerSec);
    } else {
      _snapBackOpen(outwardVelocityDpPerSec: outwardVelocityDpPerSec);
    }
  }

  void _dismissViaSwipe({double outwardVelocityDpPerSec = 0.0}) {
    _dismissingViaSwipe = true;
    if (_controller.value <= 0.0 || widget.duration == Duration.zero) {
      _controller.value = 0.0;
      _dismissingViaSwipe = false;
      _interactiveDragging = false;
      setState(() => _frozen = null);
      widget.onSwipeDismissed?.call();
      return;
    }
    final double panelWidth = widget.width > 0
        ? widget.width
        : (_lastPanelWidth ?? 0.0);
    final double omega = math.sqrt(FushiSprings.effectsDefault.stiffness);
    final double rawVel = panelWidth > 0
        ? (-outwardVelocityDpPerSec / panelWidth)
        : 0.0;
    // Critically damped spring (ζ = 1.0): clamp velocity toward target (<= 0)
    // and inside the no-overshoot bound so progress decreases monotonically.
    final double vel = rawVel.clamp(-omega * _controller.value * 0.98, 0.0);
    // MUST use animateBackWith so AnimationController reports dismissed at 0.0.
    _controller.animateBackWith(
      FushiSprings.effectsDefault.simulation(
        _controller.value,
        0.0,
        velocity: vel,
      ),
    );
  }

  void _snapBackOpen({double outwardVelocityDpPerSec = 0.0}) {
    _dismissingViaSwipe = false;
    if (_controller.value >= 1.0 || widget.duration == Duration.zero) {
      _controller.value = 1.0;
      _frozen = null;
      _unfrozen.value++;
      return;
    }
    final double panelWidth = widget.width > 0
        ? widget.width
        : (_lastPanelWidth ?? 0.0);
    final double omega = math.sqrt(FushiSprings.effectsDefault.stiffness);
    final double rawVel = panelWidth > 0
        ? (-outwardVelocityDpPerSec / panelWidth)
        : 0.0;
    // Critically damped spring (ζ = 1.0): clamp velocity toward target (>= 0)
    // and inside the no-overshoot bound so progress increases monotonically.
    final double vel = rawVel.clamp(
      0.0,
      omega * (1.0 - _controller.value) * 0.98,
    );
    _controller.animateWith(
      FushiSprings.effectsDefault.simulation(
        _controller.value,
        1.0,
        velocity: vel,
      ),
    );
  }

  void _onStatus(AnimationStatus status) {
    if (!mounted || _interactiveDragging) return;
    if (status == AnimationStatus.dismissed) {
      final bool notifyDismiss = _dismissingViaSwipe;
      _dismissingViaSwipe = false;
      _interactiveDragging = false;
      setState(() => _frozen = null);
      if (notifyDismiss) {
        widget.onSwipeDismissed?.call();
      }
    } else if (status == AnimationStatus.completed) {
      _dismissingViaSwipe = false;
      if (_frozen != null && !_interactiveDragging) {
        _frozen = null;
        _unfrozen.value++;
      }
    }
  }

  @override
  void didUpdateWidget(VideoPushAsideRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller?._detach(this);
      widget.controller?._attach(this);
    }
    _controller.duration = widget.duration;
    if (!widget.freezeContentDuringTransition) {
      _frozen = null;
    }
    if (oldWidget.side != widget.side) {
      _frozen = null;
      _interactiveDragging = false;
      _dismissingViaSwipe = false;
    }
    if (oldWidget.open != widget.open) {
      _interactiveDragging = false;
      _dismissingViaSwipe = false;
      _captureFrozen();
      if (widget.open) {
        _controller.animateTo(
          1.0,
          duration: widget.duration,
          curve: widget.curve,
        );
      } else {
        _controller.animateBack(
          0.0,
          duration: widget.duration,
          curve: widget.curve,
        );
      }
      // 零时长时上面已同步走到终态（状态回调里解冻）；这里兜一次，避免残留冻结。
      if (!_controller.isAnimating) _frozen = null;
    }
  }

  @override
  void dispose() {
    widget.controller?._detach(this);
    _controller.dispose();
    _unfrozen.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool isLeft = widget.side == VideoSidebarSide.left;
    final bool mountPanel = !_controller.isDismissed || _interactiveDragging;
    final Widget? panel = mountPanel
        ? IgnorePointer(
            // 收起中的面板只是视觉残留，不接指针（光标 / 查词 / 拖拽都不该在它上面发生）。
            ignoring: !widget.open && !_interactiveDragging,
            child: widget.builder(context),
          )
        : null;
    final Widget content = widget.content;
    final Widget gap = ColoredBox(color: widget.gapColor);
    return LayoutBuilder(
      builder: (BuildContext _, BoxConstraints constraints) {
        final double rowWidth = constraints.maxWidth;
        final double panelWidth = widget.width;
        return AnimatedBuilder(
          animation: Listenable.merge(<Listenable>[_controller, _unfrozen]),
          builder: (BuildContext _, Widget? __) {
            final double progress = _controller.value.clamp(0.0, 1.0);
            final double columnWidth = mountPanel ? panelWidth * progress : 0;
            final bool isOverlay = widget.overlayMode;
            final double cellWidth = isOverlay
                ? rowWidth
                : (rowWidth - columnWidth).clamp(0.0, rowWidth);
            final _FrozenContent? frozen = _frozen;
            double contentWidth = cellWidth;
            if (!isOverlay && frozen != null) {
              if ((_controller.isAnimating || _interactiveDragging) &&
                  frozen.matches(rowWidth, panelWidth)) {
                contentWidth = frozen.contentWidth;
              } else {
                // 窗口 / 全屏 / 拖拽改宽发生在动画途中：按实际宽度，本段动画不再冻结。
                _frozen = null;
              }
            }
            _lastRowWidth = rowWidth;
            _lastContentWidth = contentWidth;
            _lastPanelWidth = panelWidth;
            final bool overflowing = !isOverlay && contentWidth > cellWidth;
            final double gapWidth = (isOverlay || overflowing)
                ? 0
                : cellWidth - contentWidth;
            return Stack(
              fit: StackFit.expand,
              children: <Widget>[
                // Slot 0: video (ALWAYS first child so live Right <-> Left switch
                // never remounts WebView or video texture — BUG-3704).
                Positioned(
                  key: const ValueKey<String>('video-push-aside-content-slot'),
                  left: isOverlay ? 0 : (isLeft ? columnWidth : 0),
                  top: 0,
                  bottom: 0,
                  width: cellWidth,
                  child: Stack(
                    // 展开中画面比格子宽：裁到格子（被面板盖住的那条本来就看不见）；
                    // 平时不裁，保持原先画面格不裁剪的行为。
                    clipBehavior: overflowing ? Clip.hardEdge : Clip.none,
                    children: <Widget>[
                      Positioned(
                        left: isLeft && !isOverlay ? null : 0,
                        right: isLeft && !isOverlay ? 0 : null,
                        top: 0,
                        bottom: 0,
                        width: contentWidth,
                        child: content,
                      ),
                      if (!isOverlay)
                        Positioned(
                          left: isLeft ? 0 : contentWidth,
                          top: 0,
                          bottom: 0,
                          width: gapWidth,
                          child: gap,
                        ),
                    ],
                  ),
                ),
                // Slot 1: sidebar panel (ALWAYS second child).
                Positioned(
                  key: const ValueKey<String>('video-push-aside-panel-slot'),
                  left: isLeft
                      ? 0
                      : (isOverlay ? rowWidth - columnWidth : cellWidth),
                  top: 0,
                  bottom: 0,
                  width: columnWidth,
                  child: ClipRect(
                    child: OverflowBox(
                      alignment: isLeft
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      minWidth: panelWidth,
                      maxWidth: panelWidth,
                      child: panel,
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

/// Touch/stylus-only horizontal swipe-to-dismiss wrapper participating in
/// Flutter's Gesture Arena so vertical lists and scrollable horizontal chip
/// strips continue to win their own drags naturally.
///
/// Refinements enforced:
/// - Restricts capture to `touch` / `stylus` pointers so desktop mouse drags
///   never dismiss the sidebar accidentally.
/// - Ignores drags that start inside the outer system-gesture edge band.
/// - If the initial horizontal delta moves INWARD (opposite to closing, e.g.
///   Android edge Back direction), ignores the entire gesture until finger lift.
/// - Once started OUTWARD, reversing inward smoothly tracks the sidebar back
///   toward open (`1.0`).
class VideoSidebarSwipeDismissRegion extends StatefulWidget {
  const VideoSidebarSwipeDismissRegion({
    super.key,
    required this.side,
    required this.panelWidth,
    required this.controller,
    required this.child,
    this.enabled = true,
  });

  final VideoSidebarSide side;
  final double panelWidth;
  final VideoPushAsideController controller;
  final Widget child;
  final bool enabled;

  @override
  State<VideoSidebarSwipeDismissRegion> createState() =>
      _VideoSidebarSwipeDismissRegionState();
}

class _VideoSidebarSwipeDismissRegionState
    extends State<VideoSidebarSwipeDismissRegion> {
  bool _ignoredThisGesture = false;
  bool _draggingThisGesture = false;

  void _reset() {
    _ignoredThisGesture = false;
    _draggingThisGesture = false;
  }

  void _handleStart(DragStartDetails details) {
    _reset();
    if (!widget.enabled) {
      _ignoredThisGesture = true;
      return;
    }
    final double screenWidth = MediaQuery.sizeOf(context).width;
    final EdgeInsets systemEdges = MediaQuery.systemGestureInsetsOf(context);
    final double outerInset = widget.side == VideoSidebarSide.right
        ? systemEdges.right
        : systemEdges.left;
    if (VideoSidebarSwipePhysics.isInOuterSystemEdge(
      globalX: details.globalPosition.dx,
      screenWidth: screenWidth,
      side: widget.side,
      outerSystemEdgeInset: outerInset,
    )) {
      _ignoredThisGesture = true;
    }
  }

  void _handleUpdate(DragUpdateDetails details) {
    if (!widget.enabled || _ignoredThisGesture) return;
    final double outward = VideoSidebarSwipePhysics.outwardDelta(
      details.delta.dx,
      widget.side,
    );
    if (!_draggingThisGesture) {
      if (outward < 0) {
        // Started moving inward: ignore this gesture until pointer lifts.
        _ignoredThisGesture = true;
        return;
      }
      if (outward == 0) return;
      _draggingThisGesture = true;
      widget.controller.beginInteractiveDrag();
    }
    widget.controller.updateInteractiveDrag(
      outward,
      panelWidth: widget.panelWidth,
    );
  }

  void _handleEnd(DragEndDetails details) {
    if (_draggingThisGesture) {
      final double outwardVel = VideoSidebarSwipePhysics.outwardDelta(
        details.velocity.pixelsPerSecond.dx,
        widget.side,
      );
      widget.controller.endInteractiveDrag(outwardVelocityDpPerSec: outwardVel);
    }
    _reset();
  }

  void _handleCancel() {
    if (_draggingThisGesture) {
      widget.controller.cancelInteractiveDrag();
    }
    _reset();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: <Type, GestureRecognizerFactory>{
        HorizontalDragGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<
              HorizontalDragGestureRecognizer
            >(
              () => HorizontalDragGestureRecognizer(
                supportedDevices: const <PointerDeviceKind>{
                  PointerDeviceKind.touch,
                  PointerDeviceKind.stylus,
                },
              ),
              (HorizontalDragGestureRecognizer instance) {
                instance
                  ..onStart = _handleStart
                  ..onUpdate = _handleUpdate
                  ..onEnd = _handleEnd
                  ..onCancel = _handleCancel;
              },
            ),
      },
      child: widget.child,
    );
  }
}

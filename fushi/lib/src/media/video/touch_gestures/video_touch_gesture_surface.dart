import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gestures.dart';
import 'package:media_kit_video/media_kit_video.dart'
    show isTouchLikePointerKind;

/// Thin, zero-rebuild Flutter `Listener` shell driving [VideoTouchGestureEngine].
///
/// Mounted above `AdaptiveVideoControls` and below `VideoSubtitleOverlay`,
/// OSDs, side rails, side panels, and dictionary popups. Only listens to raw
/// touch/stylus events (`HitTestBehavior.translucent`) so buttons, M3E seek
/// bars, subtitle glyphs (`_GlyphPriorityHitTest`), and desktop mouse input
/// pass straight through untouched.
class VideoTouchGestureSurface extends StatefulWidget {
  const VideoTouchGestureSurface({
    super.key,
    required this.configListenable,
    required this.platform,
    required this.controlsVisibleListenable,
    required this.isSuspended,
    required this.immersiveState,
    required this.isSyntheticPointer,
    required this.hitsChrome,
    this.hitsSubtitleGlyph,
    required this.subtitleRevealTapSeq,
    required this.onDiscreteAction,
    required this.onControlsCommand,
    required this.onImmersiveLockedTap,
    required this.onSyntheticEmptyAreaTap,
    required this.onHoldStart,
    required this.onHoldMove,
    required this.onHoldEnd,
    required this.createContinuousSession,
    required this.onHapticFeedback,
    this.orientationResolver,
    this.cancelSignal,
    this.timerScheduler,
  });

  final ValueListenable<VideoTouchGestureConfig> configListenable;
  final VideoTouchPlatform platform;
  final ValueListenable<bool> controlsVisibleListenable;
  final bool Function() isSuspended;
  final VideoTouchImmersiveState Function() immersiveState;
  final bool Function(int pointerId) isSyntheticPointer;
  final bool Function(Offset globalPosition, int viewId) hitsChrome;
  final bool Function(Offset globalPosition)? hitsSubtitleGlyph;
  final int Function() subtitleRevealTapSeq;
  final Listenable? cancelSignal;

  /// Defaults to screen dimensions (`MediaQuery.sizeOf(context)`) so
  /// `VideoPortraitLayout` (16:9 video box in portrait screen) resolves to
  /// `VideoTouchOrientation.portrait` while normalized `(nx, ny)` coordinates
  /// remain relative to the actual video surface box.
  final VideoTouchOrientation Function(BuildContext context)?
  orientationResolver;

  /// Injectable timer scheduler for deterministic widget tests.
  final VideoTouchTimerScheduler? timerScheduler;

  final void Function(
    VideoTouchGesture gesture, {
    required VideoTouchPoint localPos,
    required VideoTouchPoint globalPos,
    required VideoTouchSize surfaceSize,
  })
  onDiscreteAction;

  final ValueChanged<VideoTouchControlsCommand> onControlsCommand;
  final ValueChanged<VideoTouchPoint> onImmersiveLockedTap;
  final ValueChanged<VideoTouchPoint> onSyntheticEmptyAreaTap;

  final void Function(
    VideoTouchGesture gesture, {
    required VideoTouchPoint localPos,
    required VideoTouchPoint globalPos,
    required VideoTouchSize surfaceSize,
  })
  onHoldStart;

  final void Function(
    VideoTouchGesture gesture, {
    required double dxFromAnchor,
    required double dyFromAnchor,
    required VideoTouchPoint localPos,
    required VideoTouchPoint globalPos,
  })
  onHoldMove;

  final void Function(VideoTouchGesture gesture, {required bool cancelled})
  onHoldEnd;

  final VideoTouchContinuousSession? Function(VideoTouchContinuousStart start)
  createContinuousSession;

  final VoidCallback onHapticFeedback;

  @override
  State<VideoTouchGestureSurface> createState() =>
      _VideoTouchGestureSurfaceState();
}

class _VideoTouchGestureSurfaceState extends State<VideoTouchGestureSurface>
    implements VideoTouchEngineHost {
  late final VideoTouchGestureEngine _engine;
  bool _disposing = false;

  @override
  void initState() {
    super.initState();
    _engine = VideoTouchGestureEngine(
      host: this,
      scheduleTimer: widget.timerScheduler ?? _defaultScheduleTimer,
    );
    widget.cancelSignal?.addListener(_onCancelSignal);
  }

  @override
  void didUpdateWidget(VideoTouchGestureSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.cancelSignal, widget.cancelSignal)) {
      oldWidget.cancelSignal?.removeListener(_onCancelSignal);
      widget.cancelSignal?.addListener(_onCancelSignal);
    }
  }

  void _onCancelSignal() {
    _engine.cancelActiveSession();
  }

  @override
  void dispose() {
    _disposing = true;
    widget.cancelSignal?.removeListener(_onCancelSignal);
    _engine.dispose();
    super.dispose();
  }

  VideoTouchTimer _defaultScheduleTimer(
    Duration delay,
    void Function() callback,
  ) => _WidgetTouchTimer(delay, callback);

  VideoTouchSize _surfaceSize() {
    final RenderObject? box = context.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      return VideoTouchSize(box.size.width, box.size.height);
    }
    return VideoTouchSize.zero;
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (!isTouchLikePointerKind(event.kind)) return;
    final bool synthetic = widget.isSyntheticPointer(event.pointer);
    final bool hitsChrome = widget.hitsChrome(event.position, event.viewId);
    final bool onGlyph =
        !hitsChrome &&
        (widget.hitsSubtitleGlyph?.call(event.position) ?? false);
    final MediaQueryData mq = MediaQuery.of(context);
    final EdgeInsets sys = mq.systemGestureInsets;
    _engine.handlePointerDown(
      pointer: event.pointer,
      localPos: VideoTouchPoint(event.localPosition.dx, event.localPosition.dy),
      globalPos: VideoTouchPoint(event.position.dx, event.position.dy),
      surfaceSize: _surfaceSize(),
      viewportSize: VideoTouchSize(mq.size.width, mq.size.height),
      systemGestureInsets: VideoTouchEdgeInsets(
        left: sys.left,
        top: sys.top,
        right: sys.right,
        bottom: sys.bottom,
      ),
      timestamp: event.timeStamp,
      isSyntheticPointer: synthetic,
      hitsChrome: hitsChrome,
      startedOnSubtitleGlyph: onGlyph,
    );
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (!isTouchLikePointerKind(event.kind)) return;
    _engine.handlePointerMove(
      pointer: event.pointer,
      localPos: VideoTouchPoint(event.localPosition.dx, event.localPosition.dy),
      globalPos: VideoTouchPoint(event.position.dx, event.position.dy),
      surfaceSize: _surfaceSize(),
      timestamp: event.timeStamp,
    );
  }

  void _handlePointerUp(PointerUpEvent event) {
    if (!isTouchLikePointerKind(event.kind)) return;
    _engine.handlePointerUp(
      pointer: event.pointer,
      localPos: VideoTouchPoint(event.localPosition.dx, event.localPosition.dy),
      globalPos: VideoTouchPoint(event.position.dx, event.position.dy),
      surfaceSize: _surfaceSize(),
      timestamp: event.timeStamp,
    );
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (!isTouchLikePointerKind(event.kind)) return;
    _engine.handlePointerCancel(pointer: event.pointer);
  }

  // ── VideoTouchEngineHost ──────────────────────────────────────────────────

  @override
  VideoTouchGestureConfig get config => widget.configListenable.value;

  @override
  VideoTouchOrientation get orientation {
    if (widget.orientationResolver != null) {
      return widget.orientationResolver!(context);
    }
    final Size screen = MediaQuery.sizeOf(context);
    return screen.height > screen.width
        ? VideoTouchOrientation.portrait
        : VideoTouchOrientation.landscape;
  }

  @override
  VideoTouchPlatform get platform => widget.platform;

  @override
  bool get controlsVisible => widget.controlsVisibleListenable.value;

  @override
  bool get suspended => widget.isSuspended();

  @override
  VideoTouchImmersiveState get immersiveState => widget.immersiveState();

  @override
  int get subtitleRevealTapSeq => widget.subtitleRevealTapSeq();

  @override
  void onDiscreteAction(
    VideoTouchGesture gesture, {
    required VideoTouchPoint localPos,
    required VideoTouchPoint globalPos,
    required VideoTouchSize surfaceSize,
  }) => widget.onDiscreteAction(
    gesture,
    localPos: localPos,
    globalPos: globalPos,
    surfaceSize: surfaceSize,
  );

  @override
  void onControlsCommand(VideoTouchControlsCommand command) =>
      widget.onControlsCommand(command);

  @override
  void onImmersiveLockedTap({required VideoTouchPoint globalPos}) =>
      widget.onImmersiveLockedTap(globalPos);

  @override
  void onSyntheticEmptyAreaTap({required VideoTouchPoint globalPos}) =>
      widget.onSyntheticEmptyAreaTap(globalPos);

  @override
  void onHoldStart(
    VideoTouchGesture gesture, {
    required VideoTouchPoint localPos,
    required VideoTouchPoint globalPos,
    required VideoTouchSize surfaceSize,
  }) => widget.onHoldStart(
    gesture,
    localPos: localPos,
    globalPos: globalPos,
    surfaceSize: surfaceSize,
  );

  @override
  void onHoldMove(
    VideoTouchGesture gesture, {
    required double dxFromAnchor,
    required double dyFromAnchor,
    required VideoTouchPoint localPos,
    required VideoTouchPoint globalPos,
  }) => widget.onHoldMove(
    gesture,
    dxFromAnchor: dxFromAnchor,
    dyFromAnchor: dyFromAnchor,
    localPos: localPos,
    globalPos: globalPos,
  );

  @override
  void onHoldEnd(VideoTouchGesture gesture, {required bool cancelled}) {
    if (_disposing) {
      // Defer cleanup during finalizeTree so host listeners can safely notify.
      final void Function(VideoTouchGesture, {required bool cancelled}) cb =
          widget.onHoldEnd;
      scheduleMicrotask(() => cb(gesture, cancelled: cancelled));
      return;
    }
    widget.onHoldEnd(gesture, cancelled: cancelled);
  }

  @override
  VideoTouchContinuousSession? createContinuousSession(
    VideoTouchContinuousStart start,
  ) => widget.createContinuousSession(start);

  @override
  void onHapticFeedback() => widget.onHapticFeedback();

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _handlePointerDown,
      onPointerMove: _handlePointerMove,
      onPointerUp: _handlePointerUp,
      onPointerCancel: _handlePointerCancel,
      child: const SizedBox.expand(),
    );
  }
}

class _WidgetTouchTimer implements VideoTouchTimer {
  _WidgetTouchTimer(Duration delay, void Function() callback)
    : _timer = Timer(delay, callback);

  final Timer _timer;

  @override
  void cancel() => _timer.cancel();
}

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:fushi/src/reader/touch_gestures/reader_touch_gestures.dart';

bool _isTouchLikePointer(PointerDeviceKind kind) =>
    kind == PointerDeviceKind.touch ||
    kind == PointerDeviceKind.stylus ||
    kind == PointerDeviceKind.invertedStylus;

class _WidgetReaderTouchTimer implements ReaderTouchTimer {
  _WidgetReaderTouchTimer(Duration delay, void Function() callback)
    : _timer = Timer(delay, callback);

  final Timer _timer;

  @override
  void cancel() => _timer.cancel();
}

ReaderTouchTimer _widgetScheduleTimer(
  Duration delay,
  void Function() callback,
) => _WidgetReaderTouchTimer(delay, callback);

/// Selective `OneSequenceGestureRecognizer` host wrapping the Reader WebView
/// body without painting any layer over it (`macOS BUG-1692` safe).
///
/// Enters Flutter's `GestureArena` ONLY when an executable non-`singleTap`
/// gesture exists at `(nx, ny)` in the current reader mode. Everywhere else
/// (including `swipeToLookup` in Phase R2, desktop mouse, and GameSir X5
/// synthetic pointers) `isPointerAllowed` returns `false` for 0 ms native
/// pass-through to `InAppWebView` (`Hybrid Composition`).
class ReaderPageSelectiveGestureHost extends StatefulWidget {
  const ReaderPageSelectiveGestureHost({
    super.key,
    required this.child,
    required this.configListenable,
    required this.platform,
    required this.modeResolver,
    required this.isSuspended,
    required this.isSyntheticPointer,
    required this.hitsChrome,
    required this.onDiscreteAction,
    required this.onHoldStart,
    required this.onHoldMove,
    required this.onHoldEnd,
    required this.createContinuousSession,
    required this.onHapticFeedback,
    this.orientationResolver,
    this.cancelSignal,
    this.timerScheduler,
  });

  final Widget child;
  final ValueListenable<ReaderTouchGestureConfig> configListenable;
  final TouchPlatform platform;
  final ReaderTouchModeContext Function() modeResolver;
  final bool Function() isSuspended;
  final bool Function(int pointerId) isSyntheticPointer;
  final bool Function(Offset globalPosition, int viewId) hitsChrome;
  final Listenable? cancelSignal;
  final TouchOrientation Function(BuildContext context)? orientationResolver;
  final ReaderTouchTimerScheduler? timerScheduler;

  final void Function(
    ReaderTouchGesture gesture, {
    required TouchPoint localPos,
    required TouchPoint globalPos,
    required TouchSize surfaceSize,
  })
  onDiscreteAction;

  final void Function(
    ReaderTouchGesture gesture, {
    required TouchPoint localPos,
    required TouchPoint globalPos,
    required TouchSize surfaceSize,
  })
  onHoldStart;

  final void Function(
    ReaderTouchGesture gesture, {
    required double dxFromAnchor,
    required double dyFromAnchor,
    required TouchPoint localPos,
    required TouchPoint globalPos,
  })
  onHoldMove;

  final void Function(ReaderTouchGesture gesture, {required bool cancelled})
  onHoldEnd;

  final TouchContinuousSession<ReaderTouchAction>? Function(
    TouchContinuousStart<ReaderTouchAction> start,
  )
  createContinuousSession;

  final VoidCallback onHapticFeedback;

  @override
  State<ReaderPageSelectiveGestureHost> createState() =>
      _ReaderPageSelectiveGestureHostState();
}

class _ReaderPageSelectiveGestureHostState
    extends State<ReaderPageSelectiveGestureHost>
    implements ReaderTouchEngineHost {
  late final ReaderTouchGestureEngine _engine;
  _SelectiveReaderPageGestureRecognizer? _recognizer;
  bool _disposing = false;

  @override
  void initState() {
    super.initState();
    _engine = ReaderTouchGestureEngine(
      host: this,
      surfaceKind: ReaderTouchSurfaceKind.page,
      scheduleTimer: widget.timerScheduler ?? _widgetScheduleTimer,
    );
    widget.cancelSignal?.addListener(_onCancelSignal);
  }

  @override
  void didUpdateWidget(ReaderPageSelectiveGestureHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.cancelSignal, widget.cancelSignal)) {
      oldWidget.cancelSignal?.removeListener(_onCancelSignal);
      widget.cancelSignal?.addListener(_onCancelSignal);
    }
  }

  void _onCancelSignal() => _engine.cancelActiveSession();

  @override
  void dispose() {
    _disposing = true;
    widget.cancelSignal?.removeListener(_onCancelSignal);
    _engine.dispose();
    super.dispose();
  }

  RenderBox? _renderBox() {
    final RenderObject? box = context.findRenderObject();
    if (box is RenderBox && box.hasSize) return box;
    return null;
  }

  TouchPoint _localOf(Offset globalPosition) {
    final RenderBox? box = _renderBox();
    if (box == null) return TouchPoint(globalPosition.dx, globalPosition.dy);
    final Offset local = box.globalToLocal(globalPosition);
    return TouchPoint(local.dx, local.dy);
  }

  TouchSize _surfaceSize() {
    final RenderBox? box = _renderBox();
    if (box == null) return TouchSize.zero;
    return TouchSize(box.size.width, box.size.height);
  }

  bool _isPointerAllowed(PointerDownEvent event) {
    if (!widget.platform.isMobile) return false;
    if (!_isTouchLikePointer(event.kind)) return false;
    if (widget.isSyntheticPointer(event.pointer)) return false;
    if (widget.hitsChrome(event.position, event.viewId)) return false;
    final TouchSize size = _surfaceSize();
    if (!size.isValid) return false;
    final TouchPoint local = _localOf(event.position);
    final double nx = (local.x / size.width).clamp(0.0, 1.0);
    final double ny = (local.y / size.height).clamp(0.0, 1.0);
    final MediaQueryData mq = MediaQuery.of(context);
    final EdgeInsets sys = mq.systemGestureInsets;
    return _engine.hasArenaCandidateAt(
      nx: nx,
      ny: ny,
      globalPos: TouchPoint(event.position.dx, event.position.dy),
      viewportSize: TouchSize(mq.size.width, mq.size.height),
      systemGestureInsets: ReaderTouchEdgeInsets(
        left: sys.left,
        top: sys.top,
        right: sys.right,
        bottom: sys.bottom,
      ),
    );
  }

  void _onPointerDown(PointerDownEvent event) {
    final TouchSize size = _surfaceSize();
    if (!size.isValid) return;
    final TouchPoint local = _localOf(event.position);
    final MediaQueryData mq = MediaQuery.of(context);
    final EdgeInsets sys = mq.systemGestureInsets;
    _engine.handlePointerDown(
      pointer: event.pointer,
      localPos: local,
      globalPos: TouchPoint(event.position.dx, event.position.dy),
      surfaceSize: size,
      viewportSize: TouchSize(mq.size.width, mq.size.height),
      systemGestureInsets: ReaderTouchEdgeInsets(
        left: sys.left,
        top: sys.top,
        right: sys.right,
        bottom: sys.bottom,
      ),
      timestamp: event.timeStamp,
      normalizedX: (local.x / size.width).clamp(0.0, 1.0),
      normalizedY: (local.y / size.height).clamp(0.0, 1.0),
    );
  }

  void _onPointerMove(PointerMoveEvent event) {
    _engine.handlePointerMove(
      pointer: event.pointer,
      localPos: _localOf(event.position),
      globalPos: TouchPoint(event.position.dx, event.position.dy),
      surfaceSize: _surfaceSize(),
      timestamp: event.timeStamp,
    );
  }

  void _onPointerUp(PointerUpEvent event) {
    _engine.handlePointerUp(
      pointer: event.pointer,
      localPos: _localOf(event.position),
      globalPos: TouchPoint(event.position.dx, event.position.dy),
      surfaceSize: _surfaceSize(),
      timestamp: event.timeStamp,
    );
  }

  void _onPointerCancel(PointerCancelEvent event) {
    _engine.handlePointerCancel(pointer: event.pointer);
  }

  // ── ReaderTouchEngineHost ─────────────────────────────────────────────────

  @override
  ReaderTouchGestureConfig get config => widget.configListenable.value;

  @override
  TouchOrientation get orientation {
    if (widget.orientationResolver != null) {
      return widget.orientationResolver!(context);
    }
    final Size screen = MediaQuery.sizeOf(context);
    return screen.height > screen.width
        ? TouchOrientation.portrait
        : TouchOrientation.landscape;
  }

  @override
  TouchPlatform get platform => widget.platform;

  @override
  ReaderTouchModeContext get mode => widget.modeResolver();

  @override
  bool get suspended => widget.isSuspended();

  @override
  void onDiscreteAction(
    ReaderTouchGesture gesture, {
    required TouchPoint localPos,
    required TouchPoint globalPos,
    required TouchSize surfaceSize,
  }) => widget.onDiscreteAction(
    gesture,
    localPos: localPos,
    globalPos: globalPos,
    surfaceSize: surfaceSize,
  );

  @override
  void onHoldStart(
    ReaderTouchGesture gesture, {
    required TouchPoint localPos,
    required TouchPoint globalPos,
    required TouchSize surfaceSize,
  }) => widget.onHoldStart(
    gesture,
    localPos: localPos,
    globalPos: globalPos,
    surfaceSize: surfaceSize,
  );

  @override
  void onHoldMove(
    ReaderTouchGesture gesture, {
    required double dxFromAnchor,
    required double dyFromAnchor,
    required TouchPoint localPos,
    required TouchPoint globalPos,
  }) => widget.onHoldMove(
    gesture,
    dxFromAnchor: dxFromAnchor,
    dyFromAnchor: dyFromAnchor,
    localPos: localPos,
    globalPos: globalPos,
  );

  @override
  void onHoldEnd(ReaderTouchGesture gesture, {required bool cancelled}) =>
      widget.onHoldEnd(gesture, cancelled: cancelled);

  @override
  TouchContinuousSession<ReaderTouchAction>? createContinuousSession(
    TouchContinuousStart<ReaderTouchAction> start,
  ) => widget.createContinuousSession(start);

  @override
  void onHapticFeedback() {
    if (_disposing || !mounted) return;
    widget.onHapticFeedback();
  }

  @override
  void onArenaDecision(int pointer, ReaderTouchArenaDecision decision) {
    _recognizer?.emitDecision(pointer, decision);
  }

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: <Type, GestureRecognizerFactory>{
        _SelectiveReaderPageGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<
              _SelectiveReaderPageGestureRecognizer
            >(
              () => _SelectiveReaderPageGestureRecognizer(
                debugOwner: this,
                allowPointer: _isPointerAllowed,
                onDown: _onPointerDown,
                onMove: _onPointerMove,
                onUp: _onPointerUp,
                onCancel: _onPointerCancel,
              ),
              (_SelectiveReaderPageGestureRecognizer instance) {
                _recognizer = instance;
                instance
                  ..allowPointer = _isPointerAllowed
                  ..onDown = _onPointerDown
                  ..onMove = _onPointerMove
                  ..onUp = _onPointerUp
                  ..onCancel = _onPointerCancel;
              },
            ),
      },
      child: widget.child,
    );
  }
}

class _SelectiveReaderPageGestureRecognizer
    extends OneSequenceGestureRecognizer {
  _SelectiveReaderPageGestureRecognizer({
    super.debugOwner,
    required this.allowPointer,
    required this.onDown,
    required this.onMove,
    required this.onUp,
    required this.onCancel,
  });

  bool Function(PointerDownEvent event) allowPointer;
  void Function(PointerDownEvent event) onDown;
  void Function(PointerMoveEvent event) onMove;
  void Function(PointerUpEvent event) onUp;
  void Function(PointerCancelEvent event) onCancel;

  final Set<int> _resolvedPointers = <int>{};

  void emitDecision(int pointer, ReaderTouchArenaDecision decision) {
    if (!_resolvedPointers.add(pointer)) return;
    resolvePointer(
      pointer,
      decision == ReaderTouchArenaDecision.accept
          ? GestureDisposition.accepted
          : GestureDisposition.rejected,
    );
  }

  @override
  bool isPointerAllowed(PointerDownEvent event) => allowPointer(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _resolvedPointers.remove(event.pointer);
    startTrackingPointer(event.pointer, event.transform);
    onDown(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) {
      onMove(event);
    } else if (event is PointerUpEvent) {
      onUp(event);
      stopTrackingPointer(event.pointer);
      _resolvedPointers.remove(event.pointer);
    } else if (event is PointerCancelEvent) {
      onCancel(event);
      stopTrackingPointer(event.pointer);
      _resolvedPointers.remove(event.pointer);
    }
  }

  @override
  void acceptGesture(int pointer) {
    _resolvedPointers.add(pointer);
  }

  @override
  void rejectGesture(int pointer) {
    _resolvedPointers.add(pointer);
    stopTrackingPointer(pointer);
    _resolvedPointers.remove(pointer);
    onCancel(PointerCancelEvent(pointer: pointer));
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'selective_reader_page_touch';
}

/// Invisible bottom thumb trackpad strip positioned above Android's system
/// gesture bar. Collapses to `SizedBox.shrink()` on desktop, when suspended,
/// or when no executable trackpad gestures exist (e.g., silent books under the
/// default preset).
class ReaderBottomTrackpadStrip extends StatefulWidget {
  const ReaderBottomTrackpadStrip({
    super.key,
    required this.enabled,
    required this.configListenable,
    required this.platform,
    required this.modeResolver,
    required this.isSuspended,
    required this.isSyntheticPointer,
    required this.hitsChrome,
    required this.onDiscreteAction,
    required this.onHoldStart,
    required this.onHoldMove,
    required this.onHoldEnd,
    required this.createContinuousSession,
    required this.onHapticFeedback,
    this.orientationResolver,
    this.cancelSignal,
    this.timerScheduler,
  });

  final bool enabled;
  final ValueListenable<ReaderTouchGestureConfig> configListenable;
  final TouchPlatform platform;
  final ReaderTouchModeContext Function() modeResolver;
  final bool Function() isSuspended;
  final bool Function(int pointerId) isSyntheticPointer;
  final bool Function(Offset globalPosition, int viewId) hitsChrome;
  final Listenable? cancelSignal;
  final TouchOrientation Function(BuildContext context)? orientationResolver;
  final ReaderTouchTimerScheduler? timerScheduler;

  final void Function(
    ReaderTouchGesture gesture, {
    required TouchPoint localPos,
    required TouchPoint globalPos,
    required TouchSize surfaceSize,
  })
  onDiscreteAction;

  final void Function(
    ReaderTouchGesture gesture, {
    required TouchPoint localPos,
    required TouchPoint globalPos,
    required TouchSize surfaceSize,
  })
  onHoldStart;

  final void Function(
    ReaderTouchGesture gesture, {
    required double dxFromAnchor,
    required double dyFromAnchor,
    required TouchPoint localPos,
    required TouchPoint globalPos,
  })
  onHoldMove;

  final void Function(ReaderTouchGesture gesture, {required bool cancelled})
  onHoldEnd;

  final TouchContinuousSession<ReaderTouchAction>? Function(
    TouchContinuousStart<ReaderTouchAction> start,
  )
  createContinuousSession;

  final VoidCallback onHapticFeedback;

  @override
  State<ReaderBottomTrackpadStrip> createState() =>
      _ReaderBottomTrackpadStripState();
}

class _ReaderBottomTrackpadStripState extends State<ReaderBottomTrackpadStrip>
    implements ReaderTouchEngineHost {
  late final ReaderTouchGestureEngine _engine;
  bool _disposing = false;

  @override
  void initState() {
    super.initState();
    _engine = ReaderTouchGestureEngine(
      host: this,
      surfaceKind: ReaderTouchSurfaceKind.trackpad,
      scheduleTimer: widget.timerScheduler ?? _widgetScheduleTimer,
    );
    widget.cancelSignal?.addListener(_onCancelSignal);
  }

  @override
  void didUpdateWidget(ReaderBottomTrackpadStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.cancelSignal, widget.cancelSignal)) {
      oldWidget.cancelSignal?.removeListener(_onCancelSignal);
      widget.cancelSignal?.addListener(_onCancelSignal);
    }
    if (oldWidget.enabled && !widget.enabled) {
      _engine.cancelActiveSession();
    }
  }

  void _onCancelSignal() => _engine.cancelActiveSession();

  @override
  void dispose() {
    _disposing = true;
    widget.cancelSignal?.removeListener(_onCancelSignal);
    _engine.dispose();
    super.dispose();
  }

  TouchOrientation _resolveOrientation(BuildContext context) {
    if (widget.orientationResolver != null) {
      return widget.orientationResolver!(context);
    }
    final Size screen = MediaQuery.sizeOf(context);
    return screen.height > screen.width
        ? TouchOrientation.portrait
        : TouchOrientation.landscape;
  }

  TouchSize _stripSize(double fallbackHeight) {
    final RenderObject? box = context.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      return TouchSize(box.size.width, box.size.height);
    }
    return TouchSize(MediaQuery.sizeOf(context).width, fallbackHeight);
  }

  void _handlePointerDown(
    PointerDownEvent event, {
    required double stripTop,
    required double stripHeight,
  }) {
    if (!_isTouchLikePointer(event.kind)) return;
    if (widget.isSyntheticPointer(event.pointer)) return;
    final bool hitsChrome = widget.hitsChrome(event.position, event.viewId);
    if (hitsChrome) return;
    final MediaQueryData mq = MediaQuery.of(context);
    final EdgeInsets sys = mq.systemGestureInsets;
    final double nx = mq.size.width > 0
        ? (event.position.dx / mq.size.width).clamp(0.0, 1.0)
        : 0.5;
    final double localFracY = stripHeight > 0
        ? (event.localPosition.dy / stripHeight).clamp(0.0, 1.0)
        : 0.5;
    final double ny = (stripTop + localFracY * (1.0 - stripTop)).clamp(
      stripTop,
      1.0,
    );
    _engine.handlePointerDown(
      pointer: event.pointer,
      localPos: TouchPoint(event.localPosition.dx, event.localPosition.dy),
      globalPos: TouchPoint(event.position.dx, event.position.dy),
      surfaceSize: _stripSize(stripHeight),
      viewportSize: TouchSize(mq.size.width, mq.size.height),
      systemGestureInsets: ReaderTouchEdgeInsets(
        left: sys.left,
        top: sys.top,
        right: sys.right,
        bottom: sys.bottom,
      ),
      timestamp: event.timeStamp,
      normalizedX: nx,
      normalizedY: ny,
    );
  }

  void _handlePointerMove(
    PointerMoveEvent event, {
    required double stripHeight,
  }) {
    if (!_isTouchLikePointer(event.kind)) return;
    if (widget.isSyntheticPointer(event.pointer)) return;
    _engine.handlePointerMove(
      pointer: event.pointer,
      localPos: TouchPoint(event.localPosition.dx, event.localPosition.dy),
      globalPos: TouchPoint(event.position.dx, event.position.dy),
      surfaceSize: _stripSize(stripHeight),
      timestamp: event.timeStamp,
    );
  }

  void _handlePointerUp(PointerUpEvent event, {required double stripHeight}) {
    if (!_isTouchLikePointer(event.kind)) return;
    if (widget.isSyntheticPointer(event.pointer)) return;
    _engine.handlePointerUp(
      pointer: event.pointer,
      localPos: TouchPoint(event.localPosition.dx, event.localPosition.dy),
      globalPos: TouchPoint(event.position.dx, event.position.dy),
      surfaceSize: _stripSize(stripHeight),
      timestamp: event.timeStamp,
    );
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (!_isTouchLikePointer(event.kind)) return;
    _engine.handlePointerCancel(pointer: event.pointer);
  }

  // ── ReaderTouchEngineHost ─────────────────────────────────────────────────

  @override
  ReaderTouchGestureConfig get config => widget.configListenable.value;

  @override
  TouchOrientation get orientation => _resolveOrientation(context);

  @override
  TouchPlatform get platform => widget.platform;

  @override
  ReaderTouchModeContext get mode => widget.modeResolver();

  @override
  bool get suspended => !widget.enabled || widget.isSuspended();

  @override
  void onDiscreteAction(
    ReaderTouchGesture gesture, {
    required TouchPoint localPos,
    required TouchPoint globalPos,
    required TouchSize surfaceSize,
  }) => widget.onDiscreteAction(
    gesture,
    localPos: localPos,
    globalPos: globalPos,
    surfaceSize: surfaceSize,
  );

  @override
  void onHoldStart(
    ReaderTouchGesture gesture, {
    required TouchPoint localPos,
    required TouchPoint globalPos,
    required TouchSize surfaceSize,
  }) => widget.onHoldStart(
    gesture,
    localPos: localPos,
    globalPos: globalPos,
    surfaceSize: surfaceSize,
  );

  @override
  void onHoldMove(
    ReaderTouchGesture gesture, {
    required double dxFromAnchor,
    required double dyFromAnchor,
    required TouchPoint localPos,
    required TouchPoint globalPos,
  }) => widget.onHoldMove(
    gesture,
    dxFromAnchor: dxFromAnchor,
    dyFromAnchor: dyFromAnchor,
    localPos: localPos,
    globalPos: globalPos,
  );

  @override
  void onHoldEnd(ReaderTouchGesture gesture, {required bool cancelled}) =>
      widget.onHoldEnd(gesture, cancelled: cancelled);

  @override
  TouchContinuousSession<ReaderTouchAction>? createContinuousSession(
    TouchContinuousStart<ReaderTouchAction> start,
  ) => widget.createContinuousSession(start);

  @override
  void onHapticFeedback() {
    if (_disposing || !mounted) return;
    widget.onHapticFeedback();
  }

  @override
  void onArenaDecision(int pointer, ReaderTouchArenaDecision decision) {}

  @override
  Widget build(BuildContext context) {
    if (!widget.platform.isMobile || !widget.enabled) {
      return const SizedBox.shrink();
    }
    return ValueListenableBuilder<ReaderTouchGestureConfig>(
      valueListenable: widget.configListenable,
      builder: (BuildContext context, ReaderTouchGestureConfig config, _) {
        final TouchOrientation orient = _resolveOrientation(context);
        final ReaderTouchModeContext mode = widget.modeResolver();
        if (!hasExecutableReaderTrackpadGestures(
          config: config,
          orientation: orient,
          mode: mode,
        )) {
          return const SizedBox.shrink();
        }
        final MediaQueryData mq = MediaQuery.of(context);
        final double stripTop = readerTrackpadTopNormalized(orient);
        final double bottomSafe = math.max(
          mq.systemGestureInsets.bottom,
          mq.viewPadding.bottom,
        );
        final double stripHeight = (mq.size.height * (1.0 - stripTop)).clamp(
          48.0,
          72.0,
        );
        return Positioned(
          left: 0,
          right: 0,
          bottom: bottomSafe,
          height: stripHeight,
          child: RepaintBoundary(
            child: Listener(
              key: const ValueKey<String>('reader_bottom_trackpad_strip'),
              behavior: HitTestBehavior.opaque,
              onPointerDown: (PointerDownEvent event) => _handlePointerDown(
                event,
                stripTop: stripTop,
                stripHeight: stripHeight,
              ),
              onPointerMove: (PointerMoveEvent event) =>
                  _handlePointerMove(event, stripHeight: stripHeight),
              onPointerUp: (PointerUpEvent event) =>
                  _handlePointerUp(event, stripHeight: stripHeight),
              onPointerCancel: _handlePointerCancel,
              child: const SizedBox.expand(),
            ),
          ),
        );
      },
    );
  }
}

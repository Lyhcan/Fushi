import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fushi/src/reader/touch_gestures/reader_touch_gestures.dart';
import 'package:fushi/src/utils/components/fushi_motion_tokens.dart';
import 'package:fushi/src/utils/fushi_icons.dart';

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

Color _resolveTrackpadMarkerColor(
  ReaderTrackpadSettings ts,
  Color fallbackColor,
) {
  final String? hex = ts.markerColorHex;
  if (hex != null && hex.length == 7 && hex.startsWith('#')) {
    final int? rgb = int.tryParse(hex.substring(1), radix: 16);
    if (rgb != null) return Color(0xFF000000 | rgb);
  }
  return fallbackColor;
}

IconData trackpadIconForAction(
  ReaderTouchAction action, {
  required bool isPlaying,
}) => switch (action) {
  ReaderTouchAction.togglePlayPause =>
    isPlaying ? FushiIcons.pause : FushiIcons.play,
  ReaderTouchAction.previousSentence => FushiIcons.skipPrevious,
  ReaderTouchAction.nextSentence => FushiIcons.skipNext,
  ReaderTouchAction.replaySentence => FushiIcons.replay,
  ReaderTouchAction.rewindAudio => FushiIcons.fastRewind,
  ReaderTouchAction.forwardAudio => FushiIcons.fastForward,
  ReaderTouchAction.previousPage => FushiIcons.chevronLeft,
  ReaderTouchAction.nextPage => FushiIcons.chevronRight,
  ReaderTouchAction.previousChapter => FushiIcons.skipPrevious,
  ReaderTouchAction.nextChapter => FushiIcons.skipNext,
  ReaderTouchAction.temporarySpeed => FushiIcons.speed,
  ReaderTouchAction.audiobookScrubSeek => FushiIcons.swap,
  ReaderTouchAction.toggleControls => FushiIcons.menu,
  ReaderTouchAction.addBookmark => FushiIcons.bookmark,
  _ => FushiIcons.touch,
};

/// Resolved visual placement for a single trackpad ghost marker.
@visibleForTesting
@immutable
class TrackpadMarkerPlacement {
  const TrackpadMarkerPlacement({
    required this.zone,
    required this.center,
    required this.bounds,
  });

  final ReaderTrackpadMarkerZone zone;
  final Offset center;
  final Rect bounds;
}

/// Computes symmetric, non-overlapping marker placements inside the trackpad
/// strip using [computeReaderTrackpadStripGeometry], guaranteeing zero
/// collision with the footer pill in both `Reserved space` (Portrait top lane,
/// Landscape left-redistributed lane) and `Overlay`, even at `44 dp` height.
@visibleForTesting
List<TrackpadMarkerPlacement> computeTrackpadMarkerPlacements({
  required Size stripSize,
  required List<ReaderTrackpadMarkerZone> zones,
  required bool isPortrait,
  required bool isReservedSpace,
  required Rect? footerExclusionRect,
  double markerExtent = 16.0,
  double viewPaddingLeft = 0.0,
  double viewPaddingRight = 0.0,
}) {
  if (stripSize.width <= 0 || stripSize.height <= 0 || zones.isEmpty) {
    return const <TrackpadMarkerPlacement>[];
  }
  final double pillWidth = footerExclusionRect?.width ?? 0.0;
  final ReaderTrackpadStripGeometry geom = computeReaderTrackpadStripGeometry(
    stripWidth: stripSize.width,
    stripHeight: stripSize.height,
    viewPaddingLeft: viewPaddingLeft,
    viewPaddingRight: viewPaddingRight,
    isPortrait: isPortrait,
    isReservedSpace: isReservedSpace,
    hasPill: footerExclusionRect != null && pillWidth > 0,
    pillWidth: pillWidth,
  );
  final double extent = math.min(
    markerExtent,
    math.max(8.0, geom.markerLaneHeight - 2.0),
  );
  final double centerY = geom.markerLaneCenterY;
  final List<TrackpadMarkerPlacement> out = <TrackpadMarkerPlacement>[];
  for (final ReaderTrackpadMarkerZone zone in zones) {
    final double zLeft = geom.normalizedXToPhysical(zone.leftNormalized);
    final double zRight = geom.normalizedXToPhysical(zone.rightNormalized);
    final double cx = (zLeft + zRight) * 0.5;
    final Rect bounds = Rect.fromCenter(
      center: Offset(cx, centerY),
      width: extent,
      height: extent,
    );
    out.add(
      TrackpadMarkerPlacement(
        zone: zone,
        center: Offset(cx, centerY),
        bounds: bounds,
      ),
    );
  }
  return out;
}

/// Selective `OneSequenceGestureRecognizer` host wrapping the Reader WebView
/// body without painting any layer over it (`macOS BUG-1692` safe).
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
    this.onHapticEvent,
    this.coordinateMapper,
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
  final ReaderTrackpadCoordinateMapper? coordinateMapper;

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
  final void Function(ReaderTouchHapticEvent event)? onHapticEvent;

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

  double _mapLocalY(double localY, double height) {
    final ReaderTrackpadCoordinateMapper? mapper = widget.coordinateMapper;
    if (mapper != null && mapper.stripHeightDp > 0.0) {
      return mapper.pageLocalYToNormalized(localY, height);
    }
    return height > 0 ? (localY / height).clamp(0.0, 1.0) : 0.0;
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
    final double ny = _mapLocalY(local.y, size.height);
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
      normalizedY: _mapLocalY(local.y, size.height),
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
  void onHapticFeedback(ReaderTouchHapticEvent event) {
    if (_disposing || !mounted) return;
    if (widget.onHapticEvent != null) {
      widget.onHapticEvent!(event);
    } else {
      widget.onHapticFeedback();
    }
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

/// Bottom thumb trackpad strip supporting both `Reserved space` (single strip
/// shared with [hostedFooter] strictly below the WebView) and `Overlay`, with
/// optional anti-collision ghost markers, subtle tap pulse, and typed haptics.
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
    this.onHapticEvent,
    this.stableBottomInset,
    this.paperBackgroundColor,
    this.defaultMarkerColor,
    this.hostedFooter,
    this.overlayFooterVisible = false,
    this.overlayFooterEstimatedWidth = 136.0,
    this.revealMarkerSignal,
    this.isAudiobookPlaying = false,
    this.previewVisible = false,
    this.suppressVisuals = false,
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
  final double? stableBottomInset;
  final Color? paperBackgroundColor;
  final Color? defaultMarkerColor;
  final Widget? hostedFooter;
  final bool overlayFooterVisible;
  final double overlayFooterEstimatedWidth;
  final Listenable? revealMarkerSignal;
  final bool isAudiobookPlaying;

  /// Keeps the trackpad strip visually rendered (with `On open / bars` markers
  /// held visible while not `Off`) while the `Touch gestures` panel is open.
  final bool previewVisible;

  /// Hides markers, pulse, and hosted footer while keeping `Reserved space`
  /// paper backing intact (zero WebView reflow behind the live Area Editor).
  final bool suppressVisuals;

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
  final void Function(ReaderTouchHapticEvent event)? onHapticEvent;

  @override
  State<ReaderBottomTrackpadStrip> createState() =>
      _ReaderBottomTrackpadStripState();
}

class _ReaderBottomTrackpadStripState extends State<ReaderBottomTrackpadStrip>
    with TickerProviderStateMixin
    implements ReaderTouchEngineHost {
  static const Duration _kMarkerHoldDuration = Duration(milliseconds: 1800);

  late final ReaderTouchGestureEngine _engine;
  late final AnimationController _markerFadeController;
  late final AnimationController _pulseController;
  final ValueNotifier<int> _pillWidthRepaintTick = ValueNotifier<int>(0);
  double _latestMeasuredPillWidth = 0.0;
  final GlobalKey _stripKey = GlobalKey();
  Timer? _markerHoldTimer;
  Offset? _pulseCenter;
  bool _disposing = false;
  ReaderTrackpadMarkerVisibility? _lastMarkerVisibility;

  @override
  void initState() {
    super.initState();
    _engine = ReaderTouchGestureEngine(
      host: this,
      surfaceKind: ReaderTouchSurfaceKind.trackpad,
      scheduleTimer: widget.timerScheduler ?? _widgetScheduleTimer,
    );
    _markerFadeController = AnimationController(
      vsync: this,
      value: 0.0,
      duration: const Duration(milliseconds: 260),
    );
    _pulseController = AnimationController(
      vsync: this,
      value: 1.0,
      duration: const Duration(milliseconds: 220),
    );
    widget.cancelSignal?.addListener(_onCancelSignal);
    widget.revealMarkerSignal?.addListener(_onRevealMarkers);
    widget.configListenable.addListener(_onConfigChanged);
    _lastMarkerVisibility = config.trackpadSettings.markerVisibility;
    if (_lastMarkerVisibility == ReaderTrackpadMarkerVisibility.onOpenAndBars &&
        widget.enabled) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) _triggerMarkerReveal();
      });
    }
  }

  @override
  void didUpdateWidget(ReaderBottomTrackpadStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.cancelSignal, widget.cancelSignal)) {
      oldWidget.cancelSignal?.removeListener(_onCancelSignal);
      widget.cancelSignal?.addListener(_onCancelSignal);
    }
    if (!identical(oldWidget.revealMarkerSignal, widget.revealMarkerSignal)) {
      oldWidget.revealMarkerSignal?.removeListener(_onRevealMarkers);
      widget.revealMarkerSignal?.addListener(_onRevealMarkers);
    }
    if (!identical(oldWidget.configListenable, widget.configListenable)) {
      oldWidget.configListenable.removeListener(_onConfigChanged);
      widget.configListenable.addListener(_onConfigChanged);
      _onConfigChanged();
    }
    if (oldWidget.enabled && !widget.enabled) {
      _engine.cancelActiveSession();
    } else if (!oldWidget.enabled && widget.enabled) {
      if (config.trackpadSettings.markerVisibility ==
          ReaderTrackpadMarkerVisibility.onOpenAndBars) {
        _triggerMarkerReveal();
      }
    }
    // Keep _latestMeasuredPillWidth warm across transient bar open/close
    // cycles; _RenderMeasuredWidthReporter overwrites it synchronously in
    // performLayout() whenever hostedFooter is mounted.
  }

  void _onConfigChanged() {
    final ReaderTrackpadMarkerVisibility vis =
        config.trackpadSettings.markerVisibility;
    if (vis == _lastMarkerVisibility) return;
    _lastMarkerVisibility = vis;
    if (vis == ReaderTrackpadMarkerVisibility.onOpenAndBars) {
      _triggerMarkerReveal();
    } else {
      _markerHoldTimer?.cancel();
      _markerHoldTimer = null;
      _markerFadeController.stop();
    }
  }

  void _onCancelSignal() => _engine.cancelActiveSession();

  void _onRevealMarkers() {
    if (!mounted) return;
    if (config.trackpadSettings.markerVisibility ==
        ReaderTrackpadMarkerVisibility.onOpenAndBars) {
      _triggerMarkerReveal();
    }
  }

  void _triggerMarkerReveal() {
    if (_disposing || !mounted) return;
    _markerHoldTimer?.cancel();
    _markerFadeController.value = 1.0;
    _markerHoldTimer = Timer(_kMarkerHoldDuration, () {
      if (_disposing || !mounted) return;
      final Duration dur = fushiMotionDuration(context, FushiMotion.medium);
      if (dur == Duration.zero) {
        _markerFadeController.value = 0.0;
      } else {
        _markerFadeController.duration = dur;
        unawaited(_markerFadeController.reverse(from: 1.0));
      }
    });
  }

  void _triggerPulseAt(TouchPoint localPos) {
    if (_disposing || !mounted) return;
    if (!config.trackpadSettings.tapPulseEnabled) return;
    final Duration dur = fushiMotionDuration(context, FushiMotion.short);
    if (dur == Duration.zero) return;
    _pulseCenter = Offset(localPos.x, localPos.y);
    _pulseController.duration = dur;
    unawaited(_pulseController.forward(from: 0.0));
  }

  @override
  void dispose() {
    _disposing = true;
    _markerHoldTimer?.cancel();
    widget.cancelSignal?.removeListener(_onCancelSignal);
    widget.revealMarkerSignal?.removeListener(_onRevealMarkers);
    widget.configListenable.removeListener(_onConfigChanged);
    _markerFadeController.dispose();
    _pulseController.dispose();
    _pillWidthRepaintTick.dispose();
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
    final RenderObject? box = _stripKey.currentContext?.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      return TouchSize(box.size.width, box.size.height);
    }
    return TouchSize(MediaQuery.sizeOf(context).width, fallbackHeight);
  }

  void _handlePointerDown(
    PointerDownEvent event, {
    required double stripTop,
    required double stripHeight,
    required ReaderTrackpadStripGeometry Function() geometryResolver,
  }) {
    if (!_isTouchLikePointer(event.kind)) return;
    if (widget.isSyntheticPointer(event.pointer)) return;
    if (widget.hitsChrome(event.position, event.viewId)) return;
    final MediaQueryData mq = MediaQuery.of(context);
    final EdgeInsets sys = mq.systemGestureInsets;
    final ReaderTrackpadStripGeometry geometry = geometryResolver();
    final double nx = geometry.physicalXToNormalized(event.localPosition.dx);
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
  }) {
    _triggerPulseAt(localPos);
    widget.onDiscreteAction(
      gesture,
      localPos: localPos,
      globalPos: globalPos,
      surfaceSize: surfaceSize,
    );
  }

  @override
  void onHoldStart(
    ReaderTouchGesture gesture, {
    required TouchPoint localPos,
    required TouchPoint globalPos,
    required TouchSize surfaceSize,
  }) {
    _triggerPulseAt(localPos);
    widget.onHoldStart(
      gesture,
      localPos: localPos,
      globalPos: globalPos,
      surfaceSize: surfaceSize,
    );
  }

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
  void onHapticFeedback(ReaderTouchHapticEvent event) {
    if (_disposing || !mounted) return;
    if (widget.onHapticEvent != null) {
      widget.onHapticEvent!(event);
    } else {
      widget.onHapticFeedback();
    }
  }

  @override
  void onArenaDecision(int pointer, ReaderTouchArenaDecision decision) {}

  void _updateMeasuredPillWidth(double width) {
    final double safeWidth = width.isFinite && width > 0 ? width : 0.0;
    final double prev = _latestMeasuredPillWidth;
    if ((safeWidth - prev).abs() < 0.5) return;
    _latestMeasuredPillWidth = safeWidth;
    // Frame 1 paints AFTER flushLayout(), so markers already read the exact
    // width synchronously with zero horizontal jump. Schedule a repaint only
    // when an already-visible pill changes width dynamically (e.g. tick).
    if (prev > 0.0 && !_disposing && mounted) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (_disposing || !mounted) return;
        _pillWidthRepaintTick.value++;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.platform.isMobile ||
        (!widget.enabled &&
            !widget.previewVisible &&
            !widget.suppressVisuals)) {
      return const SizedBox.shrink();
    }
    return ValueListenableBuilder<ReaderTouchGestureConfig>(
      valueListenable: widget.configListenable,
      builder: (BuildContext context, ReaderTouchGestureConfig config, _) {
        final TouchOrientation orient = _resolveOrientation(context);
        final ReaderTouchModeContext mode = widget.modeResolver();
        final MediaQueryData mq = MediaQuery.of(context);
        final double bottomSafe =
            widget.stableBottomInset ??
            math.max(mq.systemGestureInsets.bottom, mq.viewPadding.bottom);
        final ReaderTrackpadResolvedLayout layout = resolveReaderTrackpadLayout(
          config: config,
          orientation: orient,
          platform: widget.platform,
          mode: mode,
          stableBottomInset: bottomSafe,
        );
        if (!layout.active) return const SizedBox.shrink();

        final ReaderTrackpadSettings ts = config.trackpadSettings;
        final bool isPortrait = orient == TouchOrientation.portrait;
        final double stripTop = layout.anchorTopNormalized;
        final double stripHeight = layout.stripHeightDp;
        final Color fallbackMarkerColor =
            widget.defaultMarkerColor ??
            Theme.of(context).colorScheme.onSurface;
        final Color markerColor = _resolveTrackpadMarkerColor(
          ts,
          fallbackMarkerColor,
        );
        final List<ReaderTrackpadMarkerZone> zones =
            ts.markerVisibility == ReaderTrackpadMarkerVisibility.off
            ? const <ReaderTrackpadMarkerZone>[]
            : resolveReaderTrackpadMarkerZones(
                config: config,
                orientation: orient,
                mode: mode,
              );
        final Widget? hostedFooter = !widget.suppressVisuals
            ? widget.hostedFooter
            : null;
        final bool hasPill =
            !widget.suppressVisuals &&
            (hostedFooter != null || widget.overlayFooterVisible);
        final EdgeInsets viewPad = mq.viewPadding;
        final ReaderTrackpadStripGeometry pillAnchorGeometry =
            computeReaderTrackpadStripGeometry(
              stripWidth: mq.size.width,
              stripHeight: stripHeight,
              viewPaddingLeft: viewPad.left,
              viewPaddingRight: viewPad.right,
              isPortrait: isPortrait,
              isReservedSpace: layout.isReservedSpace,
              hasPill: hasPill,
              pillWidth: 0.0,
            );
        ReaderTrackpadStripGeometry resolveLiveGeometry([double? width]) {
          final double effectivePillWidth = hasPill
              ? (hostedFooter != null
                    ? (_latestMeasuredPillWidth > 0.0
                          ? _latestMeasuredPillWidth
                          : widget.overlayFooterEstimatedWidth)
                    : widget.overlayFooterEstimatedWidth)
              : 0.0;
          return computeReaderTrackpadStripGeometry(
            stripWidth: width ?? mq.size.width,
            stripHeight: stripHeight,
            viewPaddingLeft: viewPad.left,
            viewPaddingRight: viewPad.right,
            isPortrait: isPortrait,
            isReservedSpace: layout.isReservedSpace,
            hasPill: hasPill,
            pillWidth: effectivePillWidth,
          );
        }

        return Positioned(
          left: 0,
          right: 0,
          bottom: layout.bottomSafeDp,
          height: stripHeight,
          child: RepaintBoundary(
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                // Reserved space gets paper backing; Overlay stays 100% transparent.
                if (layout.isReservedSpace &&
                    widget.paperBackgroundColor != null)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: widget.paperBackgroundColor,
                      border: Border(
                        top: BorderSide(
                          color: fallbackMarkerColor.withValues(alpha: 0.08),
                          width: 0.5,
                        ),
                      ),
                    ),
                  ),
                // Full-strip touch target (covers entire strip height).
                if (!widget.suppressVisuals)
                  Listener(
                    key: _stripKey,
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: (PointerDownEvent event) =>
                        _handlePointerDown(
                          event,
                          stripTop: stripTop,
                          stripHeight: stripHeight,
                          geometryResolver: resolveLiveGeometry,
                        ),
                    onPointerMove: (PointerMoveEvent event) =>
                        _handlePointerMove(event, stripHeight: stripHeight),
                    onPointerUp: (PointerUpEvent event) =>
                        _handlePointerUp(event, stripHeight: stripHeight),
                    onPointerCancel: _handlePointerCancel,
                    child: const SizedBox.expand(
                      key: ValueKey<String>('reader_bottom_trackpad_strip'),
                    ),
                  ),
                // Ghost markers & tap pulse in isolated IgnorePointer + RepaintBoundary.
                // Placed before hostedFooter; flushLayout() measures hostedFooter
                // synchronously before flushPaint() calls ReaderTrackpadVisualsPainter.paint()
                // so Frame 1 already renders markers at the exact final X/Y (zero jump).
                if (!widget.suppressVisuals)
                  IgnorePointer(
                    child: RepaintBoundary(
                      child: AnimatedBuilder(
                        animation: Listenable.merge(<Listenable>[
                          _markerFadeController,
                          _pulseController,
                          _pillWidthRepaintTick,
                        ]),
                        builder: (BuildContext context, Widget? _) {
                          final double fadeFactor = switch (ts
                              .markerVisibility) {
                            ReaderTrackpadMarkerVisibility.off => 0.0,
                            ReaderTrackpadMarkerVisibility.alwaysSubtle => 1.0,
                            ReaderTrackpadMarkerVisibility.onOpenAndBars =>
                              widget.previewVisible
                                  ? 1.0
                                  : _markerFadeController.value,
                          };
                          final double pulseProgress = _pulseController.value;
                          final bool showPulse =
                              ts.tapPulseEnabled &&
                              _pulseCenter != null &&
                              pulseProgress < 1.0;
                          if (fadeFactor <= 0.001 && !showPulse) {
                            return const SizedBox.shrink();
                          }
                          return CustomPaint(
                            key: const ValueKey<String>(
                              'reader_trackpad_markers_canvas',
                            ),
                            painter: ReaderTrackpadVisualsPainter(
                              zones: zones,
                              markerStyle: ts.markerStyle,
                              markerColor: markerColor,
                              markerAlpha: ts.markerOpacity * fadeFactor,
                              geometry: resolveLiveGeometry(),
                              geometryResolver: (Size s) =>
                                  resolveLiveGeometry(s.width),
                              isPlaying: widget.isAudiobookPlaying,
                              pulseCenter: showPulse ? _pulseCenter : null,
                              pulseProgress: pulseProgress,
                              pulseColor: markerColor,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                if (hostedFooter != null)
                  Positioned(
                    top: pillAnchorGeometry.pillTop,
                    right: math.max(
                      0.0,
                      pillAnchorGeometry.stripWidth -
                          pillAnchorGeometry.pillRight,
                    ),
                    height: pillAnchorGeometry.pillHeight,
                    child: _MeasuredWidthReporter(
                      onMeasuredWidth: _updateMeasuredPillWidth,
                      child: hostedFooter,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _MeasuredWidthReporter extends SingleChildRenderObjectWidget {
  const _MeasuredWidthReporter({
    required this.onMeasuredWidth,
    required super.child,
  });

  final ValueChanged<double> onMeasuredWidth;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMeasuredWidthReporter(onMeasuredWidth: onMeasuredWidth);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderMeasuredWidthReporter renderObject,
  ) {
    renderObject.onMeasuredWidth = onMeasuredWidth;
  }
}

class _RenderMeasuredWidthReporter extends RenderProxyBox {
  _RenderMeasuredWidthReporter({required this.onMeasuredWidth});

  ValueChanged<double> onMeasuredWidth;

  @override
  void performLayout() {
    super.performLayout();
    onMeasuredWidth(size.width);
  }
}

/// Shared painter rendering the 4 Reader trackpad ghost marker styles and tap
/// pulse using [ReaderTrackpadStripGeometry]. Reused by both the live reader
/// strip and the embedded mini-preview so appearance stays 1:1 identical.
class ReaderTrackpadVisualsPainter extends CustomPainter {
  const ReaderTrackpadVisualsPainter({
    required this.zones,
    required this.markerStyle,
    required this.markerColor,
    required this.markerAlpha,
    required this.geometry,
    required this.isPlaying,
    this.geometryResolver,
    this.pulseCenter,
    this.pulseProgress = 1.0,
    this.pulseColor,
  });

  final List<ReaderTrackpadMarkerZone> zones;
  final ReaderTrackpadMarkerStyle markerStyle;
  final Color markerColor;
  final double markerAlpha;
  final ReaderTrackpadStripGeometry geometry;
  final ReaderTrackpadStripGeometry Function(Size size)? geometryResolver;
  final bool isPlaying;
  final Offset? pulseCenter;
  final double pulseProgress;
  final Color? pulseColor;

  @override
  void paint(Canvas canvas, Size size) {
    final ReaderTrackpadStripGeometry g = geometryResolver != null
        ? geometryResolver!(size)
        : geometry;
    if (markerAlpha > 0.001 && zones.isNotEmpty) {
      switch (markerStyle) {
        case ReaderTrackpadMarkerStyle.minimalIcons:
          _paintIcons(canvas, g);
        case ReaderTrackpadMarkerStyle.dots:
          _paintDots(canvas, g);
        case ReaderTrackpadMarkerStyle.thinDividers:
          _paintDividers(canvas, g);
        case ReaderTrackpadMarkerStyle.outlines:
          _paintOutlines(canvas, g);
      }
    }

    if (pulseCenter != null && pulseProgress < 1.0) {
      final Rect laneRect = Rect.fromLTRB(
        g.activeLeft,
        g.markerLaneTop,
        g.activeRight,
        g.markerLaneBottom,
      );
      if (laneRect.width > 1.0 && laneRect.height > 1.0) {
        final Offset clampedCenter = Offset(
          pulseCenter!.dx.clamp(laneRect.left, laneRect.right),
          pulseCenter!.dy.clamp(laneRect.top, laneRect.bottom),
        );
        final double eased = Curves.easeOut.transform(pulseProgress);
        final double maxRadius = math.min(
          26.0,
          math.max(14.0, g.markerLaneHeight * 0.85),
        );
        final double radius = 8.0 + eased * (maxRadius - 8.0);
        final double alpha = (1.0 - eased) * 0.28;
        canvas.save();
        canvas.clipRect(laneRect);
        canvas.drawCircle(
          clampedCenter,
          radius,
          Paint()..color = (pulseColor ?? markerColor).withValues(alpha: alpha),
        );
        canvas.restore();
      }
    }
  }

  void _paintIcons(Canvas canvas, ReaderTrackpadStripGeometry g) {
    final double iconSize = math.min(
      16.0,
      math.max(11.0, g.markerLaneHeight - 4.0),
    );
    final double centerY = g.markerLaneCenterY;
    final Color color = markerColor.withValues(alpha: markerAlpha);
    for (final ReaderTrackpadMarkerZone z in zones) {
      final double left = g.normalizedXToPhysical(z.leftNormalized);
      final double right = g.normalizedXToPhysical(z.rightNormalized);
      final double cx = (left + right) * 0.5;
      final IconData icon = trackpadIconForAction(
        z.action,
        isPlaying: isPlaying,
      );
      final TextPainter tp = TextPainter(
        text: TextSpan(
          text: String.fromCharCode(icon.codePoint),
          style: TextStyle(
            fontSize: iconSize,
            fontFamily: icon.fontFamily,
            package: icon.fontPackage,
            color: color,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(cx - tp.width * 0.5, centerY - tp.height * 0.5));
    }
  }

  void _paintDots(Canvas canvas, ReaderTrackpadStripGeometry g) {
    final double centerY = g.markerLaneCenterY;
    final Paint paint = Paint()
      ..color = markerColor.withValues(alpha: markerAlpha);
    for (final ReaderTrackpadMarkerZone z in zones) {
      final double left = g.normalizedXToPhysical(z.leftNormalized);
      final double right = g.normalizedXToPhysical(z.rightNormalized);
      final double cx = (left + right) * 0.5;
      final double width = math.min(14.0, math.max(6.0, (right - left) * 0.25));
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(cx, centerY),
            width: width,
            height: 3.0,
          ),
          const Radius.circular(2),
        ),
        paint,
      );
    }
  }

  void _paintDividers(Canvas canvas, ReaderTrackpadStripGeometry g) {
    final Paint paint = Paint()
      ..color = markerColor.withValues(alpha: markerAlpha)
      ..strokeWidth = 1.0;
    final double vInset = math.min(
      4.0,
      math.max(1.5, g.markerLaneHeight * 0.14),
    );
    final double yTop = g.markerLaneTop + vInset;
    final double yBot = math.max(yTop + 6.0, g.markerLaneBottom - vInset);
    final Set<double> drawn = <double>{};
    for (final ReaderTrackpadMarkerZone z in zones) {
      for (final double edge in <double>[z.leftNormalized, z.rightNormalized]) {
        if (edge <= 0.01 || edge >= 0.99) continue;
        final double x = g.normalizedXToPhysical(edge).roundToDouble();
        if (!drawn.add(x)) continue;
        canvas.drawLine(Offset(x, yTop), Offset(x, yBot), paint);
      }
    }
  }

  void _paintOutlines(Canvas canvas, ReaderTrackpadStripGeometry g) {
    final Paint stroke = Paint()
      ..color = markerColor.withValues(alpha: markerAlpha)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    final double vInset = math.min(
      2.0,
      math.max(0.5, (g.markerLaneHeight - 12.0) * 0.2),
    );
    final double top = g.markerLaneTop + vInset;
    final double bottom = math.max(top + 12.0, g.markerLaneBottom - vInset);
    final double radius = math.min(7.0, math.max(3.0, (bottom - top) * 0.35));
    for (final ReaderTrackpadMarkerZone z in zones) {
      final double left = g.normalizedXToPhysical(z.leftNormalized) + 4.0;
      final double right = g.normalizedXToPhysical(z.rightNormalized) - 4.0;
      if (right - left <= 8.0) continue;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(left, top, right, bottom),
          Radius.circular(radius),
        ),
        stroke,
      );
    }
  }

  @override
  bool shouldRepaint(ReaderTrackpadVisualsPainter oldDelegate) =>
      oldDelegate.markerStyle != markerStyle ||
      oldDelegate.markerColor != markerColor ||
      oldDelegate.markerAlpha != markerAlpha ||
      oldDelegate.geometry != geometry ||
      oldDelegate.geometryResolver != geometryResolver ||
      oldDelegate.isPlaying != isPlaying ||
      oldDelegate.pulseCenter != pulseCenter ||
      oldDelegate.pulseProgress != pulseProgress ||
      oldDelegate.pulseColor != pulseColor ||
      oldDelegate.zones != zones;
}

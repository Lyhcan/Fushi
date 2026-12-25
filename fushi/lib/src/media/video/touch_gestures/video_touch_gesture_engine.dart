import 'dart:async';
import 'dart:math' as math;

import 'package:fushi/src/media/video/touch_gestures/video_touch_continuous_session.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_catalog.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_config.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_conflicts.dart';
import 'package:fushi/src/utils/misc/playback_speed.dart'
    show kVideoPlaybackSpeedMax, kVideoPlaybackSpeedMin;
import 'package:meta/meta.dart';

/// Controls visibility commands emitted by [VideoTouchGestureEngine].
enum VideoTouchControlsCommand { toggle, show, hide, keepAlive }

/// Effective immersive-lock policy level seen by the touch gesture engine.
enum VideoTouchImmersiveState {
  /// Unlocked — full gesture catalog and HUD commands allowed.
  unlocked,

  /// `VideoImmersiveMode.full` — all configurable gestures allowed EXCEPT
  /// opening/toggling the controls HUD.
  full,

  /// `shortcutAndLookup`, `lookupOnly`, or `unlockOnly` — 100% of configurable
  /// gestures blocked; clean taps only poke the unlock button / reveal cue.
  restricted,
}

/// Pure-Dart edge inset values (in logical pixels) for system gesture guards.
@immutable
class VideoTouchEdgeInsets {
  const VideoTouchEdgeInsets({
    this.left = 0.0,
    this.top = 0.0,
    this.right = 0.0,
    this.bottom = 0.0,
  });

  static const VideoTouchEdgeInsets zero = VideoTouchEdgeInsets();

  final double left;
  final double top;
  final double right;
  final double bottom;

  /// Enforces at least [minDp] on every edge so drags near screen borders
  /// never fight OS back / status-bar / navigation-bar gestures.
  VideoTouchEdgeInsets withMinimum(double minDp) => VideoTouchEdgeInsets(
    left: math.max(minDp, left),
    top: math.max(minDp, top),
    right: math.max(minDp, right),
    bottom: math.max(minDp, bottom),
  );
}

/// Injectable timer handle so unit tests can drive the state machine
/// deterministically without relying on wall-clock delays.
abstract interface class VideoTouchTimer {
  void cancel();
}

class _DartVideoTouchTimer implements VideoTouchTimer {
  _DartVideoTouchTimer(Duration delay, void Function() callback)
    : _timer = Timer(delay, callback);

  final Timer _timer;

  @override
  void cancel() => _timer.cancel();
}

typedef VideoTouchTimerScheduler =
    VideoTouchTimer Function(Duration delay, void Function() callback);

VideoTouchTimer _defaultScheduleTimer(
  Duration delay,
  void Function() callback,
) => _DartVideoTouchTimer(delay, callback);

/// Host callbacks invoked by [VideoTouchGestureEngine].
abstract interface class VideoTouchEngineHost {
  VideoTouchGestureConfig get config;
  VideoTouchOrientation get orientation;
  VideoTouchPlatform get platform;
  bool get controlsVisible;
  bool get suspended;
  VideoTouchImmersiveState get immersiveState;
  int get subtitleRevealTapSeq;

  void onDiscreteAction(
    VideoTouchGesture gesture, {
    required VideoTouchPoint localPos,
    required VideoTouchPoint globalPos,
    required VideoTouchSize surfaceSize,
  });

  void onControlsCommand(VideoTouchControlsCommand command);

  void onImmersiveLockedTap({required VideoTouchPoint globalPos});

  void onSyntheticEmptyAreaTap({required VideoTouchPoint globalPos});

  void onHoldStart(
    VideoTouchGesture gesture, {
    required VideoTouchPoint localPos,
    required VideoTouchPoint globalPos,
    required VideoTouchSize surfaceSize,
  });

  void onHoldMove(
    VideoTouchGesture gesture, {
    required double dxFromAnchor,
    required double dyFromAnchor,
    required VideoTouchPoint localPos,
    required VideoTouchPoint globalPos,
  });

  void onHoldEnd(VideoTouchGesture gesture, {required bool cancelled});

  VideoTouchContinuousSession? createContinuousSession(
    VideoTouchContinuousStart start,
  );

  void onHapticFeedback();
}

enum _EnginePhase {
  idle,
  downPending,
  restrictedTapOnly,
  draggingContinuous,
  swipingDiscrete,
  holding,
  longPressed,
  ignored,
}

enum _EffectiveSingleTapKind {
  none,
  hideControls,
  emergencyToggleControls,
  immersiveLockedTap,
  gesture,
}

/// Pure-Dart 120 Hz video touch gesture state machine.
///
/// Key guarantees:
/// - **0 ms single-tap fast path**: fires synchronously on `PointerUp` when no
///   `doubleTap` or `tripleTap` overlaps `(nx, ny)`.
/// - **0 ms double-tap fast path**: fires synchronously on the 2nd `PointerUp`
///   when no `tripleTap` overlaps `(nx, ny)`.
/// - **Single active pointer**: ignores any 2nd finger / palm while a gesture
///   is active so ongoing drags and `Hold & Release` sessions never drop.
/// - **System-edge guard**: blocks drags/swipes starting inside system gesture
///   insets (minimum 16 dp) while keeping taps free everywhere.
/// - **2-axis + velocity continuous contract**: feeds both single-axis drags
///   (seek, volume, brightness, speed) and Phase G4 Swipe-to-Lookup.
class VideoTouchGestureEngine {
  VideoTouchGestureEngine({
    required this.host,
    VideoTouchTimerScheduler scheduleTimer = _defaultScheduleTimer,
  }) : _scheduleTimer = scheduleTimer;

  static const double kMinSystemEdgeGuardDp = 16.0;
  static const double kTapSlopDp = 18.0;
  static const double kGlyphDragSlopDp = kTapSlopDp + 2.0;
  static const double kMultiTapSlopDp = 48.0;
  static const double kHoldDragSpeedPerPixel = 1.0 / 200.0;
  static const double _kVelocitySmoothing = 0.35;

  final VideoTouchEngineHost host;
  final VideoTouchTimerScheduler _scheduleTimer;

  /// Maps horizontal displacement while holding to a temporary playback speed
  /// clamped to `[0.25, 4.0]` (same `1 / 200` rate per dp as legacy).
  static double modulatedHoldSpeedFor(double baseSpeed, double dx) {
    final double target = (baseSpeed + dx * kHoldDragSpeedPerPixel).clamp(
      kVideoPlaybackSpeedMin,
      kVideoPlaybackSpeedMax,
    );
    if (target <= 0.275) return kVideoPlaybackSpeedMin;
    return (target * 10.0).roundToDouble() / 10.0;
  }

  _EnginePhase _phase = _EnginePhase.idle;
  int? _activePointerId;
  int? _syntheticPointerId;
  VideoTouchPoint _syntheticDownGlobal = VideoTouchPoint.zero;
  bool _syntheticMoved = false;

  // Current pointer down snapshot.
  VideoTouchPoint _downLocal = VideoTouchPoint.zero;
  VideoTouchPoint _downGlobal = VideoTouchPoint.zero;
  VideoTouchSize _surfaceSize = VideoTouchSize.zero;
  double _downNx = 0.0;
  double _downNy = 0.0;
  bool _startedInSystemEdge = false;
  bool _downStartedOnSubtitleGlyph = false;
  int _downRevealTapSeq = 0;
  bool _downControlsVisible = false;
  VideoTouchImmersiveState _downImmersiveState =
      VideoTouchImmersiveState.unlocked;

  // Hold & Long-press state.
  VideoTouchTimer? _holdTimer;
  VideoTouchGesture? _holdCandidate;
  VideoTouchGesture? _activeHoldGesture;
  VideoTouchPoint _holdAnchorLocal = VideoTouchPoint.zero;

  // Continuous drag / discrete swipe state.
  VideoTouchAxis _activeDragAxis = VideoTouchAxis.none;
  VideoTouchPoint _dragAnchorLocal = VideoTouchPoint.zero;
  VideoTouchPoint _lastLocal = VideoTouchPoint.zero;
  VideoTouchPoint _lastGlobal = VideoTouchPoint.zero;
  Duration _lastMoveTime = Duration.zero;
  double _velocityPrimary = 0.0;
  double _velocityPerpendicular = 0.0;
  VideoTouchContinuousSession? _activeContinuousSession;

  // Multi-tap state.
  VideoTouchTimer? _multiTapTimer;
  int _pendingTapCount = 0;
  VideoTouchPoint _pendingTapLocalPos = VideoTouchPoint.zero;
  VideoTouchPoint _pendingTapGlobalPos = VideoTouchPoint.zero;
  VideoTouchSize _pendingTapSurfaceSize = VideoTouchSize.zero;
  double _pendingTapNx = 0.0;
  double _pendingTapNy = 0.0;
  bool _pendingTapControlsVisible = false;
  VideoTouchImmersiveState _pendingTapImmersiveState =
      VideoTouchImmersiveState.unlocked;
  _EffectiveSingleTapKind _pendingSingleKind = _EffectiveSingleTapKind.none;
  VideoTouchGesture? _pendingSingleRule;
  VideoTouchGesture? _pendingDoubleRule;
  VideoTouchGesture? _pendingTripleRule;

  bool get hasActiveSession =>
      _phase == _EnginePhase.holding ||
      _phase == _EnginePhase.draggingContinuous;

  bool get hasPendingMultiTap => _multiTapTimer != null;

  void handlePointerDown({
    required int pointer,
    required VideoTouchPoint localPos,
    required VideoTouchPoint globalPos,
    required VideoTouchSize surfaceSize,
    required VideoTouchSize viewportSize,
    required VideoTouchEdgeInsets systemGestureInsets,
    required Duration timestamp,
    required bool isSyntheticPointer,
    required bool hitsChrome,
    bool startedOnSubtitleGlyph = false,
  }) {
    // 1. Virtual cursor (GameSir X5) synthetic pointer handling.
    if (isSyntheticPointer) {
      if (hitsChrome) return;
      if (_activePointerId != null || _syntheticPointerId != null) return;
      if (host.suspended) return;
      _syntheticPointerId = pointer;
      _syntheticDownGlobal = globalPos;
      _syntheticMoved = false;
      return;
    }

    // 2. Real touch / stylus hitting controls chrome.
    if (hitsChrome) {
      if (host.controlsVisible &&
          !host.suspended &&
          host.immersiveState == VideoTouchImmersiveState.unlocked) {
        host.onControlsCommand(VideoTouchControlsCommand.keepAlive);
      }
      return;
    }

    // 3. Palm / 2nd finger rejection while a pointer is already owned.
    if (_activePointerId != null) return;
    if (host.suspended || !surfaceSize.isValid) return;

    _activePointerId = pointer;
    _downLocal = localPos;
    _downGlobal = globalPos;
    _lastLocal = localPos;
    _lastGlobal = globalPos;
    _surfaceSize = surfaceSize;
    _lastMoveTime = timestamp;
    _downNx = (localPos.x / surfaceSize.width).clamp(0.0, 1.0);
    _downNy = (localPos.y / surfaceSize.height).clamp(0.0, 1.0);
    _downRevealTapSeq = host.subtitleRevealTapSeq;
    _downControlsVisible = host.controlsVisible;
    _downImmersiveState = host.immersiveState;
    _downStartedOnSubtitleGlyph = startedOnSubtitleGlyph;
    _startedInSystemEdge = _isInSystemEdge(
      globalPos: globalPos,
      viewportSize: viewportSize,
      safeEdges: systemGestureInsets.withMinimum(kMinSystemEdgeGuardDp),
    );

    if (_downImmersiveState == VideoTouchImmersiveState.restricted) {
      _cancelMultiTap();
      _phase = _EnginePhase.restrictedTapOnly;
      return;
    }

    // Blindagem #1: when touching down on a subtitle glyph, do NOT arm hold
    // timers so direct M2 tap lookup (<= 18 dp) stays untouched.
    if (!_downStartedOnSubtitleGlyph) {
      _holdCandidate = _findFirstHoldRule(_downNx, _downNy);
      if (_holdCandidate != null) {
        _cancelHoldTimer();
        final int holdMs = host.config.settings.longPressDurationMs;
        _holdTimer = _scheduleTimer(
          Duration(milliseconds: holdMs),
          _onHoldTimerFired,
        );
      }
    } else {
      _holdCandidate = null;
      _cancelHoldTimer();
    }
    _phase = _EnginePhase.downPending;
  }

  void handlePointerMove({
    required int pointer,
    required VideoTouchPoint localPos,
    required VideoTouchPoint globalPos,
    required VideoTouchSize surfaceSize,
    required Duration timestamp,
  }) {
    if (pointer == _syntheticPointerId) {
      if (_distance(globalPos, _syntheticDownGlobal) > kTapSlopDp) {
        _syntheticMoved = true;
      }
      return;
    }

    if (pointer != _activePointerId) return;

    if (host.suspended) {
      cancelActiveSession();
      return;
    }

    final VideoTouchSize activeSize = surfaceSize.isValid
        ? surfaceSize
        : _surfaceSize;

    switch (_phase) {
      case _EnginePhase.idle:
      case _EnginePhase.longPressed:
      case _EnginePhase.ignored:
        return;

      case _EnginePhase.restrictedTapOnly:
        if (_distance(localPos, _downLocal) > kTapSlopDp) {
          _phase = _EnginePhase.ignored;
        }
        return;

      case _EnginePhase.holding:
        final VideoTouchGesture? hold = _activeHoldGesture;
        if (hold == null) return;
        _lastLocal = localPos;
        _lastGlobal = globalPos;
        host.onHoldMove(
          hold,
          dxFromAnchor: localPos.x - _holdAnchorLocal.x,
          dyFromAnchor: localPos.y - _holdAnchorLocal.y,
          localPos: localPos,
          globalPos: globalPos,
        );
        return;

      case _EnginePhase.draggingContinuous:
        final VideoTouchContinuousSession? session = _activeContinuousSession;
        if (session == null) return;
        final double dx = localPos.x - _lastLocal.x;
        final double dy = localPos.y - _lastLocal.y;
        final double cumX = localPos.x - _dragAnchorLocal.x;
        final double cumY = localPos.y - _dragAnchorLocal.y;
        final double deltaPrimary = _activeDragAxis == VideoTouchAxis.horizontal
            ? dx
            : dy;
        final double cumulativePrimary =
            _activeDragAxis == VideoTouchAxis.horizontal ? cumX : cumY;
        final double deltaPerp = _activeDragAxis == VideoTouchAxis.horizontal
            ? dy
            : dx;
        final double cumulativePerp =
            _activeDragAxis == VideoTouchAxis.horizontal ? cumY : cumX;

        final int dtUs = (timestamp - _lastMoveTime).inMicroseconds;
        final double dtSec = dtUs < 1000 ? 0.001 : dtUs / 1000000.0;
        final double instPrimary = deltaPrimary / dtSec;
        final double instPerp = deltaPerp / dtSec;
        _velocityPrimary =
            _velocityPrimary * (1.0 - _kVelocitySmoothing) +
            instPrimary * _kVelocitySmoothing;
        _velocityPerpendicular =
            _velocityPerpendicular * (1.0 - _kVelocitySmoothing) +
            instPerp * _kVelocitySmoothing;

        _lastLocal = localPos;
        _lastGlobal = globalPos;
        _lastMoveTime = timestamp;
        _surfaceSize = activeSize;

        session.onUpdate(
          VideoTouchContinuousUpdate(
            deltaPrimary: deltaPrimary,
            cumulativePrimary: cumulativePrimary,
            velocityPrimary: _velocityPrimary,
            deltaPerpendicular: deltaPerp,
            cumulativePerpendicular: cumulativePerp,
            velocityPerpendicular: _velocityPerpendicular,
            localPos: localPos,
            globalPos: globalPos,
            surfaceSize: activeSize,
            timestamp: timestamp,
          ),
        );
        return;

      case _EnginePhase.swipingDiscrete:
        _lastLocal = localPos;
        _lastGlobal = globalPos;
        _lastMoveTime = timestamp;
        return;

      case _EnginePhase.downPending:
        final double dx = localPos.x - _downLocal.x;
        final double dy = localPos.y - _downLocal.y;
        final double dist = math.sqrt(dx * dx + dy * dy);
        final double requiredDragDp = _downStartedOnSubtitleGlyph
            ? math.max(host.config.settings.minDragDistanceDp, kGlyphDragSlopDp)
            : host.config.settings.minDragDistanceDp;
        if (dist < requiredDragDp) return;

        _cancelHoldTimer();
        _cancelMultiTap();
        if (_startedInSystemEdge) {
          _phase = _EnginePhase.ignored;
          return;
        }

        final VideoTouchAxis axis = dx.abs() >= dy.abs()
            ? VideoTouchAxis.horizontal
            : VideoTouchAxis.vertical;
        final VideoTouchGesture? continuousRule = _findFirstContinuousRule(
          _downNx,
          _downNy,
          axis,
        );
        if (continuousRule != null) {
          final VideoTouchContinuousStart start = VideoTouchContinuousStart(
            gestureId: continuousRule.id,
            action: continuousRule.action,
            trigger: continuousRule.trigger,
            axis: axis,
            params: continuousRule.params,
            initialDeltaPrimary: axis == VideoTouchAxis.horizontal ? dx : dy,
            localPos: localPos,
            globalPos: globalPos,
            surfaceSize: activeSize,
            timestamp: timestamp,
          );
          final VideoTouchContinuousSession? session = host
              .createContinuousSession(start);
          if (session != null) {
            _activeContinuousSession = session;
            _activeDragAxis = axis;
            _dragAnchorLocal = localPos;
            _lastLocal = localPos;
            _lastGlobal = globalPos;
            _lastMoveTime = timestamp;
            _velocityPrimary = 0.0;
            _velocityPerpendicular = 0.0;
            _surfaceSize = activeSize;
            _phase = _EnginePhase.draggingContinuous;
            session.onStart(start);
            return;
          }
        }

        if (_hasAnyDiscreteSwipeRule(_downNx, _downNy, axis)) {
          _activeDragAxis = axis;
          _lastLocal = localPos;
          _lastGlobal = globalPos;
          _lastMoveTime = timestamp;
          _phase = _EnginePhase.swipingDiscrete;
        } else {
          _phase = _EnginePhase.ignored;
        }
        return;
    }
  }

  void handlePointerUp({
    required int pointer,
    required VideoTouchPoint localPos,
    required VideoTouchPoint globalPos,
    required VideoTouchSize surfaceSize,
    required Duration timestamp,
  }) {
    if (pointer == _syntheticPointerId) {
      final bool wasMoved = _syntheticMoved;
      _syntheticPointerId = null;
      _syntheticMoved = false;
      if (!wasMoved && !host.suspended) {
        host.onSyntheticEmptyAreaTap(globalPos: globalPos);
      }
      return;
    }

    if (pointer != _activePointerId) return;

    _cancelHoldTimer();
    _activePointerId = null;
    final _EnginePhase finishedPhase = _phase;
    _phase = _EnginePhase.idle;
    final VideoTouchSize activeSize = surfaceSize.isValid
        ? surfaceSize
        : _surfaceSize;

    switch (finishedPhase) {
      case _EnginePhase.idle:
      case _EnginePhase.longPressed:
      case _EnginePhase.ignored:
        return;

      case _EnginePhase.restrictedTapOnly:
        if (!host.suspended &&
            host.subtitleRevealTapSeq == _downRevealTapSeq &&
            _distance(localPos, _downLocal) <= kTapSlopDp) {
          host.onImmersiveLockedTap(globalPos: globalPos);
        }
        return;

      case _EnginePhase.holding:
        final VideoTouchGesture? hold = _activeHoldGesture;
        _activeHoldGesture = null;
        if (hold != null) {
          host.onHoldEnd(hold, cancelled: false);
        }
        return;

      case _EnginePhase.draggingContinuous:
        final VideoTouchContinuousSession? session = _activeContinuousSession;
        _activeContinuousSession = null;
        final double cumX = localPos.x - _dragAnchorLocal.x;
        final double cumY = localPos.y - _dragAnchorLocal.y;
        final double cumulativePrimary =
            _activeDragAxis == VideoTouchAxis.horizontal ? cumX : cumY;
        final double cumulativePerp =
            _activeDragAxis == VideoTouchAxis.horizontal ? cumY : cumX;
        _activeDragAxis = VideoTouchAxis.none;
        if (session != null) {
          session.onEnd(
            VideoTouchContinuousEnd(
              cumulativePrimary: cumulativePrimary,
              cumulativePerpendicular: cumulativePerp,
              velocityPrimary: _velocityPrimary,
              velocityPerpendicular: _velocityPerpendicular,
              localPos: localPos,
              globalPos: globalPos,
              timestamp: timestamp,
            ),
          );
        }
        return;

      case _EnginePhase.swipingDiscrete:
        final VideoTouchAxis axis = _activeDragAxis;
        _activeDragAxis = VideoTouchAxis.none;
        if (host.suspended) return;
        final double totalPrimary = axis == VideoTouchAxis.horizontal
            ? (localPos.x - _downLocal.x)
            : (localPos.y - _downLocal.y);
        if (totalPrimary.abs() < host.config.settings.minSwipeDistanceDp) {
          return;
        }
        final VideoTouchTrigger swipeTrigger = axis == VideoTouchAxis.horizontal
            ? (totalPrimary < 0
                  ? VideoTouchTrigger.swipeLeft
                  : VideoTouchTrigger.swipeRight)
            : (totalPrimary < 0
                  ? VideoTouchTrigger.swipeUp
                  : VideoTouchTrigger.swipeDown);
        final VideoTouchGesture? rule = _findFirstRule(
          _downNx,
          _downNy,
          swipeTrigger,
        );
        if (rule != null) {
          _fireDiscrete(
            rule,
            localPos: localPos,
            globalPos: globalPos,
            surfaceSize: activeSize,
          );
        }
        return;

      case _EnginePhase.downPending:
        final bool startedOnGlyph = _downStartedOnSubtitleGlyph;
        _downStartedOnSubtitleGlyph = false;
        if (host.suspended) return;
        // Blindagem #1: direct taps (<= 18 dp) on subtitle glyphs belong
        // exclusively to _SubtitleCharTapRecognizer (3 ms M2 path).
        if (startedOnGlyph) {
          _cancelMultiTap();
          return;
        }
        if (host.subtitleRevealTapSeq != _downRevealTapSeq) {
          _cancelMultiTap();
          return;
        }
        if (_distance(localPos, _downLocal) <= kTapSlopDp) {
          _handleTapUp(
            localPos: localPos,
            globalPos: globalPos,
            surfaceSize: activeSize,
          );
        }
        return;
    }
  }

  void handlePointerCancel({required int pointer}) {
    if (pointer == _syntheticPointerId) {
      _syntheticPointerId = null;
      _syntheticMoved = false;
      return;
    }
    if (pointer != _activePointerId) return;
    cancelActiveSession();
  }

  /// Idempotently cancels any active pointer, hold, drag, or pending multi-tap.
  void cancelActiveSession() {
    _cancelHoldTimer();
    _cancelMultiTap();
    _syntheticPointerId = null;
    _syntheticMoved = false;
    _activePointerId = null;
    _holdCandidate = null;
    _downStartedOnSubtitleGlyph = false;
    _activeDragAxis = VideoTouchAxis.none;

    final _EnginePhase prevPhase = _phase;
    _phase = _EnginePhase.idle;

    final VideoTouchGesture? hold = _activeHoldGesture;
    _activeHoldGesture = null;
    if (prevPhase == _EnginePhase.holding && hold != null) {
      host.onHoldEnd(hold, cancelled: true);
    }

    final VideoTouchContinuousSession? session = _activeContinuousSession;
    _activeContinuousSession = null;
    if (prevPhase == _EnginePhase.draggingContinuous && session != null) {
      session.onCancel();
    }
  }

  void dispose() {
    cancelActiveSession();
  }

  void _onHoldTimerFired() {
    _holdTimer = null;
    final VideoTouchGesture? candidate = _holdCandidate;
    _holdCandidate = null;
    if (candidate == null ||
        _phase != _EnginePhase.downPending ||
        host.suspended ||
        _activePointerId == null) {
      return;
    }
    _cancelMultiTap();
    if (candidate.trigger == VideoTouchTrigger.longPress) {
      _phase = _EnginePhase.longPressed;
      if (host.config.settings.hapticFeedbackEnabled) {
        host.onHapticFeedback();
      }
      host.onDiscreteAction(
        candidate,
        localPos: _downLocal,
        globalPos: _downGlobal,
        surfaceSize: _surfaceSize,
      );
      return;
    }
    _phase = _EnginePhase.holding;
    _activeHoldGesture = candidate;
    _holdAnchorLocal = _lastLocal;
    if (host.config.settings.hapticFeedbackEnabled) {
      host.onHapticFeedback();
    }
    host.onHoldStart(
      candidate,
      localPos: _lastLocal,
      globalPos: _lastGlobal,
      surfaceSize: _surfaceSize,
    );
  }

  void _handleTapUp({
    required VideoTouchPoint localPos,
    required VideoTouchPoint globalPos,
    required VideoTouchSize surfaceSize,
  }) {
    if (_pendingTapCount > 0 &&
        _distance(globalPos, _pendingTapGlobalPos) > kMultiTapSlopDp) {
      _flushPendingTap();
    }

    if (_pendingTapCount == 0) {
      _pendingTapNx = _downNx;
      _pendingTapNy = _downNy;
      _pendingTapLocalPos = localPos;
      _pendingTapGlobalPos = globalPos;
      _pendingTapSurfaceSize = surfaceSize;
      _pendingTapControlsVisible = _downControlsVisible;
      _pendingTapImmersiveState = _downImmersiveState;
      _pendingSingleRule = _findFirstRule(
        _pendingTapNx,
        _pendingTapNy,
        VideoTouchTrigger.singleTap,
      );
      _pendingDoubleRule = _findFirstRule(
        _pendingTapNx,
        _pendingTapNy,
        VideoTouchTrigger.doubleTap,
      );
      _pendingTripleRule = _findFirstRule(
        _pendingTapNx,
        _pendingTapNy,
        VideoTouchTrigger.tripleTap,
      );
      _pendingSingleKind = _resolveEffectiveSingleTapKind(
        immersiveState: _pendingTapImmersiveState,
        controlsVisible: _pendingTapControlsVisible,
        singleRule: _pendingSingleRule,
      );
    } else {
      _pendingTapLocalPos = localPos;
      _pendingTapGlobalPos = globalPos;
      _pendingTapSurfaceSize = surfaceSize;
    }

    _pendingTapCount++;
    _cancelMultiTapTimerOnly();

    if (_pendingTapCount == 1) {
      // FAST PATH 0 ms: no double/triple tap overlapping this coordinate.
      if (_pendingDoubleRule == null && _pendingTripleRule == null) {
        _firePendingSingleTap();
        _clearPendingTap();
        return;
      }
      _multiTapTimer = _scheduleTimer(
        Duration(milliseconds: host.config.settings.multiTapWindowMs),
        _flushPendingTap,
      );
      return;
    }

    if (_pendingTapCount == 2) {
      // FAST PATH 0 ms: no triple tap overlapping this coordinate.
      if (_pendingTripleRule == null) {
        final VideoTouchGesture? doubleRule = _pendingDoubleRule;
        final VideoTouchPoint local = _pendingTapLocalPos;
        final VideoTouchPoint global = _pendingTapGlobalPos;
        final VideoTouchSize size = _pendingTapSurfaceSize;
        if (doubleRule != null) {
          _clearPendingTap();
          _fireDiscrete(
            doubleRule,
            localPos: local,
            globalPos: global,
            surfaceSize: size,
          );
        } else {
          _firePendingSingleTap();
          _clearPendingTap();
        }
        return;
      }
      _multiTapTimer = _scheduleTimer(
        Duration(milliseconds: host.config.settings.multiTapWindowMs),
        _flushPendingTap,
      );
      return;
    }

    // 3rd tap: dispatch immediately (0 ms).
    final VideoTouchGesture? tripleRule = _pendingTripleRule;
    final VideoTouchPoint local = _pendingTapLocalPos;
    final VideoTouchPoint global = _pendingTapGlobalPos;
    final VideoTouchSize size = _pendingTapSurfaceSize;
    if (tripleRule != null) {
      _clearPendingTap();
      _fireDiscrete(
        tripleRule,
        localPos: local,
        globalPos: global,
        surfaceSize: size,
      );
    } else {
      _flushPendingTap();
    }
  }

  void _flushPendingTap() {
    _cancelMultiTapTimerOnly();
    final int count = _pendingTapCount;
    if (count <= 0) return;

    if (count == 2 && _pendingDoubleRule != null) {
      final VideoTouchGesture doubleRule = _pendingDoubleRule!;
      final VideoTouchPoint local = _pendingTapLocalPos;
      final VideoTouchPoint global = _pendingTapGlobalPos;
      final VideoTouchSize size = _pendingTapSurfaceSize;
      _clearPendingTap();
      _fireDiscrete(
        doubleRule,
        localPos: local,
        globalPos: global,
        surfaceSize: size,
      );
      return;
    }

    _firePendingSingleTap();
    _clearPendingTap();
  }

  void _firePendingSingleTap() {
    switch (_pendingSingleKind) {
      case _EffectiveSingleTapKind.none:
        return;
      case _EffectiveSingleTapKind.hideControls:
        host.onControlsCommand(VideoTouchControlsCommand.hide);
        return;
      case _EffectiveSingleTapKind.emergencyToggleControls:
        host.onControlsCommand(VideoTouchControlsCommand.toggle);
        return;
      case _EffectiveSingleTapKind.immersiveLockedTap:
        host.onImmersiveLockedTap(globalPos: _pendingTapGlobalPos);
        return;
      case _EffectiveSingleTapKind.gesture:
        final VideoTouchGesture? rule = _pendingSingleRule;
        if (rule == null) return;
        _fireDiscrete(
          rule,
          localPos: _pendingTapLocalPos,
          globalPos: _pendingTapGlobalPos,
          surfaceSize: _pendingTapSurfaceSize,
        );
        return;
    }
  }

  _EffectiveSingleTapKind _resolveEffectiveSingleTapKind({
    required VideoTouchImmersiveState immersiveState,
    required bool controlsVisible,
    required VideoTouchGesture? singleRule,
  }) {
    if (immersiveState == VideoTouchImmersiveState.unlocked &&
        controlsVisible &&
        host.config.settings.singleTapHidesControlsWhenOpen) {
      return _EffectiveSingleTapKind.hideControls;
    }
    if (singleRule != null) {
      return _EffectiveSingleTapKind.gesture;
    }
    if (immersiveState == VideoTouchImmersiveState.unlocked &&
        needsEmergencyControlsFallback(
          host.config,
          orientation: host.orientation,
        )) {
      return _EffectiveSingleTapKind.emergencyToggleControls;
    }
    if (immersiveState == VideoTouchImmersiveState.full) {
      return _EffectiveSingleTapKind.immersiveLockedTap;
    }
    return _EffectiveSingleTapKind.none;
  }

  void _fireDiscrete(
    VideoTouchGesture gesture, {
    required VideoTouchPoint localPos,
    required VideoTouchPoint globalPos,
    required VideoTouchSize surfaceSize,
  }) {
    if (host.config.settings.hapticFeedbackEnabled &&
        gesture.trigger != VideoTouchTrigger.singleTap) {
      host.onHapticFeedback();
    }
    host.onDiscreteAction(
      gesture,
      localPos: localPos,
      globalPos: globalPos,
      surfaceSize: surfaceSize,
    );
  }

  bool _isRuleRunnable(VideoTouchGesture g) {
    if (!g.enabled) return false;
    if (!isTriggerCompatibleWithAction(g.trigger, g.action)) return false;
    if (!isVideoTouchActionAvailableOn(g.action, host.platform)) return false;
    if (_downImmersiveState == VideoTouchImmersiveState.full &&
        g.action == VideoTouchAction.toggleControls) {
      return false;
    }
    return true;
  }

  VideoTouchGesture? _findFirstRule(
    double nx,
    double ny,
    VideoTouchTrigger trigger,
  ) {
    final List<VideoTouchScopedGesture> effective = host.config
        .effectiveGesturesFor(orientation: host.orientation, enabledOnly: true);
    for (int i = 0; i < effective.length; i++) {
      final VideoTouchGesture g = effective[i].gesture;
      if (g.trigger != trigger) continue;
      if (!_isRuleRunnable(g)) continue;
      if (g.area.containsPoint(nx, ny)) return g;
    }
    return null;
  }

  VideoTouchGesture? _findFirstHoldRule(double nx, double ny) {
    final List<VideoTouchScopedGesture> effective = host.config
        .effectiveGesturesFor(orientation: host.orientation, enabledOnly: true);
    for (int i = 0; i < effective.length; i++) {
      final VideoTouchGesture g = effective[i].gesture;
      if (!g.trigger.isHoldTrigger) continue;
      if (!_isRuleRunnable(g)) continue;
      if (g.area.containsPoint(nx, ny)) return g;
    }
    return null;
  }

  VideoTouchGesture? _findFirstContinuousRule(
    double nx,
    double ny,
    VideoTouchAxis axis,
  ) {
    final List<VideoTouchScopedGesture> effective = host.config
        .effectiveGesturesFor(orientation: host.orientation, enabledOnly: true);
    for (int i = 0; i < effective.length; i++) {
      final VideoTouchGesture g = effective[i].gesture;
      if (!g.trigger.isContinuousDrag || g.trigger.axis != axis) continue;
      if (!_isRuleRunnable(g)) continue;
      if (g.area.containsPoint(nx, ny)) return g;
    }
    return null;
  }

  bool _hasAnyDiscreteSwipeRule(double nx, double ny, VideoTouchAxis axis) {
    final List<VideoTouchScopedGesture> effective = host.config
        .effectiveGesturesFor(orientation: host.orientation, enabledOnly: true);
    for (int i = 0; i < effective.length; i++) {
      final VideoTouchGesture g = effective[i].gesture;
      if (!g.trigger.isDiscreteSwipe || g.trigger.axis != axis) continue;
      if (!_isRuleRunnable(g)) continue;
      if (g.area.containsPoint(nx, ny)) return true;
    }
    return false;
  }

  bool _isInSystemEdge({
    required VideoTouchPoint globalPos,
    required VideoTouchSize viewportSize,
    required VideoTouchEdgeInsets safeEdges,
  }) {
    if (!viewportSize.isValid) return false;
    return globalPos.x < safeEdges.left ||
        globalPos.x > viewportSize.width - safeEdges.right ||
        globalPos.y < safeEdges.top ||
        globalPos.y > viewportSize.height - safeEdges.bottom;
  }

  void _cancelHoldTimer() {
    _holdTimer?.cancel();
    _holdTimer = null;
  }

  void _cancelMultiTapTimerOnly() {
    _multiTapTimer?.cancel();
    _multiTapTimer = null;
  }

  void _cancelMultiTap() {
    _cancelMultiTapTimerOnly();
    _clearPendingTap();
  }

  void _clearPendingTap() {
    _pendingTapCount = 0;
    _pendingSingleKind = _EffectiveSingleTapKind.none;
    _pendingSingleRule = null;
    _pendingDoubleRule = null;
    _pendingTripleRule = null;
  }

  static double _distance(VideoTouchPoint a, VideoTouchPoint b) {
    final double dx = a.x - b.x;
    final double dy = a.y - b.y;
    return math.sqrt(dx * dx + dy * dy);
  }
}

/// Convenience helper for mapping `Duration` deltas to [VideoTouchPoint] math
/// without importing Flutter.
@visibleForTesting
bool isVideoTouchEnginePureDart() => true;

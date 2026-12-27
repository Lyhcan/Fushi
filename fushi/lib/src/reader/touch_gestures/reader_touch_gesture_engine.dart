import 'dart:async';
import 'dart:math' as math;

import 'package:meta/meta.dart';

import 'package:fushi/src/media/touch_gestures/touch_continuous_session.dart';
import 'package:fushi/src/media/touch_gestures/touch_gesture_area.dart';
import 'package:fushi/src/media/touch_gestures/touch_gesture_types.dart';
import 'package:fushi/src/reader/touch_gestures/reader_touch_gesture_catalog.dart';
import 'package:fushi/src/reader/touch_gestures/reader_touch_gesture_config.dart';
import 'package:fushi/src/reader/touch_gestures/reader_touch_gesture_presets.dart';
import 'package:fushi/src/reader/touch_gestures/reader_trackpad_settings.dart';

/// Typed haptic event emitted by [ReaderTouchGestureEngine] and Reader runtime.
enum ReaderTouchHapticEvent {
  /// Executable discrete action (trackpad tap, discrete swipe, multi-tap).
  discreteAction,

  /// `longPress` or `holdAndRelease` threshold fired.
  holdStart,

  /// Continuous boundary crossing (e.g., Brightness `Auto ↔ 0%`).
  boundaryCross,
}

/// Which reader gesture surface owns a [ReaderTouchGestureEngine] instance.
enum ReaderTouchSurfaceKind {
  /// Selective arena recognizer layered over the reading WebView.
  page,

  /// Dedicated invisible bottom thumb trackpad strip.
  trackpad,
}

/// Arena disposition emitted by [ReaderTouchGestureEngine] for selective page
/// gestures (`OneSequenceGestureRecognizer`).
enum ReaderTouchArenaDecision { accept, reject }

/// Pure-Dart edge inset values (logical pixels) for system gesture guards.
@immutable
class ReaderTouchEdgeInsets {
  const ReaderTouchEdgeInsets({
    this.left = 0.0,
    this.top = 0.0,
    this.right = 0.0,
    this.bottom = 0.0,
  });

  static const ReaderTouchEdgeInsets zero = ReaderTouchEdgeInsets();

  final double left;
  final double top;
  final double right;
  final double bottom;

  /// Enforces at least [minDp] on every edge so drags near screen borders
  /// never fight OS back / status-bar / navigation-bar gestures.
  ReaderTouchEdgeInsets withMinimum(double minDp) => ReaderTouchEdgeInsets(
    left: math.max(minDp, left),
    top: math.max(minDp, top),
    right: math.max(minDp, right),
    bottom: math.max(minDp, bottom),
  );
}

/// Pure-Dart screen edge side used for directional system-edge diagnostics.
enum ReaderSystemEdgeSide { left, right, top, bottom }

/// Bit-like mask of which protected system edges contain a pointer-down point.
@immutable
class ReaderSystemEdgeMask {
  const ReaderSystemEdgeMask({
    this.inLeft = false,
    this.inRight = false,
    this.inTop = false,
    this.inBottom = false,
  });

  static const ReaderSystemEdgeMask zero = ReaderSystemEdgeMask();

  factory ReaderSystemEdgeMask.fromPoint({
    required TouchPoint globalPos,
    required TouchSize viewportSize,
    required ReaderTouchEdgeInsets safeEdges,
  }) {
    if (!viewportSize.isValid) return zero;
    return ReaderSystemEdgeMask(
      inLeft: globalPos.x < safeEdges.left,
      inRight: globalPos.x > viewportSize.width - safeEdges.right,
      inTop: globalPos.y < safeEdges.top,
      inBottom: globalPos.y > viewportSize.height - safeEdges.bottom,
    );
  }

  final bool inLeft;
  final bool inRight;
  final bool inTop;
  final bool inBottom;

  bool get any => inLeft || inRight || inTop || inBottom;
}

/// Returns `true` when a drag/swipe starting inside [edges] moves inward along
/// a direction that competes with OS edge gestures (`left → dx > 0`,
/// `right → dx < 0`, `top → dy > 0`, `bottom → dy < 0`).
bool isReaderMotionBlockedBySystemEdges({
  required bool avoidSystemEdges,
  required ReaderSystemEdgeMask edges,
  required TouchAxis axis,
  required double primaryDelta,
}) {
  if (!avoidSystemEdges || !edges.any) return false;
  switch (axis) {
    case TouchAxis.horizontal:
      if (primaryDelta > 0) return edges.inLeft;
      if (primaryDelta < 0) return edges.inRight;
      return false;
    case TouchAxis.vertical:
      if (primaryDelta > 0) return edges.inTop;
      if (primaryDelta < 0) return edges.inBottom;
      return false;
    case TouchAxis.none:
      return false;
  }
}

/// Whether [trigger] can legitimately fire starting inside [edges] under
/// directional system-edge protection.
///
/// Taps, holds, vertical drags/swipes along left/right edges, and horizontal
/// drags/swipes along top/bottom edges always remain free.
bool canReaderTriggerStartInSystemEdges({
  required TouchTrigger trigger,
  required ReaderSystemEdgeMask edges,
  required bool avoidSystemEdges,
}) {
  if (!avoidSystemEdges || !edges.any) return true;
  switch (trigger) {
    case TouchTrigger.singleTap:
    case TouchTrigger.doubleTap:
    case TouchTrigger.tripleTap:
    case TouchTrigger.longPress:
    case TouchTrigger.holdAndRelease:
      return true;
    case TouchTrigger.swipeRight:
      return !edges.inLeft;
    case TouchTrigger.swipeLeft:
      return !edges.inRight;
    case TouchTrigger.swipeDown:
      return !edges.inTop;
    case TouchTrigger.swipeUp:
      return !edges.inBottom;
    case TouchTrigger.dragHorizontal:
      return !(edges.inLeft && edges.inRight);
    case TouchTrigger.dragVertical:
      return !(edges.inTop && edges.inBottom);
  }
}

/// Returns the set of protected system-edge sides where [area] + [trigger]
/// truly compete with OS edge gestures (empty when [avoidSystemEdges] is off
/// or for non-competing directions such as vertical drags along side edges).
Set<ReaderSystemEdgeSide> readerSystemEdgeCompetingSides({
  required TouchGestureArea area,
  required TouchTrigger trigger,
  required bool avoidSystemEdges,
  required double leftFrac,
  required double rightFrac,
  required double topFrac,
  required double bottomFrac,
}) {
  if (!avoidSystemEdges) return const <ReaderSystemEdgeSide>{};
  final bool checkLeft =
      trigger == TouchTrigger.swipeRight ||
      trigger == TouchTrigger.dragHorizontal;
  final bool checkRight =
      trigger == TouchTrigger.swipeLeft ||
      trigger == TouchTrigger.dragHorizontal;
  final bool checkTop =
      trigger == TouchTrigger.swipeDown || trigger == TouchTrigger.dragVertical;
  final bool checkBottom =
      trigger == TouchTrigger.swipeUp || trigger == TouchTrigger.dragVertical;
  if (!checkLeft && !checkRight && !checkTop && !checkBottom) {
    return const <ReaderSystemEdgeSide>{};
  }
  final Set<ReaderSystemEdgeSide> sides = <ReaderSystemEdgeSide>{};
  for (final NormalizedRect r in area.toRects()) {
    if (checkLeft && r.left < leftFrac) sides.add(ReaderSystemEdgeSide.left);
    if (checkRight && r.right > 1.0 - rightFrac) {
      sides.add(ReaderSystemEdgeSide.right);
    }
    if (checkTop && r.top < topFrac) sides.add(ReaderSystemEdgeSide.top);
    if (checkBottom && r.bottom > 1.0 - bottomFrac) {
      sides.add(ReaderSystemEdgeSide.bottom);
    }
  }
  return sides;
}

/// Current runtime reader state used to filter executable touch actions.
@immutable
class ReaderTouchModeContext {
  const ReaderTouchModeContext({
    required this.isContinuous,
    required this.isVerticalWriting,
    required this.isPaginatedOrCurl,
    required this.isVnMode,
    required this.isLyricsMode,
    required this.hasAudiobook,
    required this.canControlBrightness,
    this.isLyricsVerticalWriting = false,
    this.swipeToLookupRuntimeEnabled = false,
  });

  final bool isContinuous;
  final bool isVerticalWriting;
  final bool isPaginatedOrCurl;
  final bool isVnMode;
  final bool isLyricsMode;
  final bool hasAudiobook;
  final bool canControlBrightness;

  /// Independent writing direction preference of the Lyrics overlay.
  final bool isLyricsVerticalWriting;

  /// Enabled in Phase R4a when the JS highlight bridge is wired.
  final bool swipeToLookupRuntimeEnabled;
}

/// Whether [action] can actually execute right now under [mode].
bool isReaderTouchActionExecutable(
  ReaderTouchAction action,
  ReaderTouchModeContext mode,
) {
  if (mode.isLyricsMode) {
    return action == ReaderTouchAction.swipeToLookup &&
        mode.swipeToLookupRuntimeEnabled;
  }
  switch (action) {
    case ReaderTouchAction.swipeToLookup:
      return mode.swipeToLookupRuntimeEnabled;
    case ReaderTouchAction.adjustBrightness:
      return mode.canControlBrightness;
    case ReaderTouchAction.togglePlayPause:
    case ReaderTouchAction.previousSentence:
    case ReaderTouchAction.nextSentence:
    case ReaderTouchAction.replaySentence:
    case ReaderTouchAction.rewindAudio:
    case ReaderTouchAction.forwardAudio:
    case ReaderTouchAction.toggleCustomSpeed:
    case ReaderTouchAction.resetSpeed:
    case ReaderTouchAction.speedUp:
    case ReaderTouchAction.speedDown:
    case ReaderTouchAction.toggleFollowAudio:
    case ReaderTouchAction.audioDelayDecrease:
    case ReaderTouchAction.audioDelayIncrease:
    case ReaderTouchAction.toggleLyricsMode:
    case ReaderTouchAction.toggleLyricsMask:
    case ReaderTouchAction.adjustAudiobookVolume:
    case ReaderTouchAction.audiobookScrubSeek:
    case ReaderTouchAction.scrubSpeed:
    case ReaderTouchAction.temporarySpeed:
    case ReaderTouchAction.temporaryPause:
    case ReaderTouchAction.temporaryMute:
      return mode.hasAudiobook;
    case ReaderTouchAction.openAudiobookPanel:
    case ReaderTouchAction.toggleControls:
    case ReaderTouchAction.dismissDictionary:
    case ReaderTouchAction.switchGestureProfile:
    case ReaderTouchAction.previousPage:
    case ReaderTouchAction.nextPage:
    case ReaderTouchAction.previousChapter:
    case ReaderTouchAction.nextChapter:
    case ReaderTouchAction.addBookmark:
    case ReaderTouchAction.jumpHistoryBack:
    case ReaderTouchAction.jumpHistoryForward:
    case ReaderTouchAction.toggleFurigana:
    case ReaderTouchAction.openNavigation:
    case ReaderTouchAction.openBookmarks:
    case ReaderTouchAction.openStatistics:
    case ReaderTouchAction.toggleStudyTimer:
    case ReaderTouchAction.openGallery:
    case ReaderTouchAction.openSettings:
      return true;
  }
}

/// Whether native horizontal scrolling (`scrollLeft`) owns horizontal drags on
/// the current reading surface.
///
/// True for continuous `vertical-rl` EPUB books and `vertical-rl` Lyrics mode,
/// where `dragHorizontal -> swipeToLookup` must yield so native scrolling stays
/// intact.
bool isReaderHorizontalScrollNative(ReaderTouchModeContext mode) =>
    (!mode.isLyricsMode && mode.isContinuous && mode.isVerticalWriting) ||
    (mode.isLyricsMode && mode.isLyricsVerticalWriting);

/// Trigger-aware executability check that also protects native horizontal
/// scrolling (`scrollLeft`) in continuous `vertical-rl` EPUB and `vertical-rl`
/// Lyrics mode.
bool isReaderGestureExecutableInMode(
  ReaderTouchGesture gesture,
  ReaderTouchModeContext mode,
) {
  if (!isReaderTriggerCompatibleWithAction(gesture.trigger, gesture.action)) {
    return false;
  }
  if (!isReaderTouchActionExecutable(gesture.action, mode)) {
    return false;
  }
  if (gesture.action == ReaderTouchAction.swipeToLookup &&
      gesture.trigger == TouchTrigger.dragHorizontal &&
      isReaderHorizontalScrollNative(mode)) {
    return false;
  }
  return true;
}

/// Normalized top coordinate of the default bottom thumb trackpad strip.
double readerTrackpadTopNormalized(TouchOrientation orientation) =>
    orientation == TouchOrientation.portrait
    ? kReaderDefaultPortraitPageBottom
    : kReaderDefaultLandscapePageBottom;

/// Whether at least one enabled, trigger-compatible, executable gesture lives
/// in the bottom thumb trackpad strip for [orientation] and [mode].
bool hasExecutableReaderTrackpadGestures({
  required ReaderTouchGestureConfig config,
  required TouchOrientation orientation,
  required ReaderTouchModeContext mode,
}) {
  if (mode.isLyricsMode) return false;
  final double stripTop = readerTrackpadTopNormalized(orientation);
  for (final ReaderTouchScopedGesture scoped in config.effectiveGesturesFor(
    orientation: orientation,
    enabledOnly: true,
  )) {
    final ReaderTouchGesture gesture = scoped.gesture;
    if (gesture.area.toRects().every(
      (NormalizedRect r) => r.top < stripTop - 0.01,
    )) {
      continue;
    }
    if (!isReaderTriggerCompatibleWithAction(gesture.trigger, gesture.action)) {
      continue;
    }
    if (isReaderTouchActionExecutable(gesture.action, mode)) return true;
  }
  return false;
}

/// Injectable timer handle so unit tests can drive timing deterministically.
abstract interface class ReaderTouchTimer {
  void cancel();
}

class _DartReaderTouchTimer implements ReaderTouchTimer {
  _DartReaderTouchTimer(Duration delay, void Function() callback)
    : _timer = Timer(delay, callback);

  final Timer _timer;

  @override
  void cancel() => _timer.cancel();
}

typedef ReaderTouchTimerScheduler =
    ReaderTouchTimer Function(Duration delay, void Function() callback);

ReaderTouchTimer _defaultScheduleTimer(
  Duration delay,
  void Function() callback,
) => _DartReaderTouchTimer(delay, callback);

/// Host callbacks invoked by [ReaderTouchGestureEngine].
abstract interface class ReaderTouchEngineHost {
  ReaderTouchGestureConfig get config;
  TouchOrientation get orientation;
  TouchPlatform get platform;
  ReaderTouchModeContext get mode;
  bool get suspended;

  void onDiscreteAction(
    ReaderTouchGesture gesture, {
    required TouchPoint localPos,
    required TouchPoint globalPos,
    required TouchSize surfaceSize,
  });

  void onHoldStart(
    ReaderTouchGesture gesture, {
    required TouchPoint localPos,
    required TouchPoint globalPos,
    required TouchSize surfaceSize,
  });

  void onHoldMove(
    ReaderTouchGesture gesture, {
    required double dxFromAnchor,
    required double dyFromAnchor,
    required TouchPoint localPos,
    required TouchPoint globalPos,
  });

  void onHoldEnd(ReaderTouchGesture gesture, {required bool cancelled});

  TouchContinuousSession<ReaderTouchAction>? createContinuousSession(
    TouchContinuousStart<ReaderTouchAction> start,
  );

  void onHapticFeedback(ReaderTouchHapticEvent event);

  void onArenaDecision(int pointer, ReaderTouchArenaDecision decision);
}

enum _EnginePhase {
  idle,
  downPending,
  draggingContinuous,
  swipingDiscrete,
  holding,
  longPressed,
  ignored,
}

/// Pure-Dart 120 Hz touch gesture state machine for EPUB Reader & Audiobook.
///
/// Handles both:
/// - [ReaderTouchSurfaceKind.page]: selective `OneSequenceGestureRecognizer`
///   competition over `InAppWebView` (0 ms pass-through when no non-singleTap
///   executable candidate exists, 0 ms yield on tap-up for M2 word lookup,
///   180 ms stationary yield for 400 ms text drag-select & 550 ms image
///   long-press, and 7 dp wrong-axis yield for native M1A/M1B scrolling).
/// - [ReaderTouchSurfaceKind.trackpad]: opaque bottom strip above the system
///   gesture bar with deterministic arbitration between quick tap (< holdMs &
///   < dragSlop), immediate horizontal scrub seek (>= dragSlop before holdMs),
///   and hold-and-release speed modulation (>= holdMs while stationary).
class ReaderTouchGestureEngine {
  ReaderTouchGestureEngine({
    required this.host,
    required this.surfaceKind,
    ReaderTouchTimerScheduler scheduleTimer = _defaultScheduleTimer,
  }) : _scheduleTimer = scheduleTimer;

  static const double kMinSystemEdgeGuardDp = 16.0;
  static const double kTapSlopDp = 18.0;
  static const double kMultiTapSlopDp = 48.0;
  static const double kPageWrongAxisRejectDp = 7.0;
  static const double kPageMinClaimDragDp = 10.0;
  static const int kPageStationaryYieldMs = 180;
  static const double kHoldDragSpeedPerPixel = 1.0 / 200.0;
  static const double _kVelocitySmoothing = 0.35;

  final ReaderTouchEngineHost host;
  final ReaderTouchSurfaceKind surfaceKind;
  final ReaderTouchTimerScheduler _scheduleTimer;

  /// Maps horizontal displacement while holding to a temporary audiobook speed
  /// snapped to `0.05x` steps and clamped to `[0.25, 3.0]`.
  static double modulatedHoldSpeedFor(double baseSpeed, double dx) {
    final double raw = (baseSpeed + dx * kHoldDragSpeedPerPixel).clamp(
      kReaderHoldSpeedMin,
      kReaderHoldSpeedMax,
    );
    return ((raw * 20.0).round() / 20.0).clamp(
      kReaderHoldSpeedMin,
      kReaderHoldSpeedMax,
    );
  }

  _EnginePhase _phase = _EnginePhase.idle;
  int? _activePointerId;
  bool _arenaDecided = false;

  TouchPoint _downLocal = TouchPoint.zero;
  TouchSize _surfaceSize = TouchSize.zero;
  double _downNx = 0.0;
  double _downNy = 0.0;
  ReaderSystemEdgeMask _downEdgeMask = ReaderSystemEdgeMask.zero;

  ReaderTouchTimer? _holdTimer;
  ReaderTouchTimer? _stationaryYieldTimer;
  ReaderTouchGesture? _holdCandidate;
  ReaderTouchGesture? _activeHoldGesture;
  TouchPoint _holdAnchorLocal = TouchPoint.zero;

  TouchAxis _activeDragAxis = TouchAxis.none;
  TouchPoint _dragAnchorLocal = TouchPoint.zero;
  TouchPoint _lastLocal = TouchPoint.zero;
  TouchPoint _lastGlobal = TouchPoint.zero;
  Duration _lastMoveTime = Duration.zero;
  double _velocityPrimary = 0.0;
  double _velocityPerpendicular = 0.0;
  TouchContinuousSession<ReaderTouchAction>? _activeContinuousSession;

  ReaderTouchTimer? _multiTapTimer;
  int _pendingTapCount = 0;
  TouchPoint _pendingTapLocalPos = TouchPoint.zero;
  TouchPoint _pendingTapGlobalPos = TouchPoint.zero;
  TouchSize _pendingTapSurfaceSize = TouchSize.zero;
  double _pendingTapNx = 0.0;
  double _pendingTapNy = 0.0;
  ReaderTouchGesture? _pendingSingleRule;
  ReaderTouchGesture? _pendingDoubleRule;
  ReaderTouchGesture? _pendingTripleRule;

  bool get hasActiveSession =>
      _phase == _EnginePhase.holding ||
      _phase == _EnginePhase.draggingContinuous;

  bool get hasPendingMultiTap => _multiTapTimer != null;

  /// Returns `true` ONLY when at least one non-`singleTap` executable gesture
  /// can compete at `(nx, ny)` in the current mode and system edge rules.
  bool hasArenaCandidateAt({
    required double nx,
    required double ny,
    required TouchPoint globalPos,
    required TouchSize viewportSize,
    required ReaderTouchEdgeInsets systemGestureInsets,
  }) {
    if (surfaceKind != ReaderTouchSurfaceKind.page) return true;
    if (host.suspended) return false;
    final ReaderSystemEdgeMask edgeMask = ReaderSystemEdgeMask.fromPoint(
      globalPos: globalPos,
      viewportSize: viewportSize,
      safeEdges: systemGestureInsets.withMinimum(kMinSystemEdgeGuardDp),
    );
    final bool avoidEdges = host.config.avoidSystemEdges;
    for (final ReaderTouchScopedGesture scoped in _executableHits(nx, ny)) {
      final TouchTrigger trigger = scoped.gesture.trigger;
      if (trigger == TouchTrigger.singleTap) continue;
      if (!canReaderTriggerStartInSystemEdges(
        trigger: trigger,
        edges: edgeMask,
        avoidSystemEdges: avoidEdges,
      )) {
        continue;
      }
      return true;
    }
    return false;
  }

  void handlePointerDown({
    required int pointer,
    required TouchPoint localPos,
    required TouchPoint globalPos,
    required TouchSize surfaceSize,
    required TouchSize viewportSize,
    required ReaderTouchEdgeInsets systemGestureInsets,
    required Duration timestamp,
    required double normalizedX,
    required double normalizedY,
    bool hitsChrome = false,
  }) {
    if (hitsChrome) return;
    if (host.suspended || !surfaceSize.isValid) {
      if (surfaceKind == ReaderTouchSurfaceKind.page) {
        host.onArenaDecision(pointer, ReaderTouchArenaDecision.reject);
      }
      return;
    }

    // Palm / 2nd finger rejection.
    if (_activePointerId != null) {
      if (surfaceKind == ReaderTouchSurfaceKind.page) {
        if (_phase == _EnginePhase.downPending && !_arenaDecided) {
          _emitArenaDecision(
            _activePointerId!,
            ReaderTouchArenaDecision.reject,
          );
          _cancelPendingTimers();
          _phase = _EnginePhase.ignored;
        }
        host.onArenaDecision(pointer, ReaderTouchArenaDecision.reject);
      }
      return;
    }

    final ReaderTouchEdgeInsets safeEdges = systemGestureInsets.withMinimum(
      kMinSystemEdgeGuardDp,
    );
    _activePointerId = pointer;
    _arenaDecided = false;
    _downLocal = localPos;
    _lastLocal = localPos;
    _lastGlobal = globalPos;
    _surfaceSize = surfaceSize;
    _lastMoveTime = timestamp;
    _downNx = normalizedX.clamp(0.0, 1.0);
    _downNy = normalizedY.clamp(0.0, 1.0);
    _downEdgeMask = ReaderSystemEdgeMask.fromPoint(
      globalPos: globalPos,
      viewportSize: viewportSize,
      safeEdges: safeEdges,
    );

    _holdCandidate = _findFirstHoldRule(_downNx, _downNy);
    _cancelPendingTimers();
    if (_holdCandidate != null) {
      final int holdMs = host.config.settings.longPressDurationMs;
      _holdTimer = _scheduleTimer(
        Duration(milliseconds: holdMs),
        _onHoldTimerFired,
      );
    } else if (surfaceKind == ReaderTouchSurfaceKind.page) {
      _stationaryYieldTimer = _scheduleTimer(
        const Duration(milliseconds: kPageStationaryYieldMs),
        _onStationaryYieldFired,
      );
    }
    _phase = _EnginePhase.downPending;
  }

  void handlePointerMove({
    required int pointer,
    required TouchPoint localPos,
    required TouchPoint globalPos,
    required TouchSize surfaceSize,
    required Duration timestamp,
  }) {
    if (pointer != _activePointerId) return;

    if (host.suspended) {
      cancelActiveSession();
      return;
    }

    final TouchSize activeSize = surfaceSize.isValid
        ? surfaceSize
        : _surfaceSize;

    switch (_phase) {
      case _EnginePhase.idle:
      case _EnginePhase.longPressed:
      case _EnginePhase.ignored:
        return;

      case _EnginePhase.holding:
        final ReaderTouchGesture? hold = _activeHoldGesture;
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
        final TouchContinuousSession<ReaderTouchAction>? session =
            _activeContinuousSession;
        if (session == null) return;
        final double dx = localPos.x - _lastLocal.x;
        final double dy = localPos.y - _lastLocal.y;
        final double cumX = localPos.x - _dragAnchorLocal.x;
        final double cumY = localPos.y - _dragAnchorLocal.y;
        final double deltaPrimary = _activeDragAxis == TouchAxis.horizontal
            ? dx
            : dy;
        final double cumulativePrimary = _activeDragAxis == TouchAxis.horizontal
            ? cumX
            : cumY;
        final double deltaPerp = _activeDragAxis == TouchAxis.horizontal
            ? dy
            : dx;
        final double cumulativePerp = _activeDragAxis == TouchAxis.horizontal
            ? cumY
            : cumX;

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
          TouchContinuousUpdate(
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
        final TouchAxis axis = dx.abs() >= dy.abs()
            ? TouchAxis.horizontal
            : TouchAxis.vertical;

        if (surfaceKind == ReaderTouchSurfaceKind.page &&
            dist >= kPageWrongAxisRejectDp) {
          final bool hasAxisRule =
              _findFirstContinuousRule(_downNx, _downNy, axis) != null ||
              _hasAnyDiscreteSwipeRule(_downNx, _downNy, axis);
          if (!hasAxisRule) {
            _cancelPendingTimers();
            _emitArenaDecision(pointer, ReaderTouchArenaDecision.reject);
            _phase = _EnginePhase.ignored;
            return;
          }
        }

        final double claimDp = surfaceKind == ReaderTouchSurfaceKind.page
            ? math.max(
                kPageMinClaimDragDp,
                host.config.settings.minDragDistanceDp,
              )
            : host.config.settings.minDragDistanceDp;
        if (dist < claimDp) return;

        _cancelPendingTimers();
        _cancelMultiTap();

        final double primaryDelta = axis == TouchAxis.horizontal ? dx : dy;
        final bool blockedByEdge = isReaderMotionBlockedBySystemEdges(
          avoidSystemEdges: host.config.avoidSystemEdges,
          edges: _downEdgeMask,
          axis: axis,
          primaryDelta: primaryDelta,
        );
        if (blockedByEdge) {
          if (surfaceKind == ReaderTouchSurfaceKind.page) {
            _emitArenaDecision(pointer, ReaderTouchArenaDecision.reject);
          }
          _phase = _EnginePhase.ignored;
          return;
        }

        final ReaderTouchGesture? continuousRule = _findFirstContinuousRule(
          _downNx,
          _downNy,
          axis,
        );
        if (continuousRule != null) {
          final TouchContinuousStart<ReaderTouchAction> start =
              TouchContinuousStart<ReaderTouchAction>(
                gestureId: continuousRule.id,
                action: continuousRule.action,
                trigger: continuousRule.trigger,
                axis: axis,
                params: continuousRule.params,
                initialDeltaPrimary: axis == TouchAxis.horizontal ? dx : dy,
                localPos: localPos,
                globalPos: globalPos,
                surfaceSize: activeSize,
                timestamp: timestamp,
              );
          final TouchContinuousSession<ReaderTouchAction>? session = host
              .createContinuousSession(start);
          if (session != null) {
            if (surfaceKind == ReaderTouchSurfaceKind.page) {
              _emitArenaDecision(pointer, ReaderTouchArenaDecision.accept);
            }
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

        final bool hasSwipe = _downEdgeMask.any && host.config.avoidSystemEdges
            ? _hasDiscreteSwipeRuleForDirection(
                _downNx,
                _downNy,
                axis,
                primaryDelta,
              )
            : _hasAnyDiscreteSwipeRule(_downNx, _downNy, axis);
        if (hasSwipe) {
          if (surfaceKind == ReaderTouchSurfaceKind.page) {
            _emitArenaDecision(pointer, ReaderTouchArenaDecision.accept);
          }
          _activeDragAxis = axis;
          _lastLocal = localPos;
          _lastGlobal = globalPos;
          _lastMoveTime = timestamp;
          _phase = _EnginePhase.swipingDiscrete;
        } else {
          if (surfaceKind == ReaderTouchSurfaceKind.page) {
            _emitArenaDecision(pointer, ReaderTouchArenaDecision.reject);
          }
          _phase = _EnginePhase.ignored;
        }
        return;
    }
  }

  void handlePointerUp({
    required int pointer,
    required TouchPoint localPos,
    required TouchPoint globalPos,
    required TouchSize surfaceSize,
    required Duration timestamp,
  }) {
    if (pointer != _activePointerId) return;

    final _EnginePhase phase = _phase;
    _cancelPendingTimers();
    final TouchSize activeSize = surfaceSize.isValid
        ? surfaceSize
        : _surfaceSize;

    switch (phase) {
      case _EnginePhase.idle:
      case _EnginePhase.longPressed:
      case _EnginePhase.ignored:
        break;

      case _EnginePhase.holding:
        final ReaderTouchGesture? hold = _activeHoldGesture;
        _activeHoldGesture = null;
        _resetPointer();
        if (hold != null) {
          host.onHoldEnd(hold, cancelled: false);
        }
        return;

      case _EnginePhase.draggingContinuous:
        final TouchContinuousSession<ReaderTouchAction>? session =
            _activeContinuousSession;
        final double cumPrimary = _activeDragAxis == TouchAxis.horizontal
            ? localPos.x - _dragAnchorLocal.x
            : localPos.y - _dragAnchorLocal.y;
        final double cumPerp = _activeDragAxis == TouchAxis.horizontal
            ? localPos.y - _dragAnchorLocal.y
            : localPos.x - _dragAnchorLocal.x;
        _activeContinuousSession = null;
        _activeDragAxis = TouchAxis.none;
        _resetPointer();
        session?.onEnd(
          TouchContinuousEnd(
            cumulativePrimary: cumPrimary,
            cumulativePerpendicular: cumPerp,
            velocityPrimary: _velocityPrimary,
            velocityPerpendicular: _velocityPerpendicular,
            localPos: localPos,
            globalPos: globalPos,
            timestamp: timestamp,
          ),
        );
        return;

      case _EnginePhase.swipingDiscrete:
        final double dx = localPos.x - _downLocal.x;
        final double dy = localPos.y - _downLocal.y;
        final double dist = _activeDragAxis == TouchAxis.horizontal
            ? dx.abs()
            : dy.abs();
        final double minDist = host.config.settings.minSwipeDistanceDp;
        final TouchTrigger swipeTrigger =
            _activeDragAxis == TouchAxis.horizontal
            ? (dx < 0 ? TouchTrigger.swipeLeft : TouchTrigger.swipeRight)
            : (dy < 0 ? TouchTrigger.swipeUp : TouchTrigger.swipeDown);
        final double primaryDelta = _activeDragAxis == TouchAxis.horizontal
            ? dx
            : dy;
        final bool blockedByEdge = isReaderMotionBlockedBySystemEdges(
          avoidSystemEdges: host.config.avoidSystemEdges,
          edges: _downEdgeMask,
          axis: _activeDragAxis,
          primaryDelta: primaryDelta,
        );
        final bool qualified = dist >= minDist && !blockedByEdge;
        final ReaderTouchGesture? rule = qualified
            ? _findFirstTriggerRule(_downNx, _downNy, swipeTrigger)
            : null;
        _activeDragAxis = TouchAxis.none;
        _resetPointer();
        if (rule != null && !host.suspended && !host.mode.isLyricsMode) {
          _emitHaptic(ReaderTouchHapticEvent.discreteAction);
          host.onDiscreteAction(
            rule,
            localPos: localPos,
            globalPos: globalPos,
            surfaceSize: activeSize,
          );
        }
        return;

      case _EnginePhase.downPending:
        if (surfaceKind == ReaderTouchSurfaceKind.page) {
          final double dist = _distance(localPos, _downLocal);
          final ReaderTouchGesture? doubleRule = _findFirstTriggerRule(
            _downNx,
            _downNy,
            TouchTrigger.doubleTap,
          );
          final ReaderTouchGesture? tripleRule = _findFirstTriggerRule(
            _downNx,
            _downNy,
            TouchTrigger.tripleTap,
          );
          if (dist <= kTapSlopDp &&
              (doubleRule != null || tripleRule != null)) {
            _resetPointer();
            _handlePageMultiTapUp(
              localPos: localPos,
              globalPos: globalPos,
              surfaceSize: activeSize,
              doubleRule: doubleRule,
              tripleRule: tripleRule,
            );
            return;
          }
          // 0 ms yield on single-tap up so WebView M2 word lookup stays intact.
          _emitArenaDecision(pointer, ReaderTouchArenaDecision.reject);
          _resetPointer();
          return;
        }
        // Trackpad tap (< holdMs & < dragSlop).
        final double dist = _distance(localPos, _downLocal);
        _resetPointer();
        if (dist <= kTapSlopDp && !host.suspended && !host.mode.isLyricsMode) {
          _handleTrackpadTapUp(
            nx: _downNx,
            ny: _downNy,
            localPos: localPos,
            globalPos: globalPos,
            surfaceSize: activeSize,
          );
        }
        return;
    }
  }

  void handlePointerCancel({required int pointer}) {
    if (pointer != _activePointerId) return;
    cancelActiveSession();
  }

  /// Idempotently cancels any active drag, hold, arena wait, or multi-tap.
  void cancelActiveSession() {
    _cancelPendingTimers();
    _cancelMultiTap();

    final int? activePointer = _activePointerId;
    if (activePointer != null &&
        surfaceKind == ReaderTouchSurfaceKind.page &&
        !_arenaDecided) {
      _emitArenaDecision(activePointer, ReaderTouchArenaDecision.reject);
    }

    final ReaderTouchGesture? hold = _activeHoldGesture;
    final TouchContinuousSession<ReaderTouchAction>? session =
        _activeContinuousSession;
    _activeHoldGesture = null;
    _activeContinuousSession = null;
    _activeDragAxis = TouchAxis.none;
    _resetPointer();

    if (hold != null) {
      host.onHoldEnd(hold, cancelled: true);
    }
    if (session != null) {
      session.onCancel();
    }
  }

  void dispose() {
    cancelActiveSession();
  }

  // ── Internal helpers ──────────────────────────────────────────────────────

  void _emitArenaDecision(int pointer, ReaderTouchArenaDecision decision) {
    if (_arenaDecided) return;
    _arenaDecided = true;
    host.onArenaDecision(pointer, decision);
  }

  void _resetPointer() {
    _activePointerId = null;
    _arenaDecided = false;
    _holdCandidate = null;
    _phase = _EnginePhase.idle;
  }

  void _cancelPendingTimers() {
    _holdTimer?.cancel();
    _holdTimer = null;
    _stationaryYieldTimer?.cancel();
    _stationaryYieldTimer = null;
  }

  void _cancelMultiTap() {
    _multiTapTimer?.cancel();
    _multiTapTimer = null;
    _pendingTapCount = 0;
    _pendingSingleRule = null;
    _pendingDoubleRule = null;
    _pendingTripleRule = null;
  }

  void _onStationaryYieldFired() {
    _stationaryYieldTimer = null;
    if (_phase != _EnginePhase.downPending || _activePointerId == null) return;
    if (surfaceKind == ReaderTouchSurfaceKind.page) {
      _emitArenaDecision(_activePointerId!, ReaderTouchArenaDecision.reject);
    }
    _phase = _EnginePhase.ignored;
  }

  void _emitHaptic(ReaderTouchHapticEvent event) {
    if (!host.config.settings.hapticFeedbackEnabled) return;
    if (event == ReaderTouchHapticEvent.discreteAction &&
        host.config.trackpadSettings.hapticScope !=
            ReaderTouchHapticScope.trackpadAndGestures) {
      return;
    }
    host.onHapticFeedback(event);
  }

  void _onHoldTimerFired() {
    _holdTimer = null;
    if (_phase != _EnginePhase.downPending || _activePointerId == null) return;
    final ReaderTouchGesture? candidate = _holdCandidate;
    if (candidate == null || host.suspended || host.mode.isLyricsMode) {
      if (surfaceKind == ReaderTouchSurfaceKind.page) {
        _emitArenaDecision(_activePointerId!, ReaderTouchArenaDecision.reject);
      }
      _phase = _EnginePhase.ignored;
      return;
    }

    _cancelMultiTap();
    if (surfaceKind == ReaderTouchSurfaceKind.page) {
      _emitArenaDecision(_activePointerId!, ReaderTouchArenaDecision.accept);
    }
    _emitHaptic(ReaderTouchHapticEvent.holdStart);

    if (candidate.trigger == TouchTrigger.holdAndRelease) {
      _activeHoldGesture = candidate;
      _holdAnchorLocal = _lastLocal;
      _phase = _EnginePhase.holding;
      host.onHoldStart(
        candidate,
        localPos: _lastLocal,
        globalPos: _lastGlobal,
        surfaceSize: _surfaceSize,
      );
    } else {
      _phase = _EnginePhase.longPressed;
      host.onDiscreteAction(
        candidate,
        localPos: _lastLocal,
        globalPos: _lastGlobal,
        surfaceSize: _surfaceSize,
      );
    }
  }

  void _handleTrackpadTapUp({
    required double nx,
    required double ny,
    required TouchPoint localPos,
    required TouchPoint globalPos,
    required TouchSize surfaceSize,
  }) {
    final ReaderTouchGesture? singleRule = _findFirstTriggerRule(
      nx,
      ny,
      TouchTrigger.singleTap,
    );
    final ReaderTouchGesture? doubleRule = _findFirstTriggerRule(
      nx,
      ny,
      TouchTrigger.doubleTap,
    );
    final ReaderTouchGesture? tripleRule = _findFirstTriggerRule(
      nx,
      ny,
      TouchTrigger.tripleTap,
    );

    if (_pendingTapCount > 0 &&
        _distance(globalPos, _pendingTapGlobalPos) > kMultiTapSlopDp) {
      _flushPendingMultiTap();
    }

    _pendingTapCount += 1;
    _pendingTapLocalPos = localPos;
    _pendingTapGlobalPos = globalPos;
    _pendingTapSurfaceSize = surfaceSize;
    _pendingTapNx = nx;
    _pendingTapNy = ny;
    if (_pendingTapCount == 1) {
      _pendingSingleRule = singleRule;
      _pendingDoubleRule = doubleRule;
      _pendingTripleRule = tripleRule;
    }

    // 0 ms single-tap fast path when no double/triple rule overlaps.
    if (_pendingTapCount == 1 && doubleRule == null && tripleRule == null) {
      final ReaderTouchGesture? rule = _pendingSingleRule;
      _cancelMultiTap();
      if (rule != null) {
        _emitHaptic(ReaderTouchHapticEvent.discreteAction);
        host.onDiscreteAction(
          rule,
          localPos: localPos,
          globalPos: globalPos,
          surfaceSize: surfaceSize,
        );
      }
      return;
    }

    // 0 ms double-tap fast path when no triple rule overlaps.
    if (_pendingTapCount == 2 && _pendingTripleRule == null) {
      final ReaderTouchGesture? rule = _pendingDoubleRule;
      _cancelMultiTap();
      if (rule != null) {
        _emitHaptic(ReaderTouchHapticEvent.discreteAction);
        host.onDiscreteAction(
          rule,
          localPos: localPos,
          globalPos: globalPos,
          surfaceSize: surfaceSize,
        );
      }
      return;
    }

    if (_pendingTapCount >= 3) {
      final ReaderTouchGesture? rule = _pendingTripleRule;
      _cancelMultiTap();
      if (rule != null) {
        _emitHaptic(ReaderTouchHapticEvent.discreteAction);
        host.onDiscreteAction(
          rule,
          localPos: localPos,
          globalPos: globalPos,
          surfaceSize: surfaceSize,
        );
      }
      return;
    }

    _multiTapTimer?.cancel();
    _multiTapTimer = _scheduleTimer(
      Duration(milliseconds: host.config.settings.multiTapWindowMs),
      _flushPendingMultiTap,
    );
  }

  void _handlePageMultiTapUp({
    required TouchPoint localPos,
    required TouchPoint globalPos,
    required TouchSize surfaceSize,
    required ReaderTouchGesture? doubleRule,
    required ReaderTouchGesture? tripleRule,
  }) {
    if (_pendingTapCount > 0 &&
        _distance(globalPos, _pendingTapGlobalPos) > kMultiTapSlopDp) {
      _cancelMultiTap();
    }
    _pendingTapCount += 1;
    _pendingTapLocalPos = localPos;
    _pendingTapGlobalPos = globalPos;
    _pendingTapSurfaceSize = surfaceSize;
    if (_pendingTapCount == 1) {
      _pendingDoubleRule = doubleRule;
      _pendingTripleRule = tripleRule;
    }
    if (_pendingTapCount == 2 && _pendingTripleRule == null) {
      final ReaderTouchGesture? rule = _pendingDoubleRule;
      _cancelMultiTap();
      if (rule != null) {
        _emitHaptic(ReaderTouchHapticEvent.discreteAction);
        host.onDiscreteAction(
          rule,
          localPos: localPos,
          globalPos: globalPos,
          surfaceSize: surfaceSize,
        );
      }
      return;
    }
    if (_pendingTapCount >= 3) {
      final ReaderTouchGesture? rule = _pendingTripleRule;
      _cancelMultiTap();
      if (rule != null) {
        _emitHaptic(ReaderTouchHapticEvent.discreteAction);
        host.onDiscreteAction(
          rule,
          localPos: localPos,
          globalPos: globalPos,
          surfaceSize: surfaceSize,
        );
      }
      return;
    }
    _multiTapTimer?.cancel();
    _multiTapTimer = _scheduleTimer(
      Duration(milliseconds: host.config.settings.multiTapWindowMs),
      _cancelMultiTap,
    );
  }

  void _flushPendingMultiTap() {
    final int count = _pendingTapCount;
    final ReaderTouchGesture? single = _pendingSingleRule;
    final ReaderTouchGesture? dbl = _pendingDoubleRule;
    final ReaderTouchGesture? tpl = _pendingTripleRule;
    final TouchPoint localPos = _pendingTapLocalPos;
    final TouchPoint globalPos = _pendingTapGlobalPos;
    final TouchSize surfaceSize = _pendingTapSurfaceSize;
    final double nx = _pendingTapNx;
    final double ny = _pendingTapNy;
    _cancelMultiTap();

    if (host.suspended || host.mode.isLyricsMode) return;
    final ReaderTouchGesture? rule = switch (count) {
      1 => single,
      2 => dbl,
      >= 3 => tpl,
      _ => null,
    };
    if (rule == null) return;
    // Double-check executable state at fire time.
    if (!isReaderTouchActionExecutable(rule.action, host.mode)) {
      final ReaderTouchGesture? fallback = _findFirstTriggerRule(
        nx,
        ny,
        rule.trigger,
      );
      if (fallback == null) return;
      _emitHaptic(ReaderTouchHapticEvent.discreteAction);
      host.onDiscreteAction(
        fallback,
        localPos: localPos,
        globalPos: globalPos,
        surfaceSize: surfaceSize,
      );
      return;
    }
    _emitHaptic(ReaderTouchHapticEvent.discreteAction);
    host.onDiscreteAction(
      rule,
      localPos: localPos,
      globalPos: globalPos,
      surfaceSize: surfaceSize,
    );
  }

  Iterable<ReaderTouchScopedGesture> _executableHits(
    double nx,
    double ny,
  ) sync* {
    final ReaderTouchModeContext mode = host.mode;
    for (final ReaderTouchScopedGesture scoped in host.config.hitTestAll(
      nx,
      ny,
      orientation: host.orientation,
      enabledOnly: true,
    )) {
      final ReaderTouchGesture gesture = scoped.gesture;
      if (!isReaderGestureExecutableInMode(gesture, mode)) continue;
      yield scoped;
    }
  }

  ReaderTouchGesture? _findFirstTriggerRule(
    double nx,
    double ny,
    TouchTrigger trigger,
  ) {
    for (final ReaderTouchScopedGesture scoped in _executableHits(nx, ny)) {
      if (scoped.gesture.trigger == trigger) return scoped.gesture;
    }
    return null;
  }

  ReaderTouchGesture? _findFirstHoldRule(double nx, double ny) {
    for (final ReaderTouchScopedGesture scoped in _executableHits(nx, ny)) {
      if (scoped.gesture.trigger.isHoldTrigger) return scoped.gesture;
    }
    return null;
  }

  ReaderTouchGesture? _findFirstContinuousRule(
    double nx,
    double ny,
    TouchAxis axis,
  ) {
    final TouchTrigger wanted = axis == TouchAxis.horizontal
        ? TouchTrigger.dragHorizontal
        : TouchTrigger.dragVertical;
    for (final ReaderTouchScopedGesture scoped in _executableHits(nx, ny)) {
      if (scoped.gesture.trigger == wanted) return scoped.gesture;
    }
    return null;
  }

  bool _hasAnyDiscreteSwipeRule(double nx, double ny, TouchAxis axis) {
    for (final ReaderTouchScopedGesture scoped in _executableHits(nx, ny)) {
      final TouchTrigger t = scoped.gesture.trigger;
      if (t.isDiscreteSwipe && t.axis == axis) return true;
    }
    return false;
  }

  bool _hasDiscreteSwipeRuleForDirection(
    double nx,
    double ny,
    TouchAxis axis,
    double primaryDelta,
  ) {
    if (primaryDelta == 0.0) return false;
    final TouchTrigger wanted = axis == TouchAxis.horizontal
        ? (primaryDelta < 0 ? TouchTrigger.swipeLeft : TouchTrigger.swipeRight)
        : (primaryDelta < 0 ? TouchTrigger.swipeUp : TouchTrigger.swipeDown);
    return _findFirstTriggerRule(nx, ny, wanted) != null;
  }

  static double _distance(TouchPoint a, TouchPoint b) {
    final double dx = a.x - b.x;
    final double dy = a.y - b.y;
    return math.sqrt(dx * dx + dy * dy);
  }
}

import 'dart:async';
import 'dart:ui' show Offset, Rect;

/// Single-flight coalesced scroller for async surfaces (Android WebViews).
///
/// While one JS scroll call is in flight, incoming 120 Hz deltas accumulate
/// into a single pending pair `(pendingDx, pendingDy)` instead of building an
/// unbounded queue. Calling [clear] immediately discards any pending delta so
/// scrolling stops with **0 ms** residual latency when the analog stick returns
/// to neutral.
class CoalescedAsyncScroller {
  CoalescedAsyncScroller(this._dispatch);

  final Future<void> Function(double dx, double dy) _dispatch;

  bool _inFlight = false;
  double _pendingDx = 0.0;
  double _pendingDy = 0.0;
  int _generation = 0;

  bool get isInFlight => _inFlight;
  double get pendingDx => _pendingDx;
  double get pendingDy => _pendingDy;

  void add(double dx, double dy) {
    if (dx == 0.0 && dy == 0.0) return;
    _pendingDx += dx;
    _pendingDy += dy;
    _pump();
  }

  /// Drops any un-dispatched accumulated scroll delta immediately.
  void clear() {
    _generation += 1;
    _pendingDx = 0.0;
    _pendingDy = 0.0;
  }

  void _pump() {
    if (_inFlight) return;
    if (_pendingDx == 0.0 && _pendingDy == 0.0) return;
    final double dx = _pendingDx;
    final double dy = _pendingDy;
    _pendingDx = 0.0;
    _pendingDy = 0.0;
    _inFlight = true;
    final int gen = _generation;
    _dispatch(dx, dy).whenComplete(() {
      _inFlight = false;
      if (gen == _generation && (_pendingDx != 0.0 || _pendingDy != 0.0)) {
        _pump();
      }
    });
  }
}

/// Velocity-based keepalive driver for in-WebView 120 Hz `requestAnimationFrame`
/// scrolling.
///
/// Sends `(vx, vy)` immediately when scrolling starts, changes beyond
/// [velocityEpsilon], or stops (`0, 0`). While held at a steady non-zero tilt,
/// emits a lightweight keepalive pulse every [keepaliveInterval] (~150 ms,
/// ~6.6 calls/s instead of 120/s) so the JS watchdog (~380 ms) stays alive
/// indefinitely during long reads and still auto-stops in `< 400 ms` if Dart
/// ever freezes or navigates away.
class WebViewAnalogVelocityDriver {
  WebViewAnalogVelocityDriver({
    required this.onSend,
    this.keepaliveInterval = const Duration(milliseconds: 150),
    this.velocityEpsilon = 1.5,
  });

  final void Function(double vx, double vy) onSend;
  final Duration keepaliveInterval;
  final double velocityEpsilon;

  Timer? _keepaliveTimer;
  bool _active = false;
  double _targetVx = 0.0;
  double _targetVy = 0.0;
  double _lastSentVx = 0.0;
  double _lastSentVy = 0.0;

  bool get isActive => _active;
  double get targetVx => _targetVx;
  double get targetVy => _targetVy;

  void setVelocity(double vx, double vy) {
    final double safeVx = vx.isFinite ? vx : 0.0;
    final double safeVy = vy.isFinite ? vy : 0.0;
    if (safeVx == 0.0 && safeVy == 0.0) {
      stop();
      return;
    }
    _targetVx = safeVx;
    _targetVy = safeVy;
    final bool shouldSend =
        !_active ||
        (_targetVx - _lastSentVx).abs() >= velocityEpsilon ||
        (_targetVy - _lastSentVy).abs() >= velocityEpsilon;
    if (shouldSend) {
      _active = true;
      _lastSentVx = _targetVx;
      _lastSentVy = _targetVy;
      onSend(_lastSentVx, _lastSentVy);
    }
    _keepaliveTimer ??= Timer.periodic(keepaliveInterval, (_) {
      if (!_active) {
        _keepaliveTimer?.cancel();
        _keepaliveTimer = null;
        return;
      }
      onSend(_targetVx, _targetVy);
    });
  }

  /// Stops immediately (0 ms) and cancels the keepalive timer.
  void stop() {
    _keepaliveTimer?.cancel();
    _keepaliveTimer = null;
    final bool wasActive = _active || _lastSentVx != 0.0 || _lastSentVy != 0.0;
    _active = false;
    _targetVx = 0.0;
    _targetVy = 0.0;
    _lastSentVx = 0.0;
    _lastSentVy = 0.0;
    if (wasActive) {
      onSend(0.0, 0.0);
    }
  }

  void dispose() => stop();
}

/// Decoupled surface interface registered by the EPUB reader so `shortcuts/`
/// never imports `pages/`.
abstract interface class EpubAnalogSurfaceHost {
  bool get isContinuousMode;
  bool get isVerticalWritingMode;
  Rect? viewportRect();
  void scrollContinuousBy(double dx, double dy);
  void setAnalogScrollVelocity(double vx, double vy);
  void resetScrollQueue();
  void lookupAtViewportPoint(Offset logicalPoint);
}

class EpubAnalogSurfaceRegistry {
  EpubAnalogSurfaceRegistry._();

  static EpubAnalogSurfaceHost? _current;
  static EpubAnalogSurfaceHost? get current => _current;

  static void attach(EpubAnalogSurfaceHost host) {
    _current = host;
  }

  static void detach(EpubAnalogSurfaceHost host) {
    if (identical(_current, host)) _current = null;
  }

  static void resetForTest() {
    _current = null;
  }
}

/// Decoupled surface interface registered by the video player so `shortcuts/`
/// never imports `pages/`.
abstract interface class VideoAnalogSurfaceHost {
  /// True only when playback is clean (no popup, sidebar, episode panel, or modal).
  bool get isCleanPlayback;
  void lookupAtViewportPoint(Offset logicalPoint);
}

class VideoAnalogSurfaceRegistry {
  VideoAnalogSurfaceRegistry._();

  static VideoAnalogSurfaceHost? _current;
  static VideoAnalogSurfaceHost? get current => _current;

  static void attach(VideoAnalogSurfaceHost host) {
    _current = host;
  }

  static void detach(VideoAnalogSurfaceHost host) {
    if (identical(_current, host)) _current = null;
  }

  static void resetForTest() {
    _current = null;
  }
}

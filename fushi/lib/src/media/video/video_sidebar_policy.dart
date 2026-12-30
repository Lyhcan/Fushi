import 'dart:async';
import 'dart:math' as math;

/// Edge of the landscape player where the unified push-aside sidebar docks.
enum VideoSidebarSide {
  right('right'),
  left('left');

  const VideoSidebarSide(this.storageValue);

  final String storageValue;
}

/// Parses persisted [VideoSidebarSide] values, defaulting to [VideoSidebarSide.right].
VideoSidebarSide videoSidebarSideFromStorage(String? raw) => switch (raw) {
  'left' => VideoSidebarSide.left,
  _ => VideoSidebarSide.right,
};

/// Which tab opens first when toggling the sidebar via the general entry point.
enum VideoSidebarDefaultTab {
  subtitles('subtitles'),
  lastUsed('last_used');

  const VideoSidebarDefaultTab(this.storageValue);

  final String storageValue;
}

/// Parses persisted [VideoSidebarDefaultTab] values, defaulting to [VideoSidebarDefaultTab.subtitles].
VideoSidebarDefaultTab videoSidebarDefaultTabFromStorage(String? raw) =>
    switch (raw) {
      'last_used' => VideoSidebarDefaultTab.lastUsed,
      _ => VideoSidebarDefaultTab.subtitles,
    };

/// Default delay (seconds) before auto-scroll resumes after manual scrolling.
const int kDefaultVideoSidebarAutoReturnSeconds = 5;

/// Supported `Auto-return after scrolling` preset values (`0` = Off).
const List<int> kVideoSidebarAutoReturnPresetsSeconds = <int>[0, 3, 5, 8, 15];

/// Normalizes persisted or user-supplied auto-return seconds to a valid preset.
///
/// Negative values fall back to [kDefaultVideoSidebarAutoReturnSeconds].
/// Exact supported values pass through; other positive values snap to the
/// nearest positive preset (`3`, `5`, `8`, or `15`).
int normalizeVideoSidebarAutoReturnSeconds(int raw) {
  if (raw == 0) return 0;
  if (raw < 0) return kDefaultVideoSidebarAutoReturnSeconds;
  if (kVideoSidebarAutoReturnPresetsSeconds.contains(raw)) return raw;
  int best = kDefaultVideoSidebarAutoReturnSeconds;
  int bestDist = (raw - best).abs();
  for (final int preset in kVideoSidebarAutoReturnPresetsSeconds) {
    if (preset <= 0) continue;
    final int dist = (raw - preset).abs();
    if (dist < bestDist) {
      best = preset;
      bestDist = dist;
    }
  }
  return best;
}

/// Resolves which sidebar tab name should open for the general sidebar toggle.
///
/// In [VideoSidebarDefaultTab.lastUsed] mode, returns [lastTabName] when it is
/// present in [availableTabNames]; otherwise falls back to `'subtitles'` (or
/// the first available tab if `'subtitles'` is absent).
String resolveDefaultSidebarTabName({
  required VideoSidebarDefaultTab mode,
  required String? lastTabName,
  required List<String> availableTabNames,
}) {
  if (availableTabNames.isEmpty) return 'subtitles';
  if (mode == VideoSidebarDefaultTab.lastUsed &&
      lastTabName != null &&
      availableTabNames.contains(lastTabName)) {
    return lastTabName;
  }
  if (availableTabNames.contains('subtitles')) return 'subtitles';
  return availableTabNames.first;
}

/// Pure-Dart physics constants and helpers for Flow-Tube-style sidebar
/// swipe-to-dismiss and resize-handle over-drag.
abstract final class VideoSidebarSwipePhysics {
  /// Fraction of sidebar width dragged outward that commits to dismissing.
  static const double kDismissDistanceFraction = 0.36;

  /// Outward fling velocity (dp/s) that commits to dismissing regardless of distance.
  static const double kDismissFlingVelocityDpPerSec = 380.0;

  /// Outward drag past `minPanelWidth` (dp) that dismisses when using touch/stylus.
  static const double kResizeOverdragDismissTouchDp = 64.0;

  /// Outward drag past `minPanelWidth` (dp) that dismisses when using a mouse.
  static const double kResizeOverdragDismissMouseDp = 96.0;

  /// Minimum guard band (dp) along the outer screen edge to protect system back gestures.
  static const double kMinOuterEdgeGuardDp = 16.0;

  /// Converts horizontal delta/velocity to outward direction (`+` = toward closing).
  static double outwardDelta(double dx, VideoSidebarSide side) =>
      side == VideoSidebarSide.right ? dx : -dx;

  /// Whether [globalX] lies inside the protected outer system-gesture band for [side].
  static bool isInOuterSystemEdge({
    required double globalX,
    required double screenWidth,
    required VideoSidebarSide side,
    required double outerSystemEdgeInset,
  }) {
    final double guard = math.max(kMinOuterEdgeGuardDp, outerSystemEdgeInset);
    return switch (side) {
      VideoSidebarSide.right => globalX > screenWidth - guard,
      VideoSidebarSide.left => globalX < guard,
    };
  }

  /// Whether releasing an interactive body swipe should close the sidebar.
  static bool shouldDismissByDrag({
    required double dismissedFraction,
    required double outwardVelocityDpPerSec,
  }) =>
      dismissedFraction >= kDismissDistanceFraction ||
      outwardVelocityDpPerSec >= kDismissFlingVelocityDpPerSec;

  /// Whether releasing a resize-handle over-drag past `minPanelWidth` should close.
  static bool shouldDismissByResizeOverdrag({
    required double overdragDp,
    required double outwardVelocityDpPerSec,
    required bool isTouch,
  }) {
    final double threshold = isTouch
        ? kResizeOverdragDismissTouchDp
        : kResizeOverdragDismissMouseDp;
    return overdragDp >= threshold ||
        (overdragDp > 0 &&
            outwardVelocityDpPerSec >= kDismissFlingVelocityDpPerSec);
  }
}

/// Phase of smart auto-scroll inside the subtitle jump list.
enum VideoSidebarAutoReturnPhase { following, manualPaused }

/// Snapshot of every condition that governs whether `Auto-return` may count down
/// and whether the `"Back to current"` pill may be displayed.
class VideoSidebarAutoReturnGuards {
  const VideoSidebarAutoReturnGuards({
    this.autoScrollEnabled = true,
    this.autoReturnSeconds = kDefaultVideoSidebarAutoReturnSeconds,
    this.isPlaying = false,
    this.lookupOpen = false,
    this.searchOpen = false,
    this.isSubtitlesTabActive = true,
    this.isAllFilter = true,
    this.userTouchingList = false,
    this.rowMenuOrEditOpen = false,
    this.gamepadBrowsing = false,
  });

  /// Master user toggle for subtitle list auto-scroll.
  ///
  /// When `false`, auto-return stays completely inactive and the `"Back to current"`
  /// pill never appears.
  final bool autoScrollEnabled;

  /// Delay in seconds before auto-returning (`0` = Off / manual only).
  final int autoReturnSeconds;

  final bool isPlaying;
  final bool lookupOpen;
  final bool searchOpen;
  final bool isSubtitlesTabActive;
  final bool isAllFilter;
  final bool userTouchingList;
  final bool rowMenuOrEditOpen;
  final bool gamepadBrowsing;

  /// Whether the auto-return countdown timer is allowed to run right now.
  bool get canRunAutoReturnTimer =>
      autoScrollEnabled &&
      autoReturnSeconds > 0 &&
      isPlaying &&
      !lookupOpen &&
      !searchOpen &&
      isSubtitlesTabActive &&
      isAllFilter &&
      !userTouchingList &&
      !rowMenuOrEditOpen &&
      !gamepadBrowsing;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is VideoSidebarAutoReturnGuards &&
        other.autoScrollEnabled == autoScrollEnabled &&
        other.autoReturnSeconds == autoReturnSeconds &&
        other.isPlaying == isPlaying &&
        other.lookupOpen == lookupOpen &&
        other.searchOpen == searchOpen &&
        other.isSubtitlesTabActive == isSubtitlesTabActive &&
        other.isAllFilter == isAllFilter &&
        other.userTouchingList == userTouchingList &&
        other.rowMenuOrEditOpen == rowMenuOrEditOpen &&
        other.gamepadBrowsing == gamepadBrowsing;
  }

  @override
  int get hashCode => Object.hash(
    autoScrollEnabled,
    autoReturnSeconds,
    isPlaying,
    lookupOpen,
    searchOpen,
    isSubtitlesTabActive,
    isAllFilter,
    userTouchingList,
    rowMenuOrEditOpen,
    gamepadBrowsing,
  );
}

/// Callback that schedules a one-shot callback and returns its cancel function.
typedef VideoSidebarCancelTimer = void Function();
typedef VideoSidebarTimerScheduler =
    VideoSidebarCancelTimer Function(Duration delay, void Function() onFire);

VideoSidebarCancelTimer _defaultTimerScheduler(
  Duration delay,
  void Function() onFire,
) {
  final Timer timer = Timer(delay, onFire);
  return timer.cancel;
}

/// Pure-Dart state machine coordinating smart subtitle auto-scroll and
/// configurable `Auto-return`.
class VideoSidebarAutoReturnController {
  VideoSidebarAutoReturnController({
    required this.onReturnToCurrent,
    this.onChanged,
    VideoSidebarAutoReturnGuards initialGuards =
        const VideoSidebarAutoReturnGuards(),
    VideoSidebarTimerScheduler? scheduleTimer,
  }) : _guards = initialGuards,
       _scheduleTimer = scheduleTimer ?? _defaultTimerScheduler;

  /// Invoked when auto-return fires or when the user taps `"Back to current"`.
  final void Function() onReturnToCurrent;

  /// Optional listener invoked whenever [phase] or [showBackToCurrentPill] changes.
  final void Function()? onChanged;

  final VideoSidebarTimerScheduler _scheduleTimer;

  VideoSidebarAutoReturnGuards _guards;
  VideoSidebarAutoReturnPhase _phase = VideoSidebarAutoReturnPhase.following;
  VideoSidebarCancelTimer? _cancelTimer;
  int _timerGeneration = 0;
  bool _disposed = false;

  VideoSidebarAutoReturnGuards get guards => _guards;

  VideoSidebarAutoReturnPhase get phase => _phase;

  bool get isFollowing => _phase == VideoSidebarAutoReturnPhase.following;

  bool get isManualPaused => _phase == VideoSidebarAutoReturnPhase.manualPaused;

  /// Whether a timer is currently armed (useful for deterministic unit tests).
  bool get hasActiveTimer => _cancelTimer != null;

  /// Whether the floating `"Back to current"` pill should be visible.
  ///
  /// Strictly hidden whenever the user disabled auto-scroll, switched away from
  /// `Subtitles`, switched to `Favorites`, or opened search.
  bool get showBackToCurrentPill =>
      _phase == VideoSidebarAutoReturnPhase.manualPaused &&
      _guards.autoScrollEnabled &&
      _guards.isSubtitlesTabActive &&
      _guards.isAllFilter &&
      !_guards.searchOpen;

  /// Updates the active guard snapshot, canceling or cleanly restarting the
  /// countdown timer as conditions flip.
  void updateGuards(VideoSidebarAutoReturnGuards next) {
    if (_disposed) return;
    final VideoSidebarAutoReturnGuards prev = _guards;
    final bool prevPill = showBackToCurrentPill;
    _guards = next;

    if (!next.autoScrollEnabled) {
      _cancelActiveTimer();
      _phase = VideoSidebarAutoReturnPhase.following;
      if (prevPill != showBackToCurrentPill) _notifyChanged();
      return;
    }

    if (!prev.autoScrollEnabled && next.autoScrollEnabled) {
      _cancelActiveTimer();
      _phase = VideoSidebarAutoReturnPhase.following;
      if (prevPill != showBackToCurrentPill) _notifyChanged();
      return;
    }

    if (_phase == VideoSidebarAutoReturnPhase.manualPaused) {
      if (!next.canRunAutoReturnTimer) {
        _cancelActiveTimer();
      } else if (_cancelTimer == null ||
          next.autoReturnSeconds != prev.autoReturnSeconds) {
        _armTimer();
      }
    }

    if (prevPill != showBackToCurrentPill) {
      _notifyChanged();
    }
  }

  /// Records deliberate manual scrolling by the user.
  ///
  /// Enters [VideoSidebarAutoReturnPhase.manualPaused] immediately (so upcoming
  /// subtitle changes do not yank the list) and starts/resets the auto-return
  /// timer when all guards allow it.
  void onManualScrollActivity() {
    if (_disposed) return;
    if (!_guards.autoScrollEnabled ||
        !_guards.isSubtitlesTabActive ||
        !_guards.isAllFilter) {
      return;
    }
    final bool prevPill = showBackToCurrentPill;
    final VideoSidebarAutoReturnPhase prevPhase = _phase;
    _phase = VideoSidebarAutoReturnPhase.manualPaused;
    if (_guards.canRunAutoReturnTimer) {
      _armTimer();
    } else {
      _cancelActiveTimer();
    }
    if (prevPhase != _phase || prevPill != showBackToCurrentPill) {
      _notifyChanged();
    }
  }

  /// Called when the user taps a subtitle row to seek the video directly.
  ///
  /// Resumes [VideoSidebarAutoReturnPhase.following] immediately and hides the
  /// `"Back to current"` pill without triggering an extra scroll callback.
  void onUserSeekTap() {
    if (_disposed) return;
    _cancelActiveTimer();
    final bool prevPill = showBackToCurrentPill;
    final VideoSidebarAutoReturnPhase prevPhase = _phase;
    _phase = VideoSidebarAutoReturnPhase.following;
    if (prevPhase != _phase || prevPill != showBackToCurrentPill) {
      _notifyChanged();
    }
  }

  /// Called when the user taps the `"Back to current"` pill.
  void returnNow() {
    if (_disposed) return;
    _cancelActiveTimer();
    final bool prevPill = showBackToCurrentPill;
    final VideoSidebarAutoReturnPhase prevPhase = _phase;
    _phase = VideoSidebarAutoReturnPhase.following;
    if (prevPhase != _phase || prevPill != showBackToCurrentPill) {
      _notifyChanged();
    }
    onReturnToCurrent();
  }

  void _armTimer() {
    _cancelActiveTimer();
    if (!_guards.canRunAutoReturnTimer) return;
    final int gen = ++_timerGeneration;
    _cancelTimer = _scheduleTimer(
      Duration(seconds: _guards.autoReturnSeconds),
      () {
        if (_disposed || gen != _timerGeneration) return;
        _cancelTimer = null;
        if (_phase != VideoSidebarAutoReturnPhase.manualPaused ||
            !_guards.canRunAutoReturnTimer) {
          return;
        }
        final bool prevPill = showBackToCurrentPill;
        _phase = VideoSidebarAutoReturnPhase.following;
        if (prevPill != showBackToCurrentPill) {
          _notifyChanged();
        }
        onReturnToCurrent();
      },
    );
  }

  void _cancelActiveTimer() {
    _timerGeneration++;
    final VideoSidebarCancelTimer? cancel = _cancelTimer;
    _cancelTimer = null;
    cancel?.call();
  }

  void _notifyChanged() {
    onChanged?.call();
  }

  void dispose() {
    _disposed = true;
    _cancelActiveTimer();
  }
}

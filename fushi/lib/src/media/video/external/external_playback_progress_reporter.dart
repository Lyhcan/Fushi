import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart'
    show ValueListenable, ValueNotifier, kIsWeb;
import 'package:flutter/services.dart';
import 'package:fushi/src/utils/misc/channel_constants.dart';

/// Event names mandated by External Playback Progress Sync Contract v1.
abstract final class ExternalPlaybackSyncEvent {
  static const String checkpoint = 'checkpoint';
  static const String pause = 'pause';
  static const String exit = 'exit';
  static const String switchVideo = 'switch';
  static const String completed = 'completed';
  static const String discard = 'discard';

  static bool isFinalEvent(String event) =>
      event == exit ||
      event == switchVideo ||
      event == completed ||
      event == discard;
}

/// Normalized payload passed from Dart to Android `ExternalVideoChannel`.
class ExternalPlaybackSyncPayload {
  const ExternalPlaybackSyncPayload({
    required this.sessionId,
    required this.videoId,
    required this.positionMs,
    required this.durationMs,
    required this.watchedRatio,
    required this.completed,
    required this.event,
    required this.isFinal,
    required this.canonicalUrl,
    required this.watchedMs,
    this.title,
    this.channel,
    this.thumbnailUrl,
  });

  final String sessionId;
  final String videoId;
  final int positionMs;
  final int durationMs;
  final double watchedRatio;
  final bool completed;
  final String event;
  final bool isFinal;
  final String canonicalUrl;
  final int watchedMs;
  final String? title;
  final String? channel;
  final String? thumbnailUrl;

  Map<String, Object?> toChannelMap() => <String, Object?>{
    'sessionId': sessionId,
    'videoId': videoId,
    'positionMs': positionMs,
    'durationMs': durationMs,
    'watchedRatio': watchedRatio,
    'completed': completed,
    'event': event,
    'isFinal': isFinal,
    'canonicalUrl': canonicalUrl,
    'watchedMs': watchedMs,
    if (title != null && title!.trim().isNotEmpty) 'title': title!.trim(),
    if (channel != null && channel!.trim().isNotEmpty)
      'channel': channel!.trim(),
    if (thumbnailUrl != null && thumbnailUrl!.trim().isNotEmpty)
      'thumbnailUrl': thumbnailUrl!.trim(),
  };
}

/// Transport sink for external playback progress sync events.
abstract interface class ExternalPlaybackSyncSink {
  /// Dispatches a progress event synchronously (fire-and-forget).
  void emit(ExternalPlaybackSyncPayload payload);

  /// Removes the session from native in-memory storage.
  void disposeSession(String sessionId);
}

/// Default Android `MethodChannel` sink for `app.fushi.reader/external_video`.
class MethodChannelExternalPlaybackSyncSink
    implements ExternalPlaybackSyncSink {
  MethodChannelExternalPlaybackSyncSink({MethodChannel? channel})
    : _channel = channel ?? FushiChannels.externalVideo,
      _forceEnabled = channel != null;

  static const String _methodEmitProgress = 'emitPlaybackProgress';
  static const String _methodDisposeSync = 'disposePlaybackSyncSession';

  final MethodChannel _channel;
  final bool _forceEnabled;

  bool get _enabled => _forceEnabled || (!kIsWeb && Platform.isAndroid);

  @override
  void emit(ExternalPlaybackSyncPayload payload) {
    if (!_enabled) return;
    unawaited(
      _channel
          .invokeMethod<bool>(_methodEmitProgress, payload.toChannelMap())
          .catchError((Object _) => false),
    );
  }

  @override
  void disposeSession(String sessionId) {
    if (!_enabled) return;
    final String clean = sessionId.trim();
    if (clean.isEmpty) return;
    unawaited(
      _channel
          .invokeMethod<void>(_methodDisposeSync, <String, Object?>{
            'sessionId': clean,
          })
          .catchError((Object _) {}),
    );
  }
}

/// Fire-and-forget helper for cancelling an unused native sync session before
/// `VideoFushiPage` mounts (e.g., cancelled during loading or duplicate video).
void disposeExternalPlaybackSyncSession(
  String? sessionId, {
  MethodChannel? channel,
}) {
  if (sessionId == null || sessionId.trim().isEmpty) return;
  MethodChannelExternalPlaybackSyncSink(
    channel: channel,
  ).disposeSession(sessionId);
}

/// Pure, unit-testable state machine for one-way external playback progress sync
/// (`Fushi -> External Clients`, Contract v1).
///
/// Key guarantees:
/// - `watchedMs` accumulates real elapsed clock time strictly while actively
///   playing and not buffering (buffering, pauses, and seeks never inflate
///   `watchedMs`).
/// - Active playback emits `"checkpoint"` every [checkpointInterval] (30 s).
/// - `"pause"` is deduplicated, skipped during buffering, and requires at least
///   [minPauseWatchedMs] (3 s) of real watched time; PiP and background audio
///   keep the session open.
/// - `"completed"` fires once at `>= 90%` or explicit EOF.
/// - `"exit"` / `"switch"` fire synchronously (zero `await`).
/// - `"discard"` is idempotent: silent if nothing was emitted yet, single final
///   `"discard"` event if at least one event was already emitted.
/// - [dispose] cancels timers, clears native session, and disposes
///   [discardedListenable] (zero listener leaks).
class ExternalPlaybackProgressReporter {
  ExternalPlaybackProgressReporter({
    required this.sessionId,
    required this.videoId,
    required ExternalPlaybackSyncSink sink,
    String? canonicalUrl,
    this.title,
    this.channel,
    this.thumbnailUrl,
    this.checkpointInterval = const Duration(seconds: 30),
    DateTime Function()? now,
    Timer Function(Duration duration, void Function() callback)? createTimer,
  }) : _sink = sink,
       _canonicalUrl = (canonicalUrl != null && canonicalUrl.trim().isNotEmpty)
           ? canonicalUrl.trim()
           : 'https://www.youtube.com/watch?v=$videoId',
       _now = now ?? DateTime.now,
       _createTimer = createTimer ?? Timer.new,
       _remainingCheckpointMs = checkpointInterval.inMilliseconds;

  static const double completionRatioThreshold = 0.90;
  static const int minPauseWatchedMs = 3000;

  final String sessionId;
  final String videoId;
  final String? title;
  final String? channel;
  final String? thumbnailUrl;
  final Duration checkpointInterval;

  final ExternalPlaybackSyncSink _sink;
  final String _canonicalUrl;
  final DateTime Function() _now;
  final Timer Function(Duration duration, void Function() callback)
  _createTimer;
  final ValueNotifier<bool> _discardedNotifier = ValueNotifier<bool>(false);

  bool _isPlaying = false;
  DateTime? _playingSince;
  int _accumulatedWatchedMs = 0;
  int _lastPositionMs = 0;
  int _lastDurationMs = 0;

  int _remainingCheckpointMs;
  Timer? _checkpointTimer;

  bool _emittedAnyEvent = false;
  bool _completedEmitted = false;
  bool _pauseEmittedWhilePaused = false;
  bool _hasUnreportedPlayback = false;
  bool _exitEmittedSinceLastPlay = false;
  bool _switched = false;
  bool _discarded = false;
  bool _disposed = false;

  /// Reactive flag indicating whether the user skipped sync for this session.
  /// Disposed automatically when [dispose] is called.
  ValueListenable<bool> get discardedListenable => _discardedNotifier;

  bool get isDiscarded => _discarded;

  bool get emittedAnyEvent => _emittedAnyEvent;

  int get watchedMs {
    int total = _accumulatedWatchedMs;
    final DateTime? since = _playingSince;
    if (_isPlaying && since != null) {
      final int elapsed = _now().difference(since).inMilliseconds;
      if (elapsed > 0) total += elapsed;
    }
    return total;
  }

  /// Processes a live playback snapshot from the player controller.
  void onPlaybackUpdate({
    required bool isPlaying,
    required int positionMs,
    required int durationMs,
    bool isBuffering = false,
  }) {
    if (_discarded || _switched || _disposed) return;

    _updatePositionAndDuration(positionMs, durationMs);
    final bool wasPlaying = _isPlaying;
    final bool activelyPlaying = isPlaying && !isBuffering;

    if (activelyPlaying) {
      if (!wasPlaying) {
        _isPlaying = true;
        _hasUnreportedPlayback = true;
        _exitEmittedSinceLastPlay = false;
        _pauseEmittedWhilePaused = false;
        _playingSince = _now();
        _scheduleCheckpointTimer();
      }
      _checkThresholdCompletion();
      return;
    }

    if (wasPlaying) {
      _pauseClockAndTimer();
    }
    _checkThresholdCompletion();
    if (!isPlaying &&
        !isBuffering &&
        _hasUnreportedPlayback &&
        !_pauseEmittedWhilePaused &&
        !_completedEmitted &&
        watchedMs >= minPauseWatchedMs) {
      _hasUnreportedPlayback = false;
      _pauseEmittedWhilePaused = true;
      _emit(ExternalPlaybackSyncEvent.pause);
    }
  }

  /// Marks the video as completed due to player EOF.
  void onCompleted({required int positionMs, required int durationMs}) {
    if (_discarded || _switched || _disposed) return;
    _updatePositionAndDuration(positionMs, durationMs);
    if (_isPlaying) {
      _pauseClockAndTimer();
    }
    if (_completedEmitted) return;
    _completedEmitted = true;
    _hasUnreportedPlayback = false;
    _pauseEmittedWhilePaused = true;
    _emit(ExternalPlaybackSyncEvent.completed, forceCompleted: true);
  }

  /// Handles Android `paused` / `onStop()` lifecycle transition.
  ///
  /// When [continuingInPipOrBackgroundAudio] is `true`, the session stays open
  /// and checkpoints keep running.
  void onBackgroundStop({
    required int positionMs,
    required int durationMs,
    required bool continuingInPipOrBackgroundAudio,
  }) {
    if (_discarded || _switched || _disposed) return;
    if (continuingInPipOrBackgroundAudio) return;
    _updatePositionAndDuration(positionMs, durationMs);
    if (_isPlaying) {
      _pauseClockAndTimer();
    }
    _checkThresholdCompletion();
    if (_pauseEmittedWhilePaused ||
        _completedEmitted ||
        watchedMs < minPauseWatchedMs) {
      return;
    }
    _hasUnreportedPlayback = false;
    _pauseEmittedWhilePaused = true;
    _emit(ExternalPlaybackSyncEvent.pause);
  }

  /// Synchronously emits `"exit"` (`is_final = true`) without awaiting.
  ///
  /// Keeps the native session available per Contract v1 §3.2 in case the
  /// player stays loaded and resumes playback later.
  void emitExit({int? positionMs, int? durationMs}) {
    if (_discarded || _switched || _disposed || _exitEmittedSinceLastPlay) {
      return;
    }
    _updateOptionalPositionAndDuration(positionMs, durationMs);
    if (_isPlaying) {
      _pauseClockAndTimer();
    }
    _hasUnreportedPlayback = false;
    _exitEmittedSinceLastPlay = true;
    _pauseEmittedWhilePaused = true;
    _emit(ExternalPlaybackSyncEvent.exit);
  }

  /// Synchronously emits `"switch"` (`is_final = true`) and terminates the session.
  void emitSwitch({int? positionMs, int? durationMs}) {
    if (_discarded || _switched || _disposed) return;
    _updateOptionalPositionAndDuration(positionMs, durationMs);
    if (_isPlaying) {
      _pauseClockAndTimer();
    }
    _hasUnreportedPlayback = false;
    _switched = true;
    _emit(ExternalPlaybackSyncEvent.switchVideo);
  }

  /// Idempotently skips sync for this video session.
  ///
  /// If no event was emitted yet, disposes the native session silently without
  /// waking the external client. Otherwise emits `"discard"` (`is_final = true`)
  /// exactly once. Returns `true` when this call transitioned to discarded.
  bool discard({int? positionMs, int? durationMs}) {
    if (_discarded || _switched || _disposed) return false;
    _updateOptionalPositionAndDuration(positionMs, durationMs);
    if (_isPlaying) {
      _pauseClockAndTimer();
    }
    _hasUnreportedPlayback = false;
    _discarded = true;
    _discardedNotifier.value = true;
    if (!_emittedAnyEvent) {
      _sink.disposeSession(sessionId);
    } else {
      _emit(ExternalPlaybackSyncEvent.discard);
    }
    return true;
  }

  /// Cancels active timers, clears the native session, and disposes
  /// [discardedListenable]. Safe to call multiple times.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_isPlaying) {
      _pauseClockAndTimer();
    } else {
      _cancelCheckpointTimer();
    }
    _sink.disposeSession(sessionId);
    _discardedNotifier.dispose();
  }

  void _checkThresholdCompletion() {
    if (_completedEmitted || _lastDurationMs <= 0) return;
    final double ratio = (_lastPositionMs / _lastDurationMs).clamp(0.0, 1.0);
    if (ratio < completionRatioThreshold) return;
    if (_isPlaying) {
      _flushElapsedPlayingTime(reanchor: true);
    }
    _completedEmitted = true;
    _hasUnreportedPlayback = false;
    _emit(ExternalPlaybackSyncEvent.completed, forceCompleted: true);
  }

  void _onCheckpointTimerFired() {
    _checkpointTimer = null;
    if (_discarded || _switched || _disposed || !_isPlaying) return;
    _flushElapsedPlayingTime(reanchor: true);
    _remainingCheckpointMs = checkpointInterval.inMilliseconds;
    _emit(ExternalPlaybackSyncEvent.checkpoint);
    if (!_discarded && !_switched && !_disposed && _isPlaying) {
      _scheduleCheckpointTimer();
    }
  }

  void _scheduleCheckpointTimer() {
    _cancelCheckpointTimer();
    final int intervalMs = checkpointInterval.inMilliseconds;
    if (intervalMs <= 0) return;
    final int delayMs = _remainingCheckpointMs <= 0
        ? intervalMs
        : _remainingCheckpointMs.clamp(1, intervalMs);
    _checkpointTimer = _createTimer(
      Duration(milliseconds: delayMs),
      _onCheckpointTimerFired,
    );
  }

  void _cancelCheckpointTimer() {
    _checkpointTimer?.cancel();
    _checkpointTimer = null;
  }

  void _pauseClockAndTimer() {
    final int elapsedMs = _flushElapsedPlayingTime(reanchor: false);
    _isPlaying = false;
    _playingSince = null;
    _cancelCheckpointTimer();
    if (elapsedMs > 0) {
      final int intervalMs = checkpointInterval.inMilliseconds;
      _remainingCheckpointMs = (_remainingCheckpointMs - elapsedMs).clamp(
        0,
        intervalMs,
      );
      if (_remainingCheckpointMs == 0) {
        _remainingCheckpointMs = intervalMs;
      }
    }
  }

  int _flushElapsedPlayingTime({required bool reanchor}) {
    final DateTime? since = _playingSince;
    if (since == null) return 0;
    final DateTime current = _now();
    final int elapsed = current.difference(since).inMilliseconds;
    if (elapsed > 0) {
      _accumulatedWatchedMs += elapsed;
    }
    _playingSince = reanchor ? current : null;
    return elapsed > 0 ? elapsed : 0;
  }

  void _updateOptionalPositionAndDuration(int? positionMs, int? durationMs) {
    _updatePositionAndDuration(
      positionMs ?? _lastPositionMs,
      durationMs ?? _lastDurationMs,
    );
  }

  void _updatePositionAndDuration(int positionMs, int durationMs) {
    _lastPositionMs = positionMs < 0 ? 0 : positionMs;
    _lastDurationMs = durationMs < 0 ? 0 : durationMs;
  }

  void _emit(String event, {bool forceCompleted = false}) {
    final int duration = _lastDurationMs < 0 ? 0 : _lastDurationMs;
    final int position = _lastPositionMs < 0 ? 0 : _lastPositionMs;
    final double ratio = duration <= 0
        ? 0.0
        : (position / duration).clamp(0.0, 1.0);
    final bool completed =
        forceCompleted ||
        event == ExternalPlaybackSyncEvent.completed ||
        (duration > 0 && ratio >= completionRatioThreshold);
    final ExternalPlaybackSyncPayload payload = ExternalPlaybackSyncPayload(
      sessionId: sessionId,
      videoId: videoId,
      positionMs: position,
      durationMs: duration,
      watchedRatio: ratio,
      completed: completed,
      event: event,
      isFinal: ExternalPlaybackSyncEvent.isFinalEvent(event),
      canonicalUrl: _canonicalUrl,
      watchedMs: watchedMs,
      title: title,
      channel: channel,
      thumbnailUrl: thumbnailUrl,
    );
    _emittedAnyEvent = true;
    _sink.emit(payload);
  }
}

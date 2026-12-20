/// Throttles playback progress on its way to the Stremio library.
///
/// The player page reports its position about once a second. Forwarding every
/// tick to the Stremio core would be wasteful and, with the core's own
/// persistence and account sync behind it, abusive towards the user's account.
/// This reporter:
///
/// * sends the first sample for an item at once, then at most one sample per
///   [interval] while playing;
/// * never overlaps two sends (a tick that arrives while one is in flight is
///   dropped; the next tick after [interval] carries the newest position);
/// * on [flush] (pause, stop, episode change, dispose) waits for the send in
///   flight and then writes the latest position unconditionally, so the final
///   position is never lost to throttling;
/// * never sends without a known positive duration (the core needs it to
///   compute "watched") and clamps the position into `[0, duration]`.
///
/// Pure Dart: the transport is injected, so it can be tested with a fake clock.
library;

import 'dart:async';

/// One position sample for a playable item.
final class StremioProgressSample {
  const StremioProgressSample({
    required this.id,
    required this.positionMs,
    required this.durationMs,
  });

  /// Opaque key chosen by the caller (the player's remote video id).
  final String id;
  final int positionMs;
  final int durationMs;
}

/// Delivers [sample]; [flush] is true for pause / stop / dispose writes.
typedef StremioProgressSend =
    Future<void> Function(StremioProgressSample sample, {required bool flush});

class StremioProgressReporter {
  StremioProgressReporter({
    required StremioProgressSend send,
    this.interval = const Duration(seconds: 15),
    DateTime Function()? now,
    void Function(Object error, StackTrace stack)? onError,
  }) : _send = send,
       _now = now ?? DateTime.now,
       _onError = onError;

  final StremioProgressSend _send;
  final DateTime Function() _now;
  final void Function(Object error, StackTrace stack)? _onError;

  /// Minimum spacing between two non-flush sends of the same item.
  final Duration interval;

  final Map<String, _Track> _tracks = <String, _Track>{};

  /// Records the media duration the player reported for [id]. Samples are not
  /// sent until a positive duration is known.
  void noteDuration(String id, int durationMs) {
    if (durationMs <= 0) return;
    _track(id).durationMs = durationMs;
  }

  /// Records a periodic position tick; sends when the throttle allows, or
  /// immediately on the first tick crossing the 90% watched threshold.
  void note(String id, int positionMs) {
    final _Track track = _track(id);
    track.positionMs = positionMs < 0 ? 0 : positionMs;
    if (track.durationMs <= 0) return;
    final bool reachedWatched =
        track.positionMs! * 100 >= track.durationMs * 90;
    if (reachedWatched && !track.crossedWatchedThreshold) {
      track.crossedWatchedThreshold = true;
      unawaited(_dispatch(track, flush: true));
      return;
    }
    if (!reachedWatched && track.crossedWatchedThreshold) {
      // User rewound below 90%; allow a subsequent crossing to flush at once.
      track.crossedWatchedThreshold = false;
    }
    final DateTime? last = track.lastSentAt;
    if (last != null && _now().difference(last) < interval) return;
    unawaited(_dispatch(track, flush: false));
  }

  /// Writes the latest known position for [id] now (pause, stop, episode
  /// change). [positionMs] overrides the last tick when the caller knows better
  /// (the stop report carries the final position).
  Future<void> flush(String id, {int? positionMs}) async {
    final _Track? track = _tracks[id];
    if (track == null) return;
    if (positionMs != null) {
      track.positionMs = positionMs < 0 ? 0 : positionMs;
    }
    if (track.durationMs <= 0 || track.positionMs == null) return;
    await _dispatch(track, flush: true);
  }

  /// Detach before awaiting so a subsequent episode or disposal never sends
  /// an older episode's position back over the newest checkpoint.
  Future<void> stop(String id, int positionMs) async {
    final _Track? track = _tracks.remove(id);
    if (track == null || track.durationMs <= 0) return;
    track.positionMs = positionMs < 0 ? 0 : positionMs;
    await _dispatch(track, flush: true);
  }

  /// Flushes every item that has a position, then forgets them.
  Future<void> flushAll() async {
    for (final String id in List<String>.of(_tracks.keys)) {
      await flush(id);
    }
    _tracks.clear();
  }

  /// Drops the state of [id] (a new playback session of the same id starts
  /// from a clean throttle).
  void reset(String id) {
    final int? duration = _tracks.remove(id)?.durationMs;
    if (duration != null) noteDuration(id, duration);
  }

  _Track _track(String id) => _tracks.putIfAbsent(id, () => _Track(id));

  Future<void> _dispatch(_Track track, {required bool flush}) async {
    if (!flush && track.inFlight != null) return;
    // A flush must carry the newest position: let any running send finish
    // (looping, because a tick may start a new one meanwhile), then send.
    while (track.inFlight != null) {
      await track.inFlight;
    }
    final Completer<void> done = Completer<void>();
    track.inFlight = done.future;
    track.lastSentAt = _now();
    final int duration = track.durationMs;
    final int rawPosition = track.positionMs ?? 0;
    final StremioProgressSample sample = StremioProgressSample(
      id: track.id,
      positionMs: rawPosition > duration ? duration : rawPosition,
      durationMs: duration,
    );
    try {
      await _send(sample, flush: flush);
    } on Object catch (error, stack) {
      _onError?.call(error, stack);
    } finally {
      track.inFlight = null;
      done.complete();
    }
  }
}

final class _Track {
  _Track(this.id);

  final String id;
  int durationMs = 0;
  int? positionMs;
  DateTime? lastSentAt;
  bool crossedWatchedThreshold = false;
  Future<void>? inFlight;
}

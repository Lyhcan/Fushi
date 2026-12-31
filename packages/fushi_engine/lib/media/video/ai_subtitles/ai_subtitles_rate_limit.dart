/// Pure Dart cancellation token, `Retry-After` / Groq wait-time parser, and
/// shared cancelable rate-limit gate for AI subtitle requests.
library;

import 'dart:async';
import 'dart:io' show HttpDate;

const int kAiMaxParsedRetryAfterSeconds = 86400 * 7;

final RegExp _kRetryPhrasePattern = RegExp(
  r'''(?:try\s+again\s+in|retry[- ]after|retry\s+in|please\s+wait(?:\s+for)?|wait(?:\s+for)?)\s*:?\s*((?:\.\d|[^\r\n.;,!?"']){1,64})''',
  caseSensitive: false,
);
final RegExp _kDurationTokenPattern = RegExp(
  r'(\d+(?:\.\d+)?)\s*([a-z]+)',
  caseSensitive: false,
);

/// Thrown when an AI subtitle operation is cancelled via [AiCancellationToken].
class AiCancelledException implements Exception {
  const AiCancelledException([this.message = 'Cancelled']);

  final String message;

  @override
  String toString() => 'AiCancelledException: $message';
}

/// Instant, leak-free cancellation signal shared across HTTP requests and
/// rate-limit countdowns.
class AiCancellationToken {
  bool _cancelled = false;
  final Completer<void> _completer = Completer<void>();
  final Set<void Function()> _listeners = <void Function()>{};

  bool get isCancelled => _cancelled;

  Future<void> get cancelled => _completer.future;

  void throwIfCancelled() {
    if (_cancelled) throw const AiCancelledException();
  }

  /// Registers [callback] to run immediately on cancellation (or synchronously
  /// if already cancelled). Returns an unsubscribe function.
  void Function() onCancel(void Function() callback) {
    if (_cancelled) {
      callback();
      return () {};
    }
    _listeners.add(callback);
    return () {
      _listeners.remove(callback);
    };
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    if (!_completer.isCompleted) {
      _completer.complete();
    }
    final List<void Function()> snapshot = _listeners.toList();
    _listeners.clear();
    for (final void Function() listener in snapshot) {
      listener();
    }
  }
}

/// Parses wait seconds from HTTP `Retry-After` (numeric or RFC 7231 date) or
/// Groq-style body hints such as `"try again in 1m12.5s"` or `"try again in 45s"`.
int? parseRateLimitWaitSeconds(
  Map<String, String> headers,
  String body, {
  DateTime? now,
}) {
  final DateTime referenceNow = (now ?? DateTime.now()).toUtc();
  String? rawRetryAfter;
  for (final MapEntry<String, String> entry in headers.entries) {
    if (entry.key.toLowerCase() == 'retry-after') {
      rawRetryAfter = entry.value;
      break;
    }
  }

  if (rawRetryAfter != null) {
    final String trimmed = rawRetryAfter.trim();
    if (trimmed.isNotEmpty) {
      final double? numeric = double.tryParse(trimmed);
      if (numeric != null && numeric.isFinite && numeric >= 0) {
        final int rounded = numeric.ceil();
        return rounded.clamp(1, kAiMaxParsedRetryAfterSeconds);
      }
      try {
        final DateTime target = HttpDate.parse(trimmed).toUtc();
        final int diffMs = target.difference(referenceNow).inMilliseconds;
        final int rounded = diffMs <= 0 ? 1 : (diffMs / 1000.0).ceil();
        return rounded.clamp(1, kAiMaxParsedRetryAfterSeconds);
      } catch (_) {
        // Fall through to body parsing.
      }
    }
  }

  for (final RegExpMatch phrase in _kRetryPhrasePattern.allMatches(body)) {
    final String? span = phrase.group(1);
    if (span == null || span.isEmpty) continue;
    double totalSeconds = 0;
    bool matchedAny = false;
    for (final RegExpMatch tok in _kDurationTokenPattern.allMatches(span)) {
      final double? value = double.tryParse(tok.group(1) ?? '');
      if (value == null || !value.isFinite || value < 0) continue;
      final String unit = (tok.group(2) ?? '').toLowerCase();
      final double? multiplier = switch (unit) {
        'ms' || 'millisecond' || 'milliseconds' => 0.001,
        's' || 'sec' || 'secs' || 'second' || 'seconds' => 1.0,
        'm' || 'min' || 'mins' || 'minute' || 'minutes' => 60.0,
        'h' || 'hr' || 'hrs' || 'hour' || 'hours' => 3600.0,
        'd' || 'day' || 'days' => 86400.0,
        _ => null,
      };
      if (multiplier == null) continue;
      totalSeconds += value * multiplier;
      matchedAny = true;
    }
    if (matchedAny && totalSeconds.isFinite && totalSeconds > 0) {
      final int rounded = totalSeconds.ceil();
      return rounded.clamp(1, kAiMaxParsedRetryAfterSeconds);
    }
  }

  return null;
}

/// Shared asynchronous pause gate coordinated across parallel workers.
///
/// Supports deterministic testing through injectable [clock] and [sleeper]
/// callbacks and instant timer-safe cancellation via [AiCancellationToken].
class AiRateLimitGate {
  AiRateLimitGate({
    DateTime Function()? clock,
    Future<void> Function(Duration duration)? sleeper,
  }) : _clock = clock ?? DateTime.now,
       _sleeper = sleeper;

  final DateTime Function() _clock;
  final Future<void> Function(Duration duration)? _sleeper;
  DateTime? _pausedUntil;
  final Set<void Function()> _waiters = <void Function()>{};

  DateTime? get pausedUntil => _pausedUntil;

  /// Monotonically extends the gate deadline by [duration] from `clock()`.
  DateTime extendPause(Duration duration) {
    final DateTime candidate = _clock().add(duration);
    final DateTime? current = _pausedUntil;
    if (current == null || candidate.isAfter(current)) {
      _pausedUntil = candidate;
    }
    _notifyWaiters();
    return _pausedUntil!;
  }

  /// Remaining wait duration at [at] (defaults to `clock()`).
  Duration remaining({DateTime? at}) {
    final DateTime? deadline = _pausedUntil;
    if (deadline == null) return Duration.zero;
    final Duration diff = deadline.difference(at ?? _clock());
    return diff.isNegative ? Duration.zero : diff;
  }

  void _notifyWaiters() {
    final List<void Function()> snapshot = _waiters.toList();
    _waiters.clear();
    for (final void Function() wake in snapshot) {
      wake();
    }
  }

  /// Suspends until the gate deadline passes or [cancelToken] is triggered.
  Future<void> waitUntilClear({
    AiCancellationToken? cancelToken,
    void Function(Duration remaining)? onWaitTick,
    Duration tickInterval = const Duration(seconds: 1),
  }) async {
    final Duration effectiveTick = tickInterval > Duration.zero
        ? tickInterval
        : const Duration(seconds: 1);

    while (true) {
      cancelToken?.throwIfCancelled();
      final Duration left = remaining();
      if (left <= Duration.zero) return;

      onWaitTick?.call(left);
      final Duration step = left < effectiveTick ? left : effectiveTick;
      await _sleepCancellable(step, cancelToken);
    }
  }

  Future<void> _sleepCancellable(
    Duration duration,
    AiCancellationToken? cancelToken,
  ) async {
    cancelToken?.throwIfCancelled();
    final Future<void> Function(Duration)? customSleeper = _sleeper;
    if (customSleeper != null) {
      final Completer<void> done = Completer<void>();
      final void Function() unlinkCancel =
          cancelToken?.onCancel(() {
            if (!done.isCompleted) {
              done.completeError(const AiCancelledException());
            }
          }) ??
          () {};
      void wake() {
        if (!done.isCompleted) done.complete();
      }

      _waiters.add(wake);
      try {
        customSleeper(duration).then(
          (_) {
            if (!done.isCompleted) done.complete();
          },
          onError: (Object error, StackTrace stack) {
            if (!done.isCompleted) done.completeError(error, stack);
          },
        );
        await done.future;
      } finally {
        _waiters.remove(wake);
        unlinkCancel();
      }
      cancelToken?.throwIfCancelled();
      return;
    }

    final Completer<void> done = Completer<void>();
    final Timer timer = Timer(duration, () {
      if (!done.isCompleted) done.complete();
    });
    void wake() {
      if (!done.isCompleted) done.complete();
    }

    _waiters.add(wake);
    final void Function() unlinkCancel =
        cancelToken?.onCancel(() {
          if (!done.isCompleted) {
            done.completeError(const AiCancelledException());
          }
        }) ??
        () {};

    try {
      await done.future;
    } finally {
      timer.cancel();
      _waiters.remove(wake);
      unlinkCancel();
    }
    cancelToken?.throwIfCancelled();
  }
}

/// Pure Dart unified scheduler (`playbackWindow`, `progressive`, `complete`)
/// and anti-flicker reload policy for AI STT subtitles.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:meta/meta.dart';

import 'package:fushi_engine/media/video/ai_subtitles/ai_audio_chunk_extractor.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_cache.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_config.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_rate_limit.dart';

/// Default overlap between adjacent chunks on the shared grid (seconds).
const double kAiDefaultChunkOverlapSec = 1.5;

/// Default seek debounce before shifting `playbackWindow` and cancelling
/// out-of-window in-flight work.
const Duration kAiDefaultSeekDebounce = Duration(milliseconds: 900);

/// Default pause duration after which `playbackWindow` suspends new work and
/// lets the Android foreground keep-alive service stop.
const Duration kAiDefaultPauseSuspendDelay = Duration(seconds: 15);

/// Minimum jump between consecutive position ticks treated as a seek.
const double kAiDefaultSeekJumpThresholdSec = 4.0;

/// Progressive anti-flicker thresholds (faithful port of Harbor `progressive.ts`).
const double kAiProgressiveFrontierSec = 10.0;
const int kAiProgressiveCoalesceMs = 350;
const int kAiProgressiveMaxDeferMs = 3500;
const double kAiProgressiveBackfillMarginSec = 5.0;

/// Cancels a scheduled timer created by [AiSchedulerTimerFactory].
typedef AiSchedulerTimerCancel = void Function();

/// Injectable timer factory enabling deterministic offline scheduling tests.
typedef AiSchedulerTimerFactory =
    AiSchedulerTimerCancel Function(Duration delay, void Function() callback);

AiSchedulerTimerCancel _defaultTimerFactory(
  Duration delay,
  void Function() callback,
) {
  final Timer timer = Timer(delay, callback);
  return timer.cancel;
}

/// Deterministic `0..N-1` chunk grid shared by all 3 delivery modes so partial
/// islands remain 100% compatible when switching modes mid-video.
@immutable
class AiChunkGrid {
  AiChunkGrid._({
    required this.durationSec,
    required this.chunkSeconds,
    required this.overlapSec,
    required this.isWholeAudio,
    required List<AiChunkPlanSpec> specs,
  }) : specs = List<AiChunkPlanSpec>.unmodifiable(specs);

  /// Builds a deterministic grid for [durationSec].
  ///
  /// When [wholeAudio] is true, emits a single cell `[0, durationSec]`.
  factory AiChunkGrid.build({
    required double durationSec,
    required int chunkSeconds,
    double overlapSec = kAiDefaultChunkOverlapSec,
    bool wholeAudio = false,
  }) {
    if (!durationSec.isFinite || durationSec <= 0) {
      throw ArgumentError.value(
        durationSec,
        'durationSec',
        'Must be finite and > 0.',
      );
    }
    if (wholeAudio) {
      return AiChunkGrid._(
        durationSec: durationSec,
        chunkSeconds: chunkSeconds,
        overlapSec: 0.0,
        isWholeAudio: true,
        specs: <AiChunkPlanSpec>[
          AiChunkPlanSpec(index: 0, offsetSec: 0.0, durationSec: durationSec),
        ],
      );
    }
    final int effectiveChunk = chunkSeconds.clamp(15, 1200);
    final double safeOverlap = math.max(
      0.0,
      math.min(overlapSec.isFinite ? overlapSec : 0.0, effectiveChunk / 2.0),
    );
    final double step = effectiveChunk - safeOverlap;
    if (step <= 0.0) {
      throw StateError(
        'Invalid chunk step computed from $effectiveChunk/$safeOverlap.',
      );
    }

    final List<AiChunkPlanSpec> specs = <AiChunkPlanSpec>[];
    double offset = 0.0;
    while (offset < durationSec) {
      final double remaining = durationSec - offset;
      final double length = math.min(effectiveChunk.toDouble(), remaining);
      if (length <= 0.001) break;
      specs.add(
        AiChunkPlanSpec(
          index: specs.length,
          offsetSec: offset,
          durationSec: length,
        ),
      );
      if (offset + length >= durationSec - 0.001) break;
      offset += step;
    }

    return AiChunkGrid._(
      durationSec: durationSec,
      chunkSeconds: effectiveChunk,
      overlapSec: safeOverlap,
      isWholeAudio: false,
      specs: specs,
    );
  }

  /// Estimates whether uploading the entire audio fits within
  /// `maxUploadMb * 0.90`.
  static bool canUseWholeAudio({
    required double durationSec,
    required AiSubtitleEffectiveAudioFormat format,
    required int maxUploadMb,
  }) {
    if (!durationSec.isFinite || durationSec <= 0) return false;
    final double bytesPerSecond = switch (format) {
      AiSubtitleEffectiveAudioFormat.m4a => 8000.0,
      AiSubtitleEffectiveAudioFormat.flac => 32000.0,
      AiSubtitleEffectiveAudioFormat.wav => 32000.0,
    };
    final double maxBytes =
        maxUploadMb.clamp(1, 100) *
        1024 *
        1024 *
        kAiAudioUploadSizeHeadroomRatio;
    return durationSec * bytesPerSecond <= maxBytes;
  }

  final double durationSec;
  final int chunkSeconds;
  final double overlapSec;
  final bool isWholeAudio;
  final List<AiChunkPlanSpec> specs;

  int get length => specs.length;

  /// Returns the grid cell index owning [posSec] (last spec with
  /// `offsetSec <= posSec`).
  int chunkIndexForPosition(double posSec) {
    if (specs.isEmpty) return 0;
    final double clamped = posSec.isFinite
        ? posSec.clamp(0.0, durationSec)
        : 0.0;
    int chosen = 0;
    for (int i = 0; i < specs.length; i++) {
      if (specs[i].offsetSec <= clamped) {
        chosen = i;
      } else {
        break;
      }
    }
    return chosen;
  }

  /// Returns all grid indices whose span intersects `[startSec, endSec]`.
  List<int> chunksOverlappingRange(double startSec, double endSec) {
    if (specs.isEmpty) return const <int>[];
    final double lo = math.max(0.0, math.min(startSec, endSec));
    final double hi = math.min(durationSec, math.max(startSec, endSec));
    final List<int> result = <int>[];
    for (final AiChunkPlanSpec spec in specs) {
      if (spec.endSec > lo && spec.offsetSec < hi) {
        result.add(spec.index);
      }
    }
    if (result.isEmpty) {
      result.add(chunkIndexForPosition(lo));
    }
    return result;
  }

  /// Returns merged covered time intervals for [completedIndices].
  List<AiSubtitleTimeRange> coveredRangesFor(Iterable<int> completedIndices) =>
      mergeAiTimeRanges(<AiSubtitleTimeRange>[
        for (final int idx in completedIndices)
          if (idx >= 0 && idx < specs.length)
            AiSubtitleTimeRange(specs[idx].offsetSec, specs[idx].endSec),
      ]);
}

/// Claimed chunk assignment returned by [AiChunkWindowScheduler.claimNextChunk].
@immutable
class AiClaimedChunk {
  const AiClaimedChunk({required this.spec, required this.token});

  final AiChunkPlanSpec spec;
  final AiCancellationToken token;
}

/// Unified scheduler supporting all 3 delivery modes over a single [AiChunkGrid]:
/// - [AiSubtitleDeliveryMode.playbackWindow] (default): prioritizes
///   `current -> ahead asc -> behind desc`, debounces seeks (~900 ms), cancels
///   out-of-window in-flight tokens while preserving completed cells, applies
///   continuous hysteresis (no burst ticks), and suspends after ~15 s paused
///   (letting the in-flight HTTP chunk finish).
/// - [AiSubtitleDeliveryMode.progressive]: Phase 1 forward from current
///   position (when `prioritizeCurrentPosition && pos >= 30 s`) -> Phase 2
///   backfill `0 -> current - 1`.
/// - [AiSubtitleDeliveryMode.complete]: processes `0 -> N-1` and holds visual
///   delivery until 100% completion.
class AiChunkWindowScheduler {
  AiChunkWindowScheduler({
    required this.grid,
    required AiSubtitleDeliveryMode deliveryMode,
    required int windowBackSeconds,
    required int windowAheadSeconds,
    bool prioritizeCurrentPosition = true,
    double initialPositionSec = 0.0,
    bool initialIsPlaying = true,
    Iterable<int> initialCompletedIndices = const <int>[],
    this.seekDebounce = kAiDefaultSeekDebounce,
    this.pauseSuspendDelay = kAiDefaultPauseSuspendDelay,
    this.seekJumpThresholdSec = kAiDefaultSeekJumpThresholdSec,
    AiSchedulerTimerFactory? timerFactory,
    this.onWakeWorkers,
    this.onSuspendStateChanged,
  }) : _deliveryMode = deliveryMode,
       _windowBackSeconds = windowBackSeconds.clamp(0, 600),
       _windowAheadSeconds = windowAheadSeconds.clamp(30, 600),
       _prioritizeCurrentPosition = prioritizeCurrentPosition,
       _anchorPositionSec = initialPositionSec.isFinite
           ? initialPositionSec.clamp(0.0, grid.durationSec)
           : 0.0,
       _lastObservedPositionSec = initialPositionSec.isFinite
           ? initialPositionSec.clamp(0.0, grid.durationSec)
           : 0.0,
       _isPlaying = initialIsPlaying,
       _timerFactory = timerFactory ?? _defaultTimerFactory {
    for (final int idx in initialCompletedIndices) {
      if (idx >= 0 && idx < grid.length) {
        _completed.add(idx);
      }
    }
    if (_deliveryMode == AiSubtitleDeliveryMode.playbackWindow) {
      _lastScheduledWindowIndices = _desiredWindowSet(_anchorPositionSec);
      if (!_isPlaying) {
        _armPauseTimer();
      }
    }
  }

  final AiChunkGrid grid;
  final Duration seekDebounce;
  final Duration pauseSuspendDelay;
  final double seekJumpThresholdSec;
  final AiSchedulerTimerFactory _timerFactory;
  final void Function()? onWakeWorkers;
  final void Function(bool suspended)? onSuspendStateChanged;

  AiSubtitleDeliveryMode _deliveryMode;
  int _windowBackSeconds;
  int _windowAheadSeconds;
  bool _prioritizeCurrentPosition;
  double _anchorPositionSec;
  double _lastObservedPositionSec;
  double? _pendingSeekPositionSec;
  bool _isPlaying;
  bool _suspended = false;
  bool _disposed = false;

  final Set<int> _completed = <int>{};
  final Map<int, AiCancellationToken> _inFlight = <int, AiCancellationToken>{};
  Set<int> _lastScheduledWindowIndices = <int>{};

  AiSchedulerTimerCancel? _seekTimerCancel;
  AiSchedulerTimerCancel? _pauseTimerCancel;

  AiSubtitleDeliveryMode get deliveryMode => _deliveryMode;
  int get windowBackSeconds => _windowBackSeconds;
  int get windowAheadSeconds => _windowAheadSeconds;
  bool get prioritizeCurrentPosition => _prioritizeCurrentPosition;
  double get anchorPositionSec => _anchorPositionSec;
  bool get isPlaying => _isPlaying;
  bool get isSuspended => _suspended;
  bool get isAllCompleted => _completed.length >= grid.length;
  bool get hasInFlight => _inFlight.isNotEmpty;
  bool get shouldDeliverProgressiveCues =>
      _deliveryMode != AiSubtitleDeliveryMode.complete;

  Set<int> get completedIndices => Set<int>.unmodifiable(_completed);
  Set<int> get inFlightIndices => Set<int>.unmodifiable(_inFlight.keys);

  int get completedCount => _completed.length;
  int get totalCount => grid.length;

  List<AiSubtitleTimeRange> get coveredRanges =>
      grid.coveredRangesFor(_completed);

  Set<int> _desiredWindowSet(double anchorSec) {
    final double start = math.max(0.0, anchorSec - _windowBackSeconds);
    final double end = math.min(
      grid.durationSec,
      anchorSec + _windowAheadSeconds,
    );
    return grid.chunksOverlappingRange(start, end).toSet();
  }

  /// Returns pending (neither completed nor in-flight) chunk indices ordered
  /// by the active delivery mode's priority.
  List<int> computePriorityOrder() {
    if (grid.length == 0 || isAllCompleted) return const <int>[];

    switch (_deliveryMode) {
      case AiSubtitleDeliveryMode.playbackWindow:
        final Set<int> desired = _desiredWindowSet(_anchorPositionSec);
        final int currentIdx = grid.chunkIndexForPosition(_anchorPositionSec);
        final List<int> ahead = <int>[];
        final List<int> behind = <int>[];
        for (final int idx in desired) {
          if (idx > currentIdx) {
            ahead.add(idx);
          } else if (idx < currentIdx) {
            behind.add(idx);
          }
        }
        ahead.sort();
        behind.sort((int a, int b) => b.compareTo(a));
        final List<int> ordered = <int>[
          if (desired.contains(currentIdx)) currentIdx,
          ...ahead,
          ...behind,
        ];
        return <int>[
          for (final int idx in ordered)
            if (!_completed.contains(idx) && !_inFlight.containsKey(idx)) idx,
        ];

      case AiSubtitleDeliveryMode.progressive:
        final int startIdx =
            (_prioritizeCurrentPosition && _anchorPositionSec >= 30.0)
            ? grid.chunkIndexForPosition(_anchorPositionSec)
            : 0;
        final List<int> ordered = <int>[
          for (int i = startIdx; i < grid.length; i++) i,
          for (int i = 0; i < startIdx; i++) i,
        ];
        return <int>[
          for (final int idx in ordered)
            if (!_completed.contains(idx) && !_inFlight.containsKey(idx)) idx,
        ];

      case AiSubtitleDeliveryMode.complete:
        return <int>[
          for (int i = 0; i < grid.length; i++)
            if (!_completed.contains(i) && !_inFlight.containsKey(i)) i,
        ];
    }
  }

  /// Claims the highest-priority pending chunk and allocates its cancellation
  /// token, or returns `null` if suspended, disposed, complete, or no pending
  /// chunk is currently eligible.
  AiClaimedChunk? claimNextChunk() {
    if (_disposed || _suspended || isAllCompleted) return null;
    final List<int> order = computePriorityOrder();
    if (order.isEmpty) return null;
    final int idx = order.first;
    final AiCancellationToken token = AiCancellationToken();
    _inFlight[idx] = token;
    return AiClaimedChunk(spec: grid.specs[idx], token: token);
  }

  /// Marks chunk [index] as completed and releases its in-flight slot.
  void markCompleted(int index) {
    _inFlight.remove(index);
    if (index >= 0 && index < grid.length) {
      _completed.add(index);
    }
  }

  /// Releases chunk [index] from in-flight after cancellation or error without
  /// discarding previously completed chunks.
  void markFailedOrCancelled(int index) {
    _inFlight.remove(index);
  }

  /// Updates the playback head. In `playbackWindow` mode, seeks are debounced
  /// (~900 ms) before shifting the window and cancelling out-of-window
  /// in-flight work; continuous playback applies hysteresis to avoid bursts.
  void onPositionUpdate(double posSec, {bool isSeek = false}) {
    if (_disposed || !posSec.isFinite) return;
    final double clamped = posSec.clamp(0.0, grid.durationSec);
    final double prevObserved = _lastObservedPositionSec;
    _lastObservedPositionSec = clamped;

    if (_deliveryMode != AiSubtitleDeliveryMode.playbackWindow) {
      return;
    }

    final double delta = clamped - prevObserved;
    final bool detectedSeek =
        isSeek ||
        delta.abs() >= seekJumpThresholdSec ||
        clamped < prevObserved - 1.0;

    if (detectedSeek) {
      _pendingSeekPositionSec = clamped;
      _cancelSeekTimer();
      _seekTimerCancel = _timerFactory(seekDebounce, _commitPendingSeek);
      return;
    }

    // Continuous playback hysteresis: wake only when window newly covers an
    // uncompleted cell that was not already scheduled.
    _anchorPositionSec = clamped;
    final Set<int> desired = _desiredWindowSet(clamped);
    final bool hasNewPending = desired.any(
      (int idx) =>
          !_completed.contains(idx) &&
          !_inFlight.containsKey(idx) &&
          !_lastScheduledWindowIndices.contains(idx),
    );
    _lastScheduledWindowIndices = desired;
    if (hasNewPending && !_suspended) {
      onWakeWorkers?.call();
    }
  }

  void _commitPendingSeek() {
    _seekTimerCancel = null;
    if (_disposed) return;
    final double? pending = _pendingSeekPositionSec;
    _pendingSeekPositionSec = null;
    if (pending == null) return;
    _anchorPositionSec = pending;
    final Set<int> desired = _desiredWindowSet(pending);
    _cancelInFlightOutside(desired);
    _lastScheduledWindowIndices = desired;
    if (!_suspended && computePriorityOrder().isNotEmpty) {
      onWakeWorkers?.call();
    }
  }

  void _cancelInFlightOutside(Set<int> desired) {
    final List<int> toCancel = <int>[
      for (final int idx in _inFlight.keys)
        if (!desired.contains(idx)) idx,
    ];
    for (final int idx in toCancel) {
      _inFlight[idx]?.cancel();
    }
  }

  /// Tracks play/pause transitions. After [pauseSuspendDelay] (~15 s) paused in
  /// `playbackWindow` mode, suspends claiming new chunks **without** cancelling
  /// already in-flight HTTP requests so they finish cleanly and persist.
  void onPlaybackStateChanged({required bool isPlaying}) {
    if (_disposed) return;
    _isPlaying = isPlaying;

    if (_deliveryMode != AiSubtitleDeliveryMode.playbackWindow) {
      _cancelPauseTimer();
      if (_suspended) {
        _suspended = false;
        onSuspendStateChanged?.call(false);
      }
      return;
    }

    if (isPlaying) {
      _cancelPauseTimer();
      if (_suspended) {
        _suspended = false;
        onSuspendStateChanged?.call(false);
        if (computePriorityOrder().isNotEmpty) {
          onWakeWorkers?.call();
        }
      }
    } else if (!_suspended && _pauseTimerCancel == null) {
      _armPauseTimer();
    }
  }

  void _armPauseTimer() {
    _cancelPauseTimer();
    _pauseTimerCancel = _timerFactory(pauseSuspendDelay, () {
      _pauseTimerCancel = null;
      if (_disposed || _isPlaying) return;
      if (_deliveryMode != AiSubtitleDeliveryMode.playbackWindow) return;
      if (!_suspended) {
        _suspended = true;
        // Intentionally leave in-flight tokens alive so the current HTTP chunk
        // completes and persists to partial cache before keep-alive stops.
        onSuspendStateChanged?.call(true);
      }
    });
  }

  /// Updates delivery mode and window bounds live without discarding completed
  /// cells or restarting the job.
  void updateModeAndWindow({
    AiSubtitleDeliveryMode? deliveryMode,
    int? windowBackSeconds,
    int? windowAheadSeconds,
    bool? prioritizeCurrentPosition,
  }) {
    if (_disposed) return;
    final AiSubtitleDeliveryMode prevMode = _deliveryMode;
    final AiSubtitleDeliveryMode nextMode = deliveryMode ?? _deliveryMode;
    final int nextBack = (windowBackSeconds ?? _windowBackSeconds).clamp(
      0,
      600,
    );
    final int nextAhead = (windowAheadSeconds ?? _windowAheadSeconds).clamp(
      30,
      600,
    );
    final bool nextPrioritize =
        prioritizeCurrentPosition ?? _prioritizeCurrentPosition;

    _deliveryMode = nextMode;
    _windowBackSeconds = nextBack;
    _windowAheadSeconds = nextAhead;
    _prioritizeCurrentPosition = nextPrioritize;

    if (nextMode != AiSubtitleDeliveryMode.playbackWindow) {
      _cancelSeekTimer();
      _pendingSeekPositionSec = null;
      _cancelPauseTimer();
      if (_suspended) {
        _suspended = false;
        onSuspendStateChanged?.call(false);
      }
      if (!isAllCompleted && computePriorityOrder().isNotEmpty) {
        onWakeWorkers?.call();
      }
      return;
    }

    // Entered or remained in playbackWindow mode.
    final Set<int> desired = _desiredWindowSet(_anchorPositionSec);
    if (prevMode != AiSubtitleDeliveryMode.playbackWindow) {
      _cancelInFlightOutside(desired);
      if (!_isPlaying && !_suspended && _pauseTimerCancel == null) {
        _armPauseTimer();
      }
    } else {
      _cancelInFlightOutside(desired);
    }
    _lastScheduledWindowIndices = desired;
    if (!_suspended && !isAllCompleted && computePriorityOrder().isNotEmpty) {
      onWakeWorkers?.call();
    }
  }

  /// Cancels all pending timers and every in-flight chunk token synchronously.
  void cancelAll() {
    _cancelSeekTimer();
    _cancelPauseTimer();
    _pendingSeekPositionSec = null;
    for (final AiCancellationToken token in _inFlight.values.toList()) {
      token.cancel();
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    cancelAll();
    _inFlight.clear();
  }

  void _cancelSeekTimer() {
    _seekTimerCancel?.call();
    _seekTimerCancel = null;
  }

  void _cancelPauseTimer() {
    _pauseTimerCancel?.call();
    _pauseTimerCancel = null;
  }
}

/// Returns how many seconds ahead of [effectivePosSec] are covered by [ranges].
double coveredAheadSec(
  List<AiSubtitleTimeRange> ranges,
  double effectivePosSec,
) {
  if (!effectivePosSec.isFinite || ranges.isEmpty) return 0.0;
  double best = 0.0;
  for (final AiSubtitleTimeRange r in mergeAiTimeRanges(ranges)) {
    if (effectivePosSec >= r.startSec - 0.5 && effectivePosSec <= r.endSec) {
      final double ahead = math.max(0.0, r.endSec - effectivePosSec);
      if (ahead > best) best = ahead;
    }
  }
  return best;
}

/// Returns true if [pendingRanges] only add coverage strictly behind
/// `effectivePosSec - marginSec`.
bool rangesOnlyExtendBehind(
  List<AiSubtitleTimeRange> loadedRanges,
  List<AiSubtitleTimeRange> pendingRanges,
  double effectivePosSec, {
  double marginSec = kAiProgressiveBackfillMarginSec,
}) {
  final List<AiSubtitleTimeRange> loaded = mergeAiTimeRanges(loadedRanges);
  if (loaded.isEmpty || coveredAheadSec(loaded, effectivePosSec) <= 0.0) {
    return false;
  }
  final List<AiSubtitleTimeRange> pending = mergeAiTimeRanges(pendingRanges);
  if (pending.isEmpty) return true;
  final double cutoff = math.max(0.0, effectivePosSec - marginSec);
  for (final AiSubtitleTimeRange r in pending) {
    if (r.endSec <= cutoff + 0.05) continue;
    final double relevantStart = math.max(r.startSec, cutoff);
    final bool contained = loaded.any(
      (AiSubtitleTimeRange l) =>
          l.startSec <= relevantStart + 0.05 && l.endSec >= r.endSec - 0.05,
    );
    if (!contained) return false;
  }
  return true;
}

/// Action returned by [evaluateProgressiveReloadPolicy].
enum AiProgressiveReloadAction { blockedLookup, applyNow, wait }

/// Reason returned when [AiProgressiveReloadAction.wait] is chosen.
enum AiProgressiveWaitReason { coalesce, silentGap, backfill }

/// Anti-flicker reload decision for progressive AI subtitle updates.
@immutable
class AiProgressiveReloadDecision {
  const AiProgressiveReloadDecision.blockedLookup()
    : action = AiProgressiveReloadAction.blockedLookup,
      waitMs = null,
      reason = null;

  const AiProgressiveReloadDecision.applyNow()
    : action = AiProgressiveReloadAction.applyNow,
      waitMs = null,
      reason = null;

  const AiProgressiveReloadDecision.wait({
    required this.waitMs,
    required this.reason,
  }) : action = AiProgressiveReloadAction.wait;

  final AiProgressiveReloadAction action;
  final int? waitMs;
  final AiProgressiveWaitReason? reason;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AiProgressiveReloadDecision &&
          other.action == action &&
          other.waitMs == waitMs &&
          other.reason == reason;

  @override
  int get hashCode => Object.hash(action, waitMs, reason);

  @override
  String toString() =>
      'AiProgressiveReloadDecision(${action.name}, waitMs: $waitMs, reason: ${reason?.name})';
}

/// Evaluates whether a progressive subtitle update should be applied now,
/// deferred while lookup is open, or coalesced/waited until a silent gap.
AiProgressiveReloadDecision evaluateProgressiveReloadPolicy({
  required bool lookupEngaged,
  required bool hasExistingAiTrack,
  required bool aiTrackVisible,
  required bool isPlaying,
  required bool hasActiveSubtitleText,
  required double positionSec,
  required double subDelaySec,
  required List<AiSubtitleTimeRange> loadedRanges,
  required List<AiSubtitleTimeRange> pendingRanges,
  required bool isFinal,
  required int elapsedSinceQueuedMs,
  required int elapsedSinceLastPushMs,
  double frontierSec = kAiProgressiveFrontierSec,
  int coalesceMs = kAiProgressiveCoalesceMs,
  int maxDeferMs = kAiProgressiveMaxDeferMs,
}) {
  if (lookupEngaged) {
    return const AiProgressiveReloadDecision.blockedLookup();
  }
  if (!hasExistingAiTrack || !aiTrackVisible) {
    return const AiProgressiveReloadDecision.applyNow();
  }

  final double effectivePos =
      positionSec - (subDelaySec.isFinite ? subDelaySec : 0.0);
  final double loadedAhead = coveredAheadSec(loadedRanges, effectivePos);
  final double pendingAhead = coveredAheadSec(pendingRanges, effectivePos);

  // Urgent frontier / seek guarantee: never let playback outrun loaded cues.
  if (loadedAhead <= frontierSec &&
      (pendingAhead > loadedAhead + 0.05 || isFinal)) {
    return const AiProgressiveReloadDecision.applyNow();
  }

  if (!isPlaying) {
    return const AiProgressiveReloadDecision.applyNow();
  }

  final bool onlyBehind =
      !isFinal &&
      rangesOnlyExtendBehind(loadedRanges, pendingRanges, effectivePos);

  if (!hasActiveSubtitleText) {
    if (!isFinal &&
        !onlyBehind &&
        elapsedSinceLastPushMs < coalesceMs &&
        loadedAhead > frontierSec) {
      return AiProgressiveReloadDecision.wait(
        waitMs: math.max(10, coalesceMs - elapsedSinceLastPushMs),
        reason: AiProgressiveWaitReason.coalesce,
      );
    }
    return const AiProgressiveReloadDecision.applyNow();
  }

  if (onlyBehind) {
    return const AiProgressiveReloadDecision.wait(
      waitMs: null,
      reason: AiProgressiveWaitReason.backfill,
    );
  }

  if (elapsedSinceQueuedMs >= maxDeferMs) {
    return const AiProgressiveReloadDecision.applyNow();
  }

  return AiProgressiveReloadDecision.wait(
    waitMs: math.max(10, maxDeferMs - elapsedSinceQueuedMs),
    reason: AiProgressiveWaitReason.silentGap,
  );
}

/// Result of pushing a payload through [DeferredSubtitleUpdater].
enum AiDeferredPushResult { applied, deferred }

/// Serializes subtitle updates and defers visual swaps while a dictionary
/// lookup overlay is active, coalescing to the latest pending payload.
class DeferredSubtitleUpdater<T> {
  DeferredSubtitleUpdater({required this.isBlocked, required this.apply});

  final bool Function() isBlocked;
  final FutureOr<void> Function(T payload) apply;

  bool _hasPending = false;
  T? _pendingValue;
  Future<void> _queue = Future<void>.value();
  int _generation = 0;

  bool get hasPending => _hasPending;

  Future<void> _enqueue(Future<void> Function() task) {
    final Future<void> next = _queue.then(
      (_) => task(),
      onError: (_) => task(),
    );
    _queue = next.then((_) {}, onError: (_) {});
    return next;
  }

  Future<void> _runApply(T payload, int expectedGen) => _enqueue(() async {
    if (expectedGen != _generation) return;
    if (isBlocked()) {
      _pendingValue = payload;
      _hasPending = true;
      return;
    }
    await apply(payload);
  });

  /// Applies [payload] immediately when unblocked, or stores it for [flush].
  Future<AiDeferredPushResult> push(T payload) async {
    if (isBlocked()) {
      _pendingValue = payload;
      _hasPending = true;
      return AiDeferredPushResult.deferred;
    }
    _pendingValue = null;
    _hasPending = false;
    await _runApply(payload, _generation);
    return AiDeferredPushResult.applied;
  }

  /// Applies the latest deferred payload if currently unblocked.
  Future<void> flush() async {
    if (isBlocked() || !_hasPending) return;
    final T value = _pendingValue as T;
    _pendingValue = null;
    _hasPending = false;
    await _runApply(value, _generation);
  }

  /// Invalidates in-flight queued pushes and clears any pending payload.
  void clear() {
    _generation += 1;
    _pendingValue = null;
    _hasPending = false;
  }
}

/// Player track slot occupied by the AI subtitle track.
enum AiSubtitleTrackSlot { none, primary, secondary }

/// Decision controlling how progressive updates target the player without
/// stealing focus after a user turns subtitles off or moves AI to secondary.
@immutable
class AiProgressiveTrackPlan {
  const AiProgressiveTrackPlan({
    required this.selectPrimary,
    required this.selectSecondary,
    required this.unhideSubs,
  });

  final bool selectPrimary;
  final bool selectSecondary;
  final bool unhideSubs;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AiProgressiveTrackPlan &&
          other.selectPrimary == selectPrimary &&
          other.selectSecondary == selectSecondary &&
          other.unhideSubs == unhideSubs;

  @override
  int get hashCode => Object.hash(selectPrimary, selectSecondary, unhideSubs);
}

/// Preserves user track placement across progressive updates and final 100%
/// completion.
AiProgressiveTrackPlan resolveProgressiveTrackState({
  required AiSubtitleTrackSlot? existingSlot,
  required bool autoActivateTrack,
  required bool subsHidden,
}) {
  if (existingSlot == null) {
    return AiProgressiveTrackPlan(
      selectPrimary: autoActivateTrack,
      selectSecondary: false,
      unhideSubs: autoActivateTrack,
    );
  }
  return switch (existingSlot) {
    AiSubtitleTrackSlot.none => const AiProgressiveTrackPlan(
      selectPrimary: false,
      selectSecondary: false,
      unhideSubs: false,
    ),
    AiSubtitleTrackSlot.primary => AiProgressiveTrackPlan(
      selectPrimary: true,
      selectSecondary: false,
      unhideSubs: !subsHidden,
    ),
    AiSubtitleTrackSlot.secondary => const AiProgressiveTrackPlan(
      selectPrimary: false,
      selectSecondary: true,
      unhideSubs: false,
    ),
  };
}

/// Selected terminal failure ensuring real errors always outrank `"Cancelled"`.
@immutable
class AiJobFailureSelection {
  const AiJobFailureSelection({
    required this.isCancelled,
    required this.message,
    this.error,
  });

  final bool isCancelled;
  final String message;
  final Object? error;
}

bool _isCancellationFailure(Object error) {
  if (error is AiCancelledException) return true;
  if (error is String && error.trim() == 'Cancelled') return true;
  return false;
}

/// Picks the authoritative failure across concurrent workers/extractor.
/// Any real (non-cancellation) error ALWAYS beats `"Cancelled"`.
AiJobFailureSelection? selectJobFailure(Iterable<Object?> errors) {
  bool sawCancelled = false;
  for (final Object? error in errors) {
    if (error == null) continue;
    if (_isCancellationFailure(error)) {
      sawCancelled = true;
      continue;
    }
    return AiJobFailureSelection(
      isCancelled: false,
      message: error.toString(),
      error: error,
    );
  }
  if (sawCancelled) {
    return const AiJobFailureSelection(isCancelled: true, message: 'Cancelled');
  }
  return null;
}

/// Convenience pair overload matching Harbor's `select_job_failure`.
AiJobFailureSelection? selectJobFailurePair(
  Object? workersErr,
  Object? extractorErr,
) => selectJobFailure(<Object?>[workersErr, extractorErr]);

/// Returns true when cancelling a `Regenerate` run must restore the intact
/// previous complete subtitle track.
bool shouldRestoreCompleteTrackAfterRegenerateCancel({
  required bool ignoreCache,
  required bool hadCompleteBefore,
  required bool partialApplied,
}) => ignoreCache && hadCompleteBefore && partialApplied;

import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_cache.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_config.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_rate_limit.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_scheduler.dart';
import 'package:test/test.dart';

class _FakeTimer {
  _FakeTimer(this.delay, this.callback);

  final Duration delay;
  final void Function() callback;
  bool cancelled = false;

  void fire() {
    if (!cancelled) callback();
  }
}

class _FakeTimerHarness {
  final List<_FakeTimer> timers = <_FakeTimer>[];

  AiSchedulerTimerCancel schedule(Duration delay, void Function() callback) {
    final _FakeTimer timer = _FakeTimer(delay, callback);
    timers.add(timer);
    return () {
      timer.cancelled = true;
    };
  }

  void fireLast({Duration? matchingDelay}) {
    for (int i = timers.length - 1; i >= 0; i--) {
      final _FakeTimer t = timers[i];
      if (!t.cancelled && (matchingDelay == null || t.delay == matchingDelay)) {
        t.cancelled = true;
        t.callback();
        return;
      }
    }
  }

  int activeCount({Duration? matchingDelay}) => timers
      .where(
        (_FakeTimer t) =>
            !t.cancelled && (matchingDelay == null || t.delay == matchingDelay),
      )
      .length;
}

void main() {
  group('AiChunkGrid', () {
    test(
      'builds deterministic overlapping cells and supports wholeAudio fit check',
      () {
        final AiChunkGrid grid = AiChunkGrid.build(
          durationSec: 300.0,
          chunkSeconds: 120,
        );
        expect(grid.length, 3);
        expect(grid.specs[0].offsetSec, 0.0);
        expect(grid.specs[1].offsetSec, closeTo(118.5, 0.001));
        expect(grid.specs[2].offsetSec, closeTo(237.0, 0.001));
        expect(grid.specs[2].endSec, closeTo(300.0, 0.001));

        expect(
          AiChunkGrid.canUseWholeAudio(
            durationSec: 120.0,
            format: AiSubtitleEffectiveAudioFormat.m4a,
            maxUploadMb: 24,
          ),
          isTrue,
        );
        expect(
          AiChunkGrid.canUseWholeAudio(
            durationSec: 5000.0,
            format: AiSubtitleEffectiveAudioFormat.wav,
            maxUploadMb: 24,
          ),
          isFalse,
        );
      },
    );
  });

  group('AiChunkWindowScheduler', () {
    test('playbackWindow orders current -> ahead asc -> behind desc', () {
      // 10-minute video with 60s chunks -> ~10 cells.
      final AiChunkGrid grid = AiChunkGrid.build(
        durationSec: 600.0,
        chunkSeconds: 60,
      );
      final AiChunkWindowScheduler scheduler = AiChunkWindowScheduler(
        grid: grid,
        deliveryMode: AiSubtitleDeliveryMode.playbackWindow,
        windowBackSeconds: 120,
        windowAheadSeconds: 120,
        initialPositionSec: 300.0,
      );
      final int current = grid.chunkIndexForPosition(300.0);
      final List<int> order = scheduler.computePriorityOrder();
      expect(order.first, current);
      final List<int> ahead = order.where((int i) => i > current).toList();
      final List<int> behind = order.where((int i) => i < current).toList();
      expect(ahead, equals(List<int>.from(ahead)..sort()));
      expect(
        behind,
        equals(List<int>.from(behind)..sort((int a, int b) => b.compareTo(a))),
      );
    });

    test(
      'debounces seeks (~900ms) and cancels out-of-window in-flight chunks while preserving completed',
      () {
        final _FakeTimerHarness timers = _FakeTimerHarness();
        int wakeCount = 0;
        final AiChunkGrid grid = AiChunkGrid.build(
          durationSec: 600.0,
          chunkSeconds: 60,
        );
        final AiChunkWindowScheduler scheduler = AiChunkWindowScheduler(
          grid: grid,
          deliveryMode: AiSubtitleDeliveryMode.playbackWindow,
          windowBackSeconds: 30,
          windowAheadSeconds: 60,
          initialPositionSec: 10.0,
          timerFactory: timers.schedule,
          onWakeWorkers: () => wakeCount++,
        );

        final AiClaimedChunk c0 = scheduler.claimNextChunk()!;
        expect(c0.spec.index, 0);
        scheduler.markCompleted(0);
        final AiClaimedChunk c1 = scheduler.claimNextChunk()!;
        expect(c1.spec.index, 1);

        // Scrub rapidly: only one debounce timer stays active and c1 is NOT cancelled yet.
        scheduler.onPositionUpdate(200.0, isSeek: true);
        scheduler.onPositionUpdate(400.0, isSeek: true);
        expect(timers.activeCount(matchingDelay: kAiDefaultSeekDebounce), 1);
        expect(c1.token.isCancelled, isFalse);

        // Debounce settles at 400s -> c1 cancelled immediately, c0 remains completed.
        timers.fireLast(matchingDelay: kAiDefaultSeekDebounce);
        expect(c1.token.isCancelled, isTrue);
        expect(scheduler.completedIndices, contains(0));
        expect(wakeCount, greaterThan(0));
      },
    );

    test('applies hysteresis during continuous playback (no wake bursts)', () {
      int wakeCount = 0;
      final AiChunkGrid grid = AiChunkGrid.build(
        durationSec: 600.0,
        chunkSeconds: 60,
      );
      final AiChunkWindowScheduler scheduler = AiChunkWindowScheduler(
        grid: grid,
        deliveryMode: AiSubtitleDeliveryMode.playbackWindow,
        windowBackSeconds: 30,
        windowAheadSeconds: 60,
        initialPositionSec: 0.0,
        onWakeWorkers: () => wakeCount++,
      );
      for (double t = 1.0; t <= 10.0; t += 1.0) {
        scheduler.onPositionUpdate(t);
      }
      expect(wakeCount, 0);
    });

    test(
      'suspends after ~15s pause, keeps in-flight alive, and resumes on play',
      () {
        final _FakeTimerHarness timers = _FakeTimerHarness();
        final List<bool> suspendEvents = <bool>[];
        final AiChunkGrid grid = AiChunkGrid.build(
          durationSec: 600.0,
          chunkSeconds: 60,
        );
        final AiChunkWindowScheduler scheduler = AiChunkWindowScheduler(
          grid: grid,
          deliveryMode: AiSubtitleDeliveryMode.playbackWindow,
          windowBackSeconds: 30,
          windowAheadSeconds: 60,
          initialPositionSec: 0.0,
          timerFactory: timers.schedule,
          onSuspendStateChanged: suspendEvents.add,
        );

        final AiClaimedChunk inFlight = scheduler.claimNextChunk()!;
        scheduler.onPlaybackStateChanged(isPlaying: false);
        expect(
          timers.activeCount(matchingDelay: kAiDefaultPauseSuspendDelay),
          1,
        );

        timers.fireLast(matchingDelay: kAiDefaultPauseSuspendDelay);
        expect(scheduler.isSuspended, isTrue);
        expect(suspendEvents, <bool>[true]);
        // Must NOT cancel the chunk already in HTTP.
        expect(inFlight.token.isCancelled, isFalse);
        // Cannot claim new chunks while suspended.
        expect(scheduler.claimNextChunk(), isNull);

        // Resuming playback clears suspension and allows claiming again.
        scheduler.onPlaybackStateChanged(isPlaying: true);
        expect(scheduler.isSuspended, isFalse);
        expect(suspendEvents, <bool>[true, false]);
        expect(scheduler.claimNextChunk(), isNotNull);
      },
    );

    test(
      'progressive runs Phase 1 forward (>=30s) then Phase 2 backfill, live switch preserves completed',
      () {
        final AiChunkGrid grid = AiChunkGrid.build(
          durationSec: 360.0,
          chunkSeconds: 60,
        );
        final AiChunkWindowScheduler scheduler = AiChunkWindowScheduler(
          grid: grid,
          deliveryMode: AiSubtitleDeliveryMode.playbackWindow,
          windowBackSeconds: 30,
          windowAheadSeconds: 60,
          initialPositionSec: 190.0,
          initialCompletedIndices: const <int>{0},
        );

        // Live switch to progressive keeps cell 0 completed!
        scheduler.updateModeAndWindow(
          deliveryMode: AiSubtitleDeliveryMode.progressive,
        );
        expect(scheduler.completedIndices, contains(0));
        final List<int> order = scheduler.computePriorityOrder();
        final int startIdx = grid.chunkIndexForPosition(190.0);
        expect(order.first, startIdx);
        expect(order, isNot(contains(0)));
        expect(order.last, lessThan(startIdx));
      },
    );
  });

  group(
    'Anti-flicker policy, deferred updater, track focus, and failure selection',
    () {
      test(
        'evaluateProgressiveReloadPolicy covers lookup, frontier, coalesce, backfill, and maxDefer',
        () {
          const List<AiSubtitleTimeRange> loaded = <AiSubtitleTimeRange>[
            AiSubtitleTimeRange(100.0, 140.0),
          ];
          // Lookup blocks everything.
          expect(
            evaluateProgressiveReloadPolicy(
              lookupEngaged: true,
              hasExistingAiTrack: true,
              aiTrackVisible: true,
              isPlaying: true,
              hasActiveSubtitleText: true,
              positionSec: 110.0,
              subDelaySec: 0.0,
              loadedRanges: loaded,
              pendingRanges: const <AiSubtitleTimeRange>[
                AiSubtitleTimeRange(100.0, 200.0),
              ],
              isFinal: false,
              elapsedSinceQueuedMs: 0,
              elapsedSinceLastPushMs: 1000,
            ).action,
            AiProgressiveReloadAction.blockedLookup,
          );
          // Frontier <= 10s ahead applies immediately.
          expect(
            evaluateProgressiveReloadPolicy(
              lookupEngaged: false,
              hasExistingAiTrack: true,
              aiTrackVisible: true,
              isPlaying: true,
              hasActiveSubtitleText: true,
              positionSec: 132.0,
              subDelaySec: 0.0,
              loadedRanges: loaded,
              pendingRanges: const <AiSubtitleTimeRange>[
                AiSubtitleTimeRange(100.0, 200.0),
              ],
              isFinal: false,
              elapsedSinceQueuedMs: 0,
              elapsedSinceLastPushMs: 0,
            ).action,
            AiProgressiveReloadAction.applyNow,
          );
          // Silent gap coalesces within 350ms.
          final AiProgressiveReloadDecision coalesce =
              evaluateProgressiveReloadPolicy(
                lookupEngaged: false,
                hasExistingAiTrack: true,
                aiTrackVisible: true,
                isPlaying: true,
                hasActiveSubtitleText: false,
                positionSec: 110.0,
                subDelaySec: 0.0,
                loadedRanges: loaded,
                pendingRanges: const <AiSubtitleTimeRange>[
                  AiSubtitleTimeRange(100.0, 200.0),
                ],
                isFinal: false,
                elapsedSinceQueuedMs: 100,
                elapsedSinceLastPushMs: 100,
              );
          expect(coalesce.action, AiProgressiveReloadAction.wait);
          expect(coalesce.reason, AiProgressiveWaitReason.coalesce);

          // Rear-only backfill waits indefinitely while speaking.
          final AiProgressiveReloadDecision backfill =
              evaluateProgressiveReloadPolicy(
                lookupEngaged: false,
                hasExistingAiTrack: true,
                aiTrackVisible: true,
                isPlaying: true,
                hasActiveSubtitleText: true,
                positionSec: 110.0,
                subDelaySec: 0.0,
                loadedRanges: loaded,
                pendingRanges: const <AiSubtitleTimeRange>[
                  AiSubtitleTimeRange(0.0, 140.0),
                ],
                isFinal: false,
                elapsedSinceQueuedMs: 10000,
                elapsedSinceLastPushMs: 10000,
              );
          expect(backfill.action, AiProgressiveReloadAction.wait);
          expect(backfill.reason, AiProgressiveWaitReason.backfill);

          // Forward update forced at maxDeferMs (3500ms).
          expect(
            evaluateProgressiveReloadPolicy(
              lookupEngaged: false,
              hasExistingAiTrack: true,
              aiTrackVisible: true,
              isPlaying: true,
              hasActiveSubtitleText: true,
              positionSec: 110.0,
              subDelaySec: 0.0,
              loadedRanges: loaded,
              pendingRanges: const <AiSubtitleTimeRange>[
                AiSubtitleTimeRange(100.0, 200.0),
              ],
              isFinal: false,
              elapsedSinceQueuedMs: kAiProgressiveMaxDeferMs,
              elapsedSinceLastPushMs: 1000,
            ).action,
            AiProgressiveReloadAction.applyNow,
          );
        },
      );

      test(
        'DeferredSubtitleUpdater defers, coalesces to latest, flushes, and clears',
        () async {
          bool blocked = true;
          final List<int> applied = <int>[];
          final DeferredSubtitleUpdater<int> updater =
              DeferredSubtitleUpdater<int>(
                isBlocked: () => blocked,
                apply: applied.add,
              );

          expect(await updater.push(1), AiDeferredPushResult.deferred);
          expect(await updater.push(2), AiDeferredPushResult.deferred);
          expect(updater.hasPending, isTrue);
          expect(applied, isEmpty);

          blocked = false;
          await updater.flush();
          expect(applied, <int>[2]);
          expect(updater.hasPending, isFalse);

          blocked = true;
          await updater.push(3);
          updater.clear();
          blocked = false;
          await updater.flush();
          expect(applied, <int>[2]);
        },
      );

      test(
        'resolveProgressiveTrackState preserves none and secondary slots',
        () {
          expect(
            resolveProgressiveTrackState(
              existingSlot: AiSubtitleTrackSlot.none,
              autoActivateTrack: true,
              subsHidden: false,
            ),
            const AiProgressiveTrackPlan(
              selectPrimary: false,
              selectSecondary: false,
              unhideSubs: false,
            ),
          );
          expect(
            resolveProgressiveTrackState(
              existingSlot: AiSubtitleTrackSlot.secondary,
              autoActivateTrack: true,
              subsHidden: false,
            ),
            const AiProgressiveTrackPlan(
              selectPrimary: false,
              selectSecondary: true,
              unhideSubs: false,
            ),
          );
        },
      );

      test('selectJobFailure ensures real errors always beat Cancelled', () {
        final AiJobFailureSelection? picked = selectJobFailurePair(
          const AiCancelledException('Cancelled'),
          StateError('HTTP 401 unauthorized'),
        );
        expect(picked, isNotNull);
        expect(picked!.isCancelled, isFalse);
        expect(picked.message, contains('HTTP 401'));

        final AiJobFailureSelection? onlyCancel = selectJobFailurePair(
          const AiCancelledException('Cancelled'),
          'Cancelled',
        );
        expect(onlyCancel!.isCancelled, isTrue);
        expect(selectJobFailurePair(null, null), isNull);
      });
    },
  );
}

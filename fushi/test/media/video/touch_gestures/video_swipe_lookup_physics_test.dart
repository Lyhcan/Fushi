import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gestures.dart';

void main() {
  group('VideoSwipeLookupPhysics — start mode & adaptive curve', () {
    test(
      'directional start chooses first word going forward and last going back',
      () {
        final VideoSwipeLookupPhysics physics = VideoSwipeLookupPhysics(
          settings: const VideoSwipeLookupSettings(
            startMode: VideoSwipeLookupStartMode.directional,
          ),
        );
        expect(
          physics.start(
            tokenCount: 6,
            initialDeltaPrimary: 20.0,
            timestamp: Duration.zero,
          ),
          0,
        );
        expect(
          physics.start(
            tokenCount: 6,
            initialDeltaPrimary: -20.0,
            timestamp: Duration.zero,
          ),
          5,
        );

        final VideoSwipeLookupPhysics alwaysFirst = VideoSwipeLookupPhysics(
          settings: const VideoSwipeLookupSettings(
            startMode: VideoSwipeLookupStartMode.firstWord,
          ),
        );
        expect(
          alwaysFirst.start(
            tokenCount: 6,
            initialDeltaPrimary: -20.0,
            timestamp: Duration.zero,
          ),
          0,
        );
      },
    );

    test(
      'base step stays firm for short phrases and compacts safely for long phrases',
      () {
        final VideoSwipeLookupPhysics physics = VideoSwipeLookupPhysics(
          settings: const VideoSwipeLookupSettings(),
        );
        expect(physics.baseStepDpFor(2), 26.0);
        expect(physics.baseStepDpFor(6), 26.0);
        expect(physics.baseStepDpFor(12), 20.0);
        expect(physics.baseStepDpFor(30), 15.0);
      },
    );

    test('velocity gain scales smoothly and linear mode stays 1.0', () {
      final VideoSwipeLookupPhysics balanced = VideoSwipeLookupPhysics(
        settings: const VideoSwipeLookupSettings(
          speedCurve: VideoSwipeLookupSpeedCurve.balanced,
        ),
      );
      expect(balanced.velocityGainFor(100.0), 1.0);
      expect(balanced.velocityGainFor(565.0), inInclusiveRange(1.5, 1.9));
      expect(balanced.velocityGainFor(1200.0), closeTo(2.4, 0.001));

      final VideoSwipeLookupPhysics linear = VideoSwipeLookupPhysics(
        settings: const VideoSwipeLookupSettings(
          speedCurve: VideoSwipeLookupSpeedCurve.linear,
        ),
      );
      expect(linear.velocityGainFor(1200.0), 1.0);
    });

    test('anti-jitter deadband prevents flipping back on small wobble', () {
      final VideoSwipeLookupPhysics physics = VideoSwipeLookupPhysics(
        settings: const VideoSwipeLookupSettings(),
      );
      physics.start(
        tokenCount: 5,
        initialDeltaPrimary: 20.0,
        timestamp: Duration.zero,
      );
      // 18 dp forward (< 0.68 * 26 dp = 17.68 dp -> steps to word 1).
      final VideoSwipeLookupStepResult advance = physics.update(
        deltaPrimary: 18.0,
        velocityPrimary: 100.0,
        cumulativePerpendicular: 0.0,
        timestamp: const Duration(milliseconds: 16),
        hasPrevCue: false,
        hasNextCue: false,
      );
      expect(advance.wordIndex, 1);
      expect(advance.wordChanged, isTrue);

      // Small jitter backward (-6 dp) must NOT flip back to word 0.
      final VideoSwipeLookupStepResult jitter = physics.update(
        deltaPrimary: -6.0,
        velocityPrimary: -50.0,
        cumulativePerpendicular: 0.0,
        timestamp: const Duration(milliseconds: 32),
        hasPrevCue: false,
        hasNextCue: false,
      );
      expect(jitter.wordIndex, 1);
      expect(jitter.wordChanged, isFalse);
    });
  });

  group('VideoSwipeLookupPhysics — edge resistance & cooldown', () {
    test('builds tension before jumping edge cue and enforces cooldown', () {
      final VideoSwipeLookupPhysics physics = VideoSwipeLookupPhysics(
        settings: const VideoSwipeLookupSettings(
          edgeNavigation: true,
          edgeResistanceDp: 56.0,
        ),
      );
      physics.start(
        tokenCount: 2,
        initialDeltaPrimary: -20.0,
        timestamp: Duration.zero,
      );
      // Already at word 1 (last word). Push forward past edge resistance:
      // effective edge delta = delta * 0.75.
      final VideoSwipeLookupStepResult partial = physics.update(
        deltaPrimary: 40.0, // +30 dp tension
        velocityPrimary: 100.0,
        cumulativePerpendicular: 0.0,
        timestamp: const Duration(milliseconds: 16),
        hasPrevCue: true,
        hasNextCue: true,
      );
      expect(partial.edgeJumpDirection, 0);
      expect(partial.edgeDirection, 1);
      expect(partial.edgeTension, closeTo(30.0 / 56.0, 0.001));

      final VideoSwipeLookupStepResult trigger = physics.update(
        deltaPrimary: 40.0, // +60 dp total >= 56 dp
        velocityPrimary: 100.0,
        cumulativePerpendicular: 0.0,
        timestamp: const Duration(milliseconds: 32),
        hasPrevCue: true,
        hasNextCue: true,
      );
      expect(trigger.edgeJumpDirection, 1);

      // Immediately after jump (inside 220 ms cooldown), pushing hard does not double-jump.
      physics.onCueSwitched(newTokenCount: 1, enterFromEnd: false);
      final VideoSwipeLookupStepResult duringCooldown = physics.update(
        deltaPrimary: 100.0,
        velocityPrimary: 100.0,
        cumulativePerpendicular: 0.0,
        timestamp: const Duration(milliseconds: 100),
        hasPrevCue: true,
        hasNextCue: true,
      );
      expect(duringCooldown.edgeJumpDirection, 0);
    });
  });

  group('VideoSwipeLookupPhysics — reversible cancel hysteresis', () {
    test(
      'enters cancel at 56 dp, stays cancelled at 35 dp, exits at <= 29 dp without jump',
      () {
        final VideoSwipeLookupPhysics physics = VideoSwipeLookupPhysics(
          settings: const VideoSwipeLookupSettings(cancelThresholdDp: 56.0),
        );
        physics.start(
          tokenCount: 6,
          initialDeltaPrimary: 20.0,
          timestamp: Duration.zero,
        );
        final VideoSwipeLookupStepResult step1 = physics.update(
          deltaPrimary: 28.0,
          velocityPrimary: 100.0,
          cumulativePerpendicular: 10.0,
          timestamp: const Duration(milliseconds: 16),
          hasPrevCue: false,
          hasNextCue: false,
        );
        expect(step1.wordIndex, 1);

        // Cross cancel threshold (56 dp).
        final VideoSwipeLookupStepResult enterCancel = physics.update(
          deltaPrimary: 50.0,
          velocityPrimary: 100.0,
          cumulativePerpendicular: 58.0,
          timestamp: const Duration(milliseconds: 32),
          hasPrevCue: false,
          hasNextCue: false,
        );
        expect(enterCancel.isCancelling, isTrue);
        expect(enterCancel.cancelEntered, isTrue);
        expect(enterCancel.wordIndex, 1);

        // Inside hysteresis band (35 dp > 56 * 0.52 = 29.12 dp): stays cancelled.
        final VideoSwipeLookupStepResult midBand = physics.update(
          deltaPrimary: 40.0,
          velocityPrimary: 100.0,
          cumulativePerpendicular: 35.0,
          timestamp: const Duration(milliseconds: 48),
          hasPrevCue: false,
          hasNextCue: false,
        );
        expect(midBand.isCancelling, isTrue);
        expect(midBand.cancelExited, isFalse);
        expect(midBand.wordIndex, 1);

        // Back below exit threshold (28 dp <= 29.12 dp): reactivates at frozen word 1.
        final VideoSwipeLookupStepResult exitCancel = physics.update(
          deltaPrimary: 0.0,
          velocityPrimary: 0.0,
          cumulativePerpendicular: 28.0,
          timestamp: const Duration(milliseconds: 64),
          hasPrevCue: false,
          hasNextCue: false,
        );
        expect(exitCancel.isCancelling, isFalse);
        expect(exitCancel.cancelExited, isTrue);
        expect(exitCancel.wordIndex, 1);
      },
    );
  });

  group('Silence gap & strict snapshot-relative cue resolution (Blindagem #2)', () {
    const List<SwipeLookupCueMeta> cues = <SwipeLookupCueMeta>[
      SwipeLookupCueMeta(startMs: 1000, endMs: 3000, hasLookupableText: true),
      SwipeLookupCueMeta(startMs: 4000, endMs: 5000, hasLookupableText: false),
      SwipeLookupCueMeta(startMs: 8000, endMs: 10000, hasLookupableText: true),
    ];

    test(
      'pulls just-spoken cue within 2.5s silence even when dragging forward',
      () {
        expect(
          resolveInitialSwipeLookupCueIndex(
            cues: cues,
            effectivePositionMs: 5200, // 2.2 s after cue 0 ended
            forward: true,
          ),
          0,
        );
        // Beyond 2.5 s silence dragging forward -> pulls upcoming cue 2.
        expect(
          resolveInitialSwipeLookupCueIndex(
            cues: cues,
            effectivePositionMs: 6000, // 3.0 s after cue 0 ended
            forward: true,
          ),
          2,
        );
        // Dragging backward always pulls prior cue 0.
        expect(
          resolveInitialSwipeLookupCueIndex(
            cues: cues,
            effectivePositionMs: 6000,
            forward: false,
          ),
          0,
        );
      },
    );

    test(
      'prev/next strictly step from snapshotIndex skipping non-lookupable cues',
      () {
        expect(nextLookupableCueIndex(cues, 0), 2);
        expect(prevLookupableCueIndex(cues, 2), 0);
        expect(prevLookupableCueIndex(cues, 0), isNull);
        expect(nextLookupableCueIndex(cues, 2), isNull);
      },
    );

    test(
      'edge transition seeks ONLY when edgeNavigationMode is seek on primary stream',
      () {
        final SwipeLookupEdgeTransition? peekPrimary =
            resolveSwipeLookupEdgeTransition(
              cues: cues,
              snapshotIndex: 0,
              edgeJumpDirection: 1,
              edgeNavigationMode: VideoSwipeLookupEdgeNavigationMode.peek,
              usePrimaryStream: true,
            );
        expect(peekPrimary, isNotNull);
        expect(peekPrimary!.targetCueIndex, 2);
        expect(peekPrimary.shouldSkipToCue, isFalse);
        expect(peekPrimary.enterFromEnd, isFalse);

        final SwipeLookupEdgeTransition? seekPrimary =
            resolveSwipeLookupEdgeTransition(
              cues: cues,
              snapshotIndex: 0,
              edgeJumpDirection: 1,
              edgeNavigationMode: VideoSwipeLookupEdgeNavigationMode.seek,
              usePrimaryStream: true,
            );
        expect(seekPrimary, isNotNull);
        expect(seekPrimary!.targetCueIndex, 2);
        expect(seekPrimary.shouldSkipToCue, isTrue);
        expect(seekPrimary.enterFromEnd, isFalse);

        final SwipeLookupEdgeTransition? seekSecondaryFallback =
            resolveSwipeLookupEdgeTransition(
              cues: cues,
              snapshotIndex: 2,
              edgeJumpDirection: -1,
              edgeNavigationMode: VideoSwipeLookupEdgeNavigationMode.seek,
              usePrimaryStream: false,
            );
        expect(seekSecondaryFallback, isNotNull);
        expect(seekSecondaryFallback!.targetCueIndex, 0);
        expect(seekSecondaryFallback.shouldSkipToCue, isFalse);
        expect(seekSecondaryFallback.enterFromEnd, isTrue);
      },
    );

    test(
      'VideoSwipeLookupSettings.fromParams defaults to peek with all visual indicators ON',
      () {
        final VideoSwipeLookupSettings defaults =
            VideoSwipeLookupSettings.fromParams(const <String, Object?>{});
        expect(
          defaults.edgeNavigationMode,
          VideoSwipeLookupEdgeNavigationMode.peek,
        );
        expect(defaults.showPeekOffsetBadge, isTrue);
        expect(defaults.showEdgeIndicator, isTrue);
        expect(defaults.showCancelPill, isTrue);

        final VideoSwipeLookupSettings custom =
            VideoSwipeLookupSettings.fromParams(const <String, Object?>{
              VideoTouchParamKeys.edgeNavigationMode: 'seek',
              VideoTouchParamKeys.showPeekOffsetBadge: false,
              VideoTouchParamKeys.showEdgeIndicator: false,
              VideoTouchParamKeys.showCancelPill: false,
            });
        expect(
          custom.edgeNavigationMode,
          VideoSwipeLookupEdgeNavigationMode.seek,
        );
        expect(custom.showPeekOffsetBadge, isFalse);
        expect(custom.showEdgeIndicator, isFalse);
        expect(custom.showCancelPill, isFalse);

        final VideoSwipeLookupSettings invalidMode =
            VideoSwipeLookupSettings.fromParams(const <String, Object?>{
              VideoTouchParamKeys.edgeNavigationMode: 'unknown_future_mode',
            });
        expect(
          invalidMode.edgeNavigationMode,
          VideoSwipeLookupEdgeNavigationMode.peek,
        );
      },
    );
  });
}

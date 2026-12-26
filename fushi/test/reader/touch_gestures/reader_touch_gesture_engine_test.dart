import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/reader/touch_gestures/reader_touch_gestures.dart';

class _FakeTimer implements ReaderTouchTimer {
  _FakeTimer(this.delay, this.callback, this.owner);

  final Duration delay;
  final void Function() callback;
  final _FakeScheduler owner;
  bool cancelled = false;

  void fire() {
    if (cancelled) return;
    cancelled = true;
    owner.timers.remove(this);
    callback();
  }

  @override
  void cancel() {
    cancelled = true;
    owner.timers.remove(this);
  }
}

class _FakeScheduler {
  final List<_FakeTimer> timers = <_FakeTimer>[];

  ReaderTouchTimer schedule(Duration delay, void Function() callback) {
    final _FakeTimer t = _FakeTimer(delay, callback, this);
    timers.add(t);
    return t;
  }

  void fireAll({Duration? matchingDelay}) {
    final List<_FakeTimer> snapshot = List<_FakeTimer>.from(timers);
    for (final _FakeTimer t in snapshot) {
      if (matchingDelay == null || t.delay == matchingDelay) {
        t.fire();
      }
    }
  }
}

class _RecordingSession implements TouchContinuousSession<ReaderTouchAction> {
  _RecordingSession(this.action);

  final ReaderTouchAction action;
  int starts = 0;
  int updates = 0;
  int ends = 0;
  int cancels = 0;
  double lastCumulativePrimary = 0;

  @override
  void onStart(TouchContinuousStart<ReaderTouchAction> event) {
    starts++;
  }

  @override
  void onUpdate(TouchContinuousUpdate event) {
    updates++;
    lastCumulativePrimary = event.cumulativePrimary;
  }

  @override
  void onEnd(TouchContinuousEnd event) {
    ends++;
  }

  @override
  void onCancel() {
    cancels++;
  }
}

class _TestHost implements ReaderTouchEngineHost {
  _TestHost({required this.config, required this.mode});

  @override
  ReaderTouchGestureConfig config;

  @override
  TouchOrientation orientation = TouchOrientation.portrait;

  @override
  TouchPlatform platform = TouchPlatform.android;

  @override
  ReaderTouchModeContext mode;

  @override
  bool suspended = false;

  final List<ReaderTouchAction> discreteActions = <ReaderTouchAction>[];
  final List<ReaderTouchAction> holdStarts = <ReaderTouchAction>[];
  final List<double> holdMoveDx = <double>[];
  final List<(ReaderTouchAction action, bool cancelled)> holdEnds =
      <(ReaderTouchAction, bool)>[];
  final List<_RecordingSession> sessions = <_RecordingSession>[];
  final List<(int pointer, ReaderTouchArenaDecision decision)> arenaDecisions =
      <(int, ReaderTouchArenaDecision)>[];
  int haptics = 0;
  TouchContinuousSession<ReaderTouchAction>? Function(
    TouchContinuousStart<ReaderTouchAction> start,
  )?
  sessionFactory;

  @override
  void onDiscreteAction(
    ReaderTouchGesture gesture, {
    required TouchPoint localPos,
    required TouchPoint globalPos,
    required TouchSize surfaceSize,
  }) => discreteActions.add(gesture.action);

  @override
  void onHoldStart(
    ReaderTouchGesture gesture, {
    required TouchPoint localPos,
    required TouchPoint globalPos,
    required TouchSize surfaceSize,
  }) => holdStarts.add(gesture.action);

  @override
  void onHoldMove(
    ReaderTouchGesture gesture, {
    required double dxFromAnchor,
    required double dyFromAnchor,
    required TouchPoint localPos,
    required TouchPoint globalPos,
  }) => holdMoveDx.add(dxFromAnchor);

  @override
  void onHoldEnd(ReaderTouchGesture gesture, {required bool cancelled}) =>
      holdEnds.add((gesture.action, cancelled));

  @override
  TouchContinuousSession<ReaderTouchAction>? createContinuousSession(
    TouchContinuousStart<ReaderTouchAction> start,
  ) {
    final TouchContinuousSession<ReaderTouchAction>? custom = sessionFactory
        ?.call(start);
    if (custom != null) return custom;
    final _RecordingSession s = _RecordingSession(start.action);
    sessions.add(s);
    return s;
  }

  @override
  void onHapticFeedback() => haptics++;

  @override
  void onArenaDecision(int pointer, ReaderTouchArenaDecision decision) =>
      arenaDecisions.add((pointer, decision));
}

const ReaderTouchModeContext _kAudiobookMobileMode = ReaderTouchModeContext(
  isContinuous: false,
  isVerticalWriting: true,
  isPaginatedOrCurl: true,
  isVnMode: false,
  isLyricsMode: false,
  hasAudiobook: true,
  canControlBrightness: true,
  swipeToLookupRuntimeEnabled: false,
);

const ReaderTouchModeContext _kSilentMobileMode = ReaderTouchModeContext(
  isContinuous: false,
  isVerticalWriting: true,
  isPaginatedOrCurl: true,
  isVnMode: false,
  isLyricsMode: false,
  hasAudiobook: false,
  canControlBrightness: true,
  swipeToLookupRuntimeEnabled: false,
);

void main() {
  group('Trackpad arbitration (holdAndRelease vs audiobookScrubSeek)', () {
    test(
      '(a) quick tap (< 450 ms, < 12 dp) fires singleTap immediately without hold or seek',
      () {
        final _FakeScheduler scheduler = _FakeScheduler();
        final _TestHost host = _TestHost(
          config: ReaderTouchGesturePresets.fushiDefault(),
          mode: _kAudiobookMobileMode,
        );
        final ReaderTouchGestureEngine engine = ReaderTouchGestureEngine(
          host: host,
          surfaceKind: ReaderTouchSurfaceKind.trackpad,
          scheduleTimer: scheduler.schedule,
        );

        engine.handlePointerDown(
          pointer: 1,
          localPos: const TouchPoint(200, 30),
          globalPos: const TouchPoint(200, 810),
          surfaceSize: const TouchSize(400, 60),
          viewportSize: const TouchSize(400, 860),
          systemGestureInsets: const ReaderTouchEdgeInsets(bottom: 20),
          timestamp: const Duration(milliseconds: 0),
          normalizedX: 0.5,
          normalizedY: 0.96,
        );
        engine.handlePointerUp(
          pointer: 1,
          localPos: const TouchPoint(204, 30),
          globalPos: const TouchPoint(204, 810),
          surfaceSize: const TouchSize(400, 60),
          timestamp: const Duration(milliseconds: 120),
        );

        expect(host.discreteActions, <ReaderTouchAction>[
          ReaderTouchAction.togglePlayPause,
        ]);
        expect(host.holdStarts, isEmpty);
        expect(host.sessions, isEmpty);
        expect(scheduler.timers, isEmpty);
      },
    );

    test(
      '(b) immediate horizontal drag (>= 12 dp before 450 ms) runs audiobookScrubSeek without temporarySpeed',
      () {
        final _FakeScheduler scheduler = _FakeScheduler();
        final _TestHost host = _TestHost(
          config: ReaderTouchGesturePresets.fushiDefault(),
          mode: _kAudiobookMobileMode,
        );
        final ReaderTouchGestureEngine engine = ReaderTouchGestureEngine(
          host: host,
          surfaceKind: ReaderTouchSurfaceKind.trackpad,
          scheduleTimer: scheduler.schedule,
        );

        engine.handlePointerDown(
          pointer: 2,
          localPos: const TouchPoint(200, 30),
          globalPos: const TouchPoint(200, 810),
          surfaceSize: const TouchSize(400, 60),
          viewportSize: const TouchSize(400, 860),
          systemGestureInsets: const ReaderTouchEdgeInsets(bottom: 20),
          timestamp: const Duration(milliseconds: 0),
          normalizedX: 0.5,
          normalizedY: 0.96,
        );
        engine.handlePointerMove(
          pointer: 2,
          localPos: const TouchPoint(216, 30),
          globalPos: const TouchPoint(216, 810),
          surfaceSize: const TouchSize(400, 60),
          timestamp: const Duration(milliseconds: 60),
        );
        // Even if hold timer existed, it must have been cancelled.
        scheduler.fireAll();
        engine.handlePointerMove(
          pointer: 2,
          localPos: const TouchPoint(260, 30),
          globalPos: const TouchPoint(260, 810),
          surfaceSize: const TouchSize(400, 60),
          timestamp: const Duration(milliseconds: 120),
        );
        engine.handlePointerUp(
          pointer: 2,
          localPos: const TouchPoint(260, 30),
          globalPos: const TouchPoint(260, 810),
          surfaceSize: const TouchSize(400, 60),
          timestamp: const Duration(milliseconds: 150),
        );

        expect(host.holdStarts, isEmpty);
        expect(host.discreteActions, isEmpty);
        expect(host.sessions, hasLength(1));
        expect(
          host.sessions.single.action,
          ReaderTouchAction.audiobookScrubSeek,
        );
        expect(host.sessions.single.starts, 1);
        expect(host.sessions.single.updates, 1);
        expect(host.sessions.single.ends, 1);
        expect(host.sessions.single.cancels, 0);
      },
    );

    test(
      '(c) stationary hold (>= 450 ms, < 12 dp) activates temporarySpeed and dragging horizontally modulates speed instead of scrubbing',
      () {
        final _FakeScheduler scheduler = _FakeScheduler();
        final _TestHost host = _TestHost(
          config: ReaderTouchGesturePresets.fushiDefault(),
          mode: _kAudiobookMobileMode,
        );
        final ReaderTouchGestureEngine engine = ReaderTouchGestureEngine(
          host: host,
          surfaceKind: ReaderTouchSurfaceKind.trackpad,
          scheduleTimer: scheduler.schedule,
        );

        engine.handlePointerDown(
          pointer: 3,
          localPos: const TouchPoint(200, 30),
          globalPos: const TouchPoint(200, 810),
          surfaceSize: const TouchSize(400, 60),
          viewportSize: const TouchSize(400, 860),
          systemGestureInsets: const ReaderTouchEdgeInsets(bottom: 20),
          timestamp: const Duration(milliseconds: 0),
          normalizedX: 0.5,
          normalizedY: 0.96,
        );
        scheduler.fireAll(matchingDelay: const Duration(milliseconds: 450));
        expect(host.holdStarts, <ReaderTouchAction>[
          ReaderTouchAction.temporarySpeed,
        ]);

        // Now drag horizontally while holding: MUST modulate speed, NEVER scrub.
        engine.handlePointerMove(
          pointer: 3,
          localPos: const TouchPoint(260, 30),
          globalPos: const TouchPoint(260, 810),
          surfaceSize: const TouchSize(400, 60),
          timestamp: const Duration(milliseconds: 520),
        );
        expect(host.sessions, isEmpty);
        expect(host.holdMoveDx, <double>[60.0]);
        expect(
          ReaderTouchGestureEngine.modulatedHoldSpeedFor(2.0, 60.0),
          closeTo(2.3, 0.001),
        );

        // Cancel reverts hold cleanly without scrub seek.
        engine.handlePointerCancel(pointer: 3);
        expect(host.holdEnds, <(ReaderTouchAction, bool)>[
          (ReaderTouchAction.temporarySpeed, true),
        ]);
        expect(host.sessions, isEmpty);
      },
    );

    test('cancel during audiobookScrubSeek invokes onCancel without onEnd', () {
      final _FakeScheduler scheduler = _FakeScheduler();
      final _TestHost host = _TestHost(
        config: ReaderTouchGesturePresets.fushiDefault(),
        mode: _kAudiobookMobileMode,
      );
      final ReaderTouchGestureEngine engine = ReaderTouchGestureEngine(
        host: host,
        surfaceKind: ReaderTouchSurfaceKind.trackpad,
        scheduleTimer: scheduler.schedule,
      );

      engine.handlePointerDown(
        pointer: 4,
        localPos: const TouchPoint(180, 30),
        globalPos: const TouchPoint(180, 810),
        surfaceSize: const TouchSize(400, 60),
        viewportSize: const TouchSize(400, 860),
        systemGestureInsets: const ReaderTouchEdgeInsets(bottom: 20),
        timestamp: Duration.zero,
        normalizedX: 0.45,
        normalizedY: 0.96,
      );
      engine.handlePointerMove(
        pointer: 4,
        localPos: const TouchPoint(210, 30),
        globalPos: const TouchPoint(210, 810),
        surfaceSize: const TouchSize(400, 60),
        timestamp: const Duration(milliseconds: 40),
      );
      engine.cancelActiveSession();

      expect(host.sessions.single.starts, 1);
      expect(host.sessions.single.ends, 0);
      expect(host.sessions.single.cancels, 1);
    });
  });

  group('Page selective arena', () {
    test(
      'swipeToLookup is strict pass-through in R2 (center reading area never enters arena)',
      () {
        final _TestHost host = _TestHost(
          config: ReaderTouchGesturePresets.fushiDefault(),
          mode: _kAudiobookMobileMode,
        );
        final ReaderTouchGestureEngine engine = ReaderTouchGestureEngine(
          host: host,
          surfaceKind: ReaderTouchSurfaceKind.page,
        );

        expect(
          engine.hasArenaCandidateAt(
            nx: 0.5,
            ny: 0.4,
            globalPos: const TouchPoint(200, 340),
            viewportSize: const TouchSize(400, 860),
            systemGestureInsets: ReaderTouchEdgeInsets.zero,
          ),
          isFalse,
        );
      },
    );

    test(
      'silent book excludes right Volume rail and collapses Trackpad strip',
      () {
        final ReaderTouchGestureConfig config =
            ReaderTouchGesturePresets.fushiDefault();
        final _TestHost host = _TestHost(
          config: config,
          mode: _kSilentMobileMode,
        );
        final ReaderTouchGestureEngine engine = ReaderTouchGestureEngine(
          host: host,
          surfaceKind: ReaderTouchSurfaceKind.page,
        );

        expect(
          hasExecutableReaderTrackpadGestures(
            config: config,
            orientation: TouchOrientation.portrait,
            mode: _kSilentMobileMode,
          ),
          isFalse,
        );
        // Right upper rail (volume) excluded when no audiobook.
        expect(
          engine.hasArenaCandidateAt(
            nx: 0.92,
            ny: 0.35,
            globalPos: const TouchPoint(368, 300),
            viewportSize: const TouchSize(400, 860),
            systemGestureInsets: ReaderTouchEdgeInsets.zero,
          ),
          isFalse,
        );
        // Left upper rail (brightness) stays available outside 16 dp edge.
        expect(
          engine.hasArenaCandidateAt(
            nx: 0.08,
            ny: 0.35,
            globalPos: const TouchPoint(32, 300),
            viewportSize: const TouchSize(400, 860),
            systemGestureInsets: ReaderTouchEdgeInsets.zero,
          ),
          isTrue,
        );
        // Inside 16 dp left system edge is rejected for drag gestures.
        expect(
          engine.hasArenaCandidateAt(
            nx: 0.02,
            ny: 0.35,
            globalPos: const TouchPoint(8, 300),
            viewportSize: const TouchSize(400, 860),
            systemGestureInsets: ReaderTouchEdgeInsets.zero,
          ),
          isFalse,
        );
      },
    );

    test(
      'upper Brightness rail yields in 0 ms on tap-up (M2), 180 ms stationary (drag-select), and 7 dp wrong-axis',
      () {
        final _FakeScheduler scheduler = _FakeScheduler();
        final _TestHost host = _TestHost(
          config: ReaderTouchGesturePresets.fushiDefault(),
          mode: _kAudiobookMobileMode,
        );
        final ReaderTouchGestureEngine engine = ReaderTouchGestureEngine(
          host: host,
          surfaceKind: ReaderTouchSurfaceKind.page,
          scheduleTimer: scheduler.schedule,
        );

        // 1) Tap up -> immediate reject.
        engine.handlePointerDown(
          pointer: 10,
          localPos: const TouchPoint(40, 260),
          globalPos: const TouchPoint(40, 260),
          surfaceSize: const TouchSize(400, 860),
          viewportSize: const TouchSize(400, 860),
          systemGestureInsets: ReaderTouchEdgeInsets.zero,
          timestamp: Duration.zero,
          normalizedX: 0.1,
          normalizedY: 0.3,
        );
        engine.handlePointerUp(
          pointer: 10,
          localPos: const TouchPoint(40, 260),
          globalPos: const TouchPoint(40, 260),
          surfaceSize: const TouchSize(400, 860),
          timestamp: const Duration(milliseconds: 50),
        );
        expect(host.arenaDecisions.last, (10, ReaderTouchArenaDecision.reject));

        // 2) Stationary 180 ms -> reject (allows 400 ms text select / 550 ms image).
        engine.handlePointerDown(
          pointer: 11,
          localPos: const TouchPoint(40, 260),
          globalPos: const TouchPoint(40, 260),
          surfaceSize: const TouchSize(400, 860),
          viewportSize: const TouchSize(400, 860),
          systemGestureInsets: ReaderTouchEdgeInsets.zero,
          timestamp: Duration.zero,
          normalizedX: 0.1,
          normalizedY: 0.3,
        );
        scheduler.fireAll(
          matchingDelay: const Duration(
            milliseconds: ReaderTouchGestureEngine.kPageStationaryYieldMs,
          ),
        );
        expect(host.arenaDecisions.last, (11, ReaderTouchArenaDecision.reject));
        engine.handlePointerCancel(pointer: 11);

        // 3) 8 dp horizontal move on vertical rail -> immediate reject.
        engine.handlePointerDown(
          pointer: 12,
          localPos: const TouchPoint(40, 260),
          globalPos: const TouchPoint(40, 260),
          surfaceSize: const TouchSize(400, 860),
          viewportSize: const TouchSize(400, 860),
          systemGestureInsets: ReaderTouchEdgeInsets.zero,
          timestamp: Duration.zero,
          normalizedX: 0.1,
          normalizedY: 0.3,
        );
        engine.handlePointerMove(
          pointer: 12,
          localPos: const TouchPoint(48, 260),
          globalPos: const TouchPoint(48, 260),
          surfaceSize: const TouchSize(400, 860),
          timestamp: const Duration(milliseconds: 24),
        );
        expect(host.arenaDecisions.last, (12, ReaderTouchArenaDecision.reject));
      },
    );

    test(
      'vertical drag on Brightness rail wins arena and drives Auto step + revert on cancel',
      () {
        final List<String> brightnessEvents = <String>[];
        final _TestHost host = _TestHost(
          config: ReaderTouchGesturePresets.fushiDefault(),
          mode: _kAudiobookMobileMode,
        );
        host.sessionFactory = (TouchContinuousStart<ReaderTouchAction> start) {
          return TouchBrightnessDragSession<ReaderTouchAction>(
            startBrightness: 0.10,
            startedInAuto: false,
            sensitivityPx: 200,
            onManualChanged: (double level) =>
                brightnessEvents.add('m:${level.toStringAsFixed(2)}'),
            onEnterAuto: () => brightnessEvents.add('auto'),
            onRevertManual: (double level) =>
                brightnessEvents.add('rev:${level.toStringAsFixed(2)}'),
            onRevertAuto: () => brightnessEvents.add('rev:auto'),
          );
        };
        final ReaderTouchGestureEngine engine = ReaderTouchGestureEngine(
          host: host,
          surfaceKind: ReaderTouchSurfaceKind.page,
        );

        engine.handlePointerDown(
          pointer: 20,
          localPos: const TouchPoint(40, 260),
          globalPos: const TouchPoint(40, 260),
          surfaceSize: const TouchSize(400, 860),
          viewportSize: const TouchSize(400, 860),
          systemGestureInsets: ReaderTouchEdgeInsets.zero,
          timestamp: Duration.zero,
          normalizedX: 0.1,
          normalizedY: 0.3,
        );
        engine.handlePointerMove(
          pointer: 20,
          localPos: const TouchPoint(40, 276),
          globalPos: const TouchPoint(40, 276),
          surfaceSize: const TouchSize(400, 860),
          timestamp: const Duration(milliseconds: 20),
        );
        // Drag past 0% (0.10 * 200 = 20 px) + 28 px overscroll threshold -> Auto.
        engine.handlePointerMove(
          pointer: 20,
          localPos: const TouchPoint(40, 330),
          globalPos: const TouchPoint(40, 330),
          surfaceSize: const TouchSize(400, 860),
          timestamp: const Duration(milliseconds: 60),
        );
        // 2nd finger rejected without cancelling active drag.
        engine.handlePointerDown(
          pointer: 21,
          localPos: const TouchPoint(44, 280),
          globalPos: const TouchPoint(44, 280),
          surfaceSize: const TouchSize(400, 860),
          viewportSize: const TouchSize(400, 860),
          systemGestureInsets: ReaderTouchEdgeInsets.zero,
          timestamp: const Duration(milliseconds: 70),
          normalizedX: 0.11,
          normalizedY: 0.32,
        );
        engine.handlePointerCancel(pointer: 20);

        expect(host.arenaDecisions, <(int, ReaderTouchArenaDecision)>[
          (20, ReaderTouchArenaDecision.accept),
          (21, ReaderTouchArenaDecision.reject),
        ]);
        expect(brightnessEvents, contains('auto'));
        expect(brightnessEvents.last, 'rev:0.10');
      },
    );
  });
}

import 'package:test/test.dart';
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
  final List<ReaderTouchHapticEvent> hapticEvents = <ReaderTouchHapticEvent>[];
  int get haptics => hapticEvents.length;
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
  void onHapticFeedback(ReaderTouchHapticEvent event) =>
      hapticEvents.add(event);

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
      'R4a: swipeToLookup enters arena when enabled, allows Lyrics selectively, and protects vertical-rl scroll',
      () {
        const ReaderTouchModeContext enabledPagedVertical =
            ReaderTouchModeContext(
              isContinuous: false,
              isVerticalWriting: true,
              isPaginatedOrCurl: true,
              isVnMode: false,
              isLyricsMode: false,
              hasAudiobook: true,
              canControlBrightness: true,
              swipeToLookupRuntimeEnabled: true,
            );
        final ReaderTouchGestureEngine pagedEngine = ReaderTouchGestureEngine(
          host: _TestHost(
            config: ReaderTouchGesturePresets.fushiDefault(),
            mode: enabledPagedVertical,
          ),
          surfaceKind: ReaderTouchSurfaceKind.page,
        );
        expect(
          pagedEngine.hasArenaCandidateAt(
            nx: 0.5,
            ny: 0.4,
            globalPos: const TouchPoint(200, 340),
            viewportSize: const TouchSize(400, 860),
            systemGestureInsets: ReaderTouchEdgeInsets.zero,
          ),
          isTrue,
        );

        // Continuous vertical-rl: native scrollLeft owns dragHorizontal.
        const ReaderTouchModeContext continuousVertical =
            ReaderTouchModeContext(
              isContinuous: true,
              isVerticalWriting: true,
              isPaginatedOrCurl: false,
              isVnMode: false,
              isLyricsMode: false,
              hasAudiobook: true,
              canControlBrightness: true,
              swipeToLookupRuntimeEnabled: true,
            );
        expect(isReaderHorizontalScrollNative(continuousVertical), isTrue);
        final ReaderTouchGestureEngine contVertEngine =
            ReaderTouchGestureEngine(
              host: _TestHost(
                config: ReaderTouchGesturePresets.fushiDefault(),
                mode: continuousVertical,
              ),
              surfaceKind: ReaderTouchSurfaceKind.page,
            );
        expect(
          contVertEngine.hasArenaCandidateAt(
            nx: 0.5,
            ny: 0.4,
            globalPos: const TouchPoint(200, 340),
            viewportSize: const TouchSize(400, 860),
            systemGestureInsets: ReaderTouchEdgeInsets.zero,
          ),
          isFalse,
        );

        // Lyrics horizontal: allows swipeToLookup ONLY (EPUB actions blocked).
        const ReaderTouchModeContext lyricsHoriz = ReaderTouchModeContext(
          isContinuous: true,
          isVerticalWriting: true,
          isPaginatedOrCurl: false,
          isVnMode: false,
          isLyricsMode: true,
          isLyricsVerticalWriting: false,
          hasAudiobook: true,
          canControlBrightness: true,
          swipeToLookupRuntimeEnabled: true,
        );
        expect(isReaderHorizontalScrollNative(lyricsHoriz), isFalse);
        expect(
          isReaderTouchActionExecutable(
            ReaderTouchAction.swipeToLookup,
            lyricsHoriz,
          ),
          isTrue,
        );
        expect(
          isReaderTouchActionExecutable(
            ReaderTouchAction.toggleControls,
            lyricsHoriz,
          ),
          isFalse,
        );
        expect(
          isReaderTouchActionExecutable(
            ReaderTouchAction.nextPage,
            lyricsHoriz,
          ),
          isFalse,
        );
        final ReaderTouchGestureEngine lyricsHorizEngine =
            ReaderTouchGestureEngine(
              host: _TestHost(
                config: ReaderTouchGesturePresets.fushiDefault(),
                mode: lyricsHoriz,
              ),
              surfaceKind: ReaderTouchSurfaceKind.page,
            );
        expect(
          lyricsHorizEngine.hasArenaCandidateAt(
            nx: 0.5,
            ny: 0.4,
            globalPos: const TouchPoint(200, 340),
            viewportSize: const TouchSize(400, 860),
            systemGestureInsets: ReaderTouchEdgeInsets.zero,
          ),
          isTrue,
        );

        // Lyrics vertical-rl: protects native horizontal scrollLeft.
        const ReaderTouchModeContext lyricsVert = ReaderTouchModeContext(
          isContinuous: true,
          isVerticalWriting: false,
          isPaginatedOrCurl: false,
          isVnMode: false,
          isLyricsMode: true,
          isLyricsVerticalWriting: true,
          hasAudiobook: true,
          canControlBrightness: true,
          swipeToLookupRuntimeEnabled: true,
        );
        expect(isReaderHorizontalScrollNative(lyricsVert), isTrue);
        final ReaderTouchGesture dragVertSwipe = ReaderTouchGesture(
          id: 'vert_swipe',
          area: TouchGestureArea.freeRect(
            NormalizedRect.clamped(
              left: 0.0,
              top: 0.0,
              right: 1.0,
              bottom: 1.0,
            ),
          ),
          trigger: TouchTrigger.dragVertical,
          action: ReaderTouchAction.swipeToLookup,
          enabled: true,
        );
        final ReaderTouchGesture dragHorizSwipe = ReaderTouchGesture(
          id: 'horiz_swipe',
          area: TouchGestureArea.freeRect(
            NormalizedRect.clamped(
              left: 0.0,
              top: 0.0,
              right: 1.0,
              bottom: 1.0,
            ),
          ),
          trigger: TouchTrigger.dragHorizontal,
          action: ReaderTouchAction.swipeToLookup,
          enabled: true,
        );
        expect(
          isReaderGestureExecutableInMode(dragHorizSwipe, lyricsVert),
          isFalse,
        );
        expect(
          isReaderGestureExecutableInMode(dragVertSwipe, lyricsVert),
          isTrue,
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
        // Inside 16 dp left system edge, vertical drag (brightness) stays free
        // because directional protection only blocks horizontal inward motion.
        expect(
          engine.hasArenaCandidateAt(
            nx: 0.02,
            ny: 0.35,
            globalPos: const TouchPoint(8, 300),
            viewportSize: const TouchSize(400, 860),
            systemGestureInsets: ReaderTouchEdgeInsets.zero,
          ),
          isTrue,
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

  group('Phase R3a typed haptics', () {
    test(
      'trackpad tap emits discreteAction only under trackpadAndGestures scope',
      () {
        final _FakeScheduler scheduler = _FakeScheduler();
        final ReaderTouchGestureConfig allHaptics =
            ReaderTouchGesturePresets.fushiDefault();
        final _TestHost host = _TestHost(
          config: allHaptics,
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
          surfaceSize: const TouchSize(400, 56),
          viewportSize: const TouchSize(400, 860),
          systemGestureInsets: ReaderTouchEdgeInsets.zero,
          timestamp: Duration.zero,
          normalizedX: 0.5,
          normalizedY: 0.96,
        );
        engine.handlePointerUp(
          pointer: 1,
          localPos: const TouchPoint(200, 30),
          globalPos: const TouchPoint(200, 810),
          surfaceSize: const TouchSize(400, 56),
          timestamp: const Duration(milliseconds: 50),
        );
        expect(host.hapticEvents, <ReaderTouchHapticEvent>[
          ReaderTouchHapticEvent.discreteAction,
        ]);

        // Under holdAndBoundariesOnly, discrete taps are silent while holds fire.
        host.hapticEvents.clear();
        host.config = allHaptics.withTrackpadSettings(
          allHaptics.trackpadSettings.copyWith(
            hapticScope: ReaderTouchHapticScope.holdAndBoundariesOnly,
          ),
        );
        engine.handlePointerDown(
          pointer: 2,
          localPos: const TouchPoint(200, 30),
          globalPos: const TouchPoint(200, 810),
          surfaceSize: const TouchSize(400, 56),
          viewportSize: const TouchSize(400, 860),
          systemGestureInsets: ReaderTouchEdgeInsets.zero,
          timestamp: const Duration(milliseconds: 100),
          normalizedX: 0.5,
          normalizedY: 0.96,
        );
        engine.handlePointerUp(
          pointer: 2,
          localPos: const TouchPoint(200, 30),
          globalPos: const TouchPoint(200, 810),
          surfaceSize: const TouchSize(400, 56),
          timestamp: const Duration(milliseconds: 150),
        );
        expect(host.hapticEvents, isEmpty);

        engine.handlePointerDown(
          pointer: 3,
          localPos: const TouchPoint(200, 30),
          globalPos: const TouchPoint(200, 810),
          surfaceSize: const TouchSize(400, 56),
          viewportSize: const TouchSize(400, 860),
          systemGestureInsets: ReaderTouchEdgeInsets.zero,
          timestamp: const Duration(milliseconds: 200),
          normalizedX: 0.5,
          normalizedY: 0.96,
        );
        scheduler.fireAll(matchingDelay: const Duration(milliseconds: 450));
        expect(host.hapticEvents, <ReaderTouchHapticEvent>[
          ReaderTouchHapticEvent.holdStart,
        ]);
        engine.cancelActiveSession();

        // Master switch off silences both.
        host.hapticEvents.clear();
        host.config = allHaptics.copyWith(
          settings: allHaptics.settings.copyWith(hapticFeedbackEnabled: false),
        );
        engine.handlePointerDown(
          pointer: 4,
          localPos: const TouchPoint(200, 30),
          globalPos: const TouchPoint(200, 810),
          surfaceSize: const TouchSize(400, 56),
          viewportSize: const TouchSize(400, 860),
          systemGestureInsets: ReaderTouchEdgeInsets.zero,
          timestamp: const Duration(milliseconds: 800),
          normalizedX: 0.5,
          normalizedY: 0.96,
        );
        engine.handlePointerUp(
          pointer: 4,
          localPos: const TouchPoint(200, 30),
          globalPos: const TouchPoint(200, 810),
          surfaceSize: const TouchSize(400, 56),
          timestamp: const Duration(milliseconds: 840),
        );
        expect(host.hapticEvents, isEmpty);
      },
    );

    test(
      'directional system-edge protection filters strictly by inward direction',
      () {
        final ReaderSystemEdgeMask leftEdge = ReaderSystemEdgeMask.fromPoint(
          globalPos: const TouchPoint(8, 400),
          viewportSize: const TouchSize(400, 860),
          safeEdges: const ReaderTouchEdgeInsets(
            left: 20,
            top: 24,
            right: 20,
            bottom: 24,
          ),
        );
        expect(leftEdge.inLeft, isTrue);
        expect(leftEdge.inRight, isFalse);
        expect(leftEdge.inTop, isFalse);
        expect(leftEdge.inBottom, isFalse);

        // Left edge: horizontal inward (dx > 0) blocked; vertical & outward free.
        expect(
          isReaderMotionBlockedBySystemEdges(
            avoidSystemEdges: true,
            edges: leftEdge,
            axis: TouchAxis.horizontal,
            primaryDelta: 12,
          ),
          isTrue,
        );
        expect(
          isReaderMotionBlockedBySystemEdges(
            avoidSystemEdges: true,
            edges: leftEdge,
            axis: TouchAxis.horizontal,
            primaryDelta: -12,
          ),
          isFalse,
        );
        expect(
          isReaderMotionBlockedBySystemEdges(
            avoidSystemEdges: true,
            edges: leftEdge,
            axis: TouchAxis.vertical,
            primaryDelta: -20,
          ),
          isFalse,
        );
        expect(
          isReaderMotionBlockedBySystemEdges(
            avoidSystemEdges: true,
            edges: leftEdge,
            axis: TouchAxis.vertical,
            primaryDelta: 20,
          ),
          isFalse,
        );

        // Right edge: dx < 0 blocked; vertical free.
        const ReaderSystemEdgeMask rightEdge = ReaderSystemEdgeMask(
          inRight: true,
        );
        expect(
          isReaderMotionBlockedBySystemEdges(
            avoidSystemEdges: true,
            edges: rightEdge,
            axis: TouchAxis.horizontal,
            primaryDelta: -10,
          ),
          isTrue,
        );
        expect(
          isReaderMotionBlockedBySystemEdges(
            avoidSystemEdges: true,
            edges: rightEdge,
            axis: TouchAxis.horizontal,
            primaryDelta: 10,
          ),
          isFalse,
        );
        expect(
          isReaderMotionBlockedBySystemEdges(
            avoidSystemEdges: true,
            edges: rightEdge,
            axis: TouchAxis.vertical,
            primaryDelta: -15,
          ),
          isFalse,
        );

        // Top edge: dy > 0 blocked; horizontal free.
        const ReaderSystemEdgeMask topEdge = ReaderSystemEdgeMask(inTop: true);
        expect(
          isReaderMotionBlockedBySystemEdges(
            avoidSystemEdges: true,
            edges: topEdge,
            axis: TouchAxis.vertical,
            primaryDelta: 10,
          ),
          isTrue,
        );
        expect(
          isReaderMotionBlockedBySystemEdges(
            avoidSystemEdges: true,
            edges: topEdge,
            axis: TouchAxis.vertical,
            primaryDelta: -10,
          ),
          isFalse,
        );
        expect(
          isReaderMotionBlockedBySystemEdges(
            avoidSystemEdges: true,
            edges: topEdge,
            axis: TouchAxis.horizontal,
            primaryDelta: 10,
          ),
          isFalse,
        );

        // Bottom edge: dy < 0 blocked; horizontal free.
        const ReaderSystemEdgeMask bottomEdge = ReaderSystemEdgeMask(
          inBottom: true,
        );
        expect(
          isReaderMotionBlockedBySystemEdges(
            avoidSystemEdges: true,
            edges: bottomEdge,
            axis: TouchAxis.vertical,
            primaryDelta: -10,
          ),
          isTrue,
        );
        expect(
          isReaderMotionBlockedBySystemEdges(
            avoidSystemEdges: true,
            edges: bottomEdge,
            axis: TouchAxis.vertical,
            primaryDelta: 10,
          ),
          isFalse,
        );
        expect(
          isReaderMotionBlockedBySystemEdges(
            avoidSystemEdges: true,
            edges: bottomEdge,
            axis: TouchAxis.horizontal,
            primaryDelta: -10,
          ),
          isFalse,
        );

        // Toggle OFF unlocks every direction.
        expect(
          isReaderMotionBlockedBySystemEdges(
            avoidSystemEdges: false,
            edges: const ReaderSystemEdgeMask(
              inLeft: true,
              inRight: true,
              inTop: true,
              inBottom: true,
            ),
            axis: TouchAxis.horizontal,
            primaryDelta: 20,
          ),
          isFalse,
        );

        // Taps and holds always allowed in system edges.
        const ReaderSystemEdgeMask corner = ReaderSystemEdgeMask(
          inLeft: true,
          inTop: true,
        );
        expect(
          canReaderTriggerStartInSystemEdges(
            trigger: TouchTrigger.singleTap,
            edges: corner,
            avoidSystemEdges: true,
          ),
          isTrue,
        );
        expect(
          canReaderTriggerStartInSystemEdges(
            trigger: TouchTrigger.longPress,
            edges: corner,
            avoidSystemEdges: true,
          ),
          isTrue,
        );
        expect(
          canReaderTriggerStartInSystemEdges(
            trigger: TouchTrigger.swipeRight,
            edges: corner,
            avoidSystemEdges: true,
          ),
          isFalse,
        );
        expect(
          canReaderTriggerStartInSystemEdges(
            trigger: TouchTrigger.swipeDown,
            edges: corner,
            avoidSystemEdges: true,
          ),
          isFalse,
        );
        expect(
          canReaderTriggerStartInSystemEdges(
            trigger: TouchTrigger.swipeUp,
            edges: corner,
            avoidSystemEdges: true,
          ),
          isTrue,
        );
        expect(
          canReaderTriggerStartInSystemEdges(
            trigger: TouchTrigger.swipeLeft,
            edges: corner,
            avoidSystemEdges: true,
          ),
          isTrue,
        );
      },
    );

    test(
      'vertical drag along left edge claims & runs while horizontal swipe right yields',
      () {
        final _FakeScheduler scheduler = _FakeScheduler();
        final ReaderTouchGestureConfig cfg = ReaderTouchGesturePresets.empty()
            .addGesture(
              profileId: 'default',
              orientation: TouchOrientation.portrait,
              gesture: ReaderTouchGesture(
                id: 'left_edge_brightness',
                trigger: TouchTrigger.dragVertical,
                action: ReaderTouchAction.adjustBrightness,
                area: TouchGestureArea.freeRect(
                  NormalizedRect.clamped(
                    left: 0.0,
                    top: 0.15,
                    right: 0.15,
                    bottom: 0.85,
                    minSpan: kReaderTouchMinFreeRectSpan,
                  ),
                  minSpan: kReaderTouchMinFreeRectSpan,
                ),
              ),
            )
            .addGesture(
              profileId: 'default',
              orientation: TouchOrientation.portrait,
              gesture: ReaderTouchGesture(
                id: 'left_edge_swipe_right',
                trigger: TouchTrigger.swipeRight,
                action: ReaderTouchAction.previousPage,
                area: TouchGestureArea.freeRect(
                  NormalizedRect.clamped(
                    left: 0.0,
                    top: 0.15,
                    right: 0.15,
                    bottom: 0.85,
                    minSpan: kReaderTouchMinFreeRectSpan,
                  ),
                  minSpan: kReaderTouchMinFreeRectSpan,
                ),
              ),
            );
        final _TestHost host = _TestHost(
          config: cfg,
          mode: _kAudiobookMobileMode,
        );
        final ReaderTouchGestureEngine engine = ReaderTouchGestureEngine(
          host: host,
          surfaceKind: ReaderTouchSurfaceKind.page,
          scheduleTimer: scheduler.schedule,
        );

        // Arena candidate MUST remain true on left edge for vertical drag.
        expect(
          engine.hasArenaCandidateAt(
            nx: 0.02,
            ny: 0.5,
            globalPos: const TouchPoint(8, 430),
            viewportSize: const TouchSize(400, 860),
            systemGestureInsets: const ReaderTouchEdgeInsets(left: 24),
          ),
          isTrue,
        );

        // Vertical drag inside left edge MUST be accepted.
        engine.handlePointerDown(
          pointer: 10,
          localPos: const TouchPoint(8, 430),
          globalPos: const TouchPoint(8, 430),
          surfaceSize: const TouchSize(400, 860),
          viewportSize: const TouchSize(400, 860),
          systemGestureInsets: const ReaderTouchEdgeInsets(left: 24),
          timestamp: Duration.zero,
          normalizedX: 0.02,
          normalizedY: 0.5,
        );
        engine.handlePointerMove(
          pointer: 10,
          localPos: const TouchPoint(8, 390),
          globalPos: const TouchPoint(8, 390),
          surfaceSize: const TouchSize(400, 860),
          timestamp: const Duration(milliseconds: 24),
        );
        expect(host.arenaDecisions, <(int, ReaderTouchArenaDecision)>[
          (10, ReaderTouchArenaDecision.accept),
        ]);
        expect(host.sessions.length, 1);
        expect(host.sessions.first.starts, 1);
        engine.cancelActiveSession();

        // Horizontal swipe right from left edge MUST be rejected.
        host.arenaDecisions.clear();
        engine.handlePointerDown(
          pointer: 11,
          localPos: const TouchPoint(8, 430),
          globalPos: const TouchPoint(8, 430),
          surfaceSize: const TouchSize(400, 860),
          viewportSize: const TouchSize(400, 860),
          systemGestureInsets: const ReaderTouchEdgeInsets(left: 24),
          timestamp: const Duration(milliseconds: 200),
          normalizedX: 0.02,
          normalizedY: 0.5,
        );
        engine.handlePointerMove(
          pointer: 11,
          localPos: const TouchPoint(50, 430),
          globalPos: const TouchPoint(50, 430),
          surfaceSize: const TouchSize(400, 860),
          timestamp: const Duration(milliseconds: 224),
        );
        expect(host.arenaDecisions, <(int, ReaderTouchArenaDecision)>[
          (11, ReaderTouchArenaDecision.reject),
        ]);

        // Diagnostic helper produces zero false alarms for vertical side drags.
        final TouchGestureArea leftStrip = TouchGestureArea.freeRect(
          NormalizedRect.clamped(
            left: 0.0,
            top: 0.2,
            right: 0.15,
            bottom: 0.8,
            minSpan: kReaderTouchMinFreeRectSpan,
          ),
          minSpan: kReaderTouchMinFreeRectSpan,
        );
        expect(
          readerSystemEdgeCompetingSides(
            area: leftStrip,
            trigger: TouchTrigger.dragVertical,
            avoidSystemEdges: true,
            leftFrac: 0.05,
            rightFrac: 0.05,
            topFrac: 0.03,
            bottomFrac: 0.03,
          ),
          isEmpty,
        );
        expect(
          readerSystemEdgeCompetingSides(
            area: leftStrip,
            trigger: TouchTrigger.swipeRight,
            avoidSystemEdges: true,
            leftFrac: 0.05,
            rightFrac: 0.05,
            topFrac: 0.03,
            bottomFrac: 0.03,
          ),
          <ReaderSystemEdgeSide>{ReaderSystemEdgeSide.left},
        );
        expect(
          readerSystemEdgeCompetingSides(
            area: leftStrip,
            trigger: TouchTrigger.swipeRight,
            avoidSystemEdges: false,
            leftFrac: 0.05,
            rightFrac: 0.05,
            topFrac: 0.03,
            bottomFrac: 0.03,
          ),
          isEmpty,
        );
      },
    );

    test(
      'Avoid system edges blocks discrete swipe that nudges outward then reverses inward',
      () {
        final ReaderTouchGestureConfig cfg = ReaderTouchGesturePresets.empty()
            .withAvoidSystemEdges(true)
            .addGesture(
              profileId: kDefaultReaderTouchProfileId,
              orientation: TouchOrientation.portrait,
              gesture: ReaderTouchGesture(
                id: 'edge_swipe_right',
                trigger: TouchTrigger.swipeRight,
                action: ReaderTouchAction.previousPage,
                area: TouchGestureArea.freeRect(
                  NormalizedRect.clamped(
                    left: 0.0,
                    top: 0.0,
                    right: 1.0,
                    bottom: 0.9,
                    minSpan: kReaderTouchMinFreeRectSpan,
                  ),
                  minSpan: kReaderTouchMinFreeRectSpan,
                ),
              ),
            )
            .addGesture(
              profileId: kDefaultReaderTouchProfileId,
              orientation: TouchOrientation.portrait,
              gesture: ReaderTouchGesture(
                id: 'edge_swipe_left',
                trigger: TouchTrigger.swipeLeft,
                action: ReaderTouchAction.nextPage,
                area: TouchGestureArea.freeRect(
                  NormalizedRect.clamped(
                    left: 0.0,
                    top: 0.0,
                    right: 1.0,
                    bottom: 0.9,
                    minSpan: kReaderTouchMinFreeRectSpan,
                  ),
                  minSpan: kReaderTouchMinFreeRectSpan,
                ),
              ),
            );
        final _TestHost host = _TestHost(
          config: cfg,
          mode: _kAudiobookMobileMode,
        );
        final _FakeScheduler scheduler = _FakeScheduler();
        final ReaderTouchGestureEngine engine = ReaderTouchGestureEngine(
          host: host,
          surfaceKind: ReaderTouchSurfaceKind.page,
          scheduleTimer: scheduler.schedule,
        );

        // Start inside left protected edge (x = 8 dp), nudge outward (dx = -16),
        // then reverse inward (dx = +72) and lift. Must NOT fire swipeRight.
        engine.handlePointerDown(
          pointer: 1,
          localPos: const TouchPoint(8, 300),
          globalPos: const TouchPoint(8, 300),
          surfaceSize: const TouchSize(400, 844),
          viewportSize: const TouchSize(400, 844),
          systemGestureInsets: const ReaderTouchEdgeInsets(left: 24, right: 24),
          timestamp: Duration.zero,
          normalizedX: 0.02,
          normalizedY: 0.35,
        );
        engine.handlePointerMove(
          pointer: 1,
          localPos: const TouchPoint(-8, 300),
          globalPos: const TouchPoint(-8, 300),
          surfaceSize: const TouchSize(400, 844),
          timestamp: const Duration(milliseconds: 20),
        );
        engine.handlePointerMove(
          pointer: 1,
          localPos: const TouchPoint(80, 300),
          globalPos: const TouchPoint(80, 300),
          surfaceSize: const TouchSize(400, 844),
          timestamp: const Duration(milliseconds: 60),
        );
        engine.handlePointerUp(
          pointer: 1,
          localPos: const TouchPoint(80, 300),
          globalPos: const TouchPoint(80, 300),
          surfaceSize: const TouchSize(400, 844),
          timestamp: const Duration(milliseconds: 80),
        );
        expect(host.discreteActions, isEmpty);
      },
    );
  });
}

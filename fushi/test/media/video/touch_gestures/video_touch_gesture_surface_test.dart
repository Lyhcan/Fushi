import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_surface.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gestures.dart';
import 'package:flutter/widgets.dart';

class _FakeTimer implements VideoTouchTimer {
  _FakeTimer(this.delay, this.callback);

  final Duration delay;
  final void Function() callback;
  bool cancelled = false;

  void fire() {
    if (cancelled) return;
    cancelled = true;
    callback();
  }

  @override
  void cancel() {
    cancelled = true;
  }
}

class _FakeTimerScheduler {
  final List<_FakeTimer> timers = <_FakeTimer>[];

  VideoTouchTimer call(Duration delay, void Function() callback) {
    final _FakeTimer timer = _FakeTimer(delay, callback);
    timers.add(timer);
    return timer;
  }

  int get activeCount => timers.where((_FakeTimer t) => !t.cancelled).length;

  void fireAllActive() {
    final List<_FakeTimer> snapshot = timers
        .where((_FakeTimer t) => !t.cancelled)
        .toList();
    for (final _FakeTimer t in snapshot) {
      t.fire();
    }
  }
}

class _RecordingContinuousSession implements VideoTouchContinuousSession {
  VideoTouchContinuousStart? started;
  final List<VideoTouchContinuousUpdate> updates =
      <VideoTouchContinuousUpdate>[];
  VideoTouchContinuousEnd? ended;
  int cancelCount = 0;

  @override
  void onStart(VideoTouchContinuousStart event) {
    started = event;
  }

  @override
  void onUpdate(VideoTouchContinuousUpdate event) {
    updates.add(event);
  }

  @override
  void onEnd(VideoTouchContinuousEnd event) {
    ended = event;
  }

  @override
  void onCancel() {
    cancelCount++;
  }
}

class _HarnessState {
  _HarnessState({
    required VideoTouchGestureConfig config,
    this.controlsVisible = false,
    this.immersive = VideoTouchImmersiveState.unlocked,
    this.syntheticPointerIds = const <int>{},
    this.chromeHits = false,
    this.orientation = VideoTouchOrientation.landscape,
  }) : configNotifier = ValueNotifier<VideoTouchGestureConfig>(config),
       controlsVisibleNotifier = ValueNotifier<bool>(controlsVisible);

  final ValueNotifier<VideoTouchGestureConfig> configNotifier;
  final ValueNotifier<bool> controlsVisibleNotifier;
  final ChangeNotifier cancelSignal = ChangeNotifier();
  final _FakeTimerScheduler scheduler = _FakeTimerScheduler();
  final VideoTouchPlatform platform = VideoTouchPlatform.android;
  bool controlsVisible;
  bool suspended = false;
  VideoTouchImmersiveState immersive;
  Set<int> syntheticPointerIds;
  bool chromeHits;
  VideoTouchOrientation orientation;
  int revealTapSeq = 0;

  final List<VideoTouchGesture> discreteActions = <VideoTouchGesture>[];
  final List<VideoTouchControlsCommand> commands =
      <VideoTouchControlsCommand>[];
  final List<VideoTouchPoint> immersiveLockedTaps = <VideoTouchPoint>[];
  final List<VideoTouchPoint> syntheticEmptyTaps = <VideoTouchPoint>[];
  final List<VideoTouchGesture> holdStarts = <VideoTouchGesture>[];
  final List<double> holdMoveDxs = <double>[];
  final List<({VideoTouchGesture gesture, bool cancelled})> holdEnds =
      <({VideoTouchGesture gesture, bool cancelled})>[];
  final List<_RecordingContinuousSession> sessions =
      <_RecordingContinuousSession>[];
  int haptics = 0;
  int buildCount = 0;

  void setControlsVisible(bool v) {
    controlsVisible = v;
    controlsVisibleNotifier.value = v;
  }

  void dispose() {
    configNotifier.dispose();
    controlsVisibleNotifier.dispose();
    cancelSignal.dispose();
  }
}

Widget _buildHarness(
  _HarnessState s, {
  Size surfaceSize = const Size(800, 400),
  EdgeInsets systemGestureInsets = EdgeInsets.zero,
  Alignment alignment = Alignment.topLeft,
  Size viewportSize = const Size(800, 400),
}) {
  return MediaQuery(
    data: MediaQueryData(
      size: viewportSize,
      systemGestureInsets: systemGestureInsets,
    ),
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: alignment,
        child: SizedBox(
          width: surfaceSize.width,
          height: surfaceSize.height,
          child: Builder(
            builder: (BuildContext _) {
              s.buildCount++;
              return VideoTouchGestureSurface(
                configListenable: s.configNotifier,
                platform: s.platform,
                controlsVisibleListenable: s.controlsVisibleNotifier,
                isSuspended: () => s.suspended,
                immersiveState: () => s.immersive,
                isSyntheticPointer: (int id) =>
                    s.syntheticPointerIds.contains(id),
                hitsChrome: (Offset _, int __) => s.chromeHits,
                subtitleRevealTapSeq: () => s.revealTapSeq,
                cancelSignal: s.cancelSignal,
                timerScheduler: s.scheduler.call,
                orientationResolver: (_) => s.orientation,
                onDiscreteAction:
                    (
                      VideoTouchGesture g, {
                      required VideoTouchPoint localPos,
                      required VideoTouchPoint globalPos,
                      required VideoTouchSize surfaceSize,
                    }) => s.discreteActions.add(g),
                onControlsCommand: s.commands.add,
                onImmersiveLockedTap: s.immersiveLockedTaps.add,
                onSyntheticEmptyAreaTap: s.syntheticEmptyTaps.add,
                onHoldStart:
                    (
                      VideoTouchGesture g, {
                      required VideoTouchPoint localPos,
                      required VideoTouchPoint globalPos,
                      required VideoTouchSize surfaceSize,
                    }) => s.holdStarts.add(g),
                onHoldMove:
                    (
                      VideoTouchGesture g, {
                      required double dxFromAnchor,
                      required double dyFromAnchor,
                      required VideoTouchPoint localPos,
                      required VideoTouchPoint globalPos,
                    }) => s.holdMoveDxs.add(dxFromAnchor),
                onHoldEnd: (VideoTouchGesture g, {required bool cancelled}) =>
                    s.holdEnds.add((gesture: g, cancelled: cancelled)),
                createContinuousSession: (VideoTouchContinuousStart start) {
                  final _RecordingContinuousSession session =
                      _RecordingContinuousSession();
                  s.sessions.add(session);
                  return session;
                },
                onHapticFeedback: () => s.haptics++,
              );
            },
          ),
        ),
      ),
    ),
  );
}

VideoTouchGestureConfig _configWith(
  List<VideoTouchGesture> landscape, {
  List<VideoTouchGesture> portrait = const <VideoTouchGesture>[],
  VideoTouchGestureGlobalSettings settings =
      VideoTouchGestureGlobalSettings.defaults,
  List<VideoTouchGestureProfile>? extraProfiles,
}) {
  return VideoTouchGestureConfig(
    activeProfileId: 'default',
    settings: settings,
    profiles: <VideoTouchGestureProfile>[
      VideoTouchGestureProfile(
        id: 'default',
        name: 'Default',
        landscape: landscape,
        portrait: portrait,
      ),
      if (extraProfiles != null) ...extraProfiles,
    ],
  );
}

void main() {
  testWidgets('fast-path 0 ms: single tap fires synchronously without timer', (
    WidgetTester tester,
  ) async {
    final _HarnessState s = _HarnessState(
      config: _configWith(<VideoTouchGesture>[
        VideoTouchGesture(
          id: 'tap',
          trigger: VideoTouchTrigger.singleTap,
          action: VideoTouchAction.toggleControls,
          area: VideoTouchGestureArea.fullScreen,
        ),
      ]),
    );
    addTearDown(s.dispose);
    await tester.pumpWidget(_buildHarness(s));

    await tester.tapAt(const Offset(200, 200), kind: PointerDeviceKind.touch);
    expect(s.discreteActions.map((VideoTouchGesture g) => g.id), <String>[
      'tap',
    ]);
    expect(s.scheduler.timers, isEmpty);
  });

  testWidgets(
    'fast-path 0 ms: double tap fires immediately without tripleTap',
    (WidgetTester tester) async {
      final _HarnessState s = _HarnessState(
        config: _configWith(<VideoTouchGesture>[
          VideoTouchGesture(
            id: 'single',
            trigger: VideoTouchTrigger.singleTap,
            action: VideoTouchAction.toggleControls,
            area: VideoTouchGestureArea.fullScreen,
          ),
          VideoTouchGesture(
            id: 'double',
            trigger: VideoTouchTrigger.doubleTap,
            action: VideoTouchAction.seekForward,
            area: VideoTouchGestureArea.fullScreen,
          ),
        ]),
      );
      addTearDown(s.dispose);
      await tester.pumpWidget(_buildHarness(s));

      await tester.tapAt(const Offset(200, 200), kind: PointerDeviceKind.touch);
      expect(s.discreteActions, isEmpty);
      expect(s.scheduler.activeCount, 1);

      await tester.tapAt(const Offset(205, 200), kind: PointerDeviceKind.touch);
      expect(s.discreteActions.map((VideoTouchGesture g) => g.id), <String>[
        'double',
      ]);
      expect(s.scheduler.activeCount, 0);
    },
  );

  testWidgets('overlapping tripleTap defers 2nd tap until window expires', (
    WidgetTester tester,
  ) async {
    final _HarnessState s = _HarnessState(
      config: _configWith(<VideoTouchGesture>[
        VideoTouchGesture(
          id: 'double',
          trigger: VideoTouchTrigger.doubleTap,
          action: VideoTouchAction.seekForward,
          area: VideoTouchGestureArea.fullScreen,
        ),
        VideoTouchGesture(
          id: 'triple',
          trigger: VideoTouchTrigger.tripleTap,
          action: VideoTouchAction.toggleMute,
          area: VideoTouchGestureArea.fullScreen,
        ),
      ]),
    );
    addTearDown(s.dispose);
    await tester.pumpWidget(_buildHarness(s));

    await tester.tapAt(const Offset(200, 200), kind: PointerDeviceKind.touch);
    await tester.tapAt(const Offset(200, 200), kind: PointerDeviceKind.touch);
    expect(s.discreteActions, isEmpty);
    expect(s.scheduler.activeCount, 1);

    await tester.tapAt(const Offset(200, 200), kind: PointerDeviceKind.touch);
    expect(s.discreteActions.map((VideoTouchGesture g) => g.id), <String>[
      'triple',
    ]);
  });

  testWidgets(
    'HUD open + singleTapHidesControlsWhenOpen hides HUD instead of action',
    (WidgetTester tester) async {
      final _HarnessState s = _HarnessState(
        controlsVisible: true,
        config: _configWith(
          <VideoTouchGesture>[
            VideoTouchGesture(
              id: 'single_mute',
              trigger: VideoTouchTrigger.singleTap,
              action: VideoTouchAction.toggleMute,
              area: VideoTouchGestureArea.fullScreen,
            ),
          ],
          settings: VideoTouchGestureGlobalSettings(
            singleTapHidesControlsWhenOpen: true,
          ),
        ),
      );
      addTearDown(s.dispose);
      await tester.pumpWidget(_buildHarness(s));

      await tester.tapAt(const Offset(200, 200), kind: PointerDeviceKind.touch);
      expect(s.commands, <VideoTouchControlsCommand>[
        VideoTouchControlsCommand.hide,
      ]);
      expect(s.discreteActions, isEmpty);
    },
  );

  testWidgets(
    'anti-lockout emergency fallback toggles HUD when no toggleControls rule',
    (WidgetTester tester) async {
      final _HarnessState s = _HarnessState(
        config: VideoTouchGesturePresets.empty(),
      );
      addTearDown(s.dispose);
      await tester.pumpWidget(_buildHarness(s));

      await tester.tapAt(const Offset(200, 200), kind: PointerDeviceKind.touch);
      expect(s.commands, <VideoTouchControlsCommand>[
        VideoTouchControlsCommand.toggle,
      ]);
    },
  );

  testWidgets('Hold & Release + 2nd finger rejection + PointerCancel cleanup', (
    WidgetTester tester,
  ) async {
    final _HarnessState s = _HarnessState(
      config: _configWith(<VideoTouchGesture>[
        VideoTouchGesture(
          id: 'hold',
          trigger: VideoTouchTrigger.holdAndRelease,
          action: VideoTouchAction.temporarySpeed,
          area: VideoTouchGestureArea.fullScreen,
          params: const <String, Object?>{
            VideoTouchParamKeys.speed: 2.0,
            VideoTouchParamKeys.dragModulatesSpeed: true,
          },
        ),
      ]),
    );
    addTearDown(s.dispose);
    await tester.pumpWidget(_buildHarness(s));

    final TestGesture first = await tester.startGesture(
      const Offset(300, 200),
      pointer: 1,
      kind: PointerDeviceKind.touch,
    );
    s.scheduler.fireAllActive();
    expect(s.holdStarts, hasLength(1));

    // Second finger / palm must be completely ignored.
    final TestGesture palm = await tester.startGesture(
      const Offset(600, 250),
      pointer: 2,
      kind: PointerDeviceKind.touch,
    );
    await palm.moveBy(const Offset(100, 0));
    await palm.up();
    expect(s.holdEnds, isEmpty);
    expect(s.holdMoveDxs, isEmpty);

    await first.moveBy(const Offset(80, 0));
    expect(s.holdMoveDxs, <double>[80.0]);
    await first.cancel();
    expect(s.holdEnds, hasLength(1));
    expect(s.holdEnds.single.cancelled, isTrue);
  });

  testWidgets('continuous 2-axis + velocity session & zero parent rebuilds', (
    WidgetTester tester,
  ) async {
    final _HarnessState s = _HarnessState(
      config: _configWith(<VideoTouchGesture>[
        VideoTouchGesture(
          id: 'drag_h',
          trigger: VideoTouchTrigger.dragHorizontal,
          action: VideoTouchAction.swipeToLookup,
          area: VideoTouchGestureArea.fullScreen,
        ),
      ]),
    );
    addTearDown(s.dispose);
    await tester.pumpWidget(_buildHarness(s));
    final int initialBuilds = s.buildCount;

    final TestGesture g = await tester.startGesture(
      const Offset(200, 200),
      pointer: 1,
      kind: PointerDeviceKind.touch,
    );
    await g.moveBy(
      const Offset(20, 0),
      timeStamp: const Duration(milliseconds: 16),
    );
    await g.moveBy(
      const Offset(30, 12),
      timeStamp: const Duration(milliseconds: 32),
    );
    await g.moveBy(
      const Offset(25, -4),
      timeStamp: const Duration(milliseconds: 48),
    );
    await g.up(timeStamp: const Duration(milliseconds: 64));

    expect(
      s.buildCount,
      initialBuilds,
      reason: 'zero rebuilds during 120 Hz drag',
    );
    expect(s.sessions, hasLength(1));
    final _RecordingContinuousSession session = s.sessions.single;
    expect(session.started?.action, VideoTouchAction.swipeToLookup);
    expect(session.started?.initialDeltaPrimary, 20.0);
    expect(session.updates, hasLength(2));
    expect(session.updates.first.cumulativePrimary, 30.0);
    expect(session.updates.first.cumulativePerpendicular, 12.0);
    expect(session.updates.first.velocityPrimary, greaterThan(0.0));
    expect(session.updates.first.velocityPerpendicular, greaterThan(0.0));
    expect(session.ended?.cumulativePrimary, 55.0);
    expect(session.ended?.cumulativePerpendicular, 8.0);
  });

  testWidgets(
    'system gesture edge guard blocks drags while keeping taps free',
    (WidgetTester tester) async {
      final _HarnessState s = _HarnessState(
        config: _configWith(<VideoTouchGesture>[
          VideoTouchGesture(
            id: 'tap',
            trigger: VideoTouchTrigger.singleTap,
            action: VideoTouchAction.toggleControls,
            area: VideoTouchGestureArea.fullScreen,
          ),
          VideoTouchGesture(
            id: 'drag_h',
            trigger: VideoTouchTrigger.dragHorizontal,
            action: VideoTouchAction.scrubSeek,
            area: VideoTouchGestureArea.fullScreen,
          ),
        ]),
      );
      addTearDown(s.dispose);
      await tester.pumpWidget(
        _buildHarness(
          s,
          systemGestureInsets: const EdgeInsets.only(left: 24, right: 24),
        ),
      );

      // Drag starting at x=10 (< 24 dp edge inset) must be ignored.
      final TestGesture edgeDrag = await tester.startGesture(
        const Offset(10, 200),
        kind: PointerDeviceKind.touch,
      );
      await edgeDrag.moveBy(const Offset(120, 0));
      await edgeDrag.up();
      expect(s.sessions, isEmpty);

      // Tap inside edge inset must still fire immediately.
      await tester.tapAt(const Offset(10, 200), kind: PointerDeviceKind.touch);
      expect(s.discreteActions.map((VideoTouchGesture g) => g.id), <String>[
        'tap',
      ]);
    },
  );

  testWidgets(
    'Immersive Lock: restricted blocks all gestures; full blocks only HUD',
    (WidgetTester tester) async {
      final _HarnessState s = _HarnessState(
        immersive: VideoTouchImmersiveState.restricted,
        config: _configWith(<VideoTouchGesture>[
          VideoTouchGesture(
            id: 'tap_hud',
            trigger: VideoTouchTrigger.singleTap,
            action: VideoTouchAction.toggleControls,
            area: VideoTouchGestureArea.fullScreen,
          ),
          VideoTouchGesture(
            id: 'drag_h',
            trigger: VideoTouchTrigger.dragHorizontal,
            action: VideoTouchAction.scrubSeek,
            area: VideoTouchGestureArea.fullScreen,
          ),
          VideoTouchGesture(
            id: 'double_fwd',
            trigger: VideoTouchTrigger.doubleTap,
            action: VideoTouchAction.seekForward,
            area: VideoTouchGestureArea.fullScreen,
          ),
        ]),
      );
      addTearDown(s.dispose);
      await tester.pumpWidget(_buildHarness(s));

      await tester.tapAt(const Offset(200, 200), kind: PointerDeviceKind.touch);
      expect(s.immersiveLockedTaps, hasLength(1));
      expect(s.discreteActions, isEmpty);
      expect(s.commands, isEmpty);

      final TestGesture drag = await tester.startGesture(
        const Offset(200, 200),
        kind: PointerDeviceKind.touch,
      );
      await drag.moveBy(const Offset(100, 0));
      await drag.up();
      expect(s.sessions, isEmpty);

      // Switch to full mode: gestures allowed, HUD toggle blocked.
      s.immersive = VideoTouchImmersiveState.full;
      await tester.tapAt(const Offset(200, 200), kind: PointerDeviceKind.touch);
      await tester.tapAt(const Offset(200, 200), kind: PointerDeviceKind.touch);
      expect(s.discreteActions.map((VideoTouchGesture g) => g.id), <String>[
        'double_fwd',
      ]);
      expect(s.commands, isEmpty);

      // Single tap under full mode falls back to immersiveLockedTap (never HUD).
      await tester.tapAt(const Offset(200, 200), kind: PointerDeviceKind.touch);
      s.scheduler.fireAllActive();
      expect(s.immersiveLockedTaps, hasLength(2));
      expect(s.commands, isEmpty);
    },
  );

  testWidgets(
    'GameSir X5 synthetic pointer ignores custom gestures & passes chrome',
    (WidgetTester tester) async {
      final _HarnessState s = _HarnessState(
        syntheticPointerIds: <int>{77},
        config: _configWith(<VideoTouchGesture>[
          VideoTouchGesture(
            id: 'drag_h',
            trigger: VideoTouchTrigger.dragHorizontal,
            action: VideoTouchAction.scrubSeek,
            area: VideoTouchGestureArea.fullScreen,
          ),
          VideoTouchGesture(
            id: 'double_fwd',
            trigger: VideoTouchTrigger.doubleTap,
            action: VideoTouchAction.seekForward,
            area: VideoTouchGestureArea.fullScreen,
          ),
        ]),
      );
      addTearDown(s.dispose);
      await tester.pumpWidget(_buildHarness(s));

      // Empty-area synthetic click -> dedicated synthetic callback.
      await tester.tapAt(
        const Offset(300, 200),
        pointer: 77,
        kind: PointerDeviceKind.touch,
      );
      expect(s.syntheticEmptyTaps, hasLength(1));
      expect(s.discreteActions, isEmpty);

      // Synthetic drag -> ignored completely.
      final TestGesture drag = await tester.startGesture(
        const Offset(300, 200),
        pointer: 77,
        kind: PointerDeviceKind.touch,
      );
      await drag.moveBy(const Offset(100, 0));
      await drag.up();
      expect(s.sessions, isEmpty);
      expect(s.syntheticEmptyTaps, hasLength(1));

      // Synthetic tap on chrome -> passes straight through without calling host.
      s.chromeHits = true;
      await tester.tapAt(
        const Offset(300, 200),
        pointer: 77,
        kind: PointerDeviceKind.touch,
      );
      expect(s.syntheticEmptyTaps, hasLength(1));
    },
  );

  testWidgets('chrome hit sends keepAlive when HUD open and ignores pointer', (
    WidgetTester tester,
  ) async {
    final _HarnessState s = _HarnessState(
      controlsVisible: true,
      chromeHits: true,
      config: _configWith(<VideoTouchGesture>[
        VideoTouchGesture(
          id: 'tap',
          trigger: VideoTouchTrigger.singleTap,
          action: VideoTouchAction.toggleControls,
          area: VideoTouchGestureArea.fullScreen,
        ),
      ]),
    );
    addTearDown(s.dispose);
    await tester.pumpWidget(_buildHarness(s));

    await tester.tapAt(const Offset(200, 200), kind: PointerDeviceKind.touch);
    expect(s.commands, <VideoTouchControlsCommand>[
      VideoTouchControlsCommand.keepAlive,
    ]);
    expect(s.discreteActions, isEmpty);
  });

  testWidgets('obscured subtitle reveal tap cancels HUD toggle', (
    WidgetTester tester,
  ) async {
    final _HarnessState s = _HarnessState(
      config: _configWith(<VideoTouchGesture>[
        VideoTouchGesture(
          id: 'tap',
          trigger: VideoTouchTrigger.singleTap,
          action: VideoTouchAction.toggleControls,
          area: VideoTouchGestureArea.fullScreen,
        ),
      ]),
    );
    addTearDown(s.dispose);
    await tester.pumpWidget(_buildHarness(s));

    final TestGesture g = await tester.startGesture(
      const Offset(200, 200),
      kind: PointerDeviceKind.touch,
    );
    s.revealTapSeq++;
    await g.up();
    expect(s.discreteActions, isEmpty);
    expect(s.commands, isEmpty);
  });

  testWidgets(
    'suspended state ignores input and cancelSignal aborts active hold',
    (WidgetTester tester) async {
      final _HarnessState s = _HarnessState(
        config: _configWith(<VideoTouchGesture>[
          VideoTouchGesture(
            id: 'hold',
            trigger: VideoTouchTrigger.holdAndRelease,
            action: VideoTouchAction.temporaryPause,
            area: VideoTouchGestureArea.fullScreen,
          ),
        ]),
      );
      addTearDown(s.dispose);
      await tester.pumpWidget(_buildHarness(s));

      final TestGesture g = await tester.startGesture(
        const Offset(200, 200),
        kind: PointerDeviceKind.touch,
      );
      s.scheduler.fireAllActive();
      expect(s.holdStarts, hasLength(1));

      s.suspended = true;
      s.cancelSignal.notifyListeners();
      expect(s.holdEnds, hasLength(1));
      expect(s.holdEnds.single.cancelled, isTrue);
      await g.up();

      // Suspended rejects new taps.
      await tester.tapAt(const Offset(200, 200), kind: PointerDeviceKind.touch);
      expect(s.holdStarts, hasLength(1));
    },
  );

  testWidgets(
    'VideoPortraitLayout uses portrait rules with video-box normalized coords',
    (WidgetTester tester) async {
      final _HarnessState s = _HarnessState(
        orientation: VideoTouchOrientation.portrait,
        config: _configWith(
          const <VideoTouchGesture>[],
          portrait: <VideoTouchGesture>[
            VideoTouchGesture(
              id: 'port_right_tap',
              trigger: VideoTouchTrigger.singleTap,
              action: VideoTouchAction.seekForward,
              area: VideoTouchGestureArea.grid(
                rows: 1,
                cols: 2,
                cells: const <VideoTouchGridCell>[VideoTouchGridCell(0, 1)],
              ),
            ),
          ],
        ),
      );
      addTearDown(s.dispose);
      // 16:9 video box (400x225) inside a portrait viewport (400x800).
      await tester.pumpWidget(
        _buildHarness(
          s,
          surfaceSize: const Size(400, 225),
          viewportSize: const Size(400, 800),
        ),
      );

      await tester.tapAt(const Offset(350, 100), kind: PointerDeviceKind.touch);
      expect(s.discreteActions.map((VideoTouchGesture g) => g.id), <String>[
        'port_right_tap',
      ]);
    },
  );

  test('modulatedHoldSpeedFor clamps to [0.25, 4.0] and snaps cleanly', () {
    expect(VideoTouchGestureEngine.modulatedHoldSpeedFor(2.0, 0), 2.0);
    expect(VideoTouchGestureEngine.modulatedHoldSpeedFor(2.0, 200), 3.0);
    expect(VideoTouchGestureEngine.modulatedHoldSpeedFor(2.0, -200), 1.0);
    expect(VideoTouchGestureEngine.modulatedHoldSpeedFor(2.0, -10000), 0.25);
    expect(VideoTouchGestureEngine.modulatedHoldSpeedFor(2.0, 10000), 4.0);
  });

  test('discrete swipe fires only when >= minSwipeDistanceDp', () {
    final _HarnessState s = _HarnessState(
      config: _configWith(<VideoTouchGesture>[
        VideoTouchGesture(
          id: 'swipe_left',
          trigger: VideoTouchTrigger.swipeLeft,
          action: VideoTouchAction.nextEpisode,
          area: VideoTouchGestureArea.fullScreen,
        ),
      ], settings: VideoTouchGestureGlobalSettings(minSwipeDistanceDp: 48.0)),
    );
    addTearDown(s.dispose);

    final VideoTouchGestureEngine engine = VideoTouchGestureEngine(
      host: _TestHostAdapter(s),
      scheduleTimer: s.scheduler.call,
    );

    // Too short swipe (30 dp < 48 dp) -> no action.
    engine.handlePointerDown(
      pointer: 1,
      localPos: const VideoTouchPoint(300, 200),
      globalPos: const VideoTouchPoint(300, 200),
      surfaceSize: const VideoTouchSize(800, 400),
      viewportSize: const VideoTouchSize(800, 400),
      systemGestureInsets: VideoTouchEdgeInsets.zero,
      timestamp: Duration.zero,
      isSyntheticPointer: false,
      hitsChrome: false,
    );
    engine.handlePointerMove(
      pointer: 1,
      localPos: const VideoTouchPoint(270, 200),
      globalPos: const VideoTouchPoint(270, 200),
      surfaceSize: const VideoTouchSize(800, 400),
      timestamp: const Duration(milliseconds: 16),
    );
    engine.handlePointerUp(
      pointer: 1,
      localPos: const VideoTouchPoint(270, 200),
      globalPos: const VideoTouchPoint(270, 200),
      surfaceSize: const VideoTouchSize(800, 400),
      timestamp: const Duration(milliseconds: 32),
    );
    expect(s.discreteActions, isEmpty);

    // Long enough swipe (80 dp >= 48 dp) -> fires.
    engine.handlePointerDown(
      pointer: 2,
      localPos: const VideoTouchPoint(300, 200),
      globalPos: const VideoTouchPoint(300, 200),
      surfaceSize: const VideoTouchSize(800, 400),
      viewportSize: const VideoTouchSize(800, 400),
      systemGestureInsets: VideoTouchEdgeInsets.zero,
      timestamp: const Duration(milliseconds: 100),
      isSyntheticPointer: false,
      hitsChrome: false,
    );
    engine.handlePointerMove(
      pointer: 2,
      localPos: const VideoTouchPoint(220, 200),
      globalPos: const VideoTouchPoint(220, 200),
      surfaceSize: const VideoTouchSize(800, 400),
      timestamp: const Duration(milliseconds: 120),
    );
    engine.handlePointerUp(
      pointer: 2,
      localPos: const VideoTouchPoint(220, 200),
      globalPos: const VideoTouchPoint(220, 200),
      surfaceSize: const VideoTouchSize(800, 400),
      timestamp: const Duration(milliseconds: 140),
    );
    expect(s.discreteActions.map((VideoTouchGesture g) => g.id), <String>[
      'swipe_left',
    ]);
  });

  testWidgets('dispose cancels an active hold session via microtask', (
    WidgetTester tester,
  ) async {
    final _HarnessState s = _HarnessState(
      config: _configWith(<VideoTouchGesture>[
        VideoTouchGesture(
          id: 'hold',
          trigger: VideoTouchTrigger.holdAndRelease,
          action: VideoTouchAction.temporarySpeed,
          area: VideoTouchGestureArea.fullScreen,
        ),
      ]),
    );
    addTearDown(s.dispose);
    await tester.pumpWidget(_buildHarness(s));

    await tester.startGesture(
      const Offset(200, 200),
      kind: PointerDeviceKind.touch,
    );
    s.scheduler.fireAllActive();
    expect(s.holdStarts, hasLength(1));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(s.holdEnds, hasLength(1));
    expect(s.holdEnds.single.cancelled, isTrue);
  });
}

class _TestHostAdapter implements VideoTouchEngineHost {
  _TestHostAdapter(this.s);

  final _HarnessState s;

  @override
  VideoTouchGestureConfig get config => s.configNotifier.value;

  @override
  VideoTouchOrientation get orientation => s.orientation;

  @override
  VideoTouchPlatform get platform => s.platform;

  @override
  bool get controlsVisible => s.controlsVisible;

  @override
  bool get suspended => s.suspended;

  @override
  VideoTouchImmersiveState get immersiveState => s.immersive;

  @override
  int get subtitleRevealTapSeq => s.revealTapSeq;

  @override
  void onDiscreteAction(
    VideoTouchGesture gesture, {
    required VideoTouchPoint localPos,
    required VideoTouchPoint globalPos,
    required VideoTouchSize surfaceSize,
  }) => s.discreteActions.add(gesture);

  @override
  void onControlsCommand(VideoTouchControlsCommand command) =>
      s.commands.add(command);

  @override
  void onImmersiveLockedTap({required VideoTouchPoint globalPos}) =>
      s.immersiveLockedTaps.add(globalPos);

  @override
  void onSyntheticEmptyAreaTap({required VideoTouchPoint globalPos}) =>
      s.syntheticEmptyTaps.add(globalPos);

  @override
  void onHoldStart(
    VideoTouchGesture gesture, {
    required VideoTouchPoint localPos,
    required VideoTouchPoint globalPos,
    required VideoTouchSize surfaceSize,
  }) => s.holdStarts.add(gesture);

  @override
  void onHoldMove(
    VideoTouchGesture gesture, {
    required double dxFromAnchor,
    required double dyFromAnchor,
    required VideoTouchPoint localPos,
    required VideoTouchPoint globalPos,
  }) => s.holdMoveDxs.add(dxFromAnchor);

  @override
  void onHoldEnd(VideoTouchGesture gesture, {required bool cancelled}) =>
      s.holdEnds.add((gesture: gesture, cancelled: cancelled));

  @override
  VideoTouchContinuousSession? createContinuousSession(
    VideoTouchContinuousStart start,
  ) {
    final _RecordingContinuousSession session = _RecordingContinuousSession();
    s.sessions.add(session);
    return session;
  }

  @override
  void onHapticFeedback() => s.haptics++;
}

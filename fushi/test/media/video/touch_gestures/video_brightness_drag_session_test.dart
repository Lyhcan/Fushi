import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gestures.dart';

VideoTouchContinuousStart _makeStart({
  VideoTouchAxis axis = VideoTouchAxis.vertical,
}) => VideoTouchContinuousStart(
  gestureId: 'brightness_test',
  action: VideoTouchAction.adjustBrightness,
  trigger: VideoTouchTrigger.dragVertical,
  axis: axis,
  localPos: const VideoTouchPoint(100, 300),
  globalPos: const VideoTouchPoint(100, 300),
  surfaceSize: const VideoTouchSize(800, 400),
  timestamp: Duration.zero,
);

VideoTouchContinuousUpdate _makeUpdate(
  double cumulativePrimary, {
  int ms = 8,
}) => VideoTouchContinuousUpdate(
  deltaPrimary: 0,
  cumulativePrimary: cumulativePrimary,
  velocityPrimary: 0,
  deltaPerpendicular: 0,
  cumulativePerpendicular: 0,
  velocityPerpendicular: 0,
  localPos: const VideoTouchPoint(100, 300),
  globalPos: const VideoTouchPoint(100, 300),
  surfaceSize: const VideoTouchSize(800, 400),
  timestamp: Duration(milliseconds: ms),
);

VideoTouchContinuousEnd _makeEnd(double cumulativePrimary) =>
    VideoTouchContinuousEnd(
      cumulativePrimary: cumulativePrimary,
      cumulativePerpendicular: 0,
      velocityPrimary: 0,
      velocityPerpendicular: 0,
      localPos: const VideoTouchPoint(100, 300),
      globalPos: const VideoTouchPoint(100, 300),
      timestamp: const Duration(milliseconds: 500),
    );

class _Harness {
  _Harness({
    required double startBrightness,
    bool startedInAuto = false,
    double sensitivityPx = 320.0,
    double enterAutoThresholdDp =
        VideoTouchBrightnessSession.kDefaultEnterAutoThresholdDp,
    double exitAutoHysteresisDp =
        VideoTouchBrightnessSession.kDefaultExitAutoHysteresisDp,
    bool invertDirection = false,
  }) {
    session = VideoTouchBrightnessSession(
      startBrightness: startBrightness,
      startedInAuto: startedInAuto,
      sensitivityPx: sensitivityPx,
      enterAutoThresholdDp: enterAutoThresholdDp,
      exitAutoHysteresisDp: exitAutoHysteresisDp,
      invertDirection: invertDirection,
      onManualChanged: manualLevels.add,
      onEnterAuto: () => enterAutoCount++,
      onKeepHudAlive: (bool isAuto, double manualLevel) =>
          keepAliveEvents.add((isAuto: isAuto, level: manualLevel)),
      onBoundaryHaptic: () => hapticCount++,
      onCommit: (bool endedInAuto, double lastManualLevel) =>
          commits.add((isAuto: endedInAuto, level: lastManualLevel)),
      onRevertManual: revertedManual.add,
      onRevertAuto: () => revertAutoCount++,
    );
    session.onStart(_makeStart());
  }

  late final VideoTouchBrightnessSession session;
  final List<double> manualLevels = <double>[];
  final List<({bool isAuto, double level})> keepAliveEvents =
      <({bool isAuto, double level})>[];
  final List<({bool isAuto, double level})> commits =
      <({bool isAuto, double level})>[];
  final List<double> revertedManual = <double>[];
  int enterAutoCount = 0;
  int hapticCount = 0;
  int revertAutoCount = 0;
}

void main() {
  group('VideoTouchBrightnessSession', () {
    test(
      '40% -> 0% holds at 0% until 28 dp overscroll, then enters Auto once',
      () {
        final _Harness h = _Harness(startBrightness: 0.4, sensitivityPx: 320.0);

        // Down 128 dp reaches exactly 0% (0.4 * 320 = 128).
        h.session.onUpdate(_makeUpdate(128.0));
        expect(h.manualLevels.last, closeTo(0.0, 1e-6));
        expect(h.enterAutoCount, 0);
        expect(h.hapticCount, 0);

        // Down 20 dp past 0% (148 dp total): still clamped at 0%.
        h.session.onUpdate(_makeUpdate(148.0));
        expect(h.enterAutoCount, 0);
        expect(h.hapticCount, 0);
        expect(h.manualLevels.length, 1);
        expect(h.keepAliveEvents.last, (isAuto: false, level: 0.0));

        // Down 28 dp past 0% (156 dp total): enters Auto with single haptic.
        h.session.onUpdate(_makeUpdate(156.0));
        expect(h.enterAutoCount, 1);
        expect(h.hapticCount, 1);

        // Further 120 Hz pulls deeper into Auto must NOT spam enterAuto/haptic.
        for (int i = 1; i <= 10; i++) {
          h.session.onUpdate(_makeUpdate(156.0 + i * 8.0));
        }
        expect(h.enterAutoCount, 1);
        expect(h.hapticCount, 1);
        expect(h.keepAliveEvents.last, (isAuto: true, level: 0.0));

        h.session.onEnd(_makeEnd(236.0));
        expect(h.commits, <({bool isAuto, double level})>[
          (isAuto: true, level: 0.0),
        ]);
      },
    );

    test(
      'hysteresis prevents flicker and re-anchors cleanly at 0% after long overshoot',
      () {
        final _Harness h = _Harness(startBrightness: 0.4, sensitivityPx: 320.0);

        // Reach 0% at 128 dp, Auto at 156 dp, continue pulling deep to 228 dp (100 dp overshoot).
        h.session.onUpdate(_makeUpdate(156.0));
        h.session.onUpdate(_makeUpdate(228.0));
        expect(h.enterAutoCount, 1);
        expect(h.hapticCount, 1);

        // Small upward jitters (5 dp, 10 dp, 13 dp from extreme 228 dp) stay in Auto.
        h.session.onUpdate(_makeUpdate(223.0));
        h.session.onUpdate(_makeUpdate(218.0));
        h.session.onUpdate(_makeUpdate(215.0));
        expect(h.manualLevels, isEmpty);
        expect(h.hapticCount, 1);

        // Pull back 14 dp from deepest point (214 dp): exits Auto anchored at 0%.
        h.session.onUpdate(_makeUpdate(214.0));
        expect(h.hapticCount, 2);
        expect(h.manualLevels, <double>[0.0]);

        // Ramping up slightly immediately climbs smoothly from 0% without dead zone.
        h.session.onUpdate(_makeUpdate(214.0 - 3.2)); // +1%
        expect(h.manualLevels.last, closeTo(0.01, 1e-6));
        h.session.onUpdate(_makeUpdate(214.0 - 32.0)); // +10%
        expect(h.manualLevels.last, closeTo(0.10, 1e-6));
        expect(h.enterAutoCount, 1);

        // Reversing back down past 0% by < 28 dp holds at 0% (no flicker back to Auto).
        h.session.onUpdate(_makeUpdate(214.0 + 10.0));
        expect(h.manualLevels.last, closeTo(0.0, 1e-6));
        expect(h.enterAutoCount, 1);
        expect(h.hapticCount, 2);
      },
    );

    test(
      'new drag starting from Auto uses real live brightness snapshot without jumping to 0%',
      () {
        final _Harness h = _Harness(
          startBrightness: 0.62,
          startedInAuto: true,
          sensitivityPx: 320.0,
        );

        // Dragging slightly UP increases from 62%, never jumps to 0%.
        h.session.onUpdate(_makeUpdate(-32.0));
        expect(h.manualLevels.last, closeTo(0.72, 1e-6));
        expect(h.enterAutoCount, 0);

        // Dragging DOWN reaches 0% then enters Auto again after 28 dp overscroll.
        h.session.onUpdate(_makeUpdate(0.62 * 320.0));
        expect(h.manualLevels.last, closeTo(0.0, 1e-6));
        expect(h.enterAutoCount, 0);

        h.session.onUpdate(_makeUpdate(0.62 * 320.0 + 28.0));
        expect(h.enterAutoCount, 1);
        expect(h.hapticCount, 1);
      },
    );

    test(
      'invertDirection reverses both manual ramp and Auto overscroll direction',
      () {
        final _Harness h = _Harness(
          startBrightness: 0.25,
          sensitivityPx: 320.0,
          invertDirection: true,
        );

        // With invertDirection=true, dragging UP (negative dy) decreases brightness.
        h.session.onUpdate(_makeUpdate(-80.0)); // 0.25 - 80/320 = 0.0
        expect(h.manualLevels.last, closeTo(0.0, 1e-6));
        expect(h.enterAutoCount, 0);

        // Continue UP 28 dp more (-108 dp): enters Auto.
        h.session.onUpdate(_makeUpdate(-108.0));
        expect(h.enterAutoCount, 1);
        expect(h.hapticCount, 1);

        // Dragging DOWN 14 dp (-94 dp): exits Auto anchored at 0%.
        h.session.onUpdate(_makeUpdate(-94.0));
        expect(h.manualLevels.last, closeTo(0.0, 1e-6));
        expect(h.hapticCount, 2);

        // Continuing DOWN (+32 dp from re-anchor -> -62 dp): rises to 10%.
        h.session.onUpdate(_makeUpdate(-62.0));
        expect(h.manualLevels.last, closeTo(0.10, 1e-6));
      },
    );

    test(
      'onCancel from manual 40% reverts to 0.4 even after entering Auto',
      () {
        final _Harness h = _Harness(startBrightness: 0.4, sensitivityPx: 320.0);

        h.session.onUpdate(_makeUpdate(160.0));
        expect(h.enterAutoCount, 1);

        h.session.onCancel();
        expect(h.revertedManual, <double>[0.4]);
        expect(h.revertAutoCount, 0);
      },
    );

    test(
      'onCancel from Auto reverts to Auto even after dragging up to 75%',
      () {
        final _Harness h = _Harness(
          startBrightness: 0.5,
          startedInAuto: true,
          sensitivityPx: 320.0,
        );

        h.session.onUpdate(_makeUpdate(-80.0)); // 0.75
        expect(h.manualLevels.last, closeTo(0.75, 1e-6));

        h.session.onCancel();
        expect(h.revertAutoCount, 1);
        expect(h.revertedManual, isEmpty);
      },
    );

    test(
      'sensitivity threshold helpers clamp cleanly to [20,40] and [10,20]',
      () {
        expect(
          VideoTouchBrightnessSession.enterAutoThresholdDpFor(0.5),
          closeTo(40.0, 1e-6),
        );
        expect(
          VideoTouchBrightnessSession.enterAutoThresholdDpFor(1.0),
          closeTo(28.0, 1e-6),
        );
        expect(
          VideoTouchBrightnessSession.enterAutoThresholdDpFor(2.0),
          closeTo(20.0, 1e-6),
        );
        expect(
          VideoTouchBrightnessSession.exitAutoHysteresisDpFor(0.5),
          closeTo(20.0, 1e-6),
        );
        expect(
          VideoTouchBrightnessSession.exitAutoHysteresisDpFor(1.0),
          closeTo(14.0, 1e-6),
        );
        expect(
          VideoTouchBrightnessSession.exitAutoHysteresisDpFor(2.0),
          closeTo(10.0, 1e-6),
        );
      },
    );
  });
}

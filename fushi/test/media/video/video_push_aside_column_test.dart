import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/video_push_aside_column.dart';
import 'package:fushi/src/media/video/video_sidebar_policy.dart';
import 'package:fushi/src/utils/components/fushi_motion_tokens.dart'
    show FushiMotion;

const Key _panelKey = ValueKey<String>('panel');
const Key _videoKey = ValueKey<String>('video');
const Duration _kDuration = Duration(milliseconds: 200);
const Color _kGap = Color(0xFF123456);

/// 与视频页 `_videoWithSubtitlePanel` 同形：[VideoPushAsideRow] 占满整行。
class _Harness extends StatelessWidget {
  const _Harness({
    required this.open,
    required this.onBuildPanel,
    required this.onLayoutPanel,
    required this.onTapVideo,
    this.duration = _kDuration,
    this.width = 300,
    this.freezeContentDuringTransition = true,
  });

  final bool open;
  final VoidCallback onBuildPanel;
  final VoidCallback onLayoutPanel;
  final VoidCallback onTapVideo;
  final Duration duration;
  final double width;
  final bool freezeContentDuringTransition;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: VideoPushAsideRow(
        open: open,
        width: width,
        duration: duration,
        curve: Curves.easeOut,
        freezeContentDuringTransition: freezeContentDuringTransition,
        gapColor: _kGap,
        content: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTapVideo,
          child: const SizedBox.expand(key: _videoKey),
        ),
        builder: (BuildContext _) {
          onBuildPanel();
          return LayoutBuilder(
            key: _panelKey,
            builder: (BuildContext _, BoxConstraints c) {
              onLayoutPanel();
              return const ColoredBox(color: Color(0xFF654321));
            },
          );
        },
      ),
    );
  }
}

void main() {
  group('VideoPushAsideRow', () {
    late int builds;
    late int layouts;
    late int videoTaps;

    setUp(() {
      builds = 0;
      layouts = 0;
      videoTaps = 0;
    });

    Widget harness(
      bool open, {
      Duration duration = _kDuration,
      double width = 300,
      bool freezeContentDuringTransition = true,
    }) => _Harness(
      open: open,
      duration: duration,
      width: width,
      freezeContentDuringTransition: freezeContentDuringTransition,
      onBuildPanel: () => builds++,
      onLayoutPanel: () => layouts++,
      onTapVideo: () => videoTaps++,
    );

    void useView(WidgetTester tester, {double width = 1000}) {
      tester.view.physicalSize = Size(width, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    double videoWidth(WidgetTester tester) =>
        tester.getSize(find.byKey(_videoKey)).width;
    double panelLeft(WidgetTester tester) =>
        tester.getTopLeft(find.byKey(_panelKey)).dx;

    Finder gapBox() => find.byWidgetPredicate(
      (Widget w) => w is ColoredBox && w.color == _kGap,
    );

    testWidgets('展开：动画期间画面宽度冻结在满宽，结束一次性换成窄宽；面板只 build / 排版一次', (
      WidgetTester tester,
    ) async {
      useView(tester);
      await tester.pumpWidget(harness(false));
      expect(find.byKey(_panelKey), findsNothing);
      expect(videoWidth(tester), 1000);

      await tester.pumpWidget(harness(true));
      final List<double> videoWidths = <double>[];
      final List<double> panelLefts = <double>[];
      for (int i = 0; i < 9; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        videoWidths.add(videoWidth(tester));
        panelLefts.add(panelLeft(tester));
      }
      expect(videoWidths.toSet(), <double>{1000}, reason: '动画期间画面不逐帧挤压');
      expect(panelLefts.toSet().length, greaterThan(5), reason: '面板仍逐帧滑入');

      await tester.pumpAndSettle();
      expect(videoWidth(tester), 700);
      expect(builds, 1);
      expect(layouts, 1);
      expect(tester.getSize(find.byKey(_panelKey)).width, 300);
    });

    testWidgets('展开中被面板盖住的那条画面不接点击（命中不越过画面格）', (WidgetTester tester) async {
      useView(tester);
      await tester.pumpWidget(harness(false));
      await tester.pumpWidget(harness(true));
      await tester.pump(const Duration(milliseconds: 100));
      final double left = panelLeft(tester);
      expect(left, lessThan(1000));
      expect(videoWidth(tester), 1000);

      await tester.tapAt(Offset((left + 1000) / 2, 300));
      expect(videoTaps, 0, reason: '面板区域的点击不能落到冻结的画面上');
      await tester.tapAt(Offset(left / 2, 300));
      expect(videoTaps, 1);
      await tester.pumpAndSettle();
    });

    testWidgets('收起：画面冻结在窄宽，与滑出中的列之间由面板底色填满（不露底），结束一次性还原满宽', (
      WidgetTester tester,
    ) async {
      useView(tester);
      await tester.pumpWidget(harness(true));
      expect(videoWidth(tester), 700);
      final int buildsBefore = builds;
      final int layoutsBefore = layouts;

      await tester.pumpWidget(harness(false));
      for (int i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        expect(videoWidth(tester), 700, reason: '收起动画期间画面不逐帧变宽');
        expect(find.byKey(_panelKey), findsOneWidget);
        final double left = panelLeft(tester);
        expect(left, greaterThanOrEqualTo(700));
        // 画面右缘到面板左缘之间整条被底色块覆盖，没有空白。
        final Rect gap = tester.getRect(gapBox());
        expect(gap.left, 700);
        expect(gap.right, closeTo(left, 0.001));
        expect(gap.top, 0);
        expect(gap.bottom, 600);
      }
      // 收起中的残影不接指针。
      final IgnorePointer ignore = tester.widget<IgnorePointer>(
        find.ancestor(
          of: find.byKey(_panelKey),
          matching: find.byType(IgnorePointer),
        ),
      );
      expect(ignore.ignoring, isTrue);

      await tester.pumpAndSettle();
      expect(find.byKey(_panelKey), findsNothing);
      expect(videoWidth(tester), 1000);
      expect(tester.getSize(gapBox()).width, 0);
      expect(builds - buildsBefore, 1);
      expect(layouts - layoutsBefore, 1);
    });

    testWidgets('时长为零（墨水屏 / 减弱动态效果）：直接到终态', (WidgetTester tester) async {
      useView(tester);
      await tester.pumpWidget(harness(false, duration: Duration.zero));
      await tester.pumpWidget(harness(true, duration: Duration.zero));
      await tester.pump();
      expect(find.byKey(_panelKey), findsOneWidget);
      expect(videoWidth(tester), 700);
      await tester.pumpWidget(harness(false, duration: Duration.zero));
      await tester.pump();
      expect(find.byKey(_panelKey), findsNothing);
      expect(videoWidth(tester), 1000);
    });

    testWidgets('收起途中又打开：画面全程不跳（保持最初冻结的宽度），面板不重挂', (WidgetTester tester) async {
      useView(tester);
      await tester.pumpWidget(harness(true));
      final Element before = tester.element(find.byKey(_panelKey));
      await tester.pumpWidget(harness(false));
      await tester.pump(const Duration(milliseconds: 80));
      expect(videoWidth(tester), 700);
      await tester.pumpWidget(harness(true));
      for (int i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        expect(videoWidth(tester), 700);
      }
      await tester.pumpAndSettle();
      expect(videoWidth(tester), 700);
      expect(tester.element(find.byKey(_panelKey)), same(before));
    });

    testWidgets('动画途中窗口尺寸变化：放弃冻结，画面按实际宽度排版', (WidgetTester tester) async {
      useView(tester);
      await tester.pumpWidget(harness(false));
      await tester.pumpWidget(harness(true));
      await tester.pump(const Duration(milliseconds: 60));
      expect(videoWidth(tester), 1000);

      tester.view.physicalSize = const Size(1200, 600);
      await tester.pump();
      final double cell = panelLeft(tester);
      expect(videoWidth(tester), closeTo(cell, 0.001));
      expect(videoWidth(tester), lessThan(1200));
      // 本段动画此后不再冻结：剩余帧画面随列宽走。
      await tester.pump(const Duration(milliseconds: 40));
      expect(videoWidth(tester), closeTo(panelLeft(tester), 0.001));
      await tester.pumpAndSettle();
      expect(videoWidth(tester), 900);
    });

    testWidgets('动画途中面板宽度变化（拖拽把手）：放弃冻结', (WidgetTester tester) async {
      useView(tester);
      await tester.pumpWidget(harness(false));
      await tester.pumpWidget(harness(true));
      await tester.pump(const Duration(milliseconds: 60));
      expect(videoWidth(tester), 1000);

      await tester.pumpWidget(harness(true, width: 350));
      expect(videoWidth(tester), closeTo(panelLeft(tester), 0.001));
      await tester.pumpAndSettle();
      expect(videoWidth(tester), 650);
    });

    testWidgets('静止时窗口变化照常生效（冻结只针对开 / 关动画）', (WidgetTester tester) async {
      useView(tester);
      await tester.pumpWidget(harness(true));
      expect(videoWidth(tester), 700);
      tester.view.physicalSize = const Size(1400, 600);
      await tester.pump();
      expect(videoWidth(tester), 1100);
    });

    testWidgets('live Right <-> Left switch never remounts video child', (
      WidgetTester tester,
    ) async {
      useView(tester);
      int mounts = 0;
      Widget buildSide(VideoSidebarSide side) => Directionality(
        textDirection: TextDirection.ltr,
        child: VideoPushAsideRow(
          open: true,
          width: 300,
          side: side,
          duration: _kDuration,
          curve: Curves.easeOut,
          gapColor: _kGap,
          content: _MountCounter(onMount: () => mounts++),
          builder: (_) => const SizedBox.expand(key: _panelKey),
        ),
      );

      await tester.pumpWidget(buildSide(VideoSidebarSide.right));
      expect(mounts, 1);
      expect(tester.getTopLeft(find.byKey(_panelKey)).dx, 700);

      await tester.pumpWidget(buildSide(VideoSidebarSide.left));
      expect(mounts, 1, reason: 'BUG-3704: video slot must stay mounted');
      expect(tester.getTopLeft(find.byKey(_panelKey)).dx, 0);
      expect(tester.getTopLeft(find.byType(_MountCounter)).dx, 300);
    });

    testWidgets('interactive swipe dismisses past 36% and snaps back below', (
      WidgetTester tester,
    ) async {
      useView(tester);
      final VideoPushAsideController controller = VideoPushAsideController();
      int dismissed = 0;

      Widget buildWidget() => Directionality(
        textDirection: TextDirection.ltr,
        child: VideoPushAsideRow(
          open: true,
          width: 300,
          side: VideoSidebarSide.right,
          controller: controller,
          onSwipeDismissed: () => dismissed++,
          duration: _kDuration,
          curve: Curves.easeOut,
          gapColor: _kGap,
          content: const SizedBox.expand(key: _videoKey),
          builder: (_) => const SizedBox.expand(key: _panelKey),
        ),
      );

      await tester.pumpWidget(buildWidget());
      expect(panelLeft(tester), 700);

      // Drag 20% outward then release -> snaps back open.
      controller.beginInteractiveDrag();
      controller.updateInteractiveDrag(60, panelWidth: 300);
      await tester.pump();
      expect(panelLeft(tester), closeTo(760, 0.5));
      controller.endInteractiveDrag(outwardVelocityDpPerSec: 0);
      await tester.pumpAndSettle();
      expect(panelLeft(tester), 700);
      expect(dismissed, 0);

      // Drag 40% outward then release -> dismisses and notifies host.
      controller.beginInteractiveDrag();
      controller.updateInteractiveDrag(120, panelWidth: 300);
      await tester.pump();
      expect(panelLeft(tester), closeTo(820, 0.5));
      controller.endInteractiveDrag(outwardVelocityDpPerSec: 0);
      await tester.pumpAndSettle();
      expect(dismissed, 1);
    });

    testWidgets('swipe region ignores inward-first drags and mouse drags', (
      WidgetTester tester,
    ) async {
      useView(tester);
      final VideoPushAsideController controller = VideoPushAsideController();
      int dismissed = 0;

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: const MediaQueryData(size: Size(1000, 600)),
            child: VideoPushAsideRow(
              open: true,
              width: 300,
              side: VideoSidebarSide.right,
              controller: controller,
              onSwipeDismissed: () => dismissed++,
              duration: _kDuration,
              curve: Curves.easeOut,
              gapColor: _kGap,
              content: const SizedBox.expand(key: _videoKey),
              builder: (_) => VideoSidebarSwipeDismissRegion(
                side: VideoSidebarSide.right,
                panelWidth: 300,
                controller: controller,
                child: const ColoredBox(
                  key: _panelKey,
                  color: Color(0xFF654321),
                ),
              ),
            ),
          ),
        ),
      );

      // Inward-first drag (left on a right sidebar) then reversing outward must stay ignored.
      final TestGesture inward = await tester.startGesture(
        const Offset(800, 300),
        kind: PointerDeviceKind.touch,
      );
      await inward.moveBy(const Offset(-40, 0));
      await tester.pump();
      await inward.moveBy(const Offset(200, 0));
      await tester.pump();
      await inward.up();
      await tester.pumpAndSettle();
      expect(dismissed, 0);
      expect(panelLeft(tester), 700);

      // Mouse drag must be ignored completely.
      final TestGesture mouse = await tester.startGesture(
        const Offset(800, 300),
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveBy(const Offset(200, 0));
      await tester.pump();
      await mouse.up();
      await tester.pumpAndSettle();
      expect(dismissed, 0);

      // Outward-first touch drag past 36% dismisses.
      final TestGesture outward = await tester.startGesture(
        const Offset(750, 300),
        kind: PointerDeviceKind.touch,
      );
      await outward.moveBy(const Offset(160, 0));
      await tester.pump();
      await outward.up();
      await tester.pumpAndSettle();
      expect(dismissed, 1);
    });

    testWidgets('resize over-drag dismisses without shrinking panel width', (
      WidgetTester tester,
    ) async {
      useView(tester);
      final VideoPushAsideController controller = VideoPushAsideController();
      int dismissed = 0;

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: VideoPushAsideRow(
            open: true,
            width: 240,
            side: VideoSidebarSide.left,
            controller: controller,
            onSwipeDismissed: () => dismissed++,
            duration: _kDuration,
            curve: Curves.easeOut,
            gapColor: _kGap,
            content: const SizedBox.expand(key: _videoKey),
            builder: (_) => const SizedBox.expand(key: _panelKey),
          ),
        ),
      );

      controller.updateResizeOverdrag(80, panelWidth: 240);
      await tester.pump();
      expect(tester.getSize(find.byKey(_panelKey)).width, 240);
      controller.endResizeOverdrag(dismiss: true);
      await tester.pumpAndSettle();
      expect(dismissed, 1);
    });

    testWidgets(
      'monotonic dismiss and snap-back with FushiMotion.standard (no jump on release)',
      (WidgetTester tester) async {
        useView(tester);
        for (final double vel in <double>[0, 600, -60]) {
          final VideoPushAsideController controller =
              VideoPushAsideController();
          int dismissed = 0;
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: VideoPushAsideRow(
                key: ValueKey<String>('dismiss-$vel'),
                open: true,
                width: 300,
                side: VideoSidebarSide.right,
                freezeContentDuringTransition: false,
                controller: controller,
                onSwipeDismissed: () => dismissed++,
                duration: _kDuration,
                curve: FushiMotion.standard,
                gapColor: _kGap,
                content: const SizedBox.expand(key: _videoKey),
                builder: (_) => const SizedBox.expand(key: _panelKey),
              ),
            ),
          );

          controller.beginInteractiveDrag();
          controller.updateInteractiveDrag(120, panelWidth: 300);
          await tester.pump();
          double prev = panelLeft(tester);
          expect(prev, closeTo(820, 0.5));

          controller.endInteractiveDrag(outwardVelocityDpPerSec: vel);
          for (int i = 0; i < 40; i++) {
            await tester.pump(const Duration(milliseconds: 16));
            if (find.byKey(_panelKey).evaluate().isEmpty) break;
            final double curr = panelLeft(tester);
            expect(
              curr,
              greaterThanOrEqualTo(prev - 1e-4),
              reason:
                  'dismiss vel=$vel jumped left on frame $i ($prev -> $curr)',
            );
            prev = curr;
          }
          await tester.pumpAndSettle();
          expect(dismissed, 1, reason: 'dismiss vel=$vel');
        }

        // Snap-back below threshold (25% outward -> 775 dp) must move monotonically left to 700.
        for (final double vel in <double>[0, 60, -400]) {
          final VideoPushAsideController controller =
              VideoPushAsideController();
          int dismissed = 0;
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: VideoPushAsideRow(
                key: ValueKey<String>('snap-$vel'),
                open: true,
                width: 300,
                side: VideoSidebarSide.right,
                freezeContentDuringTransition: false,
                controller: controller,
                onSwipeDismissed: () => dismissed++,
                duration: _kDuration,
                curve: FushiMotion.standard,
                gapColor: _kGap,
                content: const SizedBox.expand(key: _videoKey),
                builder: (_) => const SizedBox.expand(key: _panelKey),
              ),
            ),
          );

          controller.beginInteractiveDrag();
          controller.updateInteractiveDrag(75, panelWidth: 300);
          await tester.pump();
          double prev = panelLeft(tester);
          expect(prev, closeTo(775, 0.5));

          controller.endInteractiveDrag(outwardVelocityDpPerSec: vel);
          for (int i = 0; i < 40; i++) {
            await tester.pump(const Duration(milliseconds: 16));
            final double curr = panelLeft(tester);
            expect(
              curr,
              lessThanOrEqualTo(prev + 1e-4),
              reason:
                  'snap-back vel=$vel jumped right on frame $i ($prev -> $curr)',
            );
            prev = curr;
          }
          await tester.pumpAndSettle();
          expect(panelLeft(tester), closeTo(700, 0.01));
          expect(dismissed, 0);
        }
      },
    );

    testWidgets(
      'monotonic resize over-drag dismiss and snap-back, and full drag waits for release',
      (WidgetTester tester) async {
        useView(tester);
        final VideoPushAsideController controller = VideoPushAsideController();
        int dismissed = 0;

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: VideoPushAsideRow(
              open: true,
              width: 240,
              side: VideoSidebarSide.right,
              freezeContentDuringTransition: false,
              controller: controller,
              onSwipeDismissed: () => dismissed++,
              duration: _kDuration,
              curve: FushiMotion.standard,
              gapColor: _kGap,
              content: const SizedBox.expand(key: _videoKey),
              builder: (_) => const SizedBox.expand(key: _panelKey),
            ),
          ),
        );

        // Over-drag snap-back monotonicity.
        controller.updateResizeOverdrag(48, panelWidth: 240);
        await tester.pump();
        double prev = panelLeft(tester);
        expect(prev, closeTo(808, 0.5));
        controller.endResizeOverdrag(
          dismiss: false,
          outwardVelocityDpPerSec: 40,
        );
        for (int i = 0; i < 40; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          final double curr = panelLeft(tester);
          expect(curr, lessThanOrEqualTo(prev + 1e-4));
          prev = curr;
        }
        await tester.pumpAndSettle();
        expect(panelLeft(tester), closeTo(760, 0.01));
        expect(dismissed, 0);

        // Over-drag dismiss monotonicity.
        controller.updateResizeOverdrag(100, panelWidth: 240);
        await tester.pump();
        prev = panelLeft(tester);
        expect(prev, closeTo(860, 0.5));
        controller.endResizeOverdrag(
          dismiss: true,
          outwardVelocityDpPerSec: 500,
        );
        for (int i = 0; i < 40; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          if (find.byKey(_panelKey).evaluate().isEmpty) break;
          final double curr = panelLeft(tester);
          expect(curr, greaterThanOrEqualTo(prev - 1e-4));
          prev = curr;
        }
        await tester.pumpAndSettle();
        expect(dismissed, 1);

        // Full 100% drag while finger is still down must not dismiss early.
        final VideoPushAsideController fullController =
            VideoPushAsideController();
        int fullDismissed = 0;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: VideoPushAsideRow(
              key: const ValueKey<String>('full-drag'),
              open: true,
              width: 300,
              side: VideoSidebarSide.right,
              freezeContentDuringTransition: false,
              controller: fullController,
              onSwipeDismissed: () => fullDismissed++,
              duration: _kDuration,
              curve: FushiMotion.standard,
              gapColor: _kGap,
              content: const SizedBox.expand(key: _videoKey),
              builder: (_) => const SizedBox.expand(key: _panelKey),
            ),
          ),
        );
        fullController.beginInteractiveDrag();
        fullController.updateInteractiveDrag(300, panelWidth: 300);
        await tester.pump();
        expect(fullDismissed, 0);
        fullController.endInteractiveDrag(outwardVelocityDpPerSec: 0);
        await tester.pump();
        expect(fullDismissed, 1);
      },
    );

    testWidgets(
      'freezeContentDuringTransition=false resizes video 1:1 with zero gap',
      (WidgetTester tester) async {
        useView(tester);
        await tester.pumpWidget(
          harness(false, freezeContentDuringTransition: false),
        );
        expect(videoWidth(tester), 1000);

        // Open transition.
        await tester.pumpWidget(
          harness(true, freezeContentDuringTransition: false),
        );
        for (int i = 0; i < 9; i++) {
          await tester.pump(const Duration(milliseconds: 20));
          expect(tester.getSize(gapBox()).width, 0);
          expect(videoWidth(tester), closeTo(panelLeft(tester), 0.001));
        }
        await tester.pumpAndSettle();
        expect(videoWidth(tester), 700);

        // Close transition.
        await tester.pumpWidget(
          harness(false, freezeContentDuringTransition: false),
        );
        for (int i = 0; i < 9; i++) {
          await tester.pump(const Duration(milliseconds: 20));
          if (find.byKey(_panelKey).evaluate().isEmpty) break;
          expect(tester.getSize(gapBox()).width, 0);
          expect(videoWidth(tester), closeTo(panelLeft(tester), 0.001));
        }
        await tester.pumpAndSettle();
        expect(videoWidth(tester), 1000);

        // Interactive swipe-to-dismiss transition.
        final VideoPushAsideController controller = VideoPushAsideController();
        int dismissed = 0;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: VideoPushAsideRow(
              key: const ValueKey<String>('unfrozen-swipe'),
              open: true,
              width: 300,
              side: VideoSidebarSide.right,
              freezeContentDuringTransition: false,
              controller: controller,
              onSwipeDismissed: () => dismissed++,
              duration: _kDuration,
              curve: FushiMotion.standard,
              gapColor: _kGap,
              content: const SizedBox.expand(key: _videoKey),
              builder: (_) => const SizedBox.expand(key: _panelKey),
            ),
          ),
        );
        controller.beginInteractiveDrag();
        for (final double delta in <double>[40, 50, 50]) {
          controller.updateInteractiveDrag(delta, panelWidth: 300);
          await tester.pump();
          expect(tester.getSize(gapBox()).width, 0);
          expect(videoWidth(tester), closeTo(panelLeft(tester), 0.001));
        }
        controller.endInteractiveDrag(outwardVelocityDpPerSec: 0);
        for (int i = 0; i < 40; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          if (find.byKey(_panelKey).evaluate().isEmpty) break;
          expect(tester.getSize(gapBox()).width, 0);
          expect(videoWidth(tester), closeTo(panelLeft(tester), 0.001));
        }
        await tester.pumpAndSettle();
        expect(dismissed, 1);
        expect(videoWidth(tester), 1000);
      },
    );

    testWidgets(
      'freezeContentDuringTransition=true preserves BUG-3888 freeze during swipe',
      (WidgetTester tester) async {
        useView(tester);
        final VideoPushAsideController controller = VideoPushAsideController();
        int dismissed = 0;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: VideoPushAsideRow(
              open: true,
              width: 300,
              side: VideoSidebarSide.right,
              freezeContentDuringTransition: true,
              controller: controller,
              onSwipeDismissed: () => dismissed++,
              duration: _kDuration,
              curve: FushiMotion.standard,
              gapColor: _kGap,
              content: const SizedBox.expand(key: _videoKey),
              builder: (_) => const SizedBox.expand(key: _panelKey),
            ),
          ),
        );
        expect(videoWidth(tester), 700);
        controller.beginInteractiveDrag();
        controller.updateInteractiveDrag(120, panelWidth: 300);
        await tester.pump();
        expect(videoWidth(tester), 700);
        expect(panelLeft(tester), closeTo(820, 0.5));
        expect(tester.getSize(gapBox()).width, closeTo(120, 0.5));

        controller.endInteractiveDrag(outwardVelocityDpPerSec: 0);
        for (int i = 0; i < 3; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          if (find.byKey(_panelKey).evaluate().isEmpty) break;
          expect(videoWidth(tester), 700);
        }
        await tester.pumpAndSettle();
        expect(dismissed, 1);
        expect(videoWidth(tester), 1000);
      },
    );

    testWidgets(
      'overlayMode keeps Slot 0 full-width at index 0 for right and left docks',
      (WidgetTester tester) async {
        useView(tester);
        for (final VideoSidebarSide side in VideoSidebarSide.values) {
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: VideoPushAsideRow(
                open: true,
                width: 300,
                side: side,
                overlayMode: true,
                duration: Duration.zero,
                curve: Curves.linear,
                gapColor: _kGap,
                content: const SizedBox.expand(key: _videoKey),
                builder: (_) => const SizedBox.expand(key: _panelKey),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(videoWidth(tester), 1000);
          expect(gapBox(), findsNothing);
          if (side == VideoSidebarSide.right) {
            expect(panelLeft(tester), 700);
          } else {
            expect(panelLeft(tester), 0);
          }
          // Slot 0 remains first child, Slot 1 remains second child (BUG-3704).
          final Stack stack = tester.widget<Stack>(find.byType(Stack).first);
          expect(
            stack.children[0].key,
            const ValueKey<String>('video-push-aside-content-slot'),
          );
          expect(
            stack.children[1].key,
            const ValueKey<String>('video-push-aside-panel-slot'),
          );
        }
      },
    );
  });
}

class _MountCounter extends StatefulWidget {
  const _MountCounter({required this.onMount});
  final VoidCallback onMount;

  @override
  State<_MountCounter> createState() => _MountCounterState();
}

class _MountCounterState extends State<_MountCounter> {
  @override
  void initState() {
    super.initState();
    widget.onMount();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

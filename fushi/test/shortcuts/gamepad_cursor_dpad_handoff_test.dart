import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/focus/fushi_focus_controller.dart';
import 'package:fushi/src/media/video/video_sidebar_gamepad_host.dart';
import 'package:fushi/src/shortcuts/gamepad_cursor_controller.dart';
import 'package:fushi/src/shortcuts/gamepad_service.dart';

void main() {
  group('GamepadCursorController D-pad handoff timing', () {
    test(
      'consumes fresh handoff position and drops expired or cleared ones',
      () {
        DateTime now = DateTime(2026, 1, 1, 0, 0, 0);
        final GamepadCursorController controller = GamepadCursorController(
          clock: () => now,
        );
        controller.onCursorStateChanged(
          visible: true,
          position: const Offset(120, 240),
        );
        controller.onPhysicalDpadUsed(position: const Offset(120, 240));
        expect(controller.consumeDpadHandoffPosition(), const Offset(120, 240));
        expect(controller.consumeDpadHandoffPosition(), isNull);

        controller.onCursorStateChanged(
          visible: true,
          position: const Offset(50, 60),
        );
        controller.onPhysicalDpadUsed(position: const Offset(50, 60));
        now = now.add(const Duration(milliseconds: 300));
        expect(controller.consumeDpadHandoffPosition(), isNull);

        controller.onCursorStateChanged(
          visible: true,
          position: const Offset(70, 80),
        );
        controller.onPhysicalDpadUsed(position: const Offset(70, 80));
        controller.onRealTouchDetected();
        expect(controller.consumeDpadHandoffPosition(), isNull);
      },
    );
  });

  group('FushiFocusController focusAtGlobalPosition (Option B)', () {
    testWidgets(
      'direct hit lands without scrolling; already visibly focused advances; '
      'empty space anchors within 160dp and returns none beyond 160dp',
      (WidgetTester tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(800, 600);
        addTearDown(tester.view.reset);

        late FushiFocusController focus;
        final FocusNode nodeA = FocusNode(debugLabel: 'A');
        final FocusNode nodeB = FocusNode(debugLabel: 'B');
        final FocusNode nodeFar = FocusNode(debugLabel: 'Far');
        addTearDown(() {
          nodeA.dispose();
          nodeB.dispose();
          nodeFar.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: FushiFocusRoot(
              child: Builder(
                builder: (BuildContext context) {
                  focus = FushiFocusRoot.controllerOf(context);
                  return Stack(
                    children: <Widget>[
                      Positioned(
                        left: 40,
                        top: 40,
                        width: 100,
                        height: 60,
                        child: Focus(
                          focusNode: nodeA,
                          child: const SizedBox.expand(),
                        ),
                      ),
                      Positioned(
                        left: 200,
                        top: 40,
                        width: 100,
                        height: 60,
                        child: Focus(
                          focusNode: nodeB,
                          child: const SizedBox.expand(),
                        ),
                      ),
                      Positioned(
                        left: 650,
                        top: 450,
                        width: 100,
                        height: 60,
                        child: Focus(
                          focusNode: nodeFar,
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Direct hit on B when nothing is highlighted -> landed on B.
        FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.alwaysTouch;
        expect(
          focus.focusAtGlobalPosition(const Offset(240, 70)),
          FushiCursorFocusResult.landed,
        );
        await tester.pump();
        expect(nodeB.hasPrimaryFocus, isTrue);

        // Same node B in touch mode (highlight hidden) -> landed to light ring.
        expect(
          focus.focusAtGlobalPosition(const Offset(240, 70)),
          FushiCursorFocusResult.landed,
        );

        // Same node B in traditional mode -> alreadyFocused so D-pad moves!
        FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.alwaysTraditional;
        await tester.pump();
        expect(
          focus.focusAtGlobalPosition(const Offset(240, 70)),
          FushiCursorFocusResult.alreadyFocused,
        );

        // Empty space within 160dp of A -> lands on A.
        expect(
          focus.focusAtGlobalPosition(const Offset(40, 200)),
          FushiCursorFocusResult.landed,
        );
        await tester.pump();
        expect(nodeA.hasPrimaryFocus, isTrue);

        // Empty space > 160dp from every target -> none.
        expect(
          focus.focusAtGlobalPosition(const Offset(400, 480)),
          FushiCursorFocusResult.none,
        );
      },
    );

    testWidgets('respects modal dialog scope isolation', (
      WidgetTester tester,
    ) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(800, 600);
      addTearDown(tester.view.reset);

      late FushiFocusController focus;
      final FocusNode bgNode = FocusNode(debugLabel: 'Background');
      final FocusNode dialogNode = FocusNode(debugLabel: 'Dialog');
      addTearDown(() {
        bgNode.dispose();
        dialogNode.dispose();
      });

      late BuildContext rootCtx;
      await tester.pumpWidget(
        MaterialApp(
          home: FushiFocusRoot(
            child: Builder(
              builder: (BuildContext context) {
                rootCtx = context;
                focus = FushiFocusRoot.controllerOf(context);
                return Stack(
                  children: <Widget>[
                    Positioned(
                      left: 20,
                      top: 20,
                      width: 120,
                      height: 60,
                      child: Focus(
                        focusNode: bgNode,
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      showDialog<void>(
        context: rootCtx,
        builder: (BuildContext context) => Align(
          alignment: Alignment.center,
          child: SizedBox(
            width: 160,
            height: 80,
            child: Focus(
              autofocus: true,
              focusNode: dialogNode,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Cursor sits right on top of bgNode behind the modal -> MUST NOT leak!
      final FushiCursorFocusResult res = focus.focusAtGlobalPosition(
        const Offset(60, 40),
      );
      await tester.pump();
      expect(bgNode.hasPrimaryFocus, isFalse);
      expect(res, isNot(FushiCursorFocusResult.landed));
      expect(
        gamepadMoveFocusInDirection(rootCtx, TraversalDirection.down),
        isA<bool>(),
      );
    });
  });

  group('VideoSidebarRowHitTag', () {
    testWidgets('resolves exact row index via hitTestInView', (
      WidgetTester tester,
    ) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(400, 300);
      addTearDown(tester.view.reset);

      final Object owner = Object();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: <Widget>[
                for (int i = 0; i < 3; i++)
                  MetaData(
                    behavior: HitTestBehavior.translucent,
                    metaData: VideoSidebarRowHitTag(owner: owner, index: i),
                    child: const SizedBox(height: 50, width: double.infinity),
                  ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        hitTestVideoSidebarRowIndex(
          owner: owner,
          globalPos: const Offset(50, 25),
        ),
        0,
      );
      expect(
        hitTestVideoSidebarRowIndex(
          owner: owner,
          globalPos: const Offset(50, 75),
        ),
        1,
      );
      expect(
        hitTestVideoSidebarRowIndex(
          owner: owner,
          globalPos: const Offset(50, 125),
        ),
        2,
      );
      expect(
        hitTestVideoSidebarRowIndex(
          owner: owner,
          globalPos: const Offset(50, 250),
        ),
        isNull,
      );
      expect(
        hitTestVideoSidebarRowIndex(
          owner: Object(),
          globalPos: const Offset(50, 75),
        ),
        isNull,
      );
    });
  });
}

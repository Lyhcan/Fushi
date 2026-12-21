import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/focus/fushi_focus_controller.dart';
import 'package:fushi/src/shortcuts/gamepad_service.dart';
import 'package:fushi/src/shortcuts/input_binding.dart';
import 'package:fushi/src/utils/components/fushi_material_components.dart';

void main() {
  testWidgets('clickable FushiCard registers with the focus root', (
    WidgetTester tester,
  ) async {
    int taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: FushiFocusRoot(
          child: Column(
            children: <Widget>[
              FushiCard(
                focusId: const FushiFocusId('first-card'),
                onTap: () => taps += 1,
                child: const SizedBox(width: 80, height: 48),
              ),
              FushiCard(
                focusId: const FushiFocusId('second-card'),
                onTap: () => taps += 1,
                child: const SizedBox(width: 80, height: 48),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    final BuildContext context = tester.element(find.byType(Column));
    final FushiFocusController controller = FushiFocusRoot.controllerOf(
      context,
    );
    expect(controller.requestById(const FushiFocusId('first-card')), isTrue);
    await tester.pump();

    expect(controller.activeId, const FushiFocusId('first-card'));

    Actions.maybeInvoke<ActivateIntent>(
      controller.activeContext!,
      const ActivateIntent(),
    );
    expect(taps, 1);
  });

  testWidgets('FushiCard handles Hold A and short A without double-firing', (
    WidgetTester tester,
  ) async {
    int taps = 0;
    int longPresses = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: FushiFocusRoot(
          child: Scaffold(
            body: Center(
              child: FushiCard(
                focusId: const FushiFocusId('long-press-card'),
                onTap: () => taps += 1,
                onLongPress: () => longPresses += 1,
                child: const SizedBox(width: 120, height: 64),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final FushiFocusController controller = FushiFocusRoot.controllerOf(
      tester.element(find.byType(Scaffold)),
    );
    expect(
      controller.requestById(const FushiFocusId('long-press-card')),
      isTrue,
    );
    await tester.pump();

    // Desktop polled GamepadLongPressIntent triggers onLongPress directly.
    final Object? handled = Actions.maybeInvoke<GamepadLongPressIntent>(
      controller.activeContext!,
      const GamepadLongPressIntent(GamepadButton.a),
    );
    expect(handled, isTrue);
    expect(longPresses, 1);
    expect(taps, 0);

    // Native Android short A press fires onTap exactly once.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.gameButtonA);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.gameButtonA);
    await tester.pump();
    expect(taps, 1);
    expect(longPresses, 1);

    // Native Android Hold A fires onLongPress and does NOT fire onTap on up.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.gameButtonA);
    await tester.pump(
      const Duration(milliseconds: GamepadFrameProcessor.longPressMs + 40),
    );
    await tester.sendKeyUpEvent(LogicalKeyboardKey.gameButtonA);
    await tester.pump();
    expect(longPresses, 2);
    expect(taps, 1);
  });
}

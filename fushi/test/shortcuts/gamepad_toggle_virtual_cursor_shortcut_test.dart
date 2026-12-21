import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/shortcuts/gamepad_analog_bridge.dart';
import 'package:fushi/src/shortcuts/input_binding.dart';
import 'package:fushi/src/shortcuts/shortcut_action.dart';
import 'package:fushi/src/shortcuts/shortcut_defaults.dart';

void main() {
  test('gamepadToggleVirtualCursor defaults to R3 across all 5 platforms', () {
    expect(
      ShortcutAction.gamepadToggleVirtualCursor.scope,
      ShortcutScope.gamepad,
    );
    expect(
      ShortcutAction.gamepadToggleVirtualCursor.key,
      'gamepad_toggle_virtual_cursor',
    );
    expect(
      ShortcutAction.gamepadToggleVirtualCursor.channels,
      const <ShortcutChannel>{ShortcutChannel.gamepad},
    );
    for (final TargetPlatform platform in const <TargetPlatform>[
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.linux,
      TargetPlatform.android,
      TargetPlatform.iOS,
    ]) {
      final ShortcutBindingSet set = ShortcutDefaults.forPlatform(
        platform,
      )[ShortcutAction.gamepadToggleVirtualCursor]!;
      expect(set.gamepadBindings, const <GamepadBinding>[
        GamepadBinding(GamepadButton.thumbRight),
      ], reason: 'expected R3 default on $platform');
      expect(
        set.keyboardBindings,
        isEmpty,
        reason: 'gamepad-only on $platform',
      );
    }
  });

  test(
    'GamepadShortcutCaptureGuard is ref-counted and notifies edges only',
    () {
      GamepadShortcutCaptureGuard.resetForTest();
      final List<bool> events = <bool>[];
      GamepadShortcutCaptureGuard.onChanged = events.add;

      GamepadShortcutCaptureGuard.enter();
      GamepadShortcutCaptureGuard.enter();
      expect(GamepadShortcutCaptureGuard.isActive, isTrue);
      expect(events, const <bool>[true]);

      GamepadShortcutCaptureGuard.exit();
      expect(GamepadShortcutCaptureGuard.isActive, isTrue);
      expect(events, const <bool>[true]);

      GamepadShortcutCaptureGuard.exit();
      expect(GamepadShortcutCaptureGuard.isActive, isFalse);
      expect(events, const <bool>[true, false]);
      GamepadShortcutCaptureGuard.resetForTest();
    },
  );
}

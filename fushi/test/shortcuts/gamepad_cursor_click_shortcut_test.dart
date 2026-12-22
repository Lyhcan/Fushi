import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/shortcuts/gamepad_analog_bridge.dart';
import 'package:fushi/src/shortcuts/gamepad_cursor_controller.dart';
import 'package:fushi/src/shortcuts/gamepad_cursor_settings.dart';
import 'package:fushi/src/shortcuts/input_binding.dart';
import 'package:fushi/src/shortcuts/shortcut_action.dart';
import 'package:fushi/src/shortcuts/shortcut_defaults.dart';
import 'package:fushi/src/shortcuts/shortcut_registry.dart';

class _RecordingBridge extends NoopGamepadAnalogBridge {
  List<int> lastClickKeyCodes = const <int>[];
  List<int> lastToggleKeyCodes = const <int>[];
  int syncCount = 0;

  @override
  void syncConfig({
    required bool enabled,
    required List<int> toggleKeyCodes,
    List<int> clickKeyCodes = const <int>[96],
    required bool shortcutCaptureActive,
    required bool rawInputClaimed,
    required bool suspendSelectForLookup,
    required bool cursorVisible,
    GamepadCursorActivationMode activationMode =
        GamepadCursorDefaults.activationMode,
    bool shortcutAutoHide = false,
    GamepadCursorStick cursorStick = GamepadCursorDefaults.cursorStick,
    double cursorSpeed = 900.0,
    double deadzone = 0.24,
    int autoHideSeconds = 3,
    bool hoverLookup = false,
  }) {
    syncCount++;
    lastToggleKeyCodes = List<int>.from(toggleKeyCodes);
    lastClickKeyCodes = List<int>.from(clickKeyCodes);
  }
}

void main() {
  test('gamepadCursorClick defaults to A across all 5 platforms', () {
    expect(ShortcutAction.gamepadCursorClick.scope, ShortcutScope.gamepad);
    expect(ShortcutAction.gamepadCursorClick.key, 'gamepad_cursor_click');
    expect(ShortcutAction.gamepadCursorClick.channels, const <ShortcutChannel>{
      ShortcutChannel.gamepad,
    });
    for (final TargetPlatform platform in const <TargetPlatform>[
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.macOS,
      TargetPlatform.android,
      TargetPlatform.iOS,
    ]) {
      final ShortcutBindingSet set = ShortcutDefaults.forPlatform(
        platform,
      )[ShortcutAction.gamepadCursorClick]!;
      expect(set.gamepadBindings, const <GamepadBinding>[
        GamepadBinding(GamepadButton.a),
      ], reason: 'platform=$platform');
      expect(set.keyboardBindings, isEmpty, reason: 'platform=$platform');
    }
  });

  test('modal coexistence allows gamepadCursorClick and focusActivate on A '
      'while keeping real conflicts intact', () {
    final FushiShortcutRegistry registry = FushiShortcutRegistry()
      ..loadDefaults(TargetPlatform.android);

    // focusActivate stays default winner when cursor is hidden.
    expect(
      registry.resolveGamepad(GamepadButton.a, scope: ShortcutScope.gamepad),
      ShortcutAction.focusActivate,
    );

    // Coexistence: binding either peer to A does NOT conflict with the other.
    expect(
      registry.hasGamepadConflict(
        ShortcutScope.gamepad,
        const GamepadBinding(GamepadButton.a),
        exclude: ShortcutAction.gamepadCursorClick,
      ),
      isNull,
    );
    expect(
      registry.hasGamepadConflict(
        ShortcutScope.gamepad,
        const GamepadBinding(GamepadButton.a),
        exclude: ShortcutAction.focusActivate,
      ),
      isNull,
    );

    // Real conflicts stay detected.
    expect(
      registry.hasGamepadConflict(
        ShortcutScope.gamepad,
        const GamepadBinding(GamepadButton.thumbRight),
        exclude: ShortcutAction.gamepadCursorClick,
      ),
      ShortcutAction.gamepadToggleVirtualCursor,
    );
    expect(
      registry.hasGamepadConflict(
        ShortcutScope.gamepad,
        const GamepadBinding(GamepadButton.dpadUp),
        exclude: ShortcutAction.gamepadCursorClick,
      ),
      ShortcutAction.dpadUp,
    );

    // Preempting globalExternal conflict stays detected.
    registry.updateBinding(
      ShortcutAction.globalExternalLookup,
      const ShortcutBindingSet(
        gamepadBindings: <GamepadBinding>[GamepadBinding(GamepadButton.x)],
      ),
    );
    expect(
      registry.hasGamepadConflict(
        ShortcutScope.gamepad,
        const GamepadBinding(GamepadButton.x),
        exclude: ShortcutAction.gamepadCursorClick,
      ),
      ShortcutAction.globalExternalLookup,
    );
  });

  test('GamepadCursorController syncs dynamic clickKeyCodes including LT and '
      'preserves empty list without falling back to A', () {
    final _RecordingBridge bridge = _RecordingBridge();
    final FushiShortcutRegistry registry = FushiShortcutRegistry()
      ..loadDefaults(TargetPlatform.android);
    final GamepadCursorController controller = GamepadCursorController(
      bridge: bridge,
    );
    addTearDown(controller.stop);

    controller.start(registry: registry);
    expect(bridge.lastClickKeyCodes, const <int>[96]); // A

    registry.updateBinding(
      ShortcutAction.gamepadCursorClick,
      const ShortcutBindingSet(
        gamepadBindings: <GamepadBinding>[
          GamepadBinding(GamepadButton.x),
          GamepadBinding(GamepadButton.lt),
        ],
      ),
    );
    expect(bridge.lastClickKeyCodes, const <int>[99, 104]); // X, L2

    registry.updateBinding(
      ShortcutAction.gamepadCursorClick,
      const ShortcutBindingSet(),
    );
    expect(
      bridge.lastClickKeyCodes,
      isEmpty,
      reason: 'clearing the binding must disable click, not fall back to A',
    );
  });
}

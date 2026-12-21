/// Device-local preference keys and enums for the 120 Hz gamepad virtual cursor
/// and analog scroll engine (Stage 2.3B).
library;

const String kGamepadAnalogDeadzonePrefKey = 'gamepad_analog_deadzone';
const String kGamepadAnalogScrollSpeedPrefKey = 'gamepad_analog_scroll_speed';
const String kGamepadCursorActivationModePrefKey =
    'gamepad_cursor_activation_mode';
const String kGamepadCursorAutoHideSecondsPrefKey =
    'gamepad_cursor_auto_hide_seconds';
const String kGamepadCursorHoverLookupPrefKey = 'gamepad_cursor_hover_lookup';
const String kGamepadCursorShortcutAutoHidePrefKey =
    'gamepad_cursor_shortcut_auto_hide';
const String kGamepadCursorSpeedPrefKey = 'gamepad_cursor_speed';
const String kGamepadCursorStickPrefKey = 'gamepad_cursor_stick';
const String kGamepadVirtualCursorEnabledPrefKey =
    'gamepad_virtual_cursor_enabled';

/// Default values and clamping bounds for gamepad cursor/scroll tuning.
abstract final class GamepadCursorDefaults {
  static const bool enabled = true;
  static const GamepadCursorActivationMode activationMode =
      GamepadCursorActivationMode.autoWake;
  static const bool shortcutAutoHide = false;
  static const GamepadCursorStick cursorStick = GamepadCursorStick.right;
  static const double cursorSpeed = 900.0;
  static const double cursorSpeedMin = 300.0;
  static const double cursorSpeedMax = 2000.0;
  static const double scrollSpeed = 1000.0;
  static const double scrollSpeedMin = 200.0;
  static const double scrollSpeedMax = 2400.0;
  static const double deadzone = 0.24;
  static const double deadzoneMin = 0.05;
  static const double deadzoneMax = 0.60;
  static const GamepadCursorAutoHide autoHide =
      GamepadCursorAutoHide.threeSeconds;
  static const bool hoverLookup = false;
}

/// How the virtual cursor wakes up when [kGamepadVirtualCursorEnabledPrefKey]
/// is ON.
enum GamepadCursorActivationMode {
  /// Moving the cursor stick immediately wakes the cursor; shortcut toggle
  /// also works in this mode.
  autoWake('auto_wake'),

  /// Stick bumps do NOT wake the cursor; only the configurable toggle
  /// shortcut wakes it.
  shortcutToggle('shortcut_toggle');

  const GamepadCursorActivationMode(this.wireValue);
  final String wireValue;

  static GamepadCursorActivationMode resolve(Object? raw) {
    if (raw is String) {
      for (final GamepadCursorActivationMode mode in values) {
        if (mode.wireValue == raw || mode.name == raw) return mode;
      }
    }
    return GamepadCursorDefaults.activationMode;
  }
}

/// Which physical analog stick moves the virtual cursor; the opposite stick
/// automatically drives continuous 120 Hz analog scrolling.
enum GamepadCursorStick {
  right('right'),
  left('left');

  const GamepadCursorStick(this.wireValue);
  final String wireValue;

  static GamepadCursorStick resolve(Object? raw) {
    if (raw is String) {
      for (final GamepadCursorStick stick in values) {
        if (stick.wireValue == raw || stick.name == raw) return stick;
      }
    }
    return GamepadCursorDefaults.cursorStick;
  }
}

/// Auto-hide timeout options for the virtual cursor (`0` = Never).
enum GamepadCursorAutoHide {
  twoSeconds(2),
  threeSeconds(3),
  fiveSeconds(5),
  tenSeconds(10),
  never(0);

  const GamepadCursorAutoHide(this.seconds);
  final int seconds;

  Duration? get duration => seconds > 0 ? Duration(seconds: seconds) : null;

  static GamepadCursorAutoHide resolve(Object? raw) {
    final int? parsed = raw is int
        ? raw
        : (raw is num ? raw.toInt() : int.tryParse(raw?.toString() ?? ''));
    if (parsed != null) {
      for (final GamepadCursorAutoHide option in values) {
        if (option.seconds == parsed) return option;
      }
    }
    return GamepadCursorDefaults.autoHide;
  }
}

double clampGamepadCursorSpeed(num? raw) {
  final double v = raw?.toDouble() ?? GamepadCursorDefaults.cursorSpeed;
  if (v.isNaN || v.isInfinite) return GamepadCursorDefaults.cursorSpeed;
  return v.clamp(
    GamepadCursorDefaults.cursorSpeedMin,
    GamepadCursorDefaults.cursorSpeedMax,
  );
}

double clampGamepadScrollSpeed(num? raw) {
  final double v = raw?.toDouble() ?? GamepadCursorDefaults.scrollSpeed;
  if (v.isNaN || v.isInfinite) return GamepadCursorDefaults.scrollSpeed;
  return v.clamp(
    GamepadCursorDefaults.scrollSpeedMin,
    GamepadCursorDefaults.scrollSpeedMax,
  );
}

double clampGamepadDeadzone(num? raw) {
  final double v = raw?.toDouble() ?? GamepadCursorDefaults.deadzone;
  if (v.isNaN || v.isInfinite) return GamepadCursorDefaults.deadzone;
  return v.clamp(
    GamepadCursorDefaults.deadzoneMin,
    GamepadCursorDefaults.deadzoneMax,
  );
}

/// Device-local preference keys and enums for the 120 Hz gamepad virtual cursor
/// and analog scroll engine (Stage 2.3B).
library;

import 'dart:ui' show Color;

const String kGamepadAnalogDeadzonePrefKey = 'gamepad_analog_deadzone';
const String kGamepadAnalogScrollSpeedPrefKey = 'gamepad_analog_scroll_speed';
const String kGamepadCursorActivationModePrefKey =
    'gamepad_cursor_activation_mode';
const String kGamepadCursorAutoHideSecondsPrefKey =
    'gamepad_cursor_auto_hide_seconds';
const String kGamepadCursorClickAnimationPrefKey =
    'gamepad_cursor_click_animation';
const String kGamepadCursorColorPrefKey = 'gamepad_cursor_color';
const String kGamepadCursorHoverLookupPrefKey = 'gamepad_cursor_hover_lookup';
const String kGamepadCursorOpacityPrefKey = 'gamepad_cursor_opacity';
const String kGamepadCursorOutlinePrefKey = 'gamepad_cursor_outline';
const String kGamepadCursorShortcutAutoHidePrefKey =
    'gamepad_cursor_shortcut_auto_hide';
const String kGamepadCursorSizePrefKey = 'gamepad_cursor_size';
const String kGamepadCursorSpeedPrefKey = 'gamepad_cursor_speed';
const String kGamepadCursorStickPrefKey = 'gamepad_cursor_stick';
const String kGamepadCursorStylePrefKey = 'gamepad_cursor_style';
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
  static const GamepadCursorStyleKind style = GamepadCursorStyleKind.ring;
  static const double baseBoxSizeDp = 48.0;
  static const double pointerBaseBoxSizeDp = 64.0;
  static const double minBoxSizeDp = 24.0;
  static const double maxBoxSizeDp = 128.0;
  static const double sizeScale = 1.0;
  static const double sizeScaleMin = 0.60;
  static const double sizeScaleMax = 2.00;
  static const GamepadCursorColorPreset color = GamepadCursorColorPreset.white;
  static const double opacity = 1.0;
  static const double opacityMin = 0.35;
  static const double opacityMax = 1.00;
  static const GamepadCursorOutline outline = GamepadCursorOutline.normal;
  static const bool clickAnimation = true;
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

double clampGamepadCursorSizeScale(num? raw) {
  final double v = raw?.toDouble() ?? GamepadCursorDefaults.sizeScale;
  if (v.isNaN || v.isInfinite) return GamepadCursorDefaults.sizeScale;
  return v.clamp(
    GamepadCursorDefaults.sizeScaleMin,
    GamepadCursorDefaults.sizeScaleMax,
  );
}

double clampGamepadCursorOpacity(num? raw) {
  final double v = raw?.toDouble() ?? GamepadCursorDefaults.opacity;
  if (v.isNaN || v.isInfinite) return GamepadCursorDefaults.opacity;
  return v.clamp(
    GamepadCursorDefaults.opacityMin,
    GamepadCursorDefaults.opacityMax,
  );
}

/// Visual shape of the virtual cursor (mirrored 1:1 in `GamepadCursorStyle.java`).
enum GamepadCursorStyleKind {
  ring('ring_dot'),
  dot('dot'),
  pointer('pointer'),
  crosshair('crosshair');

  const GamepadCursorStyleKind(this.wireValue);
  final String wireValue;

  static GamepadCursorStyleKind resolve(Object? raw) {
    if (raw is String) {
      for (final GamepadCursorStyleKind kind in values) {
        if (kind.wireValue == raw || kind.name == raw) return kind;
      }
    }
    return GamepadCursorDefaults.style;
  }
}

/// High-contrast color presets for the virtual cursor.
enum GamepadCursorColorPreset {
  white('white', Color(0xF5FFFFFF)),
  theme('theme', null),
  cyan('cyan', Color(0xFF38BDF8)),
  yellow('yellow', Color(0xFFFACC15)),
  green('green', Color(0xFF4ADE80)),
  coral('coral', Color(0xFFFB7185)),
  purple('purple', Color(0xFFC084FC)),
  obsidian('obsidian', Color(0xFF111827));

  const GamepadCursorColorPreset(this.wireValue, this.fixedColor);
  final String wireValue;
  final Color? fixedColor;

  static GamepadCursorColorPreset resolve(Object? raw) {
    if (raw is String) {
      for (final GamepadCursorColorPreset preset in values) {
        if (preset.wireValue == raw || preset.name == raw) return preset;
      }
    }
    return GamepadCursorDefaults.color;
  }
}

/// Wire selection for the virtual cursor color: either one of the 8 curated
/// [GamepadCursorColorPreset] values (including dynamic `theme`) or a custom
/// opaque `#RRGGBB` color persisted in the same `gamepad_cursor_color` key.
class GamepadCursorColorSelection {
  const GamepadCursorColorSelection.preset(GamepadCursorColorPreset this.preset)
    : customColor = null;

  const GamepadCursorColorSelection._custom(Color this.customColor)
    : preset = null;

  factory GamepadCursorColorSelection.custom(Color color) =>
      GamepadCursorColorSelection._custom(
        Color(0xFF000000 | (color.toARGB32() & 0x00FFFFFF)),
      );

  static const GamepadCursorColorSelection defaultSelection =
      GamepadCursorColorSelection.preset(GamepadCursorDefaults.color);

  static final RegExp _strictHexPattern = RegExp(r'^#([0-9a-fA-F]{6})$');

  final GamepadCursorColorPreset? preset;
  final Color? customColor;

  bool get isCustom => customColor != null;

  String get wireValue {
    final GamepadCursorColorPreset? p = preset;
    if (p != null) return p.wireValue;
    final int rgb = customColor!.toARGB32() & 0x00FFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }

  static GamepadCursorColorSelection resolve(Object? raw) {
    if (raw is String) {
      final String trimmed = raw.trim();
      final String lower = trimmed.toLowerCase();
      for (final GamepadCursorColorPreset preset
          in GamepadCursorColorPreset.values) {
        if (preset.wireValue == lower || preset.name == lower) {
          return GamepadCursorColorSelection.preset(preset);
        }
      }
      final RegExpMatch? match = _strictHexPattern.firstMatch(trimmed);
      if (match != null) {
        final int rgb = int.parse(match.group(1)!, radix: 16);
        return GamepadCursorColorSelection._custom(Color(0xFF000000 | rgb));
      }
    }
    return defaultSelection;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GamepadCursorColorSelection &&
          preset == other.preset &&
          customColor == other.customColor;

  @override
  int get hashCode => Object.hash(preset, customColor);
}

/// Contrast outline thickness multiplier for the virtual cursor.
enum GamepadCursorOutline {
  thin('thin', 0.65),
  normal('normal', 1.0),
  bold('bold', 1.45);

  const GamepadCursorOutline(this.wireValue, this.scale);
  final String wireValue;
  final double scale;

  static GamepadCursorOutline resolve(Object? raw) {
    if (raw is String) {
      for (final GamepadCursorOutline thickness in values) {
        if (thickness.wireValue == raw || thickness.name == raw) {
          return thickness;
        }
      }
    }
    return GamepadCursorDefaults.outline;
  }
}

/// Immutable resolved visual style shared between Flutter (`GamepadCursorPainter`)
/// and native Android (`GamepadCursorStyle.java` / `GamepadCursorView.java`).
class ResolvedGamepadCursorVisuals {
  const ResolvedGamepadCursorVisuals({
    required this.style,
    required this.boxSizeDp,
    required this.sizeScale,
    required this.color,
    required this.pressedColor,
    required this.pressedFill,
    required this.outlineColor,
    required this.centerHaloColor,
    required this.centerDotColor,
    required this.opacity,
    required this.outlineScale,
    required this.clickFeedback,
  });

  final GamepadCursorStyleKind style;
  final double boxSizeDp;
  final double sizeScale;
  final Color color;
  final Color pressedColor;
  final Color pressedFill;
  final Color outlineColor;
  final Color centerHaloColor;
  final Color centerDotColor;
  final double opacity;
  final double outlineScale;
  final bool clickFeedback;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ResolvedGamepadCursorVisuals &&
          style == other.style &&
          boxSizeDp == other.boxSizeDp &&
          sizeScale == other.sizeScale &&
          color == other.color &&
          pressedColor == other.pressedColor &&
          pressedFill == other.pressedFill &&
          outlineColor == other.outlineColor &&
          centerHaloColor == other.centerHaloColor &&
          centerDotColor == other.centerDotColor &&
          opacity == other.opacity &&
          outlineScale == other.outlineScale &&
          clickFeedback == other.clickFeedback;

  @override
  int get hashCode => Object.hash(
    style,
    boxSizeDp,
    sizeScale,
    color,
    pressedColor,
    pressedFill,
    outlineColor,
    centerHaloColor,
    centerDotColor,
    opacity,
    outlineScale,
    clickFeedback,
  );
}

/// Resolves exact cursor geometry and automatic contrast colors.
/// Defaults (`white`, `ring`, `100%`, `normal`, `opacity=1.0`, `click=true`)
/// reproduce checkpoint `114f39b3de` pixel-for-pixel.
ResolvedGamepadCursorVisuals resolveGamepadCursorVisuals({
  required GamepadCursorStyleKind style,
  required double sizeScale,
  required GamepadCursorColorPreset colorPreset,
  required double opacity,
  required GamepadCursorOutline outline,
  required bool clickAnimation,
  Color? themePrimary,
  Color? customColor,
}) {
  final double scale = clampGamepadCursorSizeScale(sizeScale);
  final double baseDp = style == GamepadCursorStyleKind.pointer
      ? GamepadCursorDefaults.pointerBaseBoxSizeDp
      : GamepadCursorDefaults.baseBoxSizeDp;
  final double boxSizeDp = (baseDp * scale).clamp(
    GamepadCursorDefaults.minBoxSizeDp,
    GamepadCursorDefaults.maxBoxSizeDp,
  );
  final double resolvedOpacity = clampGamepadCursorOpacity(opacity);

  if (customColor == null && colorPreset == GamepadCursorColorPreset.white) {
    return ResolvedGamepadCursorVisuals(
      style: style,
      boxSizeDp: boxSizeDp,
      sizeScale: scale,
      color: const Color(0xF5FFFFFF),
      pressedColor: const Color(0xFFE0F2FE),
      pressedFill: const Color(0x4438BDF8),
      outlineColor: const Color(0x99000000),
      centerHaloColor: const Color(0xB3000000),
      centerDotColor: const Color(0xFFFFFFFF),
      opacity: resolvedOpacity,
      outlineScale: outline.scale,
      clickFeedback: clickAnimation,
    );
  }

  final Color fg = customColor != null
      ? Color(0xFF000000 | (customColor.toARGB32() & 0x00FFFFFF))
      : (colorPreset == GamepadCursorColorPreset.theme
            ? (themePrimary ?? const Color(0xFF38BDF8))
            : colorPreset.fixedColor!);
  final double lum = fg.computeLuminance();
  final bool darkForeground = lum < 0.35;
  final bool veryLightForeground = lum > 0.85;
  final Color pressedColor = veryLightForeground
      ? (Color.lerp(fg, const Color(0xFFBAE6FD), 0.55) ??
            const Color(0xFFE0F2FE))
      : (Color.lerp(
              fg,
              const Color(0xFFFFFFFF),
              darkForeground ? 0.38 : 0.35,
            ) ??
            fg);
  final Color pressedFill = darkForeground
      ? const Color(0x52FFFFFF)
      : (veryLightForeground
            ? const Color(0x4438BDF8)
            : fg.withValues(alpha: 0.30));

  return ResolvedGamepadCursorVisuals(
    style: style,
    boxSizeDp: boxSizeDp,
    sizeScale: scale,
    color: fg,
    pressedColor: pressedColor,
    pressedFill: pressedFill,
    outlineColor: darkForeground
        ? const Color(0xD9FFFFFF)
        : const Color(0xB3000000),
    centerHaloColor: darkForeground
        ? const Color(0xE6FFFFFF)
        : const Color(0xCC000000),
    centerDotColor: darkForeground ? fg : const Color(0xFFFFFFFF),
    opacity: resolvedOpacity,
    outlineScale: outline.scale,
    clickFeedback: clickAnimation,
  );
}

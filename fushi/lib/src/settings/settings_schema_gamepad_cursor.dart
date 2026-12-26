import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/settings/gamepad_cursor_appearance_widgets.dart';
import 'package:fushi/src/settings/settings_context.dart';
import 'package:fushi/src/settings/settings_destination.dart';
import 'package:fushi/src/shortcuts/gamepad_cursor_settings.dart';
import 'package:fushi/src/utils/fushi_icons.dart';

/// Builds the device-local settings rows under
/// `Settings → General → Keyboard & controller` for the 120 Hz gamepad virtual
/// cursor, analog scroll engine, and visual customization. Uses exclusively
/// `FushiIcons.*`.
List<SettingsItem> buildGamepadVirtualCursorItems() {
  bool isEnabled(SettingsContext c) => c.appModel.gamepadVirtualCursorEnabled;
  bool isShortcutMode(SettingsContext c) =>
      isEnabled(c) &&
      c.appModel.gamepadCursorActivationMode ==
          GamepadCursorActivationMode.shortcutToggle;

  return <SettingsItem>[
    SettingsSwitchItem(
      id: 'general.gamepad_virtual_cursor_enabled',
      title: t.settings_gamepad_cursor_enabled,
      subtitle: t.settings_gamepad_cursor_enabled_hint,
      icon: FushiIcons.mouse,
      value: isEnabled,
      onChanged: (SettingsContext c, bool value) async {
        await c.appModel.setGamepadVirtualCursorEnabled(value);
        c.refresh();
      },
      defaultValue: GamepadCursorDefaults.enabled,
    ),
    SettingsSegmentedItem<GamepadCursorActivationMode>(
      id: 'general.gamepad_cursor_activation_mode',
      title: t.settings_gamepad_cursor_activation_mode,
      subtitle: t.settings_gamepad_cursor_activation_mode_hint,
      icon: FushiIcons.key,
      visible: isEnabled,
      options: <SettingsSegmentOption<GamepadCursorActivationMode>>[
        SettingsSegmentOption<GamepadCursorActivationMode>(
          value: GamepadCursorActivationMode.autoWake,
          label: t.settings_gamepad_cursor_mode_auto_wake,
        ),
        SettingsSegmentOption<GamepadCursorActivationMode>(
          value: GamepadCursorActivationMode.shortcutToggle,
          label: t.settings_gamepad_cursor_mode_shortcut,
        ),
      ],
      selected: (SettingsContext c) => c.appModel.gamepadCursorActivationMode,
      onChanged: (SettingsContext c, GamepadCursorActivationMode value) async {
        await c.appModel.setGamepadCursorActivationMode(value);
        c.refresh();
      },
      defaultValue: GamepadCursorDefaults.activationMode,
    ),
    SettingsSwitchItem(
      id: 'general.gamepad_cursor_shortcut_auto_hide',
      title: t.settings_gamepad_cursor_shortcut_auto_hide,
      subtitle: t.settings_gamepad_cursor_shortcut_auto_hide_hint,
      icon: FushiIcons.timerOff,
      visible: isShortcutMode,
      value: (SettingsContext c) => c.appModel.gamepadCursorShortcutAutoHide,
      onChanged: (SettingsContext c, bool value) async {
        await c.appModel.setGamepadCursorShortcutAutoHide(value);
        c.refresh();
      },
      defaultValue: GamepadCursorDefaults.shortcutAutoHide,
    ),
    SettingsSegmentedItem<GamepadCursorStick>(
      id: 'general.gamepad_cursor_stick',
      title: t.settings_gamepad_cursor_stick,
      subtitle: t.settings_gamepad_cursor_stick_hint,
      icon: FushiIcons.swap,
      visible: isEnabled,
      options: <SettingsSegmentOption<GamepadCursorStick>>[
        SettingsSegmentOption<GamepadCursorStick>(
          value: GamepadCursorStick.right,
          label: t.settings_gamepad_cursor_stick_right,
        ),
        SettingsSegmentOption<GamepadCursorStick>(
          value: GamepadCursorStick.left,
          label: t.settings_gamepad_cursor_stick_left,
        ),
      ],
      selected: (SettingsContext c) => c.appModel.gamepadCursorStick,
      onChanged: (SettingsContext c, GamepadCursorStick value) async {
        await c.appModel.setGamepadCursorStick(value);
        c.refresh();
      },
      defaultValue: GamepadCursorDefaults.cursorStick,
    ),
    SettingsSliderItem(
      id: 'general.gamepad_cursor_speed',
      title: t.settings_gamepad_cursor_speed,
      subtitle: t.settings_gamepad_cursor_speed_hint,
      icon: FushiIcons.speed,
      visible: isEnabled,
      min: GamepadCursorDefaults.cursorSpeedMin,
      max: GamepadCursorDefaults.cursorSpeedMax,
      divisions: 34,
      titleReadout: true,
      value: (SettingsContext c) => c.appModel.gamepadCursorSpeed,
      label: (double v) => '${v.round()} px/s',
      onChanged: (SettingsContext c, double value) async {
        await c.appModel.setGamepadCursorSpeed(value);
        c.refresh();
      },
      defaultValue: GamepadCursorDefaults.cursorSpeed,
    ),
    SettingsSliderItem(
      id: 'general.gamepad_analog_scroll_speed',
      title: t.settings_gamepad_scroll_speed,
      subtitle: t.settings_gamepad_scroll_speed_hint,
      icon: FushiIcons.swapVert,
      visible: isEnabled,
      min: GamepadCursorDefaults.scrollSpeedMin,
      max: GamepadCursorDefaults.scrollSpeedMax,
      divisions: 44,
      titleReadout: true,
      value: (SettingsContext c) => c.appModel.gamepadAnalogScrollSpeed,
      label: (double v) => '${v.round()} px/s',
      onChanged: (SettingsContext c, double value) async {
        await c.appModel.setGamepadAnalogScrollSpeed(value);
        c.refresh();
      },
      defaultValue: GamepadCursorDefaults.scrollSpeed,
    ),
    SettingsSliderItem(
      id: 'general.gamepad_analog_deadzone',
      title: t.settings_gamepad_analog_deadzone,
      subtitle: t.settings_gamepad_analog_deadzone_hint,
      icon: FushiIcons.move,
      visible: isEnabled,
      min: GamepadCursorDefaults.deadzoneMin,
      max: GamepadCursorDefaults.deadzoneMax,
      divisions: 55,
      titleReadout: true,
      value: (SettingsContext c) => c.appModel.gamepadAnalogDeadzone,
      label: (double v) => '${(v * 100).round()}%',
      onChanged: (SettingsContext c, double value) async {
        await c.appModel.setGamepadAnalogDeadzone(value);
        c.refresh();
      },
      defaultValue: GamepadCursorDefaults.deadzone,
    ),
    SettingsSegmentedItem<GamepadCursorAutoHide>(
      id: 'general.gamepad_cursor_auto_hide',
      title: t.settings_gamepad_cursor_auto_hide,
      subtitle: t.settings_gamepad_cursor_auto_hide_hint,
      icon: FushiIcons.timer,
      visible: isEnabled,
      options: <SettingsSegmentOption<GamepadCursorAutoHide>>[
        SettingsSegmentOption<GamepadCursorAutoHide>(
          value: GamepadCursorAutoHide.twoSeconds,
          label: t.settings_gamepad_cursor_auto_hide_2s,
        ),
        SettingsSegmentOption<GamepadCursorAutoHide>(
          value: GamepadCursorAutoHide.threeSeconds,
          label: t.settings_gamepad_cursor_auto_hide_3s,
        ),
        SettingsSegmentOption<GamepadCursorAutoHide>(
          value: GamepadCursorAutoHide.fiveSeconds,
          label: t.settings_gamepad_cursor_auto_hide_5s,
        ),
        SettingsSegmentOption<GamepadCursorAutoHide>(
          value: GamepadCursorAutoHide.tenSeconds,
          label: t.settings_gamepad_cursor_auto_hide_10s,
        ),
        SettingsSegmentOption<GamepadCursorAutoHide>(
          value: GamepadCursorAutoHide.never,
          label: t.settings_gamepad_cursor_auto_hide_never,
        ),
      ],
      selected: (SettingsContext c) => c.appModel.gamepadCursorAutoHide,
      onChanged: (SettingsContext c, GamepadCursorAutoHide value) async {
        await c.appModel.setGamepadCursorAutoHide(value);
        c.refresh();
      },
      defaultValue: GamepadCursorDefaults.autoHide,
    ),
    SettingsSwitchItem(
      id: 'general.gamepad_cursor_hover_lookup',
      title: t.settings_gamepad_cursor_hover_lookup,
      subtitle: t.settings_gamepad_cursor_hover_lookup_hint,
      icon: FushiIcons.lookup,
      visible: isEnabled,
      value: (SettingsContext c) => c.appModel.gamepadCursorHoverLookup,
      onChanged: (SettingsContext c, bool value) async {
        await c.appModel.setGamepadCursorHoverLookup(value);
        c.refresh();
      },
      defaultValue: GamepadCursorDefaults.hoverLookup,
    ),
    SettingsCustomItem(
      id: 'general.gamepad_cursor_preview',
      icon: FushiIcons.visibility,
      searchTitle: t.settings_gamepad_cursor_preview,
      visible: isEnabled,
      builder: (SettingsContext c) => GamepadCursorLivePreviewCard(
        config: c.appModel.buildGamepadCursorConfig(),
        title: t.settings_gamepad_cursor_preview,
        lightLabel: t.settings_gamepad_cursor_preview_light,
        darkLabel: t.settings_gamepad_cursor_preview_dark,
        testClickLabel: t.settings_gamepad_cursor_test_click,
      ),
    ),
    SettingsSegmentedItem<GamepadCursorStyleKind>(
      id: 'general.gamepad_cursor_style',
      title: t.settings_gamepad_cursor_style,
      subtitle: t.settings_gamepad_cursor_style_hint,
      icon: FushiIcons.formatShapes,
      visible: isEnabled,
      options: <SettingsSegmentOption<GamepadCursorStyleKind>>[
        SettingsSegmentOption<GamepadCursorStyleKind>(
          value: GamepadCursorStyleKind.ring,
          label: t.settings_gamepad_cursor_style_ring,
        ),
        SettingsSegmentOption<GamepadCursorStyleKind>(
          value: GamepadCursorStyleKind.dot,
          label: t.settings_gamepad_cursor_style_dot,
        ),
        SettingsSegmentOption<GamepadCursorStyleKind>(
          value: GamepadCursorStyleKind.pointer,
          label: t.settings_gamepad_cursor_style_pointer,
        ),
        SettingsSegmentOption<GamepadCursorStyleKind>(
          value: GamepadCursorStyleKind.crosshair,
          label: t.settings_gamepad_cursor_style_crosshair,
        ),
      ],
      selected: (SettingsContext c) => c.appModel.gamepadCursorStyle,
      onChanged: (SettingsContext c, GamepadCursorStyleKind value) async {
        await c.appModel.setGamepadCursorStyle(value);
        c.refresh();
      },
      defaultValue: GamepadCursorDefaults.style,
    ),
    SettingsSliderItem(
      id: 'general.gamepad_cursor_size',
      title: t.settings_gamepad_cursor_size,
      subtitle: t.settings_gamepad_cursor_size_hint,
      icon: FushiIcons.zoomIn,
      visible: isEnabled,
      min: GamepadCursorDefaults.sizeScaleMin,
      max: GamepadCursorDefaults.sizeScaleMax,
      divisions: 28,
      titleReadout: true,
      value: (SettingsContext c) => c.appModel.gamepadCursorSize,
      label: (double v) => '${(v * 100).round()}%',
      onChanged: (SettingsContext c, double value) async {
        await c.appModel.setGamepadCursorSize(value);
        c.refresh();
      },
      defaultValue: GamepadCursorDefaults.sizeScale,
    ),
    SettingsCustomItem(
      id: 'general.gamepad_cursor_color',
      icon: FushiIcons.outlineColor,
      searchTitle: t.settings_gamepad_cursor_color,
      visible: isEnabled,
      reset: SettingsCustomReset(
        isModified: (SettingsContext c) =>
            c.appModel.gamepadCursorColor !=
            GamepadCursorColorSelection.defaultSelection,
        reset: (SettingsContext c) async {
          await c.appModel.setGamepadCursorColor(
            GamepadCursorColorSelection.defaultSelection,
          );
          c.refresh();
        },
        currentLabel: (SettingsContext c) =>
            gamepadCursorColorSelectionLabel(c.appModel.gamepadCursorColor),
        defaultLabel: (SettingsContext c) => gamepadCursorColorSelectionLabel(
          GamepadCursorColorSelection.defaultSelection,
        ),
      ),
      cliValue: SettingsCliValue(
        help:
            'white | theme | cyan | yellow | green | coral | purple | obsidian | #RRGGBB',
        read: (SettingsContext c) => c.appModel.gamepadCursorColor.wireValue,
        write: (SettingsContext c, String raw) async {
          await c.appModel.setGamepadCursorColor(
            GamepadCursorColorSelection.resolve(raw),
          );
          c.refresh();
        },
      ),
      builder: (SettingsContext c) => GamepadCursorColorRow(
        title: t.settings_gamepad_cursor_color,
        subtitle: t.settings_gamepad_cursor_color_hint,
        selected: c.appModel.gamepadCursorColor,
        previewConfig: c.appModel.buildGamepadCursorConfig(),
        onSelected: (GamepadCursorColorSelection selection) {
          c.appModel.setGamepadCursorColor(selection).then((_) => c.refresh());
        },
      ),
    ),
    SettingsSliderItem(
      id: 'general.gamepad_cursor_opacity',
      title: t.settings_gamepad_cursor_opacity,
      subtitle: t.settings_gamepad_cursor_opacity_hint,
      icon: FushiIcons.opacity,
      visible: isEnabled,
      min: GamepadCursorDefaults.opacityMin,
      max: GamepadCursorDefaults.opacityMax,
      divisions: 13,
      titleReadout: true,
      value: (SettingsContext c) => c.appModel.gamepadCursorOpacity,
      label: (double v) => '${(v * 100).round()}%',
      onChanged: (SettingsContext c, double value) async {
        await c.appModel.setGamepadCursorOpacity(value);
        c.refresh();
      },
      defaultValue: GamepadCursorDefaults.opacity,
    ),
    SettingsSegmentedItem<GamepadCursorOutline>(
      id: 'general.gamepad_cursor_outline',
      title: t.settings_gamepad_cursor_outline,
      subtitle: t.settings_gamepad_cursor_outline_hint,
      icon: FushiIcons.outline,
      visible: isEnabled,
      options: <SettingsSegmentOption<GamepadCursorOutline>>[
        SettingsSegmentOption<GamepadCursorOutline>(
          value: GamepadCursorOutline.thin,
          label: t.settings_gamepad_cursor_outline_thin,
        ),
        SettingsSegmentOption<GamepadCursorOutline>(
          value: GamepadCursorOutline.normal,
          label: t.settings_gamepad_cursor_outline_normal,
        ),
        SettingsSegmentOption<GamepadCursorOutline>(
          value: GamepadCursorOutline.bold,
          label: t.settings_gamepad_cursor_outline_bold,
        ),
      ],
      selected: (SettingsContext c) => c.appModel.gamepadCursorOutline,
      onChanged: (SettingsContext c, GamepadCursorOutline value) async {
        await c.appModel.setGamepadCursorOutline(value);
        c.refresh();
      },
      defaultValue: GamepadCursorDefaults.outline,
    ),
    SettingsSwitchItem(
      id: 'general.gamepad_cursor_click_animation',
      title: t.settings_gamepad_cursor_click_animation,
      subtitle: t.settings_gamepad_cursor_click_animation_hint,
      icon: FushiIcons.touch,
      visible: isEnabled,
      value: (SettingsContext c) => c.appModel.gamepadCursorClickAnimation,
      onChanged: (SettingsContext c, bool value) async {
        await c.appModel.setGamepadCursorClickAnimation(value);
        c.refresh();
      },
      defaultValue: GamepadCursorDefaults.clickAnimation,
    ),
  ];
}

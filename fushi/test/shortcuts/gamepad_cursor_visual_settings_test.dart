import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/settings/gamepad_cursor_appearance_widgets.dart';
import 'package:fushi/src/shortcuts/gamepad_cursor_controller.dart';
import 'package:fushi/src/shortcuts/gamepad_cursor_settings.dart';

void main() {
  setUp(() {
    LocaleSettings.setLocale(AppLocale.en);
  });

  test('defaults match checkpoint 114f39b3de visuals exactly', () {
    final ResolvedGamepadCursorVisuals defaults = resolveGamepadCursorVisuals(
      style: GamepadCursorDefaults.style,
      sizeScale: GamepadCursorDefaults.sizeScale,
      colorPreset: GamepadCursorDefaults.color,
      opacity: GamepadCursorDefaults.opacity,
      outline: GamepadCursorDefaults.outline,
      clickAnimation: GamepadCursorDefaults.clickAnimation,
    );
    expect(defaults.style, GamepadCursorStyleKind.ring);
    expect(defaults.boxSizeDp, 48.0);
    expect(defaults.sizeScale, 1.0);
    expect(defaults.color, const Color(0xF5FFFFFF));
    expect(defaults.pressedColor, const Color(0xFFE0F2FE));
    expect(defaults.pressedFill, const Color(0x4438BDF8));
    expect(defaults.outlineColor, const Color(0x99000000));
    expect(defaults.centerHaloColor, const Color(0xB3000000));
    expect(defaults.centerDotColor, const Color(0xFFFFFFFF));
    expect(defaults.opacity, 1.0);
    expect(defaults.outlineScale, 1.0);
    expect(defaults.clickFeedback, isTrue);
  });

  test(
    'pointer style scales cleanly up to 128dp at 200% and clamps bounds',
    () {
      final ResolvedGamepadCursorVisuals pointerMax =
          resolveGamepadCursorVisuals(
            style: GamepadCursorStyleKind.pointer,
            sizeScale: 2.0,
            colorPreset: GamepadCursorColorPreset.cyan,
            opacity: 0.95,
            outline: GamepadCursorOutline.bold,
            clickAnimation: true,
          );
      expect(pointerMax.boxSizeDp, 128.0);
      expect(pointerMax.sizeScale, 2.0);
      expect(pointerMax.outlineScale, GamepadCursorOutline.bold.scale);

      expect(clampGamepadCursorSizeScale(0.1), 0.60);
      expect(clampGamepadCursorSizeScale(5.0), 2.00);
      expect(clampGamepadCursorSizeScale(double.nan), 1.0);
      expect(clampGamepadCursorOpacity(0.1), 0.35);
      expect(clampGamepadCursorOpacity(1.5), 1.00);
      expect(clampGamepadCursorOpacity(double.infinity), 1.0);
    },
  );

  test('auto-contrast switches outline luminance for dark vs light colors', () {
    final ResolvedGamepadCursorVisuals obsidian = resolveGamepadCursorVisuals(
      style: GamepadCursorStyleKind.ring,
      sizeScale: 1.0,
      colorPreset: GamepadCursorColorPreset.obsidian,
      opacity: 1.0,
      outline: GamepadCursorOutline.normal,
      clickAnimation: true,
    );
    expect(obsidian.outlineColor.computeLuminance(), greaterThan(0.8));

    final ResolvedGamepadCursorVisuals yellow = resolveGamepadCursorVisuals(
      style: GamepadCursorStyleKind.ring,
      sizeScale: 1.0,
      colorPreset: GamepadCursorColorPreset.yellow,
      opacity: 1.0,
      outline: GamepadCursorOutline.normal,
      clickAnimation: true,
    );
    expect(yellow.outlineColor.computeLuminance(), lessThan(0.2));

    final ResolvedGamepadCursorVisuals darkTheme = resolveGamepadCursorVisuals(
      style: GamepadCursorStyleKind.crosshair,
      sizeScale: 1.0,
      colorPreset: GamepadCursorColorPreset.theme,
      opacity: 1.0,
      outline: GamepadCursorOutline.normal,
      clickAnimation: true,
      themePrimary: const Color(0xFF0B1120),
    );
    expect(darkTheme.outlineColor.computeLuminance(), greaterThan(0.8));
  });

  test(
    'GamepadCursorColorSelection resolves presets, hex, and rejects invalid',
    () {
      expect(
        GamepadCursorColorSelection.resolve('cyan'),
        const GamepadCursorColorSelection.preset(GamepadCursorColorPreset.cyan),
      );
      expect(
        GamepadCursorColorSelection.resolve('THEME'),
        const GamepadCursorColorSelection.preset(
          GamepadCursorColorPreset.theme,
        ),
      );
      final GamepadCursorColorSelection custom =
          GamepadCursorColorSelection.resolve('  #ff6b00  ');
      expect(custom.isCustom, isTrue);
      expect(custom.preset, isNull);
      expect(custom.customColor, const Color(0xFFFF6B00));
      expect(custom.wireValue, '#FF6B00');

      expect(
        GamepadCursorColorSelection.resolve('#12'),
        GamepadCursorColorSelection.defaultSelection,
      );
      expect(
        GamepadCursorColorSelection.resolve('not-a-color'),
        GamepadCursorColorSelection.defaultSelection,
      );
      expect(
        GamepadCursorColorSelection.resolve(null),
        GamepadCursorColorSelection.defaultSelection,
      );
    },
  );

  test(
    'auto-contrast handles extreme dark, mid, and near-white custom colors',
    () {
      final ResolvedGamepadCursorVisuals veryDark = resolveGamepadCursorVisuals(
        style: GamepadCursorStyleKind.ring,
        sizeScale: 1.0,
        colorPreset: GamepadCursorColorPreset.white,
        customColor: const Color(0xFF0A0A0A),
        opacity: 1.0,
        outline: GamepadCursorOutline.normal,
        clickAnimation: true,
      );
      expect(veryDark.color, const Color(0xFF0A0A0A));
      expect(veryDark.outlineColor.computeLuminance(), greaterThan(0.8));

      final ResolvedGamepadCursorVisuals orange = resolveGamepadCursorVisuals(
        style: GamepadCursorStyleKind.dot,
        sizeScale: 1.0,
        colorPreset: GamepadCursorColorPreset.white,
        customColor: const Color(0xFFFF6B00),
        opacity: 1.0,
        outline: GamepadCursorOutline.normal,
        clickAnimation: true,
      );
      expect(orange.color, const Color(0xFFFF6B00));
      expect(orange.outlineColor.computeLuminance(), greaterThan(0.0));

      final ResolvedGamepadCursorVisuals nearWhite =
          resolveGamepadCursorVisuals(
            style: GamepadCursorStyleKind.ring,
            sizeScale: 1.0,
            colorPreset: GamepadCursorColorPreset.white,
            customColor: const Color(0xFFFAFAFA),
            opacity: 1.0,
            outline: GamepadCursorOutline.normal,
            clickAnimation: true,
          );
      expect(nearWhite.color, const Color(0xFFFAFAFA));
      expect(nearWhite.pressedColor, isNot(equals(const Color(0xFFFFFFFF))));
      expect(nearWhite.pressedFill, const Color(0x4438BDF8));
    },
  );

  testWidgets('live preview and color swatch row render and handle selection', (
    WidgetTester tester,
  ) async {
    GamepadCursorColorSelection? picked;
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: <Widget>[
                  const GamepadCursorLivePreviewCard(
                    config: GamepadCursorConfig(
                      style: GamepadCursorStyleKind.pointer,
                      sizeScale: 1.5,
                    ),
                    title: 'Cursor preview',
                    lightLabel: 'Light',
                    darkLabel: 'OLED',
                    testClickLabel: 'Test click',
                  ),
                  GamepadCursorColorRow(
                    title: 'Cursor color',
                    subtitle: 'Outline adjusts automatically.',
                    selected: GamepadCursorColorSelection.defaultSelection,
                    onSelected: (GamepadCursorColorSelection p) => picked = p,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Test click'), findsOneWidget);
    await tester.tap(find.text('Test click'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 350));

    await tester.tap(
      find.byKey(const ValueKey<String>('gamepad-cursor-color-cyan')),
    );
    expect(
      picked,
      const GamepadCursorColorSelection.preset(GamepadCursorColorPreset.cyan),
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('gamepad-cursor-color-custom')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '#FF4081');
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('fushi-color-picker-done')),
    );
    await tester.pumpAndSettle();
    expect(picked, GamepadCursorColorSelection.custom(const Color(0xFFFF4081)));
  });
}

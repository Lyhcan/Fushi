import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_advanced_sheet.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gestures.dart';
import 'package:fushi/src/utils/components/fushi_color_preset_picker.dart';

Future<void> _pumpAndOpenColorDialog(
  WidgetTester tester, {
  required Size logicalSize,
  Color initialColor = const Color(0xFFFF0000),
  String dialogTitle = 'Cursor color',
  FushiColorPreviewBuilder? previewBuilder,
  FakeViewPadding viewInsets = FakeViewPadding.zero,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = logicalSize;
  tester.view.viewInsets = viewInsets;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    TranslationProvider(
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (BuildContext context) => Center(
              child: FushiColorPresetPicker(
                presets: const <FushiColorPresetOption>[
                  FushiColorPresetOption(
                    id: 'seed',
                    label: 'Seed',
                    color: Color(0xFFFF0000),
                  ),
                ],
                selectedPresetId: 'seed',
                activeColor: initialColor,
                customButtonKey: const ValueKey<String>('open-custom-dialog'),
                dialogTitle: dialogTitle,
                dialogPreviewBuilder: previewBuilder,
                onPresetSelected: (_) {},
                onCustomColorSelected: (_) {},
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const ValueKey<String>('open-custom-dialog')));
  await tester.pumpAndSettle();
}

void _expectInsideScreen(WidgetTester tester, Finder finder, Size screen) {
  final Rect rect = tester.getRect(finder);
  expect(
    rect.left >= -0.5 &&
        rect.top >= -0.5 &&
        rect.right <= screen.width + 0.5 &&
        rect.bottom <= screen.height + 0.5,
    isTrue,
    reason: '$finder out of screen bounds: rect=$rect screen=$screen',
  );
}

void _expectInsideDialog(WidgetTester tester, Finder finder, Rect dialogRect) {
  final Rect rect = tester.getRect(finder);
  expect(
    rect.left >= dialogRect.left - 0.5 &&
        rect.top >= dialogRect.top - 0.5 &&
        rect.right <= dialogRect.right + 0.5 &&
        rect.bottom <= dialogRect.bottom + 0.5,
    isTrue,
    reason: '$finder out of dialog bounds: rect=$rect dialog=$dialogRect',
  );
}

String _currentHexText(WidgetTester tester) {
  final TextField field = tester.widget<TextField>(find.byType(TextField));
  return field.controller!.text;
}

void main() {
  setUp(() {
    LocaleSettings.setLocale(AppLocale.en);
  });

  group('Fushi Hex RGB helpers', () {
    test('formats opaque uppercase #RRGGBB ignoring alpha', () {
      expect(formatFushiHexRgb(const Color(0x80FF6B00)), '#FF6B00');
      expect(formatFushiHexRgb(const Color(0xFF000000)), '#000000');
      expect(formatFushiHexRgb(const Color(0xFFFFFFFF)), '#FFFFFF');
    });

    test('parses valid 6-digit hex with or without # and trims whitespace', () {
      expect(tryParseFushiHexRgb('#ff6b00'), const Color(0xFFFF6B00));
      expect(tryParseFushiHexRgb('  00D4FF  '), const Color(0xFF00D4FF));
      expect(tryParseFushiHexRgb('#123456'), const Color(0xFF123456));
    });

    test(
      'rejects invalid, empty, partial, 3-digit, or 8-digit hex strings',
      () {
        expect(tryParseFushiHexRgb(null), isNull);
        expect(tryParseFushiHexRgb(''), isNull);
        expect(tryParseFushiHexRgb('   '), isNull);
        expect(tryParseFushiHexRgb('#GGG'), isNull);
        expect(tryParseFushiHexRgb('#123'), isNull);
        expect(tryParseFushiHexRgb('#12345'), isNull);
        expect(tryParseFushiHexRgb('#FF123456'), isNull);
        expect(tryParseFushiHexRgb('amber'), isNull);
      },
    );

    test('picks dark or light foreground based on luminance', () {
      expect(
        fushiContrastForeground(const Color(0xFFFFFFFF)),
        const Color(0xFF121212),
      );
      expect(
        fushiContrastForeground(const Color(0xFF000000)),
        const Color(0xFFFFFFFF),
      );
    });
  });

  testWidgets('preset selection, custom dialog cancel/done, and OLED theme', (
    WidgetTester tester,
  ) async {
    String? selectedPreset = 'amber';
    Color? pickedCustom;

    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: ThemeData.dark().copyWith(
            scaffoldBackgroundColor: const Color(0xFF000000),
            colorScheme: const ColorScheme.dark(
              surface: Color(0xFF000000),
              primary: Color(0xFF38BDF8),
            ),
          ),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (BuildContext context, StateSetter setState) => Center(
                child: FushiColorPresetPicker(
                  presets: const <FushiColorPresetOption>[
                    FushiColorPresetOption(
                      key: ValueKey<String>('preset-amber'),
                      id: 'amber',
                      label: 'Amber',
                      color: Color(0xFFFFB300),
                    ),
                    FushiColorPresetOption(
                      key: ValueKey<String>('preset-cyan'),
                      id: 'cyan',
                      label: 'Cyan',
                      color: Color(0xFF00D4FF),
                    ),
                  ],
                  selectedPresetId: selectedPreset,
                  activeColor:
                      pickedCustom ??
                      (selectedPreset == 'cyan'
                          ? const Color(0xFF00D4FF)
                          : const Color(0xFFFFB300)),
                  customButtonKey: const ValueKey<String>('preset-custom'),
                  dialogTitle: 'Highlight color',
                  onPresetSelected: (String id) => setState(() {
                    selectedPreset = id;
                    pickedCustom = null;
                  }),
                  onCustomColorSelected: (Color color) => setState(() {
                    selectedPreset = null;
                    pickedCustom = color;
                  }),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // One-tap preset selection.
    await tester.tap(find.byKey(const ValueKey<String>('preset-cyan')));
    await tester.pumpAndSettle();
    expect(selectedPreset, 'cyan');
    expect(pickedCustom, isNull);

    // Open custom dialog and cancel -> state unchanged.
    await tester.tap(find.byKey(const ValueKey<String>('preset-custom')));
    await tester.pumpAndSettle();
    expect(find.text('Highlight color'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '#FF6B00');
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('fushi-color-picker-cancel')),
    );
    await tester.pumpAndSettle();
    expect(selectedPreset, 'cyan');
    expect(pickedCustom, isNull);

    // Open custom dialog, enter invalid hex then valid hex, confirm Done.
    await tester.tap(find.byKey(const ValueKey<String>('preset-custom')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '#12');
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '#FF6B00');
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('fushi-color-picker-done')),
    );
    await tester.pumpAndSettle();
    expect(selectedPreset, isNull);
    expect(pickedCustom, const Color(0xFFFF6B00));
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact landscape dialog renders without overflow', (
    WidgetTester tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 360);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => Center(
                child: FushiColorPresetPicker(
                  presets: const <FushiColorPresetOption>[
                    FushiColorPresetOption(
                      id: 'white',
                      label: 'White',
                      color: Color(0xFFFFFFFF),
                    ),
                  ],
                  selectedPresetId: 'white',
                  activeColor: const Color(0xFFFFFFFF),
                  customButtonKey: const ValueKey<String>('compact-custom'),
                  dialogTitle: 'Cursor color',
                  onPresetSelected: (_) {},
                  onCustomColorSelected: (_) {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('compact-custom')));
    await tester.pumpAndSettle();
    expect(find.text('Cursor color'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  final List<({String name, FushiColorPreviewBuilder? builder, Finder preview})>
  landscapeContexts =
      <({String name, FushiColorPreviewBuilder? builder, Finder preview})>[
        (
          name: 'Swipe-to-Lookup',
          builder: (BuildContext _, Color draft) =>
              VideoSwipeLookupHighlightPreview(
                style: VideoSwipeLookupHighlightStyle.underline,
                color: draft,
              ),
          preview: find.byKey(
            const ValueKey<String>('touch-swipe-highlight-preview'),
          ),
        ),
        (
          name: 'Virtual Cursor',
          builder: (BuildContext _, Color draft) => ClipRRect(
            key: const ValueKey<String>('cursor-split-preview'),
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              height: 80,
              child: Row(
                children: <Widget>[
                  Expanded(child: ColoredBox(color: const Color(0xFFFAF8F3))),
                  Expanded(
                    child: ColoredBox(
                      color: const Color(0xFF0A0A0D),
                      child: Center(
                        child: Container(width: 18, height: 18, color: draft),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          preview: find.byKey(const ValueKey<String>('cursor-split-preview')),
        ),
        (
          name: 'Library Tags',
          builder: (BuildContext _, Color draft) => Center(
            key: const ValueKey<String>('tag-chip-preview'),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: draft.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: draft),
              ),
              child: const Text('Favorites'),
            ),
          ),
          preview: find.byKey(const ValueKey<String>('tag-chip-preview')),
        ),
        (
          name: 'Manga Color Filter (default)',
          builder: null,
          preview: find.byKey(
            const ValueKey<String>('fushi-color-picker-default-preview'),
          ),
        ),
      ];

  for (final Size size in const <Size>[Size(844, 390), Size(915, 412)]) {
    for (final ctx in landscapeContexts) {
      testWidgets(
        'landscape ${size.width.toInt()}x${size.height.toInt()} 2-column '
        'fits without scroll for ${ctx.name}',
        (WidgetTester tester) async {
          await _pumpAndOpenColorDialog(
            tester,
            logicalSize: size,
            dialogTitle: 'Color (${ctx.name})',
            previewBuilder: ctx.builder,
          );
          expect(tester.takeException(), isNull);

          final Finder scrollables = find.descendant(
            of: find.byType(Dialog),
            matching: find.byType(Scrollable),
          );
          if (scrollables.evaluate().isNotEmpty) {
            final ScrollableState scrollable = tester.state<ScrollableState>(
              scrollables.first,
            );
            expect(
              scrollable.position.maxScrollExtent,
              0,
              reason:
                  'Landscape dialog should fit without scrolling for ${ctx.name}',
            );
          }

          final Rect dialogRect = tester.getRect(find.byType(Dialog));
          final Finder hsv = find.byKey(
            const ValueKey<String>('fushi-color-picker-hsv-area'),
          );
          final Finder hue = find.byKey(
            const ValueKey<String>('fushi-color-picker-hue-slider'),
          );
          final Finder swatch = find.byKey(
            const ValueKey<String>('fushi-color-picker-swatch'),
          );
          final Finder hexField = find.byKey(
            const ValueKey<String>('fushi-color-picker-hex-input'),
          );

          for (final Finder f in <Finder>[
            hsv,
            hue,
            ctx.preview,
            swatch,
            hexField,
          ]) {
            _expectInsideDialog(tester, f, dialogRect);
            _expectInsideScreen(tester, f, size);
          }

          final Rect hsvRect = tester.getRect(hsv);
          final Rect hueRect = tester.getRect(hue);
          final Rect previewRect = tester.getRect(ctx.preview);
          final Rect swatchRect = tester.getRect(swatch);
          final Rect hexRect = tester.getRect(hexField);

          expect(hueRect.top, greaterThanOrEqualTo(hsvRect.bottom));
          expect(previewRect.left, greaterThanOrEqualTo(hsvRect.right));
          expect(swatchRect.left, greaterThanOrEqualTo(hsvRect.right));
          expect(hexRect.left, greaterThan(swatchRect.right));
          expect(
            (swatchRect.center.dy - hexRect.center.dy).abs(),
            lessThanOrEqualTo(6),
            reason: 'Swatch dot should align vertically with Hex field',
          );
        },
      );
    }
  }

  for (final ({
        String label,
        Size size,
        FakeViewPadding viewInsets,
        bool expectScrollable,
      })
      caseCfg
      in const <
        ({
          String label,
          Size size,
          FakeViewPadding viewInsets,
          bool expectScrollable,
        })
      >[
        (
          label: 'landscape 844x390',
          size: Size(844, 390),
          viewInsets: FakeViewPadding.zero,
          expectScrollable: false,
        ),
        (
          label: 'portrait 390x844',
          size: Size(390, 844),
          viewInsets: FakeViewPadding.zero,
          expectScrollable: false,
        ),
        (
          label: 'portrait 390x844 with keyboard',
          size: Size(390, 844),
          viewInsets: FakeViewPadding(bottom: 260),
          expectScrollable: true,
        ),
      ]) {
    testWidgets('continuous drag updates Hue slider and HSV area smoothly in '
        '${caseCfg.label}', (WidgetTester tester) async {
      await _pumpAndOpenColorDialog(
        tester,
        logicalSize: caseCfg.size,
        initialColor: const Color(0xFFFF0000),
        viewInsets: caseCfg.viewInsets,
      );
      expect(tester.takeException(), isNull);

      if (caseCfg.expectScrollable) {
        final ScrollableState scrollable = tester.state<ScrollableState>(
          find
              .descendant(
                of: find.byType(Dialog),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(scrollable.position.maxScrollExtent, greaterThan(0));
      }

      // 1. Continuous horizontal drag along the Hue slider.
      final Finder hueFinder = find.byType(ColorPickerSlider);
      await tester.ensureVisible(hueFinder);
      await tester.pumpAndSettle();
      final Rect hueRect = tester.getRect(hueFinder);
      final double y = hueRect.center.dy;
      final List<double> stops = <double>[0.15, 0.35, 0.55, 0.75, 0.90];
      final TestGesture hueGesture = await tester.startGesture(
        Offset(hueRect.left + hueRect.width * stops.first, y),
      );
      await tester.pump();
      final Set<String> hueHexSamples = <String>{_currentHexText(tester)};
      for (final double s in stops.skip(1)) {
        await hueGesture.moveTo(Offset(hueRect.left + hueRect.width * s, y));
        await tester.pump();
        hueHexSamples.add(_currentHexText(tester));
      }
      await hueGesture.up();
      await tester.pump();

      expect(
        hueHexSamples.length,
        greaterThanOrEqualTo(3),
        reason:
            'Continuous Hue drag must update color through multiple '
            'intermediate stops, got $hueHexSamples',
      );

      // 2. Continuous diagonal drag across the HSV square.
      final Finder hsvFinder = find.byType(ColorPickerArea);
      await tester.ensureVisible(hsvFinder);
      await tester.pumpAndSettle();
      final Rect hsvRect = tester.getRect(hsvFinder);
      final List<Offset> hsvPoints = <Offset>[
        Offset(
          hsvRect.left + hsvRect.width * 0.85,
          hsvRect.top + hsvRect.height * 0.15,
        ),
        Offset(
          hsvRect.left + hsvRect.width * 0.55,
          hsvRect.top + hsvRect.height * 0.40,
        ),
        Offset(
          hsvRect.left + hsvRect.width * 0.25,
          hsvRect.top + hsvRect.height * 0.65,
        ),
        Offset(
          hsvRect.left + hsvRect.width * 0.10,
          hsvRect.top + hsvRect.height * 0.85,
        ),
      ];
      final TestGesture hsvGesture = await tester.startGesture(hsvPoints.first);
      await tester.pump();
      final Set<String> hsvHexSamples = <String>{_currentHexText(tester)};
      for (final Offset p in hsvPoints.skip(1)) {
        await hsvGesture.moveTo(p);
        await tester.pump();
        hsvHexSamples.add(_currentHexText(tester));
      }
      await hsvGesture.up();
      await tester.pump();

      expect(
        hsvHexSamples.length,
        greaterThanOrEqualTo(3),
        reason:
            'Continuous HSV drag must update color through multiple '
            'intermediate stops, got $hsvHexSamples',
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'portrait 390x844 aligns swatch with Hex field without overflow',
    (WidgetTester tester) async {
      await _pumpAndOpenColorDialog(
        tester,
        logicalSize: const Size(390, 844),
        initialColor: const Color(0xFF38BDF8),
      );
      expect(tester.takeException(), isNull);

      final Rect swatchRect = tester.getRect(
        find.byKey(const ValueKey<String>('fushi-color-picker-swatch')),
      );
      final Rect hexRect = tester.getRect(
        find.byKey(const ValueKey<String>('fushi-color-picker-hex-input')),
      );
      expect(hexRect.left, greaterThan(swatchRect.right));
      expect(
        (swatchRect.center.dy - hexRect.center.dy).abs(),
        lessThanOrEqualTo(6),
      );
    },
  );

  testWidgets('landscape 844x390 with keyboard open avoids overflow', (
    WidgetTester tester,
  ) async {
    await _pumpAndOpenColorDialog(
      tester,
      logicalSize: const Size(844, 390),
      viewInsets: const FakeViewPadding(bottom: 180),
    );
    expect(tester.takeException(), isNull);
  });

  for (final VideoSwipeLookupHighlightStyle style
      in VideoSwipeLookupHighlightStyle.values) {
    testWidgets(
      "Don't stop learning preview has no descender clipping (${style.name})",
      (WidgetTester tester) async {
        await _pumpAndOpenColorDialog(
          tester,
          logicalSize: const Size(844, 390),
          initialColor: const Color(0xFFFFB300),
          dialogTitle: 'Highlight color',
          previewBuilder: (BuildContext _, Color draft) =>
              VideoSwipeLookupHighlightPreview(style: style, color: draft),
        );
        expect(tester.takeException(), isNull);

        final Rect boxRect = tester.getRect(
          find.byKey(const ValueKey<String>('touch-swipe-highlight-preview')),
        );
        for (final String span in const <String>[
          "Don't ",
          'stop',
          ' learning',
        ]) {
          final Finder textFinder = find.text(span);
          expect(textFinder, findsOneWidget);
          final Rect textRect = tester.getRect(textFinder);
          expect(
            textRect.top - boxRect.top,
            greaterThanOrEqualTo(8),
            reason:
                '$span too close to top in ${style.name}: $textRect vs $boxRect',
          );
          expect(
            boxRect.bottom - textRect.bottom,
            greaterThanOrEqualTo(8),
            reason:
                '$span too close to bottom (descender clip risk) in '
                '${style.name}: $textRect vs $boxRect',
          );
        }
      },
    );
  }
}

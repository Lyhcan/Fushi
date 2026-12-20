import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/stremio/stremio_media_detail_page.dart';
import 'package:fushi/src/media/video/stremio/stremio_video_client.dart';
import 'package:fushi_stremio/fushi_stremio.dart';
import 'package:material_ui/material_ui.dart';

LibraryEntry _entry({
  required int positionMs,
  required int durationMs,
  String videoId = 'tt123:1:4',
}) => LibraryEntry.fromJson(<String, dynamic>{
  'id': 'tt123',
  'name': 'Test Series',
  'type': 'series',
  'video': videoId,
  'position': positionMs,
  'duration': durationMs,
  'updated': 1700000000000,
  'favorite': false,
  'continue': true,
  'watched': false,
});

void main() {
  group('stremioProgressFraction', () {
    test('returns null when entry is absent or duration is unknown', () {
      expect(stremioProgressFraction(null), isNull);
      expect(
        stremioProgressFraction(_entry(positionMs: 45000, durationMs: 0)),
        isNull,
      );
      expect(
        stremioProgressFraction(_entry(positionMs: 45000, durationMs: -1)),
        isNull,
      );
    });

    test('returns null for zero, 1 ms sentinel, and threshold position', () {
      expect(
        stremioProgressFraction(_entry(positionMs: 0, durationMs: 100000)),
        isNull,
      );
      expect(
        stremioProgressFraction(_entry(positionMs: 1, durationMs: 100000)),
        isNull,
      );
      expect(
        stremioProgressFraction(
          _entry(positionMs: kStremioResumeMinPositionMs, durationMs: 100000),
        ),
        isNull,
      );
    });

    test(
      'returns fraction just above sentinel and partial progress values',
      () {
        expect(
          stremioProgressFraction(
            _entry(
              positionMs: kStremioResumeMinPositionMs + 1,
              durationMs: 100000,
            ),
          ),
          closeTo(0.01001, 1e-6),
        );
        expect(
          stremioProgressFraction(_entry(positionMs: 5000, durationMs: 100000)),
          closeTo(0.05, 1e-6),
        );
        expect(
          stremioProgressFraction(
            _entry(positionMs: 45000, durationMs: 100000),
          ),
          closeTo(0.45, 1e-6),
        );
        expect(
          stremioProgressFraction(
            _entry(positionMs: 89000, durationMs: 100000),
          ),
          closeTo(0.89, 1e-6),
        );
      },
    );

    test('clamps positions past duration to 1.0', () {
      expect(
        stremioProgressFraction(_entry(positionMs: 150000, durationMs: 100000)),
        1.0,
      );
    });
  });

  group('StremioProgressBar', () {
    Widget wrap(Widget child, {ThemeData? theme}) {
      return MaterialApp(
        theme: theme ?? ThemeData.light(useMaterial3: true),
        home: Scaffold(body: Center(child: child)),
      );
    }

    testWidgets('fills with real 3.0 height and proportional width', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        wrap(
          const SizedBox(width: 200, child: StremioProgressBar(fraction: 0.45)),
        ),
      );

      final RenderBox barBox = tester.renderObject<RenderBox>(
        find.byType(StremioProgressBar),
      );
      expect(barBox.size, const Size(200, 3));

      final Finder fillFinder = find.descendant(
        of: find.byType(FractionallySizedBox),
        matching: find.byType(DecoratedBox),
      );
      expect(fillFinder, findsOneWidget);
      final RenderBox fillBox = tester.renderObject<RenderBox>(fillFinder);
      expect(fillBox.size.height, 3.0);
      expect(fillBox.size.width, closeTo(90.0, 0.01));
    });

    testWidgets('keeps full height inside a start-aligned Column', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        wrap(
          const SizedBox(
            width: 200,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[StremioProgressBar(fraction: 0.45)],
            ),
          ),
        ),
      );

      final RenderBox barBox = tester.renderObject<RenderBox>(
        find.byType(StremioProgressBar),
      );
      expect(barBox.size, const Size(200, 3));

      final RenderBox fillBox = tester.renderObject<RenderBox>(
        find.descendant(
          of: find.byType(FractionallySizedBox),
          matching: find.byType(DecoratedBox),
        ),
      );
      expect(fillBox.size.height, 3.0);
      expect(fillBox.size.width, closeTo(90.0, 0.01));
    });

    testWidgets('hides empty track for zero, negative, and NaN fractions', (
      WidgetTester tester,
    ) async {
      for (final double value in <double>[
        0.0,
        -0.2,
        double.nan,
        double.negativeInfinity,
      ]) {
        await tester.pumpWidget(
          wrap(
            SizedBox(width: 200, child: StremioProgressBar(fraction: value)),
          ),
        );
        expect(
          find.descendant(
            of: find.byType(StremioProgressBar),
            matching: find.byType(FractionallySizedBox),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byType(StremioProgressBar),
            matching: find.byType(DecoratedBox),
          ),
          findsNothing,
        );
      }
    });

    testWidgets('renders correct track and fill colors across themes', (
      WidgetTester tester,
    ) async {
      final List<({String name, ThemeData theme})> themes =
          <({String name, ThemeData theme})>[
            (name: 'light', theme: ThemeData.light(useMaterial3: true)),
            (name: 'dark', theme: ThemeData.dark(useMaterial3: true)),
            (
              name: 'oled',
              theme: ThemeData.from(
                colorScheme: const ColorScheme.dark(
                  surface: Colors.black,
                  surfaceContainerHigh: Color(0xFF1E1E1E),
                ),
                useMaterial3: true,
              ),
            ),
          ];

      for (final ({String name, ThemeData theme}) entry in themes) {
        for (final bool onImage in <bool>[false, true]) {
          await tester.pumpWidget(
            wrap(
              SizedBox(
                width: 200,
                child: StremioProgressBar(fraction: 0.45, onImage: onImage),
              ),
              theme: entry.theme,
            ),
          );
          await tester.pumpAndSettle();

          final DecoratedBox track = tester.widget<DecoratedBox>(
            find
                .descendant(
                  of: find.byType(ClipRRect),
                  matching: find.byType(DecoratedBox),
                )
                .first,
          );
          final BoxDecoration trackDec = track.decoration as BoxDecoration;
          expect(
            trackDec.color,
            onImage
                ? Colors.white30
                : entry.theme.colorScheme.surfaceContainerHigh,
            reason: '${entry.name} onImage=$onImage track color',
          );

          final Finder fillFinder = find.descendant(
            of: find.byType(FractionallySizedBox),
            matching: find.byType(DecoratedBox),
          );
          final DecoratedBox fill = tester.widget<DecoratedBox>(fillFinder);
          final BoxDecoration fillDec = fill.decoration as BoxDecoration;
          expect(
            fillDec.color,
            entry.theme.colorScheme.primary,
            reason: '${entry.name} onImage=$onImage fill color',
          );
          final RenderBox fillBox = tester.renderObject<RenderBox>(fillFinder);
          expect(
            fillBox.size.height,
            3.0,
            reason: '${entry.name} onImage=$onImage fill height',
          );
        }
      }
    });
  });
}

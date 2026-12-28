import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/external/external_video_history_entry.dart';
import 'package:fushi/src/media/video/external/external_video_history_shelf.dart';
import 'package:fushi/src/media/video/external/external_video_request.dart';
import 'package:material_ui/material_ui.dart';

ExternalVideoHistoryEntry _sampleEntry({
  String id = 'yt:dQw4w9WgXcQ',
  String title = 'Sample YouTube Lesson',
  int positionMs = 30000,
  int durationMs = 120000,
}) => ExternalVideoHistoryEntry(
  id: id,
  kind: ExternalVideoKind.youtube,
  canonicalUrl: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
  youtubeVideoId: 'dQw4w9WgXcQ',
  title: title,
  channelName: 'Sample Channel',
  lastPositionMs: positionMs,
  durationMs: durationMs,
  lastWatchedAtMs: 1700000000000,
  origin: ExternalVideoOrigin.androidShare,
  isTemporaryStream: false,
);

Widget _wrap({required Widget child, ThemeData? theme, Size? size}) =>
    MaterialApp(
      theme: theme ?? ThemeData.light(useMaterial3: true),
      home: MediaQuery(
        data: MediaQueryData(size: size ?? const Size(412, 915)),
        child: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    );

void main() {
  testWidgets('renders progress bar with heightFactor 1 and handles tap', (
    WidgetTester tester,
  ) async {
    ExternalVideoHistoryEntry? tapped;
    final ExternalVideoHistoryEntry entry = _sampleEntry();
    await tester.pumpWidget(
      _wrap(
        child: ExternalVideoHistoryShelf(
          entries: <ExternalVideoHistoryEntry>[entry],
          onTapEntry: (e) => tapped = e,
          onRemoveEntry: (_) async {},
          onClearAll: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('External & YouTube'), findsOneWidget);
    expect(find.text('Sample YouTube Lesson'), findsOneWidget);
    final FractionallySizedBox bar = tester.widget<FractionallySizedBox>(
      find.byType(FractionallySizedBox),
    );
    expect(bar.heightFactor, 1);
    expect(bar.widthFactor, closeTo(0.25, 0.001));

    await tester.tap(find.text('Sample YouTube Lesson'));
    await tester.pump();
    expect(tapped?.id, entry.id);
  });

  testWidgets('Clear button prompts confirmation before clearing', (
    WidgetTester tester,
  ) async {
    int cleared = 0;
    await tester.pumpWidget(
      _wrap(
        child: ExternalVideoHistoryShelf(
          entries: <ExternalVideoHistoryEntry>[_sampleEntry()],
          onTapEntry: (_) {},
          onRemoveEntry: (_) async {},
          onClearAll: () async => cleared++,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('external_video_shelf_clear')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Clear external video history'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(cleared, 0);

    await tester.tap(
      find.byKey(const ValueKey<String>('external_video_shelf_clear')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear').last);
    await tester.pumpAndSettle();
    expect(cleared, 1);
  });

  testWidgets('long-press opens menu and removes item', (
    WidgetTester tester,
  ) async {
    String? removedId;
    await tester.pumpWidget(
      _wrap(
        theme: ThemeData.dark(
          useMaterial3: true,
        ).copyWith(scaffoldBackgroundColor: Colors.black),
        size: const Size(915, 412),
        child: ExternalVideoHistoryShelf(
          entries: <ExternalVideoHistoryEntry>[_sampleEntry()],
          onTapEntry: (_) {},
          onRemoveEntry: (e) async => removedId = e.id,
          onClearAll: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Sample YouTube Lesson'));
    await tester.pumpAndSettle();
    expect(find.text('Remove from history'), findsOneWidget);
    await tester.tap(find.text('Remove from history'));
    await tester.pumpAndSettle();
    expect(removedId, 'yt:dQw4w9WgXcQ');
  });
}

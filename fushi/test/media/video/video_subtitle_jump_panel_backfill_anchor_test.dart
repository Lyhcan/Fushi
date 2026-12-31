import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/video_player_controller.dart';
import 'package:fushi/src/media/video/video_subtitle_jump_panel.dart';
import 'package:fushi_audio/fushi_audio.dart';
import 'package:material_ui/material_ui.dart';

AudioCue _cue(int i, int startMs, int endMs, String text) => AudioCue()
  ..bookKey = 'video/1'
  ..chapterHref = 'ai_subtitles'
  ..sentenceIndex = i
  ..textFragmentId = ''
  ..text = text
  ..startMs = startMs
  ..endMs = endMs
  ..audioFileIndex = 0;

void main() {
  testWidgets(
    'VideoSubtitleJumpPanel anchors scroll position during same-source rear backfill when autoScroll is off',
    (WidgetTester tester) async {
      final VideoPlayerController controller = VideoPlayerController();
      addTearDown(controller.dispose);

      // Start with lines 20..49 (representing a Playback Window or Phase 1 forward island).
      final List<AudioCue> initial = <AudioCue>[
        for (int i = 20; i < 50; i++)
          _cue(i, i * 2000, i * 2000 + 1500, 'Line $i sample subtitle text'),
      ];
      controller.setCues(initial);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              height: 400,
              child: VideoSubtitleJumpPanel(
                layout: VideoSubtitleListLayout.classic,
                width: 360,
                controller: controller,
                initialAutoScroll: false,
                onTapCue: (_) {},
                onClose: () {},
                onCopyCue: (_) => true,
                onFavoriteCue: (_) async {},
                isCueFavorited: (_) => false,
                colorScheme: const ColorScheme.dark(),
                title: 'Subtitles',
                emptyHint: 'empty',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Scroll the ListView's Scrollable down into the middle of the list.
      final Finder scrollableFinder = find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      );
      final ScrollableState scrollable = tester.state<ScrollableState>(
        scrollableFinder,
      );
      expect(scrollable.position.maxScrollExtent, greaterThan(400));
      scrollable.position.jumpTo(400);
      await tester.pumpAndSettle();
      expect(scrollable.position.pixels, greaterThan(0));

      final double listTop = tester.getTopLeft(find.byType(ListView)).dy;
      int? anchorLine;
      double? anchorTopBefore;
      for (int i = 20; i < 50; i++) {
        final Finder f = find.text('Line $i sample subtitle text');
        if (f.evaluate().isNotEmpty) {
          final double top = tester.getTopLeft(f.first).dy;
          if (top >= listTop && top < listTop + 100) {
            anchorLine = i;
            anchorTopBefore = top;
            break;
          }
        }
      }
      expect(anchorLine, isNotNull, reason: 'Expected a visible anchor row');
      expect(anchorTopBefore, isNotNull);

      final double pixelsBefore = scrollable.position.pixels;

      // Prepend 20 earlier cues in the SAME source (rear backfill).
      final List<AudioCue> backfilled = <AudioCue>[
        for (int i = 0; i < 50; i++)
          _cue(i, i * 2000, i * 2000 + 1500, 'Line $i sample subtitle text'),
      ];
      controller.updateProgressivePrimaryCues(backfilled);
      await tester.pumpAndSettle();

      final double pixelsAfter = scrollable.position.pixels;
      expect(pixelsAfter, greaterThan(pixelsBefore));

      final Finder anchorAfterFinder = find.text(
        'Line $anchorLine sample subtitle text',
      );
      expect(
        anchorAfterFinder,
        findsOneWidget,
        reason:
            'anchorLine=$anchorLine pixelsBefore=$pixelsBefore '
            'pixelsAfter=$pixelsAfter topBefore=$anchorTopBefore '
            'listTop=$listTop visible=${<int>[for (int i = 0; i < 50; i++)
              if (find.text('Line $i sample subtitle text').evaluate().isNotEmpty) i]}',
      );
      final double anchorTopAfter = tester.getTopLeft(anchorAfterFinder).dy;
      expect((anchorTopAfter - anchorTopBefore!).abs(), lessThanOrEqualTo(4.0));
    },
  );

  testWidgets(
    'VideoSubtitleJumpPanel anchors scroll position during same-source rear backfill when manualPaused',
    (WidgetTester tester) async {
      final VideoPlayerController controller = VideoPlayerController();
      addTearDown(controller.dispose);

      final List<AudioCue> initial = <AudioCue>[
        for (int i = 20; i < 50; i++)
          _cue(i, i * 2000, i * 2000 + 1500, 'Manual $i subtitle line'),
      ];
      controller.setCues(initial);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              height: 400,
              child: VideoSubtitleJumpPanel(
                layout: VideoSubtitleListLayout.classic,
                width: 360,
                controller: controller,
                initialAutoScroll: true,
                onTapCue: (_) {},
                onClose: () {},
                onCopyCue: (_) => true,
                onFavoriteCue: (_) async {},
                isCueFavorited: (_) => false,
                colorScheme: const ColorScheme.dark(),
                title: 'Subtitles',
                emptyHint: 'empty',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Drag the ListView manually so auto-return enters manualPaused.
      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await tester.pumpAndSettle();

      final Finder scrollableFinder = find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      );
      final ScrollableState scrollable = tester.state<ScrollableState>(
        scrollableFinder,
      );
      final double pixelsBefore = scrollable.position.pixels;
      expect(pixelsBefore, greaterThan(0));

      final double listTop = tester.getTopLeft(find.byType(ListView)).dy;
      int? anchorLine;
      double? anchorTopBefore;
      for (int i = 20; i < 50; i++) {
        final Finder f = find.text('Manual $i subtitle line');
        if (f.evaluate().isNotEmpty) {
          final double top = tester.getTopLeft(f.first).dy;
          if (top >= listTop && top < listTop + 100) {
            anchorLine = i;
            anchorTopBefore = top;
            break;
          }
        }
      }
      expect(anchorLine, isNotNull);
      expect(anchorTopBefore, isNotNull);

      final List<AudioCue> backfilled = <AudioCue>[
        for (int i = 0; i < 50; i++)
          _cue(i, i * 2000, i * 2000 + 1500, 'Manual $i subtitle line'),
      ];
      controller.updateProgressivePrimaryCues(backfilled);
      await tester.pumpAndSettle();

      expect(scrollable.position.pixels, greaterThan(pixelsBefore));
      final Finder anchorAfterFinder = find.text(
        'Manual $anchorLine subtitle line',
      );
      expect(anchorAfterFinder, findsOneWidget);
      final double anchorTopAfter = tester.getTopLeft(anchorAfterFinder).dy;
      expect((anchorTopAfter - anchorTopBefore!).abs(), lessThanOrEqualTo(4.0));
    },
  );
}

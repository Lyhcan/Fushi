import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_catalog.dart';
import 'package:fushi/src/media/video/video_player_controller.dart';
import 'package:fushi/src/media/video/video_subtitle_overlay.dart';
import 'package:fushi/src/media/video/video_swipe_lookup_overlay_state.dart';
import 'package:fushi_audio/fushi_audio.dart';
import 'package:fushi_engine/media/video/youtube_source_resolver.dart';
import 'package:material_ui/material_ui.dart';

AudioCue _rawCue(String text, {int startMs = 0, int endMs = 5000}) => AudioCue()
  ..bookKey = 'b'
  ..chapterHref = 'c'
  ..sentenceIndex = 0
  ..textFragmentId = ''
  ..text = text
  ..startMs = startMs
  ..endMs = endMs
  ..audioFileIndex = 0;

Future<void> _mount(
  WidgetTester tester,
  VideoPlayerController controller, {
  bool respectAssStyle = false,
  void Function(String, int, Rect, AudioCue)? onCharTap,
  ValueNotifier<VideoSwipeLookupOverlayState?>? swipeNotifier,
}) async {
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 1920,
          height: 1080,
          child: VideoSubtitleOverlay(
            controller: controller,
            respectAssStyle: respectAssStyle,
            swipeLookupListenable: swipeNotifier,
            onCharTap: onCharTap ?? (_, __, ___, ____) {},
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Finder _fillChar(String ch) => find.byWidgetPredicate(
  (Widget w) => w is Text && w.data == ch && w.style?.foreground == null,
);

Finder _newlineTexts() => find.byWidgetPredicate(
  (Widget w) =>
      w is Text &&
      (w.data == '\n' ||
          w.data == '\r' ||
          w.data == '\r\n' ||
          w.data == '\u2028' ||
          w.data == '\u2029'),
);

Rect _fillRect(WidgetTester tester, String ch) =>
    tester.getRect(_fillChar(ch).first);

void main() {
  testWidgets(
    'YouTube json3 "just\\nJapanese" renders on one row with space separation',
    (WidgetTester tester) async {
      final List<AudioCue> cues = parseYoutubeTimedTextToCues(
        content:
            '{"events":[{"tStartMs":0,"dDurationMs":5000,'
            '"segs":[{"utf8":"just\\nJapanese"}]}]}',
        bookKey: 'yt:1',
      );
      final VideoPlayerController c = VideoPlayerController();
      addTearDown(c.dispose);
      c.setCues(cues);
      await _mount(tester, c);
      c.debugUpdateCueForPosition(1000);
      await tester.pump();

      expect(_newlineTexts(), findsNothing);
      final Rect t = _fillRect(tester, 't');
      final Rect jUpper = _fillRect(tester, 'J');
      expect((jUpper.top - t.top).abs(), lessThan(2));
      expect(jUpper.left, greaterThan(t.right));
    },
  );

  testWidgets(
    'YouTube dialogue "- A\\n- B" renders two rows with ~1x vertical spacing',
    (WidgetTester tester) async {
      final List<AudioCue> cues = parseYoutubeTimedTextToCues(
        content:
            '{"events":[{"tStartMs":0,"dDurationMs":5000,'
            '"segs":[{"utf8":"- A\\n- B"}]}]}',
        bookKey: 'yt:2',
      );
      final VideoPlayerController c = VideoPlayerController();
      addTearDown(c.dispose);
      c.setCues(cues);
      await _mount(tester, c);
      c.debugUpdateCueForPosition(1000);
      await tester.pump();

      expect(_newlineTexts(), findsNothing);
      final Rect a = _fillRect(tester, 'A');
      final Rect b = _fillRect(tester, 'B');
      expect(b.top, greaterThanOrEqualTo(a.bottom - 1));
      expect(
        b.top - a.bottom,
        lessThan(a.height * 0.5),
        reason: 'Must not leave a 2x vertical gap between dialogue lines',
      );
    },
  );

  testWidgets(
    'Overlay consumes literal \\n without Text("\\n"), 2x gap, or phantom tap index',
    (WidgetTester tester) async {
      int? tappedIndex;
      String? tappedSentence;
      final VideoPlayerController c = VideoPlayerController();
      addTearDown(c.dispose);
      c.setCues(<AudioCue>[_rawCue('just\nJapanese')]);
      await _mount(
        tester,
        c,
        onCharTap: (String sentence, int index, Rect _, AudioCue __) {
          tappedSentence = sentence;
          tappedIndex = index;
        },
      );
      c.debugUpdateCueForPosition(1000);
      await tester.pump();

      expect(_newlineTexts(), findsNothing);
      final Rect t = _fillRect(tester, 't');
      final Rect jUpper = _fillRect(tester, 'J');
      expect(jUpper.top, greaterThanOrEqualTo(t.bottom - 1));
      expect(
        jUpper.top - t.bottom,
        lessThan(t.height * 0.5),
        reason: 'Consuming literal newline must eliminate 2x vertical gap',
      );

      await tester.tapAt(jUpper.center);
      await tester.pump();
      expect(tappedSentence, 'just\nJapanese');
      expect(tappedIndex, 5);
    },
  );

  testWidgets(
    'Overlay skips consecutive empty rows ("a\\n\\nb") and hides all-newline cue',
    (WidgetTester tester) async {
      final VideoPlayerController c = VideoPlayerController();
      addTearDown(c.dispose);
      c.setCues(<AudioCue>[
        _rawCue('a\n\nb', startMs: 0, endMs: 3000),
        _rawCue('\n\n', startMs: 4000, endMs: 6000),
      ]);
      await _mount(tester, c);
      c.debugUpdateCueForPosition(1000);
      await tester.pump();

      expect(_newlineTexts(), findsNothing);
      final Rect a = _fillRect(tester, 'a');
      final Rect b = _fillRect(tester, 'b');
      expect(b.top, greaterThanOrEqualTo(a.bottom - 1));
      expect(b.top - a.bottom, lessThan(a.height * 0.5));

      c.debugUpdateCueForPosition(5000);
      await tester.pump();
      expect(find.byType(Text), findsNothing);
    },
  );

  testWidgets('Secondary subtitle overlay protects against literal \\n', (
    WidgetTester tester,
  ) async {
    final VideoPlayerController c = VideoPlayerController();
    addTearDown(c.dispose);
    c.setSecondaryCues(<AudioCue>[_rawCue('top\nline')]);
    await _mount(tester, c);
    c.debugUpdateCueForPosition(1000);
    await tester.pump();

    expect(_newlineTexts(), findsNothing);
    final Rect p = _fillRect(tester, 'p');
    final Rect l = _fillRect(tester, 'l');
    expect(l.top, greaterThanOrEqualTo(p.bottom - 1));
    expect(l.top - p.bottom, lessThan(p.height * 0.5));
  });

  testWidgets(
    'Swipe-to-Lookup (G4) works on normalized YouTube and raw-\\n fallback cues with 0 parent rebuilds',
    (WidgetTester tester) async {
      final AudioCue ytCue = parseYoutubeTimedTextToCues(
        content:
            '{"events":[{"tStartMs":1000,"dDurationMs":3000,'
            '"segs":[{"utf8":"just\\nJapanese"}]}]}',
        bookKey: 'yt:g4',
      ).single;
      final AudioCue rawCue = _rawCue(
        'just\nJapanese',
        startMs: 5000,
        endMs: 8000,
      );

      final VideoPlayerController c = VideoPlayerController();
      addTearDown(c.dispose);
      c.setCues(<AudioCue>[ytCue, rawCue]);
      c.debugUpdateCueForPosition(1500);

      final ValueNotifier<VideoSwipeLookupOverlayState?> swipeNotifier =
          ValueNotifier<VideoSwipeLookupOverlayState?>(null);
      addTearDown(swipeNotifier.dispose);

      int parentBuilds = 0;
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (BuildContext _) {
                parentBuilds++;
                return SizedBox(
                  width: 1920,
                  height: 1080,
                  child: VideoSubtitleOverlay(
                    controller: c,
                    swipeLookupListenable: swipeNotifier,
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pump();
      final int baseline = parentBuilds;

      swipeNotifier.value = VideoSwipeLookupOverlayState(
        cue: ytCue,
        sentence: ytCue.text,
        graphemeStart: 5,
        graphemeEnd: 13,
        tokenIndex: 1,
        tokenCount: 2,
        style: VideoSwipeLookupHighlightStyle.pill,
        color: VideoSwipeLookupHighlightColor.amber,
      );
      await tester.pump();
      expect(parentBuilds, baseline);
      expect(_newlineTexts(), findsNothing);

      swipeNotifier.value = VideoSwipeLookupOverlayState(
        cue: rawCue,
        sentence: rawCue.text,
        graphemeStart: 5,
        graphemeEnd: 13,
        tokenIndex: 1,
        tokenCount: 2,
        style: VideoSwipeLookupHighlightStyle.pill,
        color: VideoSwipeLookupHighlightColor.amber,
      );
      await tester.pump();
      expect(parentBuilds, baseline);
      expect(_newlineTexts(), findsNothing);
      final Rect t = _fillRect(tester, 't');
      final Rect jUpper = _fillRect(tester, 'J');
      expect(jUpper.top - t.bottom, lessThan(t.height * 0.5));
    },
  );
}

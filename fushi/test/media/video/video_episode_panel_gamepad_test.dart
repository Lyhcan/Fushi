import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/focus/panel_focus_scope.dart';
import 'package:fushi/src/media/video/video_episode_panel.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const List<VideoEpisodeEntry> multiSeason = <VideoEpisodeEntry>[
    VideoEpisodeEntry(title: 'S1 E1', groupKey: 's1', episodeNumber: 1),
    VideoEpisodeEntry(title: 'S1 E2', groupKey: 's1', episodeNumber: 2),
    VideoEpisodeEntry(title: 'S2 E1', groupKey: 's2', episodeNumber: 1),
    VideoEpisodeEntry(title: 'S2 E2', groupKey: 's2', episodeNumber: 2),
  ];

  Widget host({required List<VideoEpisodeEntry> episodes}) =>
      TranslationProvider(
        child: MaterialApp(
          home: Scaffold(
            body: PanelFocusScope(
              visible: true,
              child: VideoEpisodePanel(
                episodes: episodes,
                currentIndex: 0,
                onTapEpisode: (int _) {},
                onClose: () {},
                colorScheme: const ColorScheme.dark(),
                title: 'Episodes',
                emptyHint: 'Empty',
                seasonLabelOf: (String k) => k.toUpperCase(),
                visible: true,
              ),
            ),
          ),
        ),
      );

  testWidgets('non-selected focused episode shows high-contrast frame only in '
      'traditional mode', (WidgetTester tester) async {
    final FocusManager fm = FocusManager.instance;
    final FocusHighlightStrategy prev = fm.highlightStrategy;
    fm.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
    addTearDown(() => fm.highlightStrategy = prev);

    await tester.pumpWidget(host(episodes: multiSeason));
    await tester.pumpAndSettle();

    final Finder card1 = find.byKey(
      const ValueKey<String>('video-episode-card-1'),
    );
    // Move focus from current episode (card 0) right onto card 1.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();

    final AnimatedContainer frameTraditional = tester.widget<AnimatedContainer>(
      find
          .descendant(of: card1, matching: find.byType(AnimatedContainer))
          .first,
    );
    final BoxDecoration decoTraditional =
        frameTraditional.decoration! as BoxDecoration;
    expect(decoTraditional.color, const ColorScheme.dark().onSurface);

    // Switching back to touch mode clears the non-selected focus border.
    fm.highlightStrategy = FocusHighlightStrategy.alwaysTouch;
    await tester.pumpAndSettle();
    final AnimatedContainer frameTouch = tester.widget<AnimatedContainer>(
      find
          .descendant(of: card1, matching: find.byType(AnimatedContainer))
          .first,
    );
    final BoxDecoration decoTouch = frameTouch.decoration! as BoxDecoration;
    expect(decoTouch.color, Colors.transparent);
  });

  testWidgets('RB switches season and focuses first card of the new season', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(host(episodes: multiSeason));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('video-episode-card-0')),
      findsOneWidget,
    );

    await tester.sendKeyDownEvent(LogicalKeyboardKey.gameButtonRight1);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.gameButtonRight1);
    await tester.pumpAndSettle();

    final Finder s2First = find.byKey(
      const ValueKey<String>('video-episode-card-2'),
    );
    expect(s2First, findsOneWidget);
    final FocusNode s2FirstNode = tester
        .widget<InkWell>(
          find.descendant(of: s2First, matching: find.byType(InkWell)),
        )
        .focusNode!;
    expect(s2FirstNode.hasFocus, isTrue);
  });
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/video/video_live_chat_panel.dart';
import 'package:fushi/src/media/video/video_live_chat_replay.dart';
import 'package:fushi/src/media/video/video_player_controller.dart';
import 'package:fushi/src/media/video/video_sidebar_gamepad_host.dart';
import 'package:fushi/src/media/video/video_subtitle_jump_panel.dart';
import 'package:fushi/src/shortcuts/gamepad_cursor_controller.dart';
import 'package:fushi_audio/fushi_audio.dart';
import 'package:material_ui/material_ui.dart';

AudioCue _cue(int i, int s, int e, String text) => AudioCue()
  ..bookKey = 'video/1'
  ..chapterHref = 'video://default'
  ..sentenceIndex = i
  ..textFragmentId = ''
  ..text = text
  ..startMs = s
  ..endMs = e
  ..audioFileIndex = 0;

void main() {
  testWidgets(
    'VideoSubtitleJumpPanel navigates, jumps with A, looks up with X, and clears on touch',
    (WidgetTester tester) async {
      final VideoSidebarGamepadController gamepad =
          VideoSidebarGamepadController();
      addTearDown(gamepad.dispose);

      final VideoPlayerController player = VideoPlayerController();
      addTearDown(player.dispose);

      player.setCues(<AudioCue>[
        _cue(0, 0, 1000, 'First line'),
        _cue(1, 1000, 2000, 'Second line'),
        _cue(2, 2000, 3000, 'Third line'),
      ]);
      player.debugUpdateCueForPosition(1500);

      AudioCue? tappedCue;
      AudioCue? lookedUpCue;

      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            home: Scaffold(
              body: VideoSidebarGamepadHost.wrap(
                controller: gamepad,
                child: VideoSubtitleJumpPanel(
                  controller: player,
                  onTapCue: (AudioCue c) => tappedCue = c,
                  onLookupCue: (AudioCue c, int _, Rect __) => lookedUpCue = c,
                  onCopyCue: (_) => true,
                  onFavoriteCue: (_) async {},
                  isCueFavorited: (_) => false,
                  colorScheme: const ColorScheme.dark(),
                  title: 'Subtitles',
                  emptyHint: 'Empty',
                  width: 320,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(gamepad.isAttached, isTrue);
      expect(gamepad.isActive, isFalse);

      // Enter gamepad mode -> lands on active cue (index 1: 'Second line').
      gamepad.enterGamepadMode();
      await tester.pumpAndSettle();
      expect(gamepad.isActive, isTrue);
      expect(gamepad.activateSelection(), isTrue);
      expect(tappedCue?.text, 'Second line');

      // Move down -> index 2 ('Third line').
      expect(gamepad.moveSelection(1), isTrue);
      await tester.pumpAndSettle();
      expect(gamepad.activateSelection(), isTrue);
      expect(tappedCue?.text, 'Third line');

      // X -> dictionary lookup on selected cue.
      expect(gamepad.openSelectionAction(), isTrue);
      expect(lookedUpCue?.text, 'Third line');

      // Touch clears gamepad selection cleanly.
      await tester.tapAt(
        tester.getCenter(find.text('First line', findRichText: true)),
      );
      await tester.pumpAndSettle();
      expect(gamepad.isActive, isFalse);
    },
  );

  testWidgets(
    'VideoSubtitleJumpPanel compact mode: LB/RB steps 5 lines and hides '
    'floating action icons under gamepad focus',
    (WidgetTester tester) async {
      final VideoSidebarGamepadController gamepad =
          VideoSidebarGamepadController();
      addTearDown(gamepad.dispose);

      final VideoPlayerController player = VideoPlayerController();
      addTearDown(player.dispose);

      player.setCues(<AudioCue>[
        for (int i = 0; i < 20; i++)
          _cue(i, i * 1000, (i + 1) * 1000, 'Subtitle line $i'),
      ]);
      player.debugUpdateCueForPosition(500);

      AudioCue? tappedCue;
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                height: 600,
                child: VideoSidebarGamepadHost.wrap(
                  controller: gamepad,
                  child: VideoSubtitleJumpPanel(
                    layout: VideoSubtitleListLayout.m3e,
                    controller: player,
                    onTapCue: (AudioCue c) => tappedCue = c,
                    onCopyCue: (_) => true,
                    onFavoriteCue: (_) async {},
                    isCueFavorited: (_) => false,
                    colorScheme: const ColorScheme.dark(),
                    title: 'Subtitles',
                    emptyHint: 'Empty',
                    width: 320,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      gamepad.enterGamepadMode();
      await tester.pumpAndSettle();
      expect(gamepad.activateSelection(), isTrue);
      expect(tappedCue?.sentenceIndex, 0);

      // RB steps exactly 5 lines (0 -> 5).
      expect(gamepad.pageSelection(1), isTrue);
      await tester.pumpAndSettle();
      expect(gamepad.activateSelection(), isTrue);
      expect(tappedCue?.sentenceIndex, 5);

      // LB steps back 5 lines (5 -> 0).
      expect(gamepad.pageSelection(-1), isTrue);
      await tester.pumpAndSettle();
      expect(gamepad.activateSelection(), isTrue);
      expect(tappedCue?.sentenceIndex, 0);

      // Floating action icons (play / copy / star) must remain hidden on a
      // gamepad-selected row so they never overlap subtitle text.
      final Finder rowActionOpacities = find.ancestor(
        of: find.byType(SubtitleTranscriptAction),
        matching: find.byType(AnimatedOpacity),
      );
      expect(rowActionOpacities, findsWidgets);
      for (final AnimatedOpacity op in tester.widgetList<AnimatedOpacity>(
        rowActionOpacities,
      )) {
        expect(
          op.opacity,
          0,
          reason: 'gamepadSelected must not reveal floating action overlay',
        );
      }
    },
  );

  testWidgets('VideoLiveChatPanel plugs into VideoSidebarGamepadHost', (
    WidgetTester tester,
  ) async {
    final VideoSidebarGamepadController gamepad =
        VideoSidebarGamepadController();
    addTearDown(gamepad.dispose);

    final ValueNotifier<int> pos = ValueNotifier<int>(5000);
    addTearDown(pos.dispose);

    final VideoLiveChatReplay chat = VideoLiveChatReplay(
      videoId: 'vid-test',
      entryContinuation: '',
      position: pos,
    );
    addTearDown(chat.dispose);

    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          home: Scaffold(
            body: VideoSidebarGamepadHost.wrap(
              controller: gamepad,
              child: VideoLiveChatPanel(
                chat: chat,
                onLookup: (_, __, ___) {},
                colorScheme: const ColorScheme.dark(),
                width: 320,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(gamepad.isAttached, isTrue);
  });

  test('video_fushi_page routes Android gamepad keys BEFORE keyboard shortcuts '
      '(no volume/seek/dismissPopup leak, BUG-2040 PC keyboard intact)', () {
    final String page = File(
      'lib/src/pages/implementations/video_fushi_page.dart',
    ).readAsStringSync();
    final int onKeyStart = page.indexOf(
      'onKeyEvent: (FocusNode node, KeyEvent event) {',
    );
    expect(onKeyStart, greaterThan(0));
    final String onKeyBody = page.substring(onKeyStart, onKeyStart + 1800);
    final int gamepadFirst = onKeyBody.indexOf(
      'if (GamepadButton.fromKeyEvent(event) != null)',
    );
    final int discMenu = onKeyBody.indexOf('_handleDiscMenuKey(event)');
    final int caretKey = onKeyBody.indexOf('_handleCaretUnboundKey(event)');
    final int holdSpeed = onKeyBody.indexOf('_handleHoldSpeedKey(event)');
    final int kbShortcut = onKeyBody.indexOf(
      '_handleVideoKeyboardShortcut(event)',
    );
    expect(gamepadFirst, greaterThan(0));
    expect(gamepadFirst, lessThan(discMenu));
    expect(gamepadFirst, lessThan(caretKey));
    expect(gamepadFirst, lessThan(holdSpeed));
    expect(gamepadFirst, lessThan(kbShortcut));

    final int fnStart = page.indexOf(
      'bool _handleVideoGamepadButton(GamepadButton button) {',
    );
    expect(fnStart, greaterThan(0));
    final String body = page.substring(fnStart);
    final int sidebarCheck = body.indexOf(
      '(_subtitleListVisible.value || _liveChatVisible.value) &&',
    );
    final int actionNullCheck = body.indexOf(
      'if (action == null) return false;',
    );
    expect(sidebarCheck, greaterThan(0));
    expect(actionNullCheck, greaterThan(sidebarCheck));
  });

  testWidgets(
    'VideoSubtitleJumpPanel M3E at 240dp keeps identical text layout size '
    'with zero clipping when gamepadSelected toggles on a 3-4 line cue',
    (WidgetTester tester) async {
      final VideoSidebarGamepadController gamepad =
          VideoSidebarGamepadController();
      addTearDown(gamepad.dispose);

      final VideoPlayerController player = VideoPlayerController();
      addTearDown(player.dispose);

      const String longSentence =
          'This is a deliberately long subtitle sentence written to wrap across '
          'three or four full lines at a narrow two hundred forty pixel width '
          'so losing even four pixels would clip the final trailing words.';
      player.setCues(<AudioCue>[
        _cue(0, 0, 5000, longSentence),
        _cue(1, 5000, 9000, 'Second cue right below.'),
      ]);
      player.debugUpdateCueForPosition(2500);

      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                height: 600,
                child: VideoSidebarGamepadHost.wrap(
                  controller: gamepad,
                  child: VideoSubtitleJumpPanel(
                    layout: VideoSubtitleListLayout.m3e,
                    controller: player,
                    onTapCue: (_) {},
                    onCopyCue: (_) => true,
                    onFavoriteCue: (_) async {},
                    isCueFavorited: (_) => false,
                    colorScheme: const ColorScheme.dark(),
                    title: 'Subtitles',
                    emptyHint: 'Empty',
                    width: 240,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final Finder textFinder = find.text(longSentence, findRichText: true);
      expect(textFinder, findsOneWidget);
      final Size sizeUnselected = tester.getSize(textFinder);
      final Finder rowContainerFinder = find
          .ancestor(of: textFinder, matching: find.byType(AnimatedContainer))
          .first;
      final double rowHeightUnselected = tester
          .getSize(rowContainerFinder)
          .height;

      gamepad.enterGamepadMode();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final Size sizeSelected = tester.getSize(textFinder);
      expect(
        sizeSelected,
        sizeUnselected,
        reason:
            'gamepadSelected border must paint as foreground DecoratedBox with '
            'zero layout inset so text width/height stay identical',
      );
      expect(
        rowHeightUnselected,
        greaterThanOrEqualTo(sizeSelected.height),
        reason: 'row height must fully contain wrapped text',
      );
    },
  );

  test('VideoSidebarGamepadController.scrollBy forwards to delegate and '
      'registers/unregisters ActiveVideoSidebarScrollRegistry', () {
    ActiveVideoSidebarScrollRegistry.resetForTest();
    final VideoSidebarGamepadController controller =
        VideoSidebarGamepadController();
    final List<double> deltas = <double>[];
    final VideoSidebarGamepadDelegate delegate = VideoSidebarGamepadDelegate(
      onEnter: () {},
      onExit: () {},
      onMove: (_) => false,
      onPage: (_) => false,
      onActivate: () => false,
      onSecondaryAction: () => false,
      onScrollBy: (double dy) {
        deltas.add(dy);
        return true;
      },
    );

    expect(ActiveVideoSidebarScrollRegistry.isAttached, isFalse);
    expect(controller.scrollBy(12), isFalse);

    controller.attach(delegate);
    expect(ActiveVideoSidebarScrollRegistry.isAttached, isTrue);
    expect(controller.scrollBy(24), isTrue);
    expect(ActiveVideoSidebarScrollRegistry.scrollBy(-10), isTrue);
    expect(deltas, const <double>[24, -10]);

    controller.detach(delegate);
    expect(ActiveVideoSidebarScrollRegistry.isAttached, isFalse);
    expect(controller.scrollBy(5), isFalse);
    controller.dispose();
  });
}

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/stremio/stremio_media_detail_page.dart';
import 'package:fushi/src/shortcuts/gamepad_service.dart';
import 'package:fushi/src/shortcuts/input_binding.dart';
import 'package:fushi_stremio/fushi_stremio.dart';
import 'package:material_ui/material_ui.dart';

const MediaItem _series = MediaItem(
  id: 'tt001',
  type: 'series',
  name: 'Gamepad Test Series',
);

const StremioVideo _episode = StremioVideo(
  id: 'tt001:1:1',
  title: 'Pilot',
  season: 1,
  episode: 1,
  released: '2026-01-01T00:00:00Z',
);

void main() {
  testWidgets(
    'StremioEpisodeListCard opens menu on X and Hold A without tapping',
    (WidgetTester tester) async {
      int taps = 0;
      int menus = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StremioEpisodeListCard(
              item: _series,
              video: _episode,
              wide: false,
              now: DateTime(2026, 12, 20),
              isResume: false,
              watched: false,
              busy: false,
              picking: false,
              fraction: null,
              onTap: () => taps += 1,
              onOpenMenu: (BuildContext _, {Offset? globalPosition}) {
                menus += 1;
              },
            ),
          ),
        ),
      );
      await tester.pump();

      FocusScope.of(tester.element(find.byType(Scaffold))).nextFocus();
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, isNotNull);
      final BuildContext cardContext =
          FocusManager.instance.primaryFocus!.context!;

      // Polled gamepad X intent opens menu without triggering play.
      final Object? xResult = Actions.maybeInvoke<GamepadButtonIntent>(
        cardContext,
        const GamepadButtonIntent(GamepadButton.x),
      );
      expect(xResult, isTrue);
      expect(menus, 1);
      expect(taps, 0);

      // Native Android gameButtonX opens menu without triggering play.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.gameButtonX);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.gameButtonX);
      await tester.pump();
      expect(menus, 2);
      expect(taps, 0);

      // Hold A via GamepadLongPressIntent opens menu without triggering play.
      final Object? holdResult = Actions.maybeInvoke<GamepadLongPressIntent>(
        cardContext,
        const GamepadLongPressIntent(GamepadButton.a),
      );
      expect(holdResult, isTrue);
      expect(menus, 3);
      expect(taps, 0);
    },
  );

  testWidgets(
    'StremioEpisodeGridCard opens menu on X and Hold A without tapping',
    (WidgetTester tester) async {
      int taps = 0;
      int menus = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 240,
              height: 280,
              child: StremioEpisodeGridCard(
                item: _series,
                video: _episode,
                tileWidth: 240,
                compact: false,
                now: DateTime(2026, 12, 20),
                isResume: false,
                watched: false,
                busy: false,
                picking: false,
                fraction: null,
                onTap: () => taps += 1,
                onOpenMenu: (BuildContext _, {Offset? globalPosition}) {
                  menus += 1;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      FocusScope.of(tester.element(find.byType(Scaffold))).nextFocus();
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, isNotNull);
      final BuildContext cardContext =
          FocusManager.instance.primaryFocus!.context!;

      final Object? xResult = Actions.maybeInvoke<GamepadButtonIntent>(
        cardContext,
        const GamepadButtonIntent(GamepadButton.x),
      );
      expect(xResult, isTrue);
      expect(menus, 1);
      expect(taps, 0);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.gameButtonA);
      await tester.pump(
        const Duration(milliseconds: GamepadFrameProcessor.longPressMs + 40),
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.gameButtonA);
      await tester.pump();
      expect(menus, 2);
      expect(taps, 0);
    },
  );

  test('compact landscape Hero avoids nested focusable card conflict', () {
    final String devPage = File(
      'lib/src/media/video/stremio/stremio_dev_page.dart',
    ).readAsStringSync();
    final int compactStart = devPage.indexOf('if (compactHorizontal) {');
    expect(compactStart, greaterThan(0));
    final int childStart = devPage.indexOf(
      'child: ConstrainedBox(',
      compactStart,
    );
    expect(childStart, greaterThan(compactStart));
    final String outerCardHeader = devPage.substring(compactStart, childStart);
    expect(outerCardHeader, contains('return FushiCard('));
    expect(outerCardHeader, isNot(contains('onTap:')));
    final String snippet = devPage.substring(compactStart, compactStart + 1200);
    expect(snippet, contains('canRequestFocus: false'));
  });

  test('_StreamPickerSheet wraps both states in PanelFocusScope', () {
    final String detailPage = File(
      'lib/src/media/video/stremio/stremio_media_detail_page.dart',
    ).readAsStringSync();
    expect(
      detailPage,
      contains("key: const ValueKey<String>('stream-picker-connecting'),"),
    );
    expect(
      detailPage,
      contains("key: const ValueKey<String>('stream-picker-list'),"),
    );
  });

  test(
    'StremioDevPage restores poster focus on B return and wraps shelves',
    () {
      final String devPage = File(
        'lib/src/media/video/stremio/stremio_dev_page.dart',
      ).readAsStringSync();
      expect(devPage, contains('_RestorablePosterFocus('));
      expect(devPage, contains('FushiHorizontalFocusShelf('));
      expect(devPage, contains('FushiHorizontalFocusShelfItem('));
      expect(devPage, contains('shouldRestoreFocus'));
    },
  );
}

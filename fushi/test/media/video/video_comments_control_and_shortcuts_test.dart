import 'dart:io';

import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/video_control_customization.dart';
import 'package:fushi/src/media/video/video_player_shortcuts.dart';
import 'package:fushi/src/shortcuts/input_binding.dart';
import 'package:fushi/src/shortcuts/shortcut_action.dart';
import 'package:fushi/src/shortcuts/shortcut_defaults.dart';

void main() {
  group('VideoControlItem.comments', () {
    test('starts hidden in both defaults and currentChrome layouts', () {
      expect(
        VideoControlLayout.defaults.slotOf(VideoControlItem.comments),
        VideoControlSlot.hidden,
      );
      expect(
        VideoControlLayout.currentChrome.slotOf(VideoControlItem.comments),
        VideoControlSlot.hidden,
      );
      expect(
        VideoControlLayout.currentChrome.removedItems,
        contains(VideoControlItem.comments),
      );
    });

    test(
      'is excluded from overflow menu (_foldedBarEntries) in video page',
      () {
        final String page = File(
          'lib/src/pages/implementations/video_fushi_page.dart',
        ).readAsStringSync();
        expect(page, contains('item != VideoControlItem.comments'));
        expect(page, contains('case VideoControlItem.comments:'));
      },
    );
  });

  group('YouTube sidebar ShortcutActions', () {
    test(
      'videoToggleComments and videoToggleLiveChat default to empty bindings',
      () {
        final Map<ShortcutAction, ShortcutBindingSet> defaults =
            ShortcutDefaults.forPlatform(TargetPlatform.android);
        final ShortcutBindingSet? commentsBinding =
            defaults[ShortcutAction.videoToggleComments];
        final ShortcutBindingSet? liveChatBinding =
            defaults[ShortcutAction.videoToggleLiveChat];
        expect(commentsBinding, isNotNull);
        expect(commentsBinding!.keyboardBindings, isEmpty);
        expect(commentsBinding.gamepadBindings, isEmpty);
        expect(liveChatBinding, isNotNull);
        expect(liveChatBinding!.keyboardBindings, isEmpty);
        expect(liveChatBinding.gamepadBindings, isEmpty);
        expect(
          kVideoAssignableActions,
          containsAll(<ShortcutAction>[
            ShortcutAction.videoToggleComments,
            ShortcutAction.videoToggleLiveChat,
          ]),
        );
      },
    );
  });
}

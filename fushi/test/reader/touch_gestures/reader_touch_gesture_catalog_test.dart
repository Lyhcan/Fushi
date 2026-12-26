import 'dart:io';

import 'package:fushi/src/reader/touch_gestures/reader_touch_gestures.dart';
import 'package:test/test.dart';

void main() {
  group('ReaderTouchAction catalog', () {
    test('all actions have unique non-empty wire values and round-trip', () {
      final Set<String> wires = <String>{};
      for (final ReaderTouchAction action in ReaderTouchAction.values) {
        expect(action.wire.trim(), isNotEmpty);
        expect(wires.add(action.wire), isTrue, reason: 'dup ${action.wire}');
        expect(ReaderTouchAction.fromWire(action.wire), action);
      }
      expect(ReaderTouchAction.fromWire('unknown_future_action'), isNull);
      expect(ReaderTouchAction.fromWire(null), isNull);
    });

    test(
      'includes key 2.4, audiobook, reader, continuous, and hold actions',
      () {
        expect(
          ReaderTouchAction.values,
          containsAll(<ReaderTouchAction>[
            ReaderTouchAction.toggleControls,
            ReaderTouchAction.switchGestureProfile,
            ReaderTouchAction.togglePlayPause,
            ReaderTouchAction.previousSentence,
            ReaderTouchAction.nextSentence,
            ReaderTouchAction.replaySentence,
            ReaderTouchAction.rewindAudio,
            ReaderTouchAction.forwardAudio,
            ReaderTouchAction.toggleCustomSpeed,
            ReaderTouchAction.resetSpeed,
            ReaderTouchAction.toggleFollowAudio,
            ReaderTouchAction.toggleLyricsMode,
            ReaderTouchAction.previousPage,
            ReaderTouchAction.nextPage,
            ReaderTouchAction.previousChapter,
            ReaderTouchAction.nextChapter,
            ReaderTouchAction.addBookmark,
            ReaderTouchAction.jumpHistoryBack,
            ReaderTouchAction.jumpHistoryForward,
            ReaderTouchAction.toggleFurigana,
            ReaderTouchAction.openAudiobookPanel,
            ReaderTouchAction.openNavigation,
            ReaderTouchAction.openStatistics,
            ReaderTouchAction.toggleStudyTimer,
            ReaderTouchAction.swipeToLookup,
            ReaderTouchAction.adjustBrightness,
            ReaderTouchAction.adjustAudiobookVolume,
            ReaderTouchAction.audiobookScrubSeek,
            ReaderTouchAction.scrubSpeed,
            ReaderTouchAction.temporarySpeed,
            ReaderTouchAction.temporaryPause,
            ReaderTouchAction.temporaryMute,
          ]),
        );
      },
    );

    test('trigger x action compatibility matrix matches execution kind', () {
      expect(
        isReaderTriggerCompatibleWithAction(
          TouchTrigger.singleTap,
          ReaderTouchAction.toggleControls,
        ),
        isTrue,
      );
      expect(
        isReaderTriggerCompatibleWithAction(
          TouchTrigger.dragHorizontal,
          ReaderTouchAction.swipeToLookup,
        ),
        isTrue,
      );
      expect(
        isReaderTriggerCompatibleWithAction(
          TouchTrigger.holdAndRelease,
          ReaderTouchAction.temporarySpeed,
        ),
        isTrue,
      );
      expect(
        isReaderTriggerCompatibleWithAction(
          TouchTrigger.singleTap,
          ReaderTouchAction.swipeToLookup,
        ),
        isFalse,
      );
      expect(
        isReaderTriggerCompatibleWithAction(
          TouchTrigger.longPress,
          ReaderTouchAction.temporaryPause,
        ),
        isFalse,
      );
      expect(
        isReaderTriggerCompatibleWithAction(
          TouchTrigger.dragVertical,
          ReaderTouchAction.nextPage,
        ),
        isFalse,
      );
    });

    test('platform availability flags brightness only on desktop', () {
      for (final TouchPlatform p in <TouchPlatform>[
        TouchPlatform.android,
        TouchPlatform.ios,
      ]) {
        expect(
          readerTouchActionUnavailableReason(
            ReaderTouchAction.adjustBrightness,
            p,
          ),
          isNull,
        );
        expect(
          isReaderTouchActionAvailableOn(ReaderTouchAction.adjustBrightness, p),
          isTrue,
        );
      }
      for (final TouchPlatform p in <TouchPlatform>[
        TouchPlatform.windows,
        TouchPlatform.macos,
        TouchPlatform.linux,
      ]) {
        expect(
          readerTouchActionUnavailableReason(
            ReaderTouchAction.adjustBrightness,
            p,
          ),
          ReaderTouchPlatformUnavailableReason.desktopNoBrightness,
        );
        expect(
          isReaderTouchActionAvailableOn(ReaderTouchAction.adjustBrightness, p),
          isFalse,
        );
        expect(
          isReaderTouchActionAvailableOn(
            ReaderTouchAction.adjustAudiobookVolume,
            p,
          ),
          isTrue,
        );
      }
    });

    test('shared and reader touch gesture domains are 100% pure Dart', () {
      for (final String dirPath in <String>[
        'lib/src/media/touch_gestures',
        'lib/src/reader/touch_gestures',
      ]) {
        final Directory dir = Directory(dirPath);
        expect(dir.existsSync(), isTrue, reason: dirPath);
        for (final File file in dir.listSync().whereType<File>().where(
          (File f) => f.path.endsWith('.dart'),
        )) {
          final String src = file.readAsStringSync();
          // Skip comments when checking forbidden platform references; also
          // skip swipe_lookup_tokens.dart because fushi_dictionary transitively
          // imports dart:ui at runtime (not exported from the pure-Dart barrel).
          final String codeOnly = src
              .replaceAll(RegExp(r'///?.*'), '')
              .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '');
          expect(
            codeOnly,
            isNot(contains('package:flutter/')),
            reason: file.path,
          );
          expect(
            codeOnly,
            isNot(contains("import 'dart:ui'")),
            reason: file.path,
          );
          expect(
            codeOnly,
            isNot(contains("import 'dart:io'")),
            reason: file.path,
          );
          expect(
            codeOnly,
            isNot(contains('Platform.isIOS')),
            reason: file.path,
          );
        }
      }
    });
  });
}

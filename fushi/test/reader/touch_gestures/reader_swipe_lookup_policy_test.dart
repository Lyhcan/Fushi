import 'package:fushi/src/reader/touch_gestures/reader_touch_gestures.dart';
import 'package:test/test.dart';

void main() {
  group('SwipeLookupSettings R4a params', () {
    test('defaults preserve backward compatibility', () {
      final SwipeLookupSettings s = SwipeLookupSettings.fromParams(
        const <String, Object?>{},
      );
      expect(s.offscreenSource, SwipeLookupOffscreenSource.smartByAudioState);
      expect(s.autoScrollOnPeek, isFalse);
      expect(
        s.floatingStripPosition,
        SwipeLookupFloatingStripPosition.upperThird,
      );
      expect(s.fallbackToVisibleSentence, isTrue);
    });

    test('parses valid wire values and falls back on unknown values', () {
      final SwipeLookupSettings parsed =
          SwipeLookupSettings.fromParams(const <String, Object?>{
            TouchParamKeys.offscreenSource: 'always_under_finger',
            TouchParamKeys.autoScrollOnPeek: true,
            TouchParamKeys.floatingStripPosition: 'bottom',
          });
      expect(
        parsed.offscreenSource,
        SwipeLookupOffscreenSource.alwaysUnderFinger,
      );
      expect(parsed.autoScrollOnPeek, isTrue);
      expect(
        parsed.floatingStripPosition,
        SwipeLookupFloatingStripPosition.bottom,
      );

      final SwipeLookupSettings fallback =
          SwipeLookupSettings.fromParams(const <String, Object?>{
            TouchParamKeys.offscreenSource: 'unknown_value',
            TouchParamKeys.autoScrollOnPeek: 'not_bool',
            TouchParamKeys.floatingStripPosition: 'invalid_pos',
          });
      expect(
        fallback.offscreenSource,
        SwipeLookupOffscreenSource.smartByAudioState,
      );
      expect(fallback.autoScrollOnPeek, isFalse);
      expect(
        fallback.floatingStripPosition,
        SwipeLookupFloatingStripPosition.upperThird,
      );
    });
  });

  group('resolveReaderSwipeLookupInitialTarget', () {
    test('smartByAudioState respects visibility and playback state', () {
      const SwipeLookupSettings s = SwipeLookupSettings();
      expect(
        resolveReaderSwipeLookupInitialTarget(
          hasAudiobook: true,
          isAudioPlaying: true,
          hasLookupableAudioCue: true,
          audioCueVisibleInViewport: true,
          isLyricsMode: false,
          settings: s,
        ),
        ReaderSwipeLookupInitialTarget.audiobookInline,
      );
      expect(
        resolveReaderSwipeLookupInitialTarget(
          hasAudiobook: true,
          isAudioPlaying: true,
          hasLookupableAudioCue: true,
          audioCueVisibleInViewport: false,
          isLyricsMode: false,
          settings: s,
        ),
        ReaderSwipeLookupInitialTarget.audiobookFloatingStrip,
      );
      expect(
        resolveReaderSwipeLookupInitialTarget(
          hasAudiobook: true,
          isAudioPlaying: false,
          hasLookupableAudioCue: true,
          audioCueVisibleInViewport: false,
          isLyricsMode: false,
          settings: s,
        ),
        ReaderSwipeLookupInitialTarget.visibleSentenceUnderFinger,
      );
    });

    test('alwaysAudiobook and alwaysUnderFinger override audio state', () {
      const SwipeLookupSettings alwaysAudio = SwipeLookupSettings(
        offscreenSource: SwipeLookupOffscreenSource.alwaysAudiobook,
      );
      expect(
        resolveReaderSwipeLookupInitialTarget(
          hasAudiobook: true,
          isAudioPlaying: false,
          hasLookupableAudioCue: true,
          audioCueVisibleInViewport: false,
          isLyricsMode: false,
          settings: alwaysAudio,
        ),
        ReaderSwipeLookupInitialTarget.audiobookFloatingStrip,
      );

      const SwipeLookupSettings alwaysFinger = SwipeLookupSettings(
        offscreenSource: SwipeLookupOffscreenSource.alwaysUnderFinger,
      );
      expect(
        resolveReaderSwipeLookupInitialTarget(
          hasAudiobook: true,
          isAudioPlaying: true,
          hasLookupableAudioCue: true,
          audioCueVisibleInViewport: true,
          isLyricsMode: false,
          settings: alwaysFinger,
        ),
        ReaderSwipeLookupInitialTarget.visibleSentenceUnderFinger,
      );
    });

    test('no audiobook obeys fallbackToVisibleSentence', () {
      expect(
        resolveReaderSwipeLookupInitialTarget(
          hasAudiobook: false,
          isAudioPlaying: false,
          hasLookupableAudioCue: false,
          audioCueVisibleInViewport: false,
          isLyricsMode: false,
          settings: const SwipeLookupSettings(fallbackToVisibleSentence: true),
        ),
        ReaderSwipeLookupInitialTarget.visibleSentenceUnderFinger,
      );
      expect(
        resolveReaderSwipeLookupInitialTarget(
          hasAudiobook: false,
          isAudioPlaying: false,
          hasLookupableAudioCue: false,
          audioCueVisibleInViewport: false,
          isLyricsMode: false,
          settings: const SwipeLookupSettings(fallbackToVisibleSentence: false),
        ),
        ReaderSwipeLookupInitialTarget.none,
      );
    });

    test('Lyrics mode only targets audiobook cues', () {
      const SwipeLookupSettings s = SwipeLookupSettings(
        offscreenSource: SwipeLookupOffscreenSource.alwaysUnderFinger,
      );
      expect(
        resolveReaderSwipeLookupInitialTarget(
          hasAudiobook: true,
          isAudioPlaying: false,
          hasLookupableAudioCue: true,
          audioCueVisibleInViewport: false,
          isLyricsMode: true,
          settings: s,
        ),
        ReaderSwipeLookupInitialTarget.audiobookFloatingStrip,
      );
      expect(
        resolveReaderSwipeLookupInitialTarget(
          hasAudiobook: true,
          isAudioPlaying: true,
          hasLookupableAudioCue: true,
          audioCueVisibleInViewport: true,
          isLyricsMode: true,
          settings: s,
        ),
        ReaderSwipeLookupInitialTarget.audiobookInline,
      );
      expect(
        resolveReaderSwipeLookupInitialTarget(
          hasAudiobook: false,
          isAudioPlaying: false,
          hasLookupableAudioCue: false,
          audioCueVisibleInViewport: false,
          isLyricsMode: true,
          settings: s,
        ),
        ReaderSwipeLookupInitialTarget.none,
      );
    });
  });

  group('shouldAutoScrollOnPeek', () {
    test('never scrolls across chapters or in seek mode', () {
      const SwipeLookupSettings peekOn = SwipeLookupSettings(
        edgeNavigationMode: SwipeLookupEdgeNavigationMode.peek,
        autoScrollOnPeek: true,
      );
      expect(
        shouldAutoScrollOnPeek(settings: peekOn, isSameChapter: true),
        isTrue,
      );
      expect(
        shouldAutoScrollOnPeek(settings: peekOn, isSameChapter: false),
        isFalse,
      );

      const SwipeLookupSettings seekOn = SwipeLookupSettings(
        edgeNavigationMode: SwipeLookupEdgeNavigationMode.seek,
        autoScrollOnPeek: true,
      );
      expect(
        shouldAutoScrollOnPeek(settings: seekOn, isSameChapter: true),
        isFalse,
      );

      const SwipeLookupSettings peekOff = SwipeLookupSettings(
        edgeNavigationMode: SwipeLookupEdgeNavigationMode.peek,
        autoScrollOnPeek: false,
      );
      expect(
        shouldAutoScrollOnPeek(settings: peekOff, isSameChapter: true),
        isFalse,
      );

      const SwipeLookupSettings edgeNavOffScrollOn = SwipeLookupSettings(
        edgeNavigation: false,
        edgeNavigationMode: SwipeLookupEdgeNavigationMode.seek,
        autoScrollOnPeek: true,
      );
      expect(
        shouldAutoScrollOnPeek(
          settings: edgeNavOffScrollOn,
          isSameChapter: true,
        ),
        isTrue,
      );
      expect(
        shouldAutoScrollOnPeek(
          settings: edgeNavOffScrollOn,
          isSameChapter: false,
        ),
        isFalse,
      );
    });
  });

  group('shouldAutoScrollOnInitialPeek', () {
    test('scrolls inline only for same-chapter off-screen peek targets', () {
      const SwipeLookupSettings peekOn = SwipeLookupSettings(
        edgeNavigationMode: SwipeLookupEdgeNavigationMode.peek,
        autoScrollOnPeek: true,
      );
      expect(
        shouldAutoScrollOnInitialPeek(
          settings: peekOn,
          initialTarget: ReaderSwipeLookupInitialTarget.audiobookFloatingStrip,
          isSameChapter: true,
        ),
        isTrue,
      );
      expect(
        shouldAutoScrollOnInitialPeek(
          settings: peekOn,
          initialTarget: ReaderSwipeLookupInitialTarget.audiobookFloatingStrip,
          isSameChapter: false,
        ),
        isFalse,
      );

      // Never auto-scroll when target is already inline, under finger, or none.
      for (final ReaderSwipeLookupInitialTarget nonStrip
          in const <ReaderSwipeLookupInitialTarget>[
            ReaderSwipeLookupInitialTarget.audiobookInline,
            ReaderSwipeLookupInitialTarget.visibleSentenceUnderFinger,
            ReaderSwipeLookupInitialTarget.none,
          ]) {
        expect(
          shouldAutoScrollOnInitialPeek(
            settings: peekOn,
            initialTarget: nonStrip,
            isSameChapter: true,
          ),
          isFalse,
          reason: nonStrip.name,
        );
      }

      // Never auto-scroll when autoScrollOnPeek is off or edge mode is seek.
      const SwipeLookupSettings peekOff = SwipeLookupSettings(
        edgeNavigationMode: SwipeLookupEdgeNavigationMode.peek,
        autoScrollOnPeek: false,
      );
      expect(
        shouldAutoScrollOnInitialPeek(
          settings: peekOff,
          initialTarget: ReaderSwipeLookupInitialTarget.audiobookFloatingStrip,
          isSameChapter: true,
        ),
        isFalse,
      );
      const SwipeLookupSettings seekOn = SwipeLookupSettings(
        edgeNavigationMode: SwipeLookupEdgeNavigationMode.seek,
        autoScrollOnPeek: true,
      );
      expect(
        shouldAutoScrollOnInitialPeek(
          settings: seekOn,
          initialTarget: ReaderSwipeLookupInitialTarget.audiobookFloatingStrip,
          isSameChapter: true,
        ),
        isFalse,
      );

      // When edgeNavigation is off, there is no Seek mode so peek auto-scroll works.
      const SwipeLookupSettings edgeNavOff = SwipeLookupSettings(
        edgeNavigation: false,
        edgeNavigationMode: SwipeLookupEdgeNavigationMode.seek,
        autoScrollOnPeek: true,
      );
      expect(
        shouldAutoScrollOnInitialPeek(
          settings: edgeNavOff,
          initialTarget: ReaderSwipeLookupInitialTarget.audiobookFloatingStrip,
          isSameChapter: true,
        ),
        isTrue,
      );
    });
  });
}

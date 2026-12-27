/// Pure-Dart target selection and peek auto-scroll policies for Reader
/// Swipe-to-Lookup (Phase R4a).
///
/// 100% pure Dart — no Flutter, `dart:ui`, `dart:io`, or `Platform.isIOS`.
library;

import 'package:fushi/src/media/touch_gestures/swipe_lookup_physics.dart';
import 'package:fushi/src/media/touch_gestures/touch_gesture_types.dart';

/// Initial sentence source chosen when a Reader Swipe-to-Lookup drag starts.
enum ReaderSwipeLookupInitialTarget {
  /// Highlight the synchronized audiobook cue directly inside the WebView.
  audiobookInline,

  /// Display the synchronized audiobook cue in the Flutter floating mini-strip.
  audiobookFloatingStrip,

  /// Target the visible sentence directly under the finger in the EPUB text.
  visibleSentenceUnderFinger,

  /// No valid target can be resolved under the current mode and settings.
  none,
}

/// Resolves where a Reader Swipe-to-Lookup session should start.
///
/// - In **Lyrics mode**, only synchronized audiobook cues exist; off-screen
///   or out-of-window cues fall back cleanly to [audiobookFloatingStrip].
/// - Without an active/lookupable audiobook cue, respects
///   `settings.fallbackToVisibleSentence`.
/// - With a lookupable audiobook cue in EPUB, honors
///   `settings.offscreenSource`:
///   - `smartByAudioState` (default): inline if visible, floating strip if
///     playing off-screen, visible sentence under finger if paused off-screen.
///   - `alwaysAudiobook`: inline if visible, floating strip if off-screen.
///   - `alwaysUnderFinger`: always targets the visible sentence under finger.
ReaderSwipeLookupInitialTarget resolveReaderSwipeLookupInitialTarget({
  required bool hasAudiobook,
  required bool isAudioPlaying,
  required bool hasLookupableAudioCue,
  required bool audioCueVisibleInViewport,
  required bool isLyricsMode,
  required SwipeLookupSettings settings,
}) {
  if (isLyricsMode) {
    if (!hasAudiobook || !hasLookupableAudioCue) {
      return ReaderSwipeLookupInitialTarget.none;
    }
    return audioCueVisibleInViewport
        ? ReaderSwipeLookupInitialTarget.audiobookInline
        : ReaderSwipeLookupInitialTarget.audiobookFloatingStrip;
  }

  if (!hasAudiobook || !hasLookupableAudioCue) {
    return settings.fallbackToVisibleSentence
        ? ReaderSwipeLookupInitialTarget.visibleSentenceUnderFinger
        : ReaderSwipeLookupInitialTarget.none;
  }

  switch (settings.offscreenSource) {
    case SwipeLookupOffscreenSource.alwaysUnderFinger:
      return ReaderSwipeLookupInitialTarget.visibleSentenceUnderFinger;
    case SwipeLookupOffscreenSource.alwaysAudiobook:
      return audioCueVisibleInViewport
          ? ReaderSwipeLookupInitialTarget.audiobookInline
          : ReaderSwipeLookupInitialTarget.audiobookFloatingStrip;
    case SwipeLookupOffscreenSource.smartByAudioState:
      if (audioCueVisibleInViewport) {
        return ReaderSwipeLookupInitialTarget.audiobookInline;
      }
      if (isAudioPlaying) {
        return ReaderSwipeLookupInitialTarget.audiobookFloatingStrip;
      }
      return settings.fallbackToVisibleSentence
          ? ReaderSwipeLookupInitialTarget.visibleSentenceUnderFinger
          : ReaderSwipeLookupInitialTarget.audiobookFloatingStrip;
  }
}

/// Whether `peek` edge navigation should smoothly scroll the book to reveal an
/// off-screen sentence.
///
/// Always `false` across chapter boundaries (never switch chapters mid-drag)
/// and always `false` when edge navigation is enabled in `seek` mode.
bool shouldAutoScrollOnPeek({
  required SwipeLookupSettings settings,
  required bool isSameChapter,
}) =>
    (!settings.edgeNavigation ||
        settings.edgeNavigationMode == SwipeLookupEdgeNavigationMode.peek) &&
    settings.autoScrollOnPeek &&
    isSameChapter;

/// Whether initial entry into an off-screen audiobook sentence should smoothly
/// scroll within the same chapter to highlight it directly in the book text
/// instead of opening the floating mini-strip.
bool shouldAutoScrollOnInitialPeek({
  required SwipeLookupSettings settings,
  required ReaderSwipeLookupInitialTarget initialTarget,
  required bool isSameChapter,
}) =>
    initialTarget == ReaderSwipeLookupInitialTarget.audiobookFloatingStrip &&
    shouldAutoScrollOnPeek(settings: settings, isSameChapter: isSameChapter);

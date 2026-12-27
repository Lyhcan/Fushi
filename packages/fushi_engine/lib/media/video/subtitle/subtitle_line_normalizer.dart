import 'package:characters/characters.dart';
import 'package:fushi_audio/fushi_audio_core.dart'
    show SubtitleMarkup, SubtitleSpan;

/// Newline normalization strategy for subtitle cues that do not pass through
/// `SrtParser` / `VttParser` / `AssParser`.
enum SubtitleNewlineMode {
  /// Reflows artificial line wraps (e.g. YouTube captions) into continuous text
  /// using `' '` for space-delimited languages (or `''` between CJK/kana
  /// characters without inter-word spaces), while preserving explicit dialogue
  /// breaks (lines starting with `- `, `– `, `— `, `― `, or `>> `).
  reflowWithDialogueBreaks,

  /// Preserves every non-empty author/user line break using the canonical Fushi
  /// `SrtParser` contract (`' '` separator in [plainText] + grapheme index in
  /// [lineBreakGraphemes]).
  preserveAllBreaks,
}

/// Canonical normalized subtitle text matching `SubtitleMarkup`'s contract:
/// [plainText] contains no raw newline characters, and [lineBreakGraphemes]
/// holds the ascending grapheme indices of separator `' '` characters consumed
/// by the video overlay when starting a new visual line.
typedef NormalizedSubtitleLines = ({
  String plainText,
  List<int> lineBreakGraphemes,
});

final RegExp _lineBreakSplitRe = RegExp(r'\r\n|\r|\n|\u2028|\u2029');
final RegExp _dialogueMarkerRe = RegExp(r'^(?:[-–—―]|>>)\s+\S');

/// Normalizes line breaks in [raw] according to [mode].
NormalizedSubtitleLines normalizeSubtitleLines(
  String raw, {
  required SubtitleNewlineMode mode,
}) {
  if (!_containsLineBreak(raw)) {
    return (plainText: raw.trim(), lineBreakGraphemes: const <int>[]);
  }

  final List<String> lines = <String>[];
  for (final String part in raw.split(_lineBreakSplitRe)) {
    final String trimmed = part.trim();
    if (trimmed.isNotEmpty) {
      lines.add(trimmed);
    }
  }
  if (lines.isEmpty) {
    return (plainText: '', lineBreakGraphemes: const <int>[]);
  }
  if (lines.length == 1) {
    return (plainText: lines.single, lineBreakGraphemes: const <int>[]);
  }

  final StringBuffer buffer = StringBuffer(lines.first);
  final List<int> breaks = <int>[];
  int graphemeCount = lines.first.characters.length;

  for (int i = 1; i < lines.length; i++) {
    final String prev = lines[i - 1];
    final String next = lines[i];
    final bool preserveBreak =
        mode == SubtitleNewlineMode.preserveAllBreaks ||
        _startsWithDialogueMarker(next);
    if (preserveBreak) {
      breaks.add(graphemeCount);
      buffer.write(' ');
      graphemeCount += 1;
    } else if (!_isCjkNoSpaceBoundary(prev, next)) {
      buffer.write(' ');
      graphemeCount += 1;
    }
    buffer.write(next);
    graphemeCount += next.characters.length;
  }

  return (
    plainText: buffer.toString(),
    lineBreakGraphemes: breaks.isEmpty
        ? const <int>[]
        : List<int>.unmodifiable(breaks),
  );
}

/// Builds a minimal [SubtitleMarkup] carrying [normalized.lineBreakGraphemes],
/// or returns `null` when there are no explicit breaks to record.
SubtitleMarkup? subtitleMarkupForLineBreaks(
  NormalizedSubtitleLines normalized,
) {
  if (normalized.lineBreakGraphemes.isEmpty) return null;
  return SubtitleMarkup(
    plainText: normalized.plainText,
    spans: const <SubtitleSpan>[],
    lineBreakGraphemes: List<int>.unmodifiable(normalized.lineBreakGraphemes),
  );
}

bool _containsLineBreak(String text) =>
    text.contains('\n') ||
    text.contains('\r') ||
    text.contains('\u2028') ||
    text.contains('\u2029');

bool _startsWithDialogueMarker(String line) => _dialogueMarkerRe.hasMatch(line);

bool _isCjkNoSpaceBoundary(String prev, String next) {
  final int prevRune = prev.runes.last;
  final int nextRune = next.runes.first;
  return _isCjkNoSpaceRune(prevRune) && _isCjkNoSpaceRune(nextRune);
}

/// CJK/kana/punctuation ranges that do not use ASCII spaces between words.
/// Korean Hangul (`U+1100..U+11FF`, `U+3130..U+318F`, `U+AC00..U+D7A3`) is
/// intentionally excluded because Korean separates words with spaces.
bool _isCjkNoSpaceRune(int c) =>
    (c >= 0x2E80 && c <= 0x2EFF) || // CJK Radicals Supplement
    (c >= 0x2F00 && c <= 0x2FDF) || // Kangxi Radicals
    (c >= 0x3001 && c <= 0x303F) || // CJK Symbols & Punctuation (no U+3000)
    (c >= 0x3040 && c <= 0x309F) || // Hiragana
    (c >= 0x30A0 && c <= 0x30FF) || // Katakana
    (c >= 0x31F0 && c <= 0x31FF) || // Katakana Phonetic Extensions
    (c >= 0x3400 && c <= 0x4DBF) || // CJK Unified Ideographs Extension A
    (c >= 0x4E00 && c <= 0x9FFF) || // CJK Unified Ideographs
    (c >= 0xF900 && c <= 0xFAFF) || // CJK Compatibility Ideographs
    (c >= 0xFE30 && c <= 0xFE4F) || // CJK Compatibility Forms
    (c >= 0xFF01 && c <= 0xFF60) || // Fullwidth forms/punctuation
    (c >= 0xFF61 && c <= 0xFF9F) || // Halfwidth CJK punctuation & Katakana
    (c >= 0x20000 && c <= 0x3FFFF); // CJK Unified Ideographs Extension B+

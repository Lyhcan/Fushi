import 'package:characters/characters.dart';
import 'package:fushi_dictionary/fushi_dictionary.dart';
import 'package:meta/meta.dart';

import 'package:fushi/src/lookup/latin_word_lookup.dart'
    show LookupMatchedUnits;
import 'package:fushi/src/media/video/subtitle_word_sweep.dart';

/// A single lookupable word stop for Phase G4 Swipe-to-Lookup.
///
/// Indices are grapheme cluster offsets in the source sentence (matching
/// `SubtitleCharHit.graphemeIndex` and `subtitleLookupSpan`).
@immutable
class SwipeLookupToken {
  const SwipeLookupToken({
    required this.graphemeStart,
    required this.graphemeEnd,
    required this.text,
  });

  final int graphemeStart;
  final int graphemeEnd;
  final String text;

  @override
  bool operator ==(Object other) =>
      other is SwipeLookupToken &&
      other.graphemeStart == graphemeStart &&
      other.graphemeEnd == graphemeEnd &&
      other.text == text;

  @override
  int get hashCode => Object.hash(graphemeStart, graphemeEnd, text);

  @override
  String toString() =>
      'SwipeLookupToken($graphemeStart..$graphemeEnd, "$text")';
}

final RegExp _spaceDelimitedLetterRegExp = RegExp(
  r'^[\p{Script=Latin}\p{Script=Cyrillic}\p{Script=Greek}'
  r'\p{Script=Arabic}\p{Script=Hebrew}\p{Script=Armenian}'
  r'\p{Script=Georgian}]',
  unicode: true,
);

final RegExp _digitRegExp = RegExp(r'^\p{N}', unicode: true);
final RegExp _anyLetterRegExp = RegExp(r'^\p{L}', unicode: true);
final RegExp _anyWordCharRegExp = RegExp(r'[\p{L}\p{N}]', unicode: true);

const int _kMaxHyphenProbeGraphemes = 64;

bool _isSpaceDelimitedLetter(String grapheme) =>
    grapheme.isNotEmpty && _spaceDelimitedLetterRegExp.hasMatch(grapheme);

bool _isDigitGrapheme(String grapheme) =>
    grapheme.isNotEmpty && _digitRegExp.hasMatch(grapheme);

bool _isSpaceDelimitedWordChar(String grapheme) =>
    _isSpaceDelimitedLetter(grapheme) || _isDigitGrapheme(grapheme);

bool _isNonSpaceDelimitedLetter(String grapheme) =>
    grapheme.isNotEmpty &&
    _anyLetterRegExp.hasMatch(grapheme) &&
    !_isSpaceDelimitedLetter(grapheme);

bool _isInternalApostrophe(String grapheme) =>
    grapheme == "'" || grapheme == '\u2019';

bool _isInternalHyphen(String grapheme) =>
    grapheme == '-' || grapheme == '\u2010';

bool _isNumericSeparator(String grapheme) =>
    grapheme == '.' || grapheme == ',' || grapheme == '/' || grapheme == ':';

int _defaultDictMatchedUnits(String text) {
  if (!FushiDicts.isInitialized || text.isEmpty) return 0;
  return FushiDicts.instance.matchedLength(text);
}

/// Tokenizes [sentence] into lookupable word stops without stopping on spaces,
/// standalone punctuation, or symbols.
///
/// - **English & space-delimited scripts**: preserves contractions (`don't`,
///   `he's`, `I'll`, `o'clock`), keeps numbers intact (`3.14`, `1,000`, `24/7`,
///   `90s`), strips outer quotes/punctuation (`'hello'`), and merges hyphenated
///   compounds (`pineapple-less`, `well-known`) **only** when the dictionary
///   recognizes the compound; otherwise emits each segment cleanly skipping `-`.
/// - **Japanese / CJK & non-space-delimited scripts**: delegates to
///   [buildSubtitleSweepTokens] (`fushidicts` longest match — zero
///   morphological tokenizers) and drops pure whitespace/punctuation tokens.
List<SwipeLookupToken> buildSwipeLookupTokens(
  String sentence, {
  SubtitleSweepTokenizer? cjkTokenize,
  LookupMatchedUnits? dictMatchedUnits,
}) {
  if (sentence.isEmpty) return const <SwipeLookupToken>[];
  final List<String> graphemes = sentence.characters.toList(growable: false);
  final LookupMatchedUnits probe = dictMatchedUnits ?? _defaultDictMatchedUnits;
  final List<SwipeLookupToken> out = <SwipeLookupToken>[];

  int readSpaceDelimitedSegmentEnd(int start) {
    int i = start;
    while (i < graphemes.length) {
      final String g = graphemes[i];
      if (_isSpaceDelimitedWordChar(g)) {
        i++;
        continue;
      }
      if (_isInternalApostrophe(g) &&
          i > start &&
          i + 1 < graphemes.length &&
          _isSpaceDelimitedLetter(graphemes[i - 1]) &&
          _isSpaceDelimitedLetter(graphemes[i + 1])) {
        i++;
        continue;
      }
      if (_isNumericSeparator(g) &&
          i > start &&
          i + 1 < graphemes.length &&
          _isDigitGrapheme(graphemes[i - 1]) &&
          _isDigitGrapheme(graphemes[i + 1])) {
        i++;
        continue;
      }
      break;
    }
    return i;
  }

  int i = 0;
  while (i < graphemes.length) {
    final String g = graphemes[i];

    // 1. Space-delimited words, contractions, numbers, and hyphenated chains.
    if (_isSpaceDelimitedWordChar(g)) {
      final List<({int start, int end})> segments = <({int start, int end})>[];
      int segStart = i;
      while (true) {
        final int segEnd = readSpaceDelimitedSegmentEnd(segStart);
        if (segEnd <= segStart) break;
        segments.add((start: segStart, end: segEnd));
        if (segEnd + 1 < graphemes.length &&
            _isInternalHyphen(graphemes[segEnd]) &&
            _isSpaceDelimitedWordChar(graphemes[segEnd + 1])) {
          segStart = segEnd + 1;
          continue;
        }
        break;
      }

      if (segments.length == 1) {
        final ({int start, int end}) seg = segments.first;
        out.add(
          SwipeLookupToken(
            graphemeStart: seg.start,
            graphemeEnd: seg.end,
            text: graphemes.sublist(seg.start, seg.end).join(),
          ),
        );
      } else {
        int s = 0;
        while (s < segments.length) {
          final int startG = segments[s].start;
          final int windowEnd = (startG + _kMaxHyphenProbeGraphemes).clamp(
            startG,
            graphemes.length,
          );
          final String probeText = graphemes.sublist(startG, windowEnd).join();
          final int matchedUnits = probe(probeText);

          // Find the longest hyphen-joined span covered by dictionary match.
          int mergedThrough = s;
          if (matchedUnits > 0) {
            for (int k = segments.length - 1; k > s; k--) {
              final int spanUnits = graphemes
                  .sublist(startG, segments[k].end)
                  .join()
                  .length;
              if (matchedUnits >= spanUnits) {
                mergedThrough = k;
                break;
              }
            }
          }

          final int endG = segments[mergedThrough].end;
          out.add(
            SwipeLookupToken(
              graphemeStart: startG,
              graphemeEnd: endG,
              text: graphemes.sublist(startG, endG).join(),
            ),
          );
          s = mergedThrough + 1;
        }
      }
      i = segments.last.end;
      continue;
    }

    // 2. Non-space-delimited scripts (Japanese / CJK / Thai / etc.).
    if (_isNonSpaceDelimitedLetter(g)) {
      final int runStart = i;
      int runEnd = i + 1;
      while (runEnd < graphemes.length) {
        final String cur = graphemes[runEnd];
        if (cur.trim().isEmpty || _isSpaceDelimitedWordChar(cur)) break;
        if (!_isNonSpaceDelimitedLetter(cur)) break;
        runEnd++;
      }
      final String runText = graphemes.sublist(runStart, runEnd).join();
      final List<SubtitleSweepToken> sweepTokens = buildSubtitleSweepTokens(
        runText,
        tokenize: cjkTokenize,
      );
      for (final SubtitleSweepToken token in sweepTokens) {
        if (!_anyWordCharRegExp.hasMatch(token.word)) continue;
        out.add(
          SwipeLookupToken(
            graphemeStart: runStart + token.graphemeStart,
            graphemeEnd: runStart + token.graphemeEnd,
            text: token.word,
          ),
        );
      }
      i = runEnd;
      continue;
    }

    // 3. Standalone whitespace, punctuation, or symbols: skip cleanly.
    i++;
  }

  return out;
}

/// Fast check whether [text] contains at least one lookupable letter or digit.
bool hasSwipeLookupableText(String text) =>
    text.isNotEmpty && _anyWordCharRegExp.hasMatch(text);

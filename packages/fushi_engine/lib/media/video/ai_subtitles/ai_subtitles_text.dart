/// Pure Dart CJK-aware text segmentation, 3 free cue-break modes (`provider`,
/// `speech`, `words`), `.srt`/`.vtt` export, and Windows-safe `MAX_PATH`
/// filename sanitization for AI STT subtitles.
///
/// Faithfully ports Harbor's `text.ts`, `formats.ts`, and `storage.rs` path
/// budgeting logic. Hangul is intentionally excluded from [_kUnspaced] because
/// Korean uses spaces between words.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:characters/characters.dart';
import 'package:crypto/crypto.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_config.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_merger.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_transcript.dart';

/// Warning emitted when word timestamps are unavailable and cue boundaries are
/// proportionally interpolated within the original segment.
const String kAiEstimatedTimingWarning =
    'Word timestamps are unavailable for some text. Subtitle boundaries were '
    'estimated within the original segment to respect the word limit.';

/// Safe full-path UTF-16 budget leaving headroom below Windows `MAX_PATH` (260).
const int kAiSafeMaxFullPathUtf16 = 235;

/// UTF-16 length of `.tmp.<12hex>` sibling temp files used in atomic writes.
const int kAiTempFileNameUtf16Len = 17;

final RegExp _kUnspaced = RegExp(
  r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Thai}\p{Script=Lao}\p{Script=Khmer}\p{Script=Myanmar}]',
  unicode: true,
);
final RegExp _kOpening = RegExp(r'[（［｛〈《「『【〔“‘(\[]$', unicode: true);
final RegExp _kOpeningTrailing = RegExp(r'[（［｛〈《「『【〔“‘(\[]+$', unicode: true);
final RegExp _kCjkOpening = RegExp(r'[（［｛〈《「『【〔]$', unicode: true);
final RegExp _kClosing = RegExp(
  r'^[、。，．！？；：）》」』】〕］｝”’!?.,;:)\]]',
  unicode: true,
);
final RegExp _kCjkClosing = RegExp(r'^[、。，．！？；：）》」』】〕］｝]', unicode: true);
final RegExp _kPunctuation = RegExp(r'^[\p{P}\p{Z}\s]+$', unicode: true);
final RegExp _kWestern = RegExp(
  r"""^[\p{Script=Latin}\p{N}\p{M}]+(?:['’.,-][\p{Script=Latin}\p{N}\p{M}]+)*['’.,-]?$""",
  unicode: true,
);
final RegExp _kWesternChar = RegExp(
  r'^[\p{Script=Latin}\p{N}\p{M}]+$',
  unicode: true,
);
final RegExp _kWesternConnector = RegExp(r"""^[’'.,-]$""", unicode: true);
final RegExp _kSentenceEnd = RegExp(
  r"""[.!?…。！？]+["'”’»)\]」』）】〉》〕］｝]*$""",
  unicode: true,
);
final RegExp _kClauseEnd = RegExp(
  r"""[,;:，、；：]["'”’»)\]」』）】〉》〕］｝]*$""",
  unicode: true,
);
final RegExp _kAbbreviation = RegExp(
  r'^(?:(?:mr|mrs|ms|dr|sr|sra|st|vs|etc|prof|jr|no)\.|(?:\p{L}\.)+)$',
  unicode: true,
  caseSensitive: false,
);
final RegExp _kWhitespaceSplit = RegExp(r'\s+', unicode: true);
final RegExp _kWhitespaceOnly = RegExp(r'^\s+$', unicode: true);
final RegExp _kSpacedTokens = RegExp(r'\s+|\S+', unicode: true);
final RegExp _kInvalidFilenameChars = RegExp(
  r'[\u0000-\u001F\u007F<>:"/\\|?*]',
);

const Set<String> _kWindowsReservedStems = <String>{
  'CON',
  'PRN',
  'AUX',
  'NUL',
  'COM1',
  'COM2',
  'COM3',
  'COM4',
  'COM5',
  'COM6',
  'COM7',
  'COM8',
  'COM9',
  'LPT1',
  'LPT2',
  'LPT3',
  'LPT4',
  'LPT5',
  'LPT6',
  'LPT7',
  'LPT8',
  'LPT9',
};

/// Raised when formatting cannot produce valid cues from a transcript.
class AiSubtitleFormatException implements Exception {
  const AiSubtitleFormatException(this.message);

  final String message;

  @override
  String toString() => 'AiSubtitleFormatException: $message';
}

/// Final formatted subtitle cue ready for rendering or `.srt`/`.vtt` export.
@immutable
class AiFormattedCue {
  const AiFormattedCue({
    required this.startSec,
    required this.endSec,
    required this.text,
  });

  final double startSec;
  final double endSec;
  final String text;

  int get startMs => (startSec * 1000.0).round();
  int get endMs => (endSec * 1000.0).round();

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AiFormattedCue &&
          other.startSec == startSec &&
          other.endSec == endSec &&
          other.text == text;

  @override
  int get hashCode => Object.hash(startSec, endSec, text);

  @override
  String toString() => 'AiFormattedCue($startSec-$endSec: $text)';
}

/// Options controlling local, zero-API cue formatting over cached transcripts.
@immutable
class AiFormatTranscriptOptions {
  const AiFormatTranscriptOptions({
    this.cueBreakMode = AiSubtitleCueBreakMode.provider,
    this.wordsPerLine = 12,
    this.maxLineLength = 8,
    this.wordTimestamps = true,
  });

  factory AiFormatTranscriptOptions.fromConfig(AiSubtitlesConfig config) {
    final AiSubtitlesConfig safe = config.clamped();
    return AiFormatTranscriptOptions(
      cueBreakMode: safe.cueBreakMode,
      wordsPerLine: safe.wordsPerLine,
      maxLineLength: safe.maxLineLength,
      wordTimestamps: safe.wordTimestamps,
    );
  }

  final AiSubtitleCueBreakMode cueBreakMode;
  final int wordsPerLine;
  final int maxLineLength;
  final bool wordTimestamps;
}

/// Splits [text] into logical units keeping Latin words and numbers intact
/// inside CJK/unspaced text while preserving Unicode grapheme clusters.
List<String> aiSubtitleTextUnits(String text) {
  final List<String> result = <String>[];
  final List<String> graphemes = text.characters.toList(growable: false);
  for (int i = 0; i < graphemes.length; i++) {
    final String segment = graphemes[i];
    final String? previous = result.isNotEmpty ? result.last : null;
    final String next = (i + 1 < graphemes.length) ? graphemes[i + 1] : '';
    final bool continuesWord =
        _kWesternChar.hasMatch(segment) ||
        (_kWesternConnector.hasMatch(segment) && _kWesternChar.hasMatch(next));
    if (continuesWord && previous != null && _kWestern.hasMatch(previous)) {
      result[result.length - 1] = previous + segment;
    } else {
      result.add(segment);
    }
  }
  return result;
}

/// Returns logical word/unit count excluding pure punctuation and whitespace.
int aiSubtitleTextSize(String text) {
  if (text.isEmpty || _kPunctuation.hasMatch(text)) return 0;
  if (!_kUnspaced.hasMatch(text)) {
    final String trimmed = text.trim();
    if (trimmed.isEmpty) return 0;
    return trimmed
        .split(_kWhitespaceSplit)
        .where((String w) => w.isNotEmpty)
        .length;
  }
  return aiSubtitleTextUnits(
    text,
  ).where((String unit) => !_kPunctuation.hasMatch(unit)).length;
}

/// Returns false when breaking between [previous] and [next] would orphan an
/// opening bracket (`「『（`) or leading closing punctuation (`。、！？』`).
bool canBreakAiSubtitleBetween(String previous, String next) =>
    !_kOpening.hasMatch(previous) && !_kClosing.hasMatch(next);

/// Joins timed words without spurious spaces in CJK/unspaced text while
/// preserving spaces in spaced scripts (including Hangul and Latin).
String joinAiTimedWords(Iterable<String> words) {
  final StringBuffer buffer = StringBuffer();
  for (final String next in words) {
    final String current = buffer.toString();
    final String lastGrapheme = current.isEmpty ? '' : current.characters.last;
    final String firstGrapheme = next.isEmpty ? '' : next.characters.first;
    final bool adjacent =
        _kCjkOpening.hasMatch(current) ||
        _kCjkClosing.hasMatch(next) ||
        _kUnspaced.hasMatch(lastGrapheme) ||
        _kUnspaced.hasMatch(firstGrapheme) ||
        (_kUnspaced.hasMatch(current) &&
            (_kClosing.hasMatch(next) || _kOpening.hasMatch(current)));
    if (current.isNotEmpty && !adjacent) {
      buffer.write(' ');
    }
    buffer.write(next);
  }
  return buffer.toString();
}

/// Wraps [text] onto multiple display lines without altering cue timestamps.
///
/// Setting [limit] to `<= 0` disables line wrapping.
String wrapAiSubtitleText(String text, int limit) {
  if (limit <= 0) return text;
  if (!_kUnspaced.hasMatch(text)) {
    final List<String> words = text.split(_kWhitespaceSplit);
    final List<String> lines = <String>[];
    for (int i = 0; i < words.length; i += limit) {
      final int end = math.min(i + limit, words.length);
      lines.add(words.sublist(i, end).join(' '));
    }
    return lines.join('\n');
  }
  return text
      .split('\n')
      .map((String paragraph) {
        final List<String> result = <String>[];
        String line = '';
        int size = 0;
        for (final String unit in aiSubtitleTextUnits(paragraph)) {
          final int weight = _kPunctuation.hasMatch(unit) ? 0 : 1;
          if (size >= limit && weight > 0 && !_kClosing.hasMatch(unit)) {
            final Match? openingMatch = _kOpeningTrailing.firstMatch(line);
            final String opening = openingMatch?.group(0) ?? '';
            final String finished = line
                .substring(0, line.length - opening.length)
                .trimRight();
            if (finished.isNotEmpty) result.add(finished);
            line = opening;
            size = 0;
          }
          if (line.isEmpty && _kWhitespaceOnly.hasMatch(unit)) continue;
          line += unit;
          size += weight;
        }
        if (line.trim().isNotEmpty) result.add(line.trimRight());
        return result.join('\n');
      })
      .join('\n');
}

/// Splits cue [text] using the same unit and punctuation rules as display
/// wrapping.
List<String> splitAiCueText(String text, int limit) {
  final int safeLimit = math.max(1, limit);
  final List<String> tokens = _kUnspaced.hasMatch(text)
      ? aiSubtitleTextUnits(text)
      : _kSpacedTokens
            .allMatches(text)
            .map((RegExpMatch m) => m.group(0)!)
            .toList(growable: false);
  final List<String> result = <String>[];
  String part = '';
  int size = 0;
  for (final String token in tokens) {
    final int weight = aiSubtitleTextSize(token);
    if (size > 0 &&
        ((size + weight > safeLimit &&
                canBreakAiSubtitleBetween(part.trimRight(), token)) ||
            (size >= safeLimit && _kOpening.hasMatch(token)))) {
      result.add(part.trim());
      part = '';
      size = 0;
    }
    part += token;
    size += weight;
  }
  if (part.trim().isNotEmpty) result.add(part.trim());
  return result;
}

/// Splits an overlong cue into pieces of at most [limit] units, preserving the
/// exact outer start/end timestamps and proportionally interpolating internal
/// boundaries (`>= 1 ms` per piece).
List<AiFormattedCue> limitAiCue(
  AiFormattedCue item,
  int limit,
  List<String> warnings,
) {
  final int safeLimit = math.max(1, limit);
  if (aiSubtitleTextSize(item.text) <= safeLimit) return <AiFormattedCue>[item];
  final List<String> parts = splitAiCueText(item.text, safeLimit);
  if (parts.length < 2) return <AiFormattedCue>[item];

  final int startMs = (item.startSec * 1000.0).round();
  final int endMs = (item.endSec * 1000.0).round();
  if (endMs - startMs < parts.length) {
    throw const AiSubtitleFormatException(
      'The word limit would create subtitles shorter than one millisecond. '
      'Increase Words per subtitle cue.',
    );
  }
  if (!warnings.contains(kAiEstimatedTimingWarning)) {
    warnings.add(kAiEstimatedTimingWarning);
  }
  final List<int> weights = <int>[
    for (final String part in parts) aiSubtitleTextSize(part),
  ];
  final int total = weights.fold<int>(0, (int a, int b) => a + b);
  int cursor = startMs;
  int used = 0;
  final List<AiFormattedCue> out = <AiFormattedCue>[];
  for (int i = 0; i < parts.length; i++) {
    used += weights[i];
    final double ratio = total > 0 ? used / total : (i + 1) / parts.length;
    final int next = (i == parts.length - 1)
        ? endMs
        : math.max(
            cursor + 1,
            math.min(
              endMs - (parts.length - i - 1),
              startMs + ((endMs - startMs) * ratio).round(),
            ),
          );
    out.add(
      AiFormattedCue(
        startSec: cursor / 1000.0,
        endSec: next / 1000.0,
        text: parts[i],
      ),
    );
    cursor = next;
  }
  return out;
}

class _TimelineItem {
  const _TimelineItem({required this.cue, required this.isWord});

  final AiFormattedCue cue;
  final bool isWord;
}

/// Formats an [AiMergedTranscript] locally with zero API calls using the
/// selected cue-break strategy (`provider`, `speech`, or `words`).
List<AiFormattedCue> formatAiTranscript(
  AiMergedTranscript transcript, {
  AiFormatTranscriptOptions options = const AiFormatTranscriptOptions(),
  List<String>? warnings,
}) {
  final List<String> warningList = warnings ?? <String>[];
  final int limit = options.wordsPerLine.clamp(1, 40);
  final int wrapLimit = options.maxLineLength.clamp(0, 40);

  if (options.cueBreakMode == AiSubtitleCueBreakMode.provider) {
    final List<AiTranscriptSegment> source = transcript.segments.isNotEmpty
        ? cleanAiTranscriptSegments(transcript.segments)
        : cleanAiTranscriptSegments(<AiTranscriptSegment>[
            for (final AiTimedWord w in transcript.words)
              AiTranscriptSegment(
                text: w.text,
                startSec: w.startSec,
                endSec: w.endSec,
              ),
          ]);
    if (source.isEmpty) {
      throw const AiSubtitleFormatException(
        'This model returned text without usable timestamps. Choose a '
        'timestamp-capable model.',
      );
    }
    return <AiFormattedCue>[
      for (final AiTranscriptSegment item in source)
        AiFormattedCue(
          startSec: item.startSec,
          endSec: item.endSec,
          text: wrapAiSubtitleText(item.text, wrapLimit),
        ),
    ];
  }

  final List<AiFormattedCue> segments = <AiFormattedCue>[];
  final bool useWords =
      (options.wordTimestamps || transcript.segments.isEmpty) &&
      transcript.words.isNotEmpty;

  if (useWords) {
    final List<_TimelineItem> group = <_TimelineItem>[];
    int size = 0;
    void flush() {
      if (group.isNotEmpty) {
        segments.add(
          AiFormattedCue(
            startSec: group.first.cue.startSec,
            endSec: group.last.cue.endSec,
            text: joinAiTimedWords(group.map((_TimelineItem g) => g.cue.text)),
          ),
        );
      }
      group.clear();
      size = 0;
    }

    List<AiTranscriptSegment> fallbacks;
    if (transcript.wordFallbacks != null) {
      fallbacks = transcript.wordFallbacks!;
    } else {
      final List<AiTimedWord> words = transcript.words;
      int cursor = 0;
      fallbacks = <AiTranscriptSegment>[];
      for (final AiTranscriptSegment seg in transcript.segments) {
        while (cursor < words.length && words[cursor].endSec <= seg.startSec) {
          cursor++;
        }
        if (cursor == words.length || words[cursor].startSec >= seg.endSec) {
          fallbacks.add(seg);
        }
      }
    }

    final List<_TimelineItem> timeline =
        <_TimelineItem>[
          for (final AiTimedWord word in transcript.words)
            for (final AiFormattedCue part in limitAiCue(
              AiFormattedCue(
                startSec: word.startSec,
                endSec: word.endSec,
                text: word.text,
              ),
              limit,
              warningList,
            ))
              _TimelineItem(cue: part, isWord: true),
          for (final AiTranscriptSegment seg in cleanAiTranscriptSegments(
            fallbacks,
          ))
            for (final AiFormattedCue part in limitAiCue(
              AiFormattedCue(
                startSec: seg.startSec,
                endSec: seg.endSec,
                text: seg.text,
              ),
              limit,
              warningList,
            ))
              _TimelineItem(cue: part, isWord: false),
        ]..sort((_TimelineItem a, _TimelineItem b) {
          final int byStart = a.cue.startSec.compareTo(b.cue.startSec);
          if (byStart != 0) return byStart;
          return a.cue.endSec.compareTo(b.cue.endSec);
        });

    final bool speech = options.cueBreakMode != AiSubtitleCueBreakMode.words;
    for (int i = 0; i < timeline.length; i++) {
      final _TimelineItem item = timeline[i];
      if (!item.isWord) {
        flush();
        segments.add(item.cue);
        continue;
      }
      final double gap = group.isNotEmpty
          ? item.cue.startSec - group.last.cue.endSec
          : 0.0;
      final int weight = aiSubtitleTextSize(item.cue.text);
      if (group.isNotEmpty &&
          canBreakAiSubtitleBetween(group.last.cue.text, item.cue.text) &&
          (size + weight > limit ||
              gap > 1.0 ||
              (speech && gap >= 0.35 && size * 2 >= limit))) {
        flush();
      }
      group.add(item);
      size += weight;
      if (!speech) continue;
      final String joined = joinAiTimedWords(
        group.map((_TimelineItem g) => g.cue.text),
      );
      final _TimelineItem? next = (i + 1 < timeline.length)
          ? timeline[i + 1]
          : null;
      if (next != null &&
          next.isWord &&
          !canBreakAiSubtitleBetween('', next.cue.text)) {
        continue;
      }
      final bool isSentenceEnd =
          _kSentenceEnd.hasMatch(joined) &&
          !_kAbbreviation.hasMatch(item.cue.text);
      final bool isClauseEnd =
          !_kSentenceEnd.hasMatch(joined) &&
          _kClauseEnd.hasMatch(joined) &&
          size >= limit * 0.6;
      if (isSentenceEnd || isClauseEnd) {
        flush();
      }
    }
    flush();
  } else {
    for (final AiTranscriptSegment seg in transcript.segments) {
      segments.addAll(
        limitAiCue(
          AiFormattedCue(
            startSec: seg.startSec,
            endSec: seg.endSec,
            text: seg.text,
          ),
          limit,
          warningList,
        ),
      );
    }
  }

  if (segments.isEmpty) {
    throw const AiSubtitleFormatException(
      'This model returned text without usable timestamps. Choose a '
      'timestamp-capable model.',
    );
  }

  final List<AiTranscriptSegment> cleaned =
      cleanAiTranscriptSegments(<AiTranscriptSegment>[
        for (final AiFormattedCue cue in segments)
          AiTranscriptSegment(
            text: cue.text,
            startSec: cue.startSec,
            endSec: cue.endSec,
          ),
      ]);
  if (cleaned.isEmpty) {
    throw const AiSubtitleFormatException(
      'This model returned text without usable timestamps. Choose a '
      'timestamp-capable model.',
    );
  }

  final List<AiFormattedCue> out = <AiFormattedCue>[];
  for (int i = 0; i < cleaned.length; i++) {
    final AiTranscriptSegment item = cleaned[i];
    final double end = (i + 1 < cleaned.length)
        ? math.min(
            item.endSec,
            math.max(item.startSec + 0.001, cleaned[i + 1].startSec),
          )
        : item.endSec;
    out.add(
      AiFormattedCue(
        startSec: item.startSec,
        endSec: end,
        text: wrapAiSubtitleText(item.text, wrapLimit),
      ),
    );
  }
  return out;
}

/// Formats [seconds] as `HH:MM:SS,mmm` (SRT) or `HH:MM:SS.mmm` (WebVTT).
String formatAiSubtitleTimestamp(double seconds, {bool vtt = false}) {
  final int safeMs = seconds.isFinite && seconds > 0
      ? (seconds * 1000.0).round()
      : 0;
  int ms = safeMs;
  final int hours = ms ~/ 3600000;
  ms %= 3600000;
  final int minutes = ms ~/ 60000;
  ms %= 60000;
  final int secs = ms ~/ 1000;
  ms %= 1000;
  final String sep = vtt ? '.' : ',';
  return '${hours.toString().padLeft(2, '0')}:'
      '${minutes.toString().padLeft(2, '0')}:'
      '${secs.toString().padLeft(2, '0')}$sep'
      '${ms.toString().padLeft(3, '0')}';
}

/// Exports [cues] as `.srt` or `.vtt`, escaping `-->` inside cue text to `→`.
String exportAiSubtitles(
  List<AiFormattedCue> cues, {
  AiSubtitleExportFormat format = AiSubtitleExportFormat.srt,
}) {
  final bool vtt = format == AiSubtitleExportFormat.vtt;
  final StringBuffer out = StringBuffer();
  if (vtt) {
    out.write('WEBVTT\n\n');
  }
  final List<AiTranscriptSegment> cleaned =
      cleanAiTranscriptSegments(<AiTranscriptSegment>[
        for (final AiFormattedCue c in cues)
          AiTranscriptSegment(
            text: c.text,
            startSec: c.startSec,
            endSec: c.endSec,
          ),
      ]);
  // Preserve intentional display line breaks when exporting already-wrapped cues.
  final List<AiFormattedCue> exportSource =
      cues.any((AiFormattedCue c) => c.text.contains('\n'))
      ? (List<AiFormattedCue>.from(cues)
          ..sort((AiFormattedCue a, AiFormattedCue b) {
            final int byStart = a.startSec.compareTo(b.startSec);
            if (byStart != 0) return byStart;
            return a.endSec.compareTo(b.endSec);
          }))
      : <AiFormattedCue>[
          for (final AiTranscriptSegment s in cleaned)
            AiFormattedCue(
              startSec: s.startSec,
              endSec: s.endSec,
              text: s.text,
            ),
        ];

  for (int i = 0; i < exportSource.length; i++) {
    final AiFormattedCue item = exportSource[i];
    if (i > 0) out.write('\n');
    final String safeText = item.text.replaceAll('-->', '→');
    out.write(
      '${i + 1}\n'
      '${formatAiSubtitleTimestamp(item.startSec, vtt: vtt)} --> '
      '${formatAiSubtitleTimestamp(item.endSec, vtt: vtt)}\n'
      '$safeText\n',
    );
  }
  return out.toString();
}

String _shortSha256Hex(String input, int length) {
  final String full = sha256.convert(utf8.encode(input)).toString();
  return full.substring(0, math.min(length, full.length));
}

String _trimTrailingDotsSpaces(String value) =>
    value.replaceAll(RegExp(r'[ .]+$'), '');

String _trimLeadingTrailingDotsSpaces(String value) =>
    value.replaceAll(RegExp(r'^[ .]+|[ .]+$'), '');

String _neutralizeWindowsReserved(String name) {
  final String trimmed = _trimLeadingTrailingDotsSpaces(name);
  final int dotIdx = trimmed.indexOf('.');
  final String stem = (dotIdx >= 0 ? trimmed.substring(0, dotIdx) : trimmed)
      .replaceAll(RegExp(r' +$'), '');
  if (_kWindowsReservedStems.contains(stem.toUpperCase())) {
    if (dotIdx >= 0) {
      final String suffix = _trimTrailingDotsSpaces(trimmed.substring(dotIdx));
      if (suffix.length > 1) {
        return '${stem}_$suffix';
      }
      return '${stem}_';
    }
    return '${stem}_';
  }
  return trimmed;
}

String _truncateUtf16Prefix(String value, int maxUtf16) {
  if (maxUtf16 <= 0) return '';
  int used = 0;
  int endIdx = 0;
  int? lastBoundary;
  int lastBoundaryLen = 0;
  for (final RuneIterator it = value.runes.iterator; it.moveNext();) {
    final String ch = it.currentAsString;
    final int width = ch.length; // Dart String.length is UTF-16 code units.
    if (used + width > maxUtf16) break;
    used += width;
    endIdx += width;
    if (ch == ' ' || ch == '-' || ch == '_') {
      lastBoundary = endIdx;
      lastBoundaryLen = used;
    }
  }
  final String slice =
      (lastBoundary != null && lastBoundaryLen >= maxUtf16 ~/ 2)
      ? value.substring(0, lastBoundary)
      : value.substring(0, endIdx);
  return slice.replaceAll(RegExp(r'[ .\-_]+$'), '');
}

String _truncateWithHash(String clean, String rawForHash, int maxUtf16) {
  if (maxUtf16 <= 0) return '';
  if (clean.length <= maxUtf16) return clean;
  final String hash = _shortSha256Hex(rawForHash, 6);
  if (maxUtf16 <= 7) {
    return hash.substring(0, maxUtf16);
  }
  final int prefixBudget = maxUtf16 - 7;
  final String prefix = _truncateUtf16Prefix(clean, prefixBudget);
  if (prefix.isEmpty) {
    return hash.substring(0, math.min(maxUtf16, hash.length));
  }
  return '$prefix-$hash';
}

/// Sanitizes a single filename or folder segment against illegal characters,
/// Windows reserved device names (`CON`, `PRN`, `AUX`, `NUL`, `COM1..9`,
/// `LPT1..9`), and UTF-16 length limits.
String sanitizeAiFilenameSegment(
  String raw, {
  String fallback = 'Untitled',
  int maxUtf16 = 56,
}) {
  final String cleaned = raw
      .replaceAll(_kInvalidFilenameChars, ' ')
      .replaceAll(_kWhitespaceSplit, ' ')
      .trim();
  final String trimmed = _trimLeadingTrailingDotsSpaces(cleaned);
  final String base = trimmed.isEmpty ? fallback : trimmed;
  final String bounded = _truncateWithHash(base, raw, maxUtf16);
  final String safe = _neutralizeWindowsReserved(bounded);
  return safe.isEmpty ? fallback : safe;
}

String _sanitizeLangTag(String? language, int maxUtf16) {
  final String trimmed = (language ?? '').trim();
  if (trimmed.isEmpty) return 'auto';
  return sanitizeAiFilenameSegment(
    trimmed,
    fallback: 'auto',
    maxUtf16: maxUtf16,
  );
}

String _shortModelLabel(String model, int maxUtf16) {
  final String afterSlash = model.split('/').last;
  final String base = afterSlash.split(':').first;
  return sanitizeAiFilenameSegment(base, fallback: 'ai', maxUtf16: maxUtf16);
}

bool _fitsSafePathBudget(String candidate) {
  final String parent = p.dirname(candidate);
  final bool destOk = candidate.length <= kAiSafeMaxFullPathUtf16;
  final bool tmpOk =
      parent.length + 1 + kAiTempFileNameUtf16Len <= kAiSafeMaxFullPathUtf16;
  return destOk && tmpOk;
}

String _formatSubtitleFilename({
  required String titleSeg,
  int? season,
  int? episode,
  required String langTag,
  required String modelTag,
  required String audioSuffix,
  required String ext,
}) {
  final String raw;
  if (season != null && episode != null) {
    final String s = season.toString().padLeft(2, '0');
    final String e = episode.toString().padLeft(2, '0');
    raw = '$titleSeg - S${s}E$e [$langTag - $modelTag]$audioSuffix.$ext';
  } else {
    raw = '$titleSeg [$langTag - $modelTag]$audioSuffix.$ext';
  }
  return _neutralizeWindowsReserved(raw);
}

String _buildNestedCandidate({
  required String saveFolder,
  required String mediaTitle,
  int? season,
  int? episode,
  required String langTag,
  required String modelTag,
  required String audioSuffix,
  required String ext,
  required int dirTitleCap,
  required int fileTitleCap,
}) {
  final String dirTitle = sanitizeAiFilenameSegment(
    mediaTitle,
    fallback: 'Untitled',
    maxUtf16: dirTitleCap,
  );
  final String fileTitle = sanitizeAiFilenameSegment(
    mediaTitle,
    fallback: 'Untitled',
    maxUtf16: fileTitleCap,
  );
  final String fileName = _formatSubtitleFilename(
    titleSeg: fileTitle,
    season: season,
    episode: episode,
    langTag: langTag,
    modelTag: modelTag,
    audioSuffix: audioSuffix,
    ext: ext,
  );
  if (season != null && episode != null) {
    final String s = season.toString().padLeft(2, '0');
    return p.join(saveFolder, dirTitle, 'Season $s', fileName);
  }
  return p.join(saveFolder, dirTitle, fileName);
}

/// Builds a deterministic export path inside [saveFolder] using a 6-tier
/// `MAX_PATH` fallback that guarantees both destination and sibling `.tmp.*`
/// paths fit within [kAiSafeMaxFullPathUtf16] UTF-16 code units.
String buildSafeAiSubtitleExportPath({
  required String saveFolder,
  required String mediaTitle,
  int? season,
  int? episode,
  String? language,
  required String model,
  int audioOrdinal = 0,
  AiSubtitleExportFormat format = AiSubtitleExportFormat.srt,
}) {
  final String ext = format.wireName;
  final String audioSuffix = audioOrdinal > 0 ? ' - a${audioOrdinal + 1}' : '';

  // Tier 1: default nested layout.
  final String langDefault = _sanitizeLangTag(language, 16);
  final String modelDefault = _shortModelLabel(model, 32);
  final String cand1 = _buildNestedCandidate(
    saveFolder: saveFolder,
    mediaTitle: mediaTitle,
    season: season,
    episode: episode,
    langTag: langDefault,
    modelTag: modelDefault,
    audioSuffix: audioSuffix,
    ext: ext,
    dirTitleCap: 56,
    fileTitleCap: 56,
  );
  if (_fitsSafePathBudget(cand1)) return cand1;

  // Tier 2: shrink folder/file title segments dynamically.
  final String emptyNested1 = _buildNestedCandidate(
    saveFolder: saveFolder,
    mediaTitle: '',
    season: season,
    episode: episode,
    langTag: langDefault,
    modelTag: modelDefault,
    audioSuffix: audioSuffix,
    ext: ext,
    dirTitleCap: 0,
    fileTitleCap: 0,
  );
  final int budget1 = math.max(
    0,
    kAiSafeMaxFullPathUtf16 - emptyNested1.length,
  );
  final int dirCap1 = ((budget1 * 45) ~/ 100).clamp(0, 56);
  final int fileCap1 = (budget1 - dirCap1).clamp(0, 56);
  if (dirCap1 >= 12 && fileCap1 >= 12) {
    final String cand2 = _buildNestedCandidate(
      saveFolder: saveFolder,
      mediaTitle: mediaTitle,
      season: season,
      episode: episode,
      langTag: langDefault,
      modelTag: modelDefault,
      audioSuffix: audioSuffix,
      ext: ext,
      dirTitleCap: dirCap1,
      fileTitleCap: fileCap1,
    );
    if (_fitsSafePathBudget(cand2)) return cand2;
  }

  // Tier 3: tighten language & model tags before flattening folders.
  final String langShort = _sanitizeLangTag(language, 8);
  final String modelShort = _shortModelLabel(model, 14);
  final String emptyNested2 = _buildNestedCandidate(
    saveFolder: saveFolder,
    mediaTitle: '',
    season: season,
    episode: episode,
    langTag: langShort,
    modelTag: modelShort,
    audioSuffix: audioSuffix,
    ext: ext,
    dirTitleCap: 0,
    fileTitleCap: 0,
  );
  final int budget2 = math.max(
    0,
    kAiSafeMaxFullPathUtf16 - emptyNested2.length,
  );
  final int dirCap2 = ((budget2 * 45) ~/ 100).clamp(0, 48);
  final int fileCap2 = (budget2 - dirCap2).clamp(0, 48);
  if (dirCap2 >= 8 && fileCap2 >= 10) {
    final String cand3 = _buildNestedCandidate(
      saveFolder: saveFolder,
      mediaTitle: mediaTitle,
      season: season,
      episode: episode,
      langTag: langShort,
      modelTag: modelShort,
      audioSuffix: audioSuffix,
      ext: ext,
      dirTitleCap: dirCap2,
      fileTitleCap: fileCap2,
    );
    if (_fitsSafePathBudget(cand3)) return cand3;
  }

  // Tier 4: flatten directly into saveFolder.
  final String emptyFlatName = _formatSubtitleFilename(
    titleSeg: '',
    season: season,
    episode: episode,
    langTag: langShort,
    modelTag: modelShort,
    audioSuffix: audioSuffix,
    ext: ext,
  );
  final int baseLen = saveFolder.length;
  final int flatBudget = math
      .max(0, kAiSafeMaxFullPathUtf16 - (baseLen + 1 + emptyFlatName.length))
      .clamp(0, 56);
  if (flatBudget >= 10) {
    final String fileTitle = sanitizeAiFilenameSegment(
      mediaTitle,
      fallback: 'Untitled',
      maxUtf16: flatBudget,
    );
    final String cand4 = p.join(
      saveFolder,
      _formatSubtitleFilename(
        titleSeg: fileTitle,
        season: season,
        episode: episode,
        langTag: langShort,
        modelTag: modelShort,
        audioSuffix: audioSuffix,
        ext: ext,
      ),
    );
    if (_fitsSafePathBudget(cand4)) return cand4;
  }

  // Tier 5: compact title + deterministic metadata hash.
  final String metaInput =
      '$mediaTitle|$season|$episode|$langDefault|$model|$audioOrdinal';
  final String metaHash = _shortSha256Hex(metaInput, 6);
  final String audioCompact = audioOrdinal > 0 ? '.a${audioOrdinal + 1}' : '';
  final String epTag = (season != null && episode != null)
      ? '-S${season.toString().padLeft(2, '0')}E${episode.toString().padLeft(2, '0')}'
      : '';
  final int fixedCompactLen =
      baseLen + 1 + epTag.length + 1 + 6 + audioCompact.length + 1 + ext.length;
  final int compactBudget = math
      .max(0, kAiSafeMaxFullPathUtf16 - fixedCompactLen)
      .clamp(0, 40);
  if (compactBudget >= 8) {
    final String shortTitle = sanitizeAiFilenameSegment(
      mediaTitle,
      fallback: 'sub',
      maxUtf16: compactBudget,
    );
    final String cand5 = p.join(
      saveFolder,
      _neutralizeWindowsReserved(
        '$shortTitle$epTag-$metaHash$audioCompact.$ext',
      ),
    );
    if (_fitsSafePathBudget(cand5)) return cand5;
  }

  // Tier 6: deterministic hash-only fallback.
  final String hashOnly = _shortSha256Hex(metaInput, 12);
  final String cand6 = p.join(saveFolder, '$hashOnly$audioCompact.$ext');
  if (_fitsSafePathBudget(cand6)) return cand6;
  return p.join(saveFolder, '${hashOnly.substring(0, 8)}$audioCompact.$ext');
}

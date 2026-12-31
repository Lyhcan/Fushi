/// Pure Dart chunk transcript stitching and binary-split sub-part reintegration
/// for AI STT subtitles.
///
/// Adjacent chunks with overlap (e.g. 1.5s) are stitched using midpoint
/// ownership so words near the overlap boundary are neither duplicated nor
/// dropped. Disjoint multi-island chunks (e.g. `Playback Window` or Phase 2
/// backfill) use `offset + duration` so edge cues remain completely intact.
library;

import 'dart:math' as math;

import 'package:meta/meta.dart';

import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_transcript.dart';

final RegExp _kControlChars = RegExp(
  r'[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]',
);
final RegExp _kWhitespaceRun = RegExp(r'\s+');

/// Cleans control characters and collapses whitespace inside a subtitle string.
String cleanAiSubtitleText(String raw) {
  final String stripped = raw.replaceAll(_kControlChars, ' ');
  final String collapsed = stripped.replaceAll(_kWhitespaceRun, ' ').trim();
  if (collapsed.length > kAiTranscriptMaxTextChars) {
    return collapsed.substring(0, kAiTranscriptMaxTextChars).trimRight();
  }
  return collapsed;
}

double _roundMillis(double seconds) => (seconds * 1000.0).round() / 1000.0;

/// Single chunk transcript positioned at [offsetSec] within the parent media.
@immutable
class AiChunkTranscriptPart {
  const AiChunkTranscriptPart({
    required this.offsetSec,
    required this.durationSec,
    required this.transcript,
  });

  final double offsetSec;
  final double durationSec;
  final AiRawTranscript transcript;
}

/// Binary-split sub-part produced when a chunk exceeds the upload size limit.
@immutable
class AiSubPartTranscript {
  const AiSubPartTranscript({required this.subIndex, required this.part});

  final int subIndex;
  final AiChunkTranscriptPart part;
}

/// Stitched transcript spanning one or more chunks/islands.
@immutable
class AiMergedTranscript {
  const AiMergedTranscript({
    required this.text,
    this.language,
    required this.segments,
    required this.words,
    this.wordFallbacks,
    this.warnings = const <String>[],
  });

  final String text;
  final String? language;
  final List<AiTranscriptSegment> segments;
  final List<AiTimedWord> words;

  /// Segment-only entries retained when a mixed transcript has words in some
  /// chunks and only segments in others.
  final List<AiTranscriptSegment>? wordFallbacks;

  final List<String> warnings;

  Map<String, Object?> toJson() => <String, Object?>{
    'text': text,
    if (language != null) 'language': language,
    'segments': <Map<String, Object?>>[
      for (final AiTranscriptSegment seg in segments)
        aiTranscriptSegmentToJson(seg),
    ],
    'words': <Map<String, Object?>>[
      for (final AiTimedWord word in words) aiTimedWordToJson(word),
    ],
    if (wordFallbacks != null)
      'wordFallbacks': <Map<String, Object?>>[
        for (final AiTranscriptSegment seg in wordFallbacks!)
          aiTranscriptSegmentToJson(seg),
      ],
    if (warnings.isNotEmpty) 'warnings': warnings,
  };

  factory AiMergedTranscript.fromJson(Map<String, Object?> json) {
    final String? rawLang = json['language'] as String?;
    final String? lang = (rawLang == null || rawLang.trim().isEmpty)
        ? null
        : rawLang.trim();
    final List<AiTranscriptSegment> segments = _parseSegmentList(
      json['segments'],
    );
    final List<AiTimedWord> words = _parseWordList(json['words']);
    final Object? rawFallbacks = json['wordFallbacks'];
    final List<AiTranscriptSegment>? wordFallbacks = rawFallbacks is List
        ? List<AiTranscriptSegment>.unmodifiable(
            _parseSegmentList(rawFallbacks),
          )
        : null;
    final Object? rawWarnings = json['warnings'];
    final List<String> warnings = <String>[
      if (rawWarnings is List)
        for (final Object? item in rawWarnings)
          if (item is String && item.trim().isNotEmpty) item.trim(),
    ];
    return AiMergedTranscript(
      text: (json['text'] as String?) ?? '',
      language: lang,
      segments: List<AiTranscriptSegment>.unmodifiable(segments),
      words: List<AiTimedWord>.unmodifiable(words),
      wordFallbacks: wordFallbacks,
      warnings: List<String>.unmodifiable(warnings),
    );
  }
}

Map<String, Object?> aiTimedWordToJson(AiTimedWord word) => <String, Object?>{
  'text': word.text,
  'start': word.startSec,
  'end': word.endSec,
};

AiTimedWord aiTimedWordFromJson(Map<String, Object?> json) => AiTimedWord(
  text: (json['text'] as String?) ?? '',
  startSec: _readDouble(json['start']),
  endSec: _readDouble(json['end']),
);

Map<String, Object?> aiTranscriptSegmentToJson(AiTranscriptSegment segment) =>
    <String, Object?>{
      'text': segment.text,
      'start': segment.startSec,
      'end': segment.endSec,
      if (segment.words.isNotEmpty)
        'words': <Map<String, Object?>>[
          for (final AiTimedWord w in segment.words) aiTimedWordToJson(w),
        ],
    };

AiTranscriptSegment aiTranscriptSegmentFromJson(Map<String, Object?> json) =>
    AiTranscriptSegment(
      text: (json['text'] as String?) ?? '',
      startSec: _readDouble(json['start']),
      endSec: _readDouble(json['end']),
      words: List<AiTimedWord>.unmodifiable(_parseWordList(json['words'])),
    );

Map<String, Object?> aiRawTranscriptToJson(AiRawTranscript transcript) =>
    <String, Object?>{
      'text': transcript.text,
      if (transcript.language != null) 'language': transcript.language,
      if (transcript.durationSec != null) 'duration': transcript.durationSec,
      'segments': <Map<String, Object?>>[
        for (final AiTranscriptSegment seg in transcript.segments)
          aiTranscriptSegmentToJson(seg),
      ],
      'words': <Map<String, Object?>>[
        for (final AiTimedWord w in transcript.words) aiTimedWordToJson(w),
      ],
      if (transcript.warnings.isNotEmpty) 'warnings': transcript.warnings,
    };

AiRawTranscript aiRawTranscriptFromJson(Map<String, Object?> json) {
  final String? rawLang = json['language'] as String?;
  final Object? rawDur = json['duration'];
  final double? duration = rawDur is num && rawDur.toDouble().isFinite
      ? rawDur.toDouble()
      : null;
  final Object? rawWarnings = json['warnings'];
  return AiRawTranscript(
    text: (json['text'] as String?) ?? '',
    language: (rawLang == null || rawLang.trim().isEmpty)
        ? null
        : rawLang.trim(),
    durationSec: duration,
    segments: List<AiTranscriptSegment>.unmodifiable(
      _parseSegmentList(json['segments']),
    ),
    words: List<AiTimedWord>.unmodifiable(_parseWordList(json['words'])),
    warnings: List<String>.unmodifiable(<String>[
      if (rawWarnings is List)
        for (final Object? item in rawWarnings)
          if (item is String && item.trim().isNotEmpty) item.trim(),
    ]),
  );
}

double _readDouble(Object? raw) {
  if (raw is num) {
    final double value = raw.toDouble();
    return value.isFinite ? value : 0.0;
  }
  return 0.0;
}

List<AiTimedWord> _parseWordList(Object? raw) {
  if (raw is! List) return const <AiTimedWord>[];
  final List<AiTimedWord> out = <AiTimedWord>[];
  for (final Object? item in raw) {
    if (item is Map<String, Object?>) {
      out.add(aiTimedWordFromJson(item));
    } else if (item is Map) {
      out.add(
        aiTimedWordFromJson(
          item.map(
            (Object? k, Object? v) => MapEntry<String, Object?>('$k', v),
          ),
        ),
      );
    }
  }
  return out;
}

List<AiTranscriptSegment> _parseSegmentList(Object? raw) {
  if (raw is! List) return const <AiTranscriptSegment>[];
  final List<AiTranscriptSegment> out = <AiTranscriptSegment>[];
  for (final Object? item in raw) {
    if (item is Map<String, Object?>) {
      out.add(aiTranscriptSegmentFromJson(item));
    } else if (item is Map) {
      out.add(
        aiTranscriptSegmentFromJson(
          item.map(
            (Object? k, Object? v) => MapEntry<String, Object?>('$k', v),
          ),
        ),
      );
    }
  }
  return out;
}

/// Validates, rounds to millisecond precision, sorts, and deduplicates timed
/// words.
List<AiTimedWord> cleanAiTimedWords(List<AiTimedWord> items) {
  if (items.length > kAiTranscriptMaxItems) {
    throw const FormatException('Invalid subtitle word list: too many items.');
  }
  final List<AiTimedWord> normalized = <AiTimedWord>[];
  for (final AiTimedWord item in items) {
    final String text = cleanAiSubtitleText(item.text);
    if (text.isEmpty) continue;
    if (!item.startSec.isFinite || !item.endSec.isFinite) continue;
    if (item.startSec < 0 || item.endSec > kAiTranscriptMaxTimestampSec) {
      continue;
    }
    if (item.endSec <= item.startSec) continue;
    final double start = _roundMillis(item.startSec);
    final double roundedEnd = _roundMillis(item.endSec);
    final double end = math.min(
      kAiTranscriptMaxTimestampSec,
      math.max(roundedEnd, start + 0.001),
    );
    if (end <= start) continue;
    normalized.add(AiTimedWord(text: text, startSec: start, endSec: end));
  }
  normalized.sort((AiTimedWord a, AiTimedWord b) {
    final int byStart = a.startSec.compareTo(b.startSec);
    if (byStart != 0) return byStart;
    return a.endSec.compareTo(b.endSec);
  });
  final Set<String> seen = <String>{};
  final List<AiTimedWord> deduped = <AiTimedWord>[];
  for (final AiTimedWord item in normalized) {
    final String key =
        '${(item.startSec * 1000).round()}\u0000'
        '${(item.endSec * 1000).round()}\u0000${item.text}';
    if (seen.add(key)) {
      deduped.add(item);
    }
  }
  return List<AiTimedWord>.unmodifiable(deduped);
}

/// Validates, rounds to millisecond precision, sorts, and deduplicates timed
/// segments.
List<AiTranscriptSegment> cleanAiTranscriptSegments(
  List<AiTranscriptSegment> items,
) {
  if (items.length > kAiTranscriptMaxItems) {
    throw const FormatException(
      'Invalid subtitle segment list: too many items.',
    );
  }
  final List<AiTranscriptSegment> normalized = <AiTranscriptSegment>[];
  for (final AiTranscriptSegment item in items) {
    final String text = cleanAiSubtitleText(item.text);
    if (text.isEmpty) continue;
    if (!item.startSec.isFinite || !item.endSec.isFinite) continue;
    if (item.startSec < 0 || item.endSec > kAiTranscriptMaxTimestampSec) {
      continue;
    }
    if (item.endSec <= item.startSec) continue;
    final double start = _roundMillis(item.startSec);
    final double roundedEnd = _roundMillis(item.endSec);
    final double end = math.min(
      kAiTranscriptMaxTimestampSec,
      math.max(roundedEnd, start + 0.001),
    );
    if (end <= start) continue;
    normalized.add(
      AiTranscriptSegment(
        text: text,
        startSec: start,
        endSec: end,
        words: item.words,
      ),
    );
  }
  normalized.sort((AiTranscriptSegment a, AiTranscriptSegment b) {
    final int byStart = a.startSec.compareTo(b.startSec);
    if (byStart != 0) return byStart;
    return a.endSec.compareTo(b.endSec);
  });
  final Set<String> seen = <String>{};
  final List<AiTranscriptSegment> deduped = <AiTranscriptSegment>[];
  for (final AiTranscriptSegment item in normalized) {
    final String key =
        '${(item.startSec * 1000).round()}\u0000'
        '${(item.endSec * 1000).round()}\u0000${item.text}';
    if (seen.add(key)) {
      deduped.add(item);
    }
  }
  return List<AiTranscriptSegment>.unmodifiable(deduped);
}

/// Stitches chunk transcripts into a single timeline.
///
/// - Adjacent overlapping chunks (`nextOffset < offset + duration`): midpoint
///   ownership `(offset + duration + nextOffset) / 2` plus duplicate overlap
///   suppression.
/// - Disjoint islands (`nextOffset >= offset + duration`): keeps each run
///   intact up to `offset + duration` without swallowing speech.
AiMergedTranscript mergeTranscriptChunks(List<AiChunkTranscriptPart> parts) {
  final List<AiChunkTranscriptPart> ordered =
      List<AiChunkTranscriptPart>.from(parts)..sort(
        (AiChunkTranscriptPart a, AiChunkTranscriptPart b) =>
            a.offsetSec.compareTo(b.offsetSec),
      );

  final List<AiTimedWord> words = <AiTimedWord>[];
  final List<AiTranscriptSegment> segments = <AiTranscriptSegment>[];
  final List<AiTranscriptSegment> wordFallbacks = <AiTranscriptSegment>[];
  final StringBuffer textBuf = StringBuffer();
  String? language;
  final List<String> warnings = <String>[];
  final Set<String> seenWarnings = <String>{};
  double cutoff = 0.0;

  for (int i = 0; i < ordered.length; i++) {
    final AiChunkTranscriptPart part = ordered[i];
    final double offset = part.offsetSec;
    final double duration = part.durationSec;
    final AiRawTranscript transcript = part.transcript;

    final double right;
    if (i + 1 < ordered.length) {
      final double nextOffset = ordered[i + 1].offsetSec;
      if (nextOffset < offset + duration) {
        right = (offset + duration + nextOffset) / 2.0;
      } else {
        // Non-adjacent islands (e.g. Playback Window or backfill): keep intact.
        right = offset + duration;
      }
    } else {
      right = double.infinity;
    }

    // Words.
    for (final AiTimedWord item in transcript.words) {
      final double start = offset + item.startSec;
      final double end = math.min(offset + item.endSec, offset + duration);
      final double midpoint = (start + end) / 2.0;
      if (!start.isFinite || !end.isFinite || end <= start) continue;
      if (midpoint < cutoff || midpoint >= right) continue;
      if (words.isNotEmpty) {
        final AiTimedWord prev = words.last;
        if (prev.text.toLowerCase() == item.text.toLowerCase() &&
            start < prev.endSec) {
          continue;
        }
      }
      words.add(AiTimedWord(text: item.text, startSec: start, endSec: end));
    }

    // Segments (falling back to words when a provider returns word-only data).
    final bool usingWordsAsSegments = transcript.segments.isEmpty;
    final List<AiTranscriptSegment> segSource = usingWordsAsSegments
        ? <AiTranscriptSegment>[
            for (final AiTimedWord w in transcript.words)
              AiTranscriptSegment(
                text: w.text,
                startSec: w.startSec,
                endSec: w.endSec,
              ),
          ]
        : transcript.segments;

    for (final AiTranscriptSegment item in segSource) {
      final double start = offset + item.startSec;
      final double end = math.min(offset + item.endSec, offset + duration);
      final double midpoint = (start + end) / 2.0;
      if (!start.isFinite || !end.isFinite || end <= start) continue;
      if (midpoint < cutoff || midpoint >= right) continue;
      if (segments.isNotEmpty) {
        final AiTranscriptSegment prev = segments.last;
        if (prev.text.toLowerCase() == item.text.toLowerCase() &&
            start < prev.endSec) {
          continue;
        }
      }
      final AiTranscriptSegment shifted = AiTranscriptSegment(
        text: item.text,
        startSec: start,
        endSec: end,
      );
      segments.add(shifted);
      if (!usingWordsAsSegments && transcript.words.isEmpty) {
        wordFallbacks.add(shifted);
      }
    }

    cutoff = right;
    if (transcript.text.isNotEmpty) {
      if (textBuf.isNotEmpty) textBuf.write('\n');
      textBuf.write(transcript.text);
    }
    if (language == null) {
      final String? candidate = transcript.language;
      if (candidate != null && candidate.trim().isNotEmpty) {
        language = candidate.trim();
      }
    }
    for (final String w in transcript.warnings) {
      if (seenWarnings.add(w)) {
        warnings.add(w);
      }
    }
  }

  final List<AiTimedWord> cleanedWords = cleanAiTimedWords(words);
  final List<AiTranscriptSegment> cleanedSegments = cleanAiTranscriptSegments(
    segments,
  );
  final List<AiTranscriptSegment>? cleanedFallbacks =
      (wordFallbacks.isNotEmpty && cleanedWords.isNotEmpty)
      ? cleanAiTranscriptSegments(wordFallbacks)
      : null;

  return AiMergedTranscript(
    text: textBuf.toString(),
    language: language,
    segments: cleanedSegments,
    words: cleanedWords,
    wordFallbacks: cleanedFallbacks,
    warnings: List<String>.unmodifiable(warnings),
  );
}

/// Reintegrates binary-split sub-parts (e.g. oversized FLAC/WAV chunks) into
/// a single [AiRawTranscript] relative to [planOffsetSec] so parent chunk
/// offsets are never applied twice.
AiRawTranscript mergeSubPartsRelative(
  double planOffsetSec,
  List<AiSubPartTranscript> parts,
) {
  final List<AiSubPartTranscript> ordered =
      List<AiSubPartTranscript>.from(parts)
        ..sort((AiSubPartTranscript a, AiSubPartTranscript b) {
          final int byIdx = a.subIndex.compareTo(b.subIndex);
          if (byIdx != 0) return byIdx;
          return a.part.offsetSec.compareTo(b.part.offsetSec);
        });

  final List<AiChunkTranscriptPart> relativeParts = <AiChunkTranscriptPart>[
    for (final AiSubPartTranscript entry in ordered)
      AiChunkTranscriptPart(
        offsetSec: math.max(0.0, entry.part.offsetSec - planOffsetSec),
        durationSec: entry.part.durationSec,
        transcript: entry.part.transcript,
      ),
  ];

  final AiMergedTranscript merged = mergeTranscriptChunks(relativeParts);
  return AiRawTranscript(
    text: merged.text,
    language: merged.language,
    durationSec: null,
    segments: merged.segments,
    words: merged.words,
    warnings: merged.warnings,
  );
}

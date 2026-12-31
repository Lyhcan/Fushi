/// Pure Dart transcript normalization and `repairTimedWords` for all 6 STT
/// providers supported by AI subtitles.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:meta/meta.dart';

import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_config.dart';

const int kAiTranscriptMaxItems = 100000;
const double kAiTranscriptMaxTimestampSec = 172800.0; // 48 hours
const int kAiTranscriptMaxTextChars = 20000;

final RegExp _kVttTimestampLine = RegExp(
  r'^\s*(\d{1,2}:)?\d{2}:\d{2}[.,]\d{1,3}\s*-->\s*(\d{1,2}:)?\d{2}:\d{2}[.,]\d{1,3}',
);
final RegExp _kVttInlineTag = RegExp(r'<[^>]+>');

/// A single word with start/end timestamps in seconds.
@immutable
class AiTimedWord {
  const AiTimedWord({
    required this.text,
    required this.startSec,
    required this.endSec,
  });

  final String text;
  final double startSec;
  final double endSec;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AiTimedWord &&
          other.text == text &&
          other.startSec == startSec &&
          other.endSec == endSec;

  @override
  int get hashCode => Object.hash(text, startSec, endSec);

  @override
  String toString() => 'AiTimedWord($text @ $startSec-$endSec)';
}

/// A timed transcript segment optionally carrying word-level timings.
@immutable
class AiTranscriptSegment {
  const AiTranscriptSegment({
    required this.text,
    required this.startSec,
    required this.endSec,
    this.words = const <AiTimedWord>[],
  });

  final String text;
  final double startSec;
  final double endSec;
  final List<AiTimedWord> words;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! AiTranscriptSegment) return false;
    if (other.text != text ||
        other.startSec != startSec ||
        other.endSec != endSec ||
        other.words.length != words.length) {
      return false;
    }
    for (int i = 0; i < words.length; i++) {
      if (other.words[i] != words[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(text, startSec, endSec, Object.hashAll(words));

  @override
  String toString() => 'AiTranscriptSegment($text @ $startSec-$endSec)';
}

/// Normalized transcript returned by every STT provider parser.
@immutable
class AiRawTranscript {
  const AiRawTranscript({
    required this.text,
    this.language,
    this.durationSec,
    required this.segments,
    required this.words,
    this.warnings = const <String>[],
  });

  final String text;
  final String? language;
  final double? durationSec;
  final List<AiTranscriptSegment> segments;
  final List<AiTimedWord> words;
  final List<String> warnings;

  @override
  String toString() =>
      'AiRawTranscript(language: $language, durationSec: $durationSec, '
      'segments: ${segments.length}, words: ${words.length})';
}

/// Raw word timestamp entry before validation and [repairTimedWords].
@immutable
class AiRawWordInput {
  const AiRawWordInput({
    this.text,
    this.startSec,
    this.endSec,
    this.hasInvalidEndType = false,
  });

  final String? text;
  final double? startSec;
  final double? endSec;
  final bool hasInvalidEndType;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AiRawWordInput &&
          other.text == text &&
          other.startSec == startSec &&
          other.endSec == endSec &&
          other.hasInvalidEndType == hasInvalidEndType;

  @override
  int get hashCode => Object.hash(text, startSec, endSec, hasInvalidEndType);
}

class _RawEntry {
  const _RawEntry({
    this.start,
    this.end,
    this.endInvalidType = false,
    this.text,
    this.nestedWords = const <Object?>[],
  });

  final double? start;
  final double? end;
  final bool endInvalidType;
  final String? text;
  final List<Object?> nestedWords;
}

/// Repairs up to 10% of words whose `end` timestamp is missing or `<= start`
/// using the next word's `start` timestamp (`min(next.start, start + 0.5)`) or
/// `start + 0.2`.
///
/// Entries with non-numeric/invalid `end` types are left untouched so corrupted
/// provider payloads are never masked. If more than 10% of items require repair,
/// returns [items] unmodified.
List<AiRawWordInput> repairTimedWords(List<AiRawWordInput> items) {
  final int len = items.length;
  if (len == 0) return items;
  int repairedCount = 0;
  final List<AiRawWordInput> repaired = <AiRawWordInput>[];

  for (int i = 0; i < len; i++) {
    final AiRawWordInput entry = items[i];
    final double? start = entry.startSec;
    if (start == null || !start.isFinite) {
      repaired.add(entry);
      continue;
    }
    final double? end = entry.endSec;
    if (end != null && end.isFinite && end > start) {
      repaired.add(entry);
      continue;
    }
    if (entry.hasInvalidEndType) {
      repaired.add(entry);
      continue;
    }
    repairedCount++;
    final double? nextStart = (i + 1 < len) ? items[i + 1].startSec : null;
    final double fixedEnd =
        (nextStart != null && nextStart.isFinite && nextStart > start + 0.01)
        ? math.min(nextStart, start + 0.5)
        : start + 0.2;
    repaired.add(
      AiRawWordInput(text: entry.text, startSec: start, endSec: fixedEnd),
    );
  }

  if (repairedCount * 10 <= len) {
    return repaired;
  }
  return items;
}

double? _asFiniteDouble(Object? raw) {
  if (raw is num) {
    final double value = raw.toDouble();
    return value.isFinite ? value : null;
  }
  return null;
}

String _cleanText(String raw) {
  final String normalized = raw.replaceAll('\r', '');
  final StringBuffer out = StringBuffer();
  for (final String line in normalized.split('\n')) {
    final String trimmed = line.trim();
    if (trimmed.isEmpty) continue;
    if (out.isNotEmpty) out.write('\n');
    out.write(trimmed);
  }
  return out.toString().trim();
}

double _roundMillis(double seconds) => (seconds * 1000.0).round() / 1000.0;

Map<String, Object?>? _asStringMap(Object? raw) {
  if (raw is Map<String, Object?>) return raw;
  if (raw is Map) {
    return raw.map(
      (Object? k, Object? v) => MapEntry<String, Object?>('$k', v),
    );
  }
  return null;
}

_RawEntry _extractRawEntry(Object? item, {bool deepgramWord = false}) {
  final Map<String, Object?>? map = _asStringMap(item);
  if (map == null) return const _RawEntry();

  String? text;
  if (deepgramWord) {
    final Object? punctuated = map['punctuated_word'];
    final Object? plain = map['word'];
    if (punctuated is String && punctuated.trim().isNotEmpty) {
      text = punctuated;
    } else if (plain is String) {
      text = plain;
    }
  } else {
    final Object? t = map['text'] ?? map['transcript'] ?? map['word'];
    if (t is String) text = t;
  }

  final List<Object?> nestedWords = map['words'] is List
      ? (map['words'] as List<Object?>)
      : const <Object?>[];

  final Object? rawTimestamp = map['timestamp'];
  if (rawTimestamp is List && rawTimestamp.length == 2) {
    final double? start = _asFiniteDouble(rawTimestamp[0]);
    final Object? endVal = rawTimestamp[1];
    final double? end = _asFiniteDouble(endVal);
    final bool endInvalidType = endVal != null && end == null;
    return _RawEntry(
      start: start,
      end: end,
      endInvalidType: endInvalidType,
      text: text,
      nestedWords: nestedWords,
    );
  }

  final double? start = _asFiniteDouble(map['start']);
  final bool hasEndKey = map.containsKey('end');
  final Object? endVal = map['end'];
  final double? end = _asFiniteDouble(endVal);
  final bool endInvalidType = hasEndKey && endVal != null && end == null;
  return _RawEntry(
    start: start,
    end: end,
    endInvalidType: endInvalidType,
    text: text,
    nestedWords: nestedWords,
  );
}

List<AiTimedWord> _cleanWords(List<AiRawWordInput> items) {
  if (items.length > kAiTranscriptMaxItems) {
    throw const FormatException('Too many subtitle word entries.');
  }
  final List<AiTimedWord> out = <AiTimedWord>[];
  for (int i = 0; i < items.length; i++) {
    final int n = i + 1;
    final AiRawWordInput item = items[i];
    final double? rawStart = item.startSec;
    final double? rawEnd = item.endSec;
    final String? rawText = item.text;
    if (rawStart == null || rawEnd == null || rawText == null) {
      throw FormatException(
        'Subtitle entry $n: provider did not supply numeric timestamps and text.',
      );
    }
    if (!rawStart.isFinite || !rawEnd.isFinite) {
      throw FormatException(
        'Subtitle entry $n: start and end must be finite numbers in seconds.',
      );
    }
    if (rawStart < 0) {
      throw FormatException('Subtitle entry $n: start must not be negative.');
    }
    if (rawEnd <= rawStart) {
      throw FormatException(
        'Subtitle entry $n: end must be greater than start.',
      );
    }
    if (rawEnd > kAiTranscriptMaxTimestampSec) {
      throw FormatException(
        'Subtitle entry $n: end exceeds the 48-hour limit; timestamps must be '
        'in seconds.',
      );
    }
    final double start = _roundMillis(rawStart);
    final double end = _roundMillis(rawEnd);
    if (end <= start) {
      throw FormatException(
        'Subtitle entry $n: duration is below one millisecond after rounding.',
      );
    }
    final String text = _cleanText(rawText);
    if (text.isEmpty || text.length > kAiTranscriptMaxTextChars) {
      throw FormatException(
        'Subtitle entry $n: subtitle text must contain 1 to '
        '$kAiTranscriptMaxTextChars characters.',
      );
    }
    out.add(AiTimedWord(text: text, startSec: start, endSec: end));
  }

  out.sort((AiTimedWord a, AiTimedWord b) {
    final int byStart = a.startSec.compareTo(b.startSec);
    if (byStart != 0) return byStart;
    return a.endSec.compareTo(b.endSec);
  });

  final Set<String> seen = <String>{};
  return out
      .where((AiTimedWord w) => seen.add('${w.startSec}|${w.endSec}|${w.text}'))
      .toList();
}

List<AiTimedWord> _parseWordsArray(Object? raw, {bool deepgramWord = false}) {
  if (raw is! List) {
    throw const FormatException('Expected a words array.');
  }
  if (raw.length > kAiTranscriptMaxItems) {
    throw const FormatException('Too many subtitle entries.');
  }
  final List<AiRawWordInput> rawInputs = <AiRawWordInput>[];
  for (final Object? item in raw) {
    final _RawEntry entry = _extractRawEntry(item, deepgramWord: deepgramWord);
    if (entry.text != null && entry.text!.trim().isEmpty) continue;
    rawInputs.add(
      AiRawWordInput(
        text: entry.text,
        startSec: entry.start,
        endSec: entry.end,
        hasInvalidEndType: entry.endInvalidType,
      ),
    );
  }
  return _cleanWords(repairTimedWords(rawInputs));
}

List<AiTranscriptSegment> _parseSegmentsArray(
  Object? raw, {
  bool deepgramWord = false,
}) {
  if (raw is! List) {
    throw const FormatException('Expected a segments array.');
  }
  if (raw.length > kAiTranscriptMaxItems) {
    throw const FormatException('Too many subtitle entries.');
  }
  final List<AiTranscriptSegment> out = <AiTranscriptSegment>[];
  for (int i = 0; i < raw.length; i++) {
    final int n = i + 1;
    final _RawEntry entry = _extractRawEntry(raw[i]);
    if (entry.text != null && entry.text!.trim().isEmpty) continue;
    final double? rawStart = entry.start;
    final double? rawEnd = entry.end;
    final String? rawText = entry.text;
    if (rawStart == null || rawEnd == null || rawText == null) {
      throw FormatException(
        'Subtitle entry $n: provider did not supply numeric timestamps and text.',
      );
    }
    if (!rawStart.isFinite || !rawEnd.isFinite) {
      throw FormatException(
        'Subtitle entry $n: start and end must be finite numbers in seconds.',
      );
    }
    if (rawStart < 0) {
      throw FormatException('Subtitle entry $n: start must not be negative.');
    }
    if (rawEnd <= rawStart) {
      throw FormatException(
        'Subtitle entry $n: end must be greater than start.',
      );
    }
    if (rawEnd > kAiTranscriptMaxTimestampSec) {
      throw FormatException(
        'Subtitle entry $n: end exceeds the 48-hour limit; timestamps must be '
        'in seconds.',
      );
    }
    final double start = _roundMillis(rawStart);
    final double end = _roundMillis(rawEnd);
    if (end <= start) {
      throw FormatException(
        'Subtitle entry $n: duration is below one millisecond after rounding.',
      );
    }
    final String text = _cleanText(rawText);
    if (text.isEmpty || text.length > kAiTranscriptMaxTextChars) {
      throw FormatException(
        'Subtitle entry $n: subtitle text must contain 1 to '
        '$kAiTranscriptMaxTextChars characters.',
      );
    }
    List<AiTimedWord> nestedWords = const <AiTimedWord>[];
    if (entry.nestedWords.isNotEmpty) {
      try {
        nestedWords = _parseWordsArray(
          entry.nestedWords,
          deepgramWord: deepgramWord,
        );
      } catch (_) {
        nestedWords = const <AiTimedWord>[];
      }
    }
    out.add(
      AiTranscriptSegment(
        text: text,
        startSec: start,
        endSec: end,
        words: nestedWords,
      ),
    );
  }

  out.sort((AiTranscriptSegment a, AiTranscriptSegment b) {
    final int byStart = a.startSec.compareTo(b.startSec);
    if (byStart != 0) return byStart;
    return a.endSec.compareTo(b.endSec);
  });

  final Set<String> seen = <String>{};
  return out
      .where(
        (AiTranscriptSegment s) =>
            seen.add('${s.startSec}|${s.endSec}|${s.text}'),
      )
      .toList();
}

double? _parseVttTime(String raw) {
  final String normalized = raw.trim().replaceAll(',', '.');
  final List<String> parts = normalized.split(':');
  if (parts.length < 2 || parts.length > 3) return null;
  double total = 0;
  for (final String part in parts) {
    final double? value = double.tryParse(part);
    if (value == null || !value.isFinite || value < 0) return null;
    total = total * 60 + value;
  }
  return total;
}

/// Parses WebVTT cues returned as a fallback by Cloudflare Whisper models.
List<AiTranscriptSegment> parseWebVttCues(String vtt) {
  final List<String> lines = vtt.replaceAll('\r', '').split('\n');
  final List<AiTranscriptSegment> segments = <AiTranscriptSegment>[];
  int i = 0;
  while (i < lines.length) {
    final String line = lines[i].trim();
    if (line.isEmpty ||
        line.startsWith('WEBVTT') ||
        line.startsWith('NOTE') ||
        line.startsWith('STYLE') ||
        line.startsWith('REGION')) {
      i++;
      continue;
    }
    String timingLine = line;
    if (!_kVttTimestampLine.hasMatch(timingLine)) {
      if (i + 1 < lines.length && _kVttTimestampLine.hasMatch(lines[i + 1])) {
        i++;
        timingLine = lines[i].trim();
      } else {
        i++;
        continue;
      }
    }
    final List<String> halves = timingLine.split('-->');
    if (halves.length != 2) {
      i++;
      continue;
    }
    final String startStr = halves[0].trim().split(RegExp(r'\s+')).first;
    final String endStr = halves[1].trim().split(RegExp(r'\s+')).first;
    final double? start = _parseVttTime(startStr);
    final double? end = _parseVttTime(endStr);
    i++;
    final List<String> textLines = <String>[];
    while (i < lines.length && lines[i].trim().isNotEmpty) {
      final String cleaned = lines[i].replaceAll(_kVttInlineTag, '').trim();
      if (cleaned.isNotEmpty) textLines.add(cleaned);
      i++;
    }
    if (start != null && end != null && end > start && textLines.isNotEmpty) {
      final double rStart = _roundMillis(start);
      final double rEnd = _roundMillis(end);
      if (rEnd > rStart && rEnd <= kAiTranscriptMaxTimestampSec) {
        segments.add(
          AiTranscriptSegment(
            text: _cleanText(textLines.join('\n')),
            startSec: rStart,
            endSec: rEnd,
          ),
        );
      }
    }
  }
  return segments;
}

String _stripMarkdownJsonFence(String input) {
  final String trimmed = input.trim();
  if (!trimmed.startsWith('```') || !trimmed.endsWith('```')) return trimmed;
  String body = trimmed.substring(3);
  if (body.startsWith('json') || body.startsWith('JSON')) {
    body = body.substring(4);
  }
  if (body.endsWith('```')) {
    body = body.substring(0, body.length - 3);
  }
  return body.trim();
}

String? _readNonEmptyString(Object? raw) {
  if (raw is! String) return null;
  final String trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}

String _synthesizeText(
  String explicitText,
  List<AiTranscriptSegment> segments,
  List<AiTimedWord> words,
) {
  if (explicitText.isNotEmpty) return explicitText;
  if (segments.isNotEmpty) {
    return segments.map((AiTranscriptSegment s) => s.text).join(' ');
  }
  return words.map((AiTimedWord w) => w.text).join(' ');
}

/// Dispatches normalization for all 6 STT providers and chat completions.
AiRawTranscript normalizeAiTranscript({
  required AiSubtitleProvider provider,
  required AiSubtitleRouteMode routeMode,
  required Map<String, Object?> json,
  bool wordLevel = false,
}) {
  if (routeMode == AiSubtitleRouteMode.chat) {
    final Map<String, Object?> payload = parseChatTranscriptPayload(json);
    return normalizeOpenAiTranscript(payload);
  }
  return switch (provider) {
    AiSubtitleProvider.groq ||
    AiSubtitleProvider.openrouter ||
    AiSubtitleProvider.custom => normalizeOpenAiTranscript(json),
    AiSubtitleProvider.cloudflare => normalizeCloudflareTranscript(json),
    AiSubtitleProvider.deepgram => normalizeDeepgramTranscript(json),
    AiSubtitleProvider.deepinfra => normalizeDeepInfraTranscript(
      json,
      wordLevel: wordLevel,
    ),
  };
}

/// Normalizes OpenAI / Groq `verbose_json` transcripts.
AiRawTranscript normalizeOpenAiTranscript(Map<String, Object?> json) {
  final String explicitText = _readNonEmptyString(json['text']) ?? '';
  final String? language = _readNonEmptyString(json['language']);
  final double? durationSec = _asFiniteDouble(json['duration']);

  List<AiTranscriptSegment> segments = <AiTranscriptSegment>[];
  List<AiTimedWord> words = <AiTimedWord>[];
  final List<String> warnings = <String>[];
  final Map<String, String> errors = <String, String>{};

  final Object? rawWords = json['words'];
  if (rawWords != null) {
    try {
      words = _parseWordsArray(rawWords);
    } on FormatException catch (e) {
      errors['words'] = e.message;
    }
  }

  final Object? rawSegments = json['segments'];
  if (rawSegments != null) {
    try {
      segments = _parseSegmentsArray(rawSegments);
      if (words.isEmpty) {
        final List<AiTimedWord> nested = <AiTimedWord>[
          for (final AiTranscriptSegment seg in segments) ...seg.words,
        ];
        if (nested.isNotEmpty) words = nested;
      }
    } on FormatException catch (e) {
      errors['segments'] = e.message;
    }
  }

  if (segments.isEmpty && words.isEmpty) {
    if (errors.isNotEmpty) {
      final String detail = errors.entries
          .map((MapEntry<String, String> e) => '${e.key}: ${e.value}')
          .join('; ');
      throw FormatException(
        'Invalid provider timestamps ($detail). Use a model/endpoint returning '
        'real timestamps.',
      );
    }
    throw const FormatException(
      'Provider returned text without real timestamps. Synchronized subtitles '
      'require a model and response format that include timestamps.',
    );
  }

  if (errors.containsKey('words')) {
    warnings.add(
      'Invalid word timestamps; falling back to segment timestamps returned by '
      'the provider.',
    );
  }
  if (errors.containsKey('segments')) {
    warnings.add(
      'Invalid segment timestamps; falling back to word timestamps returned by '
      'the provider.',
    );
  }

  return AiRawTranscript(
    text: _synthesizeText(explicitText, segments, words),
    language: language,
    durationSec: durationSec,
    segments: segments,
    words: words,
    warnings: warnings,
  );
}

/// Normalizes Cloudflare Workers AI Whisper and Deepgram-via-Cloudflare payloads.
AiRawTranscript normalizeCloudflareTranscript(Map<String, Object?> json) {
  if (json['success'] == false) {
    String detail = 'Cloudflare Workers AI returned an error.';
    final Object? rawErrors = json['errors'];
    if (rawErrors is List && rawErrors.isNotEmpty) {
      final Map<String, Object?>? first = _asStringMap(rawErrors.first);
      final String? msg = _readNonEmptyString(first?['message']);
      if (msg != null) detail = msg;
    }
    throw FormatException(detail);
  }

  final Map<String, Object?> payload = _asStringMap(json['result']) ?? json;

  // `@cf/deepgram/nova-3` wraps Deepgram's native JSON inside `result`.
  final Map<String, Object?>? nestedResults = _asStringMap(payload['results']);
  if (nestedResults != null &&
      (nestedResults.containsKey('utterances') ||
          nestedResults.containsKey('channels'))) {
    return normalizeDeepgramTranscript(payload);
  }

  final Map<String, Object?>? info = _asStringMap(
    payload['transcription_info'],
  );
  final String? language =
      _readNonEmptyString(info?['language']) ??
      _readNonEmptyString(payload['language']);
  final double? durationSec =
      _asFiniteDouble(info?['duration']) ??
      _asFiniteDouble(payload['duration']);
  final String explicitText = _readNonEmptyString(payload['text']) ?? '';

  List<AiTranscriptSegment> segments = <AiTranscriptSegment>[];
  List<AiTimedWord> words = <AiTimedWord>[];
  final List<String> warnings = <String>[];
  final Map<String, String> errors = <String, String>{};

  final Object? rawWords = payload['words'];
  if (rawWords != null) {
    try {
      words = _parseWordsArray(rawWords);
    } on FormatException catch (e) {
      errors['words'] = e.message;
    }
  }

  final Object? rawSegments = payload['segments'];
  if (rawSegments != null) {
    try {
      segments = _parseSegmentsArray(rawSegments);
      if (words.isEmpty) {
        final List<AiTimedWord> nested = <AiTimedWord>[
          for (final AiTranscriptSegment seg in segments) ...seg.words,
        ];
        if (nested.isNotEmpty) words = nested;
      }
    } on FormatException catch (e) {
      errors['segments'] = e.message;
    }
  }

  if (segments.isEmpty && words.isEmpty) {
    final String? vtt = _readNonEmptyString(payload['vtt']);
    if (vtt != null) {
      segments = parseWebVttCues(vtt);
      if (segments.isNotEmpty) {
        warnings.add('Parsed Cloudflare VTT fallback cues.');
      }
    }
  }

  if (segments.isEmpty && words.isEmpty) {
    if (errors.isNotEmpty) {
      final String detail = errors.entries
          .map((MapEntry<String, String> e) => '${e.key}: ${e.value}')
          .join('; ');
      throw FormatException('Invalid Cloudflare timestamps ($detail).');
    }
    throw const FormatException(
      'Cloudflare Workers AI returned text without real timestamps.',
    );
  }

  if (errors.containsKey('words')) {
    warnings.add(
      'Invalid word timestamps; falling back to segment timestamps.',
    );
  }
  if (errors.containsKey('segments')) {
    warnings.add(
      'Invalid segment timestamps; falling back to word timestamps.',
    );
  }

  return AiRawTranscript(
    text: _synthesizeText(explicitText, segments, words),
    language: language,
    durationSec: durationSec,
    segments: segments,
    words: words,
    warnings: warnings,
  );
}

/// Normalizes Deepgram `/v1/listen` transcripts (`utterances[]` +
/// `alternatives[0].words[]` using `punctuated_word ?? word`).
AiRawTranscript normalizeDeepgramTranscript(Map<String, Object?> json) {
  final Map<String, Object?>? metadata = _asStringMap(json['metadata']);
  final double? durationSec = _asFiniteDouble(metadata?['duration']);
  final Map<String, Object?>? results = _asStringMap(json['results']);
  if (results == null) {
    throw const FormatException('Deepgram response is missing "results".');
  }

  String? language;
  String explicitText = '';
  List<AiTimedWord> words = <AiTimedWord>[];
  List<AiTranscriptSegment> segments = <AiTranscriptSegment>[];
  final List<String> warnings = <String>[];

  final Object? rawChannels = results['channels'];
  Map<String, Object?>? firstAlt;
  if (rawChannels is List && rawChannels.isNotEmpty) {
    final Map<String, Object?>? firstChannel = _asStringMap(rawChannels.first);
    language = _readNonEmptyString(firstChannel?['detected_language']);
    final Object? rawAlts = firstChannel?['alternatives'];
    if (rawAlts is List && rawAlts.isNotEmpty) {
      firstAlt = _asStringMap(rawAlts.first);
      explicitText = _readNonEmptyString(firstAlt?['transcript']) ?? '';
      final Object? rawWords = firstAlt?['words'];
      if (rawWords != null) {
        try {
          words = _parseWordsArray(rawWords, deepgramWord: true);
        } on FormatException catch (_) {
          warnings.add(
            'Invalid Deepgram word timestamps; falling back to utterances.',
          );
        }
      }
    }
  }

  final Object? rawUtterances = results['utterances'];
  if (rawUtterances is List && rawUtterances.isNotEmpty) {
    try {
      segments = _parseSegmentsArray(rawUtterances, deepgramWord: true);
      if (language == null) {
        final Map<String, Object?>? firstUtt = _asStringMap(
          rawUtterances.first,
        );
        language = _readNonEmptyString(firstUtt?['language']);
      }
    } on FormatException catch (_) {
      warnings.add(
        'Invalid Deepgram utterance timestamps; falling back to words.',
      );
    }
  } else if (firstAlt != null) {
    // Fallback to paragraphs.sentences when utterances are absent.
    final Map<String, Object?>? paragraphsObj = _asStringMap(
      firstAlt['paragraphs'],
    );
    final Object? paragraphsList = paragraphsObj?['paragraphs'];
    if (paragraphsList is List) {
      final List<Object?> sentences = <Object?>[];
      for (final Object? para in paragraphsList) {
        final Map<String, Object?>? paraMap = _asStringMap(para);
        final Object? rawSentences = paraMap?['sentences'];
        if (rawSentences is List) sentences.addAll(rawSentences);
      }
      if (sentences.isNotEmpty) {
        try {
          segments = _parseSegmentsArray(sentences, deepgramWord: true);
        } on FormatException catch (_) {
          warnings.add('Invalid Deepgram paragraph sentence timestamps.');
        }
      }
    }
  }

  if (segments.isEmpty && words.isEmpty) {
    throw const FormatException(
      'Deepgram returned text without real timestamps.',
    );
  }

  return AiRawTranscript(
    text: _synthesizeText(explicitText, segments, words),
    language: language,
    durationSec: durationSec,
    segments: segments,
    words: words,
    warnings: warnings,
  );
}

/// Normalizes DeepInfra `/v1/inference` transcripts supporting `chunks`,
/// `segments`, and `words`.
AiRawTranscript normalizeDeepInfraTranscript(
  Map<String, Object?> json, {
  bool wordLevel = false,
}) {
  final String explicitText = _readNonEmptyString(json['text']) ?? '';
  final String? language = _readNonEmptyString(json['language']);
  final double? durationSec = _asFiniteDouble(json['duration']);

  List<AiTranscriptSegment> segments = <AiTranscriptSegment>[];
  List<AiTimedWord> words = <AiTimedWord>[];
  final List<String> warnings = <String>[];
  final Map<String, String> errors = <String, String>{};

  final Object? rawWords = json['words'];
  if (rawWords != null) {
    try {
      words = _parseWordsArray(rawWords);
    } on FormatException catch (e) {
      errors['words'] = e.message;
    }
  }

  final Object? rawSegments = json['segments'];
  final Object? rawChunks = json['chunks'];
  if (rawSegments != null) {
    try {
      segments = _parseSegmentsArray(rawSegments);
      if (words.isEmpty) {
        final List<AiTimedWord> nested = <AiTimedWord>[
          for (final AiTranscriptSegment seg in segments) ...seg.words,
        ];
        if (nested.isNotEmpty) words = nested;
      }
    } on FormatException catch (e) {
      errors['segments'] = e.message;
    }
  } else if (rawChunks != null) {
    if (wordLevel) {
      try {
        words = _parseWordsArray(rawChunks);
      } on FormatException catch (e) {
        errors['chunks'] = e.message;
      }
    } else {
      try {
        segments = _parseSegmentsArray(rawChunks);
      } on FormatException catch (e) {
        errors['chunks'] = e.message;
      }
    }
  }

  if (segments.isEmpty && words.isEmpty) {
    if (errors.isNotEmpty) {
      final String detail = errors.entries
          .map((MapEntry<String, String> e) => '${e.key}: ${e.value}')
          .join('; ');
      throw FormatException('Invalid DeepInfra timestamps ($detail).');
    }
    throw const FormatException(
      'DeepInfra returned text without real timestamps.',
    );
  }

  return AiRawTranscript(
    text: _synthesizeText(explicitText, segments, words),
    language: language,
    durationSec: durationSec,
    segments: segments,
    words: words,
    warnings: warnings,
  );
}

/// Extracts and validates the JSON transcript payload inside an OpenRouter or
/// Custom `/chat/completions` response.
Map<String, Object?> parseChatTranscriptPayload(Map<String, Object?> response) {
  final Object? rawChoices = response['choices'];
  if (rawChoices is! List || rawChoices.isEmpty) {
    throw const FormatException(
      'The chat model did not return a transcription choice.',
    );
  }
  final Map<String, Object?>? choice = _asStringMap(rawChoices.first);
  if (choice == null) {
    throw const FormatException(
      'The chat model did not return a transcription choice.',
    );
  }
  if (choice['finish_reason'] == 'length') {
    throw const FormatException(
      'Chat transcription was truncated by max tokens. Use a shorter audio clip.',
    );
  }

  final Map<String, Object?>? message = _asStringMap(choice['message']);
  if (message == null) {
    throw const FormatException(
      'The chat model did not return a transcription message.',
    );
  }
  final Object? refusal = message['refusal'];
  if (refusal != null && (refusal is! String || refusal.trim().isNotEmpty)) {
    throw const FormatException(
      'The chat model refused to transcribe this audio.',
    );
  }

  final Object? content = message['content'];
  String text = '';
  if (content is String) {
    text = content;
  } else if (content is List) {
    final List<String> parts = <String>[];
    for (final Object? part in content) {
      final Map<String, Object?>? partMap = _asStringMap(part);
      if (partMap != null &&
          partMap['type'] == 'text' &&
          partMap['text'] is String) {
        parts.add(partMap['text'] as String);
      }
    }
    text = parts.join('\n');
  }

  final String trimmed = text.trim();
  if (trimmed.isEmpty) {
    throw const FormatException(
      'The chat model returned an empty transcription.',
    );
  }

  final String unwrapped = _stripMarkdownJsonFence(trimmed);
  final Object? decoded;
  try {
    decoded = jsonDecode(unwrapped);
  } catch (_) {
    throw const FormatException(
      'The chat model returned plain text without valid JSON timestamps. Choose '
      'a timestamp-capable model.',
    );
  }

  final Map<String, Object?>? parsed = _asStringMap(decoded);
  if (parsed == null) {
    throw const FormatException(
      'The chat model returned plain text without valid JSON timestamps. Choose '
      'a timestamp-capable model.',
    );
  }

  for (final String key in const <String>['segments', 'words']) {
    final Object? field = parsed[key];
    if (field != null && field is! List) {
      throw FormatException(
        'The chat model returned an invalid "$key" timestamp field.',
      );
    }
  }
  return parsed;
}

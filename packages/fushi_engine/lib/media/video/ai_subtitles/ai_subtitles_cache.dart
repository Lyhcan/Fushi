/// Pure Dart atomic, multi-island, resumable disk cache for AI STT subtitles.
///
/// Storage layout under an injectable [Directory]:
/// - `<root>/complete/<stem>.json` — promoted 100% complete transcripts
/// - `<root>/partial/<stem>.json` — resumable multi-island chunk caches
/// - `<root>/partial/<stem>.regen.json` — isolated regeneration progress so
///   cancelling `Regenerate` preserves the previous complete track intact
///
/// All writes are atomic (`.tmp.<12hex>` sibling + `flushSync` + `closeSync`
/// + `renameSync`) and safe against Windows `MAX_PATH` limits.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_config.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_merger.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_text.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_transcript.dart';

const String kAiCacheCompleteDir = 'complete';
const String kAiCachePartialDir = 'partial';
const int kAiCacheSchemaVersion = 1;
const int kAiCompactCacheKeyLen = 32;
// `/partial/<64hex>.regen.json` (85 chars) + separator overhead.
const int kAiFullCacheMaxSuffixUtf16 = 88;
const double kAiReleaseDurationJitterToleranceSec = 4.0;
const double kAiPartialPlanDurationToleranceSec = 5.0;

final math.Random _kSecureRandom = _createRandom();
int _tmpWriteSeq = 0;

math.Random _createRandom() {
  try {
    return math.Random.secure();
  } catch (_) {
    return math.Random();
  }
}

/// Validates that [key] is a 64-character lowercase SHA-256 hex digest.
bool isValidAiCacheKey(String key) {
  if (key.length != 64) return false;
  for (int i = 0; i < key.length; i++) {
    final int c = key.codeUnitAt(i);
    final bool isDigit = c >= 0x30 && c <= 0x39;
    final bool isLowerHex = c >= 0x61 && c <= 0x66;
    if (!isDigit && !isLowerHex) return false;
  }
  return true;
}

String _nextTempFileName() {
  _tmpWriteSeq = (_tmpWriteSeq + 1) & 0xFFFF;
  final int a = _kSecureRandom.nextInt(0x1000000);
  final int b = _kSecureRandom.nextInt(0x10000);
  final String hex =
      '${a.toRadixString(16).padLeft(6, '0')}'
      '${b.toRadixString(16).padLeft(4, '0')}'
      '${_tmpWriteSeq.toRadixString(16).padLeft(2, '0')}';
  return '.tmp.${hex.substring(0, 12)}';
}

/// Atomically writes [bytes] to [dest] via a sibling `.tmp.<12hex>` file with
/// `flushSync`, `closeSync`, and `renameSync`. Cleans up temp files on error.
void atomicWriteBytesSync(File dest, List<int> bytes) {
  final Directory parent = dest.parent;
  if (!parent.existsSync()) {
    parent.createSync(recursive: true);
  }
  final File tmp = File(p.join(parent.path, _nextTempFileName()));
  RandomAccessFile? raf;
  try {
    raf = tmp.openSync(mode: FileMode.writeOnly);
    raf.writeFromSync(bytes);
    raf.flushSync();
    raf.closeSync();
    raf = null;
    tmp.renameSync(dest.path);
  } catch (_) {
    try {
      raf?.closeSync();
    } catch (_) {}
    try {
      if (tmp.existsSync()) tmp.deleteSync();
    } catch (_) {}
    rethrow;
  }
}

/// Async convenience wrapper around [atomicWriteBytesSync].
Future<void> atomicWriteBytes(File dest, List<int> bytes) async {
  atomicWriteBytesSync(dest, bytes);
}

/// Time interval in seconds covered by one or more completed chunks.
@immutable
class AiSubtitleTimeRange {
  const AiSubtitleTimeRange(this.startSec, this.endSec);

  final double startSec;
  final double endSec;

  double get durationSec => math.max(0.0, endSec - startSec);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AiSubtitleTimeRange &&
          (other.startSec - startSec).abs() < 1e-6 &&
          (other.endSec - endSec).abs() < 1e-6;

  @override
  int get hashCode => Object.hash(startSec.round(), endSec.round());

  @override
  String toString() =>
      'AiSubtitleTimeRange(${startSec.toStringAsFixed(2)}..${endSec.toStringAsFixed(2)})';
}

/// Merges overlapping or nearly adjacent (`<= 0.05s`) time intervals.
List<AiSubtitleTimeRange> mergeAiTimeRanges(
  Iterable<AiSubtitleTimeRange> ranges,
) {
  final List<AiSubtitleTimeRange> valid =
      <AiSubtitleTimeRange>[
        for (final AiSubtitleTimeRange r in ranges)
          if (r.startSec.isFinite && r.endSec.isFinite && r.endSec > r.startSec)
            AiSubtitleTimeRange(
              math.max(0.0, r.startSec),
              math.max(0.0, r.endSec),
            ),
      ]..sort((AiSubtitleTimeRange a, AiSubtitleTimeRange b) {
        final int byStart = a.startSec.compareTo(b.startSec);
        if (byStart != 0) return byStart;
        return a.endSec.compareTo(b.endSec);
      });
  if (valid.isEmpty) return const <AiSubtitleTimeRange>[];
  final List<AiSubtitleTimeRange> merged = <AiSubtitleTimeRange>[valid.first];
  for (int i = 1; i < valid.length; i++) {
    final AiSubtitleTimeRange next = valid[i];
    final AiSubtitleTimeRange last = merged.last;
    if (next.startSec <= last.endSec + 0.05) {
      if (next.endSec > last.endSec) {
        merged[merged.length - 1] = AiSubtitleTimeRange(
          last.startSec,
          next.endSec,
        );
      }
    } else {
      merged.add(next);
    }
  }
  return List<AiSubtitleTimeRange>.unmodifiable(merged);
}

/// Stable media identity metadata stored alongside cache records.
@immutable
class AiSubtitleCacheMediaIdentity {
  const AiSubtitleCacheMediaIdentity({
    required this.episodeKey,
    this.alternateEpisodeKey,
    required this.releaseFingerprint,
    required this.audioTrackKey,
    this.audioTrackLabel = 'Default audio',
    this.audioTrackLang,
    this.audioOrdinal = 0,
    this.hasMultipleAudioTracks = false,
    this.mediaTitle = 'Untitled',
    this.season,
    this.episode,
  });

  final String episodeKey;
  final String? alternateEpisodeKey;
  final String releaseFingerprint;
  final String audioTrackKey;
  final String audioTrackLabel;
  final String? audioTrackLang;
  final int audioOrdinal;
  final bool hasMultipleAudioTracks;
  final String mediaTitle;
  final int? season;
  final int? episode;
}

/// Canonical cache descriptor hashed to SHA-256.
///
/// Deliberately excludes `audioFormat`, `deliveryMode`, `cueBreakMode`,
/// `wordsPerLine`, `maxLineLength`, `windowBackSeconds`, `windowAheadSeconds`,
/// `chunkSeconds`, `parallelRequests`, `exportFormat`, and API keys so users
/// can switch formats/delivery modes or re-format cues for free.
@immutable
class AiSubtitleCacheDescriptor {
  const AiSubtitleCacheDescriptor({
    this.version = kAiCacheSchemaVersion,
    required this.episodeKey,
    required this.releaseFingerprint,
    required this.audioTrackKey,
    required this.sourceLanguage,
    required this.provider,
    required this.routeMode,
    required this.endpointUri,
    required this.model,
    required this.providerPin,
    required this.strictNoFallback,
    required this.wordTimestamps,
    required this.prompt,
  });

  /// Builds a descriptor from [config] and [identity], normalizing endpoints so
  /// query tokens, fragments, and credentials never enter the hash.
  factory AiSubtitleCacheDescriptor.fromConfig({
    required AiSubtitlesConfig config,
    required AiSubtitleCacheMediaIdentity identity,
    String? customBaseUrl,
    AiSubtitleProvider? providerOverride,
    String? modelOverride,
  }) {
    final AiSubtitlesConfig safe = config.clamped();
    final AiSubtitleProvider targetProvider = providerOverride ?? safe.provider;
    final AiSubtitleRouteMode routeMode = safe.routeModeFor(targetProvider);
    final String model =
        (modelOverride != null && modelOverride.trim().isNotEmpty)
        ? modelOverride.trim()
        : safe.modelFor(targetProvider);
    final String rawLang = safe.language.trim().toLowerCase();
    final String sourceLang = rawLang.isEmpty ? 'auto' : rawLang;
    final String pin = switch (targetProvider) {
      AiSubtitleProvider.openrouter => safe.openRouterProviderPin.trim(),
      AiSubtitleProvider.custom => safe.customProviderPin.trim(),
      AiSubtitleProvider.groq ||
      AiSubtitleProvider.cloudflare ||
      AiSubtitleProvider.deepgram ||
      AiSubtitleProvider.deepinfra => '',
    };
    final bool strictNoFallback =
        targetProvider == AiSubtitleProvider.openrouter
        ? safe.openRouterNoFallback
        : false;
    final String endpointUri = targetProvider == AiSubtitleProvider.custom
        ? _normalizeEndpointForCache(customBaseUrl ?? '')
        : '${targetProvider.wireName}:${routeMode.wireName}';

    return AiSubtitleCacheDescriptor(
      episodeKey: identity.episodeKey.trim(),
      releaseFingerprint: identity.releaseFingerprint.trim(),
      audioTrackKey: identity.audioTrackKey.trim(),
      sourceLanguage: sourceLang,
      provider: targetProvider.wireName,
      routeMode: routeMode.wireName,
      endpointUri: endpointUri,
      model: model,
      providerPin: pin,
      strictNoFallback: strictNoFallback,
      wordTimestamps: safe.wordTimestamps,
      prompt: safe.vocabularyPrompt.trim(),
    );
  }

  final int version;
  final String episodeKey;
  final String releaseFingerprint;
  final String audioTrackKey;
  final String sourceLanguage;
  final String provider;
  final String routeMode;
  final String endpointUri;
  final String model;
  final String providerPin;
  final bool strictNoFallback;
  final bool wordTimestamps;
  final String prompt;

  Map<String, Object?> toCanonicalJson() => <String, Object?>{
    'version': version,
    'episodeKey': episodeKey,
    'releaseFingerprint': releaseFingerprint,
    'audioTrackKey': audioTrackKey,
    'sourceLanguage': sourceLanguage,
    'provider': provider,
    'routeMode': routeMode,
    'endpointUri': endpointUri,
    'model': model,
    'providerPin': providerPin,
    'strictNoFallback': strictNoFallback,
    'wordTimestamps': wordTimestamps,
    'prompt': prompt,
  };

  /// Computes the 64-character lowercase SHA-256 hex cache key.
  String computeCacheKey() {
    final String encoded = jsonEncode(toCanonicalJson());
    return sha256.convert(utf8.encode(encoded)).toString();
  }
}

String _normalizeEndpointForCache(String raw) {
  final String trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  final Uri? uri = Uri.tryParse(trimmed);
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
    return trimmed.split('?').first.split('#').first.toLowerCase();
  }
  final String scheme = uri.scheme.toLowerCase();
  final String host = uri.host.toLowerCase();
  final String portPart = uri.hasPort ? ':${uri.port}' : '';
  String pathPart = uri.path;
  while (pathPart.endsWith('/')) {
    pathPart = pathPart.substring(0, pathPart.length - 1);
  }
  return '$scheme://$host$portPart$pathPart';
}

/// One deterministic chunk cell in the shared `0..N-1` grid.
@immutable
class AiChunkPlanSpec {
  const AiChunkPlanSpec({
    required this.index,
    required this.offsetSec,
    required this.durationSec,
  });

  final int index;
  final double offsetSec;
  final double durationSec;

  double get endSec => offsetSec + durationSec;

  Map<String, Object?> toJson() => <String, Object?>{
    'index': index,
    'offsetSec': offsetSec,
    'durationSec': durationSec,
  };

  factory AiChunkPlanSpec.fromJson(Map<String, Object?> json) =>
      AiChunkPlanSpec(
        index: _readInt(json['index']),
        offsetSec: _readDouble(json['offsetSec']),
        durationSec: _readDouble(json['durationSec']),
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AiChunkPlanSpec &&
          other.index == index &&
          (other.offsetSec - offsetSec).abs() < 1e-6 &&
          (other.durationSec - durationSec).abs() < 1e-6;

  @override
  int get hashCode => Object.hash(
    index,
    (offsetSec * 1000).round(),
    (durationSec * 1000).round(),
  );

  @override
  String toString() =>
      'AiChunkPlanSpec(#$index, ${offsetSec.toStringAsFixed(2)}..${endSec.toStringAsFixed(2)})';
}

/// Metadata saved inside both complete and partial cache records.
@immutable
class AiCacheEntryMeta {
  const AiCacheEntryMeta({
    required this.episodeKey,
    this.alternateEpisodeKey,
    required this.releaseFingerprint,
    required this.audioTrackKey,
    this.audioTrackLabel = 'Default audio',
    this.audioTrackLang,
    this.audioOrdinal = 0,
    this.hasMultipleAudioTracks = false,
    this.mediaTitle = 'Untitled',
    this.season,
    this.episode,
    required this.sourceLanguage,
    this.detectedLanguage,
    required this.provider,
    required this.model,
    required this.updatedAtMs,
  });

  factory AiCacheEntryMeta.fromIdentity({
    required AiSubtitleCacheMediaIdentity identity,
    required String sourceLanguage,
    String? detectedLanguage,
    required String provider,
    required String model,
    required int updatedAtMs,
  }) => AiCacheEntryMeta(
    episodeKey: identity.episodeKey,
    alternateEpisodeKey: identity.alternateEpisodeKey,
    releaseFingerprint: identity.releaseFingerprint,
    audioTrackKey: identity.audioTrackKey,
    audioTrackLabel: identity.audioTrackLabel,
    audioTrackLang: identity.audioTrackLang,
    audioOrdinal: identity.audioOrdinal,
    hasMultipleAudioTracks: identity.hasMultipleAudioTracks,
    mediaTitle: identity.mediaTitle,
    season: identity.season,
    episode: identity.episode,
    sourceLanguage: sourceLanguage.trim().isEmpty
        ? 'auto'
        : sourceLanguage.trim(),
    detectedLanguage: detectedLanguage,
    provider: provider,
    model: model,
    updatedAtMs: updatedAtMs,
  );

  final String episodeKey;
  final String? alternateEpisodeKey;
  final String releaseFingerprint;
  final String audioTrackKey;
  final String audioTrackLabel;
  final String? audioTrackLang;
  final int audioOrdinal;
  final bool hasMultipleAudioTracks;
  final String mediaTitle;
  final int? season;
  final int? episode;
  final String sourceLanguage;
  final String? detectedLanguage;
  final String provider;
  final String model;
  final int updatedAtMs;

  AiCacheEntryMeta copyWith({String? detectedLanguage, int? updatedAtMs}) =>
      AiCacheEntryMeta(
        episodeKey: episodeKey,
        alternateEpisodeKey: alternateEpisodeKey,
        releaseFingerprint: releaseFingerprint,
        audioTrackKey: audioTrackKey,
        audioTrackLabel: audioTrackLabel,
        audioTrackLang: audioTrackLang,
        audioOrdinal: audioOrdinal,
        hasMultipleAudioTracks: hasMultipleAudioTracks,
        mediaTitle: mediaTitle,
        season: season,
        episode: episode,
        sourceLanguage: sourceLanguage,
        detectedLanguage: detectedLanguage ?? this.detectedLanguage,
        provider: provider,
        model: model,
        updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      );

  Map<String, Object?> toJson() => <String, Object?>{
    'episodeKey': episodeKey,
    if (alternateEpisodeKey != null) 'alternateEpisodeKey': alternateEpisodeKey,
    'releaseFingerprint': releaseFingerprint,
    'audioTrackKey': audioTrackKey,
    'audioTrackLabel': audioTrackLabel,
    if (audioTrackLang != null) 'audioTrackLang': audioTrackLang,
    'audioOrdinal': audioOrdinal,
    'hasMultipleAudioTracks': hasMultipleAudioTracks,
    'mediaTitle': mediaTitle,
    if (season != null) 'season': season,
    if (episode != null) 'episode': episode,
    'sourceLanguage': sourceLanguage,
    if (detectedLanguage != null) 'detectedLanguage': detectedLanguage,
    'provider': provider,
    'model': model,
    'updatedAtMs': updatedAtMs,
  };

  factory AiCacheEntryMeta.fromJson(
    Map<String, Object?> json,
  ) => AiCacheEntryMeta(
    episodeKey: (json['episodeKey'] as String?) ?? '',
    alternateEpisodeKey: json['alternateEpisodeKey'] as String?,
    releaseFingerprint: (json['releaseFingerprint'] as String?) ?? '',
    audioTrackKey: (json['audioTrackKey'] as String?) ?? '',
    audioTrackLabel: (json['audioTrackLabel'] as String?) ?? 'Default audio',
    audioTrackLang: json['audioTrackLang'] as String?,
    audioOrdinal: _readInt(json['audioOrdinal']),
    hasMultipleAudioTracks: json['hasMultipleAudioTracks'] == true,
    mediaTitle: (json['mediaTitle'] as String?) ?? 'Untitled',
    season: json['season'] is num ? (json['season']! as num).toInt() : null,
    episode: json['episode'] is num ? (json['episode']! as num).toInt() : null,
    sourceLanguage: (json['sourceLanguage'] as String?) ?? 'auto',
    detectedLanguage: json['detectedLanguage'] as String?,
    provider: (json['provider'] as String?) ?? '',
    model: (json['model'] as String?) ?? '',
    updatedAtMs: _readInt(json['updatedAtMs']),
  );
}

/// Persisted completed chunk entry inside [AiPartialCacheRecord].
@immutable
class AiPartialChunkEntry {
  const AiPartialChunkEntry({
    required this.index,
    required this.offsetSec,
    required this.durationSec,
    required this.transcript,
    required this.completedAtMs,
  });

  final int index;
  final double offsetSec;
  final double durationSec;
  final AiRawTranscript transcript;
  final int completedAtMs;

  double get endSec => offsetSec + durationSec;

  Map<String, Object?> toJson() => <String, Object?>{
    'index': index,
    'offsetSec': offsetSec,
    'durationSec': durationSec,
    'transcript': aiRawTranscriptToJson(transcript),
    'completedAtMs': completedAtMs,
  };

  factory AiPartialChunkEntry.fromJson(Map<String, Object?> json) {
    final Map<String, Object?> rawTranscript = _asStringMap(json['transcript']);
    return AiPartialChunkEntry(
      index: _readInt(json['index']),
      offsetSec: _readDouble(json['offsetSec']),
      durationSec: _readDouble(json['durationSec']),
      transcript: aiRawTranscriptFromJson(rawTranscript),
      completedAtMs: _readInt(json['completedAtMs']),
    );
  }
}

/// Persisted 100% complete transcript cache record.
@immutable
class AiCompleteCacheRecord {
  const AiCompleteCacheRecord({
    this.version = kAiCacheSchemaVersion,
    required this.key,
    required this.meta,
    required this.totalChunks,
    required this.durationSec,
    required this.transcript,
    required this.updatedAtMs,
  });

  final int version;
  final String key;
  final AiCacheEntryMeta meta;
  final int totalChunks;
  final double durationSec;
  final AiMergedTranscript transcript;
  final int updatedAtMs;

  Map<String, Object?> toJson() => <String, Object?>{
    'version': version,
    'key': key,
    'meta': meta.toJson(),
    'totalChunks': totalChunks,
    'durationSec': durationSec,
    'transcript': transcript.toJson(),
    'updatedAtMs': updatedAtMs,
  };

  factory AiCompleteCacheRecord.fromJson(Map<String, Object?> json) =>
      AiCompleteCacheRecord(
        version: _readInt(json['version'], fallback: kAiCacheSchemaVersion),
        key: (json['key'] as String?) ?? '',
        meta: AiCacheEntryMeta.fromJson(_asStringMap(json['meta'])),
        totalChunks: _readInt(json['totalChunks']),
        durationSec: _readDouble(json['durationSec']),
        transcript: AiMergedTranscript.fromJson(
          _asStringMap(json['transcript']),
        ),
        updatedAtMs: _readInt(json['updatedAtMs']),
      );
}

/// Persisted multi-island partial cache record resumable across all 3 delivery
/// modes (`playbackWindow`, `progressive`, `complete`).
@immutable
class AiPartialCacheRecord {
  AiPartialCacheRecord({
    this.version = kAiCacheSchemaVersion,
    required this.key,
    required this.meta,
    required this.audioUploadMode,
    required this.durationSec,
    required this.chunkSeconds,
    required this.overlapSec,
    required List<AiChunkPlanSpec> plan,
    required Map<int, AiPartialChunkEntry> completedParts,
    required this.updatedAtMs,
  }) : plan = List<AiChunkPlanSpec>.unmodifiable(plan),
       completedParts = Map<int, AiPartialChunkEntry>.unmodifiable(
         completedParts,
       );

  final int version;
  final String key;
  final AiCacheEntryMeta meta;
  final AiSubtitleAudioUploadMode audioUploadMode;
  final double durationSec;
  final int chunkSeconds;
  final double overlapSec;
  final List<AiChunkPlanSpec> plan;
  final Map<int, AiPartialChunkEntry> completedParts;
  final int updatedAtMs;

  bool get isComplete =>
      plan.isNotEmpty &&
      plan.every(
        (AiChunkPlanSpec spec) => completedParts.containsKey(spec.index),
      );

  List<AiSubtitleTimeRange> get coveredRanges =>
      mergeAiTimeRanges(<AiSubtitleTimeRange>[
        for (final AiPartialChunkEntry entry in completedParts.values)
          AiSubtitleTimeRange(entry.offsetSec, entry.endSec),
      ]);

  AiPartialCacheRecord copyWith({
    AiCacheEntryMeta? meta,
    Map<int, AiPartialChunkEntry>? completedParts,
    int? updatedAtMs,
  }) => AiPartialCacheRecord(
    version: version,
    key: key,
    meta: meta ?? this.meta,
    audioUploadMode: audioUploadMode,
    durationSec: durationSec,
    chunkSeconds: chunkSeconds,
    overlapSec: overlapSec,
    plan: plan,
    completedParts: completedParts ?? this.completedParts,
    updatedAtMs: updatedAtMs ?? this.updatedAtMs,
  );

  Map<String, Object?> toJson() {
    final List<int> sortedKeys = completedParts.keys.toList()..sort();
    return <String, Object?>{
      'version': version,
      'key': key,
      'meta': meta.toJson(),
      'audioUploadMode': audioUploadMode.wireName,
      'durationSec': durationSec,
      'chunkSeconds': chunkSeconds,
      'overlapSec': overlapSec,
      'plan': <Map<String, Object?>>[
        for (final AiChunkPlanSpec spec in plan) spec.toJson(),
      ],
      'completedParts': <String, Map<String, Object?>>{
        for (final int idx in sortedKeys) '$idx': completedParts[idx]!.toJson(),
      },
      'updatedAtMs': updatedAtMs,
    };
  }

  factory AiPartialCacheRecord.fromJson(Map<String, Object?> json) {
    final Object? rawPlan = json['plan'];
    final List<AiChunkPlanSpec> plan = <AiChunkPlanSpec>[
      if (rawPlan is List)
        for (final Object? item in rawPlan)
          AiChunkPlanSpec.fromJson(_asStringMap(item)),
    ];
    final Map<String, Object?> rawParts = _asStringMap(json['completedParts']);
    final Map<int, AiPartialChunkEntry> parts = <int, AiPartialChunkEntry>{};
    rawParts.forEach((String k, Object? v) {
      final int? idx = int.tryParse(k);
      if (idx != null) {
        parts[idx] = AiPartialChunkEntry.fromJson(_asStringMap(v));
      }
    });
    return AiPartialCacheRecord(
      version: _readInt(json['version'], fallback: kAiCacheSchemaVersion),
      key: (json['key'] as String?) ?? '',
      meta: AiCacheEntryMeta.fromJson(_asStringMap(json['meta'])),
      audioUploadMode: AiSubtitleAudioUploadMode.fromWire(
        json['audioUploadMode'],
      ),
      durationSec: _readDouble(json['durationSec']),
      chunkSeconds: _readInt(json['chunkSeconds'], fallback: 120),
      overlapSec: _readDouble(json['overlapSec'], fallback: 1.5),
      plan: plan,
      completedParts: parts,
      updatedAtMs: _readInt(json['updatedAtMs']),
    );
  }
}

/// Lightweight summary returned by [AiSubtitleCacheStore.listForMedia].
@immutable
class AiCachedTrackSummary {
  const AiCachedTrackSummary({
    required this.key,
    required this.isPartial,
    required this.exactRelease,
    required this.matchesActiveAudio,
    required this.matchesActiveKey,
    required this.completedChunks,
    required this.totalChunks,
    required this.percent,
    this.coveredRanges = const <AiSubtitleTimeRange>[],
    this.language,
    required this.model,
    required this.provider,
    required this.audioTrackKey,
    required this.audioTrackLabel,
    this.audioTrackLang,
    required this.audioOrdinal,
    required this.hasMultipleAudioTracks,
    required this.mediaTitle,
    this.season,
    this.episode,
    required this.updatedAtMs,
  });

  final String key;
  final bool isPartial;
  final bool exactRelease;
  final bool matchesActiveAudio;
  final bool matchesActiveKey;
  final int completedChunks;
  final int totalChunks;
  final int percent;
  final List<AiSubtitleTimeRange> coveredRanges;
  final String? language;
  final String model;
  final String provider;
  final String audioTrackKey;
  final String audioTrackLabel;
  final String? audioTrackLang;
  final int audioOrdinal;
  final bool hasMultipleAudioTracks;
  final String mediaTitle;
  final int? season;
  final int? episode;
  final int updatedAtMs;
}

/// Complete or merged partial transcript loaded from disk.
@immutable
class AiLoadedCachedTranscript {
  const AiLoadedCachedTranscript({
    required this.summary,
    required this.transcript,
  });

  final AiCachedTrackSummary summary;
  final AiMergedTranscript transcript;
}

/// Summary statistics for cache storage under [AiSubtitleCacheStore.rootDir].
@immutable
class AiCacheStorageStats {
  const AiCacheStorageStats({
    required this.completeCount,
    required this.partialCount,
    required this.totalBytes,
  });

  final int completeCount;
  final int partialCount;
  final int totalBytes;
}

({String base, int? durationSec}) _stripDurSuffix(String value) {
  final int idx = value.lastIndexOf('|dur:');
  if (idx < 0) return (base: value, durationSec: null);
  final int? parsed = int.tryParse(value.substring(idx + 5));
  if (parsed == null) return (base: value, durationSec: null);
  return (base: value.substring(0, idx), durationSec: parsed);
}

/// Returns true when two release fingerprints refer to the same release,
/// tolerating up to ±4 seconds of duration jitter (`|dur:<sec>`).
bool releaseFingerprintsMatch(String stored, String current) {
  if (stored == current) return true;
  final ({String base, int? durationSec}) a = _stripDurSuffix(stored);
  final ({String base, int? durationSec}) b = _stripDurSuffix(current);
  if (a.durationSec != null && b.durationSec != null) {
    final bool withinTolerance =
        a.durationSec! > 0 &&
        b.durationSec! > 0 &&
        (a.durationSec! - b.durationSec!).abs() <=
            kAiReleaseDurationJitterToleranceSec;
    if (!withinTolerance) return false;
    if (a.base == b.base) return true;
    if (a.base.startsWith('release:') && b.base.startsWith('release:')) {
      final int pipeA = a.base.indexOf('|');
      final int pipeB = b.base.indexOf('|');
      if (pipeA >= 0 && pipeB >= 0) {
        final String sigA = a.base.substring(pipeA + 1);
        final String sigB = b.base.substring(pipeB + 1);
        return sigA == sigB && sigA.split('|').any((String p) => p.isNotEmpty);
      }
    }
    return false;
  }
  return false;
}

/// Returns true when two audio track keys represent the same track, tolerating
/// missing optional codec metadata on either side.
bool audioTrackKeysMatch(String stored, String current) {
  if (stored == current) return true;
  if (stored.startsWith('idx:') && current.startsWith('idx:')) {
    final int idxA = stored.indexOf('|codec:');
    final int idxB = current.indexOf('|codec:');
    if (idxA >= 0 && idxB >= 0) {
      final String headA = stored.substring(0, idxA);
      final String headB = current.substring(0, idxB);
      final String codecA = stored.substring(idxA + 7);
      final String codecB = current.substring(idxB + 7);
      return headA == headB &&
          (codecA.isEmpty || codecB.isEmpty || codecA == codecB);
    }
  }
  return false;
}

/// Checks whether an existing partial cache record can be resumed against the
/// current grid. Deliberately independent of `deliveryMode` and `audioFormat`
/// so switching `Playback Window -> Progressive -> Complete` reuses 100% of
/// already completed islands.
bool arePartialPlansCompatible(
  AiPartialCacheRecord existing, {
  required AiSubtitleAudioUploadMode audioUploadMode,
  required double durationSec,
  required int chunkSeconds,
  required double overlapSec,
  required List<AiChunkPlanSpec> expectedPlan,
}) {
  if (existing.audioUploadMode != audioUploadMode) return false;
  if ((existing.durationSec - durationSec).abs() >
      kAiPartialPlanDurationToleranceSec) {
    return false;
  }
  if (existing.plan.isEmpty || existing.plan.length != expectedPlan.length) {
    return false;
  }
  if (existing.chunkSeconds != chunkSeconds) return false;
  if ((existing.overlapSec - overlapSec).abs() > 0.01) return false;
  return true;
}

/// Selects a cached subtitle for automatic loading.
///
/// Strictly restricts auto-selection to **complete**, **exactRelease**, and
/// **matchesActiveAudio** tracks — never auto-selects partials or other
/// releases.
AiCachedTrackSummary? selectPreferredCachedTrack(
  List<AiCachedTrackSummary> tracks, {
  required bool preferCachedOnLoad,
}) {
  if (!preferCachedOnLoad) return null;
  final List<AiCachedTrackSummary> candidates = <AiCachedTrackSummary>[
    for (final AiCachedTrackSummary track in tracks)
      if (!track.isPartial && track.exactRelease && track.matchesActiveAudio)
        track,
  ];
  if (candidates.isEmpty) return null;
  candidates.sort((AiCachedTrackSummary a, AiCachedTrackSummary b) {
    if (a.matchesActiveKey != b.matchesActiveKey) {
      return a.matchesActiveKey ? -1 : 1;
    }
    return b.updatedAtMs.compareTo(a.updatedAtMs);
  });
  return candidates.first;
}

/// Disk-backed cache store managing `complete/`, `partial/`, and `.regen.json`.
class AiSubtitleCacheStore {
  AiSubtitleCacheStore({required this.rootDir, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final Directory rootDir;
  final DateTime Function() _clock;

  Directory get completeDir =>
      Directory(p.join(rootDir.path, kAiCacheCompleteDir));
  Directory get partialDir =>
      Directory(p.join(rootDir.path, kAiCachePartialDir));

  bool get _useCompactNames =>
      rootDir.path.length + kAiFullCacheMaxSuffixUtf16 >
      kAiSafeMaxFullPathUtf16;

  String _keyStem(String key, {required bool compact}) =>
      (compact && key.length > kAiCompactCacheKeyLen)
      ? key.substring(0, kAiCompactCacheKeyLen)
      : key;

  File _completeFile(String key) {
    final String stem = _keyStem(key, compact: _useCompactNames);
    return File(p.join(completeDir.path, '$stem.json'));
  }

  List<File> _completeCandidates(String key) {
    final File full = File(p.join(completeDir.path, '$key.json'));
    final File compact = File(
      p.join(completeDir.path, '${_keyStem(key, compact: true)}.json'),
    );
    return _useCompactNames ? <File>[compact, full] : <File>[full, compact];
  }

  File _partialFile(String key, {required bool regen}) {
    final String suffix = regen ? '.regen.json' : '.json';
    final String stem = _keyStem(key, compact: _useCompactNames);
    return File(p.join(partialDir.path, '$stem$suffix'));
  }

  List<File> _partialCandidates(String key, {required bool regen}) {
    final String suffix = regen ? '.regen.json' : '.json';
    final File full = File(p.join(partialDir.path, '$key$suffix'));
    final File compact = File(
      p.join(partialDir.path, '${_keyStem(key, compact: true)}$suffix'),
    );
    return _useCompactNames ? <File>[compact, full] : <File>[full, compact];
  }

  void _requireValidKey(String key) {
    if (!isValidAiCacheKey(key)) {
      throw FormatException('Invalid AI subtitle cache key: $key');
    }
  }

  AiCompleteCacheRecord? readComplete(String key) {
    _requireValidKey(key);
    for (final File file in _completeCandidates(key)) {
      if (!file.existsSync()) continue;
      try {
        final Object? decoded = jsonDecode(file.readAsStringSync());
        return AiCompleteCacheRecord.fromJson(_asStringMap(decoded));
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  void writeComplete(AiCompleteCacheRecord record) {
    _requireValidKey(record.key);
    final List<int> bytes = utf8.encode(jsonEncode(record.toJson()));
    atomicWriteBytesSync(_completeFile(record.key), bytes);
  }

  void deleteComplete(String key) {
    _requireValidKey(key);
    for (final File file in _completeCandidates(key)) {
      try {
        if (file.existsSync()) file.deleteSync();
      } catch (_) {}
    }
  }

  AiPartialCacheRecord? readPartial(String key, {bool regen = false}) {
    _requireValidKey(key);
    for (final File file in _partialCandidates(key, regen: regen)) {
      if (!file.existsSync()) continue;
      try {
        final Object? decoded = jsonDecode(file.readAsStringSync());
        return AiPartialCacheRecord.fromJson(_asStringMap(decoded));
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  void writePartial(AiPartialCacheRecord record, {bool regen = false}) {
    _requireValidKey(record.key);
    final List<int> bytes = utf8.encode(jsonEncode(record.toJson()));
    atomicWriteBytesSync(_partialFile(record.key, regen: regen), bytes);
  }

  void deletePartial(String key, {bool includeRegen = true}) {
    _requireValidKey(key);
    for (final File file in _partialCandidates(key, regen: false)) {
      try {
        if (file.existsSync()) file.deleteSync();
      } catch (_) {}
    }
    if (includeRegen) {
      deleteRegenPartial(key);
    }
  }

  void deleteRegenPartial(String key) {
    _requireValidKey(key);
    for (final File file in _partialCandidates(key, regen: true)) {
      try {
        if (file.existsSync()) file.deleteSync();
      } catch (_) {}
    }
  }

  /// Promotes a 100% completed [partial] record into `complete/<key>.json`
  /// atomically, then deletes both `partial/<key>.json` and `.regen.json`.
  AiCompleteCacheRecord promotePartialToComplete(AiPartialCacheRecord partial) {
    _requireValidKey(partial.key);
    if (!partial.isComplete) {
      throw StateError(
        'Cannot promote incomplete partial cache '
        '(${partial.completedParts.length}/${partial.plan.length}).',
      );
    }
    final List<AiChunkTranscriptPart> parts = <AiChunkTranscriptPart>[
      for (final AiChunkPlanSpec spec in partial.plan)
        AiChunkTranscriptPart(
          offsetSec: partial.completedParts[spec.index]!.offsetSec,
          durationSec: partial.completedParts[spec.index]!.durationSec,
          transcript: partial.completedParts[spec.index]!.transcript,
        ),
    ];
    final AiMergedTranscript merged = mergeTranscriptChunks(parts);
    final int nowMs = _clock().millisecondsSinceEpoch;
    final String? detectedLang =
        merged.language ?? partial.meta.detectedLanguage;
    final AiCompleteCacheRecord record = AiCompleteCacheRecord(
      key: partial.key,
      meta: partial.meta.copyWith(
        detectedLanguage: detectedLang,
        updatedAtMs: nowMs,
      ),
      totalChunks: partial.plan.length,
      durationSec: partial.durationSec,
      transcript: merged,
      updatedAtMs: nowMs,
    );
    writeComplete(record);
    deletePartial(partial.key, includeRegen: true);
    return record;
  }

  /// Lists all valid complete and resumable partial cache tracks matching
  /// [identity] (by `episodeKey` or `alternateEpisodeKey`). Skips `.regen.json`
  /// and `.tmp.*` files.
  List<AiCachedTrackSummary> listForMedia({
    required AiSubtitleCacheMediaIdentity identity,
    String? activeCacheKey,
  }) {
    final Set<String> completeKeys = <String>{};
    final List<AiCachedTrackSummary> tracks = <AiCachedTrackSummary>[];

    if (completeDir.existsSync()) {
      for (final FileSystemEntity entity in completeDir.listSync()) {
        if (entity is! File) continue;
        final String name = p.basename(entity.path);
        if (!name.endsWith('.json') || name.contains('.tmp.')) continue;
        try {
          final AiCompleteCacheRecord record = AiCompleteCacheRecord.fromJson(
            _asStringMap(jsonDecode(entity.readAsStringSync())),
          );
          if (!isValidAiCacheKey(record.key)) continue;
          completeKeys.add(record.key);
          if (!_episodeMatches(record.meta, identity)) continue;
          final bool exactRelease = releaseFingerprintsMatch(
            record.meta.releaseFingerprint,
            identity.releaseFingerprint,
          );
          final bool matchesActiveAudio = audioTrackKeysMatch(
            record.meta.audioTrackKey,
            identity.audioTrackKey,
          );
          final bool matchesActiveKey = activeCacheKey == record.key;
          final List<AiSubtitleTimeRange> covered = record.durationSec > 0
              ? <AiSubtitleTimeRange>[
                  AiSubtitleTimeRange(0.0, record.durationSec),
                ]
              : const <AiSubtitleTimeRange>[];
          tracks.add(
            AiCachedTrackSummary(
              key: record.key,
              isPartial: false,
              exactRelease: exactRelease,
              matchesActiveAudio: matchesActiveAudio,
              matchesActiveKey: matchesActiveKey,
              completedChunks: record.totalChunks,
              totalChunks: record.totalChunks,
              percent: 100,
              coveredRanges: covered,
              language: _resolveSummaryLanguage(
                record.transcript.language,
                record.meta,
              ),
              model: record.meta.model,
              provider: record.meta.provider,
              audioTrackKey: record.meta.audioTrackKey,
              audioTrackLabel: record.meta.audioTrackLabel,
              audioTrackLang: record.meta.audioTrackLang,
              audioOrdinal: record.meta.audioOrdinal,
              hasMultipleAudioTracks: record.meta.hasMultipleAudioTracks,
              mediaTitle: record.meta.mediaTitle,
              season: record.meta.season,
              episode: record.meta.episode,
              updatedAtMs: record.meta.updatedAtMs,
            ),
          );
        } catch (_) {
          continue;
        }
      }
    }

    if (partialDir.existsSync()) {
      for (final FileSystemEntity entity in partialDir.listSync()) {
        if (entity is! File) continue;
        final String name = p.basename(entity.path);
        if (!name.endsWith('.json') ||
            name.endsWith('.regen.json') ||
            name.contains('.tmp.')) {
          continue;
        }
        try {
          final AiPartialCacheRecord record = AiPartialCacheRecord.fromJson(
            _asStringMap(jsonDecode(entity.readAsStringSync())),
          );
          if (!isValidAiCacheKey(record.key)) continue;
          if (completeKeys.contains(record.key) ||
              record.completedParts.isEmpty) {
            continue;
          }
          if (!_episodeMatches(record.meta, identity)) continue;
          final bool exactRelease = releaseFingerprintsMatch(
            record.meta.releaseFingerprint,
            identity.releaseFingerprint,
          );
          final bool matchesActiveAudio = audioTrackKeysMatch(
            record.meta.audioTrackKey,
            identity.audioTrackKey,
          );
          final bool matchesActiveKey = activeCacheKey == record.key;
          final int completed = record.completedParts.length;
          final int total = math.max(record.plan.length, completed);
          String? detected;
          for (final AiPartialChunkEntry part in record.completedParts.values) {
            final String? lang = part.transcript.language;
            if (lang != null && lang.trim().isNotEmpty) {
              detected = lang.trim();
              break;
            }
          }
          tracks.add(
            AiCachedTrackSummary(
              key: record.key,
              isPartial: true,
              exactRelease: exactRelease,
              matchesActiveAudio: matchesActiveAudio,
              matchesActiveKey: matchesActiveKey,
              completedChunks: completed,
              totalChunks: total,
              percent: _partialPercent(completed, total),
              coveredRanges: record.coveredRanges,
              language: _resolveSummaryLanguage(detected, record.meta),
              model: record.meta.model,
              provider: record.meta.provider,
              audioTrackKey: record.meta.audioTrackKey,
              audioTrackLabel: record.meta.audioTrackLabel,
              audioTrackLang: record.meta.audioTrackLang,
              audioOrdinal: record.meta.audioOrdinal,
              hasMultipleAudioTracks: record.meta.hasMultipleAudioTracks,
              mediaTitle: record.meta.mediaTitle,
              season: record.meta.season,
              episode: record.meta.episode,
              updatedAtMs: record.updatedAtMs,
            ),
          );
        } catch (_) {
          continue;
        }
      }
    }

    tracks.sort((AiCachedTrackSummary a, AiCachedTrackSummary b) {
      if (a.exactRelease != b.exactRelease) {
        return a.exactRelease ? -1 : 1;
      }
      if (a.isPartial != b.isPartial) {
        return a.isPartial ? 1 : -1;
      }
      if (a.matchesActiveKey != b.matchesActiveKey) {
        return a.matchesActiveKey ? -1 : 1;
      }
      if (a.matchesActiveAudio != b.matchesActiveAudio) {
        return a.matchesActiveAudio ? -1 : 1;
      }
      return b.updatedAtMs.compareTo(a.updatedAtMs);
    });

    return tracks;
  }

  /// Loads a complete or multi-island partial transcript from disk.
  AiLoadedCachedTranscript loadCachedTranscript(
    String key, {
    required bool isPartial,
    AiSubtitleCacheMediaIdentity? identity,
    String? activeCacheKey,
  }) {
    _requireValidKey(key);
    if (!isPartial) {
      final AiCompleteCacheRecord? record = readComplete(key);
      if (record == null) {
        throw StateError('Cached AI subtitle was not found for key $key.');
      }
      final AiCachedTrackSummary summary = AiCachedTrackSummary(
        key: record.key,
        isPartial: false,
        exactRelease: identity == null
            ? true
            : releaseFingerprintsMatch(
                record.meta.releaseFingerprint,
                identity.releaseFingerprint,
              ),
        matchesActiveAudio: identity == null
            ? true
            : audioTrackKeysMatch(
                record.meta.audioTrackKey,
                identity.audioTrackKey,
              ),
        matchesActiveKey: activeCacheKey == record.key,
        completedChunks: record.totalChunks,
        totalChunks: record.totalChunks,
        percent: 100,
        coveredRanges: record.durationSec > 0
            ? <AiSubtitleTimeRange>[
                AiSubtitleTimeRange(0.0, record.durationSec),
              ]
            : const <AiSubtitleTimeRange>[],
        language: _resolveSummaryLanguage(
          record.transcript.language,
          record.meta,
        ),
        model: record.meta.model,
        provider: record.meta.provider,
        audioTrackKey: record.meta.audioTrackKey,
        audioTrackLabel: record.meta.audioTrackLabel,
        audioTrackLang: record.meta.audioTrackLang,
        audioOrdinal: record.meta.audioOrdinal,
        hasMultipleAudioTracks: record.meta.hasMultipleAudioTracks,
        mediaTitle: record.meta.mediaTitle,
        season: record.meta.season,
        episode: record.meta.episode,
        updatedAtMs: record.meta.updatedAtMs,
      );
      return AiLoadedCachedTranscript(
        summary: summary,
        transcript: record.transcript,
      );
    }

    final AiPartialCacheRecord? record = readPartial(key, regen: false);
    if (record == null) {
      throw StateError(
        'Resumable partial AI subtitle was not found for key $key.',
      );
    }
    if (record.completedParts.isEmpty) {
      throw StateError(
        'Resumable partial AI subtitle has no completed chunks yet.',
      );
    }
    final List<AiChunkTranscriptPart> parts = <AiChunkTranscriptPart>[
      for (final AiPartialChunkEntry entry in record.completedParts.values)
        AiChunkTranscriptPart(
          offsetSec: entry.offsetSec,
          durationSec: entry.durationSec,
          transcript: entry.transcript,
        ),
    ];
    final AiMergedTranscript merged = mergeTranscriptChunks(parts);
    final int completed = record.completedParts.length;
    final int total = math.max(record.plan.length, completed);
    final AiCachedTrackSummary summary = AiCachedTrackSummary(
      key: record.key,
      isPartial: true,
      exactRelease: identity == null
          ? true
          : releaseFingerprintsMatch(
              record.meta.releaseFingerprint,
              identity.releaseFingerprint,
            ),
      matchesActiveAudio: identity == null
          ? true
          : audioTrackKeysMatch(
              record.meta.audioTrackKey,
              identity.audioTrackKey,
            ),
      matchesActiveKey: activeCacheKey == record.key,
      completedChunks: completed,
      totalChunks: total,
      percent: _partialPercent(completed, total),
      coveredRanges: record.coveredRanges,
      language: _resolveSummaryLanguage(merged.language, record.meta),
      model: record.meta.model,
      provider: record.meta.provider,
      audioTrackKey: record.meta.audioTrackKey,
      audioTrackLabel: record.meta.audioTrackLabel,
      audioTrackLang: record.meta.audioTrackLang,
      audioOrdinal: record.meta.audioOrdinal,
      hasMultipleAudioTracks: record.meta.hasMultipleAudioTracks,
      mediaTitle: record.meta.mediaTitle,
      season: record.meta.season,
      episode: record.meta.episode,
      updatedAtMs: record.updatedAtMs,
    );
    return AiLoadedCachedTranscript(summary: summary, transcript: merged);
  }

  /// Removes orphaned `.tmp.*` files left behind by interrupted writes.
  int cleanupStaleTempFiles() {
    int removed = 0;
    for (final Directory dir in <Directory>[completeDir, partialDir]) {
      if (!dir.existsSync()) continue;
      for (final FileSystemEntity entity in dir.listSync()) {
        if (entity is! File) continue;
        final String name = p.basename(entity.path);
        if (!name.contains('.tmp.')) continue;
        try {
          entity.deleteSync();
          removed++;
        } catch (_) {}
      }
    }
    return removed;
  }

  /// Returns counts and total byte size of complete and partial cache files.
  AiCacheStorageStats stats() {
    int completeCount = 0;
    int partialCount = 0;
    int totalBytes = 0;

    if (completeDir.existsSync()) {
      for (final FileSystemEntity entity in completeDir.listSync()) {
        if (entity is! File) continue;
        final String name = p.basename(entity.path);
        if (!name.endsWith('.json') || name.contains('.tmp.')) continue;
        completeCount++;
        try {
          totalBytes += entity.lengthSync();
        } catch (_) {}
      }
    }
    if (partialDir.existsSync()) {
      for (final FileSystemEntity entity in partialDir.listSync()) {
        if (entity is! File) continue;
        final String name = p.basename(entity.path);
        if (!name.endsWith('.json') || name.contains('.tmp.')) continue;
        if (!name.endsWith('.regen.json')) partialCount++;
        try {
          totalBytes += entity.lengthSync();
        } catch (_) {}
      }
    }

    return AiCacheStorageStats(
      completeCount: completeCount,
      partialCount: partialCount,
      totalBytes: totalBytes,
    );
  }

  /// Deletes all complete and partial cached files under [rootDir].
  void clearAll() {
    for (final Directory dir in <Directory>[completeDir, partialDir]) {
      if (!dir.existsSync()) continue;
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    }
  }

  bool _episodeMatches(
    AiCacheEntryMeta meta,
    AiSubtitleCacheMediaIdentity identity,
  ) {
    final List<String> candidates = <String>[
      if (identity.episodeKey.isNotEmpty) identity.episodeKey,
      if (identity.alternateEpisodeKey != null &&
          identity.alternateEpisodeKey!.isNotEmpty)
        identity.alternateEpisodeKey!,
    ];
    for (final String key in candidates) {
      if (meta.episodeKey == key || meta.alternateEpisodeKey == key) {
        return true;
      }
    }
    return false;
  }

  String? _resolveSummaryLanguage(String? preferred, AiCacheEntryMeta meta) {
    if (preferred != null && preferred.trim().isNotEmpty) {
      return preferred.trim();
    }
    if (meta.detectedLanguage != null &&
        meta.detectedLanguage!.trim().isNotEmpty) {
      return meta.detectedLanguage!.trim();
    }
    final String src = meta.sourceLanguage.trim();
    if (src.isEmpty || src == 'auto') return null;
    return src;
  }

  int _partialPercent(int completed, int total) {
    if (total <= 0 || completed <= 0) return 0;
    if (completed >= total) return 99;
    return ((completed / total) * 100.0).floor().clamp(1, 99);
  }
}

Map<String, Object?> _asStringMap(Object? raw) {
  if (raw is Map<String, Object?>) return raw;
  if (raw is Map) {
    return raw.map(
      (Object? k, Object? v) => MapEntry<String, Object?>('$k', v),
    );
  }
  return const <String, Object?>{};
}

int _readInt(Object? raw, {int fallback = 0}) {
  if (raw is int) return raw;
  if (raw is num && raw.toDouble().isFinite) return raw.round();
  return fallback;
}

double _readDouble(Object? raw, {double fallback = 0.0}) {
  if (raw is num && raw.toDouble().isFinite) return raw.toDouble();
  return fallback;
}

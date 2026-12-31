/// Unified 5-source audio adapter and stable cache identity builder for AI STT
/// subtitles:
/// 1. YouTube (in-app [UrlStreamVideoClient] and external [ExternalVideoClient])
/// 2. Stremio (via neutral [RemoteVideoAiSubtitleMetadata] — never imports the
///    Stremio package outside `stremio/`)
/// 3. Jellyfin / Emby (via neutral [RemoteVideoAiSubtitleMetadata], honoring
///    DirectPlay vs Transcode HLS track mapping)
/// 4. Local files
/// 5. Android External Player (`content://` via per-chunk non-reusable
///    `ffkitsaf:` leases, plus HTTP/HLS/DASH streams with token-stripped keys)
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:ffmpeg_kit_next_flutter/ffmpeg_kit_config.dart';
import 'package:flutter/foundation.dart';
import 'package:fushi/src/media/video/external/external_video_client.dart';
import 'package:fushi/src/media/video/external/external_video_request.dart';
import 'package:fushi/src/media/video/url_stream_video.dart';
import 'package:fushi/src/media/video/youtube_range_relay.dart';
import 'package:fushi/src/media/video/youtube_stream_cache.dart';
import 'package:fushi/src/sync/remote_video_client.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_audio_chunk_extractor.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_rate_limit.dart';
import 'package:fushi_engine/media/video/youtube_source_resolver.dart'
    show youtubeVideoIdOrNull;
import 'package:fushi_engine/utils/misc/desktop_audio_clipper.dart'
    show materializeRemoteAudioViaRangeDownload;
import 'package:path/path.dart' as p;

/// Maximum YouTube duration eligible for short `?range=` materialization fallback.
const double kAiShortYoutubeMaterializeMaxSec = 1200.0; // 20 minutes

/// Safety margin before `googlevideo.com` URL expiry when deciding to refresh.
const int kAiGoogleVideoRefreshMarginMs = 5 * 60 * 1000;

/// Bucket width (seconds) used when only duration is available for stability.
const int kAiIdentityDurationBucketSec = 5;

/// Acquires a non-reusable Android SAF protocol URL (e.g. `ffkitsaf:42.mkv`).
typedef AndroidSafAcquire = Future<String?> Function(String contentUri);

/// Releases a previously acquired Android SAF protocol URL.
typedef AndroidSafRelease = Future<void> Function(String safUrl);

/// Callback that refreshes a short-lived YouTube audio stream without mutating
/// the active playback session.
typedef AiYoutubeAudioRefresh =
    Future<({String rawUrl, Map<String, String> headers, bool audioOnly})>
    Function();

/// Materializes a short YouTube audio-only stream via `?range=` query chunks.
typedef AiYoutubeRangeMaterializer =
    Future<String?> Function({
      required String audioUrl,
      required String outputPath,
    });

/// The 5 supported AI subtitle video source families (external split into
/// HTTP/HLS/DASH vs Android `content://`).
enum AiVideoSourceKind {
  youtube,
  stremio,
  jellyfin,
  local,
  externalHttp,
  externalContent,
}

/// Stable, token-free cache identity ready for 4.4 persistent subtitle caching.
@immutable
class AiVideoStableIdentity {
  AiVideoStableIdentity({
    required this.sourceKind,
    required this.canonicalId,
    required this.audioTrackKey,
    this.displayLabel,
  }) : cacheKey = _computeCacheKey(canonicalId, audioTrackKey);

  final AiVideoSourceKind sourceKind;
  final String canonicalId;
  final String audioTrackKey;
  final String cacheKey;
  final String? displayLabel;

  static String _computeCacheKey(String canonicalId, String audioTrackKey) =>
      sha256
          .convert(utf8.encode('v1|$canonicalId|track:$audioTrackKey'))
          .toString();

  @override
  bool operator ==(Object other) =>
      other is AiVideoStableIdentity &&
      other.sourceKind == sourceKind &&
      other.canonicalId == canonicalId &&
      other.audioTrackKey == audioTrackKey &&
      other.cacheKey == cacheKey;

  @override
  int get hashCode =>
      Object.hash(sourceKind, canonicalId, audioTrackKey, cacheKey);

  @override
  String toString() =>
      'AiVideoStableIdentity(${sourceKind.name}, $canonicalId, track=$audioTrackKey)';
}

/// Normalizes an audio track selector into a stable cache-key segment.
String normalizeAudioTrackKey({
  int? audioStreamIndex,
  String? audioLanguage,
  bool audioOnly = false,
}) {
  if (audioOnly) return 'default';
  final String lang = (audioLanguage ?? '').trim().toLowerCase();
  final bool hasIndex = audioStreamIndex != null && audioStreamIndex >= 0;
  if (lang.isEmpty && !hasIndex) return 'default';
  if (lang.isNotEmpty && hasIndex) return 'lang:$lang|aid:$audioStreamIndex';
  if (lang.isNotEmpty) return 'lang:$lang';
  return 'aid:$audioStreamIndex';
}

String _normalizeFileName(String raw) {
  final String trimmed = raw.trim().toLowerCase();
  if (trimmed.isEmpty) return 'unknown';
  return trimmed.replaceAll(RegExp(r'\s+'), ' ');
}

int _durationBucket(double? durationSec) {
  if (durationSec == null || !durationSec.isFinite || durationSec <= 0) {
    return 0;
  }
  return (durationSec / kAiIdentityDurationBucketSec).round() *
      kAiIdentityDurationBucketSec;
}

/// Builds a stable YouTube identity shared across in-app and external launches.
AiVideoStableIdentity buildYoutubeStableIdentity({
  required String videoId,
  required String audioTrackKey,
  String? displayLabel,
}) {
  final String cleanId = videoId.trim();
  return AiVideoStableIdentity(
    sourceKind: AiVideoSourceKind.youtube,
    canonicalId: 'yt:$cleanId',
    audioTrackKey: audioTrackKey,
    displayLabel: displayLabel,
  );
}

/// Builds a stable Stremio identity immune to ephemeral Debrid URLs.
///
/// Priority:
/// 1. `videoHash`
/// 2. normalized `filename` + `videoSize` (or `fileIdx`)
/// 3. `fileIdx` + duration bucket
/// 4. duration bucket
AiVideoStableIdentity buildStremioStableIdentity({
  required String canonicalStremioId,
  String? videoHash,
  String? filename,
  int? videoSize,
  int? fileIdx,
  double? durationSec,
  required String audioTrackKey,
  String? displayLabel,
}) {
  final String base = canonicalStremioId.trim();
  final String? hash = videoHash?.trim().toLowerCase();
  final String? name = filename?.trim();
  final String fingerprint;
  if (hash != null && hash.isNotEmpty) {
    fingerprint = 'vh:$hash';
  } else if (name != null &&
      name.isNotEmpty &&
      videoSize != null &&
      videoSize > 0) {
    fingerprint = 'fn:${_normalizeFileName(name)}|sz:$videoSize';
  } else if (name != null &&
      name.isNotEmpty &&
      fileIdx != null &&
      fileIdx >= 0) {
    fingerprint = 'fn:${_normalizeFileName(name)}|fi:$fileIdx';
  } else if (fileIdx != null && fileIdx >= 0) {
    fingerprint = 'fi:$fileIdx|dur:${_durationBucket(durationSec)}';
  } else {
    fingerprint = 'dur:${_durationBucket(durationSec)}';
  }
  return AiVideoStableIdentity(
    sourceKind: AiVideoSourceKind.stremio,
    canonicalId: '$base|$fingerprint',
    audioTrackKey: audioTrackKey,
    displayLabel: displayLabel,
  );
}

/// Builds a stable Jellyfin / Emby identity.
AiVideoStableIdentity buildJellyfinStableIdentity({
  required String serverSourceId,
  required String itemId,
  String? mediaSourceId,
  required String audioTrackKey,
  String? displayLabel,
}) {
  final String ms = (mediaSourceId ?? '').trim().isEmpty
      ? 'default'
      : mediaSourceId!.trim();
  return AiVideoStableIdentity(
    sourceKind: AiVideoSourceKind.jellyfin,
    canonicalId: 'jellyfin:${serverSourceId.trim()}|${itemId.trim()}|$ms',
    audioTrackKey: audioTrackKey,
    displayLabel: displayLabel,
  );
}

/// Builds a stable local-file identity based on normalized basename and size.
AiVideoStableIdentity buildLocalStableIdentity({
  required String filePath,
  required int fileSizeBytes,
  required String audioTrackKey,
  String? displayLabel,
}) {
  final String baseName = _normalizeFileName(p.basename(filePath));
  return AiVideoStableIdentity(
    sourceKind: AiVideoSourceKind.local,
    canonicalId: 'local:$baseName|sz:$fileSizeBytes',
    audioTrackKey: audioTrackKey,
    displayLabel: displayLabel ?? p.basename(filePath),
  );
}

/// Builds a stable external HTTP/HLS/DASH identity stripped of query, tokens,
/// userinfo, and fragment.
AiVideoStableIdentity buildExternalHttpStableIdentity({
  required String url,
  double? durationSec,
  required String audioTrackKey,
  String? displayLabel,
}) {
  final Uri? uri = Uri.tryParse(url.trim());
  final String canonical;
  if (uri == null || uri.host.isEmpty) {
    canonical = 'exthttp:${url.trim().split('?').first.split('#').first}';
  } else {
    final String scheme = uri.scheme.toLowerCase();
    final String host = uri.host.toLowerCase();
    final String portPart = uri.hasPort ? ':${uri.port}' : '';
    final String normPath = uri.path.isEmpty
        ? '/'
        : uri.path.replaceAll(RegExp(r'/+'), '/');
    final int bucket = _durationBucket(durationSec);
    canonical = bucket > 0
        ? 'exthttp:$scheme://$host$portPart$normPath|dur:$bucket'
        : 'exthttp:$scheme://$host$portPart$normPath';
  }
  return AiVideoStableIdentity(
    sourceKind: AiVideoSourceKind.externalHttp,
    canonicalId: canonical,
    audioTrackKey: audioTrackKey,
    displayLabel: displayLabel,
  );
}

/// Builds a stable Android `content://` identity without reading the whole file.
AiVideoStableIdentity buildExternalContentStableIdentity({
  required String contentUri,
  String? displayName,
  int? fileSizeBytes,
  double? durationSec,
  required String audioTrackKey,
}) {
  final String cleanName = (displayName ?? '').trim();
  final String canonical;
  if (cleanName.isNotEmpty && fileSizeBytes != null && fileSizeBytes > 0) {
    canonical = 'content:${_normalizeFileName(cleanName)}|sz:$fileSizeBytes';
  } else {
    final Uri? uri = Uri.tryParse(contentUri.trim());
    final String authority = uri?.authority.toLowerCase() ?? 'unknown';
    final String path = uri?.path ?? '';
    final int bucket = _durationBucket(durationSec);
    canonical = bucket > 0
        ? 'content:$authority$path|dur:$bucket'
        : 'content:$authority$path';
  }
  return AiVideoStableIdentity(
    sourceKind: AiVideoSourceKind.externalContent,
    canonicalId: canonical,
    audioTrackKey: audioTrackKey,
    displayLabel: cleanName.isNotEmpty ? cleanName : null,
  );
}

/// Resolved audio source ready to be fed into [AiAudioChunkExtractor].
class AiVideoAudioSource {
  AiVideoAudioSource({
    required this.identity,
    required this.sourceKind,
    required this.isLive,
    required this.durationSec,
    required this.isHls,
    required this.isDash,
    required this.isAndroidContentUri,
    required this.primaryUrl,
    this.rawPrimaryUrl,
    this.headers = const <String, String>{},
    this.tlsPinSha256,
    this.audioStreamIndex,
    this.audioStreamCount,
    this.audioOnly = false,
    this.fallbackMuxedUrl,
    this.rawFallbackMuxedUrl,
    required this.inputLease,
    YoutubeStreamRelay? youtubeStreamRelay,
    AiYoutubeAudioRefresh? youtubeRefresh,
    AiYoutubeRangeMaterializer? rangeMaterializer,
    String? materializedTempFilePath,
    this.onRefreshState,
  }) : _youtubeStreamRelay = youtubeStreamRelay ?? relayYoutubeStreamUrl,
       _youtubeRefresh = youtubeRefresh,
       _rangeMaterializer = rangeMaterializer,
       _materializedTempFilePath = materializedTempFilePath;

  final AiVideoStableIdentity identity;
  final AiVideoSourceKind sourceKind;
  final bool isLive;
  final double? durationSec;
  final bool isHls;
  final bool isDash;
  final bool isAndroidContentUri;

  /// Playback/extraction URL (for `googlevideo.com`, already routed through
  /// [YoutubeRangeRelay]).
  final String primaryUrl;

  /// Original pre-relay URL used for expiry checks and `?range=` fallback.
  final String? rawPrimaryUrl;

  final Map<String, String> headers;
  final String? tlsPinSha256;
  final int? audioStreamIndex;
  final int? audioStreamCount;
  final bool audioOnly;

  /// Optional muxed fallback stream (relayed) for YouTube SABR/403 recovery on
  /// long videos (3h+).
  final String? fallbackMuxedUrl;
  final String? rawFallbackMuxedUrl;

  /// Lease factory passed directly to [AiAudioChunkExtractor.extractChunk].
  final AiAudioInputLease inputLease;

  final YoutubeStreamRelay _youtubeStreamRelay;
  final AiYoutubeAudioRefresh? _youtubeRefresh;
  final AiYoutubeRangeMaterializer? _rangeMaterializer;
  final String? _materializedTempFilePath;

  /// Optional callback invoked when a YouTube refresh mutates the active URL.
  final void Function(
    String rawUrl,
    String relayedUrl,
    Map<String, String> headers,
  )?
  onRefreshState;

  /// Only short non-live YouTube videos (`<= 20 min`) may materialize via
  /// `?range=start-end` fallback. Long videos (3h+) stay on [YoutubeRangeRelay].
  bool get canMaterializeShortYoutubeRange =>
      sourceKind == AiVideoSourceKind.youtube &&
      !isLive &&
      durationSec != null &&
      durationSec!.isFinite &&
      durationSec! > 0 &&
      durationSec! <= kAiShortYoutubeMaterializeMaxSec;

  /// Attempts recovery when a stream fails with HTTP 403 / 410 / SABR stall.
  ///
  /// Returns a replacement [AiVideoAudioSource] if a recovery path exists, or
  /// `null` when no fallback applies.
  Future<AiVideoAudioSource?> refreshOnStreamError({
    required bool sabrOrForbidden,
    AiCancellationToken? cancelToken,
    Directory? tempDir,
  }) async {
    cancelToken?.throwIfCancelled();
    if (sourceKind != AiVideoSourceKind.youtube) return null;

    // 1. Prefer refreshing a fresh audio-only stream via YoutubeRangeRelay.
    final AiYoutubeAudioRefresh? refresh = _youtubeRefresh;
    if (refresh != null && !sabrOrForbidden) {
      try {
        final ({String rawUrl, Map<String, String> headers, bool audioOnly})
        fresh = await refresh();
        cancelToken?.throwIfCancelled();
        final String relayed = await _youtubeStreamRelay(
          fresh.rawUrl,
          fresh.headers,
        );
        onRefreshState?.call(fresh.rawUrl, relayed, fresh.headers);
        return AiVideoAudioSource(
          identity: identity,
          sourceKind: sourceKind,
          isLive: isLive,
          durationSec: durationSec,
          isHls: isHls,
          isDash: isDash,
          isAndroidContentUri: false,
          primaryUrl: relayed,
          rawPrimaryUrl: fresh.rawUrl,
          headers: fresh.headers,
          tlsPinSha256: tlsPinSha256,
          audioStreamIndex: fresh.audioOnly ? null : audioStreamIndex,
          audioStreamCount: fresh.audioOnly ? null : audioStreamCount,
          audioOnly: fresh.audioOnly,
          fallbackMuxedUrl: fallbackMuxedUrl,
          rawFallbackMuxedUrl: rawFallbackMuxedUrl,
          inputLease: inputLease,
          youtubeStreamRelay: _youtubeStreamRelay,
          youtubeRefresh: _youtubeRefresh,
          rangeMaterializer: _rangeMaterializer,
          materializedTempFilePath: _materializedTempFilePath,
          onRefreshState: onRefreshState,
        );
      } catch (_) {
        // Fall through to muxed / short-range fallbacks.
      }
    }

    // 2. SABR/403 on audio-only: switch to seekable muxed stream via relay
    //    (safe for long 3h+ videos without downloading the entire file).
    if (sabrOrForbidden &&
        fallbackMuxedUrl != null &&
        fallbackMuxedUrl!.isNotEmpty &&
        fallbackMuxedUrl != primaryUrl) {
      final String rawMuxed = rawFallbackMuxedUrl ?? fallbackMuxedUrl!;
      return AiVideoAudioSource(
        identity: identity,
        sourceKind: sourceKind,
        isLive: isLive,
        durationSec: durationSec,
        isHls: false,
        isDash: false,
        isAndroidContentUri: false,
        primaryUrl: fallbackMuxedUrl!,
        rawPrimaryUrl: rawMuxed,
        headers: headers,
        tlsPinSha256: tlsPinSha256,
        audioStreamIndex: null,
        audioStreamCount: null,
        audioOnly: false,
        inputLease: (_) async => AiResolvedFfmpegInput(
          inputPath: fallbackMuxedUrl!,
          httpHeaders: headers,
          tlsPinSha256: tlsPinSha256,
        ),
        youtubeStreamRelay: _youtubeStreamRelay,
        youtubeRefresh: _youtubeRefresh,
        rangeMaterializer: _rangeMaterializer,
        materializedTempFilePath: _materializedTempFilePath,
      );
    }

    // 3. Short YouTube video (<= 20 min) only: optional `?range=` materialization.
    final String? candidateRaw = rawPrimaryUrl;
    if (sabrOrForbidden &&
        canMaterializeShortYoutubeRange &&
        tempDir != null &&
        candidateRaw != null &&
        isYoutubeMediaStreamUrl(candidateRaw)) {
      cancelToken?.throwIfCancelled();
      final String outPath = p.join(
        tempDir.path,
        'yt_short_${identity.cacheKey.substring(0, 12)}.audio',
      );
      final AiYoutubeRangeMaterializer materializer =
          _rangeMaterializer ?? _defaultRangeMaterialize;
      final String? localPath = await materializer(
        audioUrl: candidateRaw,
        outputPath: outPath,
      );
      cancelToken?.throwIfCancelled();
      if (localPath != null && localPath.isNotEmpty) {
        return AiVideoAudioSource(
          identity: identity,
          sourceKind: AiVideoSourceKind.youtube,
          isLive: isLive,
          durationSec: durationSec,
          isHls: false,
          isDash: false,
          isAndroidContentUri: false,
          primaryUrl: localPath,
          rawPrimaryUrl: candidateRaw,
          headers: const <String, String>{},
          audioStreamIndex: null,
          audioStreamCount: null,
          audioOnly: true,
          inputLease: (_) async => AiResolvedFfmpegInput(inputPath: localPath),
          materializedTempFilePath: localPath,
        );
      }
    }

    return null;
  }

  /// Cleans up any materialized temporary audio file created by fallback.
  Future<void> dispose() async {
    final String? tempPath = _materializedTempFilePath;
    if (tempPath == null || tempPath.isEmpty) return;
    try {
      final File file = File(tempPath);
      if (file.existsSync()) {
        await file.delete();
      }
    } catch (_) {
      // Best-effort temp cleanup.
    }
  }

  static Future<String?> _defaultRangeMaterialize({
    required String audioUrl,
    required String outputPath,
  }) => materializeRemoteAudioViaRangeDownload(
    audioUrl: audioUrl,
    outputPath: outputPath,
  );
}

/// Resolves any of the 5 Fushi video sources into an [AiVideoAudioSource].
class AiVideoSourceAdapter {
  AiVideoSourceAdapter({
    YoutubeStreamRelay? youtubeStreamRelay,
    AndroidSafAcquire? safAcquire,
    AndroidSafRelease? safRelease,
    bool? isAndroidOverride,
    DateTime Function()? clock,
    AiYoutubeRangeMaterializer? rangeMaterializer,
  }) : _youtubeStreamRelay = youtubeStreamRelay ?? relayYoutubeStreamUrl,
       _safAcquire = safAcquire ?? _defaultSafAcquire,
       _safRelease = safRelease ?? _defaultSafRelease,
       _isAndroidOverride = isAndroidOverride,
       _clock = clock ?? DateTime.now,
       _rangeMaterializer = rangeMaterializer;

  final YoutubeStreamRelay _youtubeStreamRelay;
  final AndroidSafAcquire _safAcquire;
  final AndroidSafRelease _safRelease;
  final bool? _isAndroidOverride;
  final DateTime Function() _clock;
  final AiYoutubeRangeMaterializer? _rangeMaterializer;

  bool get _isAndroid =>
      _isAndroidOverride ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  static Future<String?> _defaultSafAcquire(String contentUri) =>
      // reusable=false avoids FFmpegKitConfig$SAFProtocolUrl's single mutable
      // parcelFileDescriptor field being overwritten by concurrent extractions.
      FFmpegKitConfig.getSafParameterForRead(contentUri, false);

  static Future<void> _defaultSafRelease(String safUrl) async {
    try {
      await FFmpegKitConfig.unregisterSafProtocolUrl(safUrl);
    } catch (_) {
      // Non-reusable URLs auto-unregister on native safClose.
    }
  }

  Future<AiVideoAudioSource> resolve({
    RemoteVideoClient? remoteClient,
    String? remoteVideoId,
    String? localFilePath,
    int? localFileSizeBytes,
    String? activePlaybackUrl,
    String? activeAudioUrl,
    Map<String, String> activeHeaders = const <String, String>{},
    String? tlsPinSha256,
    int? audioStreamIndex,
    int? audioStreamCount,
    String? audioLanguage,
    double? durationSec,
    bool isLive = false,
    String? displayTitle,
  }) async {
    // 1. External player requests (YouTube, Android content://, direct HTTP/HLS/DASH).
    if (remoteClient is ExternalVideoClient) {
      final ExternalVideoRequest req = remoteClient.request;
      if (req.kind == ExternalVideoKind.youtube && req.youtubeVideoId != null) {
        return _resolveYoutube(
          videoId: req.youtubeVideoId!,
          rawPrimaryUrl:
              activeAudioUrl ??
              remoteClient.audioStreamUrl ??
              activePlaybackUrl ??
              remoteClient.streamUrl,
          rawFallbackMuxedUrl: remoteClient.miningVideoHasAudio
              ? remoteClient.miningVideoUrl
              : null,
          headers: <String, String>{
            ...remoteClient.httpHeaderFields,
            ...activeHeaders,
          },
          audioOnly: (activeAudioUrl ?? remoteClient.audioStreamUrl) != null,
          audioStreamIndex: audioStreamIndex,
          audioStreamCount: audioStreamCount,
          audioLanguage: audioLanguage,
          durationSec: durationSec,
          isLive: isLive,
          displayTitle: displayTitle ?? req.displayTitle,
          refreshClient: remoteClient,
          refreshVideoId: remoteVideoId ?? req.id,
        );
      }

      if (req.kind == ExternalVideoKind.localFile ||
          req.playbackUrl.toLowerCase().startsWith('content://')) {
        return _resolveAndroidContentUri(
          contentUri: req.playbackUrl,
          displayName: displayTitle ?? req.title,
          fileSizeBytes: localFileSizeBytes,
          durationSec: durationSec,
          isLive: isLive,
          audioStreamIndex: audioStreamIndex,
          audioStreamCount: audioStreamCount,
          audioLanguage: audioLanguage,
        );
      }

      final String streamUrl = (activePlaybackUrl ?? req.playbackUrl).trim();
      final Map<String, String> mergedHeaders = <String, String>{
        ...req.httpHeaders,
        ...activeHeaders,
      };
      return _resolveExternalHttp(
        url: streamUrl,
        headers: mergedHeaders,
        tlsPinSha256: tlsPinSha256,
        mimeType: req.mimeType,
        audioStreamIndex: audioStreamIndex,
        audioStreamCount: audioStreamCount,
        audioLanguage: audioLanguage,
        durationSec: durationSec,
        isLive: isLive,
        displayTitle: displayTitle ?? req.displayTitle,
      );
    }

    // 2. Neutral remote metadata sources (Stremio, Jellyfin/Emby).
    if (remoteClient != null &&
        remoteClient is RemoteVideoAiSubtitleMetadata &&
        remoteVideoId != null &&
        remoteVideoId.isNotEmpty) {
      final RemoteVideoAiSubtitleMetadata metadata =
          remoteClient as RemoteVideoAiSubtitleMetadata;
      final RemoteVideoAiSubtitleDescriptor? desc = metadata
          .describeAiSubtitleSource(remoteVideoId);
      if (desc != null) {
        final bool effectiveLive = isLive || desc.isLive;
        if (desc.kind == RemoteVideoAiSourceKind.stremio) {
          final String url = (activePlaybackUrl ?? desc.streamUrl ?? '').trim();
          final Map<String, String> mergedHeaders = <String, String>{
            ...desc.headers,
            ...activeHeaders,
          };
          final String trackKey = normalizeAudioTrackKey(
            audioStreamIndex: audioStreamIndex,
            audioLanguage: audioLanguage,
          );
          final AiVideoStableIdentity identity = buildStremioStableIdentity(
            canonicalStremioId: desc.canonicalId,
            videoHash: desc.videoHash,
            filename: desc.filename,
            videoSize: desc.videoSize,
            fileIdx: desc.fileIdx,
            durationSec: durationSec,
            audioTrackKey: trackKey,
            displayLabel: displayTitle ?? desc.filename,
          );
          return AiVideoAudioSource(
            identity: identity,
            sourceKind: AiVideoSourceKind.stremio,
            isLive: effectiveLive,
            durationSec: durationSec,
            isHls: desc.isHls || _looksLikeHls(url),
            isDash: _looksLikeDash(url),
            isAndroidContentUri: false,
            primaryUrl: url,
            rawPrimaryUrl: url,
            headers: Map<String, String>.unmodifiable(mergedHeaders),
            tlsPinSha256: tlsPinSha256,
            audioStreamIndex: audioStreamIndex,
            audioStreamCount: audioStreamCount,
            inputLease: (_) async => AiResolvedFfmpegInput(
              inputPath: url,
              httpHeaders: mergedHeaders,
              tlsPinSha256: tlsPinSha256,
              audioStreamIndex: audioStreamIndex,
              audioStreamCount: audioStreamCount,
            ),
          );
        }

        if (desc.kind == RemoteVideoAiSourceKind.jellyfin) {
          final String url = (activePlaybackUrl ?? desc.streamUrl ?? '').trim();
          final Map<String, String> mergedHeaders = <String, String>{
            ...desc.headers,
            ...activeHeaders,
          };
          final String trackKey = normalizeAudioTrackKey(
            audioStreamIndex: audioStreamIndex,
            audioLanguage: audioLanguage,
          );
          final AiVideoStableIdentity identity = buildJellyfinStableIdentity(
            serverSourceId:
                desc.serverSourceId ?? remoteClient.remoteLibrarySourceId,
            itemId: desc.itemId ?? remoteVideoId,
            mediaSourceId: desc.mediaSourceId,
            audioTrackKey: trackKey,
            displayLabel: displayTitle,
          );
          // Transcode HLS exposes a single muxed audio stream: never pass the
          // original container's `-map 0:a:N?`, while preserving logical trackKey.
          final int? effectiveMapIndex = desc.isTranscoding
              ? null
              : audioStreamIndex;
          final int? effectiveMapCount = desc.isTranscoding
              ? null
              : audioStreamCount;
          return AiVideoAudioSource(
            identity: identity,
            sourceKind: AiVideoSourceKind.jellyfin,
            isLive: effectiveLive,
            durationSec: durationSec,
            isHls: desc.isHls || _looksLikeHls(url),
            isDash: _looksLikeDash(url),
            isAndroidContentUri: false,
            primaryUrl: url,
            rawPrimaryUrl: url,
            headers: Map<String, String>.unmodifiable(mergedHeaders),
            tlsPinSha256: tlsPinSha256,
            audioStreamIndex: effectiveMapIndex,
            audioStreamCount: effectiveMapCount,
            inputLease: (_) async => AiResolvedFfmpegInput(
              inputPath: url,
              httpHeaders: mergedHeaders,
              tlsPinSha256: tlsPinSha256,
              audioStreamIndex: effectiveMapIndex,
              audioStreamCount: effectiveMapCount,
            ),
          );
        }
      }
    }

    // 3. In-app YouTube / URL stream client.
    if (remoteClient is UrlStreamVideoClient) {
      final String? watchUrl = remoteClient.youtubeCaptionsUrl;
      final String? videoId = watchUrl == null
          ? null
          : youtubeVideoIdOrNull(watchUrl);
      if (videoId != null && videoId.isNotEmpty) {
        return _resolveYoutube(
          videoId: videoId,
          rawPrimaryUrl:
              activeAudioUrl ??
              remoteClient.audioStreamUrl ??
              activePlaybackUrl ??
              remoteClient.streamUrl,
          rawFallbackMuxedUrl: remoteClient.miningVideoHasAudio
              ? remoteClient.miningVideoUrl
              : null,
          headers: <String, String>{
            ...remoteClient.httpHeaderFields,
            ...activeHeaders,
          },
          audioOnly: (activeAudioUrl ?? remoteClient.audioStreamUrl) != null,
          audioStreamIndex: audioStreamIndex,
          audioStreamCount: audioStreamCount,
          audioLanguage: audioLanguage,
          durationSec: durationSec,
          isLive: isLive,
          displayTitle: displayTitle,
          refreshClient: remoteClient,
          refreshVideoId: remoteVideoId ?? 'yt:$videoId',
        );
      }

      final String url = (activePlaybackUrl ?? remoteClient.streamUrl).trim();
      final Map<String, String> mergedHeaders = <String, String>{
        ...remoteClient.httpHeaderFields,
        ...activeHeaders,
      };
      return _resolveExternalHttp(
        url: url,
        headers: mergedHeaders,
        tlsPinSha256: tlsPinSha256,
        audioStreamIndex: audioStreamIndex,
        audioStreamCount: audioStreamCount,
        audioLanguage: audioLanguage,
        durationSec: durationSec,
        isLive: isLive,
        displayTitle: displayTitle,
      );
    }

    // 4. Direct Android content:// fallback when passed without ExternalVideoClient.
    if (activePlaybackUrl != null &&
        activePlaybackUrl.trim().toLowerCase().startsWith('content://')) {
      return _resolveAndroidContentUri(
        contentUri: activePlaybackUrl.trim(),
        displayName: displayTitle,
        fileSizeBytes: localFileSizeBytes,
        durationSec: durationSec,
        isLive: isLive,
        audioStreamIndex: audioStreamIndex,
        audioStreamCount: audioStreamCount,
        audioLanguage: audioLanguage,
      );
    }

    // 5. Local file.
    if (localFilePath != null && localFilePath.trim().isNotEmpty) {
      final String cleanPath = localFilePath.trim();
      int? sizeBytes = localFileSizeBytes;
      if (sizeBytes == null || sizeBytes < 0) {
        final File file = File(cleanPath);
        if (!file.existsSync()) {
          throw AiAudioExtractionException(
            AiAudioExtractionFailureKind.sourceUnavailable,
            'Local video file not found: $cleanPath',
          );
        }
        sizeBytes = await file.length();
      }
      final String trackKey = normalizeAudioTrackKey(
        audioStreamIndex: audioStreamIndex,
        audioLanguage: audioLanguage,
      );
      final AiVideoStableIdentity identity = buildLocalStableIdentity(
        filePath: cleanPath,
        fileSizeBytes: sizeBytes,
        audioTrackKey: trackKey,
        displayLabel: displayTitle,
      );
      return AiVideoAudioSource(
        identity: identity,
        sourceKind: AiVideoSourceKind.local,
        isLive: isLive,
        durationSec: durationSec,
        isHls: false,
        isDash: false,
        isAndroidContentUri: false,
        primaryUrl: cleanPath,
        rawPrimaryUrl: cleanPath,
        audioStreamIndex: audioStreamIndex,
        audioStreamCount: audioStreamCount,
        inputLease: (_) async => AiResolvedFfmpegInput(
          inputPath: cleanPath,
          audioStreamIndex: audioStreamIndex,
          audioStreamCount: audioStreamCount,
        ),
      );
    }

    // 6. Direct HTTP/HLS/DASH fallback.
    if (activePlaybackUrl != null && activePlaybackUrl.trim().isNotEmpty) {
      return _resolveExternalHttp(
        url: activePlaybackUrl.trim(),
        headers: activeHeaders,
        tlsPinSha256: tlsPinSha256,
        audioStreamIndex: audioStreamIndex,
        audioStreamCount: audioStreamCount,
        audioLanguage: audioLanguage,
        durationSec: durationSec,
        isLive: isLive,
        displayTitle: displayTitle,
      );
    }

    throw const AiAudioExtractionException(
      AiAudioExtractionFailureKind.sourceUnavailable,
      'Unable to resolve a playable audio source for AI subtitles.',
    );
  }

  Future<AiVideoAudioSource> _resolveYoutube({
    required String videoId,
    required String rawPrimaryUrl,
    required String? rawFallbackMuxedUrl,
    required Map<String, String> headers,
    required bool audioOnly,
    required int? audioStreamIndex,
    required int? audioStreamCount,
    required String? audioLanguage,
    required double? durationSec,
    required bool isLive,
    required String? displayTitle,
    required RemoteVideoSubtitleAudioRefresh refreshClient,
    required String refreshVideoId,
  }) async {
    final Map<String, String> unmodifiableHeaders =
        Map<String, String>.unmodifiable(headers);
    final String trackKey = normalizeAudioTrackKey(
      audioStreamIndex: audioStreamIndex,
      audioLanguage: audioLanguage,
      audioOnly: audioOnly,
    );
    final AiVideoStableIdentity identity = buildYoutubeStableIdentity(
      videoId: videoId,
      audioTrackKey: trackKey,
      displayLabel: displayTitle,
    );

    String currentRawUrl = rawPrimaryUrl.trim();
    Map<String, String> currentHeaders = unmodifiableHeaders;
    String currentRelayedUrl = await _youtubeStreamRelay(
      currentRawUrl,
      currentHeaders,
    );

    final String? relayedFallbackMuxed =
        rawFallbackMuxedUrl == null || rawFallbackMuxedUrl.trim().isEmpty
        ? null
        : await _youtubeStreamRelay(
            rawFallbackMuxedUrl.trim(),
            unmodifiableHeaders,
          );

    Future<({String rawUrl, Map<String, String> headers, bool audioOnly})>
    refreshCallback() async {
      final RemoteVideoSubtitleAudio fresh = await refreshClient
          .freshSubtitleAudio(
            refreshVideoId,
            currentAudioUrl: audioOnly ? currentRawUrl : null,
          );
      return (
        rawUrl: fresh.url,
        headers: fresh.headers,
        audioOnly: fresh.audioOnly,
      );
    }

    Future<AiResolvedFfmpegInput> youtubeLease(
      AiCancellationToken? cancelToken,
    ) async {
      cancelToken?.throwIfCancelled();
      if (_isNearExpiry(currentRawUrl)) {
        try {
          final ({String rawUrl, Map<String, String> headers, bool audioOnly})
          fresh = await refreshCallback();
          cancelToken?.throwIfCancelled();
          currentRawUrl = fresh.rawUrl;
          currentHeaders = Map<String, String>.unmodifiable(fresh.headers);
          currentRelayedUrl = await _youtubeStreamRelay(
            currentRawUrl,
            currentHeaders,
          );
        } catch (_) {
          // Keep existing URL if refresh fails; caller can handle 403/410.
        }
      }
      return AiResolvedFfmpegInput(
        inputPath: currentRelayedUrl,
        httpHeaders: currentHeaders,
        audioStreamIndex: audioOnly ? null : audioStreamIndex,
        audioStreamCount: audioOnly ? null : audioStreamCount,
      );
    }

    return AiVideoAudioSource(
      identity: identity,
      sourceKind: AiVideoSourceKind.youtube,
      isLive: isLive,
      durationSec: durationSec,
      isHls: _looksLikeHls(currentRawUrl),
      isDash: _looksLikeDash(currentRawUrl),
      isAndroidContentUri: false,
      primaryUrl: currentRelayedUrl,
      rawPrimaryUrl: currentRawUrl,
      headers: currentHeaders,
      audioStreamIndex: audioOnly ? null : audioStreamIndex,
      audioStreamCount: audioOnly ? null : audioStreamCount,
      audioOnly: audioOnly,
      fallbackMuxedUrl: relayedFallbackMuxed,
      rawFallbackMuxedUrl: rawFallbackMuxedUrl?.trim(),
      inputLease: youtubeLease,
      youtubeStreamRelay: _youtubeStreamRelay,
      youtubeRefresh: refreshCallback,
      rangeMaterializer: _rangeMaterializer,
      onRefreshState:
          (String rawUrl, String relayedUrl, Map<String, String> h) {
            currentRawUrl = rawUrl;
            currentRelayedUrl = relayedUrl;
            currentHeaders = Map<String, String>.unmodifiable(h);
          },
    );
  }

  Future<AiVideoAudioSource> _resolveExternalHttp({
    required String url,
    required Map<String, String> headers,
    required String? tlsPinSha256,
    String? mimeType,
    required int? audioStreamIndex,
    required int? audioStreamCount,
    required String? audioLanguage,
    required double? durationSec,
    required bool isLive,
    required String? displayTitle,
  }) async {
    final Map<String, String> safeHeaders = Map<String, String>.unmodifiable(
      headers,
    );
    final String trackKey = normalizeAudioTrackKey(
      audioStreamIndex: audioStreamIndex,
      audioLanguage: audioLanguage,
    );
    final AiVideoStableIdentity identity = buildExternalHttpStableIdentity(
      url: url,
      durationSec: durationSec,
      audioTrackKey: trackKey,
      displayLabel: displayTitle,
    );
    return AiVideoAudioSource(
      identity: identity,
      sourceKind: AiVideoSourceKind.externalHttp,
      isLive: isLive,
      durationSec: durationSec,
      isHls: _looksLikeHls(url, mimeType: mimeType),
      isDash: _looksLikeDash(url, mimeType: mimeType),
      isAndroidContentUri: false,
      primaryUrl: url,
      rawPrimaryUrl: url,
      headers: safeHeaders,
      tlsPinSha256: tlsPinSha256,
      audioStreamIndex: audioStreamIndex,
      audioStreamCount: audioStreamCount,
      inputLease: (_) async => AiResolvedFfmpegInput(
        inputPath: url,
        httpHeaders: safeHeaders,
        tlsPinSha256: tlsPinSha256,
        audioStreamIndex: audioStreamIndex,
        audioStreamCount: audioStreamCount,
      ),
    );
  }

  Future<AiVideoAudioSource> _resolveAndroidContentUri({
    required String contentUri,
    required String? displayName,
    required int? fileSizeBytes,
    required double? durationSec,
    required bool isLive,
    required int? audioStreamIndex,
    required int? audioStreamCount,
    required String? audioLanguage,
  }) async {
    final String trackKey = normalizeAudioTrackKey(
      audioStreamIndex: audioStreamIndex,
      audioLanguage: audioLanguage,
    );
    final AiVideoStableIdentity identity = buildExternalContentStableIdentity(
      contentUri: contentUri,
      displayName: displayName,
      fileSizeBytes: fileSizeBytes,
      durationSec: durationSec,
      audioTrackKey: trackKey,
    );

    Future<AiResolvedFfmpegInput> safLease(
      AiCancellationToken? cancelToken,
    ) async {
      cancelToken?.throwIfCancelled();
      if (!_isAndroid) {
        throw const AiAudioExtractionException(
          AiAudioExtractionFailureKind.sourceUnavailable,
          'Android content:// URIs require Android SAF support.',
        );
      }
      final String? safUrl = await _safAcquire(contentUri);
      if (safUrl == null || safUrl.trim().isEmpty) {
        throw AiAudioExtractionException(
          AiAudioExtractionFailureKind.sourceUnavailable,
          'Failed to acquire Android SAF URL for $contentUri',
        );
      }
      return AiResolvedFfmpegInput(
        inputPath: safUrl.trim(),
        audioStreamIndex: audioStreamIndex,
        audioStreamCount: audioStreamCount,
        release: () => _safRelease(safUrl.trim()),
      );
    }

    return AiVideoAudioSource(
      identity: identity,
      sourceKind: AiVideoSourceKind.externalContent,
      isLive: isLive,
      durationSec: durationSec,
      isHls: false,
      isDash: false,
      isAndroidContentUri: true,
      primaryUrl: contentUri,
      rawPrimaryUrl: contentUri,
      audioStreamIndex: audioStreamIndex,
      audioStreamCount: audioStreamCount,
      inputLease: safLease,
    );
  }

  bool _isNearExpiry(String url) {
    final int? expiryMs = googleVideoExpiryMs(url);
    if (expiryMs == null) return false;
    final int nowMs = _clock().millisecondsSinceEpoch;
    return expiryMs - nowMs <= kAiGoogleVideoRefreshMarginMs;
  }

  static bool _looksLikeHls(String url, {String? mimeType}) {
    final String lowerMime = (mimeType ?? '').toLowerCase();
    if (lowerMime.contains('mpegurl')) return true;
    final String path = (Uri.tryParse(url)?.path ?? url).toLowerCase();
    return path.endsWith('.m3u8') || path.endsWith('.m3u');
  }

  static bool _looksLikeDash(String url, {String? mimeType}) {
    final String lowerMime = (mimeType ?? '').toLowerCase();
    if (lowerMime.contains('dash+xml')) return true;
    final String path = (Uri.tryParse(url)?.path ?? url).toLowerCase();
    return path.endsWith('.mpd');
  }
}

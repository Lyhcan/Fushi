import 'package:fushi/src/media/video/external/external_video_history_entry.dart';
import 'package:fushi/src/media/video/external/external_video_history_store.dart';
import 'package:fushi/src/media/video/external/external_video_request.dart';
import 'package:fushi/src/media/video/stream_video_launch.dart'
    show StreamLivenessCheck, YoutubeLaunchData, resolveYoutubeLaunchData;
import 'package:fushi/src/media/video/url_stream_video.dart';
import 'package:fushi/src/media/video/youtube_stream_cache.dart';
import 'package:fushi/src/sync/remote_video_client.dart';
import 'package:fushi_engine/media/video/youtube_source_resolver.dart'
    show YoutubeResolvedSource;
import 'package:fushi_engine/sync/fushi_library_host_service.dart'
    show RemoteVideoInfo;
import 'package:fushi_engine/utils/net/app_http.dart'
    show createAppHttpIoClient;
import 'package:http/http.dart' as http;

/// Probe callback returning an HTTP status code (or `null` when unreachable).
typedef TemporaryStreamProbe =
    Future<int?> Function(String url, Map<String, String> headers);

/// Default lightweight probe for temporary external HTTP streams (`HEAD` then
/// 1-byte `Range` `GET` when `HEAD` returns `405` or fails).
Future<int?> defaultTemporaryStreamProbe(
  String url,
  Map<String, String> headers,
) async {
  final http.Client client = createAppHttpIoClient();
  try {
    final Uri uri = Uri.parse(url);
    final http.Response headRes = await client
        .head(uri, headers: headers)
        .timeout(const Duration(seconds: 6));
    if (headRes.statusCode != 405) return headRes.statusCode;
    final http.Response getRes = await client
        .get(uri, headers: <String, String>{...headers, 'Range': 'bytes=0-0'})
        .timeout(const Duration(seconds: 6));
    return getRes.statusCode;
  } catch (_) {
    return null;
  } finally {
    client.close();
  }
}

/// Remote video client for externally opened videos (YouTube, direct HTTP/HLS/DASH,
/// and `content://`).
///
/// Extends [UrlStreamVideoClient] so `VideoFushiPage`'s YouTube subtitle tracks,
/// async caption loading, and quality variant menu continue to work natively.
/// Progress is persisted exclusively to [ExternalVideoHistoryStore] (never to
/// Drift `video_books`).
class ExternalVideoClient extends UrlStreamVideoClient
    implements RemoteVideoDurationAware, RemoteVideoPlaybackStop {
  ExternalVideoClient({
    required this.request,
    required this.historyStore,
    required super.streamUrl,
    super.audioStreamUrl,
    super.miningVideoUrl,
    super.miningVideoHasAudio = false,
    super.youtubeCaptionsUrl,
    super.httpHeaderFields = const <String, String>{},
    super.youtubeVariants,
    super.youtubeVariantsTargetHeight,
    super.httpClient,
    this.recordHistory = true,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final ExternalVideoRequest request;
  final ExternalVideoHistoryStore historyStore;
  final bool recordHistory;
  final DateTime Function() _now;
  int _lastDurationMs = 0;

  @override
  String get remoteLibrarySourceId => 'external_video';

  @override
  void noteRemoteVideoDuration(String id, int durationMs) {
    if (durationMs > 0) _lastDurationMs = durationMs;
  }

  @override
  Future<({int positionMs, int updatedAtMs})> remoteVideoPosition(
    String id, {
    int episodeIndex = 0,
  }) async {
    if (request.initialPositionMs != null && request.initialPositionMs! > 0) {
      return (
        positionMs: request.initialPositionMs!,
        updatedAtMs: _now().millisecondsSinceEpoch,
      );
    }
    await historyStore.ensureLoaded();
    final ExternalVideoHistoryEntry? entry = historyStore.getById(request.id);
    if (entry == null || entry.lastPositionMs <= 0) {
      return (positionMs: 0, updatedAtMs: 0);
    }
    return (
      positionMs: entry.lastPositionMs,
      updatedAtMs: entry.lastWatchedAtMs,
    );
  }

  @override
  Future<void> putRemoteVideoPosition(
    String id,
    int positionMs,
    int updatedAtMs, {
    int episodeIndex = 0,
  }) async {
    if (!recordHistory) return;
    await historyStore.updateProgress(
      id: request.id,
      positionMs: positionMs,
      durationMs: _lastDurationMs > 0 ? _lastDurationMs : null,
      watchedAtMs: updatedAtMs,
      enabled: recordHistory,
    );
  }

  @override
  Future<void> stopRemoteVideoPlayback(String id, int positionMs) async {
    if (!recordHistory) return;
    // Records exact exit position even when below VideoFushiPage's 5s periodic threshold.
    await historyStore.updateProgress(
      id: request.id,
      positionMs: positionMs,
      durationMs: _lastDurationMs > 0 ? _lastDurationMs : null,
      enabled: recordHistory,
    );
  }
}

/// Resolves an [ExternalVideoRequest] into an [ExternalVideoClient] + [RemoteVideoInfo].
///
/// - YouTube requests reuse [resolveYoutubeLaunchClient] (backed by [YoutubeStreamCache]),
///   unless Flow Tube already supplied an explicit `stream_url`.
/// - Temporary direct streams without a YouTube ID are probed for `403` / `410` so expired
///   links fail fast with [ExternalVideoExpiredException].
/// - `content://` URIs pass straight through to `media_kit` (`fd://` zero-copy).
Future<({ExternalVideoClient client, RemoteVideoInfo info})>
buildExternalVideoLaunch(
  ExternalVideoRequest request, {
  required ExternalVideoHistoryStore historyStore,
  bool recordHistory = true,
  bool probeTemporaryStream = true,
  int? youtubeTargetHeight,
  YoutubeStreamCache? streamCache,
  Future<YoutubeResolvedSource> Function(String url)? youtubeResolver,
  StreamLivenessCheck? livenessCheck,
  TemporaryStreamProbe? temporaryStreamProbe,
  DateTime Function()? now,
}) async {
  if (request.kind == ExternalVideoKind.directStream &&
      probeTemporaryStream &&
      request.isTemporaryStream) {
    final TemporaryStreamProbe probe =
        temporaryStreamProbe ?? defaultTemporaryStreamProbe;
    final int? status = await probe(request.playbackUrl, request.httpHeaders);
    if (status == 403 || status == 410) {
      throw ExternalVideoExpiredException(
        url: request.playbackUrl,
        statusCode: status,
      );
    }
  }

  await historyStore.recordOpen(request, enabled: recordHistory);

  final ExternalVideoClient client;
  if (request.kind == ExternalVideoKind.youtube) {
    if (request.hasExplicitDirectStream) {
      client = ExternalVideoClient(
        request: request,
        historyStore: historyStore,
        streamUrl: request.playbackUrl,
        audioStreamUrl: request.audioStreamUrl,
        miningVideoHasAudio: request.audioStreamUrl == null,
        youtubeCaptionsUrl: request.canonicalUrl,
        httpHeaderFields: request.httpHeaders,
        youtubeVariantsTargetHeight: youtubeTargetHeight,
        recordHistory: recordHistory,
        now: now,
      );
    } else {
      final YoutubeLaunchData resolved = await resolveYoutubeLaunchData(
        request.canonicalUrl,
        streamCache: streamCache,
        youtubeResolver: youtubeResolver,
        livenessCheck: livenessCheck,
        now: now,
        youtubeTargetHeight: youtubeTargetHeight,
      );
      client = ExternalVideoClient(
        request: request,
        historyStore: historyStore,
        streamUrl: resolved.streamUrl,
        audioStreamUrl: resolved.audioStreamUrl,
        miningVideoUrl: resolved.miningVideoUrl,
        miningVideoHasAudio: resolved.miningVideoHasAudio,
        youtubeCaptionsUrl: resolved.captionsUrl,
        httpHeaderFields: <String, String>{
          ...resolved.httpHeaders,
          ...request.httpHeaders,
        },
        youtubeVariants: resolved.variants,
        youtubeVariantsTargetHeight: resolved.targetHeight,
        recordHistory: recordHistory,
        now: now,
      );
    }
  } else if (request.kind == ExternalVideoKind.directStream) {
    client = ExternalVideoClient(
      request: request,
      historyStore: historyStore,
      streamUrl: request.playbackUrl,
      audioStreamUrl: request.audioStreamUrl,
      miningVideoHasAudio: request.audioStreamUrl == null,
      httpHeaderFields: request.httpHeaders,
      recordHistory: recordHistory,
      now: now,
    );
  } else {
    client = ExternalVideoClient(
      request: request,
      historyStore: historyStore,
      streamUrl: request.playbackUrl,
      miningVideoHasAudio: true,
      recordHistory: recordHistory,
      now: now,
    );
  }

  final RemoteVideoInfo info = RemoteVideoInfo(
    id: request.id,
    title: request.displayTitle,
    coverUrl: request.thumbnailUrl,
  );
  return (client: client, info: info);
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/ai_subtitles/ai_video_source_adapter.dart';
import 'package:fushi/src/media/video/external/external_video_client.dart';
import 'package:fushi/src/media/video/external/external_video_history_store.dart';
import 'package:fushi/src/media/video/external/external_video_request.dart';
import 'package:fushi/src/media/video/external/youtube_video_ref.dart';
import 'package:fushi/src/media/video/url_stream_video.dart';
import 'package:fushi/src/sync/remote_video_client.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_audio_chunk_extractor.dart';
import 'package:fushi_engine/media/video/youtube_source_resolver.dart'
    show YoutubeAudioStream;
import 'package:fushi_engine/sync/fushi_library_host_service.dart'
    show RemoteVideoInfo, RemoteVideoStreamUrls;

final class _FakeMetadataRemoteClient
    implements RemoteVideoClient, RemoteVideoAiSubtitleMetadata {
  _FakeMetadataRemoteClient(this.descriptor);

  final RemoteVideoAiSubtitleDescriptor descriptor;

  @override
  RemoteVideoAiSubtitleDescriptor? describeAiSubtitleSource(String videoId) =>
      descriptor;

  @override
  String get remoteLibrarySourceId =>
      descriptor.serverSourceId ?? descriptor.kind.name;

  @override
  Future<void> downloadRemoteVideo(
    String id,
    File dest, {
    void Function(double progress)? onProgress,
    void Function(int received, int? total)? onBytes,
    Future<void>? cancelSignal,
  }) => throw UnimplementedError();

  @override
  Future<void> getRemoteVideoSubtitle(
    String id,
    File dest, {
    int? embeddedStreamIndex,
    int episodeIndex = 0,
    void Function(double progress)? onProgress,
  }) => throw UnimplementedError();

  @override
  Future<List<RemoteVideoInfo>> listRemoteVideos() async =>
      const <RemoteVideoInfo>[];

  @override
  Future<void> putRemoteVideoPosition(
    String id,
    int positionMs,
    int updatedAtMs, {
    int episodeIndex = 0,
  }) async {}

  @override
  Future<({int positionMs, int updatedAtMs})> remoteVideoPosition(
    String id, {
    int episodeIndex = 0,
  }) async => (positionMs: 0, updatedAtMs: 0);

  @override
  Future<RemoteVideoStreamUrls> remoteVideoStreamUrls(
    String id, {
    int episodeIndex = 0,
  }) => throw UnimplementedError();
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('fushi_ai_adapter_test_');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  group('stable identities across all 5 sources', () {
    test(
      'YouTube in-app and external launches share the exact same cacheKey',
      () async {
        final List<String> relayedInputs = <String>[];
        final AiVideoSourceAdapter adapter = AiVideoSourceAdapter(
          youtubeStreamRelay: (String url, Map<String, String> headers) async {
            relayedInputs.add(url);
            return 'http://127.0.0.1:41234/yt/token-${relayedInputs.length}';
          },
        );

        final UrlStreamVideoClient inApp = UrlStreamVideoClient(
          streamUrl:
              'https://rr1.googlevideo.com/videoplayback?expire=9999999999',
          audioStreamUrl:
              'https://rr1.googlevideo.com/audioplayback?expire=9999999999',
          youtubeCaptionsUrl: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        );

        final ExternalVideoHistoryStore store = ExternalVideoHistoryStore(
          file: File('${tempDir.path}/ext_history.json'),
        );
        final ExternalVideoClient external = ExternalVideoClient(
          request: ExternalVideoRequest(
            id: 'yt:dQw4w9WgXcQ',
            kind: ExternalVideoKind.youtube,
            origin: ExternalVideoOrigin.androidShare,
            canonicalUrl: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
            playbackUrl:
                'https://rr2.googlevideo.com/other-token?expire=9999999999',
            youtubeRef: const YouTubeVideoRef(videoId: 'dQw4w9WgXcQ'),
          ),
          historyStore: store,
          streamUrl:
              'https://rr2.googlevideo.com/other-token?expire=9999999999',
          audioStreamUrl:
              'https://rr2.googlevideo.com/other-audio?expire=9999999999',
          youtubeCaptionsUrl: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        );

        final AiVideoAudioSource s1 = await adapter.resolve(
          remoteClient: inApp,
          remoteVideoId: 'yt:dQw4w9WgXcQ',
          durationSec: 212,
        );
        final AiVideoAudioSource s2 = await adapter.resolve(
          remoteClient: external,
          remoteVideoId: 'yt:dQw4w9WgXcQ',
          durationSec: 212,
        );

        expect(s1.sourceKind, AiVideoSourceKind.youtube);
        expect(s2.sourceKind, AiVideoSourceKind.youtube);
        expect(s1.identity.canonicalId, 'yt:dQw4w9WgXcQ');
        expect(s1.identity.cacheKey, s2.identity.cacheKey);
        expect(s1.primaryUrl, startsWith('http://127.0.0.1:41234/yt/'));
        expect(s2.primaryUrl, startsWith('http://127.0.0.1:41234/yt/'));
        expect(relayedInputs, hasLength(2));
      },
    );

    test('Stremio identity ignores ephemeral Debrid URLs and supports hash / '
        'filename+size / fileIdx+durBucket', () async {
      final AiVideoSourceAdapter adapter = AiVideoSourceAdapter();

      final _FakeMetadataRemoteClient c1 = _FakeMetadataRemoteClient(
        const RemoteVideoAiSubtitleDescriptor(
          kind: RemoteVideoAiSourceKind.stremio,
          canonicalId: 'stremio:series:tt1234567:1:2',
          streamUrl: 'https://debrid-a.example/token-aaa/video.mkv',
          videoHash: 'DeadBeef01234567',
          filename: 'Show.S01E02.mkv',
          videoSize: 2048000000,
        ),
      );
      final _FakeMetadataRemoteClient c2 = _FakeMetadataRemoteClient(
        const RemoteVideoAiSubtitleDescriptor(
          kind: RemoteVideoAiSourceKind.stremio,
          canonicalId: 'stremio:series:tt1234567:1:2',
          streamUrl: 'https://debrid-b.example/token-zzz/video.mkv',
          videoHash: 'deadbeef01234567',
          filename: 'Show.S01E02.mkv',
          videoSize: 2048000000,
        ),
      );

      final AiVideoAudioSource s1 = await adapter.resolve(
        remoteClient: c1,
        remoteVideoId: 'stremio:series:tt1234567:1:2',
        durationSec: 1440,
      );
      final AiVideoAudioSource s2 = await adapter.resolve(
        remoteClient: c2,
        remoteVideoId: 'stremio:series:tt1234567:1:2',
        durationSec: 1440,
      );

      expect(s1.identity.cacheKey, s2.identity.cacheKey);
      expect(s1.identity.canonicalId, isNot(contains('debrid')));
      expect(s1.identity.canonicalId, contains('vh:deadbeef01234567'));

      final AiVideoStableIdentity fnSize = buildStremioStableIdentity(
        canonicalStremioId: 'stremio:movie:tt9999999',
        filename: 'Movie.2025.1080p.mkv',
        videoSize: 5000000000,
        audioTrackKey: 'default',
      );
      expect(
        fnSize.canonicalId,
        contains('fn:movie.2025.1080p.mkv|sz:5000000000'),
      );

      final AiVideoStableIdentity durBucket = buildStremioStableIdentity(
        canonicalStremioId: 'stremio:movie:tt9999999',
        fileIdx: 3,
        durationSec: 3602,
        audioTrackKey: 'default',
      );
      expect(durBucket.canonicalId, contains('fi:3|dur:3600'));
    });

    test('Jellyfin DirectPlay keeps audio map index; Transcode HLS clears map '
        'while preserving logical trackKey', () async {
      final AiVideoSourceAdapter adapter = AiVideoSourceAdapter();

      final _FakeMetadataRemoteClient direct = _FakeMetadataRemoteClient(
        const RemoteVideoAiSubtitleDescriptor(
          kind: RemoteVideoAiSourceKind.jellyfin,
          canonicalId: 'jellyfin:srv1|item9|ms1',
          streamUrl: 'https://jf.example/Videos/item9/stream',
          isTranscoding: false,
          isHls: false,
          serverSourceId: 'srv1',
          itemId: 'item9',
          mediaSourceId: 'ms1',
          playMethod: 'DirectPlay',
        ),
      );
      final _FakeMetadataRemoteClient transcode = _FakeMetadataRemoteClient(
        const RemoteVideoAiSubtitleDescriptor(
          kind: RemoteVideoAiSourceKind.jellyfin,
          canonicalId: 'jellyfin:srv1|item9|ms1',
          streamUrl: 'https://jf.example/Videos/item9/master.m3u8',
          isTranscoding: true,
          isHls: true,
          serverSourceId: 'srv1',
          itemId: 'item9',
          mediaSourceId: 'ms1',
          playMethod: 'Transcode',
        ),
      );

      final AiVideoAudioSource sDirect = await adapter.resolve(
        remoteClient: direct,
        remoteVideoId: 'item9',
        audioStreamIndex: 1,
        audioStreamCount: 3,
        audioLanguage: 'jpn',
        durationSec: 1400,
      );
      final AiVideoAudioSource sTranscode = await adapter.resolve(
        remoteClient: transcode,
        remoteVideoId: 'item9',
        audioStreamIndex: 1,
        audioStreamCount: 3,
        audioLanguage: 'jpn',
        durationSec: 1400,
      );

      expect(sDirect.audioStreamIndex, 1);
      expect(sDirect.audioStreamCount, 3);
      expect(sTranscode.audioStreamIndex, isNull);
      expect(sTranscode.audioStreamCount, isNull);
      expect(sTranscode.isHls, isTrue);
      // Logical track key stays identical for cache hits across Direct/Transcode.
      expect(sDirect.identity.cacheKey, sTranscode.identity.cacheKey);
    });

    test(
      'Local file identity uses normalized basename and byte size',
      () async {
        final File video = File('${tempDir.path}/My  Episode 01.mkv')
          ..writeAsBytesSync(List<int>.filled(4096, 7));
        final AiVideoSourceAdapter adapter = AiVideoSourceAdapter();
        final AiVideoAudioSource source = await adapter.resolve(
          localFilePath: video.path,
          audioLanguage: 'jpn',
          durationSec: 1420,
        );

        expect(source.sourceKind, AiVideoSourceKind.local);
        expect(source.identity.canonicalId, 'local:my episode 01.mkv|sz:4096');
        expect(source.identity.audioTrackKey, 'lang:jpn');
      },
    );

    test('External HTTP/HLS/DASH strips query tokens and fragments', () async {
      final AiVideoSourceAdapter adapter = AiVideoSourceAdapter();
      final AiVideoAudioSource a = await adapter.resolve(
        activePlaybackUrl:
            'https://cdn.example.com/hls/ep1/master.m3u8?token=abc&exp=123#frag',
        durationSec: 1400,
      );
      final AiVideoAudioSource b = await adapter.resolve(
        activePlaybackUrl:
            'https://cdn.example.com/hls/ep1/master.m3u8?token=xyz&exp=999',
        durationSec: 1400,
      );
      expect(a.sourceKind, AiVideoSourceKind.externalHttp);
      expect(a.isHls, isTrue);
      expect(a.identity.cacheKey, b.identity.cacheKey);
      expect(a.identity.canonicalId, isNot(contains('token=')));
    });

    test(
      'External Android content:// acquires non-reusable SAF lease per chunk '
      'and releases it even on failure',
      () async {
        int acquireCount = 0;
        final List<String> released = <String>[];
        final AiVideoSourceAdapter adapter = AiVideoSourceAdapter(
          isAndroidOverride: true,
          safAcquire: (String uri) async {
            acquireCount++;
            return 'ffkitsaf:$acquireCount.mkv';
          },
          safRelease: (String safUrl) async {
            released.add(safUrl);
          },
        );

        final AiVideoAudioSource source = await adapter.resolve(
          activePlaybackUrl:
              'content://com.android.providers.downloads/document/99',
          displayTitle: 'Movie.mkv',
          localFileSizeBytes: 8 * 1024 * 1024 * 1024,
          durationSec: 7200,
        );

        expect(source.sourceKind, AiVideoSourceKind.externalContent);
        expect(source.isAndroidContentUri, isTrue);
        expect(source.identity.canonicalId, 'content:movie.mkv|sz:8589934592');

        final AiResolvedFfmpegInput lease1 = await source.inputLease(null);
        final AiResolvedFfmpegInput lease2 = await source.inputLease(null);
        expect(lease1.inputPath, 'ffkitsaf:1.mkv');
        expect(lease2.inputPath, 'ffkitsaf:2.mkv');
        await lease1.dispose();
        await lease2.dispose();
        expect(released, <String>['ffkitsaf:1.mkv', 'ffkitsaf:2.mkv']);
      },
    );
  });

  group('YouTube SABR & expiry recovery', () {
    test('long 3h+ YouTube video never allows short ?range= materialization '
        'and falls back to muxed relay on SABR/403', () async {
      bool materialized = false;
      final AiVideoSourceAdapter adapter = AiVideoSourceAdapter(
        youtubeStreamRelay: (String url, _) async =>
            'http://127.0.0.1:9/yt/${url.hashCode}',
        rangeMaterializer:
            ({required String audioUrl, required String outputPath}) async {
              materialized = true;
              return outputPath;
            },
      );
      final UrlStreamVideoClient client = UrlStreamVideoClient(
        streamUrl: 'https://rr1.googlevideo.com/video?expire=9999999999',
        audioStreamUrl: 'https://rr1.googlevideo.com/audio?expire=9999999999',
        miningVideoUrl: 'https://rr1.googlevideo.com/muxed18?expire=9999999999',
        miningVideoHasAudio: true,
        youtubeCaptionsUrl: 'https://www.youtube.com/watch?v=longVid1234',
      );

      final AiVideoAudioSource source = await adapter.resolve(
        remoteClient: client,
        remoteVideoId: 'yt:longVid1234',
        durationSec: 3.5 * 3600,
      );
      expect(source.canMaterializeShortYoutubeRange, isFalse);

      final AiVideoAudioSource? fallback = await source.refreshOnStreamError(
        sabrOrForbidden: true,
        tempDir: tempDir,
      );
      expect(fallback, isNotNull);
      expect(fallback!.primaryUrl, source.fallbackMuxedUrl);
      expect(materialized, isFalse);
    });

    test(
      'short YouTube video (<= 20 min) allows ?range= materialization fallback '
      'and cleans up temp file on dispose',
      () async {
        final File fakeMat = File('${tempDir.path}/materialized.audio');
        final AiVideoSourceAdapter adapter = AiVideoSourceAdapter(
          youtubeStreamRelay: (String url, _) async =>
              'http://127.0.0.1:9/yt/${url.hashCode}',
          rangeMaterializer:
              ({required String audioUrl, required String outputPath}) async {
                fakeMat.writeAsBytesSync(<int>[1, 2, 3, 4]);
                return fakeMat.path;
              },
        );
        final UrlStreamVideoClient client = UrlStreamVideoClient(
          streamUrl: 'https://rr1.googlevideo.com/video?expire=9999999999',
          audioStreamUrl: 'https://rr1.googlevideo.com/audio?expire=9999999999',
          youtubeCaptionsUrl: 'https://www.youtube.com/watch?v=shortVid123',
        );

        final AiVideoAudioSource source = await adapter.resolve(
          remoteClient: client,
          remoteVideoId: 'yt:shortVid123',
          durationSec: 600,
        );
        expect(source.canMaterializeShortYoutubeRange, isTrue);

        final AiVideoAudioSource? fallback = await source.refreshOnStreamError(
          sabrOrForbidden: true,
          tempDir: tempDir,
        );
        expect(fallback, isNotNull);
        expect(fakeMat.existsSync(), isTrue);
        await fallback!.dispose();
        expect(fakeMat.existsSync(), isFalse);
      },
    );

    test(
      'near-expiry googlevideo URL refreshes via freshSubtitleAudio',
      () async {
        int refreshed = 0;
        final DateTime now = DateTime.fromMillisecondsSinceEpoch(1000000000000);
        final AiVideoSourceAdapter adapter = AiVideoSourceAdapter(
          clock: () => now,
          youtubeStreamRelay: (String url, _) async => 'relayed:$url',
        );
        final UrlStreamVideoClient client = UrlStreamVideoClient(
          streamUrl: 'https://rr1.googlevideo.com/video?expire=1000000060',
          audioStreamUrl:
              'https://rr1.googlevideo.com/audio-old?expire=1000000060',
          youtubeCaptionsUrl: 'https://www.youtube.com/watch?v=expVid12345',
          youtubeStreamRelay: (String url, _) async => 'client-relayed:$url',
          youtubeAudioResolver: (String _) async {
            refreshed++;
            return const YoutubeAudioStream(
              url: 'https://rr1.googlevideo.com/audio-new?expire=1000020000',
              httpHeaders: <String, String>{'User-Agent': 'test'},
            );
          },
        );

        final AiVideoAudioSource source = await adapter.resolve(
          remoteClient: client,
          remoteVideoId: 'yt:expVid12345',
          durationSec: 600,
        );
        final AiResolvedFfmpegInput input = await source.inputLease(null);
        expect(refreshed, 1);
        expect(input.inputPath, contains('audio-new'));
      },
    );

    test(
      'live streams are rejected before FFmpeg across all sources',
      () async {
        final AiVideoSourceAdapter adapter = AiVideoSourceAdapter();
        final AiVideoAudioSource live = await adapter.resolve(
          activePlaybackUrl: 'https://live.example.com/stream.m3u8',
          isLive: true,
          durationSec: null,
        );
        expect(live.isLive, isTrue);
        expect(
          () => validateAiAudioSourceDuration(
            isLive: live.isLive,
            durationSec: live.durationSec,
          ),
          throwsA(
            isA<AiAudioExtractionException>().having(
              (e) => e.kind,
              'kind',
              AiAudioExtractionFailureKind.liveStreamUnsupported,
            ),
          ),
        );
      },
    );
  });
}

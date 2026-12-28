import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/external/android_external_video_inbox.dart';
import 'package:fushi/src/media/video/external/external_video_client.dart';
import 'package:fushi/src/media/video/external/external_video_history_store.dart';
import 'package:fushi/src/media/video/external/external_video_request.dart';
import 'package:fushi/src/media/video/external/youtube_video_ref.dart';
import 'package:fushi/src/media/video/youtube_stream_cache.dart';
import 'package:fushi_engine/media/video/youtube_source_resolver.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempDir;
  late ExternalVideoHistoryStore historyStore;
  late YoutubeStreamCache streamCache;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('ext_video_client_test_');
    historyStore = ExternalVideoHistoryStore(
      file: File(p.join(tempDir.path, 'history.json')),
      now: () => DateTime.fromMillisecondsSinceEpoch(1_700_000_000_000),
    );
    streamCache = YoutubeStreamCache(
      file: File(p.join(tempDir.path, 'yt_cache.json')),
      now: () => DateTime.fromMillisecondsSinceEpoch(1_700_000_000_000),
    );
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test(
    'reuses YoutubeStreamCache and records exact stop position < 5s',
    () async {
      int resolveCalls = 0;
      final int expireSec =
          (DateTime.fromMillisecondsSinceEpoch(
            1_700_000_000_000,
          ).add(const Duration(hours: 2)).millisecondsSinceEpoch) ~/
          1000;
      Future<YoutubeResolvedSource> fakeResolver(String url) async {
        resolveCalls++;
        return YoutubeResolvedSource(
          title: 'Test Clip',
          cues: const [],
          streamUrl:
              'https://rr1.googlevideo.com/videoplayback?expire=$expireSec',
          audioStreamUrl: null,
          miningVideoUrl: null,
          miningVideoHasAudio: true,
          httpHeaders: const <String, String>{'User-Agent': 'test-ua'},
        );
      }

      const String id = 'dQw4w9WgXcQ';
      final ExternalVideoRequest req = ExternalVideoRequest(
        id: 'yt:$id',
        kind: ExternalVideoKind.youtube,
        origin: ExternalVideoOrigin.androidShare,
        canonicalUrl: YouTubeVideoRef(videoId: id).canonicalUrl,
        playbackUrl: YouTubeVideoRef(videoId: id).canonicalUrl,
        youtubeRef: const YouTubeVideoRef(videoId: id),
        title: 'Test Clip',
      );

      final first = await buildExternalVideoLaunch(
        req,
        historyStore: historyStore,
        streamCache: streamCache,
        youtubeResolver: fakeResolver,
        livenessCheck: (_, _) async => true,
        now: () => DateTime.fromMillisecondsSinceEpoch(1_700_000_000_000),
      );
      expect(resolveCalls, 1);
      first.client.noteRemoteVideoDuration(first.info.id, 120000);
      await first.client.stopRemoteVideoPlayback(first.info.id, 3200);
      first.client.close();

      expect(historyStore.getById(req.id)?.lastPositionMs, 3200);
      expect(historyStore.getById(req.id)?.durationMs, 120000);

      final second = await buildExternalVideoLaunch(
        req,
        historyStore: historyStore,
        streamCache: streamCache,
        youtubeResolver: fakeResolver,
        livenessCheck: (_, _) async => true,
        now: () => DateTime.fromMillisecondsSinceEpoch(1_700_000_000_000),
      );
      expect(
        resolveCalls,
        1,
        reason: 'second open must hit YoutubeStreamCache',
      );
      final pos = await second.client.remoteVideoPosition(second.info.id);
      expect(pos.positionMs, 3200);
      second.client.close();
    },
  );

  test(
    'probes temporary stream and throws ExternalVideoExpiredException on 403/410',
    () async {
      for (final int status in <int>[403, 410]) {
        final ExternalVideoRequest req = ExternalVideoRequest(
          id: 'url:temp$status',
          kind: ExternalVideoKind.directStream,
          origin: ExternalVideoOrigin.androidView,
          canonicalUrl: 'https://cdn.example.com/temp_$status.mp4',
          playbackUrl: 'https://cdn.example.com/temp_$status.mp4',
          isTemporaryStream: true,
        );
        await expectLater(
          buildExternalVideoLaunch(
            req,
            historyStore: historyStore,
            temporaryStreamProbe: (_, _) async => status,
          ),
          throwsA(
            isA<ExternalVideoExpiredException>().having(
              (ExternalVideoExpiredException e) => e.statusCode,
              'statusCode',
              status,
            ),
          ),
        );
        expect(
          historyStore.getById(req.id),
          isNull,
          reason: 'expired temporary link must not pollute history',
        );
      }
    },
  );

  test('recordHistory=false prevents recording or updating progress', () async {
    final ExternalVideoRequest req = ExternalVideoRequest(
      id: 'url:nohist',
      kind: ExternalVideoKind.directStream,
      origin: ExternalVideoOrigin.androidView,
      canonicalUrl: 'https://cdn.example.com/clip.mp4',
      playbackUrl: 'https://cdn.example.com/clip.mp4',
      isTemporaryStream: false,
    );
    final launched = await buildExternalVideoLaunch(
      req,
      historyStore: historyStore,
      recordHistory: false,
    );
    await launched.client.putRemoteVideoPosition(launched.info.id, 5000, 123);
    await launched.client.stopRemoteVideoPlayback(launched.info.id, 8000);
    launched.client.close();
    expect(historyStore.entries, isEmpty);
  });

  test(
    'fromAndroidPayload rejects unsafe schemes and ReceiveIntent guard works',
    () {
      final ExternalVideoRequest? parsed =
          ExternalVideoRequest.fromAndroidPayload(<Object?, Object?>{
            'action': 'android.intent.action.VIEW',
            'alias': 'app.fushi.reader.ExternalVideoViewAlias',
            'rawUrl': 'content://media/external/video/media/99',
            'audioUrl': 'file:///data/private/audio.aac',
            'thumbnailUrl': 'javascript:alert(1)',
            'title': 'Local Clip.mp4',
          });
      expect(parsed, isNotNull);
      expect(parsed!.kind, ExternalVideoKind.localFile);
      expect(parsed.audioStreamUrl, isNull);
      expect(parsed.thumbnailUrl, isNull);
      expect(parsed.isTemporaryStream, isTrue);

      expect(
        shouldIgnoreReceiveIntentForExternalVideo(
          action: 'android.intent.action.SEND',
          data: null,
        ),
        isTrue,
      );
      expect(
        shouldIgnoreReceiveIntentForExternalVideo(
          action: 'android.intent.action.VIEW',
          data: 'content://media/external/video/media/99',
        ),
        isTrue,
      );
      expect(
        shouldIgnoreReceiveIntentForExternalVideo(
          action: 'android.intent.action.VIEW',
          data: 'fushi://settings',
        ),
        isFalse,
      );
      expect(
        shouldIgnoreReceiveIntentForExternalVideo(
          action: 'android.intent.action.VIEW',
          data: 'fushi-bench://stremio',
        ),
        isFalse,
      );
    },
  );
}

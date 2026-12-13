import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/online/anime_source_video_client.dart'
    show AnimeSourceTorrentVideoException;
import 'package:fushi/src/media/video/stremio/stremio_video_client.dart';
import 'package:fushi/src/sync/remote_video_client.dart';
import 'package:fushi_engine/sync/fushi_library_host_service.dart'
    show RemoteVideoInfo, RemoteVideoStreamUrls;
import 'package:fushi_stremio/fushi_stremio.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Progress {
  _Progress(this.videoId, this.positionMs, this.durationMs, this.flush);
  final String videoId;
  final int positionMs;
  final int durationMs;
  final bool flush;
}

/// Stands in for the core: the real client is a final class.
class _FakePlayback implements StremioPlayback {
  List<StremioStream> streamList = const <StremioStream>[];
  List<StremioSubtitle> subtitleList = const <StremioSubtitle>[];
  StremioException? streamsError;
  final List<_Progress> progressCalls = <_Progress>[];
  final List<String> streamRequests = <String>[];

  @override
  List<LibraryEntry> get library => const <LibraryEntry>[];

  @override
  Future<List<StremioStream>> streams(String type, String videoId) async {
    streamRequests.add('$type/$videoId');
    final StremioException? error = streamsError;
    if (error != null) throw error;
    return streamList;
  }

  @override
  Future<List<StremioSubtitle>> subtitles(String type, String videoId) async =>
      subtitleList;

  @override
  Future<void> progress(
    MediaItem item,
    String videoId,
    int positionMs,
    int durationMs, {
    bool flush = false,
  }) async {
    progressCalls.add(_Progress(videoId, positionMs, durationMs, flush));
  }
}

const String _hash = '0123456789abcdef0123456789abcdef01234567';

void main() {
  late _FakePlayback core;
  late StremioVideoClient client;

  final MediaItem series = MediaItem(
    id: 'tt1',
    type: 'series',
    name: 'Show',
    videos: const <StremioVideo>[
      StremioVideo(id: 'tt1:1:2', title: 'Two', season: 1, episode: 2),
      StremioVideo(id: 'tt1:1:1', title: 'One', season: 1, episode: 1),
    ],
  );

  String idOf(String videoId) => stremioPlayerVideoId('series', videoId);

  setUp(() {
    core = _FakePlayback();
    client = StremioVideoClient(
      stremio: core,
      item: series,
      httpClient: MockClient((http.Request _) async => http.Response('', 404)),
    );
  });

  tearDown(() => client.close());

  group('listing', () {
    test('episodes are ordered and carry stable player ids', () {
      final List<RemoteVideoInfo> videos = client.remoteVideos;
      expect(videos.map((RemoteVideoInfo v) => v.id), <String>[
        idOf('tt1:1:1'),
        idOf('tt1:1:2'),
      ]);
      expect(videos.first.collection?.collectionName, 'Show');
      expect(client.remoteVideoEpisodeNumber(idOf('tt1:1:2')), 2);
    });

    test('a movie without videos is one synthetic video', () {
      final List<StremioVideo> videos = StremioVideoClient.orderedVideos(
        MediaItem(id: 'tt9', type: 'movie', name: 'Film'),
      );
      expect(videos, hasLength(1));
      expect(videos.single.id, 'tt9');
    });
  });

  group('stream choice', () {
    test('https is preferred over http', () async {
      core.streamList = const <StremioStream>[
        StremioStream(name: 'plain', url: 'http://cdn.example/a.mkv'),
        StremioStream(name: 'secure', url: 'https://cdn.example/b.mkv'),
      ];
      final RemoteVideoStreamUrls urls = await client.remoteVideoStreamUrls(
        idOf('tt1:1:1'),
      );
      expect(urls.streamUrl, 'https://cdn.example/b.mkv');
      expect(core.streamRequests, <String>['series/tt1:1:1']);
    });

    test('streams listed by the title itself play without an addon', () async {
      final MediaItem withStreams = MediaItem(
        id: 'tt2',
        type: 'movie',
        name: 'Film',
        videos: const <StremioVideo>[
          StremioVideo(
            id: 'tt2',
            title: 'Film',
            streams: <StremioStream>[
              StremioStream(name: 'inline', url: 'https://cdn.example/c.mkv'),
            ],
          ),
        ],
      );
      core.streamsError = const StremioException('closed');
      final StremioVideoClient inline = StremioVideoClient(
        stremio: core,
        item: withStreams,
        httpClient: MockClient(
          (http.Request _) async => http.Response('', 404),
        ),
      );
      addTearDown(inline.close);
      final RemoteVideoStreamUrls urls = await inline.remoteVideoStreamUrls(
        stremioPlayerVideoId('movie', 'tt2'),
      );
      expect(urls.streamUrl, 'https://cdn.example/c.mkv');
    });

    test('an addon failure is a refusal, not a leak of the code', () async {
      core.streamsError = const StremioException('closed');
      expect(
        client.remoteVideoStreamUrls(idOf('tt1:1:1')),
        throwsA(isA<RemoteVideoStreamRefusedException>()),
      );
    });

    test('loopback streams are refused', () async {
      core.streamList = const <StremioStream>[
        StremioStream(name: 'local', url: 'http://127.0.0.1:8080/a.mkv'),
      ];
      expect(
        client.remoteVideoStreamUrls(idOf('tt1:1:1')),
        throwsA(isA<RemoteVideoStreamRefusedException>()),
      );
    });

    test('a stream with a credential header is refused whole', () async {
      core.streamList = const <StremioStream>[
        StremioStream(
          name: 'auth',
          url: 'https://cdn.example/a.mkv',
          headers: <String, String>{'Authorization': 'Bearer x'},
        ),
      ];
      Object? caught;
      try {
        await client.remoteVideoStreamUrls(idOf('tt1:1:1'));
      } on Object catch (e) {
        caught = e;
      }
      expect(caught, isA<RemoteVideoStreamRefusedException>());
      // The refusal text never repeats the header value.
      expect(
        (caught! as RemoteVideoStreamRefusedException).message,
        isNot(contains('Bearer')),
      );
    });

    test('a magnet goes to the download dialog path', () async {
      core.streamList = const <StremioStream>[
        StremioStream(name: 'torrent', magnet: 'magnet:?xt=urn:btih:$_hash'),
      ];
      expect(
        client.remoteVideoStreamUrls(idOf('tt1:1:1')),
        throwsA(
          isA<AnimeSourceTorrentVideoException>().having(
            (AnimeSourceTorrentVideoException e) => e.magnetUri,
            'magnetUri',
            contains(_hash),
          ),
        ),
      );
    });

    test('a playable http stream wins over a magnet', () async {
      core.streamList = const <StremioStream>[
        StremioStream(name: 'torrent', magnet: 'magnet:?xt=urn:btih:$_hash'),
        StremioStream(name: 'direct', url: 'https://cdn.example/d.mkv'),
      ];
      final RemoteVideoStreamUrls urls = await client.remoteVideoStreamUrls(
        idOf('tt1:1:1'),
      );
      expect(urls.streamUrl, 'https://cdn.example/d.mkv');
    });
  });

  group('subtitles', () {
    test(
      'addon subtitles become external tracks, unsafe ones dropped',
      () async {
        core.streamList = const <StremioStream>[
          StremioStream(name: 'direct', url: 'https://cdn.example/d.mkv'),
        ];
        core.subtitleList = const <StremioSubtitle>[
          StremioSubtitle(
            id: '1',
            lang: 'eng',
            url: 'https://subs.example/a.srt',
          ),
          StremioSubtitle(id: '2', lang: 'por', url: 'http://localhost/b.srt'),
        ];
        final RemoteVideoStreamUrls urls = await client.remoteVideoStreamUrls(
          idOf('tt1:1:1'),
        );
        expect(urls.embeddedSubtitleTracks, hasLength(1));
        expect(urls.embeddedSubtitleTracks.single.language, 'en');
        expect(urls.embeddedSubtitleTracks.single.isExternalFile, isTrue);
      },
    );
  });

  group('progress', () {
    test('is throttled and flushed with the final position on stop', () async {
      final String id = idOf('tt1:1:1');
      client.noteRemoteVideoDuration(id, 100000);
      await client.startRemoteVideoPlayback(id, 0);
      await client.putRemoteVideoPosition(id, 30000, 0);
      await Future<void>.delayed(Duration.zero);
      await client.putRemoteVideoPosition(id, 31000, 0);
      await client.putRemoteVideoPosition(id, 32000, 0);
      await Future<void>.delayed(Duration.zero);
      // Only the first tick went out; the rest waits for the interval.
      expect(core.progressCalls, hasLength(1));
      expect(core.progressCalls.single.videoId, 'tt1:1:1');
      expect(core.progressCalls.single.positionMs, 30000);

      await client.stopRemoteVideoPlayback(id, 33000);
      final _Progress last = core.progressCalls.last;
      expect(last.positionMs, 33000);
      expect(last.durationMs, 100000);
      expect(last.flush, isTrue);
    });
  });
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/online/anime_source_video_client.dart'
    show AnimeSourceTorrentVideoException;
import 'package:fushi/src/media/video/stremio/stremio_source_memory.dart';
import 'package:fushi/src/media/video/stremio/stremio_stream_resolver.dart';
import 'package:fushi/src/media/video/stremio/stremio_stream_safety.dart'
    show StremioRejection;
import 'package:fushi/src/media/video/stremio/stremio_video_client.dart';
import 'package:fushi/src/sync/remote_video_client.dart';
import 'package:fushi_engine/sync/fushi_library_host_service.dart'
    show RemoteVideoInfo, RemoteVideoStreamUrls;
import 'package:fushi_stremio/fushi_stremio.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:media_kit/media_kit.dart' as mk;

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
  List<StremioProviderStatus> providerList = const <StremioProviderStatus>[];
  List<StremioSubtitle> subtitleList = const <StremioSubtitle>[];
  StremioException? streamsError;
  final List<_Progress> progressCalls = <_Progress>[];
  final List<String> streamRequests = <String>[];

  /// `streams` / `subtitles`, in the order the core was asked.
  final List<String> calls = <String>[];

  List<LibraryEntry> libraryEntries = const <LibraryEntry>[];
  final Set<String> watchedSet = <String>{};

  @override
  List<LibraryEntry> get library => libraryEntries;

  @override
  Future<Set<String>> markWatched(
    MediaItem item, {
    String? videoId,
    required bool watched,
  }) async {
    if (videoId != null) {
      if (watched) {
        watchedSet.add(videoId);
      } else {
        watchedSet.remove(videoId);
      }
    }
    return Set<String>.unmodifiable(watchedSet);
  }

  @override
  Future<StremioStreamResult> resolveStreams(
    String type,
    String videoId,
  ) async {
    calls.add('streams');
    streamRequests.add('$type/$videoId');
    final StremioException? error = streamsError;
    if (error != null) throw error;
    return StremioStreamResult(streams: streamList, providers: providerList);
  }

  @override
  Future<List<StremioStream>> streams(String type, String videoId) async =>
      (await resolveStreams(type, videoId)).streams;

  @override
  Future<List<StremioSubtitle>> subtitles(
    String type,
    String videoId, {
    String? imdbId,
    int? season,
    int? episode,
    String? canonicalId,
    Map<String, Object?> extra = const <String, Object?>{},
  }) async {
    calls.add('subtitles');
    return subtitleList;
  }

  Map<String, Object?>? lastWatchSubtitlesArgs;

  @override
  Stream<StremioSubtitleResult> watchSubtitles(
    String type,
    String videoId, {
    String? imdbId,
    int? season,
    int? episode,
    String? canonicalId,
    Map<String, Object?> extra = const <String, Object?>{},
  }) {
    calls.add('watchSubtitles');
    lastWatchSubtitlesArgs = <String, Object?>{
      'type': type,
      'videoId': videoId,
      'imdbId': imdbId,
      'season': season,
      'episode': episode,
      'extra': extra,
    };
    return Stream<StremioSubtitleResult>.value(
      StremioSubtitleResult(
        subtitles: subtitleList,
        providers: const <StremioProviderStatus>[],
        done: true,
      ),
    );
  }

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

http.Client _noNetwork() =>
    MockClient((http.Request _) async => http.Response('', 404));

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
      httpClient: _noNetwork(),
    );
  });

  tearDown(() => client.close());

  group('classifyStremioStream', () {
    test('an https url is direct, with the safe headers only', () {
      final StremioClassifiedStream c = classifyStremioStream(
        const StremioStream(
          name: 'AIOStreams 4K DV HDR10 HEVC Atmos',
          addonId: 'aio',
          addonName: 'AIOStreams',
          url: 'https://cdn.example/a.mkv',
          headers: <String, String>{
            'Referer': 'https://cdn.example/',
            'X-Forwarded-For': '1.2.3.4',
          },
        ),
      );
      expect(c.kind, StremioStreamKind.direct);
      expect(c.uri.toString(), 'https://cdn.example/a.mkv');
      expect(c.headers, <String, String>{'Referer': 'https://cdn.example/'});
      expect(c.providerLabel, 'AIOStreams');
      expect(c.badges, <String>['4K', 'DV', 'HDR', 'HEVC', 'Atmos', 'HTTPS']);
      expect(c.key, 'aio|AIOStreams 4K DV HDR10 HEVC Atmos|${c.uri}');
    });

    test('a stream that needs response rewriting is still direct', () {
      final StremioClassifiedStream c = classifyStremioStream(
        const StremioStream(
          name: 'proxy',
          url: 'https://cdn.example/a.mkv',
          requiresProxy: true,
        ),
      );
      expect(c.kind, StremioStreamKind.direct);
    });

    test('plain http is direct and tagged HTTP', () {
      final StremioClassifiedStream c = classifyStremioStream(
        const StremioStream(
          name: 'Show',
          description: '1080p WEB-DL x265',
          url: 'http://cdn.example/a.mkv',
        ),
      );
      expect(c.kind, StremioStreamKind.direct);
      expect(c.badges, <String>['1080p', 'HEVC', 'HTTP']);
    });

    test('a magnet is a torrent', () {
      final StremioClassifiedStream c = classifyStremioStream(
        const StremioStream(
          name: 'torrent',
          magnet: 'magnet:?xt=urn:btih:$_hash',
        ),
      );
      expect(c.kind, StremioStreamKind.magnet);
      expect(c.magnetUri, contains(_hash));
      expect(c.badges.last, 'Torrent');
    });

    test('links for other apps are external', () {
      expect(
        classifyStremioStream(
          const StremioStream(
            name: 'watch',
            externalUrl: 'https://example.org/watch/1',
          ),
        ).kind,
        StremioStreamKind.external,
      );
      expect(
        classifyStremioStream(
          const StremioStream(name: 'trailer', youtubeId: 'abc123'),
        ).kind,
        StremioStreamKind.external,
      );
    });

    test('unsafe or empty streams are refused with the reason', () {
      final StremioClassifiedStream loopback = classifyStremioStream(
        const StremioStream(name: 'local', url: 'http://127.0.0.1:8080/a.mkv'),
      );
      expect(loopback.kind, StremioStreamKind.refused);
      expect(loopback.rejection, StremioRejection.blockedHost);

      final StremioClassifiedStream secret = classifyStremioStream(
        const StremioStream(
          name: 'auth',
          url: 'https://cdn.example/a.mkv',
          headers: <String, String>{'Authorization': 'Bearer x'},
        ),
      );
      expect(secret.kind, StremioStreamKind.refused);
      expect(secret.rejection, StremioRejection.sensitiveHeaders);

      final StremioClassifiedStream empty = classifyStremioStream(
        const StremioStream(name: 'nothing'),
      );
      expect(empty.kind, StremioStreamKind.refused);
      expect(empty.rejection, StremioRejection.badUrl);
    });

    test('streams sort direct (https first), torrent, external, refused', () {
      final List<StremioClassifiedStream> sorted = sortClassifiedStreams(
        <StremioStream>[
          const StremioStream(name: 'nothing'),
          const StremioStream(name: 'ext', externalUrl: 'https://e.example/'),
          const StremioStream(
            name: 'mag',
            magnet: 'magnet:?xt=urn:btih:$_hash',
          ),
          const StremioStream(name: 'plain', url: 'http://cdn.example/p.mkv'),
          const StremioStream(name: 'secure', url: 'https://cdn.example/s.mkv'),
        ].map(classifyStremioStream),
      );
      expect(sorted.map((StremioClassifiedStream c) => c.stream.name), <String>[
        'secure',
        'plain',
        'mag',
        'ext',
        'nothing',
      ]);
    });
  });

  group('provider summaries', () {
    test('counts and statuses, nothing else', () {
      expect(
        describeStremioProviders(const <StremioProviderStatus>[
          StremioProviderStatus(
            id: 'a',
            name: 'AIOStreams',
            status: 'ok',
            count: 12,
          ),
          StremioProviderStatus(
            id: 'n',
            name: 'NoTorrent',
            status: 'empty',
            count: 0,
          ),
          StremioProviderStatus(
            id: 'l',
            name: 'Local Files',
            status: 'skipped',
            count: 0,
          ),
        ]),
        'AIOStreams: 12 · NoTorrent: 0 · Local Files: skipped',
      );
    });

    test('an addon that has not answered yet reads as loading', () {
      const List<StremioProviderStatus> providers = <StremioProviderStatus>[
        StremioProviderStatus(
          id: 'a',
          name: 'AIOStreams',
          status: 'loading',
          count: 0,
          index: 0,
        ),
        StremioProviderStatus(
          id: 'n',
          name: 'NoTorrent',
          status: 'ok',
          count: 3,
          index: 1,
        ),
        StremioProviderStatus(
          id: 't',
          name: 'Torrentio',
          status: 'timeout',
          count: 0,
          error: 'timeout',
          index: 2,
        ),
      ];
      expect(
        describeStremioProviders(providers),
        'AIOStreams: loading · NoTorrent: 3 · Torrentio: timeout',
      );
      expect(stremioProviderPillLabel(providers[0]), 'AIOStreams (…)');
      expect(stremioProviderPillLabel(providers[1]), 'NoTorrent (3)');
      expect(stremioProviderPillLabel(providers[2]), 'Torrentio (timeout)');
    });

    test('a loading addon with a hostile name still shows no URL', () {
      const StremioProviderStatus loading = StremioProviderStatus(
        id: 'x',
        name: 'https://token@host.example/manifest.json',
        status: 'loading',
        count: 0,
      );
      expect(
        describeStremioProviders(const <StremioProviderStatus>[loading]),
        'Addon: loading',
      );
      expect(stremioProviderPillLabel(loading), 'Addon (…)');
    });

    test('a growing result keeps the title\'s own streams first, once', () {
      const StremioStream inline = StremioStream(
        name: 'inline',
        url: 'https://cdn.example/i.mkv',
      );
      const StremioStream first = StremioStream(
        name: 'A',
        url: 'https://cdn.example/a.mkv',
      );
      const StremioStream second = StremioStream(
        name: 'B',
        magnet: 'magnet:?xt=urn:btih:$_hash',
      );
      List<String> names(List<StremioStream> streams) => <String>[
        for (final StremioStream s in streams) s.name,
      ];
      // Before any addon answers: the inline streams alone.
      expect(
        names(
          mergeStremioStreams(const <StremioStream>[
            inline,
          ], const <StremioStream>[]),
        ),
        <String>['inline'],
      );
      // Each update carries everything received so far.
      expect(
        names(
          mergeStremioStreams(
            const <StremioStream>[inline],
            const <StremioStream>[first],
          ),
        ),
        <String>['inline', 'A'],
      );
      expect(
        names(
          mergeStremioStreams(
            const <StremioStream>[inline],
            const <StremioStream>[inline, first, second],
          ),
        ),
        <String>['inline', 'A', 'B'],
      );
    });

    test('error text that is not a short code never leaks', () {
      const StremioProviderStatus leaky = StremioProviderStatus(
        id: 'x',
        name: 'https://token@host.example/manifest.json',
        status: 'error',
        count: 0,
        error: 'GET https://host.example/secret-token/stream failed',
      );
      final String summary = describeStremioProviders(
        const <StremioProviderStatus>[leaky],
      );
      expect(summary, 'Addon: error');
      expect(summary, isNot(contains('token')));
      expect(stremioProviderPillLabel(leaky), 'Addon (error)');
      expect(
        stremioProviderPillLabel(
          const StremioProviderStatus(
            id: 'n',
            name: 'NoTorrent',
            status: 'error',
            count: 0,
            error: 'network',
          ),
        ),
        'NoTorrent (error: network)',
      );
    });

    test('image urls from addons must be safe http(s)', () {
      expect(stremioSafeImageUrl('https://img.example/p.jpg'), isNotNull);
      expect(stremioSafeImageUrl('http://127.0.0.1/p.jpg'), isNull);
      expect(stremioSafeImageUrl('file:///etc/passwd'), isNull);
      expect(stremioSafeImageUrl(null), isNull);
    });
  });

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

    test('variants sharing a path select the exact offered URL', () async {
      core.streamList = const <StremioStream>[
        StremioStream(name: 'cdn', url: 'https://media.example/a?quality=sd'),
        StremioStream(name: 'cdn', url: 'https://media.example/a?quality=hd'),
      ];
      final String id = idOf('tt1:1:1');
      await client.remoteVideoStreamUrls(id);
      client.streamVariantIndex = 1;
      final RemoteVideoStreamUrls urls = await client.remoteVideoStreamUrls(id);
      expect(urls.streamUrl, 'https://media.example/a?quality=hd');
      expect(core.streamRequests, hasLength(1));
    });

    test('streams are returned without waiting for subtitle addons', () async {
      core.streamList = const <StremioStream>[
        StremioStream(name: 'secure', url: 'https://cdn.example/b.mkv'),
      ];
      final String id = idOf('tt1:1:1');
      await client.remoteVideoStreamUrls(id);
      expect(core.calls, <String>['streams']);
      await client.watchProgressiveSubtitles(id).toList();
      expect(core.calls, <String>['streams', 'watchSubtitles']);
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
        httpClient: _noNetwork(),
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

    test(
      'with nothing playable the message says which addons answered',
      () async {
        core.providerList = const <StremioProviderStatus>[
          StremioProviderStatus(
            id: 'a',
            name: 'AIOStreams',
            status: 'ok',
            count: 0,
          ),
          StremioProviderStatus(
            id: 'l',
            name: 'Local Files',
            status: 'skipped',
            count: 0,
          ),
        ];
        Object? caught;
        try {
          await client.remoteVideoStreamUrls(idOf('tt1:1:1'));
        } on Object catch (e) {
          caught = e;
        }
        expect(caught, isA<RemoteVideoStreamRefusedException>());
        expect(
          (caught! as RemoteVideoStreamRefusedException).message,
          contains('AIOStreams: 0 · Local Files: skipped'),
        );
      },
    );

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

  group('the stream picker hand-off', () {
    const StremioStream first = StremioStream(
      name: 'Stream A',
      addonId: 'a',
      addonName: 'AIOStreams',
      url: 'https://cdn.example/1.mkv',
    );
    const StremioStream second = StremioStream(
      name: 'Stream B',
      addonId: 'a',
      addonName: 'AIOStreams',
      url: 'https://cdn.example/2.mkv',
    );

    test('a preloaded list with a pinned key plays that exact stream, '
        'without asking the addons again', () async {
      final StremioVideoClient picked = StremioVideoClient(
        stremio: core,
        item: series,
        httpClient: _noNetwork(),
        preloadedStreams: const <String, List<StremioStream>>{
          'tt1:1:1': <StremioStream>[first, second],
        },
        initialPinnedStreamKeys: <String, String>{
          idOf('tt1:1:1'): classifyStremioStream(second).key,
        },
      );
      addTearDown(picked.close);
      final RemoteVideoStreamUrls urls = await picked.remoteVideoStreamUrls(
        idOf('tt1:1:1'),
      );
      expect(urls.streamUrl, 'https://cdn.example/2.mkv');
      expect(core.streamRequests, isEmpty);
      expect(picked.streamVariantIndex, 1);
      final List<String> labels = <String>[
        for (final RemoteVideoStreamVariant v in picked.streamVariants) v.label,
      ];
      expect(labels, <String>[
        'AIOStreams · Stream A · cdn.example',
        'AIOStreams · Stream B · cdn.example',
      ]);
    });

    test('without a pin the first candidate still wins', () async {
      final StremioVideoClient picked = StremioVideoClient(
        stremio: core,
        item: series,
        httpClient: _noNetwork(),
        preloadedStreams: const <String, List<StremioStream>>{
          'tt1:1:1': <StremioStream>[first, second],
        },
      );
      addTearDown(picked.close);
      final RemoteVideoStreamUrls urls = await picked.remoteVideoStreamUrls(
        idOf('tt1:1:1'),
      );
      expect(urls.streamUrl, 'https://cdn.example/1.mkv');
      expect(core.streamRequests, isEmpty);
    });

    test('other episodes are still asked of the addons', () async {
      core.streamList = const <StremioStream>[
        StremioStream(name: 'ep2', url: 'https://cdn.example/ep2.mkv'),
      ];
      final StremioVideoClient picked = StremioVideoClient(
        stremio: core,
        item: series,
        httpClient: _noNetwork(),
        preloadedStreams: const <String, List<StremioStream>>{
          'tt1:1:1': <StremioStream>[first],
        },
      );
      addTearDown(picked.close);
      final RemoteVideoStreamUrls urls = await picked.remoteVideoStreamUrls(
        idOf('tt1:1:2'),
      );
      expect(urls.streamUrl, 'https://cdn.example/ep2.mkv');
      expect(core.streamRequests, <String>['series/tt1:1:2']);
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
        final String id = idOf('tt1:1:1');
        final RemoteVideoStreamUrls urls = await client.remoteVideoStreamUrls(
          id,
        );
        expect(urls.embeddedSubtitleTracks, isEmpty);
        final StremioProgressiveSubtitleSnapshot snapshot =
            (await client.watchProgressiveSubtitles(id).toList()).last;
        expect(snapshot.tracks, hasLength(1));
        expect(snapshot.tracks.single.language, 'en');
        expect(snapshot.tracks.single.isExternalFile, isTrue);
      },
    );
  });

  final String? mpv = Platform.environment['FUSHI_TEST_LIBMPV'];
  test(
    'plays a generated HTTP clip with the selected stream headers',
    () async {
      final List<NetworkInterface> interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      );
      final InternetAddress host = interfaces
          .expand((i) => i.addresses)
          .firstWhere((a) {
            final List<int> ip = a.rawAddress;
            return ip[0] == 10 ||
                (ip[0] == 192 && ip[1] == 168) ||
                (ip[0] == 172 && ip[1] >= 16 && ip[1] <= 31);
          });
      final HttpServer server = await HttpServer.bind(host, 0);
      addTearDown(() => server.close(force: true));
      final List<int> clip = await File(
        Platform.environment['FUSHI_TEST_CLIP']!,
      ).readAsBytes();
      const String referer = 'https://media.example/';
      bool received = false;
      server.listen((HttpRequest request) async {
        final HttpResponse response = request.response;
        if (request.uri.path == '/fixture.mp4' &&
            request.headers.value('referer') == referer) {
          received = true;
          response.headers.contentType = ContentType('video', 'mp4');
          response.contentLength = clip.length;
          response.add(clip);
        } else {
          response.statusCode = HttpStatus.forbidden;
        }
        await response.close();
      });
      core.streamList = <StremioStream>[
        StremioStream(
          name: 'fixture',
          url: 'http://${host.address}:${server.port}/fixture.mp4',
          headers: const <String, String>{'Referer': referer},
        ),
      ];
      final RemoteVideoStreamUrls urls = await client.remoteVideoStreamUrls(
        idOf('tt1:1:1'),
      );
      mk.MediaKit.ensureInitialized(libmpv: mpv!);
      final mk.Player player = mk.Player();
      addTearDown(player.dispose);
      final dynamic native = player.platform;
      await native.setProperty('vo', 'null');
      await native.setProperty('ao', 'null');
      await player.open(
        mk.Media(urls.streamUrl, httpHeaders: client.httpHeaderFields),
        play: false,
      );
      await native.setProperty('vid', '1');
      final Future<Duration> moving = player.stream.position
          .firstWhere((Duration time) => time.inMilliseconds >= 300)
          .timeout(const Duration(seconds: 12));
      await player.play();
      await moving;
      expect(received, isTrue);
      expect(await player.screenshot(format: null), isNotNull);
    },
    skip: mpv == null ? 'Requires the CI media fixture and libmpv' : null,
  );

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
      client.close();
      await Future<void>.delayed(Duration.zero);
      expect(core.progressCalls, hasLength(2));
    });
  });

  group('Etapa 1.2: seasons, thumbnails, watched & sentinel', () {
    test(
      'explicit sectionKey, Specials/unseasoned last, thumbnail priority',
      () {
        const MediaItem multi = MediaItem(
          id: 'bg',
          type: 'series',
          name: 'Beast Games',
          background: 'https://img.example/bg.jpg',
          poster: 'https://img.example/poster.jpg',
          videos: <StremioVideo>[
            StremioVideo(id: 'bg:null', title: 'Part 2 Bonus'),
            StremioVideo(id: 'bg:0:1', title: 'Special', season: 0, episode: 1),
            StremioVideo(
              id: 'bg:2:1',
              title: 'Season 10 Trap',
              season: 2,
              episode: 1,
            ),
            StremioVideo(
              id: 'bg:1:1',
              title: 'Pilot',
              season: 1,
              episode: 1,
              thumbnail: 'https://img.example/e1.jpg',
            ),
          ],
        );
        core.libraryEntries = <LibraryEntry>[
          LibraryEntry.fromJson(<String, dynamic>{
            'id': 'bg',
            'type': 'series',
            'name': 'Beast Games',
            'video': 'bg:2:1',
            'position': 1, // official next-episode sentinel
            'duration': 60000,
            'updated': 123456,
            'continue': true,
          }),
        ];
        final StremioVideoClient c = StremioVideoClient(
          stremio: core,
          item: multi,
          httpClient: _noNetwork(),
          initialWatchedVideoIds: const <String>{'bg:1:1'},
        );
        addTearDown(c.close);

        final List<RemoteVideoInfo> list = c.remoteVideos;
        expect(list.map((RemoteVideoInfo e) => e.id).toList(), <String>[
          'stremio:series:bg:1:1',
          'stremio:series:bg:2:1',
          'stremio:series:bg:0:1',
          'stremio:series:bg:null',
        ]);
        expect(list[0].sectionKey, 's1');
        expect(list[1].sectionKey, 's2');
        expect(list[2].sectionKey, 'extras');
        expect(list[3].sectionKey, 'extras');
        expect(list[0].coverUrl, 'https://img.example/e1.jpg');
        expect(list[1].coverUrl, 'https://img.example/bg.jpg');
        expect(list[0].completedAt, isNotNull);
        expect(list[1].completedAt, isNull);
        // 1 ms sentinel must normalize to 0 so playback starts cleanly at 00:00.
        expect(list[1].positionMs, 0);
        expect(list[1].positionUpdatedAtMs, 0);
      },
    );

    test('setRemoteVideoPlayed toggles watched badge', () async {
      final String id = idOf('tt1:1:1');
      await client.setRemoteVideoPlayed(id, played: true);
      expect(
        client.remoteVideos.firstWhere((e) => e.id == id).completedAt,
        isNotNull,
      );
      await client.setRemoteVideoPlayed(id, played: false);
      expect(
        client.remoteVideos.firstWhere((e) => e.id == id).completedAt,
        isNull,
      );
    });

    test(
      'single-video movie falls back to library entry with null videoId',
      () {
        const MediaItem movie = MediaItem(
          id: 'mv1',
          type: 'movie',
          name: 'Movie One',
        );
        core.libraryEntries = <LibraryEntry>[
          LibraryEntry.fromJson(<String, dynamic>{
            'id': 'mv1',
            'type': 'movie',
            'name': 'Movie One',
            'position': 25000,
            'duration': 100000,
            'updated': 55555,
            'watched': true,
          }),
        ];
        final StremioVideoClient c = StremioVideoClient(
          stremio: core,
          item: movie,
          httpClient: _noNetwork(),
        );
        addTearDown(c.close);
        final RemoteVideoInfo info = c.remoteVideos.single;
        expect(info.completedAt, 55555);
        expect(info.positionMs, 25000);
      },
    );

    test(
      'RemoteCoverFetcher namespaces cache, fetches HTTPS, rejects loopback',
      () async {
        final List<int> payload = <int>[137, 80, 78, 71];
        final MockClient mockHttp = MockClient(
          (http.Request req) async => http.Response.bytes(payload, 200),
        );
        final StremioVideoClient c = StremioVideoClient(
          stremio: core,
          item: series,
          httpClient: mockHttp,
        );
        addTearDown(c.close);
        expect(c.coverCacheNamespace, 'stremio');
        final List<int> fetched = await c.fetchRemoteCover(
          'https://img.example/thumb.png',
        );
        expect(fetched, payload);
        await expectLater(
          c.fetchRemoteCover('http://127.0.0.1/secret.png'),
          throwsA(isA<ArgumentError>()),
        );
      },
    );

    test(
      'autoPickEnabled remembers and matches bingeGroup on next episode',
      () async {
        final Map<String, String> prefs = <String, String>{};
        final StremioSourceMemory memory = StremioSourceMemory(
          read: (String key) async => prefs[key],
          write: (String key, String value) async => prefs[key] = value,
        );
        final StremioClassifiedStream preferred = classifyStremioStream(
          const StremioStream(
            name: 'Beta 4K',
            addonId: 'org.beta',
            addonName: 'Beta',
            url: 'https://cdn.example/ep1_beta.mkv',
            bingeGroup: 'group-beta-4k',
          ),
        );
        await memory.record(series.id, preferred, season: 1);

        core.streamList = const <StremioStream>[
          StremioStream(
            name: 'Alpha 1080p',
            addonId: 'org.alpha',
            addonName: 'Alpha',
            url: 'https://cdn.example/ep2_alpha.mkv',
            bingeGroup: 'group-alpha-1080p',
          ),
          StremioStream(
            name: 'Beta 4K',
            addonId: 'org.beta',
            addonName: 'Beta',
            url: 'https://cdn.example/ep2_beta.mkv',
            bingeGroup: 'group-beta-4k',
          ),
        ];
        final StremioVideoClient c = StremioVideoClient(
          stremio: core,
          item: series,
          httpClient: _noNetwork(),
          sourceMemory: memory,
          autoPickEnabled: true,
        );
        addTearDown(c.close);

        final RemoteVideoStreamUrls urls = await c.remoteVideoStreamUrls(
          idOf('tt1:1:2'),
        );
        expect(urls.streamUrl, 'https://cdn.example/ep2_beta.mkv');
      },
    );

    test(
      'returns stream immediately and forwards imdbId/season/episode/extra to watchSubtitles',
      () async {
        core.streamList = const <StremioStream>[
          StremioStream(
            name: 'Direct 1080p',
            url: 'https://cdn.example/ep1.mkv',
            filename: 'Show.S01E01.mkv',
            videoSize: 123456789,
            videoHash: 'abcdef1234567890',
            subtitles: <StremioSubtitle>[
              StremioSubtitle(
                id: 'inline-en',
                lang: 'eng',
                url: 'https://cdn.example/inline.srt',
                addonName: 'Inline',
              ),
            ],
          ),
        ];
        core.subtitleList = const <StremioSubtitle>[
          StremioSubtitle(
            id: 'addon-pt',
            lang: 'pob',
            url: 'https://subs.example/pt.srt',
            addonName: 'OpenSubtitles v3',
          ),
        ];
        final String id = idOf('tt1:1:1');
        final RemoteVideoStreamUrls urls = await client.remoteVideoStreamUrls(
          id,
        );
        expect(urls.streamUrl, 'https://cdn.example/ep1.mkv');
        expect(core.calls, <String>['streams']);
        expect(urls.embeddedSubtitleTracks, hasLength(1));

        final List<StremioProgressiveSubtitleSnapshot> snapshots = await client
            .watchProgressiveSubtitles(
              id,
              preferredLanguages: <String>['pt-br'],
            )
            .toList();
        expect(snapshots, isNotEmpty);
        expect(snapshots.last.done, isTrue);
        expect(snapshots.last.tracks, hasLength(2));
        expect(core.lastWatchSubtitlesArgs?['imdbId'], 'tt1');
        expect(core.lastWatchSubtitlesArgs?['season'], 1);
        expect(core.lastWatchSubtitlesArgs?['episode'], 1);
        expect(
          (core.lastWatchSubtitlesArgs?['extra'] as Map?)?['videoHash'],
          'abcdef1234567890',
        );
        expect(
          (core.lastWatchSubtitlesArgs?['extra'] as Map?)?['videoSize'],
          123456789,
        );
        expect(
          (core.lastWatchSubtitlesArgs?['extra'] as Map?)?['filename'],
          'Show.S01E01.mkv',
        );
      },
    );

    test('magnet failure preserves fileIndex', () async {
      core.streamList = const <StremioStream>[
        StremioStream(
          name: 'Pack',
          magnet: 'magnet:?xt=urn:btih:$_hash&so=4',
          fileIndex: 4,
        ),
      ];
      await expectLater(
        client.remoteVideoStreamUrls(idOf('tt1:1:1')),
        throwsA(
          isA<AnimeSourceTorrentVideoException>().having(
            (AnimeSourceTorrentVideoException e) => e.fileIndex,
            'fileIndex',
            4,
          ),
        ),
      );
    });
  });
}

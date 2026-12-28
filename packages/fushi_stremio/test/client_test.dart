import 'dart:io';
import 'package:fushi_stremio/fushi_stremio.dart';
import 'package:test/test.dart';

class _Vault implements StremioVault {
  int reads = 0;
  String? record;
  @override
  Future<String?> read() async {
    reads++;
    return record;
  }

  @override
  Future<void> write(String? value) async {
    record = value;
  }
}

void main() {
  test(
    'stream projection preserves headers, subtitles and torrent selection',
    () {
      final direct = StremioStream.fromJson({
        'addonId': 'org.example.stream',
        'addonName': 'Example Stream',
        'url': 'https://media.example/clip.mp4',
        'behaviorHints': {
          'bingeGroup': 'group-4k',
          'proxyHeaders': {
            'request': {'Referer': 'https://media.example/', 'Bad': 42},
            'response': {'Content-Type': 'video/mp4'},
          },
        },
        'subtitles': [
          {'id': 'a', 'lang': 'eng', 'url': 'https://media.example/a.vtt'},
        ],
      });
      expect(direct.addonId, 'org.example.stream');
      expect(direct.addonName, 'Example Stream');
      expect(direct.bingeGroup, 'group-4k');
      expect(direct.supported, isTrue);
      expect(direct.requiresProxy, isTrue);
      expect(direct.headers['Referer'], 'https://media.example/');
      expect(direct.headers.containsKey('Bad'), isFalse);
      expect(direct.subtitles.single.lang, 'eng');
      final torrent = StremioStream.fromJson({
        'infoHash': 'a' * 40,
        'fileIdx': 3,
        'announce': ['tracker:udp://tracker.example:80'],
      });
      expect(torrent.fileIndex, 3);
      expect(torrent.magnet, contains('xt=urn:btih:'));
      expect(torrent.magnet, contains('&tr='));
      expect(
        StremioStream.fromJson({'url': 'file:///example'}).supported,
        isFalse,
      );
      final external = StremioStream.fromJson({
        'externalUrl': 'https://example.org',
        'ytId': 'dQw4w9WgXcQ',
      });
      expect(external.supported, isFalse);
      expect(external.externalUrl, 'https://example.org');
      expect(external.youtubeId, 'dQw4w9WgXcQ');
    },
  );
  test('metadata preserves provider-specific ids and episode coordinates', () {
    final item = MediaItem.fromJson({
      'id': 'custom:show',
      'type': 'anime',
      'name': 'Example',
      'releaseInfo': '2024',
      'videos': [
        {
          'id': 'custom:episode',
          'season': 2,
          'episode': 7,
          'title': 'Chapter',
          'thumbnail': 'https://img.example/ep7.jpg',
          'released': '2025-02-01T00:00:00Z',
          'overview': 'Episode summary.',
          'runtime': '51m',
        },
      ],
    });
    expect(item.defaultVideoId, 'custom:episode');
    expect(item.releaseInfo, '2024');
    expect(item.videos.single.episode, 7);
    expect(item.videos.single.thumbnail, 'https://img.example/ep7.jpg');
    expect(item.videos.single.released, '2025-02-01T00:00:00Z');
    expect(item.videos.single.overview, 'Episode summary.');
    expect(item.videos.single.runtime, '51m');
  });
  test('stream result and provider status hold diagnostics safely', () {
    const status = StremioProviderStatus(
      id: 'org.test',
      name: 'Test',
      status: 'error',
      count: 0,
      error: 'network',
    );
    const result = StremioStreamResult(streams: [], providers: [status]);
    expect(result.providers.single.status, 'error');
    expect(result.providers.single.error, 'network');
  });
  test(
    'imdb_id, subtitle metadata, and torrent sources/fileIdx are preserved',
    () {
      final item = MediaItem.fromJson({
        'id': 'tmdb:1399',
        'imdb_id': 'tt0944947',
        'type': 'series',
        'name': 'Show',
        'videos': [
          {
            'id': 'tmdb:1399:1:2',
            'imdbId': 'tt0944947',
            'title': 'Ep 2',
            'season': 1,
            'episode': 2,
          },
        ],
      });
      expect(item.imdbId, 'tt0944947');
      expect(item.videos.single.imdbId, 'tt0944947');

      final itemCamel = MediaItem.fromJson({
        'id': 'kitsu:42',
        'imdbId': 'tt1234567',
        'type': 'anime',
        'name': 'Anime',
      });
      expect(itemCamel.imdbId, 'tt1234567');

      final sub = StremioSubtitle.fromJson({
        'id': 'sub-1',
        'lang': 'eng',
        'url': 'https://dl.example/sub.srt',
        'addonId': 'org.os.v3',
        'addonName': 'OpenSubtitles v3',
        'title': 'English SDH',
        'hearingImpaired': true,
        'forced': true,
      });
      expect(sub.addonId, 'org.os.v3');
      expect(sub.addonName, 'OpenSubtitles v3');
      expect(sub.title, 'English SDH');
      expect(sub.hearingImpaired, isTrue);
      expect(sub.forced, isTrue);

      final subAlt = StremioSubtitle.fromJson({
        'id': 'sub-2',
        'lang': 'pob',
        'url': 'https://dl.example/sub2.srt',
        'name': 'Brazilian Portuguese',
        'sdh': true,
      });
      expect(subAlt.title, 'Brazilian Portuguese');
      expect(subAlt.hearingImpaired, isTrue);
      expect(subAlt.forced, isFalse);

      const subResult = StremioSubtitleResult(
        subtitles: [],
        providers: [
          StremioProviderStatus(
            id: 'org.os.v3',
            name: 'OpenSubtitles v3',
            status: 'ok',
            count: 0,
          ),
        ],
        done: false,
      );
      expect(subResult.done, isFalse);
      expect(subResult.providers.single.name, 'OpenSubtitles v3');

      final torrent = StremioStream.fromJson({
        'infoHash': 'b' * 40,
        'fileIdx': 5,
        'announce': [
          'tracker:udp://t1.example:80/announce',
          'tracker:https://t2.example/announce',
        ],
        'sources': [
          'tracker:udp://t1.example:80/announce', // duplicate
          'tracker:http://t3.example/announce',
          'dht:${'c' * 40}', // ignored
          'ftp://bad.example/announce', // ignored
        ],
        'behaviorHints': {
          'filename': 'Movie.2025.1080p.mkv',
          'videoSize': 1234567890,
          'videoHash': 'deadbeef01234567',
        },
      });
      expect(torrent.fileIndex, 5);
      expect(torrent.videoSize, 1234567890);
      expect(torrent.videoHash, 'deadbeef01234567');
      final magnetUri = Uri.parse(torrent.magnet!);
      expect(magnetUri.queryParameters['xt'], 'urn:btih:${'b' * 40}');
      expect(magnetUri.queryParametersAll['tr'], [
        'udp://t1.example:80/announce',
        'https://t2.example/announce',
        'http://t3.example/announce',
      ]);
      expect(magnetUri.queryParameters['so'], '5');

      final noFileIdx = StremioStream.fromJson({
        'infoHash': 'd' * 40,
        'fileIdx': -1,
        'behaviorHints': {'videoSize': 0, 'videoHash': '   '},
      });
      expect(noFileIdx.fileIndex, isNull);
      expect(noFileIdx.videoSize, isNull);
      expect(noFileIdx.videoHash, isNull);
      expect(noFileIdx.magnet, isNot(contains('&so=')));
    },
  );
  test('catalog capability helpers match Harbor rules', () {
    final usableAddon = StremioAddon.fromJson({
      'id': 'org.usable',
      'key': 'org.usable#1234',
      'name': 'Usable',
      'version': '2.1.0',
      'description': 'Usable catalog',
      'usable': true,
      'configurable': true,
      'configureUrl': 'https://usable.example/configure',
      'disabled': false,
      'resources': ['catalog'],
      'index': 0,
      'revision': 1,
    });
    expect(usableAddon.key, 'org.usable#1234');
    expect(usableAddon.version, '2.1.0');
    expect(usableAddon.description, 'Usable catalog');
    expect(usableAddon.configurable, isTrue);
    expect(usableAddon.configureUrl, 'https://usable.example/configure');
    expect(usableAddon.disabled, isFalse);

    final disabledAddon = StremioAddon.fromJson({
      'id': 'org.disabled',
      'key': 'org.disabled#5678',
      'name': 'Disabled',
      'usable': true,
      'disabled': true,
      'resources': ['catalog'],
      'index': 2,
      'revision': 1,
    });
    final disabledCatalog = StremioCatalog.fromJson(disabledAddon, {
      'id': 'cat_id',
      'type': 'movie',
      'name': 'Hidden When Disabled',
      'extras': [],
    });
    expect(disabledCatalog.addonId, 'org.disabled');
    expect(disabledCatalog.addonKey, 'org.disabled#5678');
    expect(disabledCatalog.catalogKey, 'org.disabled#5678|movie|cat_id');
    expect(disabledCatalog.browsable, isFalse);
    final localAddon = StremioAddon.fromJson({
      'id': 'org.local',
      'name': 'Local',
      'usable': false,
      'resources': ['catalog'],
      'index': 1,
      'revision': 1,
    });
    final requiredExtraCatalog = StremioCatalog.fromJson(usableAddon, {
      'id': 'filtered',
      'type': 'movie',
      'name': 'Filtered',
      'extras': [
        {
          'name': 'Genre',
          'required': true,
          'options': ['Action', 'Drama'],
        },
        {
          'name': 'sort',
          'required': true,
          'options': ['popular'],
        },
        {'name': 'search', 'required': false, 'options': []},
      ],
    });
    expect(requiredExtraCatalog.genreExtraName, 'Genre');
    expect(requiredExtraCatalog.genres, ['Action', 'Drama']);
    expect(requiredExtraCatalog.searchable, isTrue);
    expect(requiredExtraCatalog.browsable, isTrue);
    expect(requiredExtraCatalog.defaultRequiredFilters, {
      'Genre': 'Action',
      'sort': 'popular',
    });

    final addonCatalog = StremioCatalog.fromJson(usableAddon, {
      'id': 'community',
      'type': 'addon_catalog',
      'name': 'Community Addons',
      'extras': [],
    });
    expect(addonCatalog.browsable, isFalse);

    final unusableCatalog = StremioCatalog.fromJson(localAddon, {
      'id': 'local_movies',
      'type': 'movie',
      'name': 'Local Movies',
      'extras': [],
    });
    expect(unusableCatalog.browsable, isFalse);
  });
  test('construction is lazy and a missing library fails closed', () async {
    final v = _Vault();
    final client = StremioClient(
      vault: v,
      libraryPath: '/missing/fushi_stremio.so',
    );
    expect(v.reads, 0);
    for (int attempt = 0; attempt < 2; attempt++) {
      await expectLater(
        client.initialize(),
        throwsA(
          isA<StremioException>().having((e) => e.code, 'code', 'native'),
        ),
      );
    }
    await client.dispose();
  });
  final library = Platform.environment['FUSHI_STREMIO_LIBRARY'];
  test(
    'real ABI, guest state, event delivery, invalid input and disposal',
    () async {
      final v = _Vault();
      final before = ProcessInfo.currentRss;
      final t = Stopwatch()..start();
      final client = StremioClient(
        vault: v,
        libraryPath: library,
        acceptLanguage: 'pt-BR,pt;q=0.9,en;q=0.8',
      );
      final events = <StremioEvent>[];
      final sub = client.events.listen(events.add);
      addTearDown(() async {
        await sub.cancel();
        await client.dispose();
      });
      await client.initialize();
      print(
        'Stremio perf guest init us=${t.elapsedMicroseconds} RSS delta bytes=${ProcessInfo.currentRss - before}',
      );
      expect(client.authenticated, isFalse);
      expect(client.addons, isNotEmpty);
      expect(client.addons.every((a) => a.resources.isNotEmpty), isTrue);
      expect(client.addons.any((a) => a.usable), isTrue);
      expect(client.catalogs, isNotEmpty);
      expect(client.catalogs.any((c) => c.browsable), isTrue);
      final initialKeys = client.addons.map((a) => a.key).toList();
      expect(initialKeys.length, greaterThanOrEqualTo(2));
      await client.setDisabledAddons({initialKeys.first});
      expect(client.addons.first.disabled, isTrue);
      await client.setDisabledAddons(const {});
      expect(client.addons.first.disabled, isFalse);
      final reversedOrder = List<int>.generate(
        initialKeys.length,
        (i) => initialKeys.length - 1 - i,
      );
      await client.reorderAddons(reversedOrder);
      expect(client.addons.first.key, initialKeys.last);
      expect(client.addons.last.key, initialKeys.first);
      await client.reorderAddons(reversedOrder);
      expect(client.addons.first.key, initialKeys.first);
      final emptySearch = await client.watchSearch('').toList();
      expect(emptySearch.single.done, isTrue);
      final guestStreams = await client
          .watchStreams('custom_test_type', 'id')
          .toList();
      expect(guestStreams.single.done, isTrue);
      expect(guestStreams.single.providers, isEmpty);
      await expectLater(
        client.install('file:///no'),
        throwsA(isA<StremioException>()),
      );
      const item = MediaItem(id: 'demo', type: 'movie', name: 'Example');
      final watch = Stopwatch()..start();
      await client.progress(item, item.id, 12000, 100000);
      print('Stremio perf guest checkpoint us=${watch.elapsedMicroseconds}');
      expect(client.continueWatching.single.positionMs, 12000);
      await client.favorite(item, true);
      expect(client.favorites.single.item.name, 'Example');
      await client.progress(item, item.id, 100000, 100000, flush: true);
      expect(client.continueWatching, isEmpty);
      expect(client.history.single.watched, isTrue);

      // Manual mark/unmark and watched bitfield queries over real FFI DLL.
      const seriesItem = MediaItem(
        id: 'demo_series',
        type: 'series',
        name: 'Series Demo',
        videos: [
          StremioVideo(
            id: 'demo_series:1:1',
            title: 'Ep 1',
            season: 1,
            episode: 1,
            released: '2025-01-01T00:00:00Z',
          ),
          StremioVideo(
            id: 'demo_series:1:2',
            title: 'Ep 2',
            season: 1,
            episode: 2,
            released: '2025-01-08T00:00:00Z',
          ),
        ],
      );
      await client.progress(seriesItem, 'demo_series:1:1', 91000, 100000);
      final watched = await client.watchedVideoIds(seriesItem);
      expect(watched, {'demo_series:1:1'});
      final seriesEntry = client.library.firstWhere(
        (e) => e.item.id == 'demo_series',
      );
      expect(seriesEntry.videoId, 'demo_series:1:2');
      expect(seriesEntry.positionMs, 1);
      expect(seriesEntry.continueWatching, isTrue);
      expect(seriesEntry.watchedRaw, isNotNull);
      final unmarked = await client.markWatched(
        seriesItem,
        videoId: 'demo_series:1:1',
        watched: false,
      );
      expect(unmarked, isEmpty);
      final remark = await client.markWatched(
        seriesItem,
        videoId: 'demo_series:1:2',
        watched: true,
      );
      expect(remark, {'demo_series:1:2'});
      final batchMarked = await client.markWatchedBatch(
        seriesItem,
        videoIds: const ['demo_series:1:1', 'demo_series:1:2'],
        watched: true,
      );
      expect(batchMarked, {'demo_series:1:1', 'demo_series:1:2'});
      final batchUnmarked = await client.markWatchedBatch(
        seriesItem,
        videoIds: const ['demo_series:1:1', 'demo_series:1:2'],
        watched: false,
      );
      expect(batchUnmarked, isEmpty);
      expect(v.record, isNull);
      final lookup = client.search('cancel-before-dispatch');
      client.cancel();
      await expectLater(
        lookup,
        throwsA(
          isA<StremioException>().having((e) => e.code, 'code', 'cancelled'),
        ),
      );

      // Cancelling one progressive stream must not cancel another queued read
      // (only the cancelled stream owner triggers the bridge cancel signal).
      final browsableCatalog = client.catalogs.firstWhere((c) => c.browsable);
      final shelfSub = client
          .watchShelves([(catalog: browsableCatalog, genre: null)])
          .listen((_) {}, onError: (_) {});
      final queuedStreamsFuture = client
          .watchStreams('custom_test_type', 'id')
          .toList();
      final queuedWatchedFuture = client.watchedVideoIds(seriesItem);
      await shelfSub.cancel();
      final queuedStreams = await queuedStreamsFuture;
      expect(queuedStreams.single.done, isTrue);
      expect(await queuedWatchedFuture, isEmpty);

      await client.logout();
      expect(client.library, isEmpty);
      await client.dispose();
      expect(
        events.where((e) => e.operation == 'install').last.error,
        'manifest',
      );
      await expectLater(client.sync(), throwsA(isA<StremioException>()));
    },
    skip: library == null
        ? 'Native integration job supplies the release library'
        : false,
  );
}

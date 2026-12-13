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
        'url': 'https://media.example/clip.mp4',
        'behaviorHints': {
          'proxyHeaders': {
            'request': {'Referer': 'https://media.example/'},
          },
        },
        'subtitles': [
          {'id': 'a', 'lang': 'eng', 'url': 'https://media.example/a.vtt'},
        ],
      });
      expect(direct.supported, isTrue);
      expect(direct.headers['Referer'], 'https://media.example/');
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
      expect(
        StremioStream.fromJson({
          'externalUrl': 'https://example.org',
        }).supported,
        isFalse,
      );
    },
  );
  test('metadata preserves provider-specific ids and episode coordinates', () {
    final item = MediaItem.fromJson({
      'id': 'custom:show',
      'type': 'anime',
      'name': 'Example',
      'videos': [
        {'id': 'custom:episode', 'season': 2, 'episode': 7, 'title': 'Chapter'},
      ],
    });
    expect(item.defaultVideoId, 'custom:episode');
    expect(item.videos.single.episode, 7);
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
      final client = StremioClient(vault: v, libraryPath: library);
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
      expect(client.catalogs, isNotEmpty);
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
      expect(v.record, isNull);
      final lookup = client.search('cancel-before-dispatch');
      client.cancel();
      await expectLater(
        lookup,
        throwsA(
          isA<StremioException>().having((e) => e.code, 'code', 'cancelled'),
        ),
      );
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

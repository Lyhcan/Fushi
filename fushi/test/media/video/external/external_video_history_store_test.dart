import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/external/external_video_history_store.dart';
import 'package:fushi/src/media/video/external/external_video_request.dart';
import 'package:fushi/src/media/video/external/youtube_video_ref.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempDir;
  late File historyFile;
  late List<String> clearedIds;
  late int clockMs;

  ExternalVideoRequest makeYoutube(
    String videoId, {
    String? title,
    int? initialPositionMs,
    Map<String, String> headers = const <String, String>{},
  }) {
    final YouTubeVideoRef ref = YouTubeVideoRef(videoId: videoId);
    return ExternalVideoRequest(
      id: 'yt:$videoId',
      kind: ExternalVideoKind.youtube,
      origin: ExternalVideoOrigin.flowTube,
      canonicalUrl: ref.canonicalUrl,
      playbackUrl: ref.canonicalUrl,
      youtubeRef: ref,
      title: title ?? 'Title $videoId',
      thumbnailUrl: ref.thumbnailUrl,
      initialPositionMs: initialPositionMs,
      httpHeaders: headers,
      originApp: 'app.flowtube',
    );
  }

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('ext_video_history_test_');
    historyFile = File(
      p.join(tempDir.path, ExternalVideoHistoryStore.fileName),
    );
    clearedIds = <String>[];
    clockMs = 100000;
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('persists entries atomically and strips sensitive headers', () async {
    final ExternalVideoHistoryStore store = ExternalVideoHistoryStore(
      file: historyFile,
      now: () => DateTime.fromMillisecondsSinceEpoch(clockMs),
      onClearRemotePositionPrefs: (String id) async => clearedIds.add(id),
    );
    await store.recordOpen(
      makeYoutube(
        'aaaaaaaaaaa',
        headers: const <String, String>{
          'Referer': 'https://example.com/',
          'Cookie': 'session=secret',
          'Authorization': 'Bearer token',
        },
      ),
    );
    await store.updateProgress(
      id: 'yt:aaaaaaaaaaa',
      positionMs: 2400,
      durationMs: 60000,
    );

    expect(historyFile.existsSync(), isTrue);
    expect(File('${historyFile.path}.tmp').existsSync(), isFalse);

    final ExternalVideoHistoryStore reloaded = ExternalVideoHistoryStore(
      file: historyFile,
      now: () => DateTime.fromMillisecondsSinceEpoch(clockMs),
    );
    await reloaded.ensureLoaded();
    expect(reloaded.entries, hasLength(1));
    final entry = reloaded.entries.single;
    expect(entry.lastPositionMs, 2400);
    expect(entry.durationMs, 60000);
    expect(entry.httpHeaders['Referer'], 'https://example.com/');
    expect(entry.httpHeaders.containsKey('Cookie'), isFalse);
    expect(entry.httpHeaders.containsKey('Authorization'), isFalse);
  });

  test('deduplicates by canonical id and trims to maxEntries', () async {
    final ExternalVideoHistoryStore store = ExternalVideoHistoryStore(
      file: historyFile,
      maxEntries: 2,
      now: () => DateTime.fromMillisecondsSinceEpoch(clockMs += 1000),
    );
    await store.recordOpen(makeYoutube('11111111111'));
    await store.recordOpen(makeYoutube('22222222222'));
    await store.recordOpen(makeYoutube('11111111111', title: 'Updated 1'));
    await store.recordOpen(makeYoutube('33333333333'));

    expect(store.entries.map((e) => e.id).toList(), <String>[
      'yt:33333333333',
      'yt:11111111111',
    ]);
    expect(store.getById('yt:11111111111')?.title, 'Updated 1');
  });

  test('remove and clear invoke pref cleanup callbacks', () async {
    final ExternalVideoHistoryStore store = ExternalVideoHistoryStore(
      file: historyFile,
      now: () => DateTime.fromMillisecondsSinceEpoch(clockMs),
      onClearRemotePositionPrefs: (String id) async => clearedIds.add(id),
    );
    await store.recordOpen(makeYoutube('aaaaaaaaaaa'));
    await store.recordOpen(makeYoutube('bbbbbbbbbbb'));

    await store.remove('yt:aaaaaaaaaaa');
    expect(store.entries, hasLength(1));
    expect(clearedIds, <String>['yt:aaaaaaaaaaa']);

    await store.clear();
    expect(store.entries, isEmpty);
    expect(clearedIds, <String>['yt:aaaaaaaaaaa', 'yt:bbbbbbbbbbb']);
  });

  test('falls back safely on corrupt JSON or wrong schema version', () async {
    await historyFile.writeAsString('{broken json');
    final ExternalVideoHistoryStore corrupt = ExternalVideoHistoryStore(
      file: historyFile,
    );
    await corrupt.ensureLoaded();
    expect(corrupt.entries, isEmpty);

    await historyFile.writeAsString('{"version":999,"entries":[]}');
    final ExternalVideoHistoryStore wrongVer = ExternalVideoHistoryStore(
      file: historyFile,
    );
    await wrongVer.ensureLoaded();
    expect(wrongVer.entries, isEmpty);
  });

  test('setMaxEntries and recordOpen prune excess and clear prefs', () async {
    final ExternalVideoHistoryStore store = ExternalVideoHistoryStore(
      file: historyFile,
      maxEntries: 5,
      now: () => DateTime.fromMillisecondsSinceEpoch(clockMs += 1000),
      onClearRemotePositionPrefs: (String id) async => clearedIds.add(id),
    );
    await store.recordOpen(makeYoutube('11111111111'));
    await store.recordOpen(makeYoutube('22222222222'));
    await store.recordOpen(makeYoutube('33333333333'));
    await store.recordOpen(makeYoutube('44444444444'));
    expect(store.entries, hasLength(4));

    await store.setMaxEntries(2);
    expect(store.entries.map((e) => e.id).toList(), <String>[
      'yt:44444444444',
      'yt:33333333333',
    ]);
    expect(
      clearedIds,
      containsAll(<String>['yt:11111111111', 'yt:22222222222']),
    );

    clearedIds.clear();
    await store.recordOpen(makeYoutube('55555555555'));
    expect(store.entries.map((e) => e.id).toList(), <String>[
      'yt:55555555555',
      'yt:44444444444',
    ]);
    expect(clearedIds, <String>['yt:33333333333']);
  });

  test('recordOpen with enabled=false does not persist new entries', () async {
    final ExternalVideoHistoryStore store = ExternalVideoHistoryStore(
      file: historyFile,
      now: () => DateTime.fromMillisecondsSinceEpoch(clockMs),
    );
    await store.recordOpen(makeYoutube('99999999999'), enabled: false);
    expect(store.entries, isEmpty);
    expect(historyFile.existsSync(), isFalse);
  });
}

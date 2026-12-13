import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/main.dart' as app;
import 'package:fushi/src/diagnostics/ui_activity_probe.dart';
import 'package:fushi/src/media/audiobook/audiobook_controller.dart';
import 'package:fushi/src/media/collections/collection_episode_slot.dart'
    show loadCollectionEpisodeSlots;
import 'package:fushi/src/media/manga/library/manga_series_page.dart';
import 'package:fushi/src/media/media_item.dart';
import 'package:fushi/src/media/sources/manga_fushi_source.dart';
import 'package:fushi/src/media/sources/reader_fushi_source.dart';
import 'package:fushi/src/media/video/media_server/media_server_browser.dart'
    show MediaServerItem, MediaServerPage;
import 'package:fushi/src/media/video/video_danmaku_overlay.dart';
import 'package:fushi/src/media/video/video_import_dialog.dart'
    show singleVideoBookUid;
import 'package:fushi/src/media/video/video_library_section.dart';
import 'package:fushi/src/media/video/video_subtitle_overlay.dart';
import 'package:fushi/src/models/app_model.dart';
import 'package:fushi/src/pages/implementations/home_page.dart';
import 'package:fushi/src/pages/implementations/home_video_page.dart'
    show openLocalVideoBook;
import 'package:fushi/src/pages/implementations/media_collection_detail_page.dart';
import 'package:fushi/src/pages/implementations/media_server/media_server_aggregate_search_view.dart';
import 'package:fushi/src/pages/implementations/media_server/media_server_session.dart';
import 'package:fushi/src/pages/implementations/music/music_lyrics_page.dart';
import 'package:fushi/src/pages/implementations/video_fushi_page.dart';
import 'package:fushi/src/reader/reader_audio_position.dart';
import 'package:fushi/src/reader/reader_chapter_perf_trace.dart';
import 'package:fushi/src/startup/test_environment.dart';
import 'package:fushi/src/startup/test_root_shared_preferences.dart';
import 'package:fushi/src/storage/app_paths.dart';
import 'package:fushi/src/sync/jellyfin_video_client.dart';
import 'package:fushi/src/utils/adaptive/adaptive_platform.dart';
import 'package:fushi/src/utils/adaptive/adaptive_widgets.dart';
import 'package:fushi/src/utils/components/settings_shared.dart';
import 'package:fushi/src/utils/misc/lookup_dismiss_barrier.dart';
import 'package:fushi/src/utils/misc/webview_asset_url.dart';
import 'package:fushi_audio/fushi_audio.dart';
import 'package:fushi_core/fushi_core.dart';
import 'package:fushi_dictionary/fushi_dictionary.dart'
    show DictionarySearchResult;
import 'package:fushi_engine/epub/epub_book.dart';
import 'package:fushi_engine/epub/epub_importer.dart';
import 'package:fushi_engine/media/video/video_book_repository.dart';
import 'package:html/dom.dart' as dom;
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart' show Video;
import 'package:path/path.dart' as p;
import 'package:vm_service/vm_service.dart' as vm;
import 'package:vm_service/vm_service_io.dart' show vmServiceConnectUri;

import 'helpers/focus_driver.dart';
import 'support/existing_install_prefs.dart';

void _logJson(String scenario, Map<String, Object?> data) {
  final String encoded = jsonEncode(data);
  final String? root = fushiTestRootPath();
  if (root != null && root.isNotEmpty) {
    File('$root/result_$scenario.json').writeAsStringSync(encoded, flush: true);
  }
  debugPrint('[bench-json] $encoded');
}

void _logProof(String msg) {
  debugPrint('[bench-proof] $msg');
}

void _logMarker(String msg) {
  debugPrint('[bench-marker] $msg');
}

Future<void> _wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

Map<String, dynamic> _statsMs(List<double> values) {
  if (values.isEmpty) {
    return <String, dynamic>{
      'n': 0,
      'fastest': 0.0,
      'p50': 0.0,
      'p95': 0.0,
      'p99': 0.0,
      'max': 0.0,
      'mean': 0.0,
    };
  }
  final List<double> sorted = List<double>.of(values)..sort();
  final int n = sorted.length;
  double pct(double q) {
    final int idx = ((n - 1) * q).round().clamp(0, n - 1);
    return double.parse(sorted[idx].toStringAsFixed(2));
  }

  final double sum = sorted.fold(0.0, (double a, double b) => a + b);
  return <String, dynamic>{
    'n': n,
    'fastest': double.parse(sorted.first.toStringAsFixed(2)),
    'p50': pct(0.50),
    'p95': pct(0.95),
    'p99': pct(0.99),
    'max': double.parse(sorted.last.toStringAsFixed(2)),
    'mean': double.parse((sum / n).toStringAsFixed(2)),
  };
}

Map<String, dynamic> _frameTimingSummary(List<FrameTiming> timings) {
  final List<double> buildMs = <double>[];
  final List<double> rasterMs = <double>[];
  final List<double> totalMs = <double>[];
  int over120 = 0;
  int over60 = 0;
  for (final FrameTiming t in timings) {
    final double b = t.buildDuration.inMicroseconds / 1000.0;
    final double r = t.rasterDuration.inMicroseconds / 1000.0;
    final double tot = t.totalSpan.inMicroseconds / 1000.0;
    buildMs.add(b);
    rasterMs.add(r);
    totalMs.add(tot);
    if (tot > 8.333) over120++;
    if (tot > 16.667) over60++;
  }
  final int n = timings.length;
  return <String, dynamic>{
    'frames': n,
    'build': _statsMs(buildMs),
    'raster': _statsMs(rasterMs),
    'total': _statsMs(totalMs),
    'jank_120hz_pct': n == 0
        ? 0.0
        : double.parse((over120 * 100.0 / n).toStringAsFixed(2)),
    'jank_60hz_pct': n == 0
        ? 0.0
        : double.parse((over60 * 100.0 / n).toStringAsFixed(2)),
  };
}

Future<Map<String, dynamic>> _bootIsolatedApp(
  IntegrationTestWidgetsFlutterBinding binding,
  WidgetTester tester, {
  bool needAppBoot = true,
}) async {
  final String? root = fushiTestRootPath();
  expect(
    root,
    isNotNull,
    reason: 'FUSHI_TEST_ROOT must be set so user backup is 100% isolated',
  );
  // Reinforcement #1: force SharedPreferences into <FUSHI_TEST_ROOT>/app-support
  // BEFORE any AppPaths.resolve() or app.main() call on Android too.
  isolateSharedPreferencesUnderTestRoot(isDesktop: true);

  final File scenarioFile = File('$root/scenario.json');
  expect(
    scenarioFile.existsSync(),
    isTrue,
    reason: 'Missing scenario config at ${scenarioFile.path}',
  );
  final Map<String, dynamic> cfg =
      jsonDecode(scenarioFile.readAsStringSync()) as Map<String, dynamic>;

  if (!needAppBoot) {
    return cfg;
  }

  final AppPaths paths = await AppPaths.resolve();
  final FushiDatabase db = FushiDatabase(paths.supportRoot.path);
  try {
    await db.setPrefs(existingInstallSeedPrefs());
  } finally {
    await db.close();
  }

  app.main();
  for (int i = 0; i < 180; i++) {
    await tester.pump(const Duration(milliseconds: 250));
    if (find.byType(HomePage).evaluate().isNotEmpty) break;
  }
  expect(
    find.byType(HomePage).evaluate().isNotEmpty,
    isTrue,
    reason: 'HomePage must mount inside isolated sandbox',
  );
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  await _wait(1500);
  return cfg;
}

Future<AppModel> _readyAppModel(WidgetTester tester) async {
  final ProviderContainer container = ProviderScope.containerOf(
    tester.element(find.byType(MaterialApp).first),
  );
  final AppModel appModel = container.read(appProvider);
  for (int i = 0; i < 120 && !appModel.isInitialised; i++) {
    await _wait(250);
    await tester.pump();
  }
  expect(appModel.isInitialised, isTrue);
  return appModel;
}

Future<void> _touchTapAt(WidgetTester tester, Offset pos) async {
  final TestPointer pointer = TestPointer(1, PointerDeviceKind.touch);
  await tester.sendEventToBinding(pointer.down(pos));
  await _wait(35);
  await tester.sendEventToBinding(pointer.up());
  await _wait(16);
}

void main() {
  final IntegrationTestWidgetsFlutterBinding binding =
      IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Fushi Android Perf Suite Driver', (WidgetTester tester) async {
    final String? root = fushiTestRootPath();
    expect(root, isNotNull);
    final File scenarioFile = File('$root/scenario.json');
    final Map<String, dynamic> preCfg =
        jsonDecode(scenarioFile.readAsStringSync()) as Map<String, dynamic>;
    final String scenario = preCfg['scenario'] as String;
    final String fixturesDir = preCfg['fixtures_dir'] as String;
    final String mockUrl = preCfg['mock_jellyfin_url'] as String;

    await _bootIsolatedApp(binding, tester);
    final AppModel appModel = await _readyAppModel(tester);

    switch (scenario) {
      case 'epub':
        await _runEpubScenario(tester, appModel, fixturesDir);
      case 'epub_audiobook':
        await _runEpubAudiobookScenario(binding, tester, appModel, fixturesDir);
      case 'dict':
        await _runDictScenario(binding, tester, appModel, fixturesDir);
      case 'danmaku':
        await _runDanmakuScenario(tester, appModel, fixturesDir);
      case 'jellyfin':
        await _runJellyfinScenario(tester, mockUrl);
      case 'library':
        await _runLibraryScenario(tester, appModel, fixturesDir);
      case 'memory':
        await _runMemoryScenario(tester, appModel, fixturesDir);
      case 'tabs':
        await _runTabsScenario(tester, appModel);
      default:
        fail('Unknown scenario: $scenario');
    }
  });
}

// ============================================================================
// SCENARIO 1: EPUB CONTINUOUS SCROLL + CROSS-CHAPTER
// ============================================================================
Future<void> _runEpubScenario(
  WidgetTester tester,
  AppModel appModel,
  String fixturesDir,
) async {
  await appModel.database.setPref('src:reader_fushi:view_mode', 'continuous');
  await appModel.database.setPref(
    'src:reader_fushi:writing_mode',
    'horizontal-tb',
  );
  await ReaderFushiSource.readerSettings?.refreshFromDb();

  final ReaderFushiSource source = ReaderFushiSource.instance;
  List<MediaItem> books = await source.getBooksFromDb(appModel: appModel);
  MediaItem? book = books.cast<MediaItem?>().firstWhere(
    (MediaItem? b) => b!.title.toLowerCase().contains('dungeon crawler carl'),
    orElse: () => null,
  );
  if (book == null) {
    final File epubFile = File('$fixturesDir/dungeon_crawler_carl.epub');
    expect(epubFile.existsSync(), isTrue);
    final String bookKey = await EpubImporter.import(
      db: appModel.database,
      bytes: epubFile.readAsBytesSync(),
      fileName: 'Matt Dinniman - Dungeon Crawler Carl.epub',
    );
    books = await source.getBooksFromDb(appModel: appModel);
    book = books.firstWhere(
      (MediaItem b) =>
          b.mediaIdentifier.contains(bookKey) || b.title == bookKey,
    );
  }
  _logProof('EPUB opened: "${book.title}" (id=${book.mediaIdentifier})');

  final NavigatorState nav = tester.state<NavigatorState>(
    find.byType(Navigator).first,
  );
  unawaited(
    nav.push<void>(
      MaterialPageRoute<void>(
        builder: (_) => source.buildLaunchPage(item: book!),
      ),
    ),
  );
  await _wait(2000);
  const Key webViewKey = ValueKey<String>('fushi_webview');
  for (int i = 0; i < 80 && find.byKey(webViewKey).evaluate().isEmpty; i++) {
    await _wait(250);
    await tester.pump();
  }
  expect(find.byKey(webViewKey), findsOneWidget);
  const Key contentReadyKey = ValueKey<String>('fushi_content_ready');
  for (
    int i = 0;
    i < 120 && find.byKey(contentReadyKey).evaluate().isEmpty;
    i++
  ) {
    await _wait(250);
    await tester.pump();
  }
  expect(find.byKey(contentReadyKey), findsOneWidget);
  await _wait(2500);

  // 12 measured flings in continuous scroll mode
  final Finder webFinder = find.byKey(webViewKey);
  final List<FrameTiming> flutterTimings = <FrameTiming>[];
  void collect(List<FrameTiming> batch) => flutterTimings.addAll(batch);

  // 2 warmup flings (discarded)
  for (int w = 0; w < 2; w++) {
    await tester.fling(webFinder, const Offset(0, -520), 2200);
    await _wait(900);
  }

  _logMarker('phase=scroll_start tag=epub_scroll');
  SchedulerBinding.instance.addTimingsCallback(collect);
  for (int i = 0; i < 12; i++) {
    final double dy = i.isEven ? -560.0 : 480.0;
    await tester.fling(webFinder, Offset(0, dy), 2600);
    await _wait(750);
  }
  await _wait(1200);
  SchedulerBinding.instance.removeTimingsCallback(collect);
  _logMarker('phase=scroll_end tag=epub_scroll');

  // Cross-chapter timing (real boundary flings via ReaderChapterPerfTrace)
  ReaderChapterPerfTrace.reset();
  ReaderChapterPerfTrace.enabled = true;
  for (int i = 0; i < 65 && ReaderChapterPerfTrace.completed.length < 10; i++) {
    final int before = ReaderChapterPerfTrace.completed.length;
    await tester.fling(webFinder, const Offset(0, -1400), 5500);
    for (int p = 0; p < 16; p++) {
      await _wait(120);
      await tester.pump();
      if (ReaderChapterPerfTrace.completed.length > before) {
        await _wait(700);
        break;
      }
    }
  }
  ReaderChapterPerfTrace.enabled = false;
  final List<Map<String, int>> allRuns = ReaderChapterPerfTrace.completed;
  final List<Map<String, int>> measuredRuns = allRuns.length > 2
      ? allRuns.sublist(2)
      : allRuns;
  final Map<String, dynamic> stages = <String, dynamic>{};
  final Set<String> keys = <String>{for (final r in measuredRuns) ...r.keys};
  for (final String k in keys) {
    final List<double> vals = measuredRuns
        .map((Map<String, int> r) => r[k])
        .whereType<int>()
        .map((int v) => v.toDouble())
        .toList();
    if (vals.isNotEmpty) {
      final Map<String, dynamic> st = _statsMs(vals);
      stages[k] = <String, dynamic>{
        'p50_ms': st['p50'],
        'p95_ms': st['p95'],
        'fastest_ms': st['fastest'],
        'n': st['n'],
      };
    }
  }
  _logProof(
    'EPUB flutterFrames=${flutterTimings.length} cross-chapter measured turns=${measuredRuns.length}',
  );

  _logJson('epub', <String, Object?>{
    'flutter_scroll': _frameTimingSummary(flutterTimings),
    'cross_chapter': <String, Object?>{
      'turns': measuredRuns.length,
      'stages': stages,
    },
  });

  nav.pop();
  await _wait(1500);
}

// ============================================================================
// SCENARIO 1B: EPUB CONTINUOUS SCROLL WITH SYNCED AUDIOBOOK PLAYING (120 HZ)
// ============================================================================
File _writeBenchWav120s(String path) {
  const int sampleRate = 8000;
  const int durationSec = 120;
  const int numSamples = sampleRate * durationSec;
  const int headerSize = 44;
  final ByteData bd = ByteData(headerSize + numSamples);
  // RIFF header
  bd.setUint8(0, 0x52); // R
  bd.setUint8(1, 0x49); // I
  bd.setUint8(2, 0x46); // F
  bd.setUint8(3, 0x46); // F
  bd.setUint32(4, 36 + numSamples, Endian.little);
  bd.setUint8(8, 0x57); // W
  bd.setUint8(9, 0x41); // A
  bd.setUint8(10, 0x56); // V
  bd.setUint8(11, 0x45); // E
  // fmt chunk
  bd.setUint8(12, 0x66); // f
  bd.setUint8(13, 0x6D); // m
  bd.setUint8(14, 0x74); // t
  bd.setUint8(15, 0x20); // ' '
  bd.setUint32(16, 16, Endian.little); // PCM
  bd.setUint16(20, 1, Endian.little); // AudioFormat = 1
  bd.setUint16(22, 1, Endian.little); // Mono
  bd.setUint32(24, sampleRate, Endian.little);
  bd.setUint32(28, sampleRate, Endian.little); // ByteRate
  bd.setUint16(32, 1, Endian.little); // BlockAlign
  bd.setUint16(34, 8, Endian.little); // BitsPerSample
  // data chunk
  bd.setUint8(36, 0x64); // d
  bd.setUint8(37, 0x61); // a
  bd.setUint8(38, 0x74); // t
  bd.setUint8(39, 0x61); // a
  bd.setUint32(40, numSamples, Endian.little);
  for (int i = 0; i < numSamples; i++) {
    // Low-amplitude quiet alternating 8-bit PCM centered at 128
    bd.setUint8(headerSize + i, (i & 1) == 0 ? 129 : 127);
  }
  final File f = File(path);
  f.writeAsBytesSync(bd.buffer.asUint8List(), flush: true);
  return f;
}

Future<void> _runEpubAudiobookScenario(
  IntegrationTestWidgetsFlutterBinding binding,
  WidgetTester tester,
  AppModel appModel,
  String fixturesDir,
) async {
  await appModel.database.setPref('src:reader_fushi:view_mode', 'continuous');
  await appModel.database.setPref(
    'src:reader_fushi:writing_mode',
    'horizontal-tb',
  );
  await appModel.database.setPref('reader_toolbar_style', 'floating');
  await ReaderFushiSource.readerSettings?.refreshFromDb();

  final ReaderFushiSource source = ReaderFushiSource.instance;
  List<MediaItem> books = await source.getBooksFromDb(appModel: appModel);
  MediaItem? book = books.cast<MediaItem?>().firstWhere(
    (MediaItem? b) => b!.title.toLowerCase().contains('dungeon crawler carl'),
    orElse: () => null,
  );
  if (book == null) {
    final File epubFile = File('$fixturesDir/dungeon_crawler_carl.epub');
    expect(epubFile.existsSync(), isTrue);
    final String importedKey = await EpubImporter.import(
      db: appModel.database,
      bytes: epubFile.readAsBytesSync(),
      fileName: 'Matt Dinniman - Dungeon Crawler Carl.epub',
    );
    books = await source.getBooksFromDb(appModel: appModel);
    book = books.firstWhere(
      (MediaItem b) =>
          b.mediaIdentifier.contains(importedKey) || b.title == importedKey,
    );
  }
  final String bookKey =
      ReaderFushiSource.parseBookKey(book.mediaIdentifier) ?? book.uniqueKey;
  final EpubBookRow? bookRow = await appModel.database.getEpubBook(bookKey);
  expect(bookRow, isNotNull, reason: 'EpubBookRow must exist for $bookKey');

  final List<dynamic> rawChapters =
      jsonDecode(bookRow!.chaptersJson) as List<dynamic>;
  int targetChapter = 0;
  String targetHref = '';
  String targetHtml = '';
  ReaderAudioPositionIndex? targetIndex;
  for (int i = 0; i < rawChapters.length; i++) {
    final Map<String, dynamic> ch = rawChapters[i] as Map<String, dynamic>;
    final String href = ch['href'] as String;
    final File f = File(p.join(bookRow.extractDir, href));
    if (!f.existsSync()) continue;
    final String html = f.readAsStringSync();
    final ReaderAudioPositionIndex idx =
        ReaderAudioPositionIndex.fromChapterHtml(html);
    if (idx.matchableText.length >= 6000) {
      targetChapter = i;
      targetHref = href;
      targetHtml = html;
      targetIndex = idx;
      break;
    }
  }
  expect(targetIndex, isNotNull, reason: 'Need a text-rich EPUB chapter');

  // Extract ~80 real sentences from the target chapter for real DOM highlights
  final dom.Document doc = EpubBook.parseChapterHtml(targetHtml);
  final List<AudioCue> cues = <AudioCue>[];
  int searchFrom = 0;
  const int cueDurationMs = 800;
  final List<dom.Element> blocks = doc.querySelectorAll(
    'p, div, li, blockquote',
  );
  for (final dom.Element el in blocks) {
    if (cues.length >= 120) break;
    final String blockText = el.text.trim();
    if (blockText.length < 20) continue;
    final List<String> sentences = blockText.split(RegExp(r'(?<=[.!?])\s+'));
    for (final String rawSentence in sentences) {
      if (cues.length >= 120) break;
      final String s = rawSentence.trim();
      if (s.length < 18) continue;
      final String norm = AudioTextNormalizer.normalize(s);
      if (norm.length < 12) continue;
      final int at = targetIndex!.matchableText.indexOf(norm, searchFrom);
      if (at < 0) continue;
      searchFrom = at + norm.length;
      final int idx = cues.length;
      cues.add(
        AudioCue()
          ..bookKey = bookKey
          ..chapterHref = targetHref
          ..sentenceIndex = idx
          ..textFragmentId = SubtitleRematchCodec.encodeHit(
            sectionIndex: targetChapter,
            normCharStart: at,
            normCharEnd: at + norm.length,
          )
          ..text = s
          ..startMs = idx * cueDurationMs
          ..endMs = (idx + 1) * cueDurationMs
          ..audioFileIndex = 0,
      );
    }
  }
  expect(
    cues.length,
    greaterThanOrEqualTo(30),
    reason: 'Must extract >= 30 real sentence cues from chapter $targetChapter',
  );
  final int matchedCues = cues.length;
  final int nextSec = (targetChapter + 1) < rawChapters.length
      ? targetChapter + 1
      : targetChapter;
  final String nextHref =
      (rawChapters[nextSec] as Map<String, dynamic>)['href'] as String;
  // Pad up to 2,500 cues to mirror a full-length book in _allBookCues/_chapterCues
  while (cues.length < 2500) {
    final int idx = cues.length;
    cues.add(
      AudioCue()
        ..bookKey = bookKey
        ..chapterHref = nextHref
        ..sentenceIndex = idx
        ..textFragmentId = SubtitleRematchCodec.encodeHit(
          sectionIndex: nextSec,
          normCharStart: (idx - matchedCues) * 20,
          normCharEnd: (idx - matchedCues) * 20 + 15,
        )
        ..text = 'Benchmark sentence #$idx in chapter $nextSec.'
        ..startMs = idx * cueDurationMs
        ..endMs = (idx + 1) * cueDurationMs
        ..audioFileIndex = 0,
    );
  }

  final File wavFile = _writeBenchWav120s(
    '$fixturesDir/bench_audiobook_120s.wav',
  );
  final AudiobookRepository abRepo = AudiobookRepository(appModel.database);
  await abRepo.replaceAudio(
    bookKey: bookKey,
    audioPaths: <String>[wavFile.path],
  );
  await abRepo.saveCues(bookKey: bookKey, cues: cues);
  await abRepo.updateFollowAudio(bookKey: bookKey, value: true);
  await abRepo.updatePositionMs(bookKey: bookKey, positionMs: 0);

  _logProof(
    'EPUB+Audiobook seeded: book="$bookKey" chapter=$targetChapter '
    'matchedCues=$matchedCues totalCues=${cues.length}',
  );

  final NavigatorState nav = tester.state<NavigatorState>(
    find.byType(Navigator).first,
  );
  unawaited(
    nav.push<void>(
      MaterialPageRoute<void>(
        builder: (_) => source.buildLaunchPage(
          item: book!,
          initialBookmarkJump: Bookmark(
            sectionIndex: targetChapter,
            normCharOffset: 0,
            label: 'bench',
            createdAt: DateTime.now(),
            charOffset: 0,
            preserveSavedPosition: true,
          ),
        ),
      ),
    ),
  );
  await _wait(2000);
  const Key webViewKey = ValueKey<String>('fushi_webview');
  for (int i = 0; i < 80 && find.byKey(webViewKey).evaluate().isEmpty; i++) {
    await _wait(250);
    await tester.pump();
  }
  expect(find.byKey(webViewKey), findsOneWidget);
  const Key contentReadyKey = ValueKey<String>('fushi_content_ready');
  for (
    int i = 0;
    i < 120 && find.byKey(contentReadyKey).evaluate().isEmpty;
    i++
  ) {
    await _wait(250);
    await tester.pump();
  }
  expect(find.byKey(contentReadyKey), findsOneWidget);
  for (int i = 0; i < 60 && appModel.audiobookSession.controller == null; i++) {
    await _wait(250);
    await tester.pump();
  }
  final AudiobookPlayerController? abCtrl =
      appModel.audiobookSession.controller;
  expect(abCtrl, isNotNull, reason: 'Audiobook controller must attach');
  await _wait(1500);

  int dbWrites = 0;
  final Future<void> Function(String, int)? origWrite = abCtrl!.onPositionWrite;
  abCtrl.onPositionWrite = (String uid, int posMs) async {
    dbWrites++;
    if (origWrite != null) {
      await origWrite(uid, posMs);
    }
  };
  int cueChanges = 0;
  AudioCue? lastSeenCue = abCtrl.currentCue;
  void onCueTick() {
    final AudioCue? cur = abCtrl.currentCue;
    if (cur != null && !identical(cur, lastSeenCue)) {
      lastSeenCue = cur;
      cueChanges++;
    }
  }

  abCtrl.addListener(onCueTick);

  // Ensure chrome starts hidden (Offstage) before measuring paused control & playing windows
  const Key playBarKey = ValueKey<String>('fushi_play_bar');
  if (find.byKey(playBarKey).evaluate().isNotEmpty) {
    final Offset center = tester.getCenter(find.byKey(webViewKey));
    await _touchTapAt(tester, center);
    await _wait(800);
    await tester.pump();
  }
  await _wait(1200);
  await tester.pump();
  expect(
    find.byKey(playBarKey).evaluate().isEmpty,
    isTrue,
    reason: 'Floating chrome must be hidden (Offstage) during reading',
  );

  // Switch to benchmarkLive: respects real framework vsync/animations with ZERO fadePointers!
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.benchmarkLive;

  // ── Control Window 0: Audiobook Paused + Menu Hidden (Idle 3s) ──────────
  final List<FrameTiming> pausedTimings = <FrameTiming>[];
  void collectPaused(List<FrameTiming> batch) => pausedTimings.addAll(batch);
  SchedulerBinding.instance.addTimingsCallback(collectPaused);
  await _wait(1500);
  final UiActivitySnapshot snapPaused = scanUiActivity(
    WidgetsBinding.instance.rootElement,
  );
  _logProof(
    'EPUB+Audiobook idle_paused_tickers: pages=${snapPaused.pages} '
    'tickers=${describeTickerOwners(snapPaused.tickers)} raw=${snapPaused.tickers}',
  );
  await _wait(1500);
  SchedulerBinding.instance.removeTimingsCallback(collectPaused);
  final double pausedFps = double.parse(
    (pausedTimings.length / 3.0).toStringAsFixed(1),
  );
  _logProof(
    'EPUB+Audiobook idle_paused: frames=${pausedTimings.length} '
    'fps=$pausedFps playing=${abCtrl.isPlaying}',
  );

  // Start audiobook playback without blocking on just_audio's completion Future
  unawaited(abCtrl.play());
  for (
    int i = 0;
    i < 80 && (!abCtrl.isPlaying || abCtrl.currentCue == null);
    i++
  ) {
    await _wait(150);
  }
  expect(abCtrl.isPlaying, isTrue, reason: 'Audiobook must be playing');
  await _wait(800);

  // ── Window A: Audiobook Playing + Menu Hidden (Idle 8s) ─────────────────
  final List<FrameTiming> idleTimings = <FrameTiming>[];
  void collectIdle(List<FrameTiming> batch) => idleTimings.addAll(batch);
  dbWrites = 0;
  cueChanges = 0;
  SchedulerBinding.instance.addTimingsCallback(collectIdle);
  _logMarker('phase=scroll_start tag=audiobook_idle');
  await _wait(4000);
  final UiActivitySnapshot snapPlaying = scanUiActivity(
    WidgetsBinding.instance.rootElement,
  );
  _logProof(
    'EPUB+Audiobook idle_playing_tickers: pages=${snapPlaying.pages} '
    'tickers=${describeTickerOwners(snapPlaying.tickers)} raw=${snapPlaying.tickers}',
  );
  await _wait(4000);
  _logMarker('phase=scroll_end tag=audiobook_idle');
  SchedulerBinding.instance.removeTimingsCallback(collectIdle);
  final int idleDbWrites = dbWrites;
  final int idleCueChanges = cueChanges;
  final Map<String, dynamic> idleSummary = _frameTimingSummary(idleTimings);
  final double idleFps = double.parse(
    (idleTimings.length / 8.0).toStringAsFixed(1),
  );
  _logProof(
    'EPUB+Audiobook idle_playing: frames=${idleTimings.length} fps=$idleFps '
    'cueChanges=$idleCueChanges dbWrites=$idleDbWrites playing=${abCtrl.isPlaying}',
  );
  expect(
    abCtrl.isPlaying,
    isTrue,
    reason: 'Audiobook still playing after idle',
  );
  expect(
    idleCueChanges,
    greaterThanOrEqualTo(2),
    reason: 'Cues must advance during idle window',
  );

  // ── Window B: Audiobook Playing + Menu Hidden + Continuous ADB Swipes ───
  final List<FrameTiming> scrollTimings = <FrameTiming>[];
  void collectScroll(List<FrameTiming> batch) => scrollTimings.addAll(batch);
  dbWrites = 0;
  cueChanges = 0;
  SchedulerBinding.instance.addTimingsCallback(collectScroll);
  _logMarker('phase=scroll_start tag=audiobook_scroll');
  _logMarker('phase=adb_swipe_request tag=audiobook_scroll count=12');
  await _wait(13500);
  SchedulerBinding.instance.removeTimingsCallback(collectScroll);
  _logMarker('phase=scroll_end tag=audiobook_scroll');
  final int scrollDbWrites = dbWrites;
  final int scrollCueChanges = cueChanges;
  final Map<String, dynamic> scrollSummary = _frameTimingSummary(scrollTimings);
  _logProof(
    'EPUB+Audiobook scroll_playing: frames=${scrollTimings.length} '
    'cueChanges=$scrollCueChanges dbWrites=$scrollDbWrites playing=${abCtrl.isPlaying}',
  );
  expect(
    abCtrl.isPlaying,
    isTrue,
    reason: 'Audiobook still playing during scroll',
  );
  expect(
    scrollCueChanges,
    greaterThanOrEqualTo(2),
    reason: 'Cues must advance during scroll window',
  );

  // ── Window C: Reopen chrome & verify immediate sync ─────────────────────
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  final Finder progressFinder = find.byKey(
    const ValueKey<String>('fushi_progress'),
  );
  final Finder footerFinder = find.byKey(
    const ValueKey<String>('fushi_status_footer'),
  );
  String reopenTrigger = 'adbTap';
  if (progressFinder.evaluate().isNotEmpty) {
    reopenTrigger = 'progressPill';
    await tester.tap(progressFinder.first, warnIfMissed: false);
    await tester.pump();
  } else if (footerFinder.evaluate().isNotEmpty) {
    reopenTrigger = 'statusFooterLeft';
    final Rect r = tester.getRect(footerFinder.first);
    await tester.tapAt(Offset(r.left + 32, r.center.dy));
    await tester.pump();
  } else {
    _logMarker('phase=adb_tap_request tag=audiobook_reopen');
  }
  for (int i = 0; i < 30 && find.byKey(playBarKey).evaluate().isEmpty; i++) {
    await _wait(120);
    await tester.pump();
  }
  final bool miniVisible = find.byKey(playBarKey).evaluate().isNotEmpty;
  final String? reopenedCueText = abCtrl.currentCue?.text.trim();
  final bool cueShownInMini =
      miniVisible &&
      reopenedCueText != null &&
      reopenedCueText.isNotEmpty &&
      (find
              .byKey(ValueKey<String>('mini_cue_$reopenedCueText'))
              .evaluate()
              .isNotEmpty ||
          find.text(reopenedCueText).evaluate().isNotEmpty);
  _logProof(
    'EPUB+Audiobook reopen_sync: trigger=$reopenTrigger miniVisible=$miniVisible '
    'cueShownInMini=$cueShownInMini posMs=${abCtrl.globalPosition.inMilliseconds}',
  );

  await abCtrl.pause();
  abCtrl.removeListener(onCueTick);
  abCtrl.onPositionWrite = origWrite;

  _logJson('epub_audiobook', <String, Object?>{
    'idle_paused': <String, Object?>{
      'frames': pausedTimings.length,
      'duration_ms': 3000,
      'fps': pausedFps,
      'tickers': snapPaused.tickers,
    },
    'idle_playing': <String, Object?>{
      ...idleSummary,
      'duration_ms': 8000,
      'fps': idleFps,
      'db_writes': idleDbWrites,
      'cue_changes': idleCueChanges,
      'tickers': snapPlaying.tickers,
    },
    'scroll_playing': <String, Object?>{
      'flutter_scroll': scrollSummary,
      'duration_ms': 13500,
      'db_writes': scrollDbWrites,
      'cue_changes': scrollCueChanges,
    },
    'reopen_sync_ok': miniVisible && cueShownInMini,
  });

  nav.pop();
  await _wait(1500);
  await appModel.audiobookSession.stop();
  await abRepo.deleteAudiobook(bookKey);
}

// ============================================================================
// SCENARIO 2A, 2B, 2C: ENGLISH DICT + SUBTITLE TAP E2E + POPUP RENDER TAIL
// ============================================================================
Future<void> _runDictScenario(
  IntegrationTestWidgetsFlutterBinding binding,
  WidgetTester tester,
  AppModel appModel,
  String fixturesDir,
) async {
  // Verify Wiktionary EN-EN is loaded
  if (appModel.dictionaries.isEmpty) {
    final File wty = File('$fixturesDir/wty-en-en.zip');
    if (wty.existsSync()) {
      final ValueNotifier<String> prog = ValueNotifier<String>('');
      await appModel.importDictionary(
        file: wty,
        progressNotifier: prog,
        onImportSuccess: () {},
      );
      prog.dispose();
    }
  }
  _logProof(
    'Active dictionaries (initial=${appModel.dictionaries.length}): '
    '${appModel.dictionaries.map((d) => d.name).join(", ")}',
  );

  const List<String> probes = <String>[
    'adventurer exploring the ruins',
    'discovery of the ancient gate',
    'running rapidly across the stone floor',
    'unbelievably complex mechanism inside',
    "children's forgotten stories",
    'reconsidered every difficult choice',
    'collapsing slowly beneath the bridge',
    'well-known hero of the city',
    'state-of-the-art defensive barrier',
    'self-contained unit in the vault',
    'old-fashioned compass pointing north',
    'extraordinary consequence of the battle',
    'subterranean chamber filled with echoes',
    'manuscript written by the archivist',
  ];

  Future<Map<String, dynamic>> measureEngine(String label) async {
    final List<double> coldMs = <double>[];
    final List<double> warmMs = <double>[];
    for (int i = 0; i < probes.length; i++) {
      final String term = probes[i];
      final Stopwatch sw = Stopwatch()..start();
      final DictionarySearchResult res = await appModel.searchDictionary(
        searchTerm: term,
        searchWithWildcards: false,
        useCache: false,
      );
      sw.stop();
      final double ms = sw.elapsedMicroseconds / 1000.0;
      if (i >= 2) coldMs.add(ms);
      final String head = res.entries.isNotEmpty
          ? res.entries.first.word
          : 'none';
      if (i < 6 || i >= probes.length - 3) {
        _logProof(
          '[$label cold #$i] query="${term.split(' ').first}" -> '
          'headword="$head" entries=${res.entries.length} ${ms.toStringAsFixed(2)}ms',
        );
      }
      expect(
        res.entries.length,
        greaterThan(0),
        reason:
            'English lookup must return real dictionary entries for "$term"',
      );
    }
    for (int i = 0; i < probes.length; i++) {
      final String term = probes[i];
      // Prime once, then measure warm hit
      await appModel.searchDictionary(
        searchTerm: term,
        searchWithWildcards: false,
        useCache: true,
      );
      final Stopwatch sw = Stopwatch()..start();
      await appModel.searchDictionary(
        searchTerm: term,
        searchWithWildcards: false,
        useCache: true,
      );
      sw.stop();
      if (i >= 2) warmMs.add(sw.elapsedMicroseconds / 1000.0);
    }
    return <String, dynamic>{
      'cold': _statsMs(coldMs),
      'warm': _statsMs(warmMs),
    };
  }

  final Map<String, dynamic> oneDict = await measureEngine('1dict');

  // Import 3 extra English Yomitan dictionaries into sandbox (4 active total)
  for (int d = 1; d <= 3; d++) {
    final File f = File('$fixturesDir/extra_en_dict_$d.zip');
    expect(f.existsSync(), isTrue);
    final ValueNotifier<String> prog = ValueNotifier<String>('');
    await appModel.importDictionary(
      file: f,
      progressNotifier: prog,
      onImportSuccess: () {},
    );
    prog.dispose();
  }
  await _wait(500);
  _logProof(
    'Active dictionaries (multi=${appModel.dictionaries.length}): '
    '${appModel.dictionaries.map((d) => d.name).join(", ")}',
  );
  final Map<String, dynamic> fourDict = await measureEngine('4dict');

  // ── 2B: Real Subtitle Tap E2E (VideoSubtitleOverlay -> _lookupAt -> popup) ──
  final Map<String, dynamic> subtitleE2E = await _measureVideoSubtitleTapE2E(
    tester,
    appModel,
    fixturesDir,
  );

  // ── 2C: Popup Render Tail (popup.js inside Android WebView) ──
  final List<Map<String, dynamic>> tailResults = await _measurePopupRenderTail(
    tester,
  );

  _logJson('dict', <String, Object?>{
    'engine_1dict_cold': oneDict['cold'],
    'engine_1dict_warm': oneDict['warm'],
    'engine_4dict_cold': fourDict['cold'],
    'engine_4dict_warm': fourDict['warm'],
    'subtitle_tap_e2e': subtitleE2E,
    'popup_render_tail': tailResults,
  });
}

Future<Map<String, dynamic>> _measureVideoSubtitleTapE2E(
  WidgetTester tester,
  AppModel appModel,
  String fixturesDir,
) async {
  final VideoBookRepository repo = VideoBookRepository(appModel.database);
  final String videoPath = '$fixturesDir/bench_1080p_60s.mp4';
  final String uid = singleVideoBookUid(videoPath);
  await repo.saveVideoBook(
    VideoBooksCompanion(
      bookUid: Value(uid),
      title: const Value('bench-video-subtitle'),
      videoPath: Value(videoPath),
    ),
  );
  final BuildContext ctx = tester.element(find.byType(Scaffold).first);
  unawaited(openLocalVideoBook(context: ctx, repo: repo, bookUid: uid));
  for (int i = 0; i < 60 && find.byType(Video).evaluate().isEmpty; i++) {
    await _wait(250);
    await tester.pump();
  }
  expect(find.byType(Video), findsOneWidget);
  final VideoFushiTestHooks hooks =
      tester.state<State<VideoFushiPage>>(find.byType(VideoFushiPage))
          as VideoFushiTestHooks;
  for (int i = 0; i < 40 && hooks.debugPositionMs == null; i++) {
    await _wait(250);
    await tester.pump();
  }

  await hooks.debugPlay();
  await _wait(800);
  await hooks.debugPause();

  final List<double> e2eMs = <double>[];
  const int totalRounds = 14; // 2 warmups + 12 measured
  for (int r = 0; r < totalRounds; r++) {
    final int seekMs = (r % 10) * 1000 + 400;
    await hooks.debugSeekMs(seekMs);
    await _wait(500);
    await tester.pump();

    final Finder overlayFinder = find.byType(VideoSubtitleOverlay);
    expect(overlayFinder, findsOneWidget);
    final VideoSubtitleOverlay overlay = tester.widget<VideoSubtitleOverlay>(
      overlayFinder.first,
    );
    final VideoSubtitleHitTester? hitTester = overlay.hitTester;
    expect(hitTester, isNotNull);

    final List<Rect> rects = hitTester!.caretEntryRects();
    Offset? tapPos;
    String hitWord = '';
    for (int idx = 0; idx < rects.length; idx++) {
      final Rect rect = rects[idx];
      if (rect == Rect.zero || rect.width < 4 || rect.height < 4) continue;
      final SubtitleCharHit? charHit = hitTester.caretHitAt(idx);
      if (charHit == null) continue;
      final String ch = charHit.sentence.substring(
        charHit.graphemeIndex,
        (charHit.graphemeIndex + 1).clamp(0, charHit.sentence.length),
      );
      if (RegExp(r'[A-Za-z]').hasMatch(ch) && idx > 4) {
        tapPos = rect.center;
        hitWord = charHit.sentence
            .substring(charHit.graphemeIndex)
            .split(RegExp(r'[^A-Za-z-]'))
            .first;
        if (hitWord.length >= 4) break;
      }
    }
    expect(
      tapPos,
      isNotNull,
      reason: 'Subtitle character rect must be visible at seek=$seekMs',
    );

    final dynamic pageState = tester.state(find.byType(VideoFushiPage));
    final Stopwatch sw = Stopwatch()..start();
    await _touchTapAt(tester, tapPos!);
    bool shown = false;
    for (int p = 0; p < 500; p++) {
      await _wait(8);
      await tester.pump();
      if (find.byType(LookupDismissBarrier).evaluate().isNotEmpty &&
          pageState.caretTopPopupState != null) {
        shown = true;
        break;
      }
    }
    sw.stop();
    final double elapsed = sw.elapsedMicroseconds / 1000.0;
    expect(
      shown,
      isTrue,
      reason: 'Subtitle tap must open lookup popup ($hitWord)',
    );
    if (r >= 2) e2eMs.add(elapsed);
    _logProof(
      '[subtitle-e2e #$r] word="$hitWord" at=${tapPos.dx.round()},${tapPos.dy.round()} -> ${elapsed.toStringAsFixed(2)}ms',
    );

    // Dismiss popup cleanly via blank barrier corner touch
    await _wait(350);
    await _touchTapAt(tester, const Offset(16, 16));
    await _wait(350);
    await tester.pump();
  }

  final NavigatorState nav = tester.state<NavigatorState>(
    find.byType(Navigator).first,
  );
  nav.pop();
  await _wait(1200);
  return _statsMs(e2eMs);
}

Future<List<Map<String, dynamic>>> _measurePopupRenderTail(
  WidgetTester tester,
) async {
  final Completer<InAppWebViewController> ready =
      Completer<InAppWebViewController>();
  int popupRenderedCalls = 0;

  final NavigatorState nav = tester.state<NavigatorState>(
    find.byType(Navigator).first,
  );
  unawaited(
    nav.push<void>(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          body: SizedBox(
            width: 412,
            height: 760,
            child: InAppWebView(
              initialUrlRequest: URLRequest(
                url: WebUri(webViewAssetUrl('assets/popup/popup.html')),
              ),
              initialSettings: InAppWebViewSettings(
                javaScriptEnabled: true,
                allowFileAccessFromFileURLs: true,
                allowUniversalAccessFromFileURLs: true,
              ),
              onWebViewCreated: (InAppWebViewController c) {
                c.addJavaScriptHandler(
                  handlerName: 'popupRendered',
                  callback: (_) {
                    popupRenderedCalls++;
                    return null;
                  },
                );
                c.addJavaScriptHandler(
                  handlerName: 'duplicateCheck',
                  callback: (_) => false,
                );
                c.addJavaScriptHandler(
                  handlerName: 'reportJsError',
                  callback: (_) => null,
                );
                c.addJavaScriptHandler(
                  handlerName: 'tapOutside',
                  callback: (_) => null,
                );
              },
              onLoadStop: (InAppWebViewController c, WebUri? _) {
                if (!ready.isCompleted) ready.complete(c);
              },
            ),
          ),
        ),
      ),
    ),
  );
  final InAppWebViewController controller = await ready.future.timeout(
    const Duration(seconds: 60),
  );
  await _wait(1200);
  await controller.evaluateJavascript(source: _popupTailInstrumentationJs);

  const List<({int entries, int dicts})> shapes = <({int entries, int dicts})>[
    (entries: 10, dicts: 5),
    (entries: 30, dicts: 5),
    (entries: 3, dicts: 12),
  ];
  final List<Map<String, dynamic>> out = <Map<String, dynamic>>[];
  for (final ({int entries, int dicts}) s in shapes) {
    final List<double> comp = <double>[];
    final List<double> settle = <double>[];
    final List<double> rafs = <double>[];
    final List<double> reports = <double>[];
    final String entriesJson = _englishEntriesJson(s.entries, s.dicts);
    final String stylesJson = _dictStylesJson(s.dicts);
    // 2 warmups + 8 measured rounds
    for (int r = 0; r < 10; r++) {
      popupRenderedCalls = 0;
      await controller.evaluateJavascript(
        source: 'window.__perfBegin($entriesJson, $stylesJson);',
      );
      Map<String, dynamic>? res;
      for (int i = 0; i < 300; i++) {
        await _wait(50);
        await tester.pump();
        final Object? raw = await controller.evaluateJavascript(
          source: 'window.__perfPoll()',
        );
        if (raw is String && raw.isNotEmpty) {
          res = jsonDecode(raw) as Map<String, dynamic>;
          break;
        }
      }
      if (res != null && r >= 2) {
        comp.add((res['completeMs'] as num).toDouble());
        settle.add((res['settleMs'] as num).toDouble());
        rafs.add((res['raf'] as num).toDouble());
        reports.add(popupRenderedCalls.toDouble());
      }
    }
    final Map<String, dynamic> cs = _statsMs(comp);
    final Map<String, dynamic> ss = _statsMs(settle);
    out.add(<String, dynamic>{
      'entries': s.entries,
      'dicts': s.dicts,
      'completeMs_p50': cs['p50'],
      'completeMs_p95': cs['p95'],
      'settleMs_p50': ss['p50'],
      'settleMs_p95': ss['p95'],
      'raf_p50': _statsMs(rafs)['p50'],
      'reports_p50': _statsMs(reports)['p50'],
    });
    _logProof(
      '[popup-tail ${s.entries}x${s.dicts}] complete_p50=${cs['p50']}ms settle_p50=${ss['p50']}ms',
    );
  }
  nav.pop();
  await _wait(1000);
  return out;
}

// ============================================================================
// SCENARIO 2D: VIDEO DANMAKU (PLAYING vs PAUSED)
// ============================================================================
Future<void> _runDanmakuScenario(
  WidgetTester tester,
  AppModel appModel,
  String fixturesDir,
) async {
  await appModel.setVideoDanmakuOnlineEnabled(false);
  await appModel.setVideoDanmakuEnabled(true);
  final VideoBookRepository repo = VideoBookRepository(appModel.database);
  final String videoPath = '$fixturesDir/bench_1080p_60s.mp4';
  final String uid = singleVideoBookUid(videoPath);
  await repo.saveVideoBook(
    VideoBooksCompanion(
      bookUid: Value(uid),
      title: const Value('bench-danmaku'),
      videoPath: Value(videoPath),
    ),
  );
  final BuildContext ctx = tester.element(find.byType(Scaffold).first);
  unawaited(openLocalVideoBook(context: ctx, repo: repo, bookUid: uid));
  for (int i = 0; i < 60 && find.byType(Video).evaluate().isEmpty; i++) {
    await _wait(250);
    await tester.pump();
  }
  expect(find.byType(Video), findsOneWidget);
  final VideoFushiTestHooks hooks =
      tester.state<State<VideoFushiPage>>(find.byType(VideoFushiPage))
          as VideoFushiTestHooks;
  for (int i = 0; i < 40 && hooks.debugPositionMs == null; i++) {
    await _wait(250);
    await tester.pump();
  }

  Future<Map<String, dynamic>> sampleWindow(
    String label,
    int durationMs,
  ) async {
    final List<FrameTiming> timings = <FrameTiming>[];
    void collect(List<FrameTiming> b) => timings.addAll(b);
    SchedulerBinding.instance.addTimingsCallback(collect);
    await _wait(durationMs ~/ 2);
    final int onScreen = find
        .descendant(
          of: find.byType(VideoDanmakuOverlay),
          matching: find.byType(Text),
        )
        .evaluate()
        .length;
    await _wait(durationMs - durationMs ~/ 2);
    SchedulerBinding.instance.removeTimingsCallback(collect);
    final Map<String, dynamic> s = _frameTimingSummary(timings);
    final Map<String, dynamic> b = s['build'] as Map<String, dynamic>;
    final Map<String, dynamic> r = s['raster'] as Map<String, dynamic>;
    final double fps = timings.length / (durationMs / 1000.0);
    final Map<String, dynamic> res = <String, dynamic>{
      'frames': timings.length,
      'duration_ms': durationMs,
      'fps': double.parse(fps.toStringAsFixed(1)),
      'on_screen_danmaku': onScreen,
      'build_p50': b['p50'],
      'build_p95': b['p95'],
      'raster_p50': r['p50'],
      'raster_p95': r['p95'],
      'jank_120hz_pct': s['jank_120hz_pct'],
      'jank_60hz_pct': s['jank_60hz_pct'],
    };
    _logProof('[danmaku $label] $res');
    return res;
  }

  await hooks.debugPlay();
  await appModel.setVideoDanmakuEnabled(false);
  await hooks.debugSeekMs(1000);
  await _wait(1500);
  final Map<String, dynamic> offPlaying = await sampleWindow(
    'off_playing',
    8000,
  );

  await appModel.setVideoDanmakuEnabled(true);
  await hooks.debugSeekMs(22000); // dense section (20..60s)
  await _wait(6000);
  final Map<String, dynamic> onPlaying = await sampleWindow(
    'on_playing_dense',
    8000,
  );

  // Critical baseline check: pause video while Danmaku remains enabled!
  await hooks.debugPause();
  await _wait(1500);
  final Map<String, dynamic> onPaused = await sampleWindow(
    'on_paused_dense',
    8000,
  );

  _logJson('danmaku', <String, Object?>{
    'windows': <String, Object?>{
      'off_playing': offPlaying,
      'on_playing_dense': onPlaying,
      'on_paused_dense': onPaused,
    },
  });

  final NavigatorState nav = tester.state<NavigatorState>(
    find.byType(Navigator).first,
  );
  nav.pop();
  await _wait(1000);
}

// ============================================================================
// SCENARIO 3: JELLYFIN DETERMINISTIC SEARCH (SINGLE + INCREMENTAL TYPING)
// ============================================================================
Future<void> _runJellyfinScenario(WidgetTester tester, String mockUrl) async {
  Future<void> configMock({required String mode}) async {
    await http.post(
      Uri.parse('$mockUrl/__bench/config'),
      body: jsonEncode(<String, Object>{
        'latency_ms': 80,
        'total_count_mode': mode,
        'fuzzy_mode': mode == 'zero' ? 'broad' : 'substring',
      }),
    );
  }

  Future<void> resetMock() async {
    await http.post(Uri.parse('$mockUrl/__bench/reset'));
  }

  Future<Map<String, dynamic>> statsMock() async {
    final http.Response res = await http.get(
      Uri.parse('$mockUrl/__bench/stats'),
    );
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  final JellyfinVideoClient client = JellyfinVideoClient(
    api: JellyfinApi(serverUrl: mockUrl, accessToken: 'bench-token'),
    userId: 'bench-user',
    serverName: 'MockJellyfin-2500',
  );

  Future<Map<String, dynamic>> runDirect(String mode, String query) async {
    await configMock(mode: mode);
    final List<double> reqs = <double>[];
    final List<double> uiMs = <double>[];
    final List<double> httpEndMs = <double>[];
    for (int i = 0; i < 12; i++) {
      await resetMock();
      final Stopwatch sw = Stopwatch()..start();
      final MediaServerPage page = await client.search(query);
      sw.stop();
      final Map<String, dynamic> st = await statsMock();
      final int rCount = st['request_count'] as int;
      final double firstMs =
          (st['first_request_ms'] as num?)?.toDouble() ?? 0.0;
      final double lastMs =
          (st['last_request_end_ms'] as num?)?.toDouble() ?? 0.0;
      if (i >= 2) {
        reqs.add(rCount.toDouble());
        uiMs.add(sw.elapsedMicroseconds / 1000.0);
        httpEndMs.add(
          lastMs > firstMs ? lastMs - firstMs : sw.elapsedMicroseconds / 1000.0,
        );
      }
      if (i == 2) {
        _logProof(
          '[jellyfin direct mode=$mode query="$query"] reqs=$rCount '
          'hits=${page.items.length} first="${page.items.isNotEmpty ? page.items.first.name : ""}" '
          'ms=${sw.elapsedMilliseconds}',
        );
      }
    }
    final Map<String, dynamic> uiS = _statsMs(uiMs);
    final Map<String, dynamic> endS = _statsMs(httpEndMs);
    return <String, dynamic>{
      'requests_p50': _statsMs(reqs)['p50'],
      'ui_fastest': uiS['fastest'],
      'ui_p50': uiS['p50'],
      'ui_p95': uiS['p95'],
      'ui_p99': uiS['p99'],
      'http_end_p50': endS['p50'],
      'http_end_p95': endS['p95'],
    };
  }

  Future<Map<String, dynamic>> runTyping(String mode) async {
    await configMock(mode: mode);
    final MediaServerSession session = MediaServerSession(
      browser: client,
      play:
          (
            _,
            __, {
            List<MediaServerItem> siblings = const <MediaServerItem>[],
          }) async {},
    );
    final NavigatorState nav = tester.state<NavigatorState>(
      find.byType(Navigator).first,
    );
    unawaited(
      nav.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => MediaServerAggregateSearchView(
            sessions: <MediaServerSession>[session],
          ),
        ),
      ),
    );
    await _wait(800);
    await tester.pump();

    final List<double> reqs = <double>[];
    final List<double> uiMs = <double>[];
    final List<double> httpEndMs = <double>[];
    final Finder fieldFinder = find.byKey(
      const ValueKey<String>('media-server-aggregate-search'),
    );
    expect(fieldFinder, findsOneWidget);
    final Finder editableFinder = find.descendant(
      of: fieldFinder,
      matching: find.byType(EditableText),
    );
    expect(editableFinder, findsOneWidget);

    void setQueryText(String text, {bool submit = false}) {
      final EditableTextState editable = tester.state<EditableTextState>(
        editableFinder.first,
      );
      editable.widget.controller.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      if (submit) {
        editable.widget.onSubmitted?.call(text);
      }
    }

    for (int i = 0; i < 12; i++) {
      setQueryText('');
      await tester.pump(const Duration(milliseconds: 50));
      await _wait(450);
      await tester.pump();
      await resetMock();

      final Stopwatch totalSw = Stopwatch()..start();
      setQueryText('in');
      await tester.pump(const Duration(milliseconds: 50));
      await _wait(450); // triggers 350ms debounce for "in"
      await tester.pump();
      setQueryText('inter');
      await tester.pump(const Duration(milliseconds: 50));
      await _wait(450); // triggers 350ms debounce for "inter"
      await tester.pump();

      final Stopwatch finalSw = Stopwatch()..start();
      setQueryText('interstellar', submit: true);
      await tester.pump(const Duration(milliseconds: 50));
      bool rendered = false;
      final Finder hitCardFinder = find.byWidgetPredicate(
        (Widget w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.contains('-card-m-0001'),
      );
      for (int p = 0; p < 300; p++) {
        await _wait(25);
        await tester.pump();
        if (hitCardFinder.evaluate().isNotEmpty ||
            find.textContaining('Interstellar').evaluate().isNotEmpty) {
          rendered = true;
          break;
        }
      }
      finalSw.stop();
      // Wait for any lingering in-flight HTTP requests from earlier prefixes
      int lastCount = -1;
      for (int q = 0; q < 20; q++) {
        final Map<String, dynamic> stNow = await statsMock();
        final int cNow = stNow['request_count'] as int;
        if (cNow == lastCount && q >= 3) break;
        lastCount = cNow;
        await _wait(120);
      }
      totalSw.stop();
      final Map<String, dynamic> st = await statsMock();
      final int rCount = st['request_count'] as int;
      final double firstMs =
          (st['first_request_ms'] as num?)?.toDouble() ?? 0.0;
      final double lastMs =
          (st['last_request_end_ms'] as num?)?.toDouble() ?? 0.0;
      expect(rendered, isTrue, reason: 'Interstellar results must render');
      if (i >= 2) {
        reqs.add(rCount.toDouble());
        uiMs.add(finalSw.elapsedMicroseconds / 1000.0);
        httpEndMs.add(
          lastMs > firstMs
              ? lastMs - firstMs
              : totalSw.elapsedMicroseconds / 1000.0,
        );
      }
      if (i == 2) {
        _logProof(
          '[jellyfin typing mode=$mode] reqs=$rCount final_ui_ms=${finalSw.elapsedMilliseconds} '
          'http_span_ms=${(lastMs - firstMs).round()}',
        );
      }
    }
    nav.pop();
    await _wait(600);
    final Map<String, dynamic> uiS = _statsMs(uiMs);
    final Map<String, dynamic> endS = _statsMs(httpEndMs);
    return <String, dynamic>{
      'requests_p50': _statsMs(reqs)['p50'],
      'ui_fastest': uiS['fastest'],
      'ui_p50': uiS['p50'],
      'ui_p95': uiS['p95'],
      'ui_p99': uiS['p99'],
      'http_end_p50': endS['p50'],
      'http_end_p95': endS['p95'],
    };
  }

  final Map<String, dynamic> singleReal = await runDirect(
    'real',
    'interstellar',
  );
  final Map<String, dynamic> singleZero = await runDirect('zero', 'in');
  final Map<String, dynamic> typingReal = await runTyping('real');
  final Map<String, dynamic> typingZero = await runTyping('zero');

  _logJson('jellyfin', <String, Object?>{
    'single_real': singleReal,
    'single_zero': singleZero,
    'typing_real': typingReal,
    'typing_zero': typingZero,
  });
}

// ============================================================================
// SCENARIO 4: LIBRARY COVER GRID & GLASS HEADER SCROLL (120 HZ)
// ============================================================================
Future<void> _runLibraryScenario(
  WidgetTester tester,
  AppModel appModel,
  String fixturesDir,
) async {
  // Seed 48 series with realistic 1000x1500 covers into isolated sandbox
  final VideoBookRepository repo = VideoBookRepository(appModel.database);
  final String clipPath = '$fixturesDir/bench_1080p_60s.mp4';
  for (int c = 0; c < 48; c++) {
    final String name = 'Bench Series ${(c + 1).toString().padLeft(2, '0')}';
    final int id = await appModel.database.createMediaCollection(name);
    final String poster = '$fixturesDir/posters/poster_$c.jpg';
    await appModel.database.updateMediaCollectionCoverPath(id, poster);
    final String uid = '${singleVideoBookUid(clipPath)}_$c';
    await repo.saveVideoBook(
      VideoBooksCompanion(
        bookUid: Value(uid),
        title: Value('$name - Ep 01'),
        videoPath: Value(clipPath),
        coverPath: Value(poster),
      ),
    );
    await appModel.database.addToCollection(id, MediaKind.video, uid);
  }
  await appModel.setExperimentalFocusNavigationEnabled(true);
  homeShellTabNotifier.value = HomeTab.video;
  await _wait(2500);
  await tester.pump();

  // Switch Video sub-nav to Series wall so 48 cover blocks are displayed
  final Finder subNav = find.byWidgetPredicate(
    (Widget w) =>
        w is FushiAdjustableSegmented<VideoLibrarySection> &&
        w.focusIdPrefix == 'video-library-subview',
  );
  if (subNav.evaluate().isNotEmpty) {
    final FocusDriver driver = FocusDriver(tester);
    for (int i = 0; i < 4; i++) {
      final VideoLibrarySection sel = tester
          .widget<FushiAdjustableSegmented<VideoLibrarySection>>(subNav)
          .selected;
      if (sel == VideoLibrarySection.series) break;
      await driver.requestFocusInside(subNav);
      final bool fwd = sel.index < VideoLibrarySection.series.index;
      await tester.sendKeyEvent(
        fwd ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowLeft,
        physicalKey: fwd
            ? PhysicalKeyboardKey.arrowRight
            : PhysicalKeyboardKey.arrowLeft,
      );
      await _wait(500);
      await tester.pump();
    }
  }
  await _wait(2000);
  await tester.pump();

  Finder pickBestScrollable() {
    int bestIdx = 0;
    double bestArea = 0;
    int idx = 0;
    for (final Element e in find.byType(Scrollable).evaluate()) {
      final ScrollableState st =
          (e as StatefulElement).state as ScrollableState;
      final RenderBox? box = e.renderObject as RenderBox?;
      if (st.axisDirection == AxisDirection.down &&
          st.position.maxScrollExtent > 50 &&
          box != null &&
          box.hasSize &&
          box.attached) {
        final double area = box.size.width * box.size.height;
        if (area > bestArea) {
          bestArea = area;
          bestIdx = idx;
        }
      }
      idx++;
    }
    return find.byType(Scrollable).at(bestIdx);
  }

  final List<({String name, String design, FushiGlassMaterial tier})> configs =
      <({String name, String design, FushiGlassMaterial tier})>[
        (name: 'md3', design: 'material', tier: FushiGlassMaterial.premium),
        (name: 'minimal', design: 'glass', tier: FushiGlassMaterial.minimal),
        (name: 'premium', design: 'glass', tier: FushiGlassMaterial.premium),
      ];

  final Map<String, dynamic> results = <String, dynamic>{};
  for (final cfg in configs) {
    await appModel.themeNotifier.setGlassMaterial(cfg.tier);
    await appModel.themeNotifier.setDesignSystem(cfg.design);
    await _wait(1800);
    await tester.pump();

    // 2 warmup flings (re-resolving Scrollable dynamically every gesture)
    for (int w = 0; w < 2; w++) {
      await tester.fling(pickBestScrollable(), const Offset(0, -600), 2600);
      await _wait(800);
      await tester.pump();
    }

    final List<FrameTiming> timings = <FrameTiming>[];
    void collect(List<FrameTiming> b) => timings.addAll(b);
    _logMarker('phase=scroll_start tag=lib_${cfg.name}');
    SchedulerBinding.instance.addTimingsCallback(collect);
    for (int i = 0; i < 12; i++) {
      final double dy = i.isEven ? -650.0 : 580.0;
      await tester.fling(pickBestScrollable(), Offset(0, dy), 2800);
      await _wait(750);
      await tester.pump();
    }
    await _wait(1100);
    SchedulerBinding.instance.removeTimingsCallback(collect);
    _logMarker('phase=scroll_end tag=lib_${cfg.name}');

    final Map<String, dynamic> summary = _frameTimingSummary(timings);
    results[cfg.name] = <String, dynamic>{
      'flutter_build': summary['build'],
      'flutter_raster': summary['raster'],
      'flutter_total': summary['total'],
      'flutter_jank_120hz_pct': summary['jank_120hz_pct'],
      'flutter_jank_60hz_pct': summary['jank_60hz_pct'],
      'frames': summary['frames'],
    };
    _logProof(
      '[library ${cfg.name}] frames=${summary['frames']} '
      'build_p95=${(summary['build'] as Map)['p95']}ms '
      'raster_p95=${(summary['raster'] as Map)['p95']}ms '
      'jank120=${summary['jank_120hz_pct']}%',
    );
  }
  _logJson('library', results);
}

// ============================================================================
// SCENARIO 5: MEMORY & LEAKS (VIDEO CYCLES + POPUP audioUrls)
// ============================================================================
Future<void> _triggerGcAndSettle() async {
  try {
    final developer.ServiceProtocolInfo info =
        await developer.Service.getInfo();
    final Uri? serverUri = info.serverUri;
    if (serverUri != null) {
      final String wsUrl =
          'ws://${serverUri.host}:${serverUri.port}${serverUri.path}ws';
      final vm.VmService client = await vmServiceConnectUri(wsUrl);
      try {
        final vm.VM vmObj = await client.getVM();
        for (final vm.IsolateRef iso in vmObj.isolates ?? <vm.IsolateRef>[]) {
          if (iso.id != null) {
            await client.getAllocationProfile(iso.id!, gc: true);
          }
        }
      } finally {
        await client.dispose();
      }
    }
  } catch (_) {
    // Fallback if VM service URI isn't exposed in this environment
  }
  // Short settle for Dart/native/Skia destructors before dumpsys meminfo
  await _wait(2500);
}

Future<void> _runMemoryScenario(
  WidgetTester tester,
  AppModel appModel,
  String fixturesDir,
) async {
  final VideoBookRepository repo = VideoBookRepository(appModel.database);
  final String videoPath = '$fixturesDir/bench_1080p_60s.mp4';
  final String uid = singleVideoBookUid(videoPath);
  await repo.saveVideoBook(
    VideoBooksCompanion(
      bookUid: Value(uid),
      title: const Value('bench-mem-video'),
      videoPath: Value(videoPath),
    ),
  );

  final List<Map<String, dynamic>> videoSamples = <Map<String, dynamic>>[];
  Future<void> takeMemSample(String label, {int? audioUrlsCount}) async {
    await _triggerGcAndSettle();
    final double rssMib = double.parse(
      (ProcessInfo.currentRss / (1024 * 1024)).toStringAsFixed(2),
    );
    _logMarker('mem_sample=$label');
    await _wait(2000); // allow ADB sidecar to complete dumpsys meminfo
    final Map<String, dynamic> row = <String, dynamic>{
      'label': label,
      'dart_rss_mib': rssMib,
      if (audioUrlsCount != null) 'audio_urls_count': audioUrlsCount,
    };
    if (audioUrlsCount != null) {
      _logProof('[mem $label] dart_rss=${rssMib}MiB audioUrls=$audioUrlsCount');
    } else {
      _logProof('[mem $label] dart_rss=${rssMib}MiB');
    }
    videoSamples.add(row);
  }

  await takeMemSample('baseline_home');

  for (int cycle = 1; cycle <= 6; cycle++) {
    final BuildContext ctx = tester.element(find.byType(Scaffold).first);
    unawaited(openLocalVideoBook(context: ctx, repo: repo, bookUid: uid));
    for (int i = 0; i < 60 && find.byType(Video).evaluate().isEmpty; i++) {
      await _wait(250);
      await tester.pump();
    }
    if (find.byType(Video).evaluate().isNotEmpty) {
      final VideoFushiTestHooks hooks =
          tester.state<State<VideoFushiPage>>(find.byType(VideoFushiPage))
              as VideoFushiTestHooks;
      await hooks.debugPlay();
      await _wait(3000);
      await hooks.debugPause();
    }
    final NavigatorState nav = tester.state<NavigatorState>(
      find.byType(Navigator).first,
    );
    nav.pop();
    await _wait(1200);
    await tester.pump();
    await takeMemSample('video_cycle_$cycle');
  }

  // 5B: Popup audioUrls retention (30 English lookups populating audioUrls)
  final List<Map<String, dynamic>> popupSamples = <Map<String, dynamic>>[];
  Future<void> takePopupSample(String label, int audioCount) async {
    await _triggerGcAndSettle();
    final double rssMib = double.parse(
      (ProcessInfo.currentRss / (1024 * 1024)).toStringAsFixed(2),
    );
    _logMarker('mem_sample=$label');
    await _wait(2000);
    popupSamples.add(<String, dynamic>{
      'label': label,
      'dart_rss_mib': rssMib,
      'audio_urls_count': audioCount,
    });
    _logProof('[mem-popup $label] dart_rss=${rssMib}MiB audioUrls=$audioCount');
  }

  final Completer<InAppWebViewController> ready =
      Completer<InAppWebViewController>();
  final NavigatorState nav = tester.state<NavigatorState>(
    find.byType(Navigator).first,
  );
  unawaited(
    nav.push<void>(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          body: SizedBox(
            width: 412,
            height: 760,
            child: InAppWebView(
              initialUrlRequest: URLRequest(
                url: WebUri(webViewAssetUrl('assets/popup/popup.html')),
              ),
              initialSettings: InAppWebViewSettings(
                javaScriptEnabled: true,
                allowFileAccessFromFileURLs: true,
                allowUniversalAccessFromFileURLs: true,
              ),
              onWebViewCreated: (InAppWebViewController c) {
                c.addJavaScriptHandler(
                  handlerName: 'popupRendered',
                  callback: (_) => null,
                );
                c.addJavaScriptHandler(
                  handlerName: 'duplicateCheck',
                  callback: (_) => false,
                );
                c.addJavaScriptHandler(
                  handlerName: 'resolveWordAudio',
                  callback: (List<dynamic> args) {
                    // Simulate ~16 KB base64 audio data URI returned to popup audioUrls cache
                    final String pad = 'A' * 16384;
                    return 'data:audio/mpeg;base64,$pad';
                  },
                );
              },
              onLoadStop: (InAppWebViewController c, WebUri? _) {
                if (!ready.isCompleted) ready.complete(c);
              },
            ),
          ),
        ),
      ),
    ),
  );
  final InAppWebViewController controller = await ready.future.timeout(
    const Duration(seconds: 60),
  );
  await _wait(1000);
  await takePopupSample('popup_start', 0);

  for (int i = 0; i < 30; i++) {
    final String entries = _englishEntriesJson(4, 2);
    await controller.evaluateJavascript(
      source:
          '''
        (async function(){
          window.__audioDone = false;
          window.lookupEntries = $entries;
          window.kanjiResults = [];
          if (typeof renderPopup === 'function') renderPopup();
          if (typeof resolveCachedAudioUrl === 'function') {
            await resolveCachedAudioUrl('word_$i', 'word_$i', $i, 'word_$i');
          }
          window.__audioDone = true;
        })();
      ''',
    );
    for (int k = 0; k < 40; k++) {
      await _wait(30);
      await tester.pump();
      final Object? done = await controller.evaluateJavascript(
        source: 'window.__audioDone === true',
      );
      if (done == true) break;
    }
    if (i == 14) {
      final Object? cnt = await controller.evaluateJavascript(
        source:
            'typeof audioUrls !== "undefined" ? Object.keys(audioUrls).length : 0',
      );
      await takePopupSample('popup_15', (cnt as num?)?.toInt() ?? 0);
    }
  }
  final Object? cnt30 = await controller.evaluateJavascript(
    source:
        'typeof audioUrls !== "undefined" ? Object.keys(audioUrls).length : 0',
  );
  await takePopupSample('popup_30', (cnt30 as num?)?.toInt() ?? 0);

  nav.pop();
  await _wait(1200);
  await tester.pump();
  await takePopupSample('popup_after_close', 0);

  _logJson('memory', <String, Object?>{
    'video_cycles': videoSamples,
    'popup_audio_urls': popupSamples,
  });
}

// ============================================================================
// SCENARIO 6B: TAB SWITCHES & DETAIL OPEN
// ============================================================================
Future<void> _runTabsScenario(WidgetTester tester, AppModel appModel) async {
  final List<HomeTab> tabs = homeActiveTabs(appModel.moduleVisibility);
  final Map<String, List<FrameTiming>> perTab = <String, List<FrameTiming>>{};
  for (final HomeTab t in tabs) {
    perTab[t.name] = <FrameTiming>[];
  }

  // Round 0 = warmup; rounds 1..5 measured (NO timeline trace -> zero distortion)
  for (int round = 0; round < 6; round++) {
    for (final HomeTab tab in tabs) {
      final List<FrameTiming> timings = <FrameTiming>[];
      void collect(List<FrameTiming> b) => timings.addAll(b);
      if (round >= 1) SchedulerBinding.instance.addTimingsCallback(collect);
      homeShellTabNotifier.value = tab;
      await _wait(1100);
      await tester.pump();
      if (round >= 1) {
        SchedulerBinding.instance.removeTimingsCallback(collect);
        perTab[tab.name]!.addAll(timings);
      }
    }
  }

  final List<Map<String, dynamic>> tabRows = <Map<String, dynamic>>[];
  for (final HomeTab tab in tabs) {
    final Map<String, dynamic> s = _frameTimingSummary(perTab[tab.name]!);
    final Map<String, dynamic> tot = s['total'] as Map<String, dynamic>;
    tabRows.add(<String, dynamic>{
      'tab': tab.name,
      'frames': s['frames'],
      'total_p50_ms': tot['p50'],
      'total_p95_ms': tot['p95'],
      'total_p99_ms': tot['p99'],
      'jank_120hz_pct': s['jank_120hz_pct'],
      'jank_60hz_pct': s['jank_60hz_pct'],
    });
  }
  _logProof('[tabs] switched ${tabs.length} tabs x 5 measured rounds');

  // Detail page open timing (MusicLyricsPage / MangaSeriesPage / MediaCollectionDetailPage)
  final NavigatorState nav = tester.state<NavigatorState>(
    find.byType(Navigator).first,
  );
  final List<MediaItem> books = await ReaderFushiSource.instance.getBooksFromDb(
    appModel: appModel,
  );
  final MediaItem? manga = books
      .where(
        (MediaItem i) =>
            i.mediaSourceIdentifier == MangaFushiSource.kUniqueKey &&
            i.uniqueKey.isNotEmpty,
      )
      .firstOrNull;
  final List<FrameTiming> detailTimings = <FrameTiming>[];
  for (int r = 0; r < 4; r++) {
    final List<FrameTiming> runT = <FrameTiming>[];
    void collect(List<FrameTiming> b) => runT.addAll(b);
    if (r >= 1) SchedulerBinding.instance.addTimingsCallback(collect);
    unawaited(
      nav.push<void>(
        adaptivePageRoute<void>(
          context: nav.context,
          builder: (_) => manga != null
              ? MangaSeriesPage(
                  target: ShelfMangaSeriesTarget(manga.uniqueKey, item: manga),
                )
              : const MusicLyricsPage(),
        ),
      ),
    );
    await _wait(1600);
    nav.pop();
    await _wait(1000);
    if (r >= 1) {
      SchedulerBinding.instance.removeTimingsCallback(collect);
      detailTimings.addAll(runT);
    }
  }
  // Keep MediaCollectionDetailPage & loadCollectionEpisodeSlots referenced cleanly
  expect(MediaCollectionDetailPage, isNotNull);
  expect(loadCollectionEpisodeSlots, isNotNull);

  _logJson('tabs', <String, Object?>{
    'tab_switches': tabRows,
    'detail_open': _frameTimingSummary(detailTimings),
  });
}

// ============================================================================
// POPUP TAIL HELPERS
// ============================================================================
const String _popupTailInstrumentationJs = r'''
(function(){
  const P = window.__perf = {};
  const nativeRaf = window.requestAnimationFrame.bind(window);
  window.requestAnimationFrame = function(cb) {
    P.raf++;
    return nativeRaf(function(ts) { P.lastRaf = performance.now(); cb(ts); });
  };
  const origTail = window.scheduleRenderTail;
  if (origTail) {
    window.scheduleRenderTail = function(task) {
      return origTail(function() {
        const s = performance.now();
        try { task(); } finally { P.tailTasks++; P.tailTaskMs += performance.now() - s; }
      });
    };
  }
  const origMasonry = window.layoutMasonry;
  if (origMasonry) {
    window.layoutMasonry = function(bodies) {
      const s = performance.now();
      try { return origMasonry(bodies); } finally { P.masonryCalls++; P.masonryMs += performance.now() - s; }
    };
  }
  window.__fushiOnPopupPerf = function(payload) {
    if (payload.phase === 'complete' || payload.phase === 'error' || payload.phase === 'cancelled') {
      P.terminalAt = performance.now();
      P.completeMs = +(P.terminalAt - P.t0).toFixed(1);
    }
  };
  window.__perfBegin = function(entries, dictionaryStyles) {
    window.dictionaryStyles = dictionaryStyles || {};
    P.raf = 0; P.lastRaf = 0; P.tailTasks = 0; P.tailTaskMs = 0;
    P.masonryCalls = 0; P.masonryMs = 0;
    P.terminalAt = 0; P.completeMs = -1;
    window.lookupEntries = entries;
    window.kanjiResults = [];
    window.scrollTo(0, 0);
    P.t0 = performance.now();
    window.renderPopup();
  };
  window.__perfPoll = function() {
    if (!P.terminalAt) return '';
    const now = performance.now();
    const quietSince = Math.max(P.lastRaf, P.terminalAt);
    if (now - quietSince < 300) return '';
    return JSON.stringify({
      completeMs: P.completeMs,
      settleMs: +(quietSince - P.t0).toFixed(1),
      raf: P.raf,
      tailTasks: P.tailTasks,
      masonryMs: +P.masonryMs.toFixed(1),
    });
  };
})();
''';

String _dictStylesJson(int dicts) {
  final Map<String, String> styles = <String, String>{};
  for (int d = 0; d < dicts; d++) {
    styles['Dict $d'] =
        'ul[data-sc-content="glossary"] li { line-height: 1.4; }\n';
  }
  return jsonEncode(styles);
}

String _englishEntriesJson(int entries, int dicts) {
  final List<Map<String, Object?>> out = <Map<String, Object?>>[];
  for (int e = 0; e < entries; e++) {
    final List<Map<String, Object?>> glossaries = <Map<String, Object?>>[];
    for (int d = 0; d < dicts; d++) {
      final int lines = 1 + ((e * 7 + d * 3) % 5);
      final List<Object> items = <Object>[
        for (int i = 0; i < lines; i++)
          <String, Object>{
            'tag': 'li',
            'content': 'Definition $i for English benchmark entry=$e dict=$d.',
          },
      ];
      final Map<String, Object> structured = <String, Object>{
        'type': 'structured-content',
        'content': <Object>[
          <String, Object>{'tag': 'ul', 'content': items},
        ],
      };
      glossaries.add(<String, Object?>{
        'dictionary': 'Dict $d',
        'content': jsonEncode(structured),
        'definitionTags': d.isEven ? 'n' : 'v',
        'termTags': '',
      });
    }
    out.add(<String, Object?>{
      'expression': 'word_$e',
      'reading': 'word_$e',
      'matched': 'word_$e',
      'deinflectionTrace': <Object>[],
      'frequencies': <Object>[],
      'pitches': <Object>[],
      'glossaries': glossaries,
    });
  }
  return jsonEncode(out);
}

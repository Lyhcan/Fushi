import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/ai_subtitles/ai_subtitle_keep_alive_bridge.dart';
import 'package:fushi/src/media/video/ai_subtitles/ai_subtitles_session_controller.dart';
import 'package:fushi/src/media/video/ai_subtitles/ai_video_source_adapter.dart';
import 'package:fushi/src/media/video/video_player_controller.dart';
import 'package:fushi_audio/fushi_audio.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles.dart';
import 'package:fushi_engine/media/video/ffmpeg_backend.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

class _FakeHttpClient extends http.BaseClient {
  _FakeHttpClient(this._handler);

  final Future<http.StreamedResponse> Function(
    http.BaseRequest request,
    int callIndex,
  )
  _handler;
  int calls = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    calls++;
    final int idx = calls;
    await request.finalize().toBytes();
    return _handler(request, idx);
  }
}

http.StreamedResponse _jsonResp(
  int status,
  Map<String, Object?> body, {
  Map<String, String> headers = const <String, String>{},
}) => http.StreamedResponse(
  Stream<List<int>>.value(utf8.encode(jsonEncode(body))),
  status,
  headers: <String, String>{'content-type': 'application/json', ...headers},
);

http.StreamedResponse _okTranscript(String text, {String lang = 'en'}) =>
    _jsonResp(200, <String, Object?>{
      'language': lang,
      'text': text,
      'segments': <Map<String, Object?>>[
        <String, Object?>{'start': 0.5, 'end': 4.5, 'text': text},
      ],
      'words': <Map<String, Object?>>[
        <String, Object?>{'start': 0.5, 'end': 2.0, 'word': text},
        <String, Object?>{'start': 2.2, 'end': 4.5, 'word': 'tail'},
      ],
    });

class _FakeFfmpegBackend implements FfmpegBackend {
  _FakeFfmpegBackend({this.onRun});

  final Future<void> Function(List<String> args)? onRun;
  int extractCalls = 0;

  @override
  Future<FfmpegRunResult> run(List<String> args, Duration timeout) async {
    extractCalls++;
    await onRun?.call(args);
    final String outPath = args.last;
    final File out = File(outPath);
    await out.parent.create(recursive: true);
    await out.writeAsBytes(<int>[1, 2, 3, 4]);
    return const FfmpegRunResult(returnCode: 0, output: '');
  }

  @override
  Future<FfmpegRunResult> runProbe(List<String> args, Duration timeout) =>
      throw UnimplementedError();

  @override
  Future<FfmpegRunResult> runQuery(List<String> args, Duration timeout) =>
      throw UnimplementedError();
}

class _FakeKeepAlive implements AiSubtitleKeepAliveBridge {
  int startCount = 0;
  int stopCount = 0;
  VoidCallback? _onCancel;

  @override
  void attachCancellationToken(
    AiCancellationToken token, {
    VoidCallback? onTimeout,
  }) {
    _onCancel = token.cancel;
  }

  void triggerNotificationCancel() => _onCancel?.call();

  @override
  void bindCallbacks({
    VoidCallback? onCancelRequested,
    VoidCallback? onTimeout,
  }) {
    _onCancel = onCancelRequested;
  }

  @override
  void dispose() {}

  @override
  Future<void> startOrUpdate({
    required String title,
    required String text,
    int? percent,
    String cancelLabel = 'Cancel',
  }) async {
    startCount++;
  }

  @override
  Future<void> stop() async {
    stopCount++;
  }
}

class _FakeTimerEntry {
  _FakeTimerEntry(this.delay, this.cb);
  final Duration delay;
  final void Function() cb;
  bool cancelled = false;
}

class _FakeTimers {
  final List<_FakeTimerEntry> entries = <_FakeTimerEntry>[];

  AiSchedulerTimerCancel schedule(Duration delay, void Function() cb) {
    final _FakeTimerEntry e = _FakeTimerEntry(delay, cb);
    entries.add(e);
    return () => e.cancelled = true;
  }

  void fireDelay(Duration delay) {
    for (int i = entries.length - 1; i >= 0; i--) {
      final _FakeTimerEntry e = entries[i];
      if (!e.cancelled && e.delay == delay) {
        e.cancelled = true;
        e.cb();
        return;
      }
    }
  }
}

AudioCue _cue(int i, int startMs, int endMs, String text) => AudioCue()
  ..bookKey = 'test'
  ..chapterHref = 'ai'
  ..sentenceIndex = i
  ..textFragmentId = ''
  ..text = text
  ..startMs = startMs
  ..endMs = endMs
  ..audioFileIndex = 0;

AiVideoAudioSource _source({
  String canonicalId = 'local:ep01.mkv|sz:1000',
  String audioTrackKey = 'idx:0|lang:en|title:|codec:aac',
  double durationSec = 180.0,
}) => AiVideoAudioSource(
  identity: AiVideoStableIdentity(
    sourceKind: AiVideoSourceKind.local,
    canonicalId: canonicalId,
    audioTrackKey: audioTrackKey,
    displayLabel: 'Episode 01',
  ),
  sourceKind: AiVideoSourceKind.local,
  isLive: false,
  durationSec: durationSec,
  isHls: false,
  isDash: false,
  isAndroidContentUri: false,
  primaryUrl: '/tmp/ep01.mkv',
  audioStreamIndex: 0,
  audioStreamCount: 2,
  inputLease: (_) async => AiResolvedFfmpegInput(inputPath: '/tmp/ep01.mkv'),
);

Map<AiSubtitleProvider, List<AiProviderKeyEntry>>
_keyPools() => <AiSubtitleProvider, List<AiProviderKeyEntry>>{
  AiSubtitleProvider.groq: const <AiProviderKeyEntry>[
    AiProviderKeyEntry(id: 'k1', label: 'Groq #1', apiKey: 'gsk_secret_one'),
    AiProviderKeyEntry(id: 'k2', label: 'Groq #2', apiKey: 'gsk_secret_two'),
  ],
  AiSubtitleProvider.cloudflare: const <AiProviderKeyEntry>[
    AiProviderKeyEntry(
      id: 'cf1',
      label: 'CF #1',
      apiKey: 'cf_secret_key',
      accountId: 'acc-12345678',
    ),
  ],
};

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('fushi_ai_sess_test_');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  group('VideoPlayerController atomic progressive cues (zero flicker)', () {
    test(
      'updateProgressivePrimaryCues never exposes null currentCue and preserves epoch/delay/loop',
      () {
        final VideoPlayerController controller = VideoPlayerController();
        addTearDown(controller.dispose);
        controller.debugSetPositionForTesting(2000);
        controller.debugSetDelayMsForTesting(500, positionMs: 2000);
        controller.setLoopCurrentCue(true);
        controller.setCues(<AudioCue>[_cue(0, 1000, 4000, 'Initial')]);
        final int initialEpoch = controller.cueSourceEpoch;
        controller.debugSetPositionForTesting(2000);

        bool sawBlankFrame = false;
        controller.addListener(() {
          if (controller.currentCue == null) sawBlankFrame = true;
        });

        controller.updateProgressivePrimaryCues(<AudioCue>[
          _cue(0, 1000, 4000, 'Initial'),
          _cue(1, 5000, 8000, 'Next chunk'),
        ]);

        expect(sawBlankFrame, isFalse);
        expect(controller.currentCue?.text, 'Initial');
        expect(controller.cueSourceEpoch, initialEpoch);
        expect(controller.delayMs, 500);
        expect(controller.loopCurrentCue, isTrue);
      },
    );

    test(
      'updateProgressiveSecondaryCues keeps active secondary cue without flicker and preserves secondaryDelayMs',
      () {
        final VideoPlayerController controller = VideoPlayerController();
        addTearDown(controller.dispose);
        controller.debugSetPositionForTesting(2500);
        controller.setSecondaryDelayMs(200);
        controller.setSecondaryCues(<AudioCue>[_cue(0, 1000, 4000, 'Sec A')]);

        bool sawEmptySecondary = false;
        controller.addListener(() {
          if (controller.secondaryActiveCues.isEmpty) sawEmptySecondary = true;
        });

        controller.updateProgressiveSecondaryCues(<AudioCue>[
          _cue(0, 1000, 4000, 'Sec A'),
          _cue(1, 5000, 8000, 'Sec B'),
        ]);

        expect(sawEmptySecondary, isFalse);
        expect(controller.secondaryActiveCues.single.text, 'Sec A');
        expect(controller.secondaryDelayMs, 200);
      },
    );
  });

  group('AiSubtitlesSessionController orchestration', () {
    test(
      'failover mid-video saves to same partial cache, exposes redacted telemetry, and promotes at 100%',
      () async {
        final VideoPlayerController player = VideoPlayerController();
        addTearDown(player.dispose);
        player.debugSetPositionForTesting(1000);

        final _FakeKeepAlive keepAlive = _FakeKeepAlive();
        final _FakeFfmpegBackend ffmpeg = _FakeFfmpegBackend();
        final AiSubtitleCacheStore store = AiSubtitleCacheStore(
          rootDir: Directory(p.join(tempDir.path, 'cache')),
        );

        final _FakeHttpClient fakeHttp = _FakeHttpClient((
          http.BaseRequest req,
          int callIndex,
        ) async {
          // Call 1 succeeds with Groq #1; call 2 hits 429 on Groq #1 -> switches to Groq #2.
          if (callIndex == 1) return _okTranscript('ChunkZero');
          if (callIndex == 2) {
            return _jsonResp(
              429,
              <String, Object?>{
                'error': <String, Object?>{'message': 'try again in 60s'},
              },
              headers: const <String, String>{'retry-after': '60'},
            );
          }
          return _okTranscript('ChunkOne');
        });

        final AiSubtitlesSessionController session =
            AiSubtitlesSessionController(
              playerSink: VideoPlayerAiSubtitleSink(player),
              cacheStore: store,
              extractor: AiAudioChunkExtractor(backend: ffmpeg),
              keepAlive: keepAlive,
              tempDirFactory: () => Directory(p.join(tempDir.path, 'work')),
              routerFactory:
                  ({
                    required AiSubtitlesConfig config,
                    required Map<AiSubtitleProvider, List<AiProviderKeyEntry>>
                    keyPools,
                    String? customBaseUrl,
                    void Function(AiRouteEvent event)? onRouteEvent,
                  }) => AiSubtitleRouteRouter(
                    config: config,
                    keyPools: keyPools,
                    customBaseUrl: customBaseUrl,
                    client: AiSubtitleProviderClient(httpClient: fakeHttp),
                    onRouteEvent: onRouteEvent,
                  ),
            );
        addTearDown(session.dispose);

        final AiVideoAudioSource src = _source(durationSec: 120.0);
        await session.attachMedia(
          source: src,
          identity: buildCacheMediaIdentityFromSource(src),
          config: const AiSubtitlesConfig(
            provider: AiSubtitleProvider.groq,
            fallbackProviders: <AiSubtitleProvider>[
              AiSubtitleProvider.cloudflare,
            ],
            deliveryMode: AiSubtitleDeliveryMode.playbackWindow,
            chunkSeconds: 60,
            windowBackSeconds: 60,
            windowAheadSeconds: 180,
            cueBreakMode: AiSubtitleCueBreakMode.provider,
          ),
          keyPools: _keyPools(),
        );

        await session.generate();

        expect(session.phase, AiSubtitleSessionPhase.completed);
        // 120s with 60s chunks and 1.5s overlap = 3 deterministic cells:
        // [0..60], [58.5..118.5], [117..120].
        expect(session.completedChunks, 3);
        expect(session.percent, 100);
        expect(session.activeKeyLabel, 'Groq #2');
        expect(session.lastRouteEvent, isNotNull);
        expect(
          session.lastRouteEvent!.message,
          isNot(contains('gsk_secret_one')),
        );
        expect(store.readComplete(session.activeCacheKey!), isNotNull);
        expect(store.readPartial(session.activeCacheKey!), isNull);
        expect(keepAlive.stopCount, greaterThan(0));
      },
    );

    test(
      'defers visual push while lookup overlay is active and flushes when closed',
      () async {
        final VideoPlayerController player = VideoPlayerController();
        addTearDown(player.dispose);
        final ValueNotifier<bool> lookupOpen = ValueNotifier<bool>(true);
        addTearDown(lookupOpen.dispose);

        final AiSubtitleCacheStore store = AiSubtitleCacheStore(
          rootDir: Directory(p.join(tempDir.path, 'cache_lookup')),
        );
        final AiSubtitlesSessionController session =
            AiSubtitlesSessionController(
              playerSink: VideoPlayerAiSubtitleSink(player),
              cacheStore: store,
              extractor: AiAudioChunkExtractor(backend: _FakeFfmpegBackend()),
              keepAlive: _FakeKeepAlive(),
              lookupOverlayActive: lookupOpen,
              tempDirFactory: () =>
                  Directory(p.join(tempDir.path, 'work_lookup')),
              routerFactory:
                  ({
                    required AiSubtitlesConfig config,
                    required Map<AiSubtitleProvider, List<AiProviderKeyEntry>>
                    keyPools,
                    String? customBaseUrl,
                    void Function(AiRouteEvent event)? onRouteEvent,
                  }) => AiSubtitleRouteRouter(
                    config: config,
                    keyPools: keyPools,
                    client: AiSubtitleProviderClient(
                      httpClient: _FakeHttpClient(
                        (_, __) async => _okTranscript('DeferredLine'),
                      ),
                    ),
                    onRouteEvent: onRouteEvent,
                  ),
            );
        addTearDown(session.dispose);

        final AiVideoAudioSource src = _source(durationSec: 60.0);
        await session.attachMedia(
          source: src,
          identity: buildCacheMediaIdentityFromSource(src),
          config: const AiSubtitlesConfig(chunkSeconds: 60),
          keyPools: _keyPools(),
        );
        await session.generate();

        // Lookup overlay is open -> cues must NOT be swapped yet.
        expect(player.cues, isEmpty);
        expect(session.hasDeferredVisualUpdate, isTrue);

        // Closing lookup flushes immediately.
        lookupOpen.value = false;
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        expect(player.cues, isNotEmpty);
        expect(player.cues.first.text, contains('DeferredLine'));
      },
    );

    test(
      'live updateConfig reformats for free and switches deliveryMode keeping completed chunks',
      () async {
        final VideoPlayerController player = VideoPlayerController();
        addTearDown(player.dispose);
        final _FakeHttpClient fakeHttp = _FakeHttpClient(
          (_, __) async => _okTranscript('WordOne'),
        );
        final _FakeTimers timers = _FakeTimers();
        final _FakeKeepAlive keepAlive = _FakeKeepAlive();

        final AiSubtitleCacheStore store = AiSubtitleCacheStore(
          rootDir: Directory(p.join(tempDir.path, 'cache_live')),
        );
        final AiSubtitlesSessionController session =
            AiSubtitlesSessionController(
              playerSink: VideoPlayerAiSubtitleSink(player),
              cacheStore: store,
              extractor: AiAudioChunkExtractor(backend: _FakeFfmpegBackend()),
              keepAlive: keepAlive,
              timerFactory: timers.schedule,
              tempDirFactory: () =>
                  Directory(p.join(tempDir.path, 'work_live')),
              routerFactory:
                  ({
                    required AiSubtitlesConfig config,
                    required Map<AiSubtitleProvider, List<AiProviderKeyEntry>>
                    keyPools,
                    String? customBaseUrl,
                    void Function(AiRouteEvent event)? onRouteEvent,
                  }) => AiSubtitleRouteRouter(
                    config: config,
                    keyPools: keyPools,
                    client: AiSubtitleProviderClient(httpClient: fakeHttp),
                    onRouteEvent: onRouteEvent,
                  ),
            );
        addTearDown(session.dispose);

        final AiVideoAudioSource src = _source(durationSec: 60.0);
        await session.attachMedia(
          source: src,
          identity: buildCacheMediaIdentityFromSource(src),
          config: const AiSubtitlesConfig(
            chunkSeconds: 60,
            cueBreakMode: AiSubtitleCueBreakMode.provider,
            deliveryMode: AiSubtitleDeliveryMode.playbackWindow,
          ),
          keyPools: _keyPools(),
        );
        await session.generate();
        final int callsAfterGen = fakeHttp.calls;

        // Free re-format via updateConfig triggers zero extra API calls.
        session.updateConfig(
          session.config.copyWith(
            cueBreakMode: AiSubtitleCueBreakMode.words,
            wordsPerLine: 1,
            maxLineLength: 0,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(fakeHttp.calls, callsAfterGen);
        expect(session.activeFormattedCues.length, 2);
        expect(session.exportSrt(), contains('WordOne'));
        expect(session.exportVtt(), startsWith('WEBVTT\n\n'));
      },
    );

    test(
      'notification cancel stops job and dispose is synchronous non-blocking',
      () async {
        final VideoPlayerController player = VideoPlayerController();
        addTearDown(player.dispose);
        final _FakeKeepAlive keepAlive = _FakeKeepAlive();
        final Completer<void> started = Completer<void>();

        final AiSubtitlesSessionController session =
            AiSubtitlesSessionController(
              playerSink: VideoPlayerAiSubtitleSink(player),
              cacheStore: AiSubtitleCacheStore(
                rootDir: Directory(p.join(tempDir.path, 'cache_cancel')),
              ),
              extractor: AiAudioChunkExtractor(
                backend: _FakeFfmpegBackend(
                  onRun: (_) async {
                    if (!started.isCompleted) started.complete();
                    await Future<void>.delayed(const Duration(seconds: 5));
                  },
                ),
              ),
              keepAlive: keepAlive,
              tempDirFactory: () =>
                  Directory(p.join(tempDir.path, 'work_cancel')),
              routerFactory:
                  ({
                    required AiSubtitlesConfig config,
                    required Map<AiSubtitleProvider, List<AiProviderKeyEntry>>
                    keyPools,
                    String? customBaseUrl,
                    void Function(AiRouteEvent event)? onRouteEvent,
                  }) => AiSubtitleRouteRouter(
                    config: config,
                    keyPools: keyPools,
                    client: AiSubtitleProviderClient(
                      httpClient: _FakeHttpClient(
                        (_, __) async => _okTranscript('never'),
                      ),
                    ),
                    onRouteEvent: onRouteEvent,
                  ),
            );

        final AiVideoAudioSource src = _source(durationSec: 120.0);
        await session.attachMedia(
          source: src,
          identity: buildCacheMediaIdentityFromSource(src),
          config: const AiSubtitlesConfig(chunkSeconds: 60),
          keyPools: _keyPools(),
        );
        final Future<void> gen = session.generate();
        await started.future;
        keepAlive.triggerNotificationCancel();
        await gen;
        expect(session.phase, AiSubtitleSessionPhase.cancelled);
        session.dispose();
      },
    );

    test(
      'live Playback Window -> Progressive switch mid-job and Groq -> Cloudflare fallback keep completed cells',
      () async {
        final VideoPlayerController player = VideoPlayerController();
        addTearDown(player.dispose);
        player.debugSetPositionForTesting(1000);

        final _FakeKeepAlive keepAlive = _FakeKeepAlive();
        final Completer<void> cell1InExtract = Completer<void>();
        final Completer<void> allowCell1Finish = Completer<void>();
        int extractSeq = 0;
        final _FakeFfmpegBackend sequencedFfmpeg = _FakeFfmpegBackend(
          onRun: (_) async {
            extractSeq++;
            if (extractSeq == 2) {
              if (!cell1InExtract.isCompleted) cell1InExtract.complete();
              await allowCell1Finish.future;
            }
          },
        );

        int callCount = 0;
        final _FakeHttpClient fakeHttp = _FakeHttpClient((
          http.BaseRequest req,
          int _,
        ) async {
          callCount++;
          // First chunk succeeds on Groq.
          if (callCount == 1) return _okTranscript('CellZeroGroq');
          // Remaining Groq attempts return 401 -> router falls back to Cloudflare.
          if (req.url.host.contains('groq.com')) {
            return _jsonResp(401, <String, Object?>{
              'error': <String, Object?>{'message': 'Invalid key'},
            });
          }
          return _okTranscript('FallbackCloudflare');
        });

        final AiSubtitleCacheStore store = AiSubtitleCacheStore(
          rootDir: Directory(p.join(tempDir.path, 'cache_switch_fb')),
        );
        final AiSubtitlesSessionController session =
            AiSubtitlesSessionController(
              playerSink: VideoPlayerAiSubtitleSink(player),
              cacheStore: store,
              extractor: AiAudioChunkExtractor(backend: sequencedFfmpeg),
              keepAlive: keepAlive,
              tempDirFactory: () =>
                  Directory(p.join(tempDir.path, 'work_switch_fb')),
              routerFactory:
                  ({
                    required AiSubtitlesConfig config,
                    required Map<AiSubtitleProvider, List<AiProviderKeyEntry>>
                    keyPools,
                    String? customBaseUrl,
                    void Function(AiRouteEvent event)? onRouteEvent,
                  }) => AiSubtitleRouteRouter(
                    config: config,
                    keyPools: keyPools,
                    customBaseUrl: customBaseUrl,
                    client: AiSubtitleProviderClient(httpClient: fakeHttp),
                    onRouteEvent: onRouteEvent,
                  ),
            );
        addTearDown(session.dispose);

        final AiVideoAudioSource src = _source(durationSec: 180.0);
        await session.attachMedia(
          source: src,
          identity: buildCacheMediaIdentityFromSource(src),
          config: const AiSubtitlesConfig(
            provider: AiSubtitleProvider.groq,
            fallbackProviders: <AiSubtitleProvider>[
              AiSubtitleProvider.cloudflare,
            ],
            deliveryMode: AiSubtitleDeliveryMode.playbackWindow,
            chunkSeconds: 60,
            windowBackSeconds: 60,
            windowAheadSeconds: 60,
          ),
          keyPools: _keyPools(),
        );

        final Future<void> gen = session.generate();
        await cell1InExtract.future;

        // Switch live from playbackWindow -> progressive while cell 0 is already done.
        session.updateConfig(
          session.config.copyWith(
            deliveryMode: AiSubtitleDeliveryMode.progressive,
          ),
        );
        allowCell1Finish.complete();
        await gen;

        expect(session.phase, AiSubtitleSessionPhase.completed);
        // 180s with 60s chunks and 1.5s overlap = 4 cells:
        // [0..60], [58.5..118.5], [117..177], [175.5..180].
        expect(session.completedChunks, 4);
        // Cell 0 must NOT be re-extracted after live mode switch.
        expect(sequencedFfmpeg.extractCalls, 4);
        expect(session.activeProvider, AiSubtitleProvider.cloudflare);
        expect(session.activeKeyLabel, 'CF #1');
        expect(store.readComplete(session.activeCacheKey!), isNotNull);
        expect(store.readPartial(session.activeCacheKey!), isNull);
      },
    );

    test(
      'regenerate cancel preserves intact complete cache and restores it, and user track focus is respected',
      () async {
        final VideoPlayerController player = VideoPlayerController();
        addTearDown(player.dispose);
        player.debugSetPositionForTesting(1000);

        final AiSubtitleCacheStore store = AiSubtitleCacheStore(
          rootDir: Directory(p.join(tempDir.path, 'cache_regen')),
        );
        final AiVideoAudioSource src = _source(durationSec: 120.0);
        final AiSubtitleCacheMediaIdentity identity =
            buildCacheMediaIdentityFromSource(src);
        const AiSubtitlesConfig cfg = AiSubtitlesConfig(
          provider: AiSubtitleProvider.groq,
          deliveryMode: AiSubtitleDeliveryMode.progressive,
          chunkSeconds: 60,
        );
        final String key = AiSubtitleCacheDescriptor.fromConfig(
          config: cfg,
          identity: identity,
        ).computeCacheKey();

        // Seed an intact complete cache entry.
        store.writeComplete(
          AiCompleteCacheRecord(
            key: key,
            meta: AiCacheEntryMeta.fromIdentity(
              identity: identity,
              sourceLanguage: 'auto',
              detectedLanguage: 'en',
              provider: 'groq',
              model: cfg.modelFor(AiSubtitleProvider.groq),
              updatedAtMs: 1000,
            ),
            totalChunks: 3,
            durationSec: 120.0,
            transcript: const AiMergedTranscript(
              text: 'OriginalComplete',
              language: 'en',
              segments: <AiTranscriptSegment>[
                AiTranscriptSegment(
                  text: 'OriginalComplete',
                  startSec: 0.5,
                  endSec: 4.0,
                ),
              ],
              words: <AiTimedWord>[
                AiTimedWord(
                  text: 'OriginalComplete',
                  startSec: 0.5,
                  endSec: 4.0,
                ),
              ],
            ),
            updatedAtMs: 1000,
          ),
        );

        final Completer<void> secondStarted = Completer<void>();
        final Completer<void> releaseSecond = Completer<void>();
        int extractSeq = 0;
        final _FakeFfmpegBackend ffmpeg = _FakeFfmpegBackend(
          onRun: (_) async {
            extractSeq++;
            if (extractSeq == 2) {
              if (!secondStarted.isCompleted) secondStarted.complete();
              await releaseSecond.future;
            }
          },
        );

        final AiSubtitlesSessionController session =
            AiSubtitlesSessionController(
              playerSink: VideoPlayerAiSubtitleSink(player),
              cacheStore: store,
              extractor: AiAudioChunkExtractor(backend: ffmpeg),
              keepAlive: _FakeKeepAlive(),
              tempDirFactory: () =>
                  Directory(p.join(tempDir.path, 'work_regen')),
              routerFactory:
                  ({
                    required AiSubtitlesConfig config,
                    required Map<AiSubtitleProvider, List<AiProviderKeyEntry>>
                    keyPools,
                    String? customBaseUrl,
                    void Function(AiRouteEvent event)? onRouteEvent,
                  }) => AiSubtitleRouteRouter(
                    config: config,
                    keyPools: keyPools,
                    client: AiSubtitleProviderClient(
                      httpClient: _FakeHttpClient(
                        (_, __) async => _okTranscript('RegenDraft'),
                      ),
                    ),
                    onRouteEvent: onRouteEvent,
                  ),
            );
        addTearDown(session.dispose);

        await session.attachMedia(
          source: src,
          identity: identity,
          config: cfg,
          keyPools: _keyPools(),
        );
        await Future<void>.delayed(Duration.zero);
        expect(player.cues.single.text, 'OriginalComplete');

        final Future<void> regenFuture = session.regenerate();
        await secondStarted.future;
        // Cancel mid-regenerate after chunk 0 wrote .regen.json.
        session.cancel();
        releaseSecond.complete();
        await regenFuture;
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);

        expect(store.readPartial(key, regen: true), isNull);
        expect(store.readComplete(key)!.transcript.text, 'OriginalComplete');
        expect(player.cues.single.text, 'OriginalComplete');

        // User moves AI track to secondary -> reformatFree must update ONLY secondary.
        session.onUserTrackSlotChanged(AiSubtitleTrackSlot.secondary);
        final int primaryCountBefore = player.cues.length;
        session.reformatFree(
          cueBreakMode: AiSubtitleCueBreakMode.words,
          wordsPerLine: 1,
          maxLineLength: 0,
        );
        await Future<void>.delayed(Duration.zero);
        expect(player.cues.length, primaryCountBefore);
        expect(player.secondaryCues, isNotEmpty);

        // User turns AI track off -> reformatFree must not steal focus back.
        player.setCues(const <AudioCue>[]);
        player.clearSecondaryCues();
        session.onUserTrackSlotChanged(AiSubtitleTrackSlot.none);
        session.reformatFree(maxLineLength: 0);
        await Future<void>.delayed(Duration.zero);
        expect(player.cues, isEmpty);
        expect(player.secondaryCues, isEmpty);
      },
    );

    test(
      '15s pause suspension stops keep-alive while letting in-flight HTTP chunk finish and persist',
      () async {
        final VideoPlayerController player = VideoPlayerController();
        addTearDown(player.dispose);
        final _FakeKeepAlive keepAlive = _FakeKeepAlive();
        final _FakeTimers timers = _FakeTimers();
        final Completer<void> httpStarted = Completer<void>();
        final Completer<void> releaseHttp = Completer<void>();
        final _FakeFfmpegBackend ffmpeg = _FakeFfmpegBackend();

        final AiSubtitleCacheStore store = AiSubtitleCacheStore(
          rootDir: Directory(p.join(tempDir.path, 'cache_pause')),
        );
        final AiSubtitlesSessionController session =
            AiSubtitlesSessionController(
              playerSink: VideoPlayerAiSubtitleSink(player),
              cacheStore: store,
              extractor: AiAudioChunkExtractor(backend: ffmpeg),
              keepAlive: keepAlive,
              timerFactory: timers.schedule,
              tempDirFactory: () =>
                  Directory(p.join(tempDir.path, 'work_pause')),
              routerFactory:
                  ({
                    required AiSubtitlesConfig config,
                    required Map<AiSubtitleProvider, List<AiProviderKeyEntry>>
                    keyPools,
                    String? customBaseUrl,
                    void Function(AiRouteEvent event)? onRouteEvent,
                  }) => AiSubtitleRouteRouter(
                    config: config,
                    keyPools: keyPools,
                    client: AiSubtitleProviderClient(
                      httpClient: _FakeHttpClient((_, __) async {
                        if (!httpStarted.isCompleted) httpStarted.complete();
                        await releaseHttp.future;
                        return _okTranscript('FinishedDuringSuspend');
                      }),
                    ),
                    onRouteEvent: onRouteEvent,
                  ),
            );
        addTearDown(session.dispose);

        final AiVideoAudioSource src = _source(durationSec: 180.0);
        await session.attachMedia(
          source: src,
          identity: buildCacheMediaIdentityFromSource(src),
          config: const AiSubtitlesConfig(
            deliveryMode: AiSubtitleDeliveryMode.playbackWindow,
            chunkSeconds: 60,
            windowBackSeconds: 60,
            windowAheadSeconds: 180,
          ),
          keyPools: _keyPools(),
        );
        final Future<void> gen = session.generate();
        await httpStarted.future;

        session.onPlaybackStateChanged(isPlaying: false);
        final int stopBefore = keepAlive.stopCount;
        timers.fireDelay(kAiDefaultPauseSuspendDelay);
        expect(session.isSuspendedByPause, isTrue);
        expect(keepAlive.stopCount, greaterThan(stopBefore));

        // Let the already in-flight chunk finish; it must persist without starting chunk 1.
        releaseHttp.complete();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(session.completedChunks, 1);
        expect(ffmpeg.extractCalls, 1);
        expect(
          store.readPartial(session.activeCacheKey!)?.completedParts.length,
          1,
        );

        // Cancel parked session cleanly.
        session.cancel();
        await gen;
        expect(session.phase, AiSubtitleSessionPhase.cancelled);
      },
    );

    test(
      'onAudioTrackChanged cancels active job, preserves previous track partial cache, and switches cleanly',
      () async {
        final VideoPlayerController player = VideoPlayerController();
        addTearDown(player.dispose);
        final Completer<void> secondStarted = Completer<void>();
        final Completer<void> releaseSecond = Completer<void>();
        int extractSeq = 0;
        final _FakeFfmpegBackend ffmpeg = _FakeFfmpegBackend(
          onRun: (_) async {
            extractSeq++;
            if (extractSeq == 2) {
              if (!secondStarted.isCompleted) secondStarted.complete();
              await releaseSecond.future;
            }
          },
        );
        final AiSubtitleCacheStore store = AiSubtitleCacheStore(
          rootDir: Directory(p.join(tempDir.path, 'cache_aid')),
        );
        final AiSubtitlesSessionController session =
            AiSubtitlesSessionController(
              playerSink: VideoPlayerAiSubtitleSink(player),
              cacheStore: store,
              extractor: AiAudioChunkExtractor(backend: ffmpeg),
              keepAlive: _FakeKeepAlive(),
              tempDirFactory: () => Directory(p.join(tempDir.path, 'work_aid')),
              routerFactory:
                  ({
                    required AiSubtitlesConfig config,
                    required Map<AiSubtitleProvider, List<AiProviderKeyEntry>>
                    keyPools,
                    String? customBaseUrl,
                    void Function(AiRouteEvent event)? onRouteEvent,
                  }) => AiSubtitleRouteRouter(
                    config: config,
                    keyPools: keyPools,
                    client: AiSubtitleProviderClient(
                      httpClient: _FakeHttpClient(
                        (_, __) async => _okTranscript('TrackZeroChunk'),
                      ),
                    ),
                    onRouteEvent: onRouteEvent,
                  ),
            );
        addTearDown(session.dispose);

        final AiVideoAudioSource srcJa = _source(
          audioTrackKey: 'idx:0|lang:ja|title:|codec:aac',
          durationSec: 180.0,
        );
        await session.attachMedia(
          source: srcJa,
          identity: buildCacheMediaIdentityFromSource(srcJa),
          config: const AiSubtitlesConfig(chunkSeconds: 60),
          keyPools: _keyPools(),
        );
        final String prevKey = session.activeCacheKey!;
        final Future<void> gen = session.generate();
        await secondStarted.future;

        final AiVideoAudioSource srcEn = _source(
          audioTrackKey: 'idx:1|lang:en|title:|codec:aac',
          durationSec: 180.0,
        );
        await session.onAudioTrackChanged(
          nextSource: srcEn,
          nextIdentity: buildCacheMediaIdentityFromSource(srcEn),
        );
        releaseSecond.complete();
        await gen;

        expect(store.readPartial(prevKey)?.completedParts.length, 1);
        expect(session.activeCacheKey, isNot(prevKey));
        expect(session.completedChunks, 0);
        expect(session.phase, AiSubtitleSessionPhase.idle);
      },
    );
  });
}

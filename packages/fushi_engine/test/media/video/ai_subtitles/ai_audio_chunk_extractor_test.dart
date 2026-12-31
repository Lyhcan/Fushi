import 'dart:async';
import 'dart:io';

import 'package:fushi_engine/media/video/ai_subtitles/ai_audio_chunk_extractor.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_config.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_rate_limit.dart';
import 'package:fushi_engine/media/video/ffmpeg_backend.dart';
import 'package:fushi_engine/media/video/ffmpeg_watched_run.dart';
import 'package:test/test.dart';

typedef _FakeHandler =
    Future<FfmpegRunResult> Function(List<String> args, FfmpegWatch? watch);

final class _FakeWatchedBackend implements FfmpegBackend, FfmpegWatchedRunner {
  _FakeWatchedBackend(this.handler);

  final _FakeHandler handler;
  final List<List<String>> calls = <List<String>>[];
  final List<FfmpegWatch> watches = <FfmpegWatch>[];

  @override
  Future<FfmpegRunResult> runWatched(List<String> args, FfmpegWatch watch) {
    calls.add(List<String>.unmodifiable(args));
    watches.add(watch);
    return handler(args, watch);
  }

  @override
  Future<FfmpegRunResult> run(List<String> args, Duration timeout) {
    calls.add(List<String>.unmodifiable(args));
    return handler(args, null);
  }

  @override
  Future<FfmpegRunResult> runProbe(List<String> args, Duration timeout) =>
      throw UnimplementedError();

  @override
  Future<FfmpegRunResult> runQuery(List<String> args, Duration timeout) =>
      throw UnimplementedError();
}

final class _FakeUnwatchedBackend implements FfmpegBackend {
  _FakeUnwatchedBackend(this.handler);

  final Future<FfmpegRunResult> Function(List<String> args) handler;
  final List<List<String>> calls = <List<String>>[];

  @override
  Future<FfmpegRunResult> run(List<String> args, Duration timeout) {
    calls.add(List<String>.unmodifiable(args));
    return handler(args);
  }

  @override
  Future<FfmpegRunResult> runProbe(List<String> args, Duration timeout) =>
      throw UnimplementedError();

  @override
  Future<FfmpegRunResult> runQuery(List<String> args, Duration timeout) =>
      throw UnimplementedError();
}

void _writeBytes(String path, int length) {
  File(path)
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(List<int>.filled(length, 1));
}

FfmpegRunResult _okResult() => const FfmpegRunResult(
  returnCode: 0,
  output: '',
  executable: 'fake-ffmpeg',
  attemptedExecutables: <String>['fake-ffmpeg'],
);

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('fushi_ai_audio_ext_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('validateAiAudioSourceDuration', () {
    test('rejects live streams regardless of duration', () {
      expect(
        () => validateAiAudioSourceDuration(isLive: true, durationSec: 600),
        throwsA(
          isA<AiAudioExtractionException>().having(
            (e) => e.kind,
            'kind',
            AiAudioExtractionFailureKind.liveStreamUnsupported,
          ),
        ),
      );
    });

    test('rejects null, NaN, infinite, zero, and negative durations', () {
      for (final double? bad in <double?>[
        null,
        double.nan,
        double.infinity,
        double.negativeInfinity,
        0,
        -12.5,
      ]) {
        expect(
          () => validateAiAudioSourceDuration(isLive: false, durationSec: bad),
          throwsA(
            isA<AiAudioExtractionException>().having(
              (e) => e.kind,
              'kind',
              AiAudioExtractionFailureKind.invalidDuration,
            ),
          ),
          reason: 'durationSec=$bad should fail',
        );
      }
    });

    test('rejects durations above 48h and accepts exactly 48h', () {
      expect(
        () => validateAiAudioSourceDuration(
          isLive: false,
          durationSec: kAiAudioMaxSourceDurationSec,
        ),
        returnsNormally,
      );
      expect(
        () => validateAiAudioSourceDuration(
          isLive: false,
          durationSec: kAiAudioMaxSourceDurationSec + 0.1,
        ),
        throwsA(
          isA<AiAudioExtractionException>().having(
            (e) => e.kind,
            'kind',
            AiAudioExtractionFailureKind.durationExceedsLimit,
          ),
        ),
      );
    });
  });

  group('computeTwoStageSeek', () {
    test('handles startSec == 0, < 15, == 15, >= 15, and forceSequential', () {
      expect(
        computeTwoStageSeek(0),
        const AiTwoStageSeek(preSeekSec: 0, fineTrimSec: 0),
      );
      expect(
        computeTwoStageSeek(-5),
        const AiTwoStageSeek(preSeekSec: 0, fineTrimSec: 0),
      );
      expect(
        computeTwoStageSeek(7.5),
        const AiTwoStageSeek(preSeekSec: 0, fineTrimSec: 7.5),
      );
      expect(
        computeTwoStageSeek(15.0),
        const AiTwoStageSeek(preSeekSec: 0, fineTrimSec: 15.0),
      );
      expect(
        computeTwoStageSeek(120.5),
        const AiTwoStageSeek(preSeekSec: 105.5, fineTrimSec: 15.0),
      );
      expect(
        computeTwoStageSeek(120.5, forceSequential: true),
        const AiTwoStageSeek(preSeekSec: 0, fineTrimSec: 120.5),
      );
    });
  });

  group('buildAiAudioChunkFfmpegArgs', () {
    test('builds m4a, flac, and wav args without libmp3lame or mp3', () {
      final Map<AiSubtitleEffectiveAudioFormat, List<String>> expected =
          <AiSubtitleEffectiveAudioFormat, List<String>>{
            AiSubtitleEffectiveAudioFormat.m4a: <String>[
              'aac',
              '64k',
              '16000',
              'ipod',
            ],
            AiSubtitleEffectiveAudioFormat.flac: <String>[
              'flac',
              's16',
              '16000',
            ],
            AiSubtitleEffectiveAudioFormat.wav: <String>[
              'pcm_s16le',
              '16000',
              'wav',
            ],
          };

      for (final entry in expected.entries) {
        final List<String> args = buildAiAudioChunkFfmpegArgs(
          inputPath: 'C:/video/sample.mkv',
          outputPath: 'C:/tmp/out.${entry.key.ext}',
          format: entry.key,
          seek: const AiTwoStageSeek(preSeekSec: 0, fineTrimSec: 0),
          durationSec: 60,
        );
        for (final String token in entry.value) {
          expect(args, contains(token), reason: 'format=${entry.key}');
        }
        expect(args, containsAllInOrder(<String>['-ac', '1']));
        expect(args, isNot(contains('libmp3lame')));
        expect(args, isNot(contains('mp3')));
        expect(args, isNot(contains('-ss')));
      }
    });

    test('places remote headers, reconnect flags, and pre-seek before -i and '
        'fine trim + map after -i', () {
      final List<String> args = buildAiAudioChunkFfmpegArgs(
        inputPath: 'https://cdn.example.com/movie.mkv',
        outputPath: 'C:/tmp/out.m4a',
        format: AiSubtitleEffectiveAudioFormat.m4a,
        seek: const AiTwoStageSeek(preSeekSec: 105, fineTrimSec: 15),
        durationSec: 120,
        httpHeaders: const <String, String>{
          'Referer': 'https://example.com/',
          'X-Test': 'ok',
        },
        audioStreamIndex: 1,
        audioStreamCount: 3,
      );

      final int inputIdx = args.indexOf('-i');
      expect(inputIdx, greaterThan(0));
      expect(args.indexOf('-reconnect'), lessThan(inputIdx));
      expect(args.indexOf('-referer'), lessThan(inputIdx));
      expect(args.indexOf('-headers'), lessThan(inputIdx));
      expect(args.indexOf('-ss'), lessThan(inputIdx));
      expect(args[args.indexOf('-ss') + 1], '105');

      final int fineTrimIdx = args.indexOf('-ss', inputIdx + 1);
      expect(fineTrimIdx, greaterThan(inputIdx));
      expect(args[fineTrimIdx + 1], '15');
      expect(args.indexOf('-t'), greaterThan(inputIdx));
      expect(args.indexOf('-map'), greaterThan(inputIdx));
      expect(args[args.indexOf('-map') + 1], '0:a:1?');
    });
  });

  group('AiAudioChunkExtractor', () {
    test(
      'falls back sequentially exactly once when pre-seek is unsupported',
      () async {
        final _FakeWatchedBackend backend = _FakeWatchedBackend((
          args,
          _,
        ) async {
          final int inputIdx = args.indexOf('-i');
          final int firstSs = args.indexOf('-ss');
          if (firstSs >= 0 && firstSs < inputIdx) {
            return const FfmpegRunResult(
              returnCode: 1,
              output:
                  'SeekUnsupportedBeforeOutput: HTTP error 416 Range Not Satisfiable',
              executable: 'fake-ffmpeg',
              attemptedExecutables: <String>['fake-ffmpeg'],
            );
          }
          _writeBytes(args.last, 1024);
          return _okResult();
        });

        final AiAudioChunkExtractor extractor = AiAudioChunkExtractor(
          backend: backend,
        );
        final List<ExtractedAiAudioChunk> chunks = await extractor.extractChunk(
          outputDirectory: tempDir.path,
          inputPath: 'https://cdn.example.com/no-range.mkv',
          startSec: 120,
          durationSec: 60,
          isLive: false,
          sourceDurationSec: 3600,
          format: AiSubtitleEffectiveAudioFormat.m4a,
        );

        expect(backend.calls.length, 2);
        // First call used pre-seek 105s before -i.
        expect(
          backend.calls[0].indexOf('-ss'),
          lessThan(backend.calls[0].indexOf('-i')),
        );
        // Second call used sequential seek (120s after -i only).
        final int inputIdx = backend.calls[1].indexOf('-i');
        expect(backend.calls[1].indexOf('-ss'), greaterThan(inputIdx));
        expect(backend.calls[1][backend.calls[1].indexOf('-ss') + 1], '120');
        expect(chunks, hasLength(1));
        expect(chunks.single.startSec, 120);
        expect(chunks.single.endSec, 180);
        expect(File(chunks.single.filePath).existsSync(), isTrue);
      },
    );

    test('does not loop when sequential fallback also fails', () async {
      final _FakeWatchedBackend backend = _FakeWatchedBackend(
        (_, _) async => const FfmpegRunResult(
          returnCode: 1,
          output: 'HTTP error 416 Range Not Satisfiable',
          executable: 'fake-ffmpeg',
          attemptedExecutables: <String>['fake-ffmpeg'],
        ),
      );
      final AiAudioChunkExtractor extractor = AiAudioChunkExtractor(
        backend: backend,
      );
      await expectLater(
        () => extractor.extractChunk(
          outputDirectory: tempDir.path,
          inputPath: 'https://cdn.example.com/broken.mkv',
          startSec: 90,
          durationSec: 30,
          isLive: false,
          sourceDurationSec: 600,
          format: AiSubtitleEffectiveAudioFormat.flac,
        ),
        throwsA(
          isA<AiAudioExtractionException>().having(
            (e) => e.kind,
            'kind',
            AiAudioExtractionFailureKind.ffmpegFailed,
          ),
        ),
      );
      expect(backend.calls.length, 2);
    });

    test('recursively binary-splits chunks over 90% of maxUploadMb with 1.5s '
        'overlap and absolute timestamps', () async {
      // maxUploadMb = 1 -> ceiling = 943,718 bytes.
      // Simulate byte size = 20,000 bytes/sec so 60s = 1.2 MB (split!),
      // 30.75s = 615 KB (fits!).
      final _FakeWatchedBackend backend = _FakeWatchedBackend((args, _) async {
        final double dur = double.parse(args[args.indexOf('-t') + 1]);
        _writeBytes(args.last, (dur * 20000).round());
        return _okResult();
      });
      final AiAudioChunkExtractor extractor = AiAudioChunkExtractor(
        backend: backend,
      );

      final List<ExtractedAiAudioChunk> chunks = await extractor.extractChunk(
        outputDirectory: tempDir.path,
        inputPath: 'C:/video/movie.mkv',
        startSec: 100,
        durationSec: 60,
        isLive: false,
        sourceDurationSec: 600,
        format: AiSubtitleEffectiveAudioFormat.flac,
        maxUploadMb: 1,
      );

      expect(chunks, hasLength(2));
      expect(chunks[0].startSec, closeTo(100.0, 0.001));
      expect(chunks[0].endSec, closeTo(130.75, 0.001));
      expect(chunks[1].startSec, closeTo(129.25, 0.001));
      expect(chunks[1].endSec, closeTo(160.0, 0.001));
      // Exact 1.5s overlap and zero double offset.
      expect(chunks[0].endSec - chunks[1].startSec, closeTo(1.5, 0.001));
      // Only the 2 final files remain (oversized .part was deleted).
      final List<FileSystemEntity> files = tempDir.listSync();
      expect(files.length, 2);
      for (final ExtractedAiAudioChunk chunk in chunks) {
        expect(File(chunk.filePath).existsSync(), isTrue);
      }
      // Verify FFmpeg received absolute pre-seek for both sub-chunks.
      expect(backend.calls.length, 3);
      expect(backend.calls[1][backend.calls[1].indexOf('-ss') + 1], '85');
      expect(backend.calls[2][backend.calls[2].indexOf('-ss') + 1], '114.25');
    });

    test(
      'fails cleanly when oversized chunk cannot split below 5s floor',
      () async {
        final int hugeBytes = (2 * 1024 * 1024);
        final _FakeWatchedBackend backend = _FakeWatchedBackend((
          args,
          _,
        ) async {
          _writeBytes(args.last, hugeBytes);
          return _okResult();
        });
        final AiAudioChunkExtractor extractor = AiAudioChunkExtractor(
          backend: backend,
        );
        await expectLater(
          () => extractor.extractChunk(
            outputDirectory: tempDir.path,
            inputPath: 'C:/video/movie.mkv',
            startSec: 0,
            durationSec: 8,
            isLive: false,
            sourceDurationSec: 60,
            format: AiSubtitleEffectiveAudioFormat.wav,
            maxUploadMb: 1,
          ),
          throwsA(
            isA<AiAudioExtractionException>().having(
              (e) => e.kind,
              'kind',
              AiAudioExtractionFailureKind.chunkExceedsMaxUpload,
            ),
          ),
        );
        expect(tempDir.listSync(), isEmpty);
      },
    );

    test('cleans up first split half if second split half fails', () async {
      int call = 0;
      final _FakeWatchedBackend backend = _FakeWatchedBackend((args, _) async {
        call++;
        if (call == 1) {
          // Oversized initial 60s chunk -> triggers split.
          _writeBytes(args.last, 2 * 1024 * 1024);
          return _okResult();
        }
        if (call == 2) {
          // First half succeeds.
          _writeBytes(args.last, 100 * 1024);
          return _okResult();
        }
        // Second half fails.
        return const FfmpegRunResult(
          returnCode: 1,
          output: 'boom',
          executable: 'fake-ffmpeg',
          attemptedExecutables: <String>['fake-ffmpeg'],
        );
      });
      final AiAudioChunkExtractor extractor = AiAudioChunkExtractor(
        backend: backend,
      );

      await expectLater(
        () => extractor.extractChunk(
          outputDirectory: tempDir.path,
          inputPath: 'C:/video/movie.mkv',
          startSec: 0,
          durationSec: 60,
          isLive: false,
          sourceDurationSec: 600,
          format: AiSubtitleEffectiveAudioFormat.wav,
          maxUploadMb: 1,
        ),
        throwsA(isA<AiAudioExtractionException>()),
      );
      expect(tempDir.listSync(), isEmpty);
    });

    test(
      'propagates cancellation, deletes temp files, and releases lease',
      () async {
        final AiCancellationToken token = AiCancellationToken();
        int disposed = 0;
        final Completer<void> started = Completer<void>();

        final _FakeWatchedBackend backend = _FakeWatchedBackend((
          args,
          watch,
        ) async {
          _writeBytes(args.last, 512);
          started.complete();
          await watch!.cancel;
          return const FfmpegRunResult(
            returnCode: null,
            output: kFfmpegCancelledMarker,
            executable: 'fake-ffmpeg',
            attemptedExecutables: <String>['fake-ffmpeg'],
          );
        });
        final AiAudioChunkExtractor extractor = AiAudioChunkExtractor(
          backend: backend,
        );

        final Future<List<ExtractedAiAudioChunk>> future = extractor
            .extractChunk(
              outputDirectory: tempDir.path,
              startSec: 30,
              durationSec: 60,
              isLive: false,
              sourceDurationSec: 600,
              format: AiSubtitleEffectiveAudioFormat.m4a,
              cancelToken: token,
              inputLease: (_) async => AiResolvedFfmpegInput(
                inputPath: 'ffkitsaf:42.mkv',
                release: () async {
                  disposed++;
                },
              ),
            );

        await started.future;
        token.cancel();

        await expectLater(future, throwsA(isA<AiCancelledException>()));
        expect(disposed, 1);
        expect(tempDir.listSync(), isEmpty);
      },
    );

    test(
      'extractChunkForRoute picks wav for chat route and respects cancellation '
      'on unwatched backend',
      () async {
        final AiCancellationToken token = AiCancellationToken();
        final Completer<void> started = Completer<void>();
        final Completer<FfmpegRunResult> neverDone =
            Completer<FfmpegRunResult>();
        final _FakeUnwatchedBackend backend = _FakeUnwatchedBackend((_) {
          if (!started.isCompleted) started.complete();
          return neverDone.future;
        });
        final AiAudioChunkExtractor extractor = AiAudioChunkExtractor(
          backend: backend,
        );
        final AiSubtitlesConfig config = const AiSubtitlesConfig(
          openRouterRouteMode: AiSubtitleRouteMode.chat,
        );

        final Future<List<ExtractedAiAudioChunk>> future = extractor
            .extractChunkForRoute(
              config: config,
              provider: AiSubtitleProvider.openrouter,
              outputDirectory: tempDir.path,
              inputPath: 'C:/video/sample.mp4',
              startSec: 0,
              durationSec: 30,
              isLive: false,
              sourceDurationSec: 120,
              cancelToken: token,
            );
        await started.future;
        token.cancel();

        await expectLater(future, throwsA(isA<AiCancelledException>()));
        expect(backend.calls.single, contains('pcm_s16le'));
        expect(tempDir.listSync(), isEmpty);
      },
    );
  });
}

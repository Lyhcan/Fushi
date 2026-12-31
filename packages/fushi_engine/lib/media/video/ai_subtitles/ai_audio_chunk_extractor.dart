/// Pure Dart chunk-based audio extractor over [FfmpegBackend] for AI STT
/// subtitles.
///
/// Features:
/// - Supports `m4a` (AAC 64 kbps 16 kHz mono via `ipod`), `flac` (lossless s16
///   16 kHz mono), and `wav` (PCM s16le 16 kHz mono for `chat` routes). Never
///   depends on `libmp3lame`.
/// - Strict pre-FFmpeg validation rejecting live streams and invalid or >48h
///   durations before opening any process or session.
/// - Two-stage seek (`preSeek = max(0, start - 15s)` before `-i`,
///   `fineTrim = start - preSeek` after `-i`, plus `-t duration`) with a single
///   loop-free sequential fallback when a source rejects seeking/Range.
/// - Recursive binary splitting when an extracted chunk exceeds 90% of
///   `maxUploadMb`, preserving a 1.5s overlap and 5s minimum sub-chunk floor
///   with absolute original-video timestamps (zero double offset).
/// - Cooperative cancellation via [AiCancellationToken], atomic `.part` rename,
///   and guaranteed cleanup of temp files and input leases.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_config.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_rate_limit.dart';
import 'package:fushi_engine/media/video/ffmpeg_backend.dart';
import 'package:fushi_engine/media/video/ffmpeg_watched_run.dart';
import 'package:fushi_engine/media/video/video_clip_exporter.dart'
    show resolveAudioMapIndex;
import 'package:fushi_engine/utils/misc/desktop_audio_clipper.dart'
    show buildFfmpegRemoteInputArgs, ffmpegRemoteInputFor;
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

/// Hard upper bound on source duration (48 hours).
const double kAiAudioMaxSourceDurationSec = 172800.0;

/// Pre-seek margin placed before `-i` for accurate two-stage seeking.
const double kAiAudioPreSeekMarginSec = 15.0;

/// Total overlap preserved between adjacent halves after binary splitting.
const double kAiAudioSplitOverlapSec = 1.5;

/// Minimum allowed sub-chunk duration when recursively splitting oversized audio.
const double kAiAudioMinChunkDurationSec = 5.0;

/// Target byte ceiling ratio relative to `maxUploadMb`.
const double kAiAudioUploadSizeHeadroomRatio = 0.90;

/// Maximum recursive binary split depth (safety guard against runaway loops).
const int kAiAudioMaxSplitDepth = 10;

/// Default stall timeout when the backend implements [FfmpegWatchedRunner].
const Duration kAiAudioDefaultStallTimeout = Duration(minutes: 2);

/// Default run timeout when the backend does not implement [FfmpegWatchedRunner].
const Duration kAiAudioDefaultRunTimeout = Duration(minutes: 5);

/// Typed failure categories raised by [AiAudioChunkExtractor].
enum AiAudioExtractionFailureKind {
  liveStreamUnsupported,
  invalidDuration,
  durationExceedsLimit,
  invalidRange,
  sourceUnavailable,
  ffmpegFailed,
  chunkExceedsMaxUpload,
}

/// Typed exception raised when audio chunk extraction cannot proceed.
class AiAudioExtractionException implements Exception {
  const AiAudioExtractionException(
    this.kind,
    this.message, {
    this.returnCode,
    this.stderrTail,
  });

  final AiAudioExtractionFailureKind kind;
  final String message;
  final int? returnCode;
  final String? stderrTail;

  @override
  String toString() {
    final StringBuffer buf = StringBuffer(
      'AiAudioExtractionException(${kind.name}): $message',
    );
    if (returnCode != null) buf.write(' [exit=$returnCode]');
    if (stderrTail != null && stderrTail!.isNotEmpty) {
      buf.write(' — $stderrTail');
    }
    return buf.toString();
  }
}

/// Validates that a video source is eligible for AI subtitle audio extraction
/// before launching FFmpeg.
void validateAiAudioSourceDuration({
  required bool isLive,
  required double? durationSec,
}) {
  if (isLive) {
    throw const AiAudioExtractionException(
      AiAudioExtractionFailureKind.liveStreamUnsupported,
      'Live streams are not supported for AI subtitle extraction.',
    );
  }
  if (durationSec == null || !durationSec.isFinite || durationSec <= 0) {
    throw AiAudioExtractionException(
      AiAudioExtractionFailureKind.invalidDuration,
      'Source duration must be a finite positive number (got: $durationSec).',
    );
  }
  if (durationSec > kAiAudioMaxSourceDurationSec) {
    throw AiAudioExtractionException(
      AiAudioExtractionFailureKind.durationExceedsLimit,
      'Source duration ${durationSec.toStringAsFixed(1)}s exceeds the '
      '48-hour limit (${kAiAudioMaxSourceDurationSec.toInt()}s).',
    );
  }
}

/// Result of [computeTwoStageSeek]: coarse seek before `-i` plus fine trim after `-i`.
@immutable
class AiTwoStageSeek {
  const AiTwoStageSeek({required this.preSeekSec, required this.fineTrimSec});

  final double preSeekSec;
  final double fineTrimSec;

  @override
  bool operator ==(Object other) =>
      other is AiTwoStageSeek &&
      other.preSeekSec == preSeekSec &&
      other.fineTrimSec == fineTrimSec;

  @override
  int get hashCode => Object.hash(preSeekSec, fineTrimSec);

  @override
  String toString() =>
      'AiTwoStageSeek(preSeekSec: $preSeekSec, fineTrimSec: $fineTrimSec)';
}

/// Computes the two-stage seek split for [startSec].
///
/// - `startSec <= 0`: no `-ss` before or after `-i`.
/// - `forceSequential` or `startSec < preSeekMarginSec`: `preSeekSec = 0`,
///   `fineTrimSec = startSec` (after `-i`).
/// - `startSec >= preSeekMarginSec`: `preSeekSec = startSec - preSeekMarginSec`,
///   `fineTrimSec = startSec - preSeekSec`.
AiTwoStageSeek computeTwoStageSeek(
  double startSec, {
  double preSeekMarginSec = kAiAudioPreSeekMarginSec,
  bool forceSequential = false,
}) {
  if (!startSec.isFinite || startSec <= 0) {
    return const AiTwoStageSeek(preSeekSec: 0.0, fineTrimSec: 0.0);
  }
  final double margin = preSeekMarginSec.isFinite && preSeekMarginSec > 0
      ? preSeekMarginSec
      : kAiAudioPreSeekMarginSec;
  if (forceSequential || startSec < margin) {
    return AiTwoStageSeek(preSeekSec: 0.0, fineTrimSec: startSec);
  }
  final double preSeek = math.max(0.0, startSec - margin);
  final double fineTrim = startSec - preSeek;
  return AiTwoStageSeek(preSeekSec: preSeek, fineTrimSec: fineTrim);
}

/// Formats seconds for FFmpeg `-ss` / `-t` flags with millisecond precision.
String formatFfmpegSeconds(double seconds) {
  final double safe = seconds.isFinite && seconds > 0 ? seconds : 0.0;
  final String fixed = safe.toStringAsFixed(3);
  if (fixed.contains('.')) {
    return fixed
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }
  return fixed;
}

/// Builds codec/muxer arguments for [format] without depending on `libmp3lame`.
List<String> buildAiAudioCodecArgs(AiSubtitleEffectiveAudioFormat format) =>
    switch (format) {
      AiSubtitleEffectiveAudioFormat.m4a => const <String>[
        '-c:a',
        'aac',
        '-b:a',
        '64k',
        '-ac',
        '1',
        '-ar',
        '16000',
        '-movflags',
        '+faststart',
        '-f',
        'ipod',
      ],
      AiSubtitleEffectiveAudioFormat.flac => const <String>[
        '-c:a',
        'flac',
        '-sample_fmt',
        's16',
        '-ac',
        '1',
        '-ar',
        '16000',
        '-f',
        'flac',
      ],
      AiSubtitleEffectiveAudioFormat.wav => const <String>[
        '-c:a',
        'pcm_s16le',
        '-ac',
        '1',
        '-ar',
        '16000',
        '-f',
        'wav',
      ],
    };

/// Builds the full FFmpeg command line for extracting one audio chunk.
List<String> buildAiAudioChunkFfmpegArgs({
  required String inputPath,
  required String outputPath,
  required AiSubtitleEffectiveAudioFormat format,
  required AiTwoStageSeek seek,
  required double durationSec,
  Map<String, String> httpHeaders = const <String, String>{},
  String? tlsPinSha256,
  int? audioStreamIndex,
  int? audioStreamCount,
}) {
  final int? map = resolveAudioMapIndex(
    audioStreamIndex: audioStreamIndex,
    audioStreamCount: audioStreamCount,
  );
  return <String>[
    '-y',
    '-v',
    'error',
    ...buildFfmpegRemoteInputArgs(
      inputPath,
      tlsPinSha256: tlsPinSha256,
      httpHeaders: httpHeaders,
    ),
    if (seek.preSeekSec > 0) ...<String>[
      '-ss',
      formatFfmpegSeconds(seek.preSeekSec),
    ],
    '-i',
    ffmpegRemoteInputFor(inputPath),
    if (seek.fineTrimSec > 0) ...<String>[
      '-ss',
      formatFfmpegSeconds(seek.fineTrimSec),
    ],
    '-t',
    formatFfmpegSeconds(durationSec),
    '-vn',
    '-sn',
    '-dn',
    '-map_chapters',
    '-1',
    if (map != null) ...<String>['-map', '0:a:$map?'],
    ...buildAiAudioCodecArgs(format),
    outputPath,
  ];
}

final List<String> _kSeekUnsupportedMarkers = <String>[
  'seekunsupportedbeforeoutput',
  'range not satisfiable',
  'http error 416',
  'http error 405',
  'http error 501',
  'http error 400',
  'error 416',
  'error 405',
  'error 501',
  'espipe',
  'illegal seek',
  'cannot seek',
  'seek failed',
  'non-seekable',
  'seekable',
  'failed to seek',
  'stream does not support seek',
  'operation not permitted',
];

/// Returns `true` when [result] indicates the input/server rejected seeking
/// before output (e.g. HTTP server without Range support or non-seekable pipe).
///
/// Never triggers for cancellation results.
bool isSeekUnsupportedFfmpegFailure(
  FfmpegRunResult result, {
  required bool outputMissingOrEmpty,
}) {
  final String output = result.output;
  if (output.contains(kFfmpegCancelledMarker)) return false;
  if (result.returnCode == 0 && !outputMissingOrEmpty) return false;
  final String lower = output.toLowerCase();
  for (final String marker in _kSeekUnsupportedMarkers) {
    if (lower.contains(marker)) return true;
  }
  if (lower.contains('invalid data found') && lower.contains('seek')) {
    return true;
  }
  return false;
}

/// Resolved FFmpeg input for a single extraction attempt, optionally holding a
/// disposable resource lease (e.g. a non-reusable Android `ffkitsaf:` URL).
class AiResolvedFfmpegInput {
  AiResolvedFfmpegInput({
    required this.inputPath,
    this.httpHeaders = const <String, String>{},
    this.tlsPinSha256,
    this.audioStreamIndex,
    this.audioStreamCount,
    this.preferSequentialRead = false,
    Future<void> Function()? release,
  }) : _release = release;

  final String inputPath;
  final Map<String, String> httpHeaders;
  final String? tlsPinSha256;
  final int? audioStreamIndex;
  final int? audioStreamCount;
  final bool preferSequentialRead;
  final Future<void> Function()? _release;
  bool _disposed = false;

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final Future<void> Function()? release = _release;
    if (release != null) {
      await release();
    }
  }
}

/// Acquires a fresh [AiResolvedFfmpegInput] for one FFmpeg extraction attempt.
typedef AiAudioInputLease =
    Future<AiResolvedFfmpegInput> Function(AiCancellationToken? cancelToken);

/// Metadata for a single extracted audio chunk file on disk.
@immutable
class ExtractedAiAudioChunk {
  const ExtractedAiAudioChunk({
    required this.filePath,
    required this.startSec,
    required this.endSec,
    required this.byteLength,
    required this.format,
  });

  final String filePath;
  final double startSec;
  final double endSec;
  final int byteLength;
  final AiSubtitleEffectiveAudioFormat format;

  double get durationSec => endSec - startSec;

  @override
  String toString() =>
      'ExtractedAiAudioChunk(${startSec.toStringAsFixed(2)}s..'
      '${endSec.toStringAsFixed(2)}s, ${byteLength}B, ${format.ext}, $filePath)';
}

/// Pure Dart audio chunk extractor running over any [FfmpegBackend].
class AiAudioChunkExtractor {
  AiAudioChunkExtractor({
    FfmpegBackend? backend,
    this.stallTimeout = kAiAudioDefaultStallTimeout,
    this.runTimeout = kAiAudioDefaultRunTimeout,
  }) : _backend = backend;

  final FfmpegBackend? _backend;
  final Duration stallTimeout;
  final Duration runTimeout;
  int _seq = 0;

  FfmpegBackend get _effectiveBackend => _backend ?? resolveFfmpegBackend();

  int _nextSeq() => ++_seq;

  /// Extracts `[startSec, startSec + durationSec]` using the effective format
  /// resolved from [config] and [provider] via
  /// [resolveEffectiveAudioFormatForRoute].
  Future<List<ExtractedAiAudioChunk>> extractChunkForRoute({
    required AiSubtitlesConfig config,
    required AiSubtitleProvider provider,
    String? modelOverride,
    required String outputDirectory,
    required double startSec,
    required double durationSec,
    required bool isLive,
    required double? sourceDurationSec,
    String? inputPath,
    Map<String, String> httpHeaders = const <String, String>{},
    String? tlsPinSha256,
    int? audioStreamIndex,
    int? audioStreamCount,
    bool preferSequentialRead = false,
    AiAudioInputLease? inputLease,
    AiCancellationToken? cancelToken,
    void Function(Duration processed)? onProgress,
  }) {
    final AiSubtitleEffectiveAudioFormat format =
        resolveEffectiveAudioFormatForRoute(
          config,
          provider,
          modelOverride: modelOverride,
        );
    return extractChunk(
      outputDirectory: outputDirectory,
      startSec: startSec,
      durationSec: durationSec,
      isLive: isLive,
      sourceDurationSec: sourceDurationSec,
      format: format,
      maxUploadMb: config.maxUploadMb,
      inputPath: inputPath,
      httpHeaders: httpHeaders,
      tlsPinSha256: tlsPinSha256,
      audioStreamIndex: audioStreamIndex,
      audioStreamCount: audioStreamCount,
      preferSequentialRead: preferSequentialRead,
      inputLease: inputLease,
      cancelToken: cancelToken,
      onProgress: onProgress,
    );
  }

  /// Extracts `[startSec, min(startSec + durationSec, sourceDurationSec)]` into
  /// one or more files in [outputDirectory], each <= `maxUploadMb * 0.90`.
  ///
  /// Throws [AiCancelledException] on cancellation or
  /// [AiAudioExtractionException] on validation/extraction failures. Any
  /// partial `.part` or sibling split files are deleted before rethrowing.
  Future<List<ExtractedAiAudioChunk>> extractChunk({
    required String outputDirectory,
    required double startSec,
    required double durationSec,
    required bool isLive,
    required double? sourceDurationSec,
    required AiSubtitleEffectiveAudioFormat format,
    int maxUploadMb = 24,
    double splitOverlapSec = kAiAudioSplitOverlapSec,
    double minChunkDurationSec = kAiAudioMinChunkDurationSec,
    String? inputPath,
    Map<String, String> httpHeaders = const <String, String>{},
    String? tlsPinSha256,
    int? audioStreamIndex,
    int? audioStreamCount,
    bool preferSequentialRead = false,
    AiAudioInputLease? inputLease,
    AiCancellationToken? cancelToken,
    void Function(Duration processed)? onProgress,
  }) async {
    cancelToken?.throwIfCancelled();
    validateAiAudioSourceDuration(
      isLive: isLive,
      durationSec: sourceDurationSec,
    );

    if (!startSec.isFinite || startSec < 0) {
      throw AiAudioExtractionException(
        AiAudioExtractionFailureKind.invalidRange,
        'startSec must be finite and >= 0 (got: $startSec).',
      );
    }
    if (!durationSec.isFinite || durationSec <= 0) {
      throw AiAudioExtractionException(
        AiAudioExtractionFailureKind.invalidRange,
        'durationSec must be finite and > 0 (got: $durationSec).',
      );
    }
    final double totalDuration = sourceDurationSec!;
    if (startSec >= totalDuration) {
      throw AiAudioExtractionException(
        AiAudioExtractionFailureKind.invalidRange,
        'startSec ($startSec) must be less than sourceDurationSec ($totalDuration).',
      );
    }

    final double endSec = math.min(startSec + durationSec, totalDuration);
    if (endSec <= startSec) {
      throw AiAudioExtractionException(
        AiAudioExtractionFailureKind.invalidRange,
        'Computed chunk end ($endSec) must be greater than start ($startSec).',
      );
    }

    final AiAudioInputLease effectiveLease;
    if (inputLease != null) {
      effectiveLease = inputLease;
    } else if (inputPath != null && inputPath.trim().isNotEmpty) {
      final String trimmed = inputPath.trim();
      effectiveLease = (_) async => AiResolvedFfmpegInput(
        inputPath: trimmed,
        httpHeaders: httpHeaders,
        tlsPinSha256: tlsPinSha256,
        audioStreamIndex: audioStreamIndex,
        audioStreamCount: audioStreamCount,
        preferSequentialRead: preferSequentialRead,
      );
    } else {
      throw const AiAudioExtractionException(
        AiAudioExtractionFailureKind.sourceUnavailable,
        'Either inputLease or a non-empty inputPath must be provided.',
      );
    }

    final int maxBytes =
        (maxUploadMb.clamp(1, 100) *
                1024 *
                1024 *
                kAiAudioUploadSizeHeadroomRatio)
            .floor();
    final double safeOverlap = splitOverlapSec.isFinite && splitOverlapSec >= 0
        ? splitOverlapSec
        : kAiAudioSplitOverlapSec;
    final double safeMinDuration =
        minChunkDurationSec.isFinite && minChunkDurationSec > 0
        ? minChunkDurationSec
        : kAiAudioMinChunkDurationSec;

    final Directory outDir = Directory(outputDirectory);
    if (!outDir.existsSync()) {
      await outDir.create(recursive: true);
    }

    final _ExtractionSessionState session = _ExtractionSessionState(
      preferSequential: preferSequentialRead,
    );
    final List<String> producedPaths = <String>[];
    try {
      return await _extractRange(
        session: session,
        producedPaths: producedPaths,
        outputDirectory: outDir.path,
        startSec: startSec,
        endSec: endSec,
        depth: 0,
        format: format,
        maxBytes: maxBytes,
        splitOverlapSec: safeOverlap,
        minChunkDurationSec: safeMinDuration,
        inputLease: effectiveLease,
        cancelToken: cancelToken,
        onProgress: onProgress,
      );
    } catch (_) {
      await _deleteFilesSilently(producedPaths);
      rethrow;
    }
  }

  Future<List<ExtractedAiAudioChunk>> _extractRange({
    required _ExtractionSessionState session,
    required List<String> producedPaths,
    required String outputDirectory,
    required double startSec,
    required double endSec,
    required int depth,
    required AiSubtitleEffectiveAudioFormat format,
    required int maxBytes,
    required double splitOverlapSec,
    required double minChunkDurationSec,
    required AiAudioInputLease inputLease,
    required AiCancellationToken? cancelToken,
    required void Function(Duration processed)? onProgress,
  }) async {
    cancelToken?.throwIfCancelled();
    final double durationSec = endSec - startSec;
    final int startMs = (startSec * 1000).round();
    final int endMs = (endSec * 1000).round();
    final int seq = _nextSeq();
    final String finalPath = p.join(
      outputDirectory,
      'chunk_${startMs}_${endMs}_$seq.${format.ext}',
    );
    final String partPath = '$finalPath.part';

    bool allowSequentialFallback = !session.preferSequential;
    bool forceSequential = session.preferSequential;
    int? byteLength;

    while (true) {
      cancelToken?.throwIfCancelled();
      final File partFile = File(partPath);
      await _deleteFileSilently(partFile);

      final AiResolvedFfmpegInput resolved = await inputLease(cancelToken);
      FfmpegRunResult result;
      try {
        cancelToken?.throwIfCancelled();
        final bool useSequential =
            forceSequential || resolved.preferSequentialRead;
        final AiTwoStageSeek seek = computeTwoStageSeek(
          startSec,
          forceSequential: useSequential,
        );
        final List<String> args = buildAiAudioChunkFfmpegArgs(
          inputPath: resolved.inputPath,
          outputPath: partPath,
          format: format,
          seek: seek,
          durationSec: durationSec,
          httpHeaders: resolved.httpHeaders,
          tlsPinSha256: resolved.tlsPinSha256,
          audioStreamIndex: resolved.audioStreamIndex,
          audioStreamCount: resolved.audioStreamCount,
        );
        result = await _runFfmpeg(
          args: args,
          cancelToken: cancelToken,
          onProgress: onProgress,
        );
        cancelToken?.throwIfCancelled();

        final bool exists = partFile.existsSync();
        final int size = exists ? partFile.lengthSync() : 0;
        final bool outputMissingOrEmpty = !exists || size <= 0;

        if (result.returnCode != 0 || outputMissingOrEmpty) {
          if (result.output.contains(kFfmpegCancelledMarker)) {
            throw const AiCancelledException('FFmpeg extraction cancelled');
          }
          final bool canFallback =
              seek.preSeekSec > 0 &&
              allowSequentialFallback &&
              isSeekUnsupportedFfmpegFailure(
                result,
                outputMissingOrEmpty: outputMissingOrEmpty,
              );
          if (canFallback) {
            // Single loop-free sequential retry for non-Range / non-seekable inputs.
            allowSequentialFallback = false;
            forceSequential = true;
            session.preferSequential = true;
            await _deleteFileSilently(partFile);
            continue;
          }
          throw AiAudioExtractionException(
            AiAudioExtractionFailureKind.ffmpegFailed,
            'FFmpeg failed to extract audio chunk '
            '${startSec.toStringAsFixed(2)}s..${endSec.toStringAsFixed(2)}s.',
            returnCode: result.returnCode,
            stderrTail: _stderrTail(result.output),
          );
        }

        byteLength = size;
        break;
      } catch (_) {
        await _deleteFileSilently(partFile);
        rethrow;
      } finally {
        try {
          await resolved.dispose();
        } catch (_) {
          // Best-effort lease cleanup must never mask the real outcome.
        }
      }
    }

    final File partFile = File(partPath);
    if (byteLength > maxBytes) {
      await _deleteFileSilently(partFile);
      final double halfOverlap = splitOverlapSec / 2.0;
      if (depth >= kAiAudioMaxSplitDepth ||
          durationSec <= minChunkDurationSec) {
        throw AiAudioExtractionException(
          AiAudioExtractionFailureKind.chunkExceedsMaxUpload,
          'Audio chunk ${startSec.toStringAsFixed(2)}s..${endSec.toStringAsFixed(2)}s '
          '($byteLength bytes) exceeds ceiling ($maxBytes bytes) and cannot be '
          'split below ${minChunkDurationSec.toStringAsFixed(1)}s.',
        );
      }
      final double mid = startSec + durationSec / 2.0;
      final double partAStart = startSec;
      final double partAEnd = math.min(
        endSec,
        math.max(mid + halfOverlap, startSec + minChunkDurationSec),
      );
      final double partBStart = math.max(
        startSec,
        math.min(mid - halfOverlap, endSec - minChunkDurationSec),
      );
      final double partBEnd = endSec;
      final double partADur = partAEnd - partAStart;
      final double partBDur = partBEnd - partBStart;
      final bool strictReduction =
          partADur < durationSec - 0.25 && partBDur < durationSec - 0.25;
      final bool aboveFloor =
          partADur >= minChunkDurationSec && partBDur >= minChunkDurationSec;
      if (!strictReduction || !aboveFloor) {
        throw AiAudioExtractionException(
          AiAudioExtractionFailureKind.chunkExceedsMaxUpload,
          'Audio chunk ${startSec.toStringAsFixed(2)}s..${endSec.toStringAsFixed(2)}s '
          '($byteLength bytes) exceeds ceiling ($maxBytes bytes) and cannot be '
          'split cleanly with ${splitOverlapSec.toStringAsFixed(1)}s overlap '
          'and ${minChunkDurationSec.toStringAsFixed(1)}s floor.',
        );
      }

      // Extract both halves using absolute original-video timestamps (no double offset).
      final List<ExtractedAiAudioChunk> first = await _extractRange(
        session: session,
        producedPaths: producedPaths,
        outputDirectory: outputDirectory,
        startSec: partAStart,
        endSec: partAEnd,
        depth: depth + 1,
        format: format,
        maxBytes: maxBytes,
        splitOverlapSec: splitOverlapSec,
        minChunkDurationSec: minChunkDurationSec,
        inputLease: inputLease,
        cancelToken: cancelToken,
        onProgress: onProgress,
      );
      final List<ExtractedAiAudioChunk> second = await _extractRange(
        session: session,
        producedPaths: producedPaths,
        outputDirectory: outputDirectory,
        startSec: partBStart,
        endSec: partBEnd,
        depth: depth + 1,
        format: format,
        maxBytes: maxBytes,
        splitOverlapSec: splitOverlapSec,
        minChunkDurationSec: minChunkDurationSec,
        inputLease: inputLease,
        cancelToken: cancelToken,
        onProgress: onProgress,
      );
      return <ExtractedAiAudioChunk>[...first, ...second];
    }

    try {
      await _deleteFileSilently(File(finalPath));
      await partFile.rename(finalPath);
    } catch (error) {
      await _deleteFileSilently(partFile);
      throw AiAudioExtractionException(
        AiAudioExtractionFailureKind.ffmpegFailed,
        'Failed to finalize audio chunk file: $error',
      );
    }
    producedPaths.add(finalPath);
    return <ExtractedAiAudioChunk>[
      ExtractedAiAudioChunk(
        filePath: finalPath,
        startSec: startSec,
        endSec: endSec,
        byteLength: byteLength,
        format: format,
      ),
    ];
  }

  Future<FfmpegRunResult> _runFfmpeg({
    required List<String> args,
    required AiCancellationToken? cancelToken,
    required void Function(Duration processed)? onProgress,
  }) async {
    final FfmpegBackend backend = _effectiveBackend;
    if (backend is FfmpegWatchedRunner) {
      return (backend as FfmpegWatchedRunner).runWatched(
        args,
        FfmpegWatch(
          stallTimeout: stallTimeout,
          onProgress: onProgress,
          cancel: cancelToken?.cancelled,
        ),
      );
    }
    if (cancelToken == null) {
      return backend.run(args, runTimeout);
    }
    final Completer<FfmpegRunResult> completer = Completer<FfmpegRunResult>();
    final void Function() unlink = cancelToken.onCancel(() {
      if (!completer.isCompleted) {
        completer.completeError(
          const AiCancelledException('FFmpeg extraction cancelled'),
        );
      }
    });
    backend
        .run(args, runTimeout)
        .then(
          (FfmpegRunResult res) {
            if (!completer.isCompleted) completer.complete(res);
          },
          onError: (Object error, StackTrace stack) {
            if (!completer.isCompleted) completer.completeError(error, stack);
          },
        );
    try {
      return await completer.future;
    } finally {
      unlink();
    }
  }

  static String? _stderrTail(String output) {
    final String trimmed = output.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.length <= 400) return trimmed;
    return trimmed.substring(trimmed.length - 400);
  }

  static Future<void> _deleteFileSilently(File file) async {
    try {
      if (file.existsSync()) {
        await file.delete();
      }
    } catch (_) {
      // Best-effort temp cleanup.
    }
  }

  static Future<void> _deleteFilesSilently(List<String> paths) async {
    for (final String path in paths) {
      await _deleteFileSilently(File(path));
    }
  }
}

final class _ExtractionSessionState {
  _ExtractionSessionState({required this.preferSequential});

  bool preferSequential;
}

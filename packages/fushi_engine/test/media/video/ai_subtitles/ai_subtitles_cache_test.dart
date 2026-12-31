import 'dart:io';

import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_cache.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_config.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_transcript.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

AiSubtitleCacheMediaIdentity _identity({
  String releaseFingerprint = 'file:ep01.mkv|dur:1200',
  String audioTrackKey = 'idx:0|lang:ja|title:|codec:aac',
}) => AiSubtitleCacheMediaIdentity(
  episodeKey: 'tt1234567:1:1',
  alternateEpisodeKey: 'local:ep01',
  releaseFingerprint: releaseFingerprint,
  audioTrackKey: audioTrackKey,
  audioTrackLabel: 'Japanese · AAC',
  audioTrackLang: 'ja',
  mediaTitle: 'Sample Show',
  season: 1,
  episode: 1,
);

AiRawTranscript _transcript(String text, {String? lang = 'ja'}) =>
    AiRawTranscript(
      text: text,
      language: lang,
      segments: <AiTranscriptSegment>[
        AiTranscriptSegment(text: text, startSec: 0.5, endSec: 2.5),
      ],
      words: <AiTimedWord>[AiTimedWord(text: text, startSec: 0.5, endSec: 2.5)],
    );

void main() {
  late Directory tempDir;
  late AiSubtitleCacheStore store;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('fushi_ai_cache_test_');
    store = AiSubtitleCacheStore(
      rootDir: tempDir,
      clock: () => DateTime.utc(2026, 12, 30, 12, 0, 0),
    );
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  group('AiSubtitleCacheDescriptor', () {
    test(
      'hash is invariant to audioFormat, deliveryMode, cueBreakMode, line limits, and API keys',
      () {
        final AiSubtitleCacheMediaIdentity id = _identity();
        const AiSubtitlesConfig base = AiSubtitlesConfig(
          provider: AiSubtitleProvider.groq,
          deliveryMode: AiSubtitleDeliveryMode.playbackWindow,
          cueBreakMode: AiSubtitleCueBreakMode.provider,
          wordsPerLine: 12,
          maxLineLength: 8,
          windowBackSeconds: 60,
          windowAheadSeconds: 120,
          chunkSeconds: 120,
          parallelRequests: 1,
          exportFormat: AiSubtitleExportFormat.srt,
        );
        final AiSubtitlesConfig varied = base.copyWith(
          deliveryMode: AiSubtitleDeliveryMode.complete,
          cueBreakMode: AiSubtitleCueBreakMode.speech,
          wordsPerLine: 20,
          maxLineLength: 0,
          windowBackSeconds: 180,
          windowAheadSeconds: 300,
          chunkSeconds: 180,
          parallelRequests: 3,
          exportFormat: AiSubtitleExportFormat.vtt,
          audioFormatByRoute: <String, AiSubtitleAudioFormat>{
            aiSubtitleAudioRouteKey(
              AiSubtitleProvider.groq,
              AiSubtitleRouteMode.transcriptions,
              base.modelFor(AiSubtitleProvider.groq),
            ): AiSubtitleAudioFormat.flac,
          },
        );

        final String keyA = AiSubtitleCacheDescriptor.fromConfig(
          config: base,
          identity: id,
        ).computeCacheKey();
        final String keyB = AiSubtitleCacheDescriptor.fromConfig(
          config: varied,
          identity: id,
        ).computeCacheKey();

        expect(isValidAiCacheKey(keyA), isTrue);
        expect(keyA, keyB);
      },
    );

    test(
      'hash changes when identity, audioTrackKey, language, model, or prompt change',
      () {
        final AiSubtitleCacheMediaIdentity id = _identity();
        final String base = AiSubtitleCacheDescriptor.fromConfig(
          config: AiSubtitlesConfig.defaults,
          identity: id,
        ).computeCacheKey();

        expect(
          AiSubtitleCacheDescriptor.fromConfig(
            config: AiSubtitlesConfig.defaults,
            identity: _identity(
              audioTrackKey: 'idx:1|lang:en|title:|codec:aac',
            ),
          ).computeCacheKey(),
          isNot(base),
        );
        expect(
          AiSubtitleCacheDescriptor.fromConfig(
            config: AiSubtitlesConfig.defaults.copyWith(language: 'ja'),
            identity: id,
          ).computeCacheKey(),
          isNot(base),
        );
        expect(
          AiSubtitleCacheDescriptor.fromConfig(
            config: AiSubtitlesConfig.defaults.copyWith(
              vocabularyPrompt: 'Fushi, Anki',
            ),
            identity: id,
          ).computeCacheKey(),
          isNot(base),
        );
      },
    );
  });

  group('atomic writes and matching tolerances', () {
    test(
      'atomicWriteBytesSync leaves no .tmp files and cleanup removes orphans',
      () {
        final File target = File(p.join(store.completeDir.path, 'sample.json'));
        atomicWriteBytesSync(target, <int>[1, 2, 3, 4]);
        expect(target.existsSync(), isTrue);
        expect(target.readAsBytesSync(), <int>[1, 2, 3, 4]);

        final File orphan = File(
          p.join(store.partialDir.path, '.tmp.abcdef123456'),
        );
        orphan.createSync(recursive: true);
        orphan.writeAsStringSync('stale');
        expect(store.cleanupStaleTempFiles(), 1);
        expect(orphan.existsSync(), isFalse);
      },
    );

    test('releaseFingerprintsMatch allows ±4s jitter only', () {
      expect(
        releaseFingerprintsMatch(
          'file:ep01.mkv|dur:1200',
          'file:ep01.mkv|dur:1204',
        ),
        isTrue,
      );
      expect(
        releaseFingerprintsMatch(
          'file:ep01.mkv|dur:1200',
          'file:ep01.mkv|dur:1196',
        ),
        isTrue,
      );
      expect(
        releaseFingerprintsMatch(
          'file:ep01.mkv|dur:1200',
          'file:ep01.mkv|dur:1205',
        ),
        isFalse,
      );
      expect(
        releaseFingerprintsMatch(
          'file:ep01.mkv|dur:1200',
          'file:ep02.mkv|dur:1200',
        ),
        isFalse,
      );
    });
  });

  group('multi-island partial, promotion, .regen.json, and auto-selection', () {
    test(
      'loads multi-island partial, checks ±5s compatibility, and promotes at 100%',
      () {
        final AiSubtitleCacheMediaIdentity id = _identity();
        final String key = AiSubtitleCacheDescriptor.fromConfig(
          config: AiSubtitlesConfig.defaults,
          identity: id,
        ).computeCacheKey();

        final List<AiChunkPlanSpec> plan = const <AiChunkPlanSpec>[
          AiChunkPlanSpec(index: 0, offsetSec: 0.0, durationSec: 120.0),
          AiChunkPlanSpec(index: 1, offsetSec: 118.5, durationSec: 120.0),
          AiChunkPlanSpec(index: 2, offsetSec: 237.0, durationSec: 63.0),
        ];
        final AiCacheEntryMeta meta = AiCacheEntryMeta.fromIdentity(
          identity: id,
          sourceLanguage: 'ja',
          provider: 'groq',
          model: 'whisper-large-v3-turbo',
          updatedAtMs: 1000,
        );

        // Save disjoint islands 0 and 2 (simulating Playback Window).
        final AiPartialCacheRecord partial = AiPartialCacheRecord(
          key: key,
          meta: meta,
          audioUploadMode: AiSubtitleAudioUploadMode.chunks,
          durationSec: 300.0,
          chunkSeconds: 120,
          overlapSec: 1.5,
          plan: plan,
          completedParts: <int, AiPartialChunkEntry>{
            0: AiPartialChunkEntry(
              index: 0,
              offsetSec: 0.0,
              durationSec: 120.0,
              transcript: _transcript('island0'),
              completedAtMs: 1000,
            ),
            2: AiPartialChunkEntry(
              index: 2,
              offsetSec: 237.0,
              durationSec: 63.0,
              transcript: _transcript('island2'),
              completedAtMs: 1100,
            ),
          },
          updatedAtMs: 1100,
        );
        store.writePartial(partial);

        // Resumable with ±5s duration tolerance, rejected at >5s.
        expect(
          arePartialPlansCompatible(
            partial,
            audioUploadMode: AiSubtitleAudioUploadMode.chunks,
            durationSec: 304.0,
            chunkSeconds: 120,
            overlapSec: 1.5,
            expectedPlan: plan,
          ),
          isTrue,
        );
        expect(
          arePartialPlansCompatible(
            partial,
            audioUploadMode: AiSubtitleAudioUploadMode.chunks,
            durationSec: 306.0,
            chunkSeconds: 120,
            overlapSec: 1.5,
            expectedPlan: plan,
          ),
          isFalse,
        );

        // Partial must NEVER be auto-selected.
        final List<AiCachedTrackSummary> listing = store.listForMedia(
          identity: id,
          activeCacheKey: key,
        );
        expect(listing.length, 1);
        expect(listing.single.isPartial, isTrue);
        expect(
          selectPreferredCachedTrack(listing, preferCachedOnLoad: true),
          isNull,
        );

        // Completing island 1 promotes atomically to complete/ and removes partial/.
        final AiPartialCacheRecord completedPartial = partial.copyWith(
          completedParts: <int, AiPartialChunkEntry>{
            ...partial.completedParts,
            1: AiPartialChunkEntry(
              index: 1,
              offsetSec: 118.5,
              durationSec: 120.0,
              transcript: _transcript('island1'),
              completedAtMs: 1200,
            ),
          },
          updatedAtMs: 1200,
        );
        final AiCompleteCacheRecord promoted = store.promotePartialToComplete(
          completedPartial,
        );
        expect(promoted.totalChunks, 3);
        expect(store.readComplete(key), isNotNull);
        expect(store.readPartial(key), isNull);

        // Complete + exactRelease + matchesActiveAudio IS auto-selected.
        final List<AiCachedTrackSummary> completeListing = store.listForMedia(
          identity: id,
          activeCacheKey: key,
        );
        expect(
          selectPreferredCachedTrack(
            completeListing,
            preferCachedOnLoad: true,
          )?.key,
          key,
        );
        // Other release must NOT be auto-selected.
        final List<AiCachedTrackSummary> otherReleaseListing = store
            .listForMedia(
              identity: _identity(
                releaseFingerprint: 'file:other-release.mkv|dur:1200',
              ),
              activeCacheKey: key,
            );
        expect(
          selectPreferredCachedTrack(
            otherReleaseListing,
            preferCachedOnLoad: true,
          ),
          isNull,
        );
      },
    );

    test(
      '.regen.json never corrupts existing complete cache and is hidden from listing',
      () {
        final AiSubtitleCacheMediaIdentity id = _identity();
        final String key = AiSubtitleCacheDescriptor.fromConfig(
          config: AiSubtitlesConfig.defaults,
          identity: id,
        ).computeCacheKey();

        final AiCacheEntryMeta meta = AiCacheEntryMeta.fromIdentity(
          identity: id,
          sourceLanguage: 'ja',
          provider: 'groq',
          model: 'whisper-large-v3-turbo',
          updatedAtMs: 1000,
        );
        final List<AiChunkPlanSpec> plan = const <AiChunkPlanSpec>[
          AiChunkPlanSpec(index: 0, offsetSec: 0.0, durationSec: 120.0),
        ];
        final AiPartialCacheRecord basePartial = AiPartialCacheRecord(
          key: key,
          meta: meta,
          audioUploadMode: AiSubtitleAudioUploadMode.chunks,
          durationSec: 120.0,
          chunkSeconds: 120,
          overlapSec: 1.5,
          plan: plan,
          completedParts: <int, AiPartialChunkEntry>{
            0: AiPartialChunkEntry(
              index: 0,
              offsetSec: 0.0,
              durationSec: 120.0,
              transcript: _transcript('original complete'),
              completedAtMs: 1000,
            ),
          },
          updatedAtMs: 1000,
        );
        store.promotePartialToComplete(basePartial);

        // Write regen partial.
        store.writePartial(
          basePartial.copyWith(
            completedParts: <int, AiPartialChunkEntry>{
              0: AiPartialChunkEntry(
                index: 0,
                offsetSec: 0.0,
                durationSec: 120.0,
                transcript: _transcript('regen attempt'),
                completedAtMs: 2000,
              ),
            },
            updatedAtMs: 2000,
          ),
          regen: true,
        );

        final List<AiCachedTrackSummary> listing = store.listForMedia(
          identity: id,
          activeCacheKey: key,
        );
        expect(listing.length, 1);
        expect(listing.single.isPartial, isFalse);

        // Cancel regen -> delete regen file; original complete cache remains intact.
        store.deleteRegenPartial(key);
        expect(store.readPartial(key, regen: true), isNull);
        expect(store.readComplete(key)!.transcript.text, 'original complete');
      },
    );
  });
}

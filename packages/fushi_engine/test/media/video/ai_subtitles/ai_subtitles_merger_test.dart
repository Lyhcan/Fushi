import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_merger.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_transcript.dart';
import 'package:test/test.dart';

AiRawTranscript _raw({
  required String text,
  String? language,
  List<AiTranscriptSegment> segments = const <AiTranscriptSegment>[],
  List<AiTimedWord> words = const <AiTimedWord>[],
  List<String> warnings = const <String>[],
}) => AiRawTranscript(
  text: text,
  language: language,
  segments: segments,
  words: words,
  warnings: warnings,
);

void main() {
  group('mergeTranscriptChunks', () {
    test('uses midpoint ownership across 1.5s overlap without duplicates', () {
      // Chunk 0: 0..10s, Chunk 1: 8.5..18.5s -> midpoint boundary = 9.25s.
      final AiMergedTranscript merged = mergeTranscriptChunks(
        <AiChunkTranscriptPart>[
          AiChunkTranscriptPart(
            offsetSec: 8.5,
            durationSec: 10.0,
            transcript: _raw(
              text: 'boundary world',
              language: 'en',
              words: const <AiTimedWord>[
                // Global: 8.6..9.1 (mid 8.85 < 9.25) -> owned by chunk 0
                AiTimedWord(text: 'boundary', startSec: 0.1, endSec: 0.6),
                // Global: 9.2..9.8 (mid 9.50 >= 9.25) -> owned by chunk 1
                AiTimedWord(text: 'world', startSec: 0.7, endSec: 1.3),
              ],
            ),
          ),
          AiChunkTranscriptPart(
            offsetSec: 0.0,
            durationSec: 10.0,
            transcript: _raw(
              text: 'hello boundary',
              language: 'en',
              words: const <AiTimedWord>[
                AiTimedWord(text: 'hello', startSec: 1.0, endSec: 1.4),
                // Global: 8.6..9.1 (mid 8.85 < 9.25) -> owned by chunk 0
                AiTimedWord(text: 'boundary', startSec: 8.6, endSec: 9.1),
                // Global: 9.2..9.8 (mid 9.50 >= 9.25) -> belongs to chunk 1
                AiTimedWord(text: 'world', startSec: 9.2, endSec: 9.8),
              ],
            ),
          ),
        ],
      );

      expect(merged.words.map((AiTimedWord w) => w.text).toList(), <String>[
        'hello',
        'boundary',
        'world',
      ]);
      expect(merged.language, 'en');
      // Word-only reply populates segments so provider break mode works.
      expect(merged.segments.length, 3);
      expect(merged.wordFallbacks, isNull);
    });

    test('suppresses repeated overlapping boundary word even across seam', () {
      final AiMergedTranscript
      merged = mergeTranscriptChunks(<AiChunkTranscriptPart>[
        AiChunkTranscriptPart(
          offsetSec: 0.0,
          durationSec: 10.0,
          transcript: _raw(
            text: 'hello',
            words: const <AiTimedWord>[
              // Midpoint 9.0 < 9.25 -> kept
              AiTimedWord(text: 'Hello', startSec: 8.5, endSec: 9.5),
            ],
          ),
        ),
        AiChunkTranscriptPart(
          offsetSec: 8.5,
          durationSec: 10.0,
          transcript: _raw(
            text: 'hello next',
            words: const <AiTimedWord>[
              // Global 9.1..9.6 (mid 9.35 >= 9.25), overlaps prev 9.5 with same text
              AiTimedWord(text: 'hello', startSec: 0.6, endSec: 1.1),
              AiTimedWord(text: 'next', startSec: 1.2, endSec: 1.7),
            ],
          ),
        ),
      ]);

      expect(
        merged.words.map((AiTimedWord w) => w.text.toLowerCase()).toList(),
        <String>['hello', 'next'],
      );
    });

    test('preserves edge cues on disjoint multi-island chunks', () {
      // Island A: 0..10s, Island B: 200..210s (gap of 190s).
      final AiMergedTranscript merged = mergeTranscriptChunks(
        <AiChunkTranscriptPart>[
          AiChunkTranscriptPart(
            offsetSec: 0.0,
            durationSec: 10.0,
            transcript: _raw(
              text: 'first',
              segments: const <AiTranscriptSegment>[
                AiTranscriptSegment(
                  text: 'Opening line',
                  startSec: 9.0,
                  endSec: 10.0,
                ),
              ],
            ),
          ),
          AiChunkTranscriptPart(
            offsetSec: 200.0,
            durationSec: 10.0,
            transcript: _raw(
              text: 'later',
              segments: const <AiTranscriptSegment>[
                AiTranscriptSegment(
                  text: 'Middle scene',
                  startSec: 0.0,
                  endSec: 2.0,
                ),
              ],
            ),
          ),
        ],
      );

      expect(merged.segments.length, 2);
      expect(merged.segments[0].text, 'Opening line');
      expect(merged.segments[0].startSec, 9.0);
      expect(merged.segments[1].text, 'Middle scene');
      expect(merged.segments[1].startSec, 200.0);
    });

    test(
      'tracks wordFallbacks when mixed chunks contain segment-only data',
      () {
        final AiMergedTranscript merged = mergeTranscriptChunks(
          <AiChunkTranscriptPart>[
            AiChunkTranscriptPart(
              offsetSec: 0.0,
              durationSec: 10.0,
              transcript: _raw(
                text: 'word chunk',
                words: const <AiTimedWord>[
                  AiTimedWord(text: 'Hi', startSec: 1.0, endSec: 1.5),
                ],
                segments: const <AiTranscriptSegment>[
                  AiTranscriptSegment(text: 'Hi', startSec: 1.0, endSec: 1.5),
                ],
              ),
            ),
            AiChunkTranscriptPart(
              offsetSec: 20.0,
              durationSec: 10.0,
              transcript: _raw(
                text: 'seg only',
                segments: const <AiTranscriptSegment>[
                  AiTranscriptSegment(
                    text: 'Fallback cue',
                    startSec: 2.0,
                    endSec: 4.0,
                  ),
                ],
              ),
            ),
          ],
        );

        expect(merged.words.length, 1);
        expect(merged.wordFallbacks, isNotNull);
        expect(merged.wordFallbacks!.single.text, 'Fallback cue');
        expect(merged.wordFallbacks!.single.startSec, 22.0);
      },
    );

    test('roundtrips AiMergedTranscript JSON cleanly', () {
      final AiMergedTranscript original = mergeTranscriptChunks(
        <AiChunkTranscriptPart>[
          AiChunkTranscriptPart(
            offsetSec: 0.0,
            durationSec: 5.0,
            transcript: _raw(
              text: 'test',
              language: 'ja',
              words: const <AiTimedWord>[
                AiTimedWord(text: 'テスト', startSec: 0.5, endSec: 1.2),
              ],
              warnings: const <String>['w1'],
            ),
          ),
        ],
      );
      final AiMergedTranscript restored = AiMergedTranscript.fromJson(
        original.toJson(),
      );
      expect(restored.text, original.text);
      expect(restored.language, 'ja');
      expect(restored.words, original.words);
      expect(restored.segments, original.segments);
      expect(restored.warnings, <String>['w1']);
    });
  });

  group('mergeSubPartsRelative', () {
    test('rebases binary-split FLAC/WAV sub-parts without double offset', () {
      // Parent chunk starts at 120s and was split into [120..180] and [178.5..240].
      final AiRawTranscript combined = mergeSubPartsRelative(
        120.0,
        <AiSubPartTranscript>[
          AiSubPartTranscript(
            subIndex: 1,
            part: AiChunkTranscriptPart(
              offsetSec: 178.5,
              durationSec: 61.5,
              transcript: _raw(
                text: 'second half',
                language: 'ja',
                words: const <AiTimedWord>[
                  AiTimedWord(text: 'end', startSec: 2.0, endSec: 3.0),
                ],
              ),
            ),
          ),
          AiSubPartTranscript(
            subIndex: 0,
            part: AiChunkTranscriptPart(
              offsetSec: 120.0,
              durationSec: 60.0,
              transcript: _raw(
                text: 'first half',
                language: 'ja',
                words: const <AiTimedWord>[
                  AiTimedWord(text: 'start', startSec: 1.0, endSec: 2.0),
                ],
              ),
            ),
          ),
        ],
      );

      expect(combined.words.length, 2);
      // Relative to planOffsetSec (120.0), NOT 121.0 or 241.0.
      expect(combined.words[0].startSec, closeTo(1.0, 0.001));
      expect(combined.words[1].startSec, closeTo(60.5, 0.001));
    });
  });
}

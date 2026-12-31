import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_config.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_merger.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_text.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_transcript.dart';
import 'package:test/test.dart';

void main() {
  group('CJK and Hangul text segmentation', () {
    test(
      'joins CJK without spurious spaces while keeping Latin words intact',
      () {
        expect(aiSubtitleTextUnits('私はiPhone16を2026年に買う'), <String>[
          '私',
          'は',
          'iPhone16',
          'を',
          '2026',
          '年',
          'に',
          '買',
          'う',
        ]);
        expect(aiSubtitleTextUnits('価格3.14ドル'), <String>[
          '価',
          '格',
          '3.14',
          'ド',
          'ル',
        ]);
        expect(
          joinAiTimedWords(<String>['今日', 'は', 'いい', '天気', 'です', '。']),
          '今日はいい天気です。',
        );
        expect(
          joinAiTimedWords(<String>['これは', 'iPhone', '16', 'です', '。']),
          'これはiPhone 16です。',
        );
      },
    );

    test('preserves spaces in Korean Hangul because Hangul is spaced', () {
      expect(joinAiTimedWords(<String>['오늘', '날씨가', '좋아요']), '오늘 날씨가 좋아요');
      expect(aiSubtitleTextSize('오늘 날씨가 좋아요'), 3);
      expect(wrapAiSubtitleText('오늘 날씨가 정말 좋아요', 2), '오늘 날씨가\n정말 좋아요');
    });

    test(
      'forbids breaks after opening brackets and before closing punctuation',
      () {
        expect(canBreakAiSubtitleBetween('「', '私'), isFalse);
        expect(canBreakAiSubtitleBetween('『', '君'), isFalse);
        expect(canBreakAiSubtitleBetween('（', '注'), isFalse);
        expect(canBreakAiSubtitleBetween('私', '。'), isFalse);
        expect(canBreakAiSubtitleBetween('私', '、'), isFalse);
        expect(canBreakAiSubtitleBetween('私', '！'), isFalse);
        expect(canBreakAiSubtitleBetween('私', '？'), isFalse);
        expect(canBreakAiSubtitleBetween('私', '』'), isFalse);
        expect(canBreakAiSubtitleBetween('私', 'は'), isTrue);

        final String wrapped = wrapAiSubtitleText('あいう「えおかきくけこ」', 4);
        for (final String line in wrapped.split('\n')) {
          expect(line.endsWith('「'), isFalse, reason: wrapped);
          expect(line.startsWith('」'), isFalse, reason: wrapped);
        }
        final String wrappedClosing = wrapAiSubtitleText('あいうえ。かきくけ', 4);
        for (final String line in wrappedClosing.split('\n')) {
          expect(line.startsWith('。'), isFalse, reason: wrappedClosing);
        }
      },
    );
  });

  group('formatAiTranscript (3 free modes)', () {
    test('provider mode keeps raw segments and wraps lines locally', () {
      const AiMergedTranscript merged = AiMergedTranscript(
        text: 'Hello world from Fushi player',
        segments: <AiTranscriptSegment>[
          AiTranscriptSegment(
            text: 'Hello world from Fushi player',
            startSec: 1.0,
            endSec: 4.0,
          ),
        ],
        words: <AiTimedWord>[],
      );
      final List<AiFormattedCue> cues = formatAiTranscript(
        merged,
        options: const AiFormatTranscriptOptions(
          cueBreakMode: AiSubtitleCueBreakMode.provider,
          maxLineLength: 2,
        ),
      );
      expect(cues.length, 1);
      expect(cues.single.text, 'Hello world\nfrom Fushi\nplayer');
      expect(cues.single.startMs, 1000);
      expect(cues.single.endMs, 4000);
    });

    test(
      'speech mode breaks on >=0.35s pause, >1s gap, sentence end, and guards abbreviations',
      () {
        const AiMergedTranscript merged = AiMergedTranscript(
          text: 'Mr. Smith paused. Then spoke',
          segments: <AiTranscriptSegment>[],
          words: <AiTimedWord>[
            AiTimedWord(text: 'Mr.', startSec: 0.0, endSec: 0.3),
            AiTimedWord(text: 'Smith', startSec: 0.35, endSec: 0.7),
            AiTimedWord(text: 'walked', startSec: 0.75, endSec: 1.0),
            // 0.4s pause >= 0.35s with size 3 >= limit(6)/2 -> break!
            AiTimedWord(text: 'away.', startSec: 1.4, endSec: 1.8),
            // Sentence end -> break!
            AiTimedWord(text: 'Next', startSec: 1.9, endSec: 2.1),
            // 1.2s gap > 1.0s -> break!
            AiTimedWord(text: 'line', startSec: 3.3, endSec: 3.8),
          ],
        );
        final List<AiFormattedCue> cues = formatAiTranscript(
          merged,
          options: const AiFormatTranscriptOptions(
            cueBreakMode: AiSubtitleCueBreakMode.speech,
            wordsPerLine: 6,
            maxLineLength: 0,
          ),
        );
        expect(cues.map((AiFormattedCue c) => c.text).toList(), <String>[
          'Mr. Smith walked',
          'away.',
          'Next',
          'line',
        ]);
      },
    );

    test('words mode breaks strictly by fixed unit limit', () {
      const AiMergedTranscript merged = AiMergedTranscript(
        text: 'one two three four five',
        segments: <AiTranscriptSegment>[],
        words: <AiTimedWord>[
          AiTimedWord(text: 'one', startSec: 0.0, endSec: 0.2),
          AiTimedWord(text: 'two', startSec: 0.2, endSec: 0.4),
          AiTimedWord(text: 'three', startSec: 0.4, endSec: 0.6),
          AiTimedWord(text: 'four', startSec: 0.6, endSec: 0.8),
          AiTimedWord(text: 'five', startSec: 0.8, endSec: 1.0),
        ],
      );
      final List<AiFormattedCue> cues = formatAiTranscript(
        merged,
        options: const AiFormatTranscriptOptions(
          cueBreakMode: AiSubtitleCueBreakMode.words,
          wordsPerLine: 2,
          maxLineLength: 0,
        ),
      );
      expect(cues.map((AiFormattedCue c) => c.text).toList(), <String>[
        'one two',
        'three four',
        'five',
      ]);
    });

    test(
      'limitAiCue interpolates internal boundaries and rejects <1ms slices',
      () {
        final List<String> warnings = <String>[];
        final List<AiFormattedCue> split = limitAiCue(
          const AiFormattedCue(startSec: 1.0, endSec: 3.0, text: 'a b c d'),
          2,
          warnings,
        );
        expect(split.length, 2);
        expect(split.first.startMs, 1000);
        expect(split.last.endMs, 3000);
        expect(split.first.endMs, split.last.startMs);
        expect(warnings, contains(kAiEstimatedTimingWarning));

        expect(
          () => limitAiCue(
            const AiFormattedCue(startSec: 1.0, endSec: 1.001, text: 'a b c d'),
            1,
            <String>[],
          ),
          throwsA(isA<AiSubtitleFormatException>()),
        );
      },
    );
  });

  group('export and Windows-safe path sanitization', () {
    test('escapes --> in both SRT and VTT exports', () {
      const List<AiFormattedCue> cues = <AiFormattedCue>[
        AiFormattedCue(startSec: 1.25, endSec: 3.5, text: 'A --> B'),
      ];
      final String srt = exportAiSubtitles(
        cues,
        format: AiSubtitleExportFormat.srt,
      );
      expect(srt, contains('00:00:01,250 --> 00:00:03,500'));
      expect(srt, contains('A → B'));
      expect(srt, isNot(contains('A --> B')));

      final String vtt = exportAiSubtitles(
        cues,
        format: AiSubtitleExportFormat.vtt,
      );
      expect(vtt, startsWith('WEBVTT\n\n'));
      expect(vtt, contains('00:00:01.250 --> 00:00:03.500'));
      expect(vtt, contains('A → B'));
    });

    test(
      'neutralizes Windows reserved device names and illegal characters',
      () {
        for (final String reserved in <String>[
          'CON',
          'PRN',
          'AUX',
          'NUL',
          'COM1',
          'COM9',
          'LPT1',
          'LPT9',
          'con.srt',
        ]) {
          final String safe = sanitizeAiFilenameSegment(reserved);
          expect(
            safe.toUpperCase(),
            isNot(reserved.toUpperCase()),
            reason: reserved,
          );
        }
        final String cleaned = sanitizeAiFilenameSegment(
          'Bad:Title/With*Chars?',
        );
        expect(cleaned, isNot(contains(':')));
        expect(cleaned, isNot(contains('/')));
        expect(cleaned, isNot(contains('*')));
        expect(cleaned, isNot(contains('?')));
      },
    );

    test(
      'keeps full export path within safe MAX_PATH budget even for deep folders',
      () {
        final String deepFolder =
            r'C:\Users\Example\OneDrive\VeryLongFolderName\SubFolderOne\SubFolderTwo\SubFolderThree\SubFolderFour\SubFolderFive\SubFolderSix\SubFolderSeven\SubFolderEight\Archive';
        final String result = buildSafeAiSubtitleExportPath(
          saveFolder: deepFolder,
          mediaTitle:
              'Super Long Anime Title With Lots Of Japanese Characters 進撃の巨人 Special Edition',
          season: 4,
          episode: 12,
          language: 'ja',
          model: 'openai/whisper-large-v3-turbo',
          audioOrdinal: 1,
          format: AiSubtitleExportFormat.vtt,
        );
        expect(result.length, lessThanOrEqualTo(kAiSafeMaxFullPathUtf16));
        expect(result, endsWith('.vtt'));
      },
    );
  });
}

import 'dart:convert';

import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_config.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_transcript.dart';
import 'package:test/test.dart';

void main() {
  group('repairTimedWords', () {
    test('repairs up to 10% missing end timestamps using next.start', () {
      final List<AiRawWordInput> input = <AiRawWordInput>[
        for (int i = 0; i < 9; i++)
          AiRawWordInput(text: 'w$i', startSec: i.toDouble(), endSec: i + 0.4),
        // Exactly 1 / 10 (10%) missing end.
        const AiRawWordInput(text: 'w9', startSec: 9.0),
      ];
      final List<AiRawWordInput> fixed = repairTimedWords(input);
      expect(fixed.last.endSec, closeTo(9.2, 0.001));

      final List<AiRawWordInput> withNext = <AiRawWordInput>[
        const AiRawWordInput(text: 'a', startSec: 1.0),
        for (int i = 1; i < 10; i++)
          AiRawWordInput(
            text: 'w$i',
            startSec: 1.0 + i * 0.3,
            endSec: 1.2 + i * 0.3,
          ),
      ];
      final List<AiRawWordInput> fixedWithNext = repairTimedWords(withNext);
      expect(fixedWithNext.first.endSec, closeTo(1.3, 0.001));
    });

    test('refuses to repair when more than 10% are broken', () {
      final List<AiRawWordInput> input = <AiRawWordInput>[
        for (int i = 0; i < 8; i++)
          AiRawWordInput(text: 'w$i', startSec: i.toDouble(), endSec: i + 0.4),
        const AiRawWordInput(text: 'w8', startSec: 8.0),
        const AiRawWordInput(text: 'w9', startSec: 9.0),
      ];
      final List<AiRawWordInput> result = repairTimedWords(input);
      expect(result[8].endSec, isNull);
      expect(result[9].endSec, isNull);
    });

    test('never masks non-numeric invalid end types', () {
      final List<AiRawWordInput> input = <AiRawWordInput>[
        for (int i = 0; i < 9; i++)
          AiRawWordInput(text: 'w$i', startSec: i.toDouble(), endSec: i + 0.4),
        const AiRawWordInput(
          text: 'bad',
          startSec: 9.0,
          hasInvalidEndType: true,
        ),
      ];
      final List<AiRawWordInput> result = repairTimedWords(input);
      expect(result.last.endSec, isNull);
    });
  });

  group('Provider transcript parsers', () {
    test('parses OpenAI/Groq verbose_json with segments and nested words', () {
      final AiRawTranscript t = normalizeAiTranscript(
        provider: AiSubtitleProvider.groq,
        routeMode: AiSubtitleRouteMode.transcriptions,
        json: <String, Object?>{
          'language': 'ja',
          'duration': 3.5,
          'text': 'こんにちは 世界',
          'segments': <Map<String, Object?>>[
            <String, Object?>{
              'start': 0.0,
              'end': 2.0,
              'text': 'こんにちは 世界',
              'words': <Map<String, Object?>>[
                <String, Object?>{'word': 'こんにちは', 'start': 0.0, 'end': 1.0},
                <String, Object?>{'word': '世界', 'start': 1.1, 'end': 2.0},
              ],
            },
          ],
        },
      );

      expect(t.language, 'ja');
      expect(t.durationSec, 3.5);
      expect(t.segments.length, 1);
      expect(t.words.length, 2);
      expect(t.words.last.text, '世界');
    });

    test('parses Cloudflare segments, VTT fallback, and Deepgram envelope', () {
      final AiRawTranscript cfSeg = normalizeAiTranscript(
        provider: AiSubtitleProvider.cloudflare,
        routeMode: AiSubtitleRouteMode.transcriptions,
        json: <String, Object?>{
          'success': true,
          'result': <String, Object?>{
            'text': 'Hello world',
            'transcription_info': <String, Object?>{
              'language': 'en',
              'duration': 4.2,
            },
            'segments': <Map<String, Object?>>[
              <String, Object?>{
                'start': 0.0,
                'end': 1.5,
                'text': 'Hello world',
              },
            ],
          },
        },
      );
      expect(cfSeg.language, 'en');
      expect(cfSeg.durationSec, 4.2);
      expect(cfSeg.segments.single.text, 'Hello world');

      final AiRawTranscript cfVtt = normalizeAiTranscript(
        provider: AiSubtitleProvider.cloudflare,
        routeMode: AiSubtitleRouteMode.transcriptions,
        json: <String, Object?>{
          'success': true,
          'result': <String, Object?>{
            'vtt':
                'WEBVTT\n\n1\n00:00:01.000 --> 00:00:03.250\n<i>Olá mundo</i>\n',
          },
        },
      );
      expect(cfVtt.segments.single.text, 'Olá mundo');
      expect(cfVtt.segments.single.startSec, 1.0);
      expect(cfVtt.segments.single.endSec, 3.25);

      final AiRawTranscript cfDeepgram = normalizeAiTranscript(
        provider: AiSubtitleProvider.cloudflare,
        routeMode: AiSubtitleRouteMode.transcriptions,
        json: <String, Object?>{
          'success': true,
          'result': <String, Object?>{
            'metadata': <String, Object?>{'duration': 5.0},
            'results': <String, Object?>{
              'channels': <Map<String, Object?>>[
                <String, Object?>{
                  'detected_language': 'pt',
                  'alternatives': <Map<String, Object?>>[
                    <String, Object?>{
                      'transcript': 'Oi, tudo bem?',
                      'words': <Map<String, Object?>>[
                        <String, Object?>{
                          'word': 'oi',
                          'punctuated_word': 'Oi,',
                          'start': 0.1,
                          'end': 0.4,
                        },
                      ],
                    },
                  ],
                },
              ],
            },
          },
        },
      );
      expect(cfDeepgram.language, 'pt');
      expect(cfDeepgram.words.single.text, 'Oi,');

      expect(
        () => normalizeCloudflareTranscript(<String, Object?>{
          'success': false,
          'errors': <Map<String, Object?>>[
            <String, Object?>{'message': 'Invalid account'},
          ],
        }),
        throwsA(isA<FormatException>()),
      );
    });

    test('parses Deepgram utterances and punctuated_word fallback', () {
      final AiRawTranscript t = normalizeAiTranscript(
        provider: AiSubtitleProvider.deepgram,
        routeMode: AiSubtitleRouteMode.transcriptions,
        json: <String, Object?>{
          'metadata': <String, Object?>{'duration': 8.0},
          'results': <String, Object?>{
            'channels': <Map<String, Object?>>[
              <String, Object?>{
                'detected_language': 'en',
                'alternatives': <Map<String, Object?>>[
                  <String, Object?>{
                    'transcript': 'Hello, world.',
                    'words': <Map<String, Object?>>[
                      <String, Object?>{
                        'word': 'hello',
                        'punctuated_word': 'Hello,',
                        'start': 0.0,
                        'end': 0.5,
                      },
                      <String, Object?>{
                        'word': 'world',
                        'start': 0.6,
                        'end': 1.1,
                      },
                    ],
                  },
                ],
              },
            ],
            'utterances': <Map<String, Object?>>[
              <String, Object?>{
                'start': 0.0,
                'end': 1.2,
                'transcript': 'Hello, world.',
              },
            ],
          },
        },
      );

      expect(t.language, 'en');
      expect(t.segments.single.text, 'Hello, world.');
      expect(t.words.map((AiTimedWord w) => w.text), <String>[
        'Hello,',
        'world',
      ]);
    });

    test('parses DeepInfra chunks with timestamp tuple', () {
      final AiRawTranscript segs = normalizeAiTranscript(
        provider: AiSubtitleProvider.deepinfra,
        routeMode: AiSubtitleRouteMode.transcriptions,
        wordLevel: false,
        json: <String, Object?>{
          'text': 'First line Second line',
          'chunks': <Map<String, Object?>>[
            <String, Object?>{
              'text': 'First line',
              'timestamp': <Object?>[0.0, 1.5],
            },
            <String, Object?>{
              'text': 'Second line',
              'timestamp': <Object?>[1.6, 3.0],
            },
          ],
        },
      );
      expect(segs.segments.length, 2);
      expect(segs.segments.last.startSec, 1.6);

      final AiRawTranscript words = normalizeAiTranscript(
        provider: AiSubtitleProvider.deepinfra,
        routeMode: AiSubtitleRouteMode.transcriptions,
        wordLevel: true,
        json: <String, Object?>{
          'chunks': <Map<String, Object?>>[
            <String, Object?>{
              'text': 'One',
              'timestamp': <Object?>[0.0, 0.5],
            },
          ],
        },
      );
      expect(words.words.single.text, 'One');
    });

    test(
      'parses OpenRouter/Custom chat JSON and rejects truncated/refused/plain',
      () {
        final Map<String, Object?> inner = <String, Object?>{
          'language': 'ja',
          'text': 'テスト',
          'segments': <Map<String, Object?>>[
            <String, Object?>{'start': 0.2, 'end': 1.4, 'text': 'テスト'},
          ],
        };

        final AiRawTranscript fenced = normalizeAiTranscript(
          provider: AiSubtitleProvider.openrouter,
          routeMode: AiSubtitleRouteMode.chat,
          json: <String, Object?>{
            'choices': <Map<String, Object?>>[
              <String, Object?>{
                'finish_reason': 'stop',
                'message': <String, Object?>{
                  'content': '```json\n${jsonEncode(inner)}\n```',
                },
              },
            ],
          },
        );
        expect(fenced.language, 'ja');
        expect(fenced.segments.single.text, 'テスト');

        expect(
          () => parseChatTranscriptPayload(<String, Object?>{
            'choices': <Map<String, Object?>>[
              <String, Object?>{
                'finish_reason': 'length',
                'message': <String, Object?>{'content': '{}'},
              },
            ],
          }),
          throwsA(isA<FormatException>()),
        );

        expect(
          () => parseChatTranscriptPayload(<String, Object?>{
            'choices': <Map<String, Object?>>[
              <String, Object?>{
                'finish_reason': 'stop',
                'message': <String, Object?>{
                  'refusal': 'Cannot process',
                  'content': '',
                },
              },
            ],
          }),
          throwsA(isA<FormatException>()),
        );

        expect(
          () => parseChatTranscriptPayload(<String, Object?>{
            'choices': <Map<String, Object?>>[
              <String, Object?>{
                'finish_reason': 'stop',
                'message': <String, Object?>{'content': 'just plain text'},
              },
            ],
          }),
          throwsA(isA<FormatException>()),
        );
      },
    );
  });
}

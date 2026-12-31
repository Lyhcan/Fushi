import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_config.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_providers.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_rate_limit.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

class _RecordingClient extends http.BaseClient {
  _RecordingClient(this._handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request)
  _handler;
  final List<http.BaseRequest> requests = <http.BaseRequest>[];
  final List<String> bodies = <String>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    final List<int> bytes = await request.finalize().toBytes();
    bodies.add(utf8.decode(bytes, allowMalformed: true));
    return _handler(request);
  }
}

http.StreamedResponse _jsonResp(
  int status,
  Object payload, {
  Map<String, String> headers = const <String, String>{},
}) => http.StreamedResponse(
  Stream<List<int>>.value(utf8.encode(jsonEncode(payload))),
  status,
  headers: <String, String>{'content-type': 'application/json', ...headers},
);

Map<String, Object?> _openAiTranscriptPayload() => <String, Object?>{
  'language': 'ja',
  'duration': 2.0,
  'text': 'こんにちは',
  'segments': <Map<String, Object?>>[
    <String, Object?>{'start': 0.0, 'end': 2.0, 'text': 'こんにちは'},
  ],
};

void main() {
  group('HTTP discipline and redirect protection', () {
    test('forces followRedirects=false and blocks 301/302 redirects', () async {
      final _RecordingClient client = _RecordingClient(
        (http.BaseRequest req) async => http.StreamedResponse(
          const Stream<List<int>>.empty(),
          302,
          headers: const <String, String>{
            'location': 'https://evil.example.com/steal',
          },
        ),
      );
      final AiSubtitleProviderClient api = AiSubtitleProviderClient(
        httpClient: client,
      );
      final AiValidatedTranscriptionRequest req = validateTranscriptionRequest(
        config: const AiSubtitlesConfig(provider: AiSubtitleProvider.groq),
        provider: AiSubtitleProvider.groq,
        apiKey: 'gsk_secret_redirect_test',
      );

      await expectLater(
        () => api.transcribeAudioBytes(
          request: req,
          audioBytes: const <int>[1, 2, 3],
          ext: 'm4a',
          mimeType: 'audio/mp4',
        ),
        throwsA(
          isA<AiTranscriptionException>().having(
            (AiTranscriptionException e) => e.kind,
            'kind',
            AiTranscriptionFailureKind.fatal,
          ),
        ),
      );

      expect(client.requests.length, 1);
      expect(client.requests.single.followRedirects, isFalse);
      expect(client.requests.single.maxRedirects, 0);
    });
  });

  group('All 6 STT providers wire format', () {
    test(
      'Groq sends multipart file with both segment and word granularities',
      () async {
        final _RecordingClient client = _RecordingClient(
          (http.BaseRequest req) async =>
              _jsonResp(200, _openAiTranscriptPayload()),
        );
        final AiSubtitleProviderClient api = AiSubtitleProviderClient(
          httpClient: client,
        );
        final AiValidatedTranscriptionRequest req =
            validateTranscriptionRequest(
              config: const AiSubtitlesConfig(
                provider: AiSubtitleProvider.groq,
                language: 'pt-BR',
                vocabularyPrompt: 'Fushi',
              ),
              provider: AiSubtitleProvider.groq,
              apiKey: 'gsk_test_key',
            );

        await api.transcribeAudioBytes(
          request: req,
          audioBytes: const <int>[10, 20, 30],
          ext: 'm4a',
          mimeType: 'audio/mp4',
        );

        final http.BaseRequest sent = client.requests.single;
        final String body = client.bodies.single;
        expect(sent.headers['Authorization'], 'Bearer gsk_test_key');
        expect(sent.followRedirects, isFalse);
        expect(body, contains('name="file"; filename="audio.m4a"'));
        expect(body, contains('name="timestamp_granularities[]"'));
        expect(body, contains('\r\n\r\nsegment\r\n'));
        expect(body, contains('\r\n\r\nword\r\n'));
        expect(body, contains('\r\n\r\npt\r\n'));
        expect(body, contains('\r\n\r\nFushi\r\n'));
      },
    );

    test(
      'Cloudflare uses base64 JSON for turbo, real MIME for nova-3, octet-stream for whisper',
      () async {
        final _RecordingClient client = _RecordingClient((
          http.BaseRequest req,
        ) async {
          if (req.url.path.contains('deepgram')) {
            return _jsonResp(200, <String, Object?>{
              'success': true,
              'result': <String, Object?>{
                'results': <String, Object?>{
                  'channels': <Map<String, Object?>>[
                    <String, Object?>{
                      'detected_language': 'en',
                      'alternatives': <Map<String, Object?>>[
                        <String, Object?>{
                          'transcript': 'hi',
                          'words': <Map<String, Object?>>[
                            <String, Object?>{
                              'word': 'hi',
                              'start': 0.0,
                              'end': 0.5,
                            },
                          ],
                        },
                      ],
                    },
                  ],
                },
              },
            });
          }
          return _jsonResp(200, <String, Object?>{
            'success': true,
            'result': <String, Object?>{
              'segments': <Map<String, Object?>>[
                <String, Object?>{'start': 0.0, 'end': 1.0, 'text': 'hi'},
              ],
            },
          });
        });
        final AiSubtitleProviderClient api = AiSubtitleProviderClient(
          httpClient: client,
        );

        // 1) whisper-large-v3-turbo -> base64 JSON
        final AiValidatedTranscriptionRequest turbo =
            validateTranscriptionRequest(
              config: const AiSubtitlesConfig(
                provider: AiSubtitleProvider.cloudflare,
                modelsByProvider: <AiSubtitleProvider, String>{
                  AiSubtitleProvider.cloudflare:
                      '@cf/openai/whisper-large-v3-turbo',
                },
              ),
              provider: AiSubtitleProvider.cloudflare,
              apiKey: 'cf_key',
              accountId: 'abcdef0123456789',
            );
        await api.transcribeAudioBytes(
          request: turbo,
          audioBytes: const <int>[1, 2, 3, 4],
          ext: 'm4a',
          mimeType: 'audio/mp4',
        );
        expect(client.requests[0].headers['Content-Type'], 'application/json');
        final Map<String, Object?> turboBody =
            jsonDecode(client.bodies[0]) as Map<String, Object?>;
        expect(turboBody['audio'], base64Encode(const <int>[1, 2, 3, 4]));

        // 2) @cf/deepgram/nova-3 -> raw bytes + real audio MIME
        final AiValidatedTranscriptionRequest nova =
            validateTranscriptionRequest(
              config: const AiSubtitlesConfig(
                provider: AiSubtitleProvider.cloudflare,
                modelsByProvider: <AiSubtitleProvider, String>{
                  AiSubtitleProvider.cloudflare: '@cf/deepgram/nova-3',
                },
              ),
              provider: AiSubtitleProvider.cloudflare,
              apiKey: 'cf_key',
              accountId: 'abcdef0123456789',
            );
        await api.transcribeAudioBytes(
          request: nova,
          audioBytes: const <int>[1, 2, 3, 4],
          ext: 'flac',
          mimeType: 'audio/flac',
        );
        expect(client.requests[1].headers['Content-Type'], 'audio/flac');

        // 3) @cf/openai/whisper -> raw bytes + application/octet-stream
        final AiValidatedTranscriptionRequest whisper =
            validateTranscriptionRequest(
              config: const AiSubtitlesConfig(
                provider: AiSubtitleProvider.cloudflare,
                modelsByProvider: <AiSubtitleProvider, String>{
                  AiSubtitleProvider.cloudflare: '@cf/openai/whisper',
                },
              ),
              provider: AiSubtitleProvider.cloudflare,
              apiKey: 'cf_key',
              accountId: 'abcdef0123456789',
            );
        await api.transcribeAudioBytes(
          request: whisper,
          audioBytes: const <int>[1, 2, 3, 4],
          ext: 'm4a',
          mimeType: 'audio/mp4',
        );
        expect(
          client.requests[2].headers['Content-Type'],
          'application/octet-stream',
        );
      },
    );

    test(
      'Deepgram uses Authorization: Token (NOT Bearer) and real Content-Type',
      () async {
        final _RecordingClient client = _RecordingClient(
          (http.BaseRequest req) async => _jsonResp(200, <String, Object?>{
            'results': <String, Object?>{
              'utterances': <Map<String, Object?>>[
                <String, Object?>{
                  'start': 0.0,
                  'end': 1.2,
                  'transcript': 'Test',
                },
              ],
            },
          }),
        );
        final AiSubtitleProviderClient api = AiSubtitleProviderClient(
          httpClient: client,
        );
        final AiValidatedTranscriptionRequest req =
            validateTranscriptionRequest(
              config: const AiSubtitlesConfig(
                provider: AiSubtitleProvider.deepgram,
              ),
              provider: AiSubtitleProvider.deepgram,
              apiKey: 'dg_secret_key',
            );

        await api.transcribeAudioBytes(
          request: req,
          audioBytes: const <int>[5, 6, 7],
          ext: 'm4a',
          mimeType: 'audio/mp4',
        );

        final http.BaseRequest sent = client.requests.single;
        expect(sent.headers['Authorization'], 'Token dg_secret_key');
        expect(sent.headers['Authorization'], isNot(startsWith('Bearer')));
        expect(sent.headers['Content-Type'], 'audio/mp4');
        expect(sent.url.queryParameters['model'], 'nova-3');
        expect(sent.url.queryParameters['detect_language'], 'true');
      },
    );

    test('DeepInfra sends multipart audio field (not file)', () async {
      final _RecordingClient client = _RecordingClient(
        (http.BaseRequest req) async => _jsonResp(200, <String, Object?>{
          'chunks': <Map<String, Object?>>[
            <String, Object?>{
              'text': 'Hello',
              'timestamp': <Object?>[0.0, 0.8],
            },
          ],
        }),
      );
      final AiSubtitleProviderClient api = AiSubtitleProviderClient(
        httpClient: client,
      );
      final AiValidatedTranscriptionRequest req = validateTranscriptionRequest(
        config: const AiSubtitlesConfig(
          provider: AiSubtitleProvider.deepinfra,
          vocabularyPrompt: 'Shinji',
          language: 'ja-JP',
        ),
        provider: AiSubtitleProvider.deepinfra,
        apiKey: 'di_secret_key',
      );

      await api.transcribeAudioBytes(
        request: req,
        audioBytes: const <int>[1, 2],
        ext: 'm4a',
        mimeType: 'audio/mp4',
      );

      final String body = client.bodies.single;
      expect(body, contains('name="audio"; filename="audio.m4a"'));
      expect(body, isNot(contains('name="file"')));
      expect(body, contains('name="initial_prompt"'));
      expect(body, contains('\r\n\r\nShinji\r\n'));
      expect(body, contains('\r\n\r\nja\r\n'));
    });

    test(
      'OpenRouter multipart nests groq prompt; chat sends input_audio WAV',
      () async {
        final _RecordingClient client = _RecordingClient((
          http.BaseRequest req,
        ) async {
          if (req.url.path.endsWith('/chat/completions')) {
            return _jsonResp(200, <String, Object?>{
              'choices': <Map<String, Object?>>[
                <String, Object?>{
                  'finish_reason': 'stop',
                  'message': <String, Object?>{
                    'content': jsonEncode(_openAiTranscriptPayload()),
                  },
                },
              ],
            });
          }
          return _jsonResp(200, _openAiTranscriptPayload());
        });
        final AiSubtitleProviderClient api = AiSubtitleProviderClient(
          httpClient: client,
        );

        final AiValidatedTranscriptionRequest multi =
            validateTranscriptionRequest(
              config: const AiSubtitlesConfig(
                provider: AiSubtitleProvider.openrouter,
                openRouterRouteMode: AiSubtitleRouteMode.transcriptions,
                vocabularyPrompt: 'Akira',
              ),
              provider: AiSubtitleProvider.openrouter,
              apiKey: 'sk-or-test-key',
            );
        await api.transcribeAudioBytes(
          request: multi,
          audioBytes: const <int>[1, 2, 3],
          ext: 'm4a',
          mimeType: 'audio/mp4',
        );
        expect(
          client.bodies[0],
          contains('{"options":{"groq":{"prompt":"Akira"}}}'),
        );

        final AiValidatedTranscriptionRequest chat =
            validateTranscriptionRequest(
              config: const AiSubtitlesConfig(
                provider: AiSubtitleProvider.openrouter,
                openRouterRouteMode: AiSubtitleRouteMode.chat,
                openRouterProviderPin: 'google-ai-studio',
                openRouterNoFallback: true,
                modelsByProvider: <AiSubtitleProvider, String>{
                  AiSubtitleProvider.openrouter: 'google/gemini-2.5-flash',
                },
              ),
              provider: AiSubtitleProvider.openrouter,
              apiKey: 'sk-or-test-key',
            );
        await api.transcribeAudioBytes(
          request: chat,
          audioBytes: const <int>[7, 8, 9],
          ext: 'wav',
          mimeType: 'audio/wav',
        );
        final Map<String, Object?> chatJson =
            jsonDecode(client.bodies[1]) as Map<String, Object?>;
        expect(chatJson['response_format'], <String, String>{
          'type': 'json_object',
        });
        final Map<String, Object?> provider =
            chatJson['provider'] as Map<String, Object?>;
        expect(client.bodies[1], contains('"format":"wav"'));
        expect(provider['only'], <String>['google-ai-studio']);
        expect(provider['allow_fallbacks'], isFalse);
        expect(provider['require_parameters'], isTrue);
      },
    );

    test(
      'Custom supports keyless loopback HTTP and HTTPS with x-* headers',
      () async {
        final _RecordingClient client = _RecordingClient(
          (http.BaseRequest req) async =>
              _jsonResp(200, _openAiTranscriptPayload()),
        );
        final AiSubtitleProviderClient api = AiSubtitleProviderClient(
          httpClient: client,
        );

        final AiValidatedTranscriptionRequest local =
            validateTranscriptionRequest(
              config: const AiSubtitlesConfig(
                provider: AiSubtitleProvider.custom,
              ),
              provider: AiSubtitleProvider.custom,
              customBaseUrl: 'http://[::1]:8000/v1/',
            );
        await api.transcribeAudioBytes(
          request: local,
          audioBytes: const <int>[1, 2, 3],
          ext: 'm4a',
          mimeType: 'audio/mp4',
        );
        expect(
          client.requests[0].headers.containsKey('Authorization'),
          isFalse,
        );
        expect(
          client.requests[0].url.toString(),
          'http://[::1]:8000/v1/audio/transcriptions',
        );

        final AiValidatedTranscriptionRequest remote =
            validateTranscriptionRequest(
              config: const AiSubtitlesConfig(
                provider: AiSubtitleProvider.custom,
                extraHeaders: <String, String>{'X-Tenant-Id': 't1'},
              ),
              provider: AiSubtitleProvider.custom,
              customBaseUrl: 'https://stt.example.com/v1',
              apiKey: 'cust_key_123',
            );
        await api.transcribeAudioBytes(
          request: remote,
          audioBytes: const <int>[1, 2, 3],
          ext: 'm4a',
          mimeType: 'audio/mp4',
        );
        expect(
          client.requests[1].headers['Authorization'],
          'Bearer cust_key_123',
        );
        expect(client.requests[1].headers['X-Tenant-Id'], 't1');
      },
    );
  });

  group('discoverModels and testAudioSample', () {
    test(
      'discovers models for Groq, DeepInfra, OpenRouter, and Custom',
      () async {
        final _RecordingClient client = _RecordingClient((
          http.BaseRequest req,
        ) async {
          final String url = req.url.toString();
          if (url.contains('api.groq.com')) {
            return _jsonResp(200, <String, Object?>{
              'data': <Map<String, Object?>>[
                <String, Object?>{
                  'id': 'whisper-large-v3-turbo',
                  'active': true,
                },
                <String, Object?>{
                  'id': 'llama-3.3-70b-versatile',
                  'active': true,
                },
                <String, Object?>{'id': 'whisper-old', 'active': false},
              ],
            });
          }
          if (url.contains('api.deepinfra.com/models/list')) {
            return _jsonResp(200, <Map<String, Object?>>[
              <String, Object?>{
                'model_name': 'openai/whisper-large-v3-turbo',
                'type': 'automatic-speech-recognition',
                'deprecated': false,
              },
              <String, Object?>{
                'model_name': 'openai/whisper-old',
                'type': 'automatic-speech-recognition',
                'deprecated': true,
              },
            ]);
          }
          if (url.contains('openrouter.ai')) {
            return _jsonResp(200, <String, Object?>{
              'data': <Map<String, Object?>>[
                <String, Object?>{
                  'id': 'google/gemini-2.5-flash',
                  'name': 'Gemini 2.5 Flash',
                  'architecture': <String, Object?>{
                    'input_modalities': <String>['text', 'audio'],
                  },
                },
                <String, Object?>{
                  'id': 'text-only/model',
                  'architecture': <String, Object?>{
                    'input_modalities': <String>['text'],
                  },
                },
              ],
            });
          }
          return _jsonResp(200, <String, Object?>{
            'data': <Map<String, Object?>>[
              <String, Object?>{'id': 'whisper-1', 'name': 'Whisper 1'},
            ],
          });
        });
        final AiSubtitleProviderClient api = AiSubtitleProviderClient(
          httpClient: client,
        );

        final AiModelDiscoveryResult groq = await api.discoverModels(
          config: AiSubtitlesConfig.defaults,
          provider: AiSubtitleProvider.groq,
          apiKey: 'gsk_valid',
        );
        expect(groq.models.map((AiSubtitleModelOption m) => m.id), <String>[
          'whisper-large-v3-turbo',
        ]);

        final AiModelDiscoveryResult di = await api.discoverModels(
          config: AiSubtitlesConfig.defaults,
          provider: AiSubtitleProvider.deepinfra,
        );
        expect(di.models.map((AiSubtitleModelOption m) => m.id), <String>[
          'openai/whisper-large-v3-turbo',
        ]);

        final AiModelDiscoveryResult orChat = await api.discoverModels(
          config: const AiSubtitlesConfig(
            openRouterRouteMode: AiSubtitleRouteMode.chat,
          ),
          provider: AiSubtitleProvider.openrouter,
        );
        expect(orChat.models.map((AiSubtitleModelOption m) => m.id), <String>[
          'google/gemini-2.5-flash',
        ]);

        final AiModelDiscoveryResult custom = await api.discoverModels(
          config: AiSubtitlesConfig.defaults,
          provider: AiSubtitleProvider.custom,
          customBaseUrl: 'http://127.0.0.1:8000/v1',
        );
        expect(custom.models.map((AiSubtitleModelOption m) => m.id), <String>[
          'whisper-1',
        ]);
      },
    );
    test(
      'Cloudflare and Deepgram return curated catalogs without HTTP',
      () async {
        final _RecordingClient client = _RecordingClient(
          (http.BaseRequest req) async => throw StateError('must not hit HTTP'),
        );
        final AiSubtitleProviderClient api = AiSubtitleProviderClient(
          httpClient: client,
        );

        final AiModelDiscoveryResult cf = await api.discoverModels(
          config: AiSubtitlesConfig.defaults,
          provider: AiSubtitleProvider.cloudflare,
        );
        final AiModelDiscoveryResult dg = await api.discoverModels(
          config: AiSubtitlesConfig.defaults,
          provider: AiSubtitleProvider.deepgram,
        );

        expect(cf.fromCuratedCatalog, isTrue);
        expect(cf.models, isNotEmpty);
        expect(dg.fromCuratedCatalog, isTrue);
        expect(dg.models, isNotEmpty);
        expect(client.requests, isEmpty);
      },
    );

    test(
      'testAudioSample rejects payloads over 2 MB before opening HTTP',
      () async {
        final _RecordingClient client = _RecordingClient(
          (http.BaseRequest req) async => throw StateError('must not hit HTTP'),
        );
        final AiSubtitleProviderClient api = AiSubtitleProviderClient(
          httpClient: client,
        );
        final Uint8List tooLarge = Uint8List(kAiSubtitlesMaxTestAudioBytes + 1);

        await expectLater(
          () => api.testAudioSample(
            config: const AiSubtitlesConfig(provider: AiSubtitleProvider.groq),
            provider: AiSubtitleProvider.groq,
            audioBytes: tooLarge,
            filename: 'clip.m4a',
            apiKey: 'gsk_valid',
          ),
          throwsA(isA<AiSubtitleValidationException>()),
        );
        expect(client.requests, isEmpty);
      },
    );

    test(
      'testAudioSample succeeds under 2 MB and redacts full pool on error',
      () async {
        final _RecordingClient okClient = _RecordingClient(
          (http.BaseRequest req) async =>
              _jsonResp(200, _openAiTranscriptPayload()),
        );
        final AiSubtitleProviderClient okApi = AiSubtitleProviderClient(
          httpClient: okClient,
        );
        final AiAudioSampleTestResult result = await okApi.testAudioSample(
          config: const AiSubtitlesConfig(provider: AiSubtitleProvider.groq),
          provider: AiSubtitleProvider.groq,
          audioBytes: Uint8List(128),
          filename: 'sample.m4a',
          apiKey: 'gsk_valid',
        );
        expect(result.detectedLanguage, 'ja');
        expect(result.segmentCount, 1);
        expect(result.sampleText, 'こんにちは');

        final _RecordingClient errClient = _RecordingClient(
          (http.BaseRequest req) async => _jsonResp(401, <String, Object?>{
            'error': <String, Object?>{
              'message': 'Bad key pool-secret-1 and pool-secret-2',
            },
          }),
        );
        final AiSubtitleProviderClient errApi = AiSubtitleProviderClient(
          httpClient: errClient,
        );
        await expectLater(
          () => errApi.testAudioSample(
            config: const AiSubtitlesConfig(provider: AiSubtitleProvider.groq),
            provider: AiSubtitleProvider.groq,
            audioBytes: Uint8List(64),
            filename: 'sample.m4a',
            apiKey: 'pool-secret-1',
            secretsToRedact: const <String>['pool-secret-1', 'pool-secret-2'],
          ),
          throwsA(
            isA<AiTranscriptionException>().having(
              (AiTranscriptionException e) => e.message,
              'message',
              allOf(
                isNot(contains('pool-secret-1')),
                isNot(contains('pool-secret-2')),
                contains('[redacted]'),
              ),
            ),
          ),
        );
      },
    );

    test('cancellation token aborts pending request immediately', () async {
      final _RecordingClient client = _RecordingClient(
        (http.BaseRequest req) => Completer<http.StreamedResponse>().future,
      );
      final AiSubtitleProviderClient api = AiSubtitleProviderClient(
        httpClient: client,
      );
      final AiCancellationToken token = AiCancellationToken();
      final AiValidatedTranscriptionRequest req = validateTranscriptionRequest(
        config: const AiSubtitlesConfig(provider: AiSubtitleProvider.groq),
        provider: AiSubtitleProvider.groq,
        apiKey: 'gsk_valid',
      );

      final Future<Object> future = api.transcribeAudioBytes(
        request: req,
        audioBytes: const <int>[1, 2, 3],
        ext: 'm4a',
        mimeType: 'audio/mp4',
        cancelToken: token,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      token.cancel();

      await expectLater(
        future,
        throwsA(
          isA<AiTranscriptionException>().having(
            (AiTranscriptionException e) => e.kind,
            'kind',
            AiTranscriptionFailureKind.cancelled,
          ),
        ),
      );
    });
  });
}

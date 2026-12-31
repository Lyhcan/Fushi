import 'dart:async';
import 'dart:convert';

import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_config.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_providers.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_rate_limit.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_router.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

class _RouterFakeClient extends http.BaseClient {
  _RouterFakeClient(this._handler);

  final Future<http.StreamedResponse> Function(
    http.BaseRequest request,
    String authHeader,
  )
  _handler;
  final List<String> calls = <String>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final String auth = request.headers['Authorization'] ?? '';
    calls.add('${request.url.host}|$auth');
    await request.finalize().toBytes();
    return _handler(request, auth);
  }
}

http.StreamedResponse _okOpenAi(String text) => http.StreamedResponse(
  Stream<List<int>>.value(
    utf8.encode(
      jsonEncode(<String, Object?>{
        'language': 'en',
        'text': text,
        'segments': <Map<String, Object?>>[
          <String, Object?>{'start': 0.0, 'end': 1.0, 'text': text},
        ],
      }),
    ),
  ),
  200,
  headers: const <String, String>{'content-type': 'application/json'},
);

http.StreamedResponse _errResp(
  int status,
  String message, {
  Map<String, String> headers = const <String, String>{},
}) => http.StreamedResponse(
  Stream<List<int>>.value(
    utf8.encode(
      jsonEncode(<String, Object?>{
        'error': <String, Object?>{'message': message},
      }),
    ),
  ),
  status,
  headers: <String, String>{'content-type': 'application/json', ...headers},
);

void main() {
  const List<AiProviderKeyEntry> groqPool = <AiProviderKeyEntry>[
    AiProviderKeyEntry(id: 'g1', label: 'Groq 1', apiKey: 'gsk_key_one_111'),
    AiProviderKeyEntry(id: 'g2', label: 'Groq 2', apiKey: 'gsk_key_two_222'),
    AiProviderKeyEntry(id: 'g3', label: 'Groq 3', apiKey: 'gsk_key_three_333'),
  ];
  const List<AiProviderKeyEntry> deepgramPool = <AiProviderKeyEntry>[
    AiProviderKeyEntry(id: 'd1', label: 'DG 1', apiKey: 'dg_key_fallback_444'),
  ];

  group('AiSubtitleRouteRouter priority vs roundRobin', () {
    test(
      'priority jumps across keys on 429, falls back, and restores after cooldown',
      () async {
        DateTime now = DateTime.utc(2026, 12, 30, 12, 0, 0);
        int g1Hits = 0;
        final _RouterFakeClient httpClient = _RouterFakeClient((
          http.BaseRequest req,
          String auth,
        ) async {
          if (auth.contains('gsk_key_one_111')) {
            g1Hits++;
            if (g1Hits == 1) {
              return _errResp(
                429,
                'Rate limit reached. Please try again in 30s.',
              );
            }
            return _okOpenAi('from-g1-recovered');
          }
          if (auth.contains('gsk_key_two_222')) {
            return _errResp(
              429,
              'Too many requests',
              headers: const <String, String>{'Retry-After': '45'},
            );
          }
          if (auth.contains('gsk_key_three_333')) {
            return _errResp(
              429,
              'Too many requests',
              headers: const <String, String>{'Retry-After': '60'},
            );
          }
          return http.StreamedResponse(
            Stream<List<int>>.value(
              utf8.encode(
                jsonEncode(<String, Object?>{
                  'results': <String, Object?>{
                    'utterances': <Map<String, Object?>>[
                      <String, Object?>{
                        'start': 0.0,
                        'end': 1.0,
                        'transcript': 'from-deepgram',
                      },
                    ],
                  },
                }),
              ),
            ),
            200,
          );
        });

        final AiSubtitleRouteRouter router = AiSubtitleRouteRouter(
          config: const AiSubtitlesConfig(
            provider: AiSubtitleProvider.groq,
            fallbackProviders: <AiSubtitleProvider>[
              AiSubtitleProvider.deepgram,
            ],
            keyPoolStrategy: AiKeyPoolStrategy.priority,
          ),
          keyPools: const <AiSubtitleProvider, List<AiProviderKeyEntry>>{
            AiSubtitleProvider.groq: groqPool,
            AiSubtitleProvider.deepgram: deepgramPool,
          },
          client: AiSubtitleProviderClient(
            httpClient: httpClient,
            clock: () => now,
          ),
          clock: () => now,
        );

        final AiRoutedTranscriptionResult r1 = await router
            .transcribeAudioBytes(
              audioBytes: const <int>[1, 2, 3],
              ext: 'm4a',
              mimeType: 'audio/mp4',
            );
        expect(r1.usedProvider, AiSubtitleProvider.deepgram);
        expect(r1.usedKeyId, 'd1');
        expect(httpClient.calls.length, 4);

        // Advance clock past g1's 30s cooldown: priority MUST return to g1.
        now = now.add(const Duration(seconds: 31));
        final AiRoutedTranscriptionResult r2 = await router
            .transcribeAudioBytes(
              audioBytes: const <int>[1, 2, 3],
              ext: 'm4a',
              mimeType: 'audio/mp4',
            );
        expect(r2.usedProvider, AiSubtitleProvider.groq);
        expect(r2.usedKeyId, 'g1');
        expect(r2.transcript.text, 'from-g1-recovered');
      },
    );

    test(
      'roundRobin rotates healthy keys within same provider and never touches fallback prematurely',
      () async {
        DateTime now = DateTime.utc(2026, 12, 30, 12, 0, 0);
        final _RouterFakeClient httpClient = _RouterFakeClient((
          http.BaseRequest req,
          String auth,
        ) async {
          if (req.url.host.contains('deepgram')) {
            throw StateError(
              'Fallback must NOT be used while Groq has healthy keys',
            );
          }
          if (auth.contains('gsk_key_two_222')) {
            return _errResp(
              429,
              'Cooldown g2',
              headers: const <String, String>{'Retry-After': '100'},
            );
          }
          return _okOpenAi('ok');
        });

        final AiSubtitleRouteRouter router = AiSubtitleRouteRouter(
          config: const AiSubtitlesConfig(
            provider: AiSubtitleProvider.groq,
            fallbackProviders: <AiSubtitleProvider>[
              AiSubtitleProvider.deepgram,
            ],
            keyPoolStrategy: AiKeyPoolStrategy.roundRobin,
          ),
          keyPools: const <AiSubtitleProvider, List<AiProviderKeyEntry>>{
            AiSubtitleProvider.groq: groqPool,
            AiSubtitleProvider.deepgram: deepgramPool,
          },
          client: AiSubtitleProviderClient(
            httpClient: httpClient,
            clock: () => now,
          ),
          clock: () => now,
        );

        final AiRoutedTranscriptionResult a = await router.transcribeAudioBytes(
          audioBytes: const <int>[1],
          ext: 'm4a',
          mimeType: 'audio/mp4',
        );
        final AiRoutedTranscriptionResult b = await router.transcribeAudioBytes(
          audioBytes: const <int>[1],
          ext: 'm4a',
          mimeType: 'audio/mp4',
        );
        final AiRoutedTranscriptionResult c = await router.transcribeAudioBytes(
          audioBytes: const <int>[1],
          ext: 'm4a',
          mimeType: 'audio/mp4',
        );
        final AiRoutedTranscriptionResult d = await router.transcribeAudioBytes(
          audioBytes: const <int>[1],
          ext: 'm4a',
          mimeType: 'audio/mp4',
        );

        // Call 1 -> g1; Call 2 tries g2 (429) -> skips to g3; Call 3 -> g1; Call 4 -> g3.
        expect(
          <String>[a.usedKeyId, b.usedKeyId, c.usedKeyId, d.usedKeyId],
          <String>['g1', 'g3', 'g1', 'g3'],
        );
        expect(
          httpClient.calls.any((String c) => c.contains('deepgram')),
          isFalse,
        );
      },
    );
  });

  group('All-cooldown handling, session disable, and fatal errors', () {
    test(
      'waits in shared gate when shortest cooldown <= 300s then succeeds',
      () async {
        DateTime now = DateTime.utc(2026, 12, 30, 12, 0, 0);
        int attempts = 0;
        final _RouterFakeClient httpClient = _RouterFakeClient((
          http.BaseRequest req,
          String auth,
        ) async {
          attempts++;
          if (attempts == 1) {
            return _errResp(
              429,
              'wait',
              headers: const <String, String>{'Retry-After': '10'},
            );
          }
          return _okOpenAi('after-wait');
        });
        final List<Duration> slept = <Duration>[];
        final AiRateLimitGate gate = AiRateLimitGate(
          clock: () => now,
          sleeper: (Duration d) async {
            slept.add(d);
            now = now.add(d);
          },
        );

        final AiSubtitleRouteRouter router = AiSubtitleRouteRouter(
          config: const AiSubtitlesConfig(provider: AiSubtitleProvider.groq),
          keyPools: const <AiSubtitleProvider, List<AiProviderKeyEntry>>{
            AiSubtitleProvider.groq: <AiProviderKeyEntry>[
              AiProviderKeyEntry(id: 'g1', label: 'G1', apiKey: 'gsk_only_1'),
            ],
          },
          client: AiSubtitleProviderClient(
            httpClient: httpClient,
            clock: () => now,
          ),
          rateLimitGate: gate,
          clock: () => now,
        );

        final AiRoutedTranscriptionResult res = await router
            .transcribeAudioBytes(
              audioBytes: const <int>[1, 2],
              ext: 'm4a',
              mimeType: 'audio/mp4',
            );
        expect(res.transcript.text, 'after-wait');
        expect(slept, isNotEmpty);
        expect(attempts, 2);
      },
    );

    test(
      'cancelling AiCancellationToken during cooldown wait aborts immediately',
      () async {
        final DateTime now = DateTime.utc(2026, 12, 30, 12, 0, 0);
        final _RouterFakeClient httpClient = _RouterFakeClient(
          (http.BaseRequest req, String auth) async => _errResp(
            429,
            'wait',
            headers: const <String, String>{'Retry-After': '60'},
          ),
        );
        final AiCancellationToken token = AiCancellationToken();
        final AiRateLimitGate gate = AiRateLimitGate(clock: () => now);
        final AiSubtitleRouteRouter router = AiSubtitleRouteRouter(
          config: const AiSubtitlesConfig(provider: AiSubtitleProvider.groq),
          keyPools: const <AiSubtitleProvider, List<AiProviderKeyEntry>>{
            AiSubtitleProvider.groq: <AiProviderKeyEntry>[
              AiProviderKeyEntry(id: 'g1', label: 'G1', apiKey: 'gsk_only_1'),
            ],
          },
          client: AiSubtitleProviderClient(
            httpClient: httpClient,
            clock: () => now,
          ),
          rateLimitGate: gate,
          clock: () => now,
        );

        final Future<AiRoutedTranscriptionResult> future = router
            .transcribeAudioBytes(
              audioBytes: const <int>[1, 2],
              ext: 'm4a',
              mimeType: 'audio/mp4',
              cancelToken: token,
            );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        token.cancel();

        await expectLater(future, throwsA(isA<AiCancelledException>()));
        expect(httpClient.calls.length, 1);
      },
    );

    test('aborts immediately when all keys are in cooldown > 300s', () async {
      final DateTime now = DateTime.utc(2026, 12, 30, 12, 0, 0);
      final _RouterFakeClient httpClient = _RouterFakeClient(
        (http.BaseRequest req, String auth) async => _errResp(
          429,
          'quota',
          headers: const <String, String>{'Retry-After': '450'},
        ),
      );
      bool slept = false;
      final AiRateLimitGate gate = AiRateLimitGate(
        clock: () => now,
        sleeper: (Duration d) async {
          slept = true;
        },
      );

      final AiSubtitleRouteRouter router = AiSubtitleRouteRouter(
        config: const AiSubtitlesConfig(provider: AiSubtitleProvider.groq),
        keyPools: const <AiSubtitleProvider, List<AiProviderKeyEntry>>{
          AiSubtitleProvider.groq: <AiProviderKeyEntry>[
            AiProviderKeyEntry(id: 'g1', label: 'G1', apiKey: 'gsk_only_1'),
          ],
        },
        client: AiSubtitleProviderClient(
          httpClient: httpClient,
          clock: () => now,
        ),
        rateLimitGate: gate,
        clock: () => now,
      );

      await expectLater(
        () => router.transcribeAudioBytes(
          audioBytes: const <int>[1, 2],
          ext: 'm4a',
          mimeType: 'audio/mp4',
        ),
        throwsA(
          isA<AiTranscriptionException>().having(
            (AiTranscriptionException e) => e.message,
            'message',
            contains('450s'),
          ),
        ),
      );
      expect(slept, isFalse);
      expect(httpClient.calls.length, 1);
    });

    test('HTTP 401/403/402 disables only affected key for session', () async {
      final _RouterFakeClient httpClient = _RouterFakeClient((
        http.BaseRequest req,
        String auth,
      ) async {
        if (auth.contains('gsk_key_one_111')) return _errResp(401, 'bad key');
        if (auth.contains('gsk_key_two_222')) return _errResp(403, 'forbidden');
        if (auth.contains('gsk_key_three_333')) {
          return _errResp(402, 'no credit');
        }
        return _okOpenAi('ok');
      });

      final AiSubtitleRouteRouter router = AiSubtitleRouteRouter(
        config: const AiSubtitlesConfig(provider: AiSubtitleProvider.groq),
        keyPools: const <AiSubtitleProvider, List<AiProviderKeyEntry>>{
          AiSubtitleProvider.groq: groqPool,
        },
        client: AiSubtitleProviderClient(httpClient: httpClient),
      );

      await expectLater(
        () => router.transcribeAudioBytes(
          audioBytes: const <int>[1],
          ext: 'm4a',
          mimeType: 'audio/mp4',
        ),
        throwsA(isA<AiTranscriptionException>()),
      );
      expect(httpClient.calls.length, 3);
      for (final AiProviderKeyHealth h in router.snapshotKeyHealth()) {
        expect(h.sessionDisabledReason, isNotNull);
      }

      // Calling again does not loop or re-hit disabled keys.
      await expectLater(
        () => router.transcribeAudioBytes(
          audioBytes: const <int>[1],
          ext: 'm4a',
          mimeType: 'audio/mp4',
        ),
        throwsA(isA<AiTranscriptionException>()),
      );
      expect(httpClient.calls.length, 3);
    });

    test('HTTP 400/413/422/5xx never blind-retries on the same key', () async {
      for (final int status in const <int>[400, 413, 422, 500, 503]) {
        final _RouterFakeClient httpClient = _RouterFakeClient(
          (http.BaseRequest req, String auth) async =>
              _errResp(status, 'fatal leak gsk_key_two_222'),
        );
        final AiSubtitleRouteRouter router = AiSubtitleRouteRouter(
          config: const AiSubtitlesConfig(provider: AiSubtitleProvider.groq),
          keyPools: const <AiSubtitleProvider, List<AiProviderKeyEntry>>{
            AiSubtitleProvider.groq: groqPool,
          },
          client: AiSubtitleProviderClient(httpClient: httpClient),
        );

        await expectLater(
          () => router.transcribeAudioBytes(
            audioBytes: const <int>[1],
            ext: 'm4a',
            mimeType: 'audio/mp4',
          ),
          throwsA(
            isA<AiTranscriptionException>()
                .having(
                  (AiTranscriptionException e) => e.statusCode,
                  'code',
                  status,
                )
                .having(
                  (AiTranscriptionException e) => e.message,
                  'message',
                  isNot(contains('gsk_key_two_222')),
                ),
          ),
        );
        expect(
          httpClient.calls.length,
          1,
          reason: 'status $status must not retry',
        );
      }
    });
  });
}

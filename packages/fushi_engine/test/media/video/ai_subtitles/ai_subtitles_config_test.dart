import 'dart:convert';

import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_config.dart';
import 'package:test/test.dart';

void main() {
  group('AiSubtitlesConfig defaults, clamping, and JSON v1 codec', () {
    test('defaults match calibrated Groq limits and playbackWindow mode', () {
      const AiSubtitlesConfig cfg = AiSubtitlesConfig.defaults;
      expect(cfg.provider, AiSubtitleProvider.groq);
      expect(cfg.fallbackProviders, isEmpty);
      expect(cfg.keyPoolStrategy, AiKeyPoolStrategy.priority);
      expect(cfg.audioUploadMode, AiSubtitleAudioUploadMode.chunks);
      expect(cfg.deliveryMode, AiSubtitleDeliveryMode.playbackWindow);
      expect(cfg.windowBackSeconds, 60);
      expect(cfg.windowAheadSeconds, 120);
      expect(cfg.cueBreakMode, AiSubtitleCueBreakMode.provider);
      expect(cfg.wordTimestamps, isTrue);
      expect(cfg.chunkSeconds, 120);
      expect(cfg.parallelRequests, 1);
      expect(cfg.maxUploadMb, 24);
      expect(cfg.requestTimeoutSeconds, 150);
      expect(cfg.rateLimitAutoRetry, isTrue);
      expect(cfg.maxRateLimitRetries, 3);
      expect(cfg.maxRateLimitWaitSeconds, 300);
      expect(cfg.rateLimitFallbackWaitSeconds, 20);
      expect(cfg.automationMode, AiSubtitleAutomationMode.off);
      expect(cfg.autoDelaySeconds, 5);
      expect(cfg.autoMaxDurationMinutes, 90);
      expect(
        cfg.audioFormatFor(AiSubtitleProvider.groq),
        AiSubtitleAudioFormat.m4a,
      );
    });

    test('clamps out-of-range numeric values safely', () {
      final AiSubtitlesConfig cfg = const AiSubtitlesConfig(
        windowBackSeconds: -50,
        windowAheadSeconds: 5,
        chunkSeconds: 2,
        parallelRequests: 99,
        maxUploadMb: 0,
        requestTimeoutSeconds: 9999,
        maxRateLimitRetries: -1,
        maxRateLimitWaitSeconds: 2,
        rateLimitFallbackWaitSeconds: 999,
        autoDelaySeconds: -5,
        autoMaxDurationMinutes: 1,
      ).clamped();

      expect(cfg.windowBackSeconds, 0);
      expect(cfg.windowAheadSeconds, 30);
      expect(cfg.chunkSeconds, 15);
      expect(cfg.parallelRequests, 3);
      expect(cfg.maxUploadMb, 1);
      expect(cfg.requestTimeoutSeconds, 600);
      expect(cfg.maxRateLimitRetries, 0);
      expect(cfg.maxRateLimitWaitSeconds, 10);
      expect(cfg.rateLimitFallbackWaitSeconds, 300);
      expect(cfg.autoDelaySeconds, 0);
      expect(cfg.autoMaxDurationMinutes, 5);
    });

    test('roundtrips JSON v1 without custom base URL or API key fields', () {
      final String routeKey = aiSubtitleAudioRouteKey(
        AiSubtitleProvider.groq,
        AiSubtitleRouteMode.transcriptions,
        'whisper-large-v3',
      );
      final AiSubtitlesConfig original = AiSubtitlesConfig(
        provider: AiSubtitleProvider.groq,
        fallbackProviders: const <AiSubtitleProvider>[
          AiSubtitleProvider.cloudflare,
          AiSubtitleProvider.deepgram,
        ],
        keyPoolStrategy: AiKeyPoolStrategy.roundRobin,
        modelsByProvider: const <AiSubtitleProvider, String>{
          AiSubtitleProvider.groq: 'whisper-large-v3',
          AiSubtitleProvider.cloudflare: '@cf/deepgram/nova-3',
        },
        openRouterRouteMode: AiSubtitleRouteMode.chat,
        customRouteMode: AiSubtitleRouteMode.transcriptions,
        openRouterProviderPin: 'groq',
        openRouterNoFallback: true,
        audioFormatByRoute: <String, AiSubtitleAudioFormat>{
          routeKey: AiSubtitleAudioFormat.flac,
        },
        audioUploadMode: AiSubtitleAudioUploadMode.wholeAudio,
        deliveryMode: AiSubtitleDeliveryMode.complete,
        windowBackSeconds: 90,
        windowAheadSeconds: 240,
        cueBreakMode: AiSubtitleCueBreakMode.words,
        wordTimestamps: false,
        language: 'ja',
        vocabularyPrompt: 'Fushi, Anki',
        extraHeaders: const <String, String>{'X-Test-Header': 'abc'},
        chunkSeconds: 180,
        parallelRequests: 2,
        maxUploadMb: 20,
        requestTimeoutSeconds: 200,
        rateLimitAutoRetry: true,
        maxRateLimitRetries: 4,
        maxRateLimitWaitSeconds: 250,
        rateLimitFallbackWaitSeconds: 15,
        automationMode: AiSubtitleAutomationMode.missing,
        autoDelaySeconds: 10,
        autoMaxDurationMinutes: 120,
      );

      final String encoded = original.encode();
      final Map<String, Object?> raw =
          jsonDecode(encoded) as Map<String, Object?>;
      expect(raw['version'], 1);
      expect(raw.containsKey('customBaseUrl'), isFalse);
      expect(raw.containsKey('apiKey'), isFalse);
      expect(raw['keyPoolStrategy'], 'round_robin');

      final AiSubtitlesConfig decoded = AiSubtitlesConfig.decode(encoded);
      expect(decoded, original);
      expect(
        decoded.audioFormatFor(AiSubtitleProvider.groq),
        AiSubtitleAudioFormat.flac,
      );
      expect(decoded.orderedProviderChain, const <AiSubtitleProvider>[
        AiSubtitleProvider.groq,
        AiSubtitleProvider.cloudflare,
        AiSubtitleProvider.deepgram,
      ]);
    });

    test('corrupt or empty JSON falls back safely to defaults', () {
      expect(AiSubtitlesConfig.decode(null), AiSubtitlesConfig.defaults);
      expect(AiSubtitlesConfig.decode(''), AiSubtitlesConfig.defaults);
      expect(AiSubtitlesConfig.decode('{bad json'), AiSubtitlesConfig.defaults);
      expect(AiSubtitlesConfig.decode('[]'), AiSubtitlesConfig.defaults);
    });
  });

  group('Helpers for 4.3b audio format and Cloudflare payload mode', () {
    test('resolveEffectiveAudioFormatForRoute returns wav for chat mode', () {
      final AiSubtitlesConfig cfg = AiSubtitlesConfig(
        openRouterRouteMode: AiSubtitleRouteMode.chat,
        customRouteMode: AiSubtitleRouteMode.chat,
        audioFormatByRoute: <String, AiSubtitleAudioFormat>{
          aiSubtitleAudioRouteKey(
            AiSubtitleProvider.groq,
            AiSubtitleRouteMode.transcriptions,
            AiSubtitleProvider.groq.defaultModel,
          ): AiSubtitleAudioFormat.flac,
        },
      );

      expect(
        resolveEffectiveAudioFormatForRoute(cfg, AiSubtitleProvider.openrouter),
        AiSubtitleEffectiveAudioFormat.wav,
      );
      expect(
        resolveEffectiveAudioFormatForRoute(cfg, AiSubtitleProvider.custom),
        AiSubtitleEffectiveAudioFormat.wav,
      );
      expect(
        resolveEffectiveAudioFormatForRoute(cfg, AiSubtitleProvider.groq),
        AiSubtitleEffectiveAudioFormat.flac,
      );
      expect(
        resolveEffectiveAudioFormatForRoute(cfg, AiSubtitleProvider.cloudflare),
        AiSubtitleEffectiveAudioFormat.m4a,
      );
      expect(
        resolveEffectiveAudioFormatForRoute(cfg, AiSubtitleProvider.deepgram),
        AiSubtitleEffectiveAudioFormat.m4a,
      );
      expect(
        resolveEffectiveAudioFormatForRoute(cfg, AiSubtitleProvider.deepinfra),
        AiSubtitleEffectiveAudioFormat.m4a,
      );
    });

    test('resolveCloudflarePayloadMode matches model family', () {
      expect(
        resolveCloudflarePayloadMode('@cf/openai/whisper-large-v3-turbo'),
        CloudflareAudioPayloadMode.base64Json,
      );
      expect(
        resolveCloudflarePayloadMode('@cf/deepgram/nova-3'),
        CloudflareAudioPayloadMode.rawAudioMime,
      );
      expect(
        resolveCloudflarePayloadMode('@cf/openai/whisper'),
        CloudflareAudioPayloadMode.rawOctetStream,
      );
    });
  });

  group('Pre-HTTP validation across all 6 providers', () {
    test('Groq rejects openai/ prefix and normalizes regional language', () {
      expect(
        () => validateTranscriptionRequest(
          config: const AiSubtitlesConfig(
            provider: AiSubtitleProvider.groq,
            modelsByProvider: <AiSubtitleProvider, String>{
              AiSubtitleProvider.groq: 'openai/whisper-large-v3-turbo',
            },
          ),
          provider: AiSubtitleProvider.groq,
          apiKey: 'gsk_validkey123456',
        ),
        throwsA(isA<AiSubtitleValidationException>()),
      );

      final AiValidatedTranscriptionRequest ok = validateTranscriptionRequest(
        config: const AiSubtitlesConfig(
          provider: AiSubtitleProvider.groq,
          language: 'pt-BR',
        ),
        provider: AiSubtitleProvider.groq,
        apiKey: 'gsk_validkey123456',
      );
      expect(ok.language, 'pt');
      expect(
        ok.endpointUri.toString(),
        'https://api.groq.com/openai/v1/audio/transcriptions',
      );
    });

    test('rejects invalid language codes', () {
      expect(
        () => validateTranscriptionRequest(
          config: const AiSubtitlesConfig(language: 'portuguese-brazilian!'),
          provider: AiSubtitleProvider.groq,
          apiKey: 'gsk_validkey123456',
        ),
        throwsA(isA<AiSubtitleValidationException>()),
      );
    });

    test('Cloudflare requires valid accountId and builds account URL', () {
      expect(
        () => validateTranscriptionRequest(
          config: const AiSubtitlesConfig(
            provider: AiSubtitleProvider.cloudflare,
          ),
          provider: AiSubtitleProvider.cloudflare,
          apiKey: 'cf_token_123456',
          accountId: '',
        ),
        throwsA(isA<AiSubtitleValidationException>()),
      );

      expect(
        () => validateTranscriptionRequest(
          config: const AiSubtitlesConfig(
            provider: AiSubtitleProvider.cloudflare,
          ),
          provider: AiSubtitleProvider.cloudflare,
          apiKey: 'cf_token_123456',
          accountId: '../bad/id',
        ),
        throwsA(isA<AiSubtitleValidationException>()),
      );

      final AiValidatedTranscriptionRequest ok = validateTranscriptionRequest(
        config: const AiSubtitlesConfig(
          provider: AiSubtitleProvider.cloudflare,
          language: 'ja-JP',
        ),
        provider: AiSubtitleProvider.cloudflare,
        apiKey: 'cf_token_123456',
        accountId: '0123456789abcdef0123456789abcdef',
      );
      expect(ok.language, 'ja');
      expect(
        ok.endpointUri.toString(),
        'https://api.cloudflare.com/client/v4/accounts/'
        '0123456789abcdef0123456789abcdef/ai/run/'
        '@cf/openai/whisper-large-v3-turbo',
      );
      expect(ok.cloudflarePayloadMode, CloudflareAudioPayloadMode.base64Json);
    });

    test('Deepgram builds listen query with language or detect_language', () {
      final AiValidatedTranscriptionRequest auto = validateTranscriptionRequest(
        config: const AiSubtitlesConfig(provider: AiSubtitleProvider.deepgram),
        provider: AiSubtitleProvider.deepgram,
        apiKey: 'dg_123456789',
      );
      expect(auto.endpointUri.queryParameters['model'], 'nova-3');
      expect(auto.endpointUri.queryParameters['detect_language'], 'true');
      expect(auto.endpointUri.queryParameters['utterances'], 'true');
      expect(auto.endpointUri.queryParameters['smart_format'], 'true');
      expect(auto.endpointUri.queryParameters['punctuate'], 'true');

      final AiValidatedTranscriptionRequest pinned =
          validateTranscriptionRequest(
            config: const AiSubtitlesConfig(
              provider: AiSubtitleProvider.deepgram,
              language: 'pt_BR',
            ),
            provider: AiSubtitleProvider.deepgram,
            apiKey: 'dg_123456789',
          );
      expect(pinned.endpointUri.queryParameters['language'], 'pt-BR');
      expect(
        pinned.endpointUri.queryParameters.containsKey('detect_language'),
        isFalse,
      );
    });

    test('DeepInfra enforces org/model format and normalizes base language', () {
      expect(
        () => validateTranscriptionRequest(
          config: const AiSubtitlesConfig(
            provider: AiSubtitleProvider.deepinfra,
            modelsByProvider: <AiSubtitleProvider, String>{
              AiSubtitleProvider.deepinfra: 'whisper-large-v3-turbo',
            },
          ),
          provider: AiSubtitleProvider.deepinfra,
          apiKey: 'di_key_123',
        ),
        throwsA(isA<AiSubtitleValidationException>()),
      );

      final AiValidatedTranscriptionRequest ok = validateTranscriptionRequest(
        config: const AiSubtitlesConfig(
          provider: AiSubtitleProvider.deepinfra,
          language: 'en-US',
        ),
        provider: AiSubtitleProvider.deepinfra,
        apiKey: 'di_key_123',
      );
      expect(ok.language, 'en');
      expect(
        ok.endpointUri.toString(),
        'https://api.deepinfra.com/v1/inference/openai/whisper-large-v3-turbo',
      );
    });

    test('OpenRouter blocks Whisper models in chat mode and pins strictly', () {
      expect(
        () => validateTranscriptionRequest(
          config: const AiSubtitlesConfig(
            provider: AiSubtitleProvider.openrouter,
            openRouterRouteMode: AiSubtitleRouteMode.chat,
            modelsByProvider: <AiSubtitleProvider, String>{
              AiSubtitleProvider.openrouter: 'openai/whisper-large-v3',
            },
          ),
          provider: AiSubtitleProvider.openrouter,
          apiKey: 'sk-or-v1-secret123',
        ),
        throwsA(isA<AiSubtitleValidationException>()),
      );

      expect(
        () => validateTranscriptionRequest(
          config: const AiSubtitlesConfig(
            provider: AiSubtitleProvider.openrouter,
            openRouterRouteMode: AiSubtitleRouteMode.transcriptions,
            openRouterProviderPin: 'groq',
          ),
          provider: AiSubtitleProvider.openrouter,
          apiKey: 'sk-or-v1-secret123',
        ),
        throwsA(isA<AiSubtitleValidationException>()),
      );

      final AiValidatedTranscriptionRequest chatOk =
          validateTranscriptionRequest(
            config: const AiSubtitlesConfig(
              provider: AiSubtitleProvider.openrouter,
              openRouterRouteMode: AiSubtitleRouteMode.chat,
              openRouterNoFallback: true,
              modelsByProvider: <AiSubtitleProvider, String>{
                AiSubtitleProvider.openrouter:
                    'google/gemini-2.5-flash:google-ai-studio',
              },
            ),
            provider: AiSubtitleProvider.openrouter,
            apiKey: 'sk-or-v1-secret123',
          );
      expect(chatOk.model, 'google/gemini-2.5-flash');
      expect(chatOk.providerPin, 'google-ai-studio');
      expect(chatOk.strictNoFallback, isTrue);
    });

    test(
      'Custom enforces HTTPS except localhost/127.0.0.1/[::1] and blocks bad headers',
      () {
        expect(
          () => validateCustomBaseUrl('http://remote.example.com/v1'),
          throwsA(isA<AiSubtitleValidationException>()),
        );
        expect(
          () => validateCustomBaseUrl('https://user:pass@example.com/v1'),
          throwsA(isA<AiSubtitleValidationException>()),
        );
        expect(
          () => validateCustomBaseUrl('https://example.com/v1?token=abc'),
          throwsA(isA<AiSubtitleValidationException>()),
        );
        expect(
          validateCustomBaseUrl('http://localhost:8000/v1/'),
          'http://localhost:8000/v1',
        );
        expect(
          validateCustomBaseUrl('http://127.0.0.1:8080/v1///'),
          'http://127.0.0.1:8080/v1',
        );
        expect(
          validateCustomBaseUrl('http://[::1]:8000/v1/'),
          'http://[::1]:8000/v1',
        );

        // Keyless loopback HTTP succeeds; remote HTTPS requires API key.
        final AiValidatedTranscriptionRequest local =
            validateTranscriptionRequest(
              config: const AiSubtitlesConfig(
                provider: AiSubtitleProvider.custom,
              ),
              provider: AiSubtitleProvider.custom,
              customBaseUrl: 'http://[::1]:8000/v1/',
            );
        expect(local.apiKey, isNull);
        expect(
          local.endpointUri.toString(),
          'http://[::1]:8000/v1/audio/transcriptions',
        );

        expect(
          () => validateTranscriptionRequest(
            config: const AiSubtitlesConfig(
              provider: AiSubtitleProvider.custom,
            ),
            provider: AiSubtitleProvider.custom,
            customBaseUrl: 'https://stt.example.com/v1',
          ),
          throwsA(isA<AiSubtitleValidationException>()),
        );

        for (final String bad in const <String>[
          'Authorization',
          'Host',
          'Cookie',
          'Content-Type',
        ]) {
          expect(
            () => validateExtraHeaders(<String, String>{bad: 'value'}),
            throwsA(isA<AiSubtitleValidationException>()),
          );
        }
        expect(
          validateExtraHeaders(const <String, String>{'X-Custom-Id': '42'}),
          const <String, String>{'X-Custom-Id': '42'},
        );
      },
    );
  });

  group('Secret redaction and toString safety', () {
    test('redactAiSubtitleSecrets scrubs entire pool and auth patterns', () {
      const List<String> poolSecrets = <String>[
        'my-super-secret-alpha-1',
        'my-super-secret-beta-2',
        'cf-token-gamma-999',
        'dg_custom_token_000',
      ];
      const String raw =
          'Error sending my-super-secret-alpha-1 and my-super-secret-beta-2; '
          'header Authorization: Bearer gsk_abcdef1234567890; '
          'alt Token dg_9876543210; extra cf-token-gamma-999; '
          'x-api-key: sk-or-v1-xyz123456';

      final String redacted = redactAiSubtitleSecrets(raw, poolSecrets);
      for (final String secret in poolSecrets) {
        expect(redacted, isNot(contains(secret)));
      }
      expect(redacted, isNot(contains('gsk_abcdef1234567890')));
      expect(redacted, isNot(contains('dg_9876543210')));
      expect(redacted, isNot(contains('sk-or-v1-xyz123456')));
      expect(redacted, contains('[redacted]'));
    });

    test('AiProviderKeyEntry.toString never leaks apiKey', () {
      const AiProviderKeyEntry entry = AiProviderKeyEntry(
        id: 'k1',
        label: 'Main Groq',
        apiKey: 'gsk_TOP_SECRET_NEVER_PRINT',
        accountId: 'acc_12345678',
      );
      expect(entry.toString(), isNot(contains('gsk_TOP_SECRET_NEVER_PRINT')));
      expect(entry.toString(), contains('hasKey: true'));
    });
  });
}

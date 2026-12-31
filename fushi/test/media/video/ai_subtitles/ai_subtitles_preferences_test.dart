import 'dart:convert';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:fushi/src/models/preference_keys.dart';
import 'package:fushi/src/models/preferences_repository.dart';
import 'package:fushi/src/profile/profile_keys.dart';
import 'package:fushi/src/sync/settings_sync.dart';
import 'package:fushi_core/fushi_core.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_config.dart';
import 'package:test/test.dart';

FushiDatabase _testDb() =>
    FushiDatabase.forTesting(DatabaseConnection(NativeDatabase.memory()));

void main() {
  group('PreferencesRepository AI subtitles persistence', () {
    late FushiDatabase db;
    late PreferencesRepository repo;

    setUp(() async {
      db = _testDb();
      repo = PreferencesRepository(db);
      await repo.loadFromDb();
    });

    tearDown(() async {
      repo.dispose();
      await db.close();
    });

    test(
      'persists portable settings v1 and local custom base URL separately',
      () async {
        const AiSubtitlesConfig cfg = AiSubtitlesConfig(
          provider: AiSubtitleProvider.groq,
          fallbackProviders: <AiSubtitleProvider>[
            AiSubtitleProvider.cloudflare,
            AiSubtitleProvider.deepgram,
          ],
          keyPoolStrategy: AiKeyPoolStrategy.roundRobin,
          deliveryMode: AiSubtitleDeliveryMode.playbackWindow,
          windowBackSeconds: 45,
          windowAheadSeconds: 180,
        );

        await repo.setAiSubtitlesSettings(cfg);
        await repo.setAiSubtitlesCustomBaseUrl('  http://127.0.0.1:8000/v1  ');

        final Map<String, Object?> encoded =
            jsonDecode(repo.aiSubtitlesSettingsRaw) as Map<String, Object?>;
        expect(encoded.containsKey('customBaseUrl'), isFalse);
        expect(encoded.containsKey('apiKey'), isFalse);

        final PreferencesRepository reloaded = PreferencesRepository(db);
        addTearDown(reloaded.dispose);
        await reloaded.loadFromDb();

        expect(reloaded.aiSubtitlesSettings, cfg);
        expect(reloaded.aiSubtitlesCustomBaseUrl, 'http://127.0.0.1:8000/v1');
      },
    );

    test('corrupt stored JSON falls back safely to Groq defaults', () async {
      await repo.setPref(kAiSubtitlesSettingsPrefKey, '{invalid json');
      expect(repo.aiSubtitlesSettings, AiSubtitlesConfig.defaults);
    });
  });

  group('Portability and preference registry policy', () {
    test(
      'ai_subtitles_settings is portable while custom base URL stays local',
      () {
        expect(kAiSubtitlesSettingsPrefKey, 'ai_subtitles_settings');
        expect(
          kAiSubtitlesCustomBaseUrlPrefKey,
          'ai_subtitles_custom_base_url',
        );

        expect(
          PortableSettingsPolicy.isPortable(kAiSubtitlesSettingsPrefKey),
          isTrue,
        );
        expect(
          PortableSettingsPolicy.exclusionReason(kAiSubtitlesSettingsPrefKey),
          isNull,
        );
        expect(
          ProfileKeys.isExcludedPref(kAiSubtitlesSettingsPrefKey),
          isFalse,
        );

        expect(
          PortableSettingsPolicy.isPortable(kAiSubtitlesCustomBaseUrlPrefKey),
          isFalse,
        );
        expect(
          PortableSettingsPolicy.exclusionReason(
            kAiSubtitlesCustomBaseUrlPrefKey,
          ),
          contains('token "url"'),
        );

        expect(kKnownPreferenceKeys, contains(kAiSubtitlesSettingsPrefKey));
        expect(
          kKnownPreferenceKeys,
          contains(kAiSubtitlesCustomBaseUrlPrefKey),
        );
        expect(
          kCredentialPreferenceKeys,
          isNot(contains(kAiSubtitlesSettingsPrefKey)),
        );
        expect(
          kCredentialPreferenceKeys,
          isNot(contains(kAiSubtitlesCustomBaseUrlPrefKey)),
        );
      },
    );
  });
}

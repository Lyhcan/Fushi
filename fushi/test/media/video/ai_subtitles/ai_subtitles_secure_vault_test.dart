import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:fushi/src/media/video/ai_subtitles/ai_subtitles_secure_vault.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_config.dart';
import 'package:test/fake.dart';
import 'package:test/test.dart';

class _FakeSecureStorage extends Fake implements FlutterSecureStorage {
  final Map<String, String> values = <String, String>{};

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => values[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    values.remove(key);
  }
}

void main() {
  late _FakeSecureStorage storage;
  late FlutterSecureAiSubtitlesVault vault;

  setUp(() {
    storage = _FakeSecureStorage();
    vault = FlutterSecureAiSubtitlesVault(storage: storage);
  });

  test(
    'persists ordered multi-key pools per provider including Cloudflare accountId',
    () async {
      const List<AiProviderKeyEntry> groqKeys = <AiProviderKeyEntry>[
        AiProviderKeyEntry(id: 'g1', label: 'Primary', apiKey: 'gsk_alpha_1'),
        AiProviderKeyEntry(
          id: 'g2',
          label: 'Backup',
          apiKey: 'gsk_beta_2',
          enabled: false,
        ),
      ];
      const List<AiProviderKeyEntry> cfKeys = <AiProviderKeyEntry>[
        AiProviderKeyEntry(
          id: 'cf1',
          label: 'CF Main',
          apiKey: 'cf_tok_999',
          accountId: '0123456789abcdef',
        ),
      ];

      await vault.writeKeys(AiSubtitleProvider.groq, groqKeys);
      await vault.writeKeys(AiSubtitleProvider.cloudflare, cfKeys);

      expect(await vault.readKeys(AiSubtitleProvider.groq), groqKeys);
      expect(await vault.readKeys(AiSubtitleProvider.cloudflare), cfKeys);
      expect(
        storage.values.containsKey(
          aiSubtitlesVaultStorageKey(AiSubtitleProvider.groq),
        ),
        isTrue,
      );

      final List<String> allSecrets = await vault.readAllSecretsForRedaction();
      expect(
        allSecrets,
        containsAll(<String>['gsk_alpha_1', 'gsk_beta_2', 'cf_tok_999']),
      );
    },
  );

  test('writing an empty list deletes storage slot cleanly', () async {
    await vault.writeKeys(
      AiSubtitleProvider.deepgram,
      const <AiProviderKeyEntry>[
        AiProviderKeyEntry(id: 'd1', label: 'DG', apiKey: 'dg_secret_1'),
      ],
    );
    await vault.writeKeys(
      AiSubtitleProvider.deepgram,
      const <AiProviderKeyEntry>[],
    );

    expect(await vault.readKeys(AiSubtitleProvider.deepgram), isEmpty);
    expect(
      storage.values.containsKey(
        aiSubtitlesVaultStorageKey(AiSubtitleProvider.deepgram),
      ),
      isFalse,
    );
  });

  test(
    'falls back to legacy single-key slot and clears it upon pool save',
    () async {
      final String legacyKey = aiSubtitlesLegacySingleVaultKey(
        AiSubtitleProvider.deepinfra,
      );
      storage.values[legacyKey] = '  di_legacy_key  ';

      final List<AiProviderKeyEntry> read = await vault.readKeys(
        AiSubtitleProvider.deepinfra,
      );
      expect(read.length, 1);
      expect(read.single.id, 'legacy-default');
      expect(read.single.apiKey, 'di_legacy_key');

      await vault.writeKeys(AiSubtitleProvider.deepinfra, read);
      expect(storage.values.containsKey(legacyKey), isFalse);
    },
  );

  test(
    'recovers safely from corrupt JSON without throwing or leaking secrets',
    () async {
      storage.values[aiSubtitlesVaultStorageKey(
            AiSubtitleProvider.openrouter,
          )] =
          '{not-json sk-or-corrupt-secret';

      expect(await vault.readKeys(AiSubtitleProvider.openrouter), isEmpty);
    },
  );

  test('clearAll removes every provider slot', () async {
    await vault.writeKeys(AiSubtitleProvider.groq, const <AiProviderKeyEntry>[
      AiProviderKeyEntry(id: 'g1', label: 'G1', apiKey: 'gsk_1'),
    ]);
    await vault.writeKeys(AiSubtitleProvider.custom, const <AiProviderKeyEntry>[
      AiProviderKeyEntry(id: 'c1', label: 'C1', apiKey: 'cust_1'),
    ]);

    await vault.clearAll();
    expect(storage.values, isEmpty);
  });
}

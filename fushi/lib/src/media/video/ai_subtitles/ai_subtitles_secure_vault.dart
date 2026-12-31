/// Multi-key secure credential vault for AI STT subtitle providers on top of
/// `flutter_secure_storage` (Keychain / Keystore / libsecret / Windows DPAPI).
///
/// Mirrors the exact storage options of `FlutterSecureStremioVault`:
/// - `AndroidOptions(resetOnError: false)` (never silently wipe user keys)
/// - `IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device)`
/// - `MacOsOptions(usesDataProtectionKeychain: false, accessibility: KeychainAccessibility.first_unlock_this_device)`
///
/// Keys are NEVER persisted in Drift `preferences`, logs, or error strings.
library;

import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_config.dart';

/// Versioned secure storage key holding a provider's ordered key pool (`v1`).
String aiSubtitlesVaultStorageKey(AiSubtitleProvider provider) =>
    'fushi.ai_subtitles.keys.${provider.wireName}.v1';

/// Legacy single-key slot read as a fallback when the multi-key pool is absent.
String aiSubtitlesLegacySingleVaultKey(AiSubtitleProvider provider) =>
    'fushi.ai_subtitles.key.${provider.wireName}.v1';

/// Contract for storing ordered API key pools per STT provider.
abstract interface class AiSubtitlesSecretStore {
  Future<List<AiProviderKeyEntry>> readKeys(AiSubtitleProvider provider);

  Future<void> writeKeys(
    AiSubtitleProvider provider,
    List<AiProviderKeyEntry> keys,
  );

  Future<Map<AiSubtitleProvider, List<AiProviderKeyEntry>>> readAllKeys();

  /// Returns every non-empty API key across ALL providers for secret redaction.
  Future<List<String>> readAllSecretsForRedaction();

  Future<void> deleteKeys(AiSubtitleProvider provider);

  Future<void> clearAll();
}

/// `flutter_secure_storage` implementation of [AiSubtitlesSecretStore].
final class FlutterSecureAiSubtitlesVault implements AiSubtitlesSecretStore {
  FlutterSecureAiSubtitlesVault({FlutterSecureStorage? storage})
    : _storage = storage ?? _defaultStorage;

  static const int schemaVersion = 1;

  static const FlutterSecureStorage _defaultStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: false),
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
    mOptions: MacOsOptions(
      usesDataProtectionKeychain: false,
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );

  final FlutterSecureStorage _storage;

  @override
  Future<List<AiProviderKeyEntry>> readKeys(AiSubtitleProvider provider) async {
    final String? raw = await _storage.read(
      key: aiSubtitlesVaultStorageKey(provider),
    );
    if (raw != null && raw.trim().isNotEmpty) {
      return _decodePool(raw);
    }

    // Fallback to legacy single-key slot when no multi-key pool has been saved.
    final String? legacyRaw = await _storage.read(
      key: aiSubtitlesLegacySingleVaultKey(provider),
    );
    if (legacyRaw == null || legacyRaw.trim().isEmpty) {
      return const <AiProviderKeyEntry>[];
    }
    return <AiProviderKeyEntry>[
      AiProviderKeyEntry(
        id: 'legacy-default',
        label: 'Default',
        apiKey: legacyRaw.trim(),
      ),
    ];
  }

  @override
  Future<void> writeKeys(
    AiSubtitleProvider provider,
    List<AiProviderKeyEntry> keys,
  ) async {
    final String poolKey = aiSubtitlesVaultStorageKey(provider);
    final String legacyKey = aiSubtitlesLegacySingleVaultKey(provider);
    final List<AiProviderKeyEntry> cleaned = <AiProviderKeyEntry>[
      for (final AiProviderKeyEntry entry in keys)
        if (entry.id.trim().isNotEmpty && entry.apiKey.trim().isNotEmpty)
          entry.copyWith(
            id: entry.id.trim(),
            label: entry.label.trim().isEmpty
                ? entry.id.trim()
                : entry.label.trim(),
            apiKey: entry.apiKey.trim(),
            accountId: entry.accountId?.trim().isEmpty == true
                ? null
                : entry.accountId?.trim(),
          ),
    ];
    if (cleaned.isEmpty) {
      await _storage.delete(key: poolKey);
      await _storage.delete(key: legacyKey);
      return;
    }

    final String payload = jsonEncode(<String, Object?>{
      'version': schemaVersion,
      'entries': <Map<String, Object?>>[
        for (final AiProviderKeyEntry entry in cleaned) entry.toJson(),
      ],
    });
    await _storage.write(key: poolKey, value: payload);
    // Clear legacy slot once migrated to the versioned pool.
    await _storage.delete(key: legacyKey);
  }

  @override
  Future<Map<AiSubtitleProvider, List<AiProviderKeyEntry>>>
  readAllKeys() async {
    final Map<AiSubtitleProvider, List<AiProviderKeyEntry>> out =
        <AiSubtitleProvider, List<AiProviderKeyEntry>>{};
    for (final AiSubtitleProvider provider in AiSubtitleProvider.values) {
      out[provider] = await readKeys(provider);
    }
    return out;
  }

  @override
  Future<List<String>> readAllSecretsForRedaction() async {
    final Set<String> secrets = <String>{};
    for (final AiSubtitleProvider provider in AiSubtitleProvider.values) {
      final List<AiProviderKeyEntry> entries = await readKeys(provider);
      for (final AiProviderKeyEntry entry in entries) {
        final String key = entry.apiKey.trim();
        if (key.isNotEmpty) secrets.add(key);
      }
    }
    return List<String>.unmodifiable(secrets);
  }

  @override
  Future<void> deleteKeys(AiSubtitleProvider provider) async {
    await _storage.delete(key: aiSubtitlesVaultStorageKey(provider));
    await _storage.delete(key: aiSubtitlesLegacySingleVaultKey(provider));
  }

  @override
  Future<void> clearAll() async {
    for (final AiSubtitleProvider provider in AiSubtitleProvider.values) {
      await deleteKeys(provider);
    }
  }

  List<AiProviderKeyEntry> _decodePool(String raw) {
    try {
      final Object? decoded = jsonDecode(raw);
      final List<Object?>? rawEntries;
      if (decoded is Map) {
        final Object? list = decoded['entries'];
        rawEntries = list is List ? list : null;
      } else if (decoded is List) {
        rawEntries = decoded;
      } else {
        rawEntries = null;
      }
      if (rawEntries == null) return const <AiProviderKeyEntry>[];

      final List<AiProviderKeyEntry> out = <AiProviderKeyEntry>[];
      final Set<String> seenIds = <String>{};
      for (final Object? item in rawEntries) {
        final AiProviderKeyEntry? entry = AiProviderKeyEntry.fromJson(item);
        if (entry == null || entry.apiKey.isEmpty) continue;
        if (!seenIds.add(entry.id)) continue;
        out.add(entry);
      }
      return List<AiProviderKeyEntry>.unmodifiable(out);
    } catch (_) {
      // Never throw or leak malformed secret payloads into logs/errors.
      return const <AiProviderKeyEntry>[];
    }
  }
}

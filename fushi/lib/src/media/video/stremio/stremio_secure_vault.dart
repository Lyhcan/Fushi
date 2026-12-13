/// App implementation of the `fushi_stremio` credential vault on top of the
/// system secure storage (Keychain / Keystore / libsecret / Windows DPAPI via
/// `flutter_secure_storage`), with the same options as the music plugin vault key
/// (`music_plugin_vault_key.dart`).
///
/// The package hands over one opaque JSON string (account session and addon
/// configuration, which can contain private addon URLs); this class never parses
/// or logs it. A `null` write deletes the entry.
library;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:fushi_stremio/fushi_stremio.dart';

/// Storage entry name. Versioned so a future format change can migrate.
const String kStremioVaultKey = 'fushi.stremio.vault.v1';

final class FlutterSecureStremioVault implements StremioVault {
  FlutterSecureStremioVault({FlutterSecureStorage? storage})
    : _storage = storage ?? _defaultStorage;

  static const FlutterSecureStorage _defaultStorage = FlutterSecureStorage(
    // Never auto-wipe on a read error: a silent wipe would log the user out of
    // their Stremio account without explanation. Fail the operation instead.
    aOptions: AndroidOptions(resetOnError: false),
    // Device-local: the keychain item does not migrate through iCloud or
    // backups to another device.
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
    // Legacy login keychain: the data-protection keychain needs entitlements
    // that Developer ID side-loaded builds do not have (docs/agent/apple-signing.md).
    mOptions: MacOsOptions(
      usesDataProtectionKeychain: false,
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read() => _storage.read(key: kStremioVaultKey);

  @override
  Future<void> write(String? value) => value == null
      ? _storage.delete(key: kStremioVaultKey)
      : _storage.write(key: kStremioVaultKey, value: value);
}

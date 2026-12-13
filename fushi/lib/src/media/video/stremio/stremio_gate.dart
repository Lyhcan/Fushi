/// Availability gate for the Stremio integration.
///
/// Two conditions, both required, evaluated **before** anything Stremio is
/// created (no vault read, no native library load, no network):
///
/// 1. the build opted in with `--dart-define=FUSHI_STREMIO=true`
///    ([kStremioBuildEnabled]); the validation route does not exist otherwise;
/// 2. [StoreRestrictedCapability.onlineVideoSource] is available. Stremio addons
///    are third-party content sources loaded at runtime, the same compliance
///    class as the Aniyomi extension host, so iOS never gets them.
///
/// The decision is written here once; consumers ask [isStremioSourcesAvailable]
/// and never test the platform themselves (guard:
/// `test/build/ios_store_compliance_guard_test.dart`).
library;

import 'package:fushi/src/models/store_compliance.dart';

/// Compile-time opt-in. A `const` so a build without the define tree-shakes the
/// whole dev route.
const bool kStremioBuildEnabled = bool.fromEnvironment('FUSHI_STREMIO');

/// Pure form of the gate, for tests that must pin both platforms.
bool stremioAvailableOn({
  required bool buildEnabled,
  required bool onlineVideoSourceAvailable,
}) => buildEnabled && onlineVideoSourceAvailable;

/// Whether the Stremio dev route may be shown and initialised on this build.
bool get isStremioSourcesAvailable => stremioAvailableOn(
  buildEnabled: kStremioBuildEnabled,
  onlineVideoSourceAvailable:
      StoreRestrictedCapability.onlineVideoSource.isAvailable,
);

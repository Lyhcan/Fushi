/// User-facing text of the Stremio validation route.
///
/// English only, on purpose and for now: the route exists only in builds with
/// `--dart-define=FUSHI_STREMIO=true`, and adding keys through
/// `fushi/tool/i18n_sync.dart` needs a script run that was not available when
/// this was written. Every string lives here so the follow-up is one mechanical
/// change: add the keys (commands staged in the hand-off notes), then replace
/// each member below with the matching `t.stremio_*` getter. Nothing outside
/// `media/video/stremio/` and the dev page hard-codes Stremio text.
library;

abstract final class StremioText {
  // Page chrome.
  static const String title = 'Stremio';
  static const String devHint =
      'Validation route (FUSHI_STREMIO build). Addons are third-party sources; '
      'only HTTPS manifests can be installed.';
  static const String openTile = 'Stremio (validation)';
  static const String openTileSubtitle =
      'Account, addons and catalogs from the official Stremio core';

  static const String coreUnavailable =
      'The Stremio core could not be started in this build.';
  static const String unexpected = 'unexpected';

  // Status.
  static const String statusGuest = 'Guest (not signed in)';
  static const String statusSignedIn = 'Signed in';
  static const String statusPendingSync = 'Changes waiting to sync';
  static const String statusBusy = 'Working…';
  static const String cancel = 'Cancel';
  static const String retry = 'Retry';
  static const String dismiss = 'Dismiss';
  static const String sync = 'Sync';

  // Account.
  static const String email = 'Email';
  static const String password = 'Password';
  static const String signIn = 'Sign in';
  static const String signOut = 'Sign out';

  // Addons.
  static const String addons = 'Addons';
  static const String addonsEmpty = 'No addons installed.';
  static const String addonProtected = 'Protected';
  static const String addonUrlHint = 'https://…/manifest.json';
  static const String addonInstall = 'Install';
  static const String addonUninstall = 'Uninstall';
  static const String addonHttpsOnly = 'Only HTTPS manifest URLs are accepted.';

  // Browse.
  static const String catalogs = 'Catalogs';
  static const String genre = 'Genre';
  static const String catalogsEmpty = 'No catalogs: install an addon first.';
  static const String search = 'Search';
  static const String load = 'Load';
  static const String loadMore = 'Load more';
  static const String resultsEmpty = 'Nothing to show.';
  static const String library = 'Library';
  static const String libraryEmpty = 'Your library is empty.';
  static const String continueWatching = 'Continue watching';

  // Item page.
  static const String episodes = 'Episodes';
  static const String play = 'Play';
  static const String favorite = 'Favorite';
  static const String unfavorite = 'Remove favorite';
  static const String noEpisodes = 'No episodes listed.';
  static const String watched = 'Watched';

  // Stream refusals (player failure text). Never include URLs or headers.
  static const String streamNone =
      'No playable stream was returned for this title.';
  static const String streamBlockedHost =
      'The addon returned a stream pointing at this device or a link-local '
      'address; it was refused.';
  static const String streamSensitiveHeaders =
      'The addon requires secret headers (cookies or tokens) that cannot be '
      'scoped safely to one host; the stream was refused.';
  static const String streamBadUrl =
      'The addon returned an invalid stream address.';
  static const String streamMalformedHeaders =
      'The addon returned malformed request headers.';

  /// Actionable text for a core error [code] (the code is already safe to show).
  static String errorFor(String code) =>
      'Stremio request failed ($code). Check your connection and the addon, '
      'then retry.';

  /// Text for a refused stream.
  static String refusal(String rejectionName) => switch (rejectionName) {
    'blockedHost' => streamBlockedHost,
    'sensitiveHeaders' => streamSensitiveHeaders,
    'malformedHeaders' => streamMalformedHeaders,
    'badUrl' => streamBadUrl,
    _ => streamNone,
  };
}

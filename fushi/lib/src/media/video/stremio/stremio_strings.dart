/// English text for the flag-only validation screen. Move these to
/// generated locale keys before enabling the feature by default.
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
  static const String addonHttpsOnly =
      'Only https:// and stremio:// manifest URLs are accepted.';
  static const String addonUrlHintBoth =
      'https:// or stremio://…/manifest.json';
  static const String addonNotUsable = 'Not usable (HTTPS domain required)';
  static const String addonNoResources = 'No resources advertised';
  static const String accountAndAddons = 'Account & Addons';
  static const String accountSheetSubtitle =
      'Sign in, sync and manage the addons of your Stremio account.';
  static String addonCount(int count) =>
      count == 1 ? '1 addon' : '$count addons';
  static const String connectAccountTitle = 'Connect your Stremio account';
  static const String connectAccountBody =
      'Sign in to use your own addons and sync your library. Guest catalogs '
      'keep working without it.';
  static const String connectAccount = 'Connect account';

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
  static const String favorites = 'Favorites';
  static const String history = 'Watch history';

  // Sections.
  static const String sectionHome = 'Home';
  static const String sectionMovies = 'Movies';
  static const String sectionSeries = 'Series';
  static const String sectionAnime = 'Anime';
  static const String sectionLibrary = 'Library';
  static const String sectionChannels = 'Channels';
  static const String sectionTv = 'TV';
  static const String sectionOther = 'Other';

  /// The top-bar label of the section that holds catalog [type] (for the types
  /// without a section of their own): `channel` -> Channels, `tv` -> TV,
  /// `other` -> Other, anything else capitalized.
  static String sectionForType(String type) {
    final String t = type.trim();
    switch (t.toLowerCase()) {
      case '':
      case 'other':
        return sectionOther;
      case 'channel':
        return sectionChannels;
      case 'tv':
        return sectionTv;
      default:
        return '${t[0].toUpperCase()}${t.substring(1)}';
    }
  }

  static const String searchHint = 'Search all catalogs';
  static const String searchClear = 'Clear search';
  static const String searchResults = 'Search results';

  /// Progress of a search that streams in as each addon answers.
  static String searchingAddons(int done, int total) => total <= 0
      ? 'Searching your addons…'
      : 'Searching addons: $done of $total answered';
  static const String browse = 'Browse & genres';
  static const String browseCatalog = 'Catalog';
  static const String browseBack = 'Back to shelves';
  static const String noCatalogsInSection =
      'No catalogs for this section. Install an addon that provides them.';
  static const String shelfFailed = 'Could not load this catalog.';
  static const String shelfLoading = 'Loading…';
  static const String seeAll = 'See all';
  static const String loadMoreCatalogs = 'Load more catalogs';

  // Cinematic cards.
  static const String chooseSource = 'Choose source';
  static const String watch = 'Watch';
  static const String resume = 'Resume';
  static const String details = 'Details';
  static const String save = 'Save';
  static const String saved = 'Saved';
  static const String posterMissing = 'No poster';

  // Item page.
  static const String episodes = 'Episodes';
  static const String play = 'Play';
  static const String favorite = 'Favorite';
  static const String unfavorite = 'Remove favorite';
  static const String noEpisodes = 'No episodes listed.';
  static const String watched = 'Watched';
  static const String upcoming = 'Upcoming';
  static const String today = 'Today';
  static const String tomorrow = 'Tomorrow';
  static String inDays(int days) => days == 1 ? tomorrow : 'In $days days';
  static const String moreActions = 'More actions';
  static const String switchToListView = 'Switch to list view';
  static const String switchToGridView = 'Switch to grid view';
  static const String markWatched = 'Mark as watched';
  static const String markUnwatched = 'Mark as unwatched';
  static const String markWatchedUpToHere = 'Mark watched up to here';
  static String markSeasonWatched(String label) => 'Mark $label as watched';
  static String markSeasonUnwatched(String label) => 'Mark $label as unwatched';
  static const String markAllWatched = 'Mark all as watched';
  static const String markAllUnwatched = 'Mark all as unwatched';
  static String watchedProgress(int watched, int total) =>
      '$watched / $total watched';
  static const String confirmBatchWatchedTitle = 'Mark episodes as watched?';
  static const String confirmBatchUnwatchedTitle =
      'Mark episodes as unwatched?';
  static const String confirmBatchConfirm = 'Confirm';
  static String confirmBatchMessage(
    int count, {
    required bool watched,
    int skippedUpcoming = 0,
  }) {
    final String action = watched ? 'watched' : 'unwatched';
    final String noun = count == 1 ? 'episode' : 'episodes';
    if (skippedUpcoming > 0) {
      final String skippedNoun = skippedUpcoming == 1
          ? 'unreleased episode'
          : 'unreleased episodes';
      return 'Mark $count $noun as $action? $skippedUpcoming $skippedNoun will be skipped.';
    }
    return 'Mark $count $noun as $action?';
  }

  static const String noReleasedEpisodesToMark =
      'No released episodes to mark.';
  static const String detailsLoading = 'Loading details…';
  static const String detailsFailed = 'Could not load the details.';
  static const String season = 'Season';
  static const String seasonAll = 'All';
  static String seasonLabel(int season) =>
      season == 0 ? 'Specials' : 'Season $season';
  static const String episodeNumber = 'Episode';

  // Stream picker.
  static const String pickerTitle = 'Choose a source';
  static const String pickerLoading = 'Asking your addons for streams…';

  /// Streams arrive addon by addon: how many have answered so far.
  static String streamLoading(int answered, int total) => total <= 0
      ? pickerLoading
      : 'Asking your addons: $answered of $total answered';
  static const String pickerRefresh = 'Refresh';
  static const String pickerNoProviders =
      'No installed addon advertises streams for this title. Install or '
      'enable a stream addon, then sync.';
  static const String pickerNoStreams =
      'The addons answered, but returned no streams for this title.';
  static String pickerAll(int count) => 'All ($count)';
  static const String pickerDirectNote =
      'Plays inside Fushi with the immersion tools.';
  static const String pickerMagnetNote =
      'Torrent. Opens the download dialog; Fushi does not stream torrents.';
  static const String pickerExternalNote =
      'This stream opens in another app and cannot play inside Fushi.';
  static const String pickerRefusedNote =
      'Fushi refused this stream for safety or because it is unusable.';
  static const String pickerDownloadsUnavailable =
      'Downloads are not available on this platform.';
  static const String kindDirect = 'Direct';
  static const String kindMagnet = 'Torrent';
  static const String kindExternal = 'External';
  static const String kindRefused = 'Refused';
  static const String providerUnknown = 'Addon';

  // Auto-pick (keeping the source the user watched last).
  static const String sources = 'Sources';
  static String autoPickWaiting(String provider) => 'Waiting for $provider…';
  static const String autoPickKeeping = 'Keeping the source you were watching.';
  static const String autoPickFallbackNotice =
      'Your usual source did not answer, so here is the full list.';

  // Settings page.
  static const String settingsTitle = 'Stremio';
  static const String settingsRowSubtitle =
      'Account, addons, categories and playback';
  static const String settingsAccountSection = 'Account & sync';
  static const String autoSync = 'Auto-sync';
  static const String autoSyncHint =
      'Refresh your library and addons in the background when you open '
      'Stremio, come back to the app or finish watching.';
  static const String settingsNotAvailable =
      'Stremio is not available in this build.';
  static const String settingsStarting = 'Starting the Stremio core…';
  static const String addonsSection = 'Addons';
  static const String addonsOrderHint =
      'Addons are asked in this order. When you are signed in the order is '
      'saved to your Stremio account.';
  static const String addonMoveUp = 'Move up';
  static const String addonMoveDown = 'Move down';
  static const String addonConfigure = 'Configure';
  static const String addonEnabled = 'Enabled';
  static const String addonDisabledTag = 'Disabled';
  static String addonVersion(String version) => 'v$version';
  static const String addonConfigureFailed =
      'Could not open the configuration page.';
  static const String addonInstallSection = 'Install an addon';
  static const String categoriesSection = 'Top bar categories';
  static const String categoriesHint =
      'Choose which categories appear in the top bar. Home is always shown.';
  static const String categoryAlwaysShown = 'Always shown';
  static const String catalogsSection = 'Catalogs';
  static const String catalogsManagerHint =
      'Hide the catalogs you do not want as shelves. Search is not affected.';
  static const String catalogsNone = 'No catalogs from your enabled addons.';
  static const String catalogVisible = 'Visible';
  static const String catalogHidden = 'Hidden';
  static const String showAllCatalogs = 'Show all hidden catalogs';
  static String catalogsHiddenCount(int count) =>
      count == 1 ? '1 catalog hidden' : '$count catalogs hidden';
  static const String playbackSection = 'Playback';
  static const String autoPickLast = 'Auto-select last provider';
  static const String autoPickLastHint =
      'Watch keeps the addon (and quality) you watched last, and shows the '
      'full list when it does not answer.';
  static const String clearRememberedSources = 'Clear remembered sources';
  static const String rememberedSourcesCleared = 'Remembered sources cleared.';
  static const String hideCatalog = 'Hide';

  // Stream refusals (player failure text). Never include URLs or headers.
  static const String streamNone =
      'No playable stream was returned for this title.';
  static const String streamExternalOnly =
      'Only links for other apps were returned for this title.';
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
  static String errorFor(String code) => switch (code) {
    'credentials' => 'Check your email address and password.',
    'expired' => 'Your Stremio session expired. Sign in again.',
    'storage' => 'Unable to access secure storage. Check the device keyring.',
    'conflict' || 'stale' => 'Your addons changed. Sync and try again.',
    'manifest' => 'Check the addon manifest and its HTTPS address.',
    'sync_required' => 'Sync your library before changing this item.',
    'installed' => 'This addon is already installed.',
    'filter' => 'Check the filters required by this catalog.',
    'cancelled' => 'Request cancelled.',
    'native' || 'abi' => coreUnavailable,
    'unavailable' => 'No provider could load this request.',
    _ => 'Stremio request failed ($code). Check your connection and try again.',
  };

  /// Text for a refused stream.
  static String refusal(String rejectionName) => switch (rejectionName) {
    'blockedHost' => streamBlockedHost,
    'sensitiveHeaders' => streamSensitiveHeaders,
    'malformedHeaders' => streamMalformedHeaders,
    'badUrl' => streamBadUrl,
    _ => streamNone,
  };
}

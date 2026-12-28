/// The Stremio validation route: a Nuvio-inspired, cinematic front end for the
/// official Stremio core.
///
/// Reachable only in builds with `--dart-define=FUSHI_STREMIO=true` and only
/// where [StoreRestrictedCapability.onlineVideoSource] is available
/// ([isStremioSourcesAvailable]). The gate is checked in [initState] **before**
/// anything starts, so a build without the flag pays nothing and a gated-off
/// platform never touches Stremio.
///
/// **A warm session.** The page does not own the core: the app-wide
/// `StremioSessionHub` does. It is created the first time this tab (or the
/// Stremio settings) opens and then stays up, so leaving the tab only stops the
/// page's own progressive jobs and coming back is instant: the signed-in
/// account, "Continue watching" and the shelves already fetched are on screen
/// in the first frame, with no "connect your account" flash. Until the core is
/// up the page shows a plain loader, never the guest banner.
///
/// A compact top bar carries the category pills (Home, Movies, Series, Anime,
/// other catalog types, Library; the ones the user hid in the settings are
/// left out, Home never) and the Search, Sync and Account & settings actions.
/// Under it: a 16:9 hero spotlight and horizontal poster shelves.
///
/// Everything that depends on addons is **progressive**: shelves are requested
/// in batches of [_kShelfBatchSize] and each one is drawn the moment its addon
/// answers; a search lists titles as every addon replies, with its progress;
/// the stream picker (on the detail page) fills in the same way. Those jobs
/// hold the core's serial request queue, so they are cancelled before anything
/// else is asked of the core (opening a title, signing in, syncing) and the
/// shelves that were cut short are resumed afterwards. They also stop while the
/// tab is not on screen and resume when it comes back.
///
/// The page's view model (sections, ordered catalogs, the hero, the library
/// lists) is memoized on the identity of the core's catalog and library lists
/// and on the preferences' revision, so an arriving shelf redraws only what
/// changed.
///
/// It can be mounted standalone (a page with its own scaffold) or `embedded` in
/// the video library shell, which then provides the floating header.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fushi/i18n/strings.g.dart' show LocaleSettings;
import 'package:fushi/src/focus/fushi_focus_pane.dart';
import 'package:fushi/src/focus/fushi_focus_scroll.dart';
import 'package:fushi/src/media/video/stremio/stremio_gate.dart';
import 'package:fushi/src/media/video/stremio/stremio_media_detail_page.dart';
import 'package:fushi/src/media/video/stremio/stremio_prefs.dart';
import 'package:fushi/src/media/video/stremio/stremio_secure_vault.dart';
import 'package:fushi/src/media/video/stremio/stremio_session_hub.dart';
import 'package:fushi/src/media/video/stremio/stremio_settings_page.dart'
    show StremioSettingsPage;
import 'package:fushi/src/media/video/stremio/stremio_strings.dart';
import 'package:fushi/src/media/video/stremio/stremio_video_client.dart'
    show stremioPlayerVideoId, stremioProgressFraction;
import 'package:fushi/src/models/app_model.dart';
import 'package:fushi/src/shortcuts/gamepad_service.dart'
    show gamepadMoveFocusInDirection;
import 'package:fushi/src/utils/adaptive/adaptive_widgets.dart';
import 'package:fushi/src/utils/components/fushi_floating_chrome.dart';
import 'package:fushi/src/utils/components/fushi_hover_lift.dart';
import 'package:fushi/src/utils/components/fushi_icon_button.dart';
import 'package:fushi/src/utils/components/fushi_inline_notice.dart';
import 'package:fushi/src/utils/components/fushi_material_components.dart';
import 'package:fushi/src/utils/components/fushi_press_scale.dart';
import 'package:fushi/src/utils/components/fushi_section_title.dart';
import 'package:fushi/src/utils/components/fushi_staggered_entrance.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_buttons.dart';
import 'package:fushi/src/utils/components/glass/fushi_icon.dart';
import 'package:fushi/src/utils/components/section_visibility.dart';
import 'package:fushi/src/utils/fushi_icons.dart';
import 'package:fushi_stremio/fushi_stremio.dart';
import 'package:material_ui/material_ui.dart';

/// Catalogs requested together (one progressive request). It matches the number
/// of requests the core runs in parallel.
const int _kShelfBatchSize = 6;

/// Most catalogs a section loads as shelves; the rest stay reachable through
/// "Browse & genres". The hub keeps more shelves warm
/// ([kStremioShelfCacheLimit]) than a section can show, so the active section
/// never evicts itself.
const int _kShelfMaxWindow = 24;

const double _kPosterWidth = 124;

/// Width of one slot of a shelf: the poster and the gap after it. A fixed slot
/// lets the horizontal list lay out without measuring its children.
const double _kPosterSlot = _kPosterWidth + 12;

/// 2:3 art for [_kPosterWidth].
const double _kPosterArtHeight = 186;

/// Widest a poster cell of a grid grows before another column is added.
const double _kGridCellMax = 150;

/// Side padding of the page's slivers.
const double _kPageInset = 16;

const String _homeId = kStremioHomeSectionId;
const String _libraryId = kStremioLibrarySectionId;

/// Hover lift needs a pointer; on a phone it would only cost a mouse region per
/// poster.
bool get _useHoverLift =>
    defaultTargetPlatform != TargetPlatform.android &&
    defaultTargetPlatform != TargetPlatform.iOS;

/// Entry row for the video "Sources" view. Rendered only when
/// [isStremioSourcesAvailable] (the caller checks; this widget re-checks so it
/// can never be mounted on a gated-off build).
class StremioSourcesEntry extends StatelessWidget {
  const StremioSourcesEntry({super.key});

  @override
  Widget build(BuildContext context) {
    if (!isStremioSourcesAvailable) return const SizedBox.shrink();
    return FushiListItem(
      leading: const FushiIcon(FushiIcons.globe),
      title: const Text(StremioText.openTile),
      subtitle: const Text(StremioText.openTileSubtitle),
      trailing: const FushiIcon(FushiIcons.chevronRight),
      onTap: () => Navigator.of(context).push(
        adaptivePageRoute<void>(
          context: context,
          builder: (BuildContext context) => const StremioDevPage(),
        ),
      ),
    );
  }
}

/// One entry of the category strip.
class _Section {
  const _Section({
    required this.id,
    required this.label,
    required this.catalogs,
  });

  final String id;
  final String label;

  /// Browsable, visible catalogs that belong to the section (all of them for
  /// Home).
  final List<StremioCatalog> catalogs;
}

/// The title the hero spotlights.
class _HeroData {
  const _HeroData({required this.item, this.entry});

  final MediaItem item;

  /// Set for a title being watched: the hero then offers to resume it.
  final LibraryEntry? entry;
}

class StremioDevPage extends ConsumerStatefulWidget {
  const StremioDevPage({super.key, this.embedded = false});

  /// Mounted inside the video library shell, which supplies the floating
  /// header and the top inset: no scaffold of its own.
  final bool embedded;

  @override
  ConsumerState<StremioDevPage> createState() => _StremioDevPageState();
}

class _StremioDevPageState extends ConsumerState<StremioDevPage>
    with WidgetsBindingObserver {
  late final AppModel _appModel = ref.read(appProvider);

  /// The app-wide session. Only touched after the gate (see [initState]).
  late final StremioSessionHub _hub = StremioSessionHub.instance;

  /// The hub (and the lifecycle observer) is attached.
  bool _attached = false;

  /// The tab is on screen. False while it sits offstage in the shell, or under
  /// another route: nothing is requested from the core meanwhile.
  bool _visible = true;

  /// True while an action started by this page is running.
  bool _busy = false;
  String? _error;
  Future<void> Function()? _retry;

  /// Active poster focus nodes keyed by `type:id` so returning with gamepad B
  /// from details restores focus to the exact poster even after rebuilds.
  final Map<String, FocusNode> _activePosterNodes = <String, FocusNode>{};

  /// Last account state seen, to drop browse results when it changes.
  bool _wasAuthenticated = false;

  /// The hub epoch this page's shelf state belongs to. When the hub moves on
  /// (account or addons changed) the failed marks and the window are reset.
  int _syncedEpoch = 0;

  /// A page (a title's, the settings) is open on top of this one: nothing is
  /// requested from the core meanwhile (it would queue behind that page's own
  /// requests).
  bool _coveredByRoute = false;

  final TextEditingController _query = TextEditingController();

  String _sectionId = _homeId;
  bool _searchOpen = false;
  bool _bannerDismissed = false;

  // Cross-catalog search: results stream in as each addon answers. Null results
  // = not showing a search.
  List<MediaItem>? _searchResults;
  StreamSubscription<StremioSearchUpdate>? _searchSub;
  int _searchRun = 0;
  bool _searching = false;
  int _searchAnswered = 0;
  int _searchTotal = 0;

  // The catalog picked in "Browse & genres", with its paged results.
  StremioCatalog? _catalog;
  List<MediaItem> _results = const <MediaItem>[];
  bool _hasMore = false;
  String? _genre;

  // Shelves: one first page per catalog, requested in batches through one
  // progressive job. The fetched pages live in the hub (so they stay warm); the
  // page keeps only what is transient.

  /// How many catalogs of the active section are shown as shelves.
  int _shelfWindow = _kShelfBatchSize;
  final Set<String> _shelfFailed = <String>{};

  /// Shelves of the running batch that have not answered yet.
  final Set<String> _shelfPending = <String>{};
  StreamSubscription<StremioShelfEvent>? _shelfSub;
  int _shelfRun = 0;

  /// Bumped whenever a shelf arrives or the shelf state is reset (hero memo).
  int _shelfVersion = 0;

  // ── memoized view model ──────────────────────────────────────────────────

  List<StremioCatalog>? _catalogsMemo;
  int _prefsRevisionMemo = -1;
  List<_Section> _sectionsMemo = const <_Section>[];
  final Map<String, List<StremioCatalog>> _orderedMemo =
      <String, List<StremioCatalog>>{};
  final Map<String, List<StremioCatalog>> _windowMemo =
      <String, List<StremioCatalog>>{};

  List<LibraryEntry>? _libraryMemo;
  List<LibraryEntry> _watchingMemo = const <LibraryEntry>[];
  List<LibraryEntry> _favoritesMemo = const <LibraryEntry>[];
  List<LibraryEntry> _historyMemo = const <LibraryEntry>[];
  Set<String> _savedIds = const <String>{};

  Object? _heroKey;
  _HeroData? _heroMemo;

  @override
  void initState() {
    super.initState();
    // The gate comes first: nothing below runs on a gated-off build.
    if (!isStremioSourcesAvailable) return;
    WidgetsBinding.instance.addObserver(this);
    _hub.addListener(_onHubChanged);
    _attached = true;
    // A warm hub: the page starts from the hub's state in its first frame.
    _syncedEpoch = _hub.epoch;
    _wasAuthenticated = _hub.client?.authenticated ?? false;
    unawaited(_start());
  }

  /// The hub is created by the first page that needs it; once it is up this
  /// returns at once and only the shelves still missing are requested.
  Future<void> _start() async {
    await _hub.ensureInitialized(_appModel, openStremioCore);
    if (!mounted) return;
    _syncedEpoch = _hub.epoch;
    _wasAuthenticated = _hub.client?.authenticated ?? false;
    _update(() {});
    if (!_hub.initialized) return;
    _pumpShelves();
    // Only for a tab that is on screen: a start finishing after the user moved
    // on must not refresh in the background; the next visit does it.
    if (_visible && !_hub.hasForegroundRoute)
      unawaited(_hub.syncIfAutoSyncDue());
  }

  StremioClient? get _client => _hub.client;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_attached) return;
    final bool visible =
        TickerMode.of(context) && SectionVisibility.of(context);
    if (visible == _visible) return;
    _visible = visible;
    if (!visible) {
      // Leaving the tab: stop the page's own jobs (the results already on
      // screen stay), keep the warm session.
      _stopStreams();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((Duration _) {
      if (!mounted || !_visible || !_hub.initialized) return;
      // Another page may have filled the hub's shelves while this one was away.
      _update(() => _shelfVersion++);
      _syncBrowseWithCore();
      _pumpShelves();
      if (!_hub.hasForegroundRoute) unawaited(_hub.syncIfAutoSyncDue());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _visible && _hub.initialized) {
      unawaited(_hub.syncIfAutoSyncDue());
    }
  }

  void _update(VoidCallback change) {
    if (!mounted) return;
    setState(change);
  }

  /// The hub changed: an action finished, the account or the addons moved, or a
  /// preference was edited (in the settings or with a "Hide").
  void _onHubChanged() {
    if (!mounted) return;
    if (_hub.initialized && _hub.epoch != _syncedEpoch) {
      _syncedEpoch = _hub.epoch;
      _stopStreams();
      _shelfWindow = _kShelfBatchSize;
      _shelfFailed.clear();
      _shelfVersion++;
    }
    if (_hub.hasForegroundRoute) {
      _stopStreams();
    }
    if (_hub.initialized) _syncBrowseWithCore();
    if (_visible) setState(() {});
    _pumpShelves();
  }

  void _fail(String message, {Future<void> Function()? retry}) {
    _update(() {
      _error = message;
      _retry = retry;
    });
  }

  /// A catalog the page may show: browsable and not hidden by the user.
  bool _catalogAllowed(StremioCatalog catalog) =>
      catalog.browsable &&
      !(_hub.prefs?.hiddenCatalogs.contains(catalog.catalogKey) ?? false);

  /// Drops browse results that no longer belong to the core's state: after an
  /// account change (sign in/out, expired session) everything, otherwise only
  /// a catalog that was uninstalled, switched off or hidden.
  void _syncBrowseWithCore() {
    final StremioClient? client = _client;
    if (client == null || !mounted) return;
    final bool authenticated = client.authenticated;
    final StremioCatalog? current = _catalog;
    final StremioCatalog? live = current == null
        ? null
        : _liveCatalog(client, current);
    if (authenticated != _wasAuthenticated ||
        (current != null && (live == null || !_catalogAllowed(live)))) {
      _wasAuthenticated = authenticated;
      _update(_resetBrowse);
      _pumpShelves();
      return;
    }
    if (live != null && !identical(live, current)) {
      _update(() => _catalog = live);
    }
  }

  /// The core's current instance of [catalog] (it is rebuilt on sync), or null.
  static StremioCatalog? _liveCatalog(
    StremioClient client,
    StremioCatalog catalog,
  ) {
    for (final StremioCatalog candidate in client.catalogs) {
      if (candidate.catalogKey == catalog.catalogKey) return candidate;
    }
    return null;
  }

  /// Forgets the picked catalog, its genre and its results.
  void _clearBrowseSelection() {
    _catalog = null;
    _genre = null;
    _results = const <MediaItem>[];
    _hasMore = false;
  }

  /// Forgets everything that belongs to the previous account or addon set:
  /// picked catalog, search, the shelf state. Call inside `_update`.
  void _resetBrowse() {
    _stopStreams();
    _clearBrowseSelection();
    _query.clear();
    _searchOpen = false;
    _searchResults = null;
    _shelfWindow = _kShelfBatchSize;
    _shelfFailed.clear();
    _shelfVersion++;
  }

  /// Runs [action], showing a value-free error on failure.
  ///
  /// Progressive jobs are stopped first (they hold the core's serial queue, so
  /// [action] would wait behind a slow addon) and the shelves they had not
  /// finished are resumed afterwards.
  ///
  /// With [retryable] the failed action stays reachable through a "Retry"
  /// button, so the closure must never capture a secret. (Sign-in and addon
  /// install live in the settings page, which has no retry at all.)
  Future<void> _run(
    Future<void> Function() action, {
    bool retryable = true,
  }) async {
    if (!mounted) return;
    _stopStreams();
    _update(() {
      _busy = true;
      _error = null;
      _retry = null;
    });
    try {
      await action();
    } on Object catch (e) {
      _fail(
        describeStremioError(e),
        retry: retryable ? () => _run(action) : null,
      );
    } finally {
      _update(() => _busy = false);
      _pumpShelves();
    }
  }

  /// Stops every progressive job, telling the core to abandon the addons that
  /// have not answered. Results already received stay on screen.
  void _stopStreams() {
    _stopShelves();
    _stopSearch();
  }

  void _stopShelves() {
    _shelfRun++;
    final StreamSubscription<StremioShelfEvent>? sub = _shelfSub;
    _shelfSub = null;
    if (sub != null) unawaited(sub.cancel());
    _shelfPending.clear();
  }

  void _stopSearch() {
    _searchRun++;
    final StreamSubscription<StremioSearchUpdate>? sub = _searchSub;
    _searchSub = null;
    if (sub != null) unawaited(sub.cancel());
    _searching = false;
  }

  /// The "Cancel" next to the busy indicator.
  void _cancelAll(StremioClient client) {
    _stopStreams();
    client.cancel();
    _update(() {});
  }

  @override
  void dispose() {
    if (_attached) {
      _hub.removeListener(_onHubChanged);
      WidgetsBinding.instance.removeObserver(this);
    }
    // The page's own jobs stop; the session (the core, the account, the warm
    // shelves) belongs to the hub and stays up for the next time.
    _stopStreams();
    _query.dispose();
    super.dispose();
  }

  // ── sections ─────────────────────────────────────────────────────────────

  static bool _mentionsAnime(StremioCatalog c) =>
      c.name.toLowerCase().contains('anime') ||
      c.id.toLowerCase().contains('anime');

  /// Home and Library always (Library unless the user hid it); Movies, Series
  /// and Anime when a browsable catalog of that kind exists (anime also by
  /// name, so addons that file it under movie or series are found); one section
  /// for every other catalog type. Addon lists (`addon_catalog`), unusable and
  /// switched-off addons, and the catalogs and categories the user hid never
  /// appear.
  List<_Section> _buildSections(
    StremioClient client,
    Set<String> hiddenCatalogs,
    Set<String> hiddenSections,
  ) {
    final List<StremioCatalog> all = <StremioCatalog>[
      for (final StremioCatalog c in client.catalogs)
        if (c.browsable && !hiddenCatalogs.contains(c.catalogKey)) c,
    ];
    final List<StremioCatalog> movies = <StremioCatalog>[
      for (final StremioCatalog c in all)
        if (c.type == 'movie') c,
    ];
    final List<StremioCatalog> series = <StremioCatalog>[
      for (final StremioCatalog c in all)
        if (c.type == 'series') c,
    ];
    final List<StremioCatalog> anime = <StremioCatalog>[
      for (final StremioCatalog c in all)
        if (c.type == 'anime' || _mentionsAnime(c)) c,
    ];
    const Set<String> named = <String>{'movie', 'series', 'anime'};
    final List<String> otherTypes = <String>[];
    for (final StremioCatalog c in all) {
      if (!named.contains(c.type) && !otherTypes.contains(c.type)) {
        otherTypes.add(c.type);
      }
    }
    final List<_Section> sections = <_Section>[
      _Section(id: _homeId, label: StremioText.sectionHome, catalogs: all),
      if (movies.isNotEmpty)
        _Section(
          id: kStremioMoviesSectionId,
          label: StremioText.sectionMovies,
          catalogs: movies,
        ),
      if (series.isNotEmpty)
        _Section(
          id: kStremioSeriesSectionId,
          label: StremioText.sectionSeries,
          catalogs: series,
        ),
      if (anime.isNotEmpty)
        _Section(
          id: kStremioAnimeSectionId,
          label: StremioText.sectionAnime,
          catalogs: anime,
        ),
      for (final String type in otherTypes)
        _Section(
          id: stremioTypeSectionId(type),
          label: StremioText.sectionForType(type),
          catalogs: <StremioCatalog>[
            for (final StremioCatalog c in all)
              if (c.type == type) c,
          ],
        ),
      const _Section(
        id: _libraryId,
        label: StremioText.sectionLibrary,
        catalogs: <StremioCatalog>[],
      ),
    ];
    return <_Section>[
      for (final _Section s in sections)
        if (s.id == _homeId || !hiddenSections.contains(s.id)) s,
    ];
  }

  /// The sections, rebuilt only when the core's catalog list is replaced or a
  /// preference changed (the list is never mutated, so identity says it all).
  List<_Section> _sections(StremioClient client) {
    final StremioPrefsStore? prefs = _hub.prefs;
    final int revision = prefs?.revision ?? 0;
    if (identical(_catalogsMemo, client.catalogs) &&
        _prefsRevisionMemo == revision) {
      return _sectionsMemo;
    }
    _catalogsMemo = client.catalogs;
    _prefsRevisionMemo = revision;
    _orderedMemo.clear();
    _windowMemo.clear();
    return _sectionsMemo = _buildSections(
      client,
      prefs?.hiddenCatalogs ?? const <String>{},
      prefs?.hiddenSections ?? const <String>{},
    );
  }

  _Section _activeSection(List<_Section> sections) {
    for (final _Section s in sections) {
      if (s.id == _sectionId) return s;
    }
    return sections.first;
  }

  void _selectSection(String id) {
    if (id == _sectionId && _searchResults == null && _catalog == null) return;
    _stopStreams();
    FushiFloatingChromeScope.maybeOf(context)?.resetToTop();
    _update(() {
      _sectionId = id;
      _searchResults = null;
      _clearBrowseSelection();
      _shelfWindow = _kShelfBatchSize;
    });
    _pumpShelves();
  }

  void _onSectionChipActivated(
    BuildContext chipContext,
    String id, {
    required bool alreadyActive,
  }) {
    if (!alreadyActive) {
      _selectSection(id);
      return;
    }
    if (FocusManager.instance.highlightMode == FocusHighlightMode.traditional) {
      final BuildContext targetContext =
          FocusManager.instance.primaryFocus?.context ?? chipContext;
      gamepadMoveFocusInDirection(targetContext, TraversalDirection.down);
    }
  }

  /// The user's library lists, rebuilt only when the core replaces its library.
  void _ensureLibrary(StremioClient client) {
    final List<LibraryEntry> library = client.library;
    if (identical(_libraryMemo, library)) return;
    _libraryMemo = library;
    _watchingMemo = <LibraryEntry>[
      for (final LibraryEntry e in library)
        if (e.continueWatching) e,
    ];
    _favoritesMemo = <LibraryEntry>[
      for (final LibraryEntry e in library)
        if (e.favorite) e,
    ];
    _historyMemo = <LibraryEntry>[
      for (final LibraryEntry e in library)
        if (e.watched || e.positionMs > 0) e,
    ];
    _savedIds = <String>{
      for (final LibraryEntry e in _favoritesMemo) e.item.id,
    };
  }

  // ── shelves ──────────────────────────────────────────────────────────────

  /// First catalog of every type, then the rest in the addons' order, so Home
  /// is not six movie lists.
  static List<StremioCatalog> _interleaved(List<StremioCatalog> catalogs) {
    final Set<String> types = <String>{};
    final List<StremioCatalog> first = <StremioCatalog>[];
    final List<StremioCatalog> rest = <StremioCatalog>[];
    for (final StremioCatalog c in catalogs) {
      (types.add(c.type) ? first : rest).add(c);
    }
    return <StremioCatalog>[...first, ...rest];
  }

  List<StremioCatalog> _orderedCatalogs(_Section section) =>
      _orderedMemo[section.id] ??= section.id == _homeId
      ? _interleaved(section.catalogs)
      : section.catalogs;

  /// The catalogs shown as shelves in [section]: the first [_shelfWindow].
  List<StremioCatalog> _shelfCatalogsFor(_Section section) {
    if (section.id == _libraryId) return const <StremioCatalog>[];
    return _windowMemo['${section.id}|$_shelfWindow'] ??= () {
      final List<StremioCatalog> ordered = _orderedCatalogs(section);
      return ordered.length <= _shelfWindow
          ? ordered
          : ordered.sublist(0, _shelfWindow);
    }();
  }

  bool _hasMoreCatalogs(_Section section) =>
      section.id != _libraryId &&
      _shelfWindow < _kShelfMaxWindow &&
      _orderedCatalogs(section).length > _shelfWindow;

  void _loadMoreCatalogs() {
    _update(() {
      final int next = _shelfWindow + _kShelfBatchSize;
      _shelfWindow = next > _kShelfMaxWindow ? _kShelfMaxWindow : next;
    });
    _pumpShelves();
  }

  /// Requests, in one progressive job, the shelves of the active section that
  /// are neither cached in the hub nor failed. Each is drawn when its addon
  /// answers. A job already running returns at once; when it ends this runs
  /// again, so the section the user moved to (or a larger window) is picked up.
  void _pumpShelves() {
    final StremioClient? client = _client;
    // While an action runs (this page's, or the hub's: sign-in, sync, install)
    // nothing may be queued ahead of it: a shelf job would hold the core's
    // serial queue and the action would wait behind the slowest addon. The end
    // of the action notifies again, which pumps the shelves back.
    if (!mounted ||
        client == null ||
        !_visible ||
        _shelfSub != null ||
        _coveredByRoute ||
        _hub.hasForegroundRoute ||
        _busy ||
        _hub.busy) {
      return;
    }
    // Search results and a picked catalog replace the shelves on screen.
    if (_searchResults != null || _catalog != null) return;
    final _Section section = _activeSection(_sections(client));
    final List<StremioCatalog> batch = <StremioCatalog>[
      for (final StremioCatalog c in _shelfCatalogsFor(section))
        if (_hub.shelf(c.catalogKey) == null &&
            !_shelfFailed.contains(c.catalogKey))
          c,
    ];
    if (batch.isEmpty) return;
    final int epoch = _hub.epoch;
    final int run = ++_shelfRun;
    final List<String> keys = <String>[
      for (final StremioCatalog c in batch) c.catalogKey,
    ];
    final Set<int> answered = <int>{};
    _update(() {
      _shelfPending
        ..clear()
        ..addAll(keys);
    });
    _shelfSub = client
        .watchShelves(<({StremioCatalog catalog, String? genre})>[
          for (final StremioCatalog c in batch)
            (catalog: c, genre: _genreFor(c, null)),
        ])
        .listen(
          (StremioShelfEvent event) {
            if (!mounted || run != _shelfRun || epoch != _hub.epoch) return;
            if (event.slot < 0 || event.slot >= keys.length) return;
            answered.add(event.slot);
            final String key = keys[event.slot];
            _update(() {
              _shelfPending.remove(key);
              if (event.error != null && event.items.isEmpty) {
                _shelfFailed.add(key);
              } else {
                _hub.putShelf(epoch, key, event.items);
              }
              _shelfVersion++;
            });
          },
          onError: (Object _) => _endShelfRun(run, epoch, keys, answered),
          onDone: () => _endShelfRun(run, epoch, keys, answered),
        );
  }

  void _endShelfRun(int run, int epoch, List<String> keys, Set<int> answered) {
    if (!mounted || run != _shelfRun) return;
    _shelfSub = null;
    _update(() {
      _shelfPending.clear();
      // An addon that never answered is a failed shelf (with a Retry), not a
      // placeholder that spins forever.
      if (epoch == _hub.epoch) {
        for (int i = 0; i < keys.length; i++) {
          if (!answered.contains(i)) _shelfFailed.add(keys[i]);
        }
      }
      _shelfVersion++;
    });
    _pumpShelves();
  }

  void _retryShelf(String key) {
    _update(() => _shelfFailed.remove(key));
    _pumpShelves();
  }

  /// "Hide" on a shelf that failed: the catalog leaves every shelf list until
  /// it is shown again in the settings.
  void _hideCatalog(StremioCatalog catalog) {
    final StremioPrefsStore? prefs = _hub.prefs;
    if (prefs == null) return;
    unawaited(prefs.setCatalogHidden(catalog.catalogKey, true));
  }

  // ── actions ──────────────────────────────────────────────────────────────

  /// [wanted] if the catalog lists it; the first genre when the catalog
  /// requires one (`genre` or `Genre`); otherwise none.
  static String? _genreFor(StremioCatalog catalog, String? wanted) {
    final List<String> genres = catalog.genres;
    if (wanted != null && genres.contains(wanted)) return wanted;
    if (genres.isNotEmpty && _requiresGenre(catalog)) return genres.first;
    return null;
  }

  static bool _requiresGenre(StremioCatalog catalog) => catalog.requiredFilters
      .any((String filter) => filter.toLowerCase() == 'genre');

  /// Opens [catalog] in "Browse & genres": its first page (or the next with
  /// [more]) as a grid.
  Future<void> _load(
    StremioClient client, {
    required bool more,
    StremioCatalog? catalog,
  }) async {
    final StremioCatalog? target = catalog ?? _catalog;
    if (target == null) return;
    // Another catalog starts without the previous one's genre, except where
    // the catalog cannot be browsed without one.
    final bool switching = catalog != null && !identical(catalog, _catalog);
    final String? genre = _genreFor(target, switching ? null : _genre);
    final int skip = more ? _results.length : 0;
    if (switching) {
      // Show the catalog at once; its page follows.
      _stopStreams();
      _update(() {
        _catalog = target;
        _genre = genre;
        _results = const <MediaItem>[];
        _hasMore = false;
        _searchResults = null;
      });
    }
    await _run(() async {
      final List<MediaItem> page = await client.browse(
        target,
        genre: genre,
        skip: skip,
      );
      _update(() {
        _catalog = target;
        _genre = genre;
        _results = more ? <MediaItem>[..._results, ...page] : page;
        _hasMore = target.paginated && page.isNotEmpty;
      });
    });
  }

  Future<void> _pickGenre(StremioClient client, String? genre) async {
    if (_catalog == null) return;
    final String? previous = _genre;
    _update(() => _genre = genre);
    await _load(client, more: false);
    // A failed load keeps the results (and so the genre) of the last good one.
    if (mounted && _error != null) _update(() => _genre = previous);
  }

  void _closeBrowse() {
    _update(_clearBrowseSelection);
    _pumpShelves();
  }

  // ── search ───────────────────────────────────────────────────────────────

  void _toggleSearch() {
    if (_searchOpen) {
      _closeSearch();
    } else {
      FushiFloatingChromeScope.maybeOf(context)?.show();
      _update(() => _searchOpen = true);
    }
  }

  void _closeSearch() {
    _stopSearch();
    _query.clear();
    _update(() {
      _searchOpen = false;
      _searchResults = null;
    });
    _pumpShelves();
  }

  /// Searches every addon at once; titles are listed as each one answers.
  void _searchAll(StremioClient client) {
    final String query = _query.text.trim();
    if (query.isEmpty) return;
    _stopStreams();
    final int run = ++_searchRun;
    _update(() {
      _clearBrowseSelection();
      _error = null;
      _retry = null;
      _searchResults = const <MediaItem>[];
      _searching = true;
      _searchAnswered = 0;
      _searchTotal = 0;
    });
    _searchSub = client
        .watchSearch(query)
        .listen(
          (StremioSearchUpdate update) {
            if (!mounted || run != _searchRun) return;
            _update(() {
              _searchResults = update.items;
              _searchAnswered = update.completed;
              _searchTotal = update.total;
              _searching = !update.done;
            });
          },
          onError: (Object error) {
            if (!mounted || run != _searchRun) return;
            _searchSub = null;
            _update(() => _searching = false);
            _fail(describeStremioError(error));
          },
          onDone: () {
            if (!mounted || run != _searchRun) return;
            _searchSub = null;
            _update(() => _searching = false);
          },
        );
  }

  /// The "Clear" of the search field: back to the page, search stays open.
  void _clearSearch() {
    _stopSearch();
    _query.clear();
    _update(() => _searchResults = null);
    _pumpShelves();
  }

  /// "Cancel" while a search is running: what has been found stays.
  void _cancelSearch() {
    _stopSearch();
    _update(() {});
  }

  // ── navigation ───────────────────────────────────────────────────────────

  Future<void> _open(
    StremioClient client,
    MediaItem item, {
    StremioVideo? video,
    bool pick = false,
  }) async {
    // The title's details and streams are asked of the core next; a shelf or
    // search still running would hold the queue ahead of them.
    final String? activeVideoId =
        video?.id ?? (item.type == 'movie' ? item.id : null);
    final bool shouldRestoreFocus =
        FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
    final FocusNode? originFocusNode = FocusManager.instance.primaryFocus;
    final String restoreKey = '${item.type}:${item.id}';
    _stopStreams();
    _coveredByRoute = true;
    _hub.beginForegroundRoute();
    final VoidCallback? clearDetail =
        activeVideoId != null && activeVideoId.isNotEmpty
        ? _hub.registerActiveDetailVideo(
            stremioPlayerVideoId(item.type, activeVideoId),
          )
        : null;
    try {
      await Navigator.of(context).push(
        adaptivePageRoute<void>(
          context: context,
          builder: (BuildContext context) => StremioMediaDetailPage(
            client: client,
            item: item,
            appModel: _appModel,
            initialVideo: video,
            openPickerOnLoad: pick,
            sourceMemory: _hub.sourceMemory,
            prefs: _hub.prefs,
            autoPickEnabled: _hub.prefs?.autoPickLastProvider ?? false,
            onPlaybackEnded: () =>
                _hub.syncIfAutoSyncDue(forceAfterPlayback: true),
          ),
        ),
      );
    } finally {
      _coveredByRoute = false;
      clearDetail?.call();
      _hub.endForegroundRoute();
    }
    if (!mounted) return;
    // Progress and favorites may have changed while the player was open; the
    // shelves cut short on the way in resume.
    _update(() {});
    _pumpShelves();
    if (shouldRestoreFocus ||
        FocusManager.instance.highlightMode == FocusHighlightMode.traditional) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (originFocusNode != null &&
            originFocusNode.context != null &&
            originFocusNode.context!.mounted &&
            originFocusNode.canRequestFocus) {
          originFocusNode.requestFocus();
          FushiFocusScroll.ensureVisibleIfHidden(originFocusNode.context!);
          return;
        }
        final FocusNode? matching = _activePosterNodes[restoreKey];
        if (matching != null &&
            matching.context != null &&
            matching.context!.mounted &&
            matching.canRequestFocus) {
          matching.requestFocus();
          FushiFocusScroll.ensureVisibleIfHidden(matching.context!);
        }
      });
    }
  }

  /// Account, addons, categories, catalogs and playback preferences: the
  /// settings page, on top of this one.
  Future<void> _openSettings() async {
    _stopStreams();
    _coveredByRoute = true;
    _hub.beginForegroundRoute();
    try {
      await Navigator.of(context).push(
        adaptivePageRoute<void>(
          context: context,
          builder: (BuildContext context) =>
              StremioSettingsPage(appModel: _appModel, standalone: true),
        ),
      );
    } finally {
      _coveredByRoute = false;
      _hub.endForegroundRoute();
    }
    if (!mounted) return;
    _update(() {});
    _syncBrowseWithCore();
    _pumpShelves();
  }

  // ── view ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    if (!isStremioSourcesAvailable) return const SizedBox.shrink();
    if (widget.embedded) return _content(context);
    return FushiPageScaffold(
      title: StremioText.title,
      body: Builder(
        builder: (BuildContext context) => FushiFloatingChromeInset(
          top: MediaQuery.paddingOf(context).top,
          child: _content(context),
        ),
      ),
    );
  }

  Widget _content(BuildContext context) {
    final StremioClient? client = _client;
    final double top = FushiFloatingChromeInset.of(context) + 8;
    final double bottom = MediaQuery.paddingOf(context).bottom + 96;
    if (client == null) {
      // The core is starting (or failed to): never the guest banner.
      final String? failure = _hub.initError ?? _error;
      return ListView(
        padding: EdgeInsets.fromLTRB(_kPageInset, top, _kPageInset, bottom),
        children: <Widget>[
          if (failure != null)
            FushiInlineNotice(
              severity: FushiNoticeSeverity.error,
              message: failure,
              actions: <Widget>[
                FushiTextButton(
                  onPressed: () => unawaited(_start()),
                  child: const Text(StremioText.retry),
                ),
              ],
            )
          else
            Center(child: adaptiveIndicator(context: context)),
        ],
      );
    }
    _ensureLibrary(client);
    final List<_Section> sections = _sections(client);
    final _Section active = _activeSection(sections);
    final bool browsing = _catalog != null && _searchResults == null;
    final bool floating = FushiFloatingChromeScope.maybeOf(context) != null;
    final double viewportHeight = MediaQuery.sizeOf(context).height;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        // The one width everything below sizes from: the hero's height and the
        // grids' columns, so no nested layout builder is needed.
        final double contentWidth = constraints.maxWidth - 2 * _kPageInset;
        final bool compactLandscape =
            viewportHeight < 540 && constraints.maxWidth >= 560;
        // Restarts with every layout pass, so the entrance stagger stays 0..n.
        int index = 0;
        Widget stagger(Widget child) =>
            FushiStaggeredEntrance(index: index++, child: child);
        // The pinned header never takes more than half the height: with an
        // error notice, the search field and the keyboard it would otherwise
        // overflow a short window, so it scrolls instead.
        final double cap = constraints.hasBoundedHeight
            ? constraints.maxHeight / 2
            : double.infinity;
        final Widget headerChrome = ConstrainedBox(
          constraints: BoxConstraints(maxHeight: cap),
          child: SingleChildScrollView(
            // The page's own scroll view owns the primary controller.
            primary: false,
            padding: EdgeInsets.fromLTRB(
              _kPageInset,
              floating ? 0 : top,
              _kPageInset,
              8,
            ),
            child: _header(context, client, sections, active),
          ),
        );
        return FushiFloatingChromeOverlay(
          chrome: headerChrome,
          child: FushiEntranceScope(
            replayKey: active.id,
            child: CustomScrollView(
              // A new section (or browse mode) starts at the top.
              key: ValueKey<String>(
                '${active.id}|${browsing ? 'browse' : 'shelves'}',
              ),
              slivers: <Widget>[
                if (floating)
                  const SliverToBoxAdapter(
                    child: FushiFloatingChromeInsetSpacer(),
                  ),
                if (!widget.embedded)
                  _pad(
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          StremioText.devHint,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ),
                  ),
                ..._bodySlivers(
                  context,
                  client,
                  active,
                  stagger,
                  contentWidth,
                  compactLandscape: compactLandscape,
                  viewportHeight: viewportHeight,
                ),
                SliverToBoxAdapter(child: SizedBox(height: bottom)),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _errorNotice() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: FushiInlineNotice(
        severity: FushiNoticeSeverity.error,
        message: _error!,
        actions: <Widget>[
          if (_retry != null)
            FushiTextButton(
              onPressed: _busy ? null : () => unawaited(_retry!()),
              child: const Text(StremioText.retry),
            ),
          FushiTextButton(
            onPressed: () => _update(() {
              _error = null;
              _retry = null;
            }),
            child: const Text(StremioText.dismiss),
          ),
        ],
      ),
    );
  }

  /// The compact top bar: category pills on the left, Search / Sync / Account &
  /// settings on the right; a thin row for background work and the search field
  /// below.
  Widget _header(
    BuildContext context,
    StremioClient client,
    List<_Section> sections,
    _Section active,
  ) {
    final bool working = _busy || _hub.busy || _hub.coreLoading;
    final String account =
        '${StremioText.accountAndAddons} · '
        '${client.authenticated ? StremioText.statusSignedIn : StremioText.statusGuest}'
        ' · ${StremioText.addonCount(client.addons.length)}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (_error != null) _errorNotice(),
        FocusTraversalGroup(
          policy: ReadingOrderTraversalPolicy(),
          child: Row(
            children: <Widget>[
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: <Widget>[
                      for (final _Section s in sections)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Builder(
                            builder: (BuildContext chipContext) {
                              final bool alreadyActive =
                                  s.id == active.id &&
                                  _searchResults == null &&
                                  _catalog == null;
                              return FushiSelectableChip(
                                label: s.label,
                                selected:
                                    s.id == active.id && _searchResults == null,
                                allowLabelOverflow: true,
                                onSelected: (bool _) => _onSectionChipActivated(
                                  chipContext,
                                  s.id,
                                  alreadyActive: alreadyActive,
                                ),
                              );
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 4),
              FushiIconButton(
                icon: FushiIcons.search,
                tooltip: StremioText.search,
                // A labelled pill where there is room, a plain icon on a phone.
                label: StremioText.search,
                selected: _searchOpen,
                onTap: _toggleSearch,
              ),
              FushiIconButton(
                icon: FushiIcons.sync,
                tooltip: StremioText.sync,
                enabled: !_busy && !_hub.busy,
                onTap: () => unawaited(_run(_hub.sync)),
              ),
              FushiIconButton(
                icon: FushiIcons.account,
                tooltip: account,
                // A dot while nobody is signed in.
                badge: !client.authenticated,
                onTap: () => unawaited(_openSettings()),
              ),
            ],
          ),
        ),
        if (working || client.pendingSync)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              children: <Widget>[
                if (working) ...<Widget>[
                  SizedBox.square(
                    dimension: 18,
                    child: adaptiveIndicator(context: context, strokeWidth: 2),
                  ),
                  FushiTextButton(
                    onPressed: () => _cancelAll(client),
                    child: const Text(StremioText.cancel),
                  ),
                ],
                if (client.pendingSync)
                  const StremioPill(label: StremioText.statusPendingSync),
              ],
            ),
          ),
        if (_searchOpen)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: FushiTextField(
                    controller: _query,
                    autofocus: true,
                    hintText: StremioText.searchHint,
                    textInputAction: TextInputAction.search,
                    clearable: true,
                    onClear: _clearSearch,
                    onSubmitted: (_) => _searchAll(client),
                  ),
                ),
                const SizedBox(width: 8),
                FushiFilledButton.icon(
                  onPressed: () => _searchAll(client),
                  icon: const FushiIcon(FushiIcons.search),
                  label: const Text(StremioText.search),
                ),
              ],
            ),
          ),
      ],
    );
  }

  // ── section bodies ───────────────────────────────────────────────────────

  List<Widget> _bodySlivers(
    BuildContext context,
    StremioClient client,
    _Section active,
    Widget Function(Widget) stagger,
    double contentWidth, {
    required bool compactLandscape,
    required double viewportHeight,
  }) {
    final List<MediaItem>? search = _searchResults;
    if (search != null) {
      return _searchSlivers(client, search, stagger, contentWidth);
    }
    if (active.id == _libraryId) return _librarySlivers(client, stagger);
    if (_catalog != null) {
      return _browseSlivers(client, active, stagger, contentWidth);
    }
    return _shelfSlivers(
      context,
      client,
      active,
      stagger,
      contentWidth,
      compactLandscape: compactLandscape,
      viewportHeight: viewportHeight,
    );
  }

  Widget _pad(Widget sliver) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: _kPageInset),
    sliver: sliver,
  );

  /// A wrapping grid of posters (search results, "Browse & genres" pages): the
  /// column count follows [width], and a cell is the 2:3 art plus the title
  /// under it.
  Widget _grid(StremioClient client, List<MediaItem> items, double width) {
    const double gap = 12;
    int columns = (width / (_kGridCellMax + gap)).ceil();
    if (columns < 2) columns = 2;
    final double cell = (width - gap * (columns - 1)) / columns;
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: _kPageInset),
      sliver: SliverGrid.builder(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisSpacing: gap,
          crossAxisSpacing: gap,
          mainAxisExtent: cell * 3 / 2 + _posterCaptionHeight(context),
        ),
        itemCount: items.length,
        itemBuilder: (BuildContext context, int i) => _PosterCard(
          title: items[i].name,
          posterUrl: items[i].poster,
          logicalWidth: cell,
          onTap: () => unawaited(_open(client, items[i])),
        ),
      ),
    );
  }

  // Search: the grid fills in as addons answer.
  List<Widget> _searchSlivers(
    StremioClient client,
    List<MediaItem> items,
    Widget Function(Widget) stagger,
    double contentWidth,
  ) {
    return <Widget>[
      _pad(
        SliverToBoxAdapter(
          child: stagger(
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  FushiSectionTitle(
                    '${StremioText.searchResults} (${items.length})',
                  ),
                  if (_searching)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Row(
                        children: <Widget>[
                          SizedBox.square(
                            dimension: 18,
                            child: adaptiveIndicator(
                              context: context,
                              strokeWidth: 2,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              StremioText.searchingAddons(
                                _searchAnswered,
                                _searchTotal,
                              ),
                            ),
                          ),
                          FushiTextButton(
                            onPressed: _cancelSearch,
                            child: const Text(StremioText.cancel),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
      if (items.isEmpty && !_searching)
        _pad(const SliverToBoxAdapter(child: Text(StremioText.resultsEmpty)))
      else if (items.isNotEmpty)
        _grid(client, items, contentWidth),
    ];
  }

  // Shelf mode: hero, guest banner, library shelves, catalog shelves, browse.
  List<Widget> _shelfSlivers(
    BuildContext context,
    StremioClient client,
    _Section active,
    Widget Function(Widget) stagger,
    double contentWidth, {
    required bool compactLandscape,
    required double viewportHeight,
  }) {
    final _HeroData? hero = _heroFor(active);
    final List<StremioCatalog> shelfCatalogs = _shelfCatalogsFor(active);
    final bool home = active.id == _homeId;
    final List<LibraryEntry> watching = home
        ? _watchingMemo
        : const <LibraryEntry>[];
    final List<LibraryEntry> favorites = home
        ? _favoritesMemo
        : const <LibraryEntry>[];
    final bool nothing =
        active.catalogs.isEmpty && watching.isEmpty && favorites.isEmpty;
    // While the first shelves are on their way the hero holds its place.
    final bool heroLoading = hero == null && _shelfPending.isNotEmpty;
    final double heroHeight = compactLandscape
        ? (viewportHeight * 0.42).clamp(144.0, 168.0).toDouble()
        : (contentWidth >= 600
              ? (contentWidth * 9 / 16)
                    .clamp(180.0, math.min(360.0, viewportHeight * 0.42))
                    .toDouble()
              : _heroHeight(contentWidth));
    return <Widget>[
      if (hero != null)
        _heroSliver(
          client,
          hero,
          contentWidth,
          heroHeight,
          compactHorizontal: compactLandscape,
        )
      else if (heroLoading)
        _pad(
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _HeroSkeleton(height: heroHeight),
            ),
          ),
        ),
      if (home && !client.authenticated && !_bannerDismissed)
        _pad(
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 16),
              child: FushiInlineNotice(
                title: StremioText.connectAccountTitle,
                message: StremioText.connectAccountBody,
                actions: <Widget>[
                  FushiFilledButton.tonal(
                    onPressed: () => unawaited(_openSettings()),
                    child: const Text(StremioText.connectAccount),
                  ),
                  FushiTextButton(
                    onPressed: () => _update(() => _bannerDismissed = true),
                    child: const Text(StremioText.dismiss),
                  ),
                ],
              ),
            ),
          ),
        ),
      if (nothing)
        _pad(
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Text(StremioText.noCatalogsInSection),
            ),
          ),
        ),
      if (watching.isNotEmpty)
        SliverToBoxAdapter(
          child: stagger(
            _entryShelf(client, StremioText.continueWatching, watching),
          ),
        ),
      if (favorites.isNotEmpty)
        SliverToBoxAdapter(
          child: stagger(_entryShelf(client, StremioText.favorites, favorites)),
        ),
      for (final StremioCatalog c in shelfCatalogs)
        SliverToBoxAdapter(child: stagger(_shelfBlock(client, c))),
      if (_hasMoreCatalogs(active))
        _pad(
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: FushiFilledButton.tonal(
                  onPressed: _loadMoreCatalogs,
                  child: const Text(StremioText.loadMoreCatalogs),
                ),
              ),
            ),
          ),
        ),
      if (active.catalogs.isNotEmpty)
        _pad(SliverToBoxAdapter(child: stagger(_browseBlock(client, active)))),
    ];
  }

  // Browse mode: the picked catalog as a paged grid, with its genres.
  List<Widget> _browseSlivers(
    StremioClient client,
    _Section active,
    Widget Function(Widget) stagger,
    double contentWidth,
  ) {
    return <Widget>[
      _pad(
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _browseBlock(client, active),
          ),
        ),
      ),
      if (_results.isNotEmpty)
        _grid(client, _results, contentWidth)
      else
        _pad(
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: _busy
                  ? Center(child: adaptiveIndicator(context: context))
                  : const Text(StremioText.resultsEmpty),
            ),
          ),
        ),
      if (_hasMore)
        _pad(
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: FushiTextButton(
                  onPressed: _busy
                      ? null
                      : () => unawaited(_load(client, more: true)),
                  child: const Text(StremioText.loadMore),
                ),
              ),
            ),
          ),
        ),
    ];
  }

  /// The spotlight of [section]: the title being watched (Home), else the first
  /// title of the first shelf that has one. Memoized on what it reads, so an
  /// unrelated rebuild does not walk the shelves again.
  _HeroData? _heroFor(_Section section) {
    final Object key = (
      section.id,
      _libraryMemo,
      _shelfVersion,
      _shelfWindow,
      _prefsRevisionMemo,
      _syncedEpoch,
    );
    if (_heroKey == key) return _heroMemo;
    _heroKey = key;
    return _heroMemo = _computeHero(section);
  }

  _HeroData? _computeHero(_Section section) {
    if (section.id == _homeId && _watchingMemo.isNotEmpty) {
      final LibraryEntry entry = _watchingMemo.first;
      return _HeroData(item: entry.item, entry: entry);
    }
    for (final StremioCatalog c in _shelfCatalogsFor(section)) {
      final List<MediaItem>? items = _hub.shelf(c.catalogKey);
      if (items != null && items.isNotEmpty) {
        return _HeroData(item: items.first);
      }
    }
    return null;
  }

  Widget _heroSliver(
    StremioClient client,
    _HeroData hero,
    double contentWidth,
    double height, {
    required bool compactHorizontal,
  }) {
    final LibraryEntry? entry = hero.entry;
    final String? videoId = entry?.videoId;
    final bool saved = _savedIds.contains(hero.item.id);
    final double? fraction = stremioProgressFraction(entry);
    final bool hasProgress = fraction != null;
    return _pad(
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: RepaintBoundary(
            child: _HeroCard(
              item: hero.item,
              width: contentWidth,
              height: height,
              fraction: fraction,
              compactHorizontal: compactHorizontal,
              primaryLabel: hasProgress
                  ? StremioText.resume
                  : StremioText.watch,
              saved: saved,
              onPrimary: () => unawaited(
                _open(
                  client,
                  hero.item,
                  video: videoId == null
                      ? null
                      : StremioVideo(id: videoId, title: ''),
                  pick: true,
                ),
              ),
              onDetails: () => unawaited(_open(client, hero.item)),
              onToggleSave: _busy || _hub.busy
                  ? null
                  : () =>
                        unawaited(_run(() => _hub.favorite(hero.item, !saved))),
            ),
          ),
        ),
      ),
    );
  }

  Widget _shelfBlock(StremioClient client, StremioCatalog catalog) {
    final String key = catalog.catalogKey;
    final List<MediaItem>? items = _hub.shelf(key);
    final String title = '${catalog.name} · ${stremioTypeLabel(catalog.type)}';
    if (items != null) {
      // An addon with nothing to show leaves no gap.
      if (items.isEmpty) return const SizedBox.shrink();
      return _PosterShelf(
        title: title,
        itemCount: items.length,
        onSeeAll: () => unawaited(_load(client, more: false, catalog: catalog)),
        itemBuilder: (BuildContext context, int i) {
          final MediaItem item = items[i];
          return _RestorablePosterFocus(
            itemKey: '${item.type}:${item.id}',
            registry: _activePosterNodes,
            child: _PosterCard(
              title: item.name,
              posterUrl: item.poster,
              onTap: () => unawaited(_open(client, item)),
            ),
          );
        },
      );
    }
    final bool failed = _shelfFailed.contains(key);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: _kPageInset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          FushiSectionTitle(title),
          if (failed)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: FushiInlineNotice(
                message: StremioText.shelfFailed,
                actions: <Widget>[
                  FushiTextButton(
                    onPressed: () => _retryShelf(key),
                    child: const Text(StremioText.retry),
                  ),
                  FushiTextButton(
                    onPressed: () => _hideCatalog(catalog),
                    child: const Text(StremioText.hideCatalog),
                  ),
                ],
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: <Widget>[
                  if (_shelfPending.contains(key)) ...<Widget>[
                    SizedBox.square(
                      dimension: 18,
                      child: adaptiveIndicator(
                        context: context,
                        strokeWidth: 2,
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  const Text(StremioText.shelfLoading),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _entryShelf(
    StremioClient client,
    String title,
    List<LibraryEntry> entries,
  ) {
    return _PosterShelf(
      title: title,
      itemCount: entries.length,
      itemBuilder: (BuildContext context, int i) {
        final LibraryEntry e = entries[i];
        return _RestorablePosterFocus(
          itemKey: '${e.item.type}:${e.item.id}',
          registry: _activePosterNodes,
          child: _PosterCard(
            title: e.item.name,
            posterUrl: e.item.poster,
            fraction: stremioProgressFraction(e),
            onTap: () => unawaited(_open(client, e.item)),
          ),
        );
      },
    );
  }

  List<Widget> _librarySlivers(
    StremioClient client,
    Widget Function(Widget) stagger,
  ) {
    final List<LibraryEntry> watching = _watchingMemo;
    final List<LibraryEntry> favorites = _favoritesMemo;
    final List<LibraryEntry> history = _historyMemo;
    if (watching.isEmpty && favorites.isEmpty && history.isEmpty) {
      return <Widget>[
        _pad(
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Text(StremioText.libraryEmpty),
            ),
          ),
        ),
      ];
    }
    return <Widget>[
      const SliverToBoxAdapter(child: SizedBox(height: 8)),
      if (watching.isNotEmpty)
        SliverToBoxAdapter(
          child: stagger(
            _entryShelf(client, StremioText.continueWatching, watching),
          ),
        ),
      if (favorites.isNotEmpty)
        SliverToBoxAdapter(
          child: stagger(_entryShelf(client, StremioText.favorites, favorites)),
        ),
      if (history.isNotEmpty)
        SliverToBoxAdapter(
          child: stagger(_entryShelf(client, StremioText.history, history)),
        ),
    ];
  }

  /// "Browse & genres": pick any catalog of the section, narrow by genre, page
  /// through it. Picking one switches the page to its grid; "Back to shelves"
  /// returns.
  Widget _browseBlock(StremioClient client, _Section active) {
    final StremioCatalog? selected = _catalog;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            const Expanded(child: FushiSectionTitle(StremioText.browse)),
            if (selected != null)
              FushiTextButton(
                onPressed: _busy ? null : _closeBrowse,
                child: const Text(StremioText.browseBack),
              ),
          ],
        ),
        FushiHorizontalFocusShelf(
          itemCount: active.catalogs.length,
          allowLeftExitToNavRail: true,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: <Widget>[
                for (int i = 0; i < active.catalogs.length; i++)
                  FushiHorizontalFocusShelfItem(
                    index: i,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: FushiSelectableChip(
                        label:
                            '${active.catalogs[i].name} · ${stremioTypeLabel(active.catalogs[i].type)}',
                        tooltip: active.catalogs[i].provider,
                        selected: identical(active.catalogs[i], selected),
                        allowLabelOverflow: true,
                        onSelected: _busy
                            ? null
                            : (bool _) => unawaited(
                                _load(
                                  client,
                                  more: false,
                                  catalog: active.catalogs[i],
                                ),
                              ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (selected != null && selected.genres.isNotEmpty)
          _genrePicker(client, selected),
        const SizedBox(height: 12),
      ],
    );
  }

  Widget _genrePicker(StremioClient client, StremioCatalog catalog) {
    final bool required = _requiresGenre(catalog);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const FushiSectionTitle(StremioText.genre),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final String genre in catalog.genres)
                if (genre == _genre)
                  FushiFilledButton.tonal(
                    // A required genre cannot be unselected, only replaced.
                    onPressed: _busy || required
                        ? null
                        : () => unawaited(_pickGenre(client, null)),
                    child: Text(genre),
                  )
                else
                  FushiOutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => unawaited(_pickGenre(client, genre)),
                    child: Text(genre),
                  ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Height of what sits under a poster's art: the optional progress track, a
/// gap and two lines of title, scaled with the user's text size so a card never
/// overflows its slot.
double _posterCaptionHeight(BuildContext context) {
  final TextStyle? style = Theme.of(context).textTheme.labelMedium;
  final double line = (style?.fontSize ?? 12) * (style?.height ?? 1.4);
  return 16 + MediaQuery.textScalerOf(context).scale(line) * 2;
}

/// A titled horizontal row of posters, virtualized, with an optional "See all".
///
/// Its slots have a fixed width, so the list never measures its children, and
/// the whole shelf repaints on its own.
class _PosterShelf extends StatefulWidget {
  const _PosterShelf({
    required this.title,
    required this.itemCount,
    required this.itemBuilder,
    this.onSeeAll,
  });

  final String title;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final VoidCallback? onSeeAll;

  @override
  State<_PosterShelf> createState() => _PosterShelfState();
}

class _PosterShelfState extends State<_PosterShelf> {
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: _kPageInset),
            child: Row(
              children: <Widget>[
                Expanded(child: FushiSectionTitle(widget.title)),
                if (widget.onSeeAll != null)
                  FushiTextButton(
                    onPressed: widget.onSeeAll,
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(StremioText.seeAll),
                        SizedBox(width: 4),
                        FushiIcon(FushiIcons.chevronRight, size: 18),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          SizedBox(
            height: _kPosterArtHeight + _posterCaptionHeight(context),
            child: FushiHorizontalFocusShelf(
              controller: _scrollController,
              itemCount: widget.itemCount,
              itemExtent: _kPosterSlot,
              allowLeftExitToNavRail: true,
              child: FocusTraversalGroup(
                policy: ReadingOrderTraversalPolicy(),
                child: ListView.builder(
                  controller: _scrollController,
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: _kPageInset),
                  itemExtent: _kPosterSlot,
                  itemCount: widget.itemCount,
                  itemBuilder: (BuildContext context, int i) =>
                      FushiHorizontalFocusShelfItem(
                        index: i,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 12),
                          child: widget.itemBuilder(context, i),
                        ),
                      ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

/// Registers the inner poster focus node by `type:id` while mounted so
/// returning from `StremioMediaDetailPage` with gamepad B can always restore
/// focus to the opened title even if shelves rebuilt.
class _RestorablePosterFocus extends StatefulWidget {
  const _RestorablePosterFocus({
    required this.itemKey,
    required this.registry,
    required this.child,
  });

  final String itemKey;
  final Map<String, FocusNode> registry;
  final Widget child;

  @override
  State<_RestorablePosterFocus> createState() => _RestorablePosterFocusState();
}

class _RestorablePosterFocusState extends State<_RestorablePosterFocus> {
  FocusNode? _registered;

  void _syncRegistration() {
    if (!mounted) return;
    FocusNode? found;
    void visit(Element element) {
      if (found != null) return;
      final Widget w = element.widget;
      if (w is Focus &&
          w.focusNode != null &&
          w.focusNode!.canRequestFocus &&
          !w.focusNode!.skipTraversal) {
        found = w.focusNode;
        return;
      }
      element.visitChildren(visit);
    }

    context.visitChildElements(visit);
    if (found != null && !identical(_registered, found)) {
      _registered = found;
      widget.registry[widget.itemKey] = found!;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncRegistration());
  }

  @override
  void didUpdateWidget(covariant _RestorablePosterFocus oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.itemKey != widget.itemKey &&
        identical(oldWidget.registry[oldWidget.itemKey], _registered)) {
      oldWidget.registry.remove(oldWidget.itemKey);
      _registered = null;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncRegistration());
  }

  @override
  void dispose() {
    if (_registered != null &&
        identical(widget.registry[widget.itemKey], _registered)) {
      widget.registry.remove(widget.itemKey);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// A Nuvio poster: clean 2:3 rounded art with a press / hover response, a thin
/// progress track right under it for a title being watched, and the name below
/// (two lines at most). Without a (loadable) poster the art shows a placeholder
/// and the name still reads underneath.
class _PosterCard extends StatelessWidget {
  const _PosterCard({
    required this.title,
    required this.posterUrl,
    required this.onTap,
    this.fraction,
    this.logicalWidth = _kPosterWidth,
  });

  final String title;
  final String? posterUrl;
  final VoidCallback onTap;

  /// Watched fraction (`0..1`) to draw under the art.
  final double? fraction;

  /// The width the art is drawn at (decode size follows it, capped at 320 px).
  final double logicalWidth;

  @override
  Widget build(BuildContext context) {
    final double? watched = fraction;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // The art animates on press / hover: it repaints without the rest.
        RepaintBoundary(
          child: AspectRatio(
            aspectRatio: 2 / 3,
            child: FushiPressScale(
              child: FushiHoverLift(
                enabled: _useHoverLift,
                builder: (BuildContext context, bool hovering) => FushiCard(
                  padding: EdgeInsets.zero,
                  pressScale: false,
                  onTap: onTap,
                  child: StremioNetworkImage(
                    url: posterUrl,
                    cacheWidth: 320,
                    logicalWidth: logicalWidth,
                    placeholder: const StremioImagePlaceholder(icon: true),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (watched != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: StremioProgressBar(fraction: watched),
          ),
        const SizedBox(height: 6),
        Flexible(
          child: Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelMedium,
          ),
        ),
      ],
    );
  }
}

/// Height of the 16:9 hero for [width], bounded so a wide window does not get a
/// poster-wall of a banner nor a phone a sliver.
double _heroHeight(double width) =>
    (width * 9 / 16).clamp(180.0, 360.0).toDouble();

/// What holds the hero's place while the first shelves are on their way.
class _HeroSkeleton extends StatelessWidget {
  const _HeroSkeleton({required this.height});

  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: FushiCard(
        padding: EdgeInsets.zero,
        child: Center(child: adaptiveIndicator(context: context)),
      ),
    );
  }
}

/// The spotlight: a 16:9 backdrop with a scrim, the badge, title, a short
/// description and the watched progress, and under it the Nuvio play row: a
/// wide Watch / Resume button, Details, and a Save (bookmark) toggle.
///
/// Its [width] and [height] come from the page's one layout pass.
class _HeroCard extends StatelessWidget {
  const _HeroCard({
    required this.item,
    required this.width,
    required this.height,
    required this.primaryLabel,
    required this.saved,
    required this.onPrimary,
    required this.onDetails,
    required this.onToggleSave,
    this.fraction,
    this.compactHorizontal = false,
  });

  final MediaItem item;
  final double width;
  final double height;
  final String primaryLabel;
  final bool saved;
  final VoidCallback onPrimary;
  final VoidCallback onDetails;

  /// Null while another action runs: the toggle is then disabled.
  final VoidCallback? onToggleSave;
  final double? fraction;
  final bool compactHorizontal;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final String? releaseInfo = item.releaseInfo?.trim();
    final String? description = item.description?.trim();
    final double? watched = fraction;
    final String badge = <String>[
      if (releaseInfo != null && releaseInfo.isNotEmpty) releaseInfo,
      stremioTypeLabel(item.type),
    ].join(' · ');
    if (compactHorizontal) {
      final double artWidth = (width * 0.40).clamp(180.0, 290.0).toDouble();
      // Keep the outer card non-focusable so Resume / Details / Save do not
      // nest inside a competing focusable ancestor during D-pad traversal.
      return FushiCard(
        padding: EdgeInsets.zero,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: height),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              SizedBox(
                width: artWidth,
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: InkWell(
                    canRequestFocus: false,
                    onTap: onDetails,
                    child: Stack(
                      fit: StackFit.expand,
                      children: <Widget>[
                        StremioNetworkImage(
                          url: item.background ?? item.poster,
                          cacheWidth: 640,
                          logicalWidth: artWidth,
                          placeholder: const StremioImagePlaceholder(),
                        ),
                        if (watched != null) ...<Widget>[
                          const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.bottomCenter,
                                end: Alignment.center,
                                colors: <Color>[
                                  Colors.black54,
                                  Colors.transparent,
                                ],
                              ),
                            ),
                          ),
                          Positioned(
                            left: 10,
                            right: 10,
                            bottom: 8,
                            child: StremioProgressBar(
                              fraction: watched,
                              onImage: true,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      StremioPill(label: badge),
                      const SizedBox(height: 6),
                      Text(
                        item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium,
                      ),
                      if (description != null && description.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            description,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      const SizedBox(height: 8),
                      FocusTraversalGroup(
                        policy: ReadingOrderTraversalPolicy(),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: <Widget>[
                            FushiFilledButton.icon(
                              onPressed: onPrimary,
                              icon: const FushiIcon(FushiIcons.play),
                              label: Text(primaryLabel),
                            ),
                            FushiFilledButton.tonal(
                              onPressed: onDetails,
                              child: const Text(StremioText.details),
                            ),
                            FushiIconButton(
                              icon: saved
                                  ? FushiIcons.filled(FushiIcons.bookmark)
                                  : FushiIcons.bookmarkAdd,
                              tooltip: saved
                                  ? StremioText.saved
                                  : StremioText.save,
                              selected: saved,
                              enabled: onToggleSave != null,
                              onTap: onToggleSave,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SizedBox(
          height: height,
          child: FushiCard(
            padding: EdgeInsets.zero,
            onTap: onDetails,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                StremioNetworkImage(
                  url: item.background ?? item.poster,
                  cacheWidth: 960,
                  logicalWidth: width,
                  placeholder: const StremioImagePlaceholder(),
                ),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.center,
                      colors: <Color>[Colors.black87, Colors.transparent],
                    ),
                  ),
                ),
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 16,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      StremioPill(label: badge, onImage: true),
                      const SizedBox(height: 8),
                      Text(
                        item.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          color: Colors.white,
                        ),
                      ),
                      if (description != null && description.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            description,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: Colors.white70,
                            ),
                          ),
                        ),
                      if (watched != null) ...<Widget>[
                        const SizedBox(height: 8),
                        StremioProgressBar(fraction: watched, onImage: true),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        FocusTraversalGroup(
          policy: ReadingOrderTraversalPolicy(),
          child: Row(
            children: <Widget>[
              Expanded(
                child: FushiFilledButton.icon(
                  onPressed: onPrimary,
                  icon: const FushiIcon(FushiIcons.play),
                  label: Text(primaryLabel),
                ),
              ),
              const SizedBox(width: 8),
              FushiFilledButton.tonal(
                onPressed: onDetails,
                child: const Text(StremioText.details),
              ),
              const SizedBox(width: 8),
              FushiIconButton(
                icon: saved
                    ? FushiIcons.filled(FushiIcons.bookmark)
                    : FushiIcons.bookmarkAdd,
                tooltip: saved ? StremioText.saved : StremioText.save,
                selected: saved,
                enabled: onToggleSave != null,
                onTap: onToggleSave,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Builds the `Accept-Language` header value matching the app's current UI
/// locale (e.g. `pt-BR,pt;q=0.9,en;q=0.8`).
String resolveStremioAcceptLanguage() {
  final locale = LocaleSettings.currentLocale;
  final String lang = locale.languageCode.trim();
  final String? country = locale.countryCode?.trim();
  if (lang.isEmpty) return 'en';
  if (country != null && country.isNotEmpty) {
    final String tag = '$lang-$country';
    return lang.toLowerCase() == 'en'
        ? '$tag,en;q=0.9'
        : '$tag,$lang;q=0.9,en;q=0.8';
  }
  return lang.toLowerCase() == 'en' ? 'en' : '$lang,en;q=0.8';
}

/// Creates the Stremio core. The one place in the app that does: the session
/// hub calls it, once, after the gate has been checked (the Stremio tab and the
/// Stremio settings both start the hub with this).
StremioClient openStremioCore() => StremioClient(
  vault: FlutterSecureStremioVault(),
  acceptLanguage: resolveStremioAcceptLanguage(),
);

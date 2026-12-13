/// The Stremio validation route: a Nuvio-inspired, cinematic front end for the
/// official Stremio core.
///
/// Reachable only in builds with `--dart-define=FUSHI_STREMIO=true` and only
/// where [StoreRestrictedCapability.onlineVideoSource] is available
/// ([isStremioSourcesAvailable]). The gate is checked in [initState] **before**
/// the vault is read or the native core is created, so a build without the flag
/// pays nothing and a gated-off platform never touches Stremio.
///
/// A compact top bar carries the category pills (Home, Movies, Series, Anime,
/// other catalog types, Library) and the Search, Sync and Account & Addons
/// actions. Under it: a 16:9 hero spotlight and horizontal poster shelves.
///
/// Everything that depends on addons is **progressive**: shelves are requested
/// in batches of [_kShelfBatchSize] and each one is drawn the moment its addon
/// answers; a search lists titles as every addon replies, with its progress;
/// the stream picker (on the detail page) fills in the same way. Those jobs
/// hold the core's serial request queue, so they are cancelled before anything
/// else is asked of the core (opening a title, signing in, syncing) and the
/// shelves that were cut short are resumed afterwards.
///
/// It can be mounted standalone (a page with its own scaffold) or `embedded` in
/// the video library shell, which then provides the floating header.
library;

import 'dart:async';

import 'package:flutter/rendering.dart' show SliverConstraints;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fushi/src/media/video/stremio/stremio_gate.dart';
import 'package:fushi/src/media/video/stremio/stremio_media_detail_page.dart';
import 'package:fushi/src/media/video/stremio/stremio_secure_vault.dart';
import 'package:fushi/src/media/video/stremio/stremio_strings.dart';
import 'package:fushi/src/media/video/stremio/stremio_stream_resolver.dart';
import 'package:fushi/src/models/app_model.dart';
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
import 'package:fushi/src/utils/fushi_icons.dart';
import 'package:fushi_stremio/fushi_stremio.dart';
import 'package:material_ui/material_ui.dart';

/// Catalogs requested together (one progressive request). It matches the number
/// of requests the core runs in parallel.
const int _kShelfBatchSize = 6;

/// Most catalogs a section loads as shelves; the rest stay reachable through
/// "Browse & genres".
const int _kShelfMaxWindow = 24;

/// Loaded shelves kept in memory (all sections); the oldest is dropped beyond
/// this. Larger than [_kShelfMaxWindow], so the active section never evicts
/// itself.
const int _kShelfCacheLimit = 48;

const double _kPosterWidth = 124;

/// 2:3 art for [_kPosterWidth].
const double _kPosterArtHeight = 186;

/// Widest a poster cell of a grid grows before another column is added.
const double _kGridCellMax = 150;

const String _homeId = 'home';
const String _libraryId = 'library';

/// Operations after which the catalog list (and so every shelf) may differ.
const Set<String> _catalogOperations = <String>{
  'initialize',
  'login',
  'logout',
  'sync',
  'install',
  'uninstall',
};

/// Progressive jobs: they report through their own streams, so they do not
/// drive this page's busy indicator.
const Set<String> _streamingOperations = <String>{
  'shelves_start',
  'shelves_next',
  'search_start',
  'search_next',
  'streams_start',
  'streams_next',
  'abort_job',
};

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

  /// Browsable catalogs that belong to the section (all of them for Home).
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

class _StremioDevPageState extends ConsumerState<StremioDevPage> {
  late final AppModel _appModel = ref.read(appProvider);

  StremioClient? _client;
  StreamSubscription<StremioEvent>? _events;

  /// True while an action started by this page is running.
  bool _busy = false;

  /// Core-reported activity (sync in the background, etc.).
  bool _coreLoading = false;
  String? _error;
  Future<void> Function()? _retry;

  /// Last account state seen, to drop browse results when it changes.
  bool _wasAuthenticated = false;

  /// A title's page is open on top of this one: nothing is requested from the
  /// core meanwhile (it would queue behind the page's own requests).
  bool _detailOpen = false;

  /// Bumped with every rebuild so the account sheet (a separate route) follows
  /// this page's state.
  final ValueNotifier<int> _tick = ValueNotifier<int>(0);

  final TextEditingController _email = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _manifest = TextEditingController();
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
  // progressive job and kept in a bounded map. [_epoch] changes with the
  // account or the addon set, so an answer to an older state is dropped.
  int _epoch = 0;

  /// How many catalogs of the active section are shown as shelves.
  int _shelfWindow = _kShelfBatchSize;
  final Map<String, List<MediaItem>> _shelves = <String, List<MediaItem>>{};
  final Set<String> _shelfFailed = <String>{};

  /// Shelves of the running batch that have not answered yet.
  final Set<String> _shelfPending = <String>{};
  StreamSubscription<StremioShelfEvent>? _shelfSub;
  int _shelfRun = 0;

  @override
  void initState() {
    super.initState();
    // The gate comes first: nothing below runs on a gated-off build.
    if (!isStremioSourcesAvailable) return;
    unawaited(_start());
  }

  Future<void> _start() async {
    final StremioClient client;
    try {
      client = StremioClient(vault: FlutterSecureStremioVault());
    } on Object {
      _fail(StremioText.coreUnavailable);
      return;
    }
    _client = client;
    _events = client.events.listen(_onEvent);
    await _run(client.initialize);
    _syncBrowseWithCore();
    _pumpShelves();
  }

  /// `setState` plus a tick for the account sheet.
  void _update(VoidCallback change) {
    if (!mounted) return;
    setState(change);
    _tick.value++;
  }

  void _onEvent(StremioEvent event) {
    if (!mounted) return;
    // Progressive jobs report through their own streams.
    if (_streamingOperations.contains(event.operation)) return;
    _update(() => _coreLoading = event.loading);
    if (!event.loading &&
        event.error == null &&
        _catalogOperations.contains(event.operation)) {
      _onCatalogsChanged();
    }
    _syncBrowseWithCore();
  }

  void _fail(String message, {Future<void> Function()? retry}) {
    _update(() {
      _error = message;
      _retry = retry;
    });
  }

  /// The addon set or the account changed: every shelf is stale.
  void _onCatalogsChanged() {
    _stopStreams();
    _update(() {
      _epoch++;
      _shelfWindow = _kShelfBatchSize;
      _shelves.clear();
      _shelfFailed.clear();
    });
    _pumpShelves();
  }

  /// Drops browse results that no longer belong to the core's state: after an
  /// account change (sign in/out, expired session) everything, otherwise only
  /// a catalog that was uninstalled with its addon.
  void _syncBrowseWithCore() {
    final StremioClient? client = _client;
    if (client == null || !mounted) return;
    final bool authenticated = client.authenticated;
    final StremioCatalog? current = _catalog;
    final StremioCatalog? live = current == null
        ? null
        : _liveCatalog(client, current);
    if (authenticated != _wasAuthenticated ||
        (current != null && live == null)) {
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
      if (candidate.id == catalog.id &&
          candidate.type == catalog.type &&
          candidate.provider == catalog.provider) {
        return candidate;
      }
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
  /// picked catalog, search, shelves. Call inside `_update`.
  void _resetBrowse() {
    _stopStreams();
    _clearBrowseSelection();
    _query.clear();
    _searchOpen = false;
    _searchResults = null;
    _epoch++;
    _shelfWindow = _kShelfBatchSize;
    _shelves.clear();
    _shelfFailed.clear();
  }

  /// Runs [action], showing a value-free error on failure.
  ///
  /// Progressive jobs are stopped first (they hold the core's serial queue, so
  /// [action] would wait behind a slow addon) and the shelves they had not
  /// finished are resumed afterwards.
  ///
  /// With [retryable] the failed action stays reachable through a "Retry"
  /// button, so the closure must never capture a secret: sign-in and addon
  /// install pass `retryable: false`, and a failed attempt makes the user type
  /// the value again.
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
    } on StremioException catch (e) {
      _fail(
        StremioText.errorFor(e.code),
        retry: retryable ? () => _run(action) : null,
      );
    } on Object {
      _fail(
        StremioText.errorFor(StremioText.unexpected),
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
    _stopStreams();
    unawaited(_events?.cancel());
    final StremioClient? client = _client;
    if (client != null) {
      client.cancel();
      unawaited(client.dispose());
    }
    _email.dispose();
    _password.dispose();
    _manifest.dispose();
    _query.dispose();
    _tick.dispose();
    super.dispose();
  }

  // ── sections ─────────────────────────────────────────────────────────────

  static bool _mentionsAnime(StremioCatalog c) =>
      c.name.toLowerCase().contains('anime') ||
      c.id.toLowerCase().contains('anime');

  static String _typeLabel(String type) => switch (type) {
    'channel' => StremioText.sectionChannels,
    'tv' => StremioText.sectionTv,
    'other' => StremioText.sectionOther,
    _ => stremioTypeLabel(type),
  };

  /// Home and Library always; Movies, Series and Anime when a browsable catalog
  /// of that kind exists (anime also by name, so addons that file it under
  /// movie or series are found); one section for every other catalog type.
  /// Addon lists (`addon_catalog`) and unusable addons never appear.
  List<_Section> _buildSections(StremioClient client) {
    final List<StremioCatalog> all = <StremioCatalog>[
      for (final StremioCatalog c in client.catalogs)
        if (c.browsable) c,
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
    return <_Section>[
      _Section(id: _homeId, label: StremioText.sectionHome, catalogs: all),
      if (movies.isNotEmpty)
        _Section(
          id: 'movies',
          label: StremioText.sectionMovies,
          catalogs: movies,
        ),
      if (series.isNotEmpty)
        _Section(
          id: 'series',
          label: StremioText.sectionSeries,
          catalogs: series,
        ),
      if (anime.isNotEmpty)
        _Section(id: 'anime', label: StremioText.sectionAnime, catalogs: anime),
      for (final String type in otherTypes)
        _Section(
          id: 'type:$type',
          label: _typeLabel(type),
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
    _update(() {
      _sectionId = id;
      _searchResults = null;
      _clearBrowseSelection();
      _shelfWindow = _kShelfBatchSize;
    });
    _pumpShelves();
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
      section.id == _homeId ? _interleaved(section.catalogs) : section.catalogs;

  /// The catalogs shown as shelves in [section]: the first [_shelfWindow].
  List<StremioCatalog> _shelfCatalogsFor(_Section section) {
    if (section.id == _libraryId) return const <StremioCatalog>[];
    final List<StremioCatalog> ordered = _orderedCatalogs(section);
    return ordered.length <= _shelfWindow
        ? ordered
        : ordered.sublist(0, _shelfWindow);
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

  String _shelfKey(StremioCatalog c) =>
      '$_epoch|${c.provider}|${c.type}|${c.id}';

  void _putShelf(String key, List<MediaItem> items) {
    _shelves.remove(key);
    _shelves[key] = items;
    while (_shelves.length > _kShelfCacheLimit) {
      _shelves.remove(_shelves.keys.first);
    }
  }

  /// Requests, in one progressive job, the shelves of the active section that
  /// are neither loaded nor failed. Each is drawn when its addon answers. A job
  /// already running returns at once; when it ends this runs again, so the
  /// section the user moved to (or a larger window) is picked up.
  void _pumpShelves() {
    final StremioClient? client = _client;
    if (!mounted || client == null || _shelfSub != null || _detailOpen) return;
    // Search results and a picked catalog replace the shelves on screen.
    if (_searchResults != null || _catalog != null) return;
    final _Section section = _activeSection(_buildSections(client));
    final List<StremioCatalog> batch = <StremioCatalog>[
      for (final StremioCatalog c in _shelfCatalogsFor(section))
        if (!_shelves.containsKey(_shelfKey(c)) &&
            !_shelfFailed.contains(_shelfKey(c)))
          c,
    ];
    if (batch.isEmpty) return;
    final int epoch = _epoch;
    final int run = ++_shelfRun;
    final List<String> keys = <String>[
      for (final StremioCatalog c in batch) _shelfKey(c),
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
            if (!mounted || run != _shelfRun || epoch != _epoch) return;
            if (event.slot < 0 || event.slot >= keys.length) return;
            answered.add(event.slot);
            final String key = keys[event.slot];
            _update(() {
              _shelfPending.remove(key);
              if (event.error != null && event.items.isEmpty) {
                _shelfFailed.add(key);
              } else {
                _putShelf(key, event.items);
              }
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
      if (epoch == _epoch) {
        for (int i = 0; i < keys.length; i++) {
          if (!answered.contains(i)) _shelfFailed.add(keys[i]);
        }
      }
    });
    _pumpShelves();
  }

  void _retryShelf(String key) {
    _update(() => _shelfFailed.remove(key));
    _pumpShelves();
  }

  // ── actions ──────────────────────────────────────────────────────────────

  Future<void> _signIn(StremioClient client) async {
    final String email = _email.text.trim();
    final String password = _password.text;
    if (email.isEmpty || password.isEmpty) return;
    // Not retryable: the closure would hold the password.
    final Future<void> attempt = _run(
      () => client.login(email, password),
      retryable: false,
    );
    // The field is emptied as soon as the attempt is under way; the local
    // `password` only lives until the request has been handed to the core.
    _password.clear();
    await attempt;
    _syncBrowseWithCore();
  }

  Future<void> _signOut(StremioClient client) async {
    await _run(client.logout);
    if (!mounted) return;
    _syncBrowseWithCore();
    if (!client.authenticated) _update(_resetBrowse);
  }

  Future<void> _install(StremioClient client) async {
    final Uri? uri = Uri.tryParse(_manifest.text.trim());
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'stremio') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      _fail(StremioText.addonHttpsOnly);
      return;
    }
    final String manifestUrl = uri.toString();
    // Not retryable: the closure would hold the manifest URL, which may carry
    // an addon access token.
    final Future<void> attempt = _run(
      () => client.install(manifestUrl),
      retryable: false,
    );
    _manifest.clear();
    await attempt;
    _syncBrowseWithCore();
  }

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
            _fail(
              StremioText.errorFor(
                error is StremioException ? error.code : StremioText.unexpected,
              ),
            );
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
    _stopStreams();
    _detailOpen = true;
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
          ),
        ),
      );
    } finally {
      _detailOpen = false;
    }
    if (!mounted) return;
    // Progress and favorites may have changed while the player was open; the
    // shelves cut short on the way in resume.
    _update(() {});
    _pumpShelves();
  }

  Future<void> _openAccountSheet() async {
    await adaptiveModalSheet<void>(
      context: context,
      builder: (BuildContext sheetContext) => ListenableBuilder(
        listenable: _tick,
        builder: (BuildContext context, Widget? child) =>
            _accountSheet(context),
      ),
    );
  }

  static bool _isSaved(StremioClient client, MediaItem item) {
    for (final LibraryEntry entry in client.favorites) {
      if (entry.item.id == item.id) return true;
    }
    return false;
  }

  // ── view ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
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
      return ListView(
        padding: EdgeInsets.fromLTRB(16, top, 16, bottom),
        children: <Widget>[
          if (_error != null) _errorNotice() else const SizedBox.shrink(),
          if (_error == null)
            Center(child: adaptiveIndicator(context: context)),
        ],
      );
    }
    final List<_Section> sections = _buildSections(client);
    final _Section active = _activeSection(sections);
    final bool browsing = _catalog != null && _searchResults == null;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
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
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: cap),
              child: SingleChildScrollView(
                // The page's own scroll view owns the primary controller.
                primary: false,
                padding: EdgeInsets.fromLTRB(16, top, 16, 8),
                child: _header(context, client, sections, active),
              ),
            ),
            Expanded(
              child: FushiEntranceScope(
                replayKey: active.id,
                child: CustomScrollView(
                  // A new section (or browse mode) starts at the top.
                  key: ValueKey<String>(
                    '${active.id}|${browsing ? 'browse' : 'shelves'}',
                  ),
                  slivers: <Widget>[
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
                    ..._bodySlivers(context, client, active, stagger),
                    SliverToBoxAdapter(child: SizedBox(height: bottom)),
                  ],
                ),
              ),
            ),
          ],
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

  /// The compact top bar: category pills on the left, Search / Sync / Account
  /// on the right; a thin row for background work and the search field below.
  Widget _header(
    BuildContext context,
    StremioClient client,
    List<_Section> sections,
    _Section active,
  ) {
    final bool working = _busy || _coreLoading;
    final String account =
        '${StremioText.accountAndAddons} · '
        '${client.authenticated ? StremioText.statusSignedIn : StremioText.statusGuest}'
        ' · ${StremioText.addonCount(client.addons.length)}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (_error != null) _errorNotice(),
        Row(
          children: <Widget>[
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: <Widget>[
                    for (final _Section s in sections)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: FushiSelectableChip(
                          label: s.label,
                          selected: s.id == active.id && _searchResults == null,
                          allowLabelOverflow: true,
                          onSelected: (bool _) => _selectSection(s.id),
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
              enabled: !_busy,
              onTap: () => unawaited(_run(client.sync)),
            ),
            FushiIconButton(
              icon: FushiIcons.account,
              tooltip: account,
              // A dot while nobody is signed in.
              badge: !client.authenticated,
              onTap: () => unawaited(_openAccountSheet()),
            ),
          ],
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
  ) {
    final List<MediaItem>? search = _searchResults;
    if (search != null) return _searchSlivers(client, search, stagger);
    if (active.id == _libraryId) return _librarySlivers(client, stagger);
    if (_catalog != null) return _browseSlivers(client, active, stagger);
    return _shelfSlivers(context, client, active, stagger);
  }

  Widget _pad(Widget sliver) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    sliver: sliver,
  );

  /// A wrapping grid of posters (search results, "Browse & genres" pages): the
  /// column count follows the width, and a cell is the 2:3 art plus the title
  /// under it.
  Widget _grid(StremioClient client, List<MediaItem> items) {
    return SliverLayoutBuilder(
      builder: (BuildContext context, SliverConstraints constraints) {
        const double gap = 12;
        final double width = constraints.crossAxisExtent - 32;
        int columns = (width / (_kGridCellMax + gap)).ceil();
        if (columns < 2) columns = 2;
        final double cell = (width - gap * (columns - 1)) / columns;
        return SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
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
              onTap: () => unawaited(_open(client, items[i])),
            ),
          ),
        );
      },
    );
  }

  // Search: the grid fills in as addons answer.
  List<Widget> _searchSlivers(
    StremioClient client,
    List<MediaItem> items,
    Widget Function(Widget) stagger,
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
        _grid(client, items),
    ];
  }

  // Shelf mode: hero, guest banner, library shelves, catalog shelves, browse.
  List<Widget> _shelfSlivers(
    BuildContext context,
    StremioClient client,
    _Section active,
    Widget Function(Widget) stagger,
  ) {
    final _HeroData? hero = _heroFor(client, active);
    final List<StremioCatalog> shelfCatalogs = _shelfCatalogsFor(active);
    final bool home = active.id == _homeId;
    final List<LibraryEntry> watching = home
        ? client.continueWatching.toList()
        : const <LibraryEntry>[];
    final List<LibraryEntry> favorites = home
        ? client.favorites.toList()
        : const <LibraryEntry>[];
    final bool nothing =
        active.catalogs.isEmpty && watching.isEmpty && favorites.isEmpty;
    // While the first shelves are on their way the hero holds its place.
    final bool heroLoading = hero == null && _shelfPending.isNotEmpty;
    return <Widget>[
      if (hero != null)
        _heroSliver(client, hero)
      else if (heroLoading)
        _pad(
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(top: 8),
              child: _HeroSkeleton(),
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
                    onPressed: () => unawaited(_openAccountSheet()),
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
        _grid(client, _results)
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

  _HeroData? _heroFor(StremioClient client, _Section section) {
    if (section.id == _homeId) {
      for (final LibraryEntry entry in client.continueWatching) {
        return _HeroData(item: entry.item, entry: entry);
      }
    }
    for (final StremioCatalog c in _shelfCatalogsFor(section)) {
      final List<MediaItem>? items = _shelves[_shelfKey(c)];
      if (items != null && items.isNotEmpty) {
        return _HeroData(item: items.first);
      }
    }
    return null;
  }

  Widget _heroSliver(StremioClient client, _HeroData hero) {
    final LibraryEntry? entry = hero.entry;
    final String? videoId = entry?.videoId;
    final bool saved = _isSaved(client, hero.item);
    return _pad(
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: _HeroCard(
            item: hero.item,
            fraction: entry != null && entry.durationMs > 0
                ? entry.positionMs / entry.durationMs
                : null,
            primaryLabel: entry == null
                ? StremioText.watch
                : StremioText.resume,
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
            onToggleSave: _busy
                ? null
                : () =>
                      unawaited(_run(() => client.favorite(hero.item, !saved))),
          ),
        ),
      ),
    );
  }

  Widget _shelfBlock(StremioClient client, StremioCatalog catalog) {
    final String key = _shelfKey(catalog);
    final List<MediaItem>? items = _shelves[key];
    final String title = '${catalog.name} · ${stremioTypeLabel(catalog.type)}';
    if (items != null) {
      // An addon with nothing to show leaves no gap.
      if (items.isEmpty) return const SizedBox.shrink();
      return _PosterShelf(
        title: title,
        itemCount: items.length,
        onSeeAll: () => unawaited(_load(client, more: false, catalog: catalog)),
        itemBuilder: (BuildContext context, int i) => _PosterCard(
          title: items[i].name,
          posterUrl: items[i].poster,
          onTap: () => unawaited(_open(client, items[i])),
        ),
      );
    }
    final bool failed = _shelfFailed.contains(key);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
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
        return _PosterCard(
          title: e.item.name,
          posterUrl: e.item.poster,
          fraction: e.durationMs > 0 && e.positionMs > 0
              ? e.positionMs / e.durationMs
              : null,
          onTap: () => unawaited(_open(client, e.item)),
        );
      },
    );
  }

  List<Widget> _librarySlivers(
    StremioClient client,
    Widget Function(Widget) stagger,
  ) {
    final List<LibraryEntry> watching = client.continueWatching.toList();
    final List<LibraryEntry> favorites = client.favorites.toList();
    final List<LibraryEntry> history = client.history.toList();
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
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: <Widget>[
              for (final StremioCatalog c in active.catalogs)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FushiSelectableChip(
                    label: '${c.name} · ${stremioTypeLabel(c.type)}',
                    tooltip: c.provider,
                    selected: identical(c, selected),
                    allowLabelOverflow: true,
                    onSelected: _busy
                        ? null
                        : (bool _) =>
                              unawaited(_load(client, more: false, catalog: c)),
                  ),
                ),
            ],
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

  // ── account & addons sheet ───────────────────────────────────────────────

  Widget _accountSheet(BuildContext context) {
    final StremioClient? client = _client;
    if (client == null) return const SizedBox.shrink();
    final ThemeData theme = Theme.of(context);
    return FushiModalSheetFrame(
      title: StremioText.accountAndAddons,
      subtitle: StremioText.accountSheetSubtitle,
      leadingIcon: FushiIcons.account,
      maxHeightFactor: 0.9,
      scrollable: true,
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (_error != null) _errorNotice(),
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    client.authenticated
                        ? StremioText.statusSignedIn
                        : StremioText.statusGuest,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                if (_busy || _coreLoading)
                  SizedBox.square(
                    dimension: 20,
                    child: adaptiveIndicator(context: context, strokeWidth: 2),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                FushiOutlinedButton(
                  onPressed: _busy ? null : () => unawaited(_run(client.sync)),
                  child: const Text(StremioText.sync),
                ),
                if (client.authenticated)
                  FushiOutlinedButton(
                    onPressed: _busy ? null : () => unawaited(_signOut(client)),
                    child: const Text(StremioText.signOut),
                  ),
              ],
            ),
            if (!client.authenticated) ...<Widget>[
              const SizedBox(height: 12),
              FushiTextField(
                controller: _email,
                labelText: StremioText.email,
                keyboardType: TextInputType.emailAddress,
                autocorrect: false,
              ),
              const SizedBox(height: 8),
              FushiTextField(
                controller: _password,
                labelText: StremioText.password,
                obscureText: true,
                autocorrect: false,
                onSubmitted: (_) => unawaited(_signIn(client)),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: FushiFilledButton(
                  onPressed: _busy ? null : () => unawaited(_signIn(client)),
                  child: const Text(StremioText.signIn),
                ),
              ),
            ],
            const FushiSectionTitle(StremioText.addons),
            if (client.addons.isEmpty) const Text(StremioText.addonsEmpty),
            for (final StremioAddon addon in client.addons)
              _addonRow(client, addon, theme),
            const SizedBox(height: 12),
            FushiTextField(
              controller: _manifest,
              hintText: StremioText.addonUrlHintBoth,
              keyboardType: TextInputType.url,
              autocorrect: false,
              onSubmitted: (_) => unawaited(_install(client)),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: FushiFilledButton.tonal(
                // Installing always takes this explicit tap: nothing pastes or
                // auto-submits a manifest URL.
                onPressed: _busy ? null : () => unawaited(_install(client)),
                child: const Text(StremioText.addonInstall),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _addonRow(StremioClient client, StremioAddon addon, ThemeData theme) {
    final String resources = addon.resources.isEmpty
        ? StremioText.addonNoResources
        : addon.resources.join(' · ');
    return FushiListItem(
      title: Text(safeStremioProviderName(addon.name)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            <String>[
              resources,
              if (addon.protected) StremioText.addonProtected,
            ].join(' · '),
          ),
          if (!addon.usable)
            Text(
              StremioText.addonNotUsable,
              style: TextStyle(color: theme.colorScheme.error),
            ),
        ],
      ),
      trailing: addon.protected
          ? null
          : FushiTextButton(
              onPressed: _busy
                  ? null
                  : () => unawaited(_run(() => client.uninstall(addon))),
              child: const Text(StremioText.addonUninstall),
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
class _PosterShelf extends StatelessWidget {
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
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: <Widget>[
              Expanded(child: FushiSectionTitle(title)),
              if (onSeeAll != null)
                FushiTextButton(
                  onPressed: onSeeAll,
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
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: itemCount,
            itemBuilder: (BuildContext context, int i) => Padding(
              padding: const EdgeInsets.only(right: 12),
              child: SizedBox(
                width: _kPosterWidth,
                child: itemBuilder(context, i),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
      ],
    );
  }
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
  });

  final String title;
  final String? posterUrl;
  final VoidCallback onTap;

  /// Watched fraction (`0..1`) to draw under the art.
  final double? fraction;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final double? watched = fraction;
    final Widget placeholder = ColoredBox(
      color: theme.colorScheme.surfaceContainerHighest,
      child: const Center(child: FushiIcon(FushiIcons.brokenImage)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AspectRatio(
          aspectRatio: 2 / 3,
          child: FushiPressScale(
            child: FushiHoverLift(
              builder: (BuildContext context, bool hovering) => FushiCard(
                padding: EdgeInsets.zero,
                pressScale: false,
                onTap: onTap,
                child: StremioNetworkImage(
                  url: posterUrl,
                  cacheWidth: 320,
                  placeholder: placeholder,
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
            style: theme.textTheme.labelMedium,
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
  const _HeroSkeleton();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) => SizedBox(
        height: _heroHeight(constraints.maxWidth),
        child: FushiCard(
          padding: EdgeInsets.zero,
          child: Center(child: adaptiveIndicator(context: context)),
        ),
      ),
    );
  }
}

/// The spotlight: a 16:9 backdrop with a scrim, the badge, title, a short
/// description and the watched progress, and under it the Nuvio play row: a
/// wide Watch / Resume button, Details, and a Save (bookmark) toggle.
class _HeroCard extends StatelessWidget {
  const _HeroCard({
    required this.item,
    required this.primaryLabel,
    required this.saved,
    required this.onPrimary,
    required this.onDetails,
    required this.onToggleSave,
    this.fraction,
  });

  final MediaItem item;
  final String primaryLabel;
  final bool saved;
  final VoidCallback onPrimary;
  final VoidCallback onDetails;

  /// Null while another action runs: the toggle is then disabled.
  final VoidCallback? onToggleSave;
  final double? fraction;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String? releaseInfo = item.releaseInfo?.trim();
    final String? description = item.description?.trim();
    final double? watched = fraction;
    final String badge = <String>[
      if (releaseInfo != null && releaseInfo.isNotEmpty) releaseInfo,
      stremioTypeLabel(item.type),
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            return SizedBox(
              height: _heroHeight(constraints.maxWidth),
              child: FushiCard(
                padding: EdgeInsets.zero,
                onTap: onDetails,
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    StremioNetworkImage(
                      url: item.background ?? item.poster,
                      cacheWidth: 960,
                      placeholder: ColoredBox(
                        color: theme.colorScheme.surfaceContainerHighest,
                      ),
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
                            StremioProgressBar(
                              fraction: watched,
                              onImage: true,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 12),
        Row(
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
      ],
    );
  }
}

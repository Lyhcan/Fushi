/// The Stremio validation route: a Nuvio-inspired, cinematic front end for the
/// official Stremio core.
///
/// Reachable only in builds with `--dart-define=FUSHI_STREMIO=true` and only
/// where [StoreRestrictedCapability.onlineVideoSource] is available
/// ([isStremioSourcesAvailable]). The gate is checked in [initState] **before**
/// the vault is read or the native core is created, so a build without the flag
/// pays nothing and a gated-off platform never touches Stremio.
///
/// The page is a strip of **sections** built from the catalogs the installed
/// addons advertise (Home, Movies, Series, Anime, other types, Library), a hero
/// spotlight, and horizontal poster shelves. At most [_kShelfLimit] catalogs of
/// the active section are fetched, one at a time, so a low-end device is never
/// asked for everything at once. Account, sync and addon management live in one
/// sheet; titles open the detail page with its stream picker.
///
/// It can be mounted standalone (a page with its own scaffold) or `embedded` in
/// the video library shell, which then provides the floating header.
library;

import 'dart:async';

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

/// Catalogs of the active section fetched automatically (one at a time).
const int _kShelfLimit = 3;

/// Loaded shelves kept in memory; the oldest is dropped beyond this.
const int _kShelfCacheLimit = 12;

const double _kPosterWidth = 124;
const double _kPosterHeight = 186;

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

/// One entry of the section strip.
class _Section {
  const _Section({
    required this.id,
    required this.label,
    required this.icon,
    required this.catalogs,
  });

  final String id;
  final String label;
  final IconData icon;

  /// Catalogs that belong to the section (all of them for Home).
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

  /// Cross-catalog search results; null when not showing a search.
  List<MediaItem>? _searchResults;

  // The catalog picked in "Browse & genres", with its paged results.
  StremioCatalog? _catalog;
  List<MediaItem> _results = const <MediaItem>[];
  bool _hasMore = false;
  String? _genre;

  // Shelves: one first page per catalog, fetched sequentially and kept in a
  // small bounded map. [_epoch] changes with the account or the addon set, so
  // an answer to an older state is dropped.
  int _epoch = 0;
  final Map<String, List<MediaItem>> _shelves = <String, List<MediaItem>>{};
  final Set<String> _shelfFailed = <String>{};
  String? _shelfLoading;
  bool _pumping = false;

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
    unawaited(_pumpShelves());
  }

  /// `setState` plus a tick for the account sheet.
  void _update(VoidCallback change) {
    if (!mounted) return;
    setState(change);
    _tick.value++;
  }

  void _onEvent(StremioEvent event) {
    if (!mounted) return;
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
    _update(() {
      _epoch++;
      _shelves.clear();
      _shelfFailed.clear();
    });
    unawaited(_pumpShelves());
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
      unawaited(_pumpShelves());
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
    _clearBrowseSelection();
    _query.clear();
    _searchOpen = false;
    _searchResults = null;
    _epoch++;
    _shelves.clear();
    _shelfFailed.clear();
  }

  /// Runs [action], showing a value-free error on failure.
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
    }
  }

  @override
  void dispose() {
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

  /// Home and Library always; Movies, Series and Anime when a catalog of that
  /// kind exists (anime also by name, so addons that file it under movie or
  /// series are found); one section for every other catalog type.
  List<_Section> _buildSections(StremioClient client) {
    final List<StremioCatalog> all = client.catalogs;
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
      _Section(
        id: _homeId,
        label: StremioText.sectionHome,
        icon: FushiIcons.home,
        catalogs: all,
      ),
      if (movies.isNotEmpty)
        _Section(
          id: 'movies',
          label: StremioText.sectionMovies,
          icon: FushiIcons.video,
          catalogs: movies,
        ),
      if (series.isNotEmpty)
        _Section(
          id: 'series',
          label: StremioText.sectionSeries,
          icon: FushiIcons.tv,
          catalogs: series,
        ),
      if (anime.isNotEmpty)
        _Section(
          id: 'anime',
          label: StremioText.sectionAnime,
          icon: FushiIcons.star,
          catalogs: anime,
        ),
      for (final String type in otherTypes)
        _Section(
          id: 'type:$type',
          label: _typeLabel(type),
          icon: FushiIcons.apps,
          catalogs: <StremioCatalog>[
            for (final StremioCatalog c in all)
              if (c.type == type) c,
          ],
        ),
      const _Section(
        id: _libraryId,
        label: StremioText.sectionLibrary,
        icon: FushiIcons.collections,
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
    if (id == _sectionId && _searchResults == null) return;
    _update(() {
      _sectionId = id;
      _searchResults = null;
      _clearBrowseSelection();
    });
    unawaited(_pumpShelves());
  }

  // ── shelves ──────────────────────────────────────────────────────────────

  /// A catalog can be shown without the user asking for anything: it needs no
  /// search text and no filter but (at most) a genre we can pick ourselves.
  static bool _shelfEligible(StremioCatalog c) {
    if (c.searchRequired) return false;
    final Set<String> required = c.requiredFilters;
    if (required.isEmpty) return true;
    return required.length == 1 &&
        required.contains('genre') &&
        c.genres.isNotEmpty;
  }

  /// The catalogs shown as shelves in [section]: at most [_kShelfLimit]. Home
  /// takes one of each type first, so it is not three movie lists.
  List<StremioCatalog> _shelfCatalogsFor(_Section section) {
    if (section.id == _libraryId) return const <StremioCatalog>[];
    final List<StremioCatalog> eligible = <StremioCatalog>[
      for (final StremioCatalog c in section.catalogs)
        if (_shelfEligible(c)) c,
    ];
    if (section.id != _homeId) {
      return eligible.take(_kShelfLimit).toList();
    }
    final List<StremioCatalog> picked = <StremioCatalog>[];
    final Set<String> types = <String>{};
    for (final StremioCatalog c in eligible) {
      if (picked.length >= _kShelfLimit) break;
      if (types.add(c.type)) picked.add(c);
    }
    for (final StremioCatalog c in eligible) {
      if (picked.length >= _kShelfLimit) break;
      if (!picked.contains(c)) picked.add(c);
    }
    return picked;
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

  /// Loads the shelves of the active section, strictly one request at a time.
  /// Re-entrant calls return at once; the running loop re-reads the active
  /// section after every answer, so it follows the user around.
  Future<void> _pumpShelves() async {
    if (_pumping) return;
    _pumping = true;
    try {
      while (mounted) {
        final StremioClient? client = _client;
        if (client == null) break;
        final _Section section = _activeSection(_buildSections(client));
        StremioCatalog? next;
        for (final StremioCatalog c in _shelfCatalogsFor(section)) {
          final String key = _shelfKey(c);
          if (!_shelves.containsKey(key) && !_shelfFailed.contains(key)) {
            next = c;
            break;
          }
        }
        if (next == null) break;
        final StremioCatalog catalog = next;
        final String key = _shelfKey(catalog);
        final int epoch = _epoch;
        _update(() => _shelfLoading = key);
        List<MediaItem>? page;
        try {
          page = await client.browse(catalog, genre: _genreFor(catalog, null));
        } on Object {
          page = null;
        }
        if (!mounted) return;
        final List<MediaItem>? loaded = page;
        _update(() {
          _shelfLoading = null;
          // An answer to an older account / addon set is not for this state.
          if (epoch != _epoch) return;
          if (loaded == null) {
            _shelfFailed.add(key);
          } else {
            _putShelf(key, loaded);
          }
        });
      }
    } finally {
      _pumping = false;
    }
  }

  void _retryShelf(String key) {
    _update(() => _shelfFailed.remove(key));
    unawaited(_pumpShelves());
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
  /// requires one; otherwise none.
  static String? _genreFor(StremioCatalog catalog, String? wanted) {
    final List<String> genres = catalog.genres;
    if (wanted != null && genres.contains(wanted)) return wanted;
    if (genres.isNotEmpty && catalog.requiredFilters.contains('genre')) {
      return genres.first;
    }
    return null;
  }

  Future<void> _load(
    StremioClient client, {
    required bool more,
    StremioCatalog? catalog,
  }) async {
    final StremioCatalog? target = catalog ?? _catalog;
    if (target == null) return;
    final String query = _query.text.trim();
    // Another catalog starts without the previous one's genre, except where
    // the catalog cannot be browsed without one.
    final bool switching = catalog != null && !identical(catalog, _catalog);
    final String? genre = _genreFor(target, switching ? null : _genre);
    final int skip = more ? _results.length : 0;
    await _run(() async {
      final List<MediaItem> page = await client.browse(
        target,
        search: target.searchable && query.isNotEmpty && _searchOpen
            ? query
            : null,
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

  Future<void> _searchAll(StremioClient client) async {
    final String query = _query.text.trim();
    if (query.isEmpty) return;
    await _run(() async {
      final List<MediaItem> found = await client.search(query);
      _update(() {
        _clearBrowseSelection();
        _searchResults = found;
      });
    });
  }

  void _clearSearch() {
    _query.clear();
    _update(() => _searchResults = null);
  }

  Future<void> _open(
    StremioClient client,
    MediaItem item, {
    StremioVideo? video,
    bool pick = false,
  }) async {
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
    // Progress and favorites may have changed while the player was open.
    _update(() {});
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
    int index = 0;
    Widget stagger(Widget child) =>
        FushiStaggeredEntrance(index: index++, child: child);
    return FushiEntranceScope(
      replayKey: active.id,
      child: CustomScrollView(
        slivers: <Widget>[
          SliverPadding(
            padding: EdgeInsets.fromLTRB(16, top, 16, 0),
            sliver: SliverToBoxAdapter(
              child: stagger(_header(context, client, sections, active)),
            ),
          ),
          ..._bodySlivers(context, client, active, stagger),
          SliverToBoxAdapter(child: SizedBox(height: bottom)),
        ],
      ),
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

  Widget _header(
    BuildContext context,
    StremioClient client,
    List<_Section> sections,
    _Section active,
  ) {
    final ThemeData theme = Theme.of(context);
    final bool working = _busy || _coreLoading;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          widget.embedded ? StremioText.embeddedHint : StremioText.devHint,
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        if (_error != null) _errorNotice(),
        // Sections.
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: <Widget>[
              for (final _Section s in sections) ...<Widget>[
                FushiSelectableChip(
                  label: s.label,
                  leadingIcon: s.icon,
                  selected: s.id == active.id && _searchResults == null,
                  allowLabelOverflow: true,
                  onSelected: (bool _) => _selectSection(s.id),
                ),
                const SizedBox(width: 8),
              ],
            ],
          ),
        ),
        const SizedBox(height: 8),
        // Quick actions.
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: <Widget>[
              FushiSelectableChip(
                label: StremioText.search,
                leadingIcon: FushiIcons.search,
                selected: _searchOpen,
                allowLabelOverflow: true,
                onSelected: (bool _) =>
                    _update(() => _searchOpen = !_searchOpen),
              ),
              const SizedBox(width: 8),
              FushiSelectableChip(
                label: StremioText.sync,
                leadingIcon: FushiIcons.sync,
                selected: false,
                allowLabelOverflow: true,
                onSelected: _busy
                    ? null
                    : (bool _) => unawaited(_run(client.sync)),
              ),
              const SizedBox(width: 8),
              FushiSelectableChip(
                label:
                    '${client.authenticated ? StremioText.statusSignedIn : StremioText.statusGuest}'
                    ' · ${StremioText.addonCount(client.addons.length)}',
                leadingIcon: FushiIcons.account,
                selected: false,
                allowLabelOverflow: true,
                onSelected: (bool _) => unawaited(_openAccountSheet()),
              ),
              if (client.pendingSync) ...<Widget>[
                const SizedBox(width: 8),
                const StremioPill(label: StremioText.statusPendingSync),
              ],
              if (working) ...<Widget>[
                const SizedBox(width: 12),
                SizedBox.square(
                  dimension: 20,
                  child: adaptiveIndicator(context: context, strokeWidth: 2),
                ),
                FushiTextButton(
                  onPressed: client.cancel,
                  child: const Text(StremioText.cancel),
                ),
              ],
            ],
          ),
        ),
        if (_searchOpen) ...<Widget>[
          const SizedBox(height: 8),
          FushiTextField(
            controller: _query,
            hintText: StremioText.searchHint,
            textInputAction: TextInputAction.search,
            clearable: true,
            onClear: _clearSearch,
            onSubmitted: (_) => unawaited(_searchAll(client)),
          ),
        ],
        if (!client.authenticated &&
            !_bannerDismissed &&
            active.id == _homeId &&
            _searchResults == null) ...<Widget>[
          const SizedBox(height: 12),
          FushiInlineNotice(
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
        ],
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
    if (search != null) {
      return <Widget>[
        _pad(
          SliverToBoxAdapter(
            child: stagger(
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: FushiSectionTitle(
                  '${StremioText.searchResults} (${search.length})',
                ),
              ),
            ),
          ),
        ),
        if (search.isEmpty)
          _pad(const SliverToBoxAdapter(child: Text(StremioText.resultsEmpty)))
        else
          _grid(client, search),
      ];
    }
    if (active.id == _libraryId) return _librarySlivers(client, stagger);
    return _catalogSlivers(context, client, active, stagger);
  }

  Widget _pad(Widget sliver) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    sliver: sliver,
  );

  /// A wrapping grid of posters (search results, "Browse & genres" pages).
  Widget _grid(StremioClient client, List<MediaItem> items) => _pad(
    SliverGrid.builder(
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 150,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 2 / 3,
      ),
      itemCount: items.length,
      itemBuilder: (BuildContext context, int i) => _PosterCard(
        title: items[i].name,
        posterUrl: items[i].poster,
        onTap: () => unawaited(_open(client, items[i])),
      ),
    ),
  );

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
    return _pad(
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(top: 16),
          child: _HeroCard(
            item: hero.item,
            fraction: entry != null && entry.durationMs > 0
                ? entry.positionMs / entry.durationMs
                : null,
            primaryLabel: entry == null
                ? StremioText.chooseSource
                : StremioText.resume,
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
          ),
        ),
      ),
    );
  }

  List<Widget> _catalogSlivers(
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
    return <Widget>[
      if (hero != null) _heroSliver(client, hero),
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
      if (active.catalogs.isNotEmpty)
        _pad(SliverToBoxAdapter(child: stagger(_browseBlock(client, active)))),
      if (_catalog != null && _results.isNotEmpty) _grid(client, _results),
      if (_catalog != null && _hasMore)
        _pad(
          SliverToBoxAdapter(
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
    ];
  }

  Widget _shelfBlock(StremioClient client, StremioCatalog catalog) {
    final String key = _shelfKey(catalog);
    final List<MediaItem>? items = _shelves[key];
    final String title = '${catalog.name} · ${stremioTypeLabel(catalog.type)}';
    if (items != null) {
      if (items.isEmpty) return const SizedBox.shrink();
      return _PosterShelf(
        title: title,
        itemCount: items.length,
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
            FushiInlineNotice(
              message: StremioText.shelfFailed,
              actions: <Widget>[
                FushiTextButton(
                  onPressed: () => _retryShelf(key),
                  child: const Text(StremioText.retry),
                ),
              ],
            )
          else
            Row(
              children: <Widget>[
                if (_shelfLoading == key)
                  SizedBox.square(
                    dimension: 18,
                    child: adaptiveIndicator(context: context, strokeWidth: 2),
                  ),
                const SizedBox(width: 8),
                const Text(StremioText.shelfLoading),
              ],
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
  /// through it. The results are the grid that follows this block.
  Widget _browseBlock(StremioClient client, _Section active) {
    final List<StremioCatalog> pickable = <StremioCatalog>[
      for (final StremioCatalog c in active.catalogs)
        if (!c.searchRequired) c,
    ];
    final StremioCatalog? selected = _catalog;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const FushiSectionTitle(StremioText.browse),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: <Widget>[
              for (final StremioCatalog c in pickable) ...<Widget>[
                FushiSelectableChip(
                  label: c.name,
                  tooltip: '${c.provider} · ${stremioTypeLabel(c.type)}',
                  selected: identical(c, selected),
                  allowLabelOverflow: true,
                  onSelected: _busy
                      ? null
                      : (bool _) =>
                            unawaited(_load(client, more: false, catalog: c)),
                ),
                const SizedBox(width: 8),
              ],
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
    final bool required = catalog.requiredFilters.contains('genre');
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

/// A titled horizontal row of posters, virtualized.
class _PosterShelf extends StatelessWidget {
  const _PosterShelf({
    required this.title,
    required this.itemCount,
    required this.itemBuilder,
  });

  final String title;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: FushiSectionTitle(title),
        ),
        SizedBox(
          height: _kPosterHeight,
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

/// A 2:3 poster with its title on a scrim, a press / hover response and an
/// optional watched-progress bar. Without a (loadable) poster the title still
/// shows, on a plain tile.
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

  /// Watched fraction (`0..1`) to draw along the bottom edge.
  final double? fraction;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final double? watched = fraction;
    final Widget placeholder = ColoredBox(
      color: theme.colorScheme.surfaceContainerHighest,
      child: const Center(child: FushiIcon(FushiIcons.brokenImage)),
    );
    return AspectRatio(
      aspectRatio: 2 / 3,
      child: FushiPressScale(
        child: FushiHoverLift(
          builder: (BuildContext context, bool hovering) => FushiCard(
            padding: EdgeInsets.zero,
            pressScale: false,
            onTap: onTap,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                StremioNetworkImage(
                  url: posterUrl,
                  cacheWidth: 320,
                  placeholder: placeholder,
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
                  left: 8,
                  right: 8,
                  bottom: watched == null ? 8 : 14,
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: Colors.white,
                    ),
                  ),
                ),
                if (watched != null)
                  Positioned(
                    left: 8,
                    right: 8,
                    bottom: 6,
                    child: StremioProgressBar(fraction: watched, onImage: true),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The spotlight: a backdrop with the title, its badges and a short
/// description, plus the two actions (choose a source / resume, details).
class _HeroCard extends StatelessWidget {
  const _HeroCard({
    required this.item,
    required this.primaryLabel,
    required this.onPrimary,
    required this.onDetails,
    this.fraction,
  });

  final MediaItem item;
  final String primaryLabel;
  final VoidCallback onPrimary;
  final VoidCallback onDetails;
  final double? fraction;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String? releaseInfo = item.releaseInfo?.trim();
    final String? description = item.description?.trim();
    final double? watched = fraction;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        // 16:9, but never taller than a phone-sized shelf region needs.
        final double height = (constraints.maxWidth * 9 / 16)
            .clamp(200.0, 340.0)
            .toDouble();
        return SizedBox(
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
                  placeholder: ColoredBox(
                    color: theme.colorScheme.surfaceContainerHighest,
                  ),
                ),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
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
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: <Widget>[
                          StremioPill(
                            label: stremioTypeLabel(item.type),
                            onImage: true,
                          ),
                          if (releaseInfo != null && releaseInfo.isNotEmpty)
                            StremioPill(label: releaseInfo, onImage: true),
                        ],
                      ),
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
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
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
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

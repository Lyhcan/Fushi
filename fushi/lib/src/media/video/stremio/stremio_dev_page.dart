/// Minimal validation route for the Stremio integration.
///
/// Reachable from the video "Sources" view only in builds with
/// `--dart-define=FUSHI_STREMIO=true` and only where
/// [StoreRestrictedCapability.onlineVideoSource] is available
/// ([isStremioSourcesAvailable]). The gate is checked in [initState] **before**
/// the vault is read or the native core is created, so a build without the flag
/// pays nothing and a gated-off platform never touches Stremio.
///
/// The account, addons, catalogs and library reuse Fushi controls. Playback
/// goes through [StremioVideoClient] into the existing immersion player.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fushi/src/media/video/stremio/stremio_gate.dart';
import 'package:fushi/src/media/video/stremio/stremio_secure_vault.dart';
import 'package:fushi/src/media/video/stremio/stremio_strings.dart';
import 'package:fushi/src/media/video/stremio/stremio_video_client.dart';
import 'package:fushi/src/models/app_model.dart';
import 'package:fushi/src/pages/implementations/video_fushi_page.dart';
import 'package:fushi/src/utils/adaptive/adaptive_widgets.dart';
import 'package:fushi/src/utils/components/fushi_floating_chrome.dart';
import 'package:fushi/src/utils/components/fushi_inline_notice.dart';
import 'package:fushi/src/utils/components/fushi_material_components.dart';
import 'package:fushi/src/utils/components/fushi_section_title.dart';
import 'package:fushi/src/utils/components/fushi_staggered_entrance.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_buttons.dart';
import 'package:fushi/src/utils/components/glass/fushi_icon.dart';
import 'package:fushi_engine/media/video/video_book_repository.dart';
import 'package:fushi_engine/sync/fushi_library_host_service.dart'
    show RemoteVideoInfo;
import 'package:fushi_stremio/fushi_stremio.dart';
import 'package:material_ui/material_ui.dart';

/// Entry row for the video "Sources" view. Rendered only when
/// [isStremioSourcesAvailable] (the caller checks; this widget re-checks so it
/// can never be mounted on a gated-off build).
class StremioSourcesEntry extends StatelessWidget {
  const StremioSourcesEntry({super.key});

  @override
  Widget build(BuildContext context) {
    if (!isStremioSourcesAvailable) return const SizedBox.shrink();
    return FushiListItem(
      leading: const FushiIcon(Icons.explore_outlined),
      title: const Text(StremioText.openTile),
      subtitle: const Text(StremioText.openTileSubtitle),
      trailing: const FushiIcon(Icons.chevron_right),
      onTap: () => Navigator.of(context).push(
        adaptivePageRoute<void>(
          context: context,
          builder: (BuildContext context) => const StremioDevPage(),
        ),
      ),
    );
  }
}

class StremioDevPage extends ConsumerStatefulWidget {
  const StremioDevPage({super.key});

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

  final TextEditingController _email = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _manifest = TextEditingController();
  final TextEditingController _query = TextEditingController();

  StremioCatalog? _catalog;
  List<MediaItem> _results = const <MediaItem>[];
  bool _hasMore = false;
  String? _genre;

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
  }

  void _onEvent(StremioEvent event) {
    if (!mounted) return;
    _syncBrowseWithCore();
    setState(() {
      _coreLoading = event.loading;
      final String? error = event.error;
      if (error != null && error.isNotEmpty) {
        _error = StremioText.errorFor(error);
      }
    });
  }

  void _fail(String message, {Future<void> Function()? retry}) {
    if (!mounted) return;
    setState(() {
      _error = message;
      _retry = retry;
    });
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
      setState(_resetBrowse);
      return;
    }
    if (live != null && !identical(live, current)) {
      setState(() => _catalog = live);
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

  /// Forgets the selected catalog, its genre, the search text and every result.
  /// Call inside `setState`.
  void _resetBrowse() {
    _catalog = null;
    _genre = null;
    _results = const <MediaItem>[];
    _hasMore = false;
    _query.clear();
  }

  /// Runs [action], showing a value-free error on failure.
  ///
  /// With [retryable] the failed action stays reachable through a "Try again"
  /// button, so the closure must never capture a secret: sign-in and addon
  /// install pass `retryable: false`, and a failed attempt makes the user type
  /// the value again.
  Future<void> _run(
    Future<void> Function() action, {
    bool retryable = true,
  }) async {
    if (!mounted) return;
    setState(() {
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
      if (mounted) setState(() => _busy = false);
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
    super.dispose();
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
    if (!client.authenticated) setState(_resetBrowse);
  }

  Future<void> _install(StremioClient client) async {
    final Uri? uri = Uri.tryParse(_manifest.text.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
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
        search: target.searchable && query.isNotEmpty ? query : null,
        genre: genre,
        skip: skip,
      );
      if (!mounted) return;
      setState(() {
        _catalog = target;
        _genre = genre;
        _results = more ? <MediaItem>[..._results, ...page] : page;
        _hasMore = target.paginated && page.isNotEmpty;
      });
    });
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

  Future<void> _pickGenre(StremioClient client, String? genre) async {
    final StremioCatalog? catalog = _catalog;
    if (catalog == null) return;
    final String? previous = _genre;
    setState(() => _genre = genre);
    await _load(client, more: false);
    // A failed load keeps the results (and so the genre) of the last good one.
    if (mounted && _error != null) setState(() => _genre = previous);
  }

  Future<void> _searchAll(StremioClient client) async {
    final String query = _query.text.trim();
    if (query.isEmpty) return;
    await _run(() async {
      final List<MediaItem> found = await client.search(query);
      if (!mounted) return;
      setState(() {
        _catalog = null;
        _genre = null;
        _results = found;
        _hasMore = false;
      });
    });
  }

  Future<void> _open(StremioClient client, MediaItem item) async {
    await Navigator.of(context).push(
      adaptivePageRoute<void>(
        context: context,
        builder: (BuildContext context) =>
            _StremioItemPage(client: client, item: item, appModel: _appModel),
      ),
    );
    if (mounted) setState(() {});
  }

  // ── view ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return FushiPageScaffold(
      title: StremioText.title,
      body: Builder(
        builder: (BuildContext context) => FushiFloatingChromeInset(
          top: MediaQuery.paddingOf(context).top,
          child: _body(context),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final StremioClient? client = _client;
    final ThemeData theme = Theme.of(context);
    final List<Widget> header = <Widget>[
      Text(StremioText.devHint, style: theme.textTheme.bodySmall),
      const SizedBox(height: 12),
      if (_error != null) ...<Widget>[
        FushiInlineNotice(
          severity: FushiNoticeSeverity.error,
          message: _error!,
          actions: <Widget>[
            if (_retry != null)
              FushiTextButton(
                onPressed: _busy ? null : () => unawaited(_retry!()),
                child: const Text(StremioText.retry),
              ),
            FushiTextButton(
              onPressed: () => setState(() {
                _error = null;
                _retry = null;
              }),
              child: const Text(StremioText.dismiss),
            ),
          ],
        ),
        const SizedBox(height: 12),
      ],
      if (client == null)
        if (_error == null)
          Center(child: adaptiveIndicator(context: context))
        else
          const SizedBox.shrink()
      else ...<Widget>[
        _status(client),
        _account(client),
        _addons(client),
        _browse(client),
      ],
    ];
    return FushiEntranceScope(
      child: CustomScrollView(
        slivers: <Widget>[
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              16,
              FushiFloatingChromeInset.of(context) + 8,
              16,
              0,
            ),
            sliver: SliverList.builder(
              itemCount: header.length,
              itemBuilder: (BuildContext context, int i) =>
                  FushiStaggeredEntrance(index: i, child: header[i]),
            ),
          ),
          if (client != null) ...<Widget>[
            _rows<MediaItem>(
              _results,
              (MediaItem item) => FushiListItem(
                title: Text(item.name),
                subtitle: Text(item.type),
                trailing: const FushiIcon(Icons.chevron_right),
                onTap: () => unawaited(_open(client, item)),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverList.list(
                children: <Widget>[
                  if (_hasMore)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FushiTextButton(
                        onPressed: _busy
                            ? null
                            : () => unawaited(_load(client, more: true)),
                        child: const Text(StremioText.loadMore),
                      ),
                    ),
                  const FushiSectionTitle(StremioText.library),
                  if (client.library.isEmpty)
                    const Text(StremioText.libraryEmpty),
                ],
              ),
            ),
            _rows<LibraryEntry>(
              client.library,
              (LibraryEntry entry) => FushiListItem(
                title: Text(entry.item.name),
                subtitle: Text(
                  <String>[
                    if (entry.continueWatching) StremioText.continueWatching,
                    if (entry.watched) StremioText.watched,
                    if (entry.favorite) StremioText.favorite,
                  ].join(' · '),
                ),
                onTap: () => unawaited(_open(client, entry.item)),
              ),
            ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 32)),
        ],
      ),
    );
  }

  Widget _rows<T>(List<T> rows, Widget Function(T) buildRow) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    sliver: SliverList.builder(
      itemCount: rows.length,
      itemBuilder: (BuildContext context, int i) => buildRow(rows[i]),
    ),
  );

  Widget _status(StremioClient client) {
    final bool working = _busy || _coreLoading;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: <Widget>[
          Text(
            client.authenticated
                ? StremioText.statusSignedIn
                : StremioText.statusGuest,
          ),
          if (client.pendingSync) const Text(StremioText.statusPendingSync),
          if (working) ...<Widget>[
            SizedBox.square(
              dimension: 20,
              child: adaptiveIndicator(context: context, strokeWidth: 2),
            ),
            FushiTextButton(
              onPressed: client.cancel,
              child: const Text(StremioText.cancel),
            ),
          ],
          FushiOutlinedButton(
            onPressed: _busy ? null : () => unawaited(_run(client.sync)),
            child: const Text(StremioText.sync),
          ),
        ],
      ),
    );
  }

  Widget _account(StremioClient client) {
    if (client.authenticated) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Align(
          alignment: Alignment.centerLeft,
          child: FushiOutlinedButton(
            onPressed: _busy ? null : () => unawaited(_signOut(client)),
            child: const Text(StremioText.signOut),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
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
        FushiFilledButton(
          onPressed: _busy ? null : () => unawaited(_signIn(client)),
          child: const Text(StremioText.signIn),
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _addons(StremioClient client) {
    final List<StremioAddon> addons = client.addons;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const FushiSectionTitle(StremioText.addons),
        if (addons.isEmpty) const Text(StremioText.addonsEmpty),
        for (final StremioAddon addon in addons)
          FushiListItem(
            title: Text(addon.name),
            subtitle: addon.protected
                ? const Text(StremioText.addonProtected)
                : null,
            trailing: addon.protected
                ? null
                : FushiTextButton(
                    onPressed: _busy
                        ? null
                        : () => unawaited(_run(() => client.uninstall(addon))),
                    child: const Text(StremioText.addonUninstall),
                  ),
          ),
        const SizedBox(height: 8),
        FushiTextField(
          controller: _manifest,
          hintText: StremioText.addonUrlHint,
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
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _browse(StremioClient client) {
    final List<StremioCatalog> catalogs = client.catalogs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const FushiSectionTitle(StremioText.catalogs),
        if (catalogs.isEmpty) const Text(StremioText.catalogsEmpty),
        for (final StremioCatalog catalog in catalogs)
          FushiListItem(
            selected: identical(catalog, _catalog),
            title: Text(catalog.name),
            subtitle: Text('${catalog.provider} · ${catalog.type}'),
            onTap: _busy
                ? null
                : () => unawaited(_load(client, more: false, catalog: catalog)),
          ),
        if (_catalog != null && _catalog!.genres.isNotEmpty)
          _genrePicker(client, _catalog!),
        const SizedBox(height: 8),
        FushiTextField(
          controller: _query,
          labelText: StremioText.search,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => unawaited(_searchAll(client)),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            FushiFilledButton.tonal(
              onPressed: _busy ? null : () => unawaited(_searchAll(client)),
              child: const Text(StremioText.search),
            ),
            if (_catalog != null)
              FushiOutlinedButton(
                onPressed: _busy
                    ? null
                    : () => unawaited(_load(client, more: false)),
                child: const Text(StremioText.load),
              ),
          ],
        ),
        const SizedBox(height: 8),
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
}

/// One title: details, favorite toggle and the playable videos.
class _StremioItemPage extends StatefulWidget {
  const _StremioItemPage({
    required this.client,
    required this.item,
    required this.appModel,
  });

  final StremioClient client;
  final MediaItem item;
  final AppModel appModel;

  @override
  State<_StremioItemPage> createState() => _StremioItemPageState();
}

class _StremioItemPageState extends State<_StremioItemPage> {
  late MediaItem _item = widget.item;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_loadDetails());
  }

  Future<void> _loadDetails() async {
    setState(() => _busy = true);
    try {
      final MediaItem detailed = await widget.client.details(widget.item);
      if (mounted) setState(() => _item = detailed);
    } on StremioException catch (e) {
      if (mounted) setState(() => _error = StremioText.errorFor(e.code));
    } on Object {
      if (mounted) {
        setState(() => _error = StremioText.errorFor(StremioText.unexpected));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _isFavorite {
    for (final LibraryEntry entry in widget.client.library) {
      if (entry.item.id == _item.id) return entry.favorite;
    }
    return false;
  }

  Future<void> _toggleFavorite() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.client.favorite(_item, !_isFavorite);
    } on StremioException catch (e) {
      if (mounted) setState(() => _error = StremioText.errorFor(e.code));
    } on Object {
      if (mounted) {
        setState(() => _error = StremioText.errorFor(StremioText.unexpected));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _play(StremioVideo video) async {
    final StremioVideoClient videoClient = StremioVideoClient(
      stremio: StremioClientPlayback(widget.client),
      item: _item,
    );
    final List<RemoteVideoInfo> members = videoClient.remoteVideos;
    final String playerId = videoClient.playerIdOf(video);
    final int index = members.indexWhere(
      (RemoteVideoInfo i) => i.id == playerId,
    );
    if (index < 0) {
      videoClient.close();
      return;
    }
    await Navigator.of(context).push(
      adaptivePageRoute<void>(
        context: context,
        builder: (BuildContext context) => VideoFushiPage.neutralizedRemote(
          info: members[index],
          repo: VideoBookRepository(widget.appModel.database),
          client: videoClient,
          remoteCollectionMembers: members.length > 1 ? members : null,
          initialEpisodeIndex: members.length > 1 ? index : null,
          // The page tears the client down after its final progress report.
          ownsRemoteClient: true,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final List<StremioVideo> videos = StremioVideoClient.orderedVideos(_item);
    final String? description = _item.description;
    return FushiPageScaffold(
      title: _item.name,
      body: Builder(
        builder: (BuildContext context) => FushiFloatingChromeInset(
          top: MediaQuery.paddingOf(context).top,
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              FushiFloatingChromeInset.of(context) + 8,
              16,
              32,
            ),
            children: <Widget>[
              if (_error != null) ...<Widget>[
                FushiInlineNotice(
                  severity: FushiNoticeSeverity.error,
                  message: _error!,
                  actions: <Widget>[
                    FushiTextButton(
                      onPressed: _busy ? null : () => unawaited(_loadDetails()),
                      child: const Text(StremioText.retry),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              if (description != null && description.isNotEmpty) ...<Widget>[
                Text(description),
                const SizedBox(height: 12),
              ],
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  FushiOutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => unawaited(_toggleFavorite()),
                    child: Text(
                      _isFavorite
                          ? StremioText.unfavorite
                          : StremioText.favorite,
                    ),
                  ),
                  if (_busy)
                    SizedBox.square(
                      dimension: 20,
                      child: adaptiveIndicator(
                        context: context,
                        strokeWidth: 2,
                      ),
                    ),
                ],
              ),
              FushiSectionTitle(
                videos.length > 1 ? StremioText.episodes : StremioText.play,
              ),
              if (videos.isEmpty) const Text(StremioText.noEpisodes),
              for (final StremioVideo video in videos)
                FushiListItem(
                  leading: const FushiIcon(Icons.play_arrow),
                  title: Text(_label(video)),
                  onTap: () => unawaited(_play(video)),
                ),
            ],
          ),
        ),
      ),
    );
  }

  String _label(StremioVideo video) {
    final int? season = video.season;
    final int? episode = video.episode;
    final String code = season != null && episode != null
        ? 'S${season.toString().padLeft(2, '0')}'
              'E${episode.toString().padLeft(2, '0')} · '
        : '';
    final String title = video.title.trim().isEmpty
        ? _item.name
        : video.title.trim();
    return '$code$title';
  }
}

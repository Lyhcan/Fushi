/// The one warm Stremio session of the app.
///
/// **Strictly lazy.** Nothing here runs at startup: the hub is created the first
/// time the Stremio tab or the Stremio settings open, and only when
/// [isStremioSourcesAvailable] says so. The first open creates and initializes
/// the `StremioClient` (vault read, native core, restore, sync) and loads the
/// local preferences and the source memory.
///
/// **It then stays warm.** Leaving the tab does not dispose the client: the
/// initialized core, the signed-in account, the preferences, the source memory
/// and a bounded cache of the shelves already fetched all stay in memory, so
/// opening Video -> Stremio again is instant, with no "connect your account"
/// flash and no shelf spinners. Pages stop *their own* progressive jobs when
/// they go away; they never dispose the client.
///
/// The hub also owns what two screens (the Stremio tab and the Stremio settings)
/// must agree on: the busy state, the "which addons are switched off" bridge to
/// the core, the cache invalidation when the account or the addon set changes,
/// and the quiet background auto-sync.
///
/// Secrets stay out of it: [login] and [install] hand their argument straight to
/// the core and keep nothing, so a failed attempt can never be retried from a
/// closure that remembers a password or a manifest URL. Errors surface as
/// `StremioException` codes; [describeStremioError] turns them into text that
/// carries no value.
library;

import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:fushi/src/media/video/stremio/stremio_gate.dart';
import 'package:fushi/src/media/video/stremio/stremio_prefs.dart';
import 'package:fushi/src/media/video/stremio/stremio_source_memory.dart';
import 'package:fushi/src/media/video/stremio/stremio_strings.dart';
import 'package:fushi/src/models/app_model.dart';
import 'package:fushi_stremio/fushi_stremio.dart';

/// How long after the last sync a quiet auto-sync is due again.
const Duration kStremioAutoSyncInterval = Duration(minutes: 5);

/// Shelves kept warm in memory (all sections); the oldest is dropped beyond it.
const int kStremioShelfCacheLimit = 48;

/// How long a cached shelf is shown without asking its addon again.
const Duration kStremioShelfTtl = Duration(minutes: 15);

/// Operations after which the account or the addon set may differ.
const Set<String> kStremioCatalogOperations = <String>{
  'initialize',
  'login',
  'logout',
  'sync',
  'install',
  'uninstall',
  'reorder',
  'disabled_addons',
};

/// Progressive jobs: they report through their own streams and never drive a
/// busy indicator.
const Set<String> kStremioStreamingOperations = <String>{
  'shelves_start',
  'shelves_next',
  'search_start',
  'search_next',
  'streams_start',
  'streams_next',
  'subtitles_start',
  'subtitles_next',
  'abort_job',
};

/// Text for [error] that carries no value: the core's short error code mapped to
/// an actionable sentence.
String describeStremioError(Object error) => StremioText.errorFor(
  error is StremioException ? error.code : StremioText.unexpected,
);

/// Whether a quiet background sync is due.
///
/// It needs an initialized, signed-in session with auto-sync on and nothing
/// else running. Then it is due when [force] (just back from playback), when
/// nothing was synced yet, or when the last sync is [kStremioAutoSyncInterval]
/// old.
bool stremioAutoSyncDue({
  required bool initialized,
  required bool authenticated,
  required bool autoSync,
  required bool busy,
  required DateTime now,
  DateTime? lastSyncedAt,
  bool force = false,
}) {
  if (!initialized || !authenticated || !autoSync || busy) return false;
  if (force || lastSyncedAt == null) return true;
  return now.difference(lastSyncedAt) >= kStremioAutoSyncInterval;
}

/// The addon order for `StremioClient.reorderAddons` after moving the addon at
/// [index] by [delta] places (`-1` up, `1` down): `order[newPosition]` is the
/// old index. Null when the move leaves the list.
List<int>? stremioMovedAddonOrder(int length, int index, int delta) {
  final int target = index + delta;
  if (index < 0 || index >= length || target < 0 || target >= length) {
    return null;
  }
  final List<int> order = List<int>.generate(length, (int i) => i);
  final int moved = order.removeAt(index);
  order.insert(target, moved);
  return order;
}

/// What the shelves depend on: the account state and every catalog with whether
/// it is browsable. Equal signatures mean the cached shelves are still right.
String stremioCatalogSignature(
  Iterable<StremioCatalog> catalogs,
  bool authenticated,
) {
  final StringBuffer out = StringBuffer(authenticated ? 'in' : 'guest');
  for (final StremioCatalog catalog in catalogs) {
    out
      ..write(';')
      ..write(catalog.catalogKey)
      ..write(catalog.browsable ? '+' : '-');
  }
  return out.toString();
}

final class _CachedShelf {
  const _CachedShelf(this.items, this.at);

  final List<MediaItem> items;
  final DateTime at;
}

class StremioSessionHub extends ChangeNotifier {
  StremioSessionHub._({bool Function()? gate, DateTime Function()? now})
    : _gate = gate ?? (() => isStremioSourcesAvailable),
      _now = now ?? DateTime.now;

  /// The app's single session. Created on first use, never at startup.
  static final StremioSessionHub instance = StremioSessionHub._();

  /// A separate hub with an injected gate and clock, for tests.
  @visibleForTesting
  factory StremioSessionHub.forTesting({
    bool Function()? gate,
    DateTime Function()? now,
  }) => StremioSessionHub._(gate: gate, now: now);

  final bool Function() _gate;
  final DateTime Function() _now;

  StremioClient? _client;
  StremioPrefsStore? _prefs;
  StremioSourceMemory? _sourceMemory;
  StreamSubscription<StremioEvent>? _events;
  Future<void>? _initFuture;
  bool _initialized = false;
  String? _initError;

  int _actions = 0;
  bool _autoSyncing = false;
  bool _applyingDisabled = false;
  bool _coreLoading = false;
  DateTime? _lastSyncedAt;

  int _epoch = 0;
  String _signature = '';
  final LinkedHashMap<String, _CachedShelf> _shelves =
      LinkedHashMap<String, _CachedShelf>();
  int _foregroundRoutes = 0;
  final List<String> _activeDetailVideoIds = <String>[];

  /// The core is up and the preferences are loaded.
  bool get initialized => _initialized;

  /// Why the last start failed (value-free text), or null.
  String? get initError => _initError;

  /// The warm client. Only meaningful once [initialized].
  StremioClient? get client => _initialized ? _client : null;

  StremioPrefsStore? get prefs => _prefs;
  StremioSourceMemory? get sourceMemory => _sourceMemory;

  /// An action started through the hub is running.
  bool get busy => _actions > 0;

  /// The core reports work in the background (a sync, an install...).
  bool get coreLoading => _coreLoading;

  DateTime? get lastSyncedAt => _lastSyncedAt;

  /// Changes whenever the account or the addon set changed: shelves fetched
  /// under an older epoch are stale.
  int get epoch => _epoch;

  /// True while a foreground Stremio route (detail page, settings, or an
  /// incoming deep link transitioning to one) is active above the browse tab.
  bool get hasForegroundRoute => _foregroundRoutes > 0;

  /// Marks the start of a foreground route so `StremioDevPage` stops/defers
  /// background shelf jobs until [endForegroundRoute] balances this call.
  void beginForegroundRoute() {
    _foregroundRoutes++;
    if (_foregroundRoutes == 1) notifyListeners();
  }

  /// Balances [beginForegroundRoute]. When the counter returns to zero,
  /// listeners are notified so visible browse shelves can resume cleanly.
  void endForegroundRoute() {
    if (_foregroundRoutes == 0) return;
    _foregroundRoutes--;
    if (_foregroundRoutes == 0) notifyListeners();
  }

  /// Runs [body] with a balanced foreground route guard.
  Future<T> runForegroundRoute<T>(Future<T> Function() body) async {
    beginForegroundRoute();
    try {
      return await body();
    } finally {
      endForegroundRoute();
    }
  }

  /// Registers [playerVideoId] as having an open detail page and returns an
  /// idempotent disposer to clear that registration on close.
  VoidCallback registerActiveDetailVideo(String playerVideoId) {
    _activeDetailVideoIds.add(playerVideoId);
    bool removed = false;
    return () {
      if (removed) return;
      removed = true;
      _activeDetailVideoIds.remove(playerVideoId);
    };
  }

  /// True when a detail page for [playerVideoId] is currently open.
  bool isDetailOpenFor(String playerVideoId) =>
      _activeDetailVideoIds.contains(playerVideoId);

  // ── start ────────────────────────────────────────────────────────────────

  /// Starts the session once. Concurrent callers share one start; after a
  /// failure the next call tries again. A gated-off build (or platform) does
  /// nothing at all.
  Future<void> ensureInitialized(
    AppModel appModel,
    StremioClient Function() createClient,
  ) {
    if (!_gate() || _initialized) return Future<void>.value();
    final Future<void>? running = _initFuture;
    if (running != null) return running;
    final Future<void> started = _initialize(
      appModel,
      createClient,
    ).whenComplete(() => _initFuture = null);
    _initFuture = started;
    return started;
  }

  Future<void> _initialize(
    AppModel appModel,
    StremioClient Function() createClient,
  ) async {
    _initError = null;
    notifyListeners();
    final StremioClient client;
    try {
      final StremioPrefsStore prefs =
          _prefs ?? StremioPrefsStore.forDatabase(appModel.database);
      final StremioSourceMemory memory =
          _sourceMemory ?? StremioSourceMemory.forDatabase(appModel.database);
      if (_prefs == null) {
        await prefs.load();
        prefs.addListener(notifyListeners);
        _prefs = prefs;
      }
      if (_sourceMemory == null) {
        await memory.load();
        _sourceMemory = memory;
      }
      client = createClient();
    } on Object {
      _failStart(StremioText.coreUnavailable);
      return;
    }
    _client = client;
    _events = client.events.listen(_onEvent);
    try {
      await client.initialize();
      // The core must know the switched-off addons before the first shelf is
      // requested, or a disabled addon's catalogs would be asked for.
      await _applyDisabled(client);
    } on StremioException catch (e) {
      _failStart(StremioText.errorFor(e.code));
      return;
    } on Object {
      _failStart(StremioText.errorFor(StremioText.unexpected));
      return;
    }
    _signature = stremioCatalogSignature(client.catalogs, client.authenticated);
    if (client.authenticated) _lastSyncedAt = _now();
    _initialized = true;
    notifyListeners();
  }

  void _failStart(String message) {
    final StremioClient? client = _client;
    _client = null;
    unawaited(_events?.cancel());
    _events = null;
    if (client != null) {
      unawaited(client.dispose().catchError((Object _) {}));
    }
    _initialized = false;
    _initError = message;
    notifyListeners();
  }

  // ── events ───────────────────────────────────────────────────────────────

  void _onEvent(StremioEvent event) {
    if (!_initialized) return;
    final String op = event.operation;
    if (kStremioStreamingOperations.contains(op)) return;
    // Background reporting and the quiet auto-sync are not "work" to show.
    final bool quiet = op == 'progress' || (_autoSyncing && op == 'sync');
    if (!quiet && _coreLoading != event.loading) {
      _coreLoading = event.loading;
      notifyListeners();
    }
    if (event.loading) return;
    if (op == 'disabled_addons') {
      _refreshDerived();
    } else if (kStremioCatalogOperations.contains(op)) {
      unawaited(_afterCatalogChange());
    } else if (op == 'favorite' || op == 'progress') {
      notifyListeners();
    }
  }

  Future<void> _afterCatalogChange() async {
    final StremioClient? client = _client;
    if (client == null || !_initialized) return;
    try {
      await _applyDisabled(client);
    } on Object {
      // The shelves still follow whatever the core now says.
    }
    _refreshDerived();
  }

  /// Drops the cached shelves when the account or the catalogs changed, and
  /// tells listeners either way (the library may have changed).
  void _refreshDerived() {
    final StremioClient? client = _client;
    if (client == null) return;
    final String signature = stremioCatalogSignature(
      client.catalogs,
      client.authenticated,
    );
    if (signature != _signature) {
      _signature = signature;
      _invalidateShelves();
    }
    notifyListeners();
  }

  void _invalidateShelves() {
    _epoch++;
    _shelves.clear();
  }

  // ── switched-off addons ──────────────────────────────────────────────────

  /// Makes the core's disabled addons match the preferences (restricted to the
  /// addons that exist). Does nothing when they already match.
  Future<void> applyDisabledAddons() async {
    final StremioClient? client = _client;
    if (client == null) return;
    await _applyDisabled(client);
    _refreshDerived();
  }

  Future<void> _applyDisabled(StremioClient client) async {
    final StremioPrefsStore? prefs = _prefs;
    if (prefs == null || _applyingDisabled) return;
    _applyingDisabled = true;
    try {
      // A second pass picks up a preference that changed while the first one
      // was on its way to the core.
      for (int pass = 0; pass < 2; pass++) {
        final Set<String> known = <String>{
          for (final StremioAddon addon in client.addons) addon.key,
        };
        final Set<String> wanted = prefs.disabledAddons.intersection(known);
        final Set<String> current = <String>{
          for (final StremioAddon addon in client.addons)
            if (addon.disabled) addon.key,
        };
        if (setEquals(wanted, current)) return;
        await client.setDisabledAddons(wanted);
      }
    } finally {
      _applyingDisabled = false;
    }
  }

  // ── shelf cache ──────────────────────────────────────────────────────────

  /// The cached first page of the catalog [catalogKey], or null when it is not
  /// cached or older than [kStremioShelfTtl].
  List<MediaItem>? shelf(String catalogKey) {
    final _CachedShelf? cached = _shelves[catalogKey];
    if (cached == null) return null;
    if (_now().difference(cached.at) > kStremioShelfTtl) return null;
    return cached.items;
  }

  /// Caches a shelf fetched while the hub was at [epoch]. An answer to an older
  /// epoch (the account or the addons changed meanwhile) is dropped; returns
  /// whether it was kept.
  bool putShelf(int epoch, String catalogKey, List<MediaItem> items) {
    if (epoch != _epoch) return false;
    _shelves.remove(catalogKey);
    _shelves[catalogKey] = _CachedShelf(items, _now());
    while (_shelves.length > kStremioShelfCacheLimit) {
      _shelves.remove(_shelves.keys.first);
    }
    return true;
  }

  /// Forgets every cached shelf (they are fetched again when next shown).
  void clearShelves() {
    _invalidateShelves();
    notifyListeners();
  }

  // ── actions ──────────────────────────────────────────────────────────────

  Future<T> _act<T>(Future<T> Function(StremioClient client) body) async {
    final StremioClient? client = _client;
    if (client == null || !_initialized) {
      throw const StremioException('closed');
    }
    _actions++;
    notifyListeners();
    try {
      return await body(client);
    } finally {
      _actions--;
      notifyListeners();
    }
  }

  /// Signs in. [password] goes to the core and nowhere else; nothing here keeps
  /// it, so there is nothing to retry with.
  Future<void> login(String email, String password) async {
    await _act((StremioClient c) => c.login(email, password));
    _lastSyncedAt = _now();
  }

  Future<void> logout() async {
    await _act((StremioClient c) => c.logout());
    _lastSyncedAt = null;
  }

  /// The user's own sync: refreshes the account, then the shelves.
  Future<void> sync() async {
    await _act((StremioClient c) => c.sync());
    _lastSyncedAt = _now();
    _invalidateShelves();
    notifyListeners();
  }

  /// Installs the addon at [manifestUrl]. The URL goes to the core and nowhere
  /// else.
  Future<void> install(String manifestUrl) =>
      _act((StremioClient c) => c.install(manifestUrl));

  Future<void> uninstall(StremioAddon addon) =>
      _act((StremioClient c) => c.uninstall(addon));

  /// Applies a new addon order (`order[newPosition]` = old index); with an
  /// account it is saved to it.
  Future<void> reorderAddons(List<int> order) =>
      _act((StremioClient c) => c.reorderAddons(order));

  /// Switches [addon] on or off locally (a preference), then tells the core.
  Future<void> setAddonEnabled(StremioAddon addon, bool enabled) async {
    final StremioPrefsStore? prefs = _prefs;
    if (prefs == null) throw const StremioException('closed');
    await prefs.setAddonDisabled(addon.key, !enabled);
    await _act((StremioClient c) => _applyDisabled(c));
    _refreshDerived();
  }

  Future<void> favorite(MediaItem item, bool enabled) =>
      _act((StremioClient c) => c.favorite(item, enabled));

  // ── quiet auto-sync ──────────────────────────────────────────────────────

  /// Syncs in the background when [stremioAutoSyncDue] says so: the Stremio tab
  /// opened or the app resumed after [kStremioAutoSyncInterval], or playback
  /// just ended ([forceAfterPlayback]). Failures are swallowed: a background
  /// refresh must never disturb the user or the way back from the player.
  Future<void> syncIfAutoSyncDue({bool forceAfterPlayback = false}) async {
    final StremioClient? client = _client;
    final StremioPrefsStore? prefs = _prefs;
    if (client == null || prefs == null) return;
    if (!stremioAutoSyncDue(
      initialized: _initialized,
      authenticated: client.authenticated,
      autoSync: prefs.autoSync,
      busy: busy || _autoSyncing,
      now: _now(),
      lastSyncedAt: _lastSyncedAt,
      force: forceAfterPlayback,
    )) {
      return;
    }
    _autoSyncing = true;
    try {
      await client.sync();
      _lastSyncedAt = _now();
    } on Object {
      // Quiet by design.
    } finally {
      _autoSyncing = false;
    }
  }

  // ── tests ────────────────────────────────────────────────────────────────

  /// Back to the cold state (a new `ensureInitialized` starts again).
  @visibleForTesting
  void resetForTesting() {
    unawaited(_events?.cancel());
    _events = null;
    final StremioClient? client = _client;
    _client = null;
    if (client != null) {
      unawaited(client.dispose().catchError((Object _) {}));
    }
    _prefs?.removeListener(notifyListeners);
    _prefs = null;
    _sourceMemory = null;
    _initFuture = null;
    _initialized = false;
    _initError = null;
    _actions = 0;
    _autoSyncing = false;
    _applyingDisabled = false;
    _coreLoading = false;
    _lastSyncedAt = null;
    _signature = '';
    _shelves.clear();
    _foregroundRoutes = 0;
    _activeDetailVideoIds.clear();
    _epoch++;
  }

  @visibleForTesting
  void disposeForTesting() {
    resetForTesting();
    super.dispose();
  }
}

/// Neutral reactive feed of Stremio Continue Watching items.
///
/// Lives inside `lib/src/media/video/stremio/` so `StremioSessionHub` and
/// `package:fushi_stremio` never leak outside this directory (enforced by
/// `test/build/ios_store_compliance_guard_test.dart`).
library;

import 'dart:async';
import 'dart:collection';

import 'package:fushi/src/media/video/stremio/stremio_dev_page.dart'
    show openStremioCore;
import 'package:fushi/src/media/video/stremio/stremio_gate.dart';
import 'package:fushi/src/media/video/stremio/stremio_media_detail_page.dart';
import 'package:fushi/src/media/video/stremio/stremio_secure_vault.dart';
import 'package:fushi/src/media/video/stremio/stremio_session_hub.dart';
import 'package:fushi/src/media/video/stremio/stremio_video_client.dart'
    show
        stremioEffectivePositionMs,
        stremioPlayerVideoId,
        stremioProgressFraction;
import 'package:fushi/src/models/app_model.dart';
import 'package:fushi/src/utils/adaptive/adaptive_widgets.dart'
    show adaptivePageRoute;
import 'package:fushi_stremio/fushi_stremio.dart';
import 'package:material_ui/material_ui.dart';

/// Neutral model exposed to Home and Video Library without leaking
/// `package:fushi_stremio` types.
@immutable
final class StremioContinueEntry {
  const StremioContinueEntry({
    required this.id,
    required this.title,
    required this.positionMs,
    required this.durationMs,
    required this.lastWatchedAtMs,
    required this.open,
    this.episodeLabel,
    this.posterUrl,
    this.backgroundUrl,
    this.progress,
  });

  /// Stable identifier (`"<type>:<id>"`).
  final String id;
  final String title;

  /// Compact episode indicator (e.g. `S01E02`, `E05`), or `null` for movies.
  final String? episodeLabel;
  final String? posterUrl;
  final String? backgroundUrl;

  /// Watched fraction in `(0, 1]`, or `null` when unknown or at the 1 ms
  /// `advance_to_video` sentinel.
  final double? progress;
  final int positionMs;
  final int durationMs;
  final int lastWatchedAtMs;

  /// Opens the title detail/resume flow in Stremio.
  final Future<void> Function(BuildContext context, AppModel appModel) open;

  /// Value equality over display fields so listeners avoid redundant rebuilds.
  bool sameContentAs(StremioContinueEntry other) =>
      id == other.id &&
      title == other.title &&
      episodeLabel == other.episodeLabel &&
      posterUrl == other.posterUrl &&
      backgroundUrl == other.backgroundUrl &&
      progress == other.progress &&
      positionMs == other.positionMs &&
      durationMs == other.durationMs &&
      lastWatchedAtMs == other.lastWatchedAtMs;
}

/// Parses a Stremio `videoId` into a compact episode label (`S01E02` / `E05`).
///
/// Handles standard IMDB-style IDs (`tt123456:1:2` -> `S01E02`), anime Kitsu
/// IDs (`kitsu:12345:5` -> `E05`), and returns `null` for movies or unknown
/// shapes.
String? formatStremioEpisodeLabel(String? videoId, {String? itemType}) {
  if (itemType == 'movie') return null;
  final String trimmed = videoId?.trim() ?? '';
  if (trimmed.isEmpty) return null;
  final List<String> parts = trimmed.split(':');
  if (parts.length == 3 && parts[0].toLowerCase() == 'kitsu') {
    final int? ep = int.tryParse(parts[2]);
    if (ep != null && ep > 0) {
      return 'E${ep.toString().padLeft(2, '0')}';
    }
    return null;
  }
  if (parts.length >= 3) {
    final int? season = int.tryParse(parts[parts.length - 2]);
    final int? ep = int.tryParse(parts.last);
    if (season != null &&
        ep != null &&
        season >= 0 &&
        season < 1000 &&
        ep > 0) {
      return 'S${season.toString().padLeft(2, '0')}E${ep.toString().padLeft(2, '0')}';
    }
  }
  return null;
}

/// Projects [library] entries flagged as `continueWatching` into sorted neutral
/// [StremioContinueEntry] instances (most recently updated first).
List<StremioContinueEntry> projectStremioContinueEntries(
  Iterable<LibraryEntry> library, {
  required Future<void> Function(
    BuildContext context,
    AppModel appModel,
    LibraryEntry entry,
  )
  onOpen,
}) {
  final List<LibraryEntry> candidates =
      <LibraryEntry>[
        for (final LibraryEntry entry in library)
          if (entry.continueWatching) entry,
      ]..sort(
        (LibraryEntry a, LibraryEntry b) =>
            b.updatedAtMs.compareTo(a.updatedAtMs),
      );

  return <StremioContinueEntry>[
    for (final LibraryEntry entry in candidates)
      StremioContinueEntry(
        id: '${entry.item.type}:${entry.item.id}',
        title: entry.item.name,
        episodeLabel: formatStremioEpisodeLabel(
          entry.videoId,
          itemType: entry.item.type,
        ),
        posterUrl: entry.item.poster,
        backgroundUrl: entry.item.background,
        progress: stremioProgressFraction(entry),
        positionMs: stremioEffectivePositionMs(entry.positionMs),
        durationMs: entry.durationMs,
        lastWatchedAtMs: entry.updatedAtMs,
        open: (BuildContext context, AppModel appModel) =>
            onOpen(context, appModel, entry),
      ),
  ];
}

Future<bool> _defaultHasSavedStremioSession() async {
  try {
    final String? raw = await FlutterSecureStremioVault().read();
    return raw != null && raw.trim().isNotEmpty;
  } on Object {
    return false;
  }
}

/// Lazy, reactive feed of Stremio Continue Watching entries for Home and
/// Video Library.
///
/// Startup cost is zero when Stremio is gated off, when both visibility
/// toggles are disabled, or when no Stremio session exists in secure storage.
class StremioContinueFeed extends ChangeNotifier {
  StremioContinueFeed._({
    bool Function()? gate,
    Future<bool> Function()? hasSavedSession,
    StremioSessionHub? hub,
    List<StremioContinueEntry> Function()? entriesProvider,
    Future<void> Function(AppModel appModel)? initializer,
  }) : _gate = gate ?? (() => isStremioSourcesAvailable),
       _hasSavedSession = hasSavedSession ?? _defaultHasSavedStremioSession,
       _hub = hub ?? StremioSessionHub.instance,
       _entriesProvider = entriesProvider,
       _initializer = initializer {
    if (_gate()) {
      _hub.addListener(_onHubChanged);
      _listening = true;
      _refreshEntries(notify: false);
    }
  }

  /// App-wide lazy feed instance.
  static final StremioContinueFeed instance = StremioContinueFeed._();

  /// Testable feed instance with injected gate, vault check, hub, or provider.
  @visibleForTesting
  factory StremioContinueFeed.forTesting({
    bool Function()? gate,
    Future<bool> Function()? hasSavedSession,
    StremioSessionHub? hub,
    List<StremioContinueEntry> Function()? entriesProvider,
    Future<void> Function(AppModel appModel)? initializer,
  }) => StremioContinueFeed._(
    gate: gate,
    hasSavedSession: hasSavedSession,
    hub: hub,
    entriesProvider: entriesProvider,
    initializer: initializer,
  );

  final bool Function() _gate;
  final Future<bool> Function() _hasSavedSession;
  final StremioSessionHub _hub;
  final List<StremioContinueEntry> Function()? _entriesProvider;
  final Future<void> Function(AppModel appModel)? _initializer;

  bool _listening = false;
  Future<void>? _inFlight;
  List<StremioContinueEntry> _entries = const <StremioContinueEntry>[];

  UnmodifiableListView<StremioContinueEntry> get entries =>
      UnmodifiableListView<StremioContinueEntry>(_entries);

  /// Initializes the Stremio hub lazily in the background only when gated ON,
  /// at least one visibility toggle is enabled, and a saved account session
  /// exists in the vault. Errors are swallowed so offline startup stays quiet.
  Future<void> ensureLoadedIfEnabled(
    AppModel appModel, {
    Duration initTimeout = const Duration(seconds: 12),
  }) {
    if (!_gate()) return Future<void>.value();
    if (!appModel.prefsRepo.homeShowStremioContinue &&
        !appModel.prefsRepo.libraryShowStremio) {
      return Future<void>.value();
    }
    if (!_listening) {
      _hub.addListener(_onHubChanged);
      _listening = true;
    }
    if (_hub.initialized || _entriesProvider != null) {
      _refreshEntries(notify: true);
      return Future<void>.value();
    }
    final Future<void>? running = _inFlight;
    if (running != null) return running;
    final Future<void> started = _lazyInit(
      appModel,
      initTimeout: initTimeout,
    ).whenComplete(() => _inFlight = null);
    _inFlight = started;
    return started;
  }

  Future<void> _lazyInit(
    AppModel appModel, {
    required Duration initTimeout,
  }) async {
    final bool hasSession = await _hasSavedSession();
    if (!hasSession) return;
    try {
      final Future<void> Function(AppModel)? customInit = _initializer;
      if (customInit != null) {
        await customInit(appModel).timeout(initTimeout);
      } else {
        await _hub
            .ensureInitialized(appModel, openStremioCore)
            .timeout(initTimeout);
      }
    } on Object {
      // Quiet by design: offline startup or transient failures must not disturb UI.
    }
    _refreshEntries(notify: true);
  }

  void _onHubChanged() {
    _refreshEntries(notify: true);
  }

  void _refreshEntries({required bool notify}) {
    final List<StremioContinueEntry> next;
    final List<StremioContinueEntry> Function()? customProvider =
        _entriesProvider;
    if (!_gate()) {
      next = const <StremioContinueEntry>[];
    } else if (customProvider != null) {
      next = List<StremioContinueEntry>.unmodifiable(customProvider());
    } else {
      final StremioClient? client = _hub.client;
      if (!_hub.initialized || client == null || !client.authenticated) {
        next = const <StremioContinueEntry>[];
      } else {
        next = List<StremioContinueEntry>.unmodifiable(
          projectStremioContinueEntries(client.library, onOpen: _openEntry),
        );
      }
    }
    if (_sameList(_entries, next)) return;
    _entries = next;
    if (notify) notifyListeners();
  }

  static bool _sameList(
    List<StremioContinueEntry> a,
    List<StremioContinueEntry> b,
  ) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (!a[i].sameContentAs(b[i])) return false;
    }
    return true;
  }

  Future<void> _openEntry(
    BuildContext context,
    AppModel appModel,
    LibraryEntry entry,
  ) async {
    final StremioClient? client = _hub.client;
    if (client == null || !context.mounted) return;
    final String? videoId = entry.videoId;
    final String playerId = videoId != null && videoId.isNotEmpty
        ? stremioPlayerVideoId(entry.item.type, videoId)
        : stremioPlayerVideoId(entry.item.type, entry.item.id);
    _hub.beginForegroundRoute();
    final VoidCallback clearDetail = _hub.registerActiveDetailVideo(playerId);
    try {
      await Navigator.of(context).push<void>(
        adaptivePageRoute<void>(
          context: context,
          builder: (BuildContext ctx) => StremioMediaDetailPage(
            client: client,
            item: entry.item,
            appModel: appModel,
            initialVideo: videoId == null || videoId.isEmpty
                ? null
                : StremioVideo(id: videoId, title: ''),
            openPickerOnLoad: true,
            sourceMemory: _hub.sourceMemory,
            prefs: _hub.prefs,
            autoPickEnabled: _hub.prefs?.autoPickLastProvider ?? false,
            onPlaybackEnded: () async {
              await _syncAndRefresh();
            },
          ),
        ),
      );
    } finally {
      clearDetail();
      _hub.endForegroundRoute();
      _refreshEntries(notify: true);
      unawaited(_syncAndRefresh());
    }
  }

  Future<void> _syncAndRefresh() async {
    await _hub.syncIfAutoSyncDue(forceAfterPlayback: true);
    _refreshEntries(notify: true);
  }

  @override
  void dispose() {
    if (_listening) {
      _hub.removeListener(_onHubChanged);
      _listening = false;
    }
    super.dispose();
  }
}

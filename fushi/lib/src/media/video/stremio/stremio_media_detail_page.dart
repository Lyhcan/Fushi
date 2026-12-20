/// Detail page of one Stremio title and its pre-playback stream picker.
///
/// A cinematic header (backdrop, poster, badges), the episode list of a series
/// grouped by season, and a **stream picker** sheet that shows every stream the
/// installed addons returned, with which addon produced it and what it is
/// (direct, torrent, external, refused), before anything plays.
///
/// The picker is **progressive**: it lists every stream addon at once (each as a
/// pill that reads `…` while it answers) and adds streams, re-sorted, as each
/// addon replies, so a slow addon never holds the others back. Choosing a
/// stream (or dismissing the sheet) stops the addons that have not answered.
///
/// * A *direct* stream starts the existing immersion player with exactly that
///   stream pinned: the player is handed the picker's list, so the addons are
///   not asked a second time.
/// * A *torrent* goes to the existing download dialog (Fushi does not stream
///   torrents), where the platform allows downloads.
/// * *External* and *refused* streams only explain themselves. No URL, header
///   or token is ever shown or logged here.
///
/// **Keeping the source you watched.** "Watch" / "Resume" and an episode tap open
/// the picker in *auto-pick* mode: when the user has watched this title (or any
/// title) through an addon before, the picker shows a small "Waiting for
/// <addon>" card instead of the list and starts the matching direct stream the
/// moment that addon answers (see `matchRememberedStream`). **Cancel** reveals
/// the list at once with whatever has arrived while the other addons keep
/// loading live, and when the remembered addon never delivers, the full list
/// appears with a note. The separate **Sources** button always opens the plain
/// list. What is remembered is metadata only (addon, binge group, resolution):
/// never a URL.
///
/// Only reachable through the Stremio validation route, which is gated by
/// `isStremioSourcesAvailable`; this file never creates the core itself.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:fushi/src/media/video/stremio/stremio_source_memory.dart';
import 'package:fushi/src/media/video/stremio/stremio_stream_resolver.dart';
import 'package:fushi/src/media/video/stremio/stremio_stream_safety.dart'
    show StremioRejection;
import 'package:fushi/src/media/video/stremio/stremio_strings.dart';
import 'package:fushi/src/media/video/stremio/stremio_video_client.dart';
import 'package:fushi/src/models/app_model.dart';
import 'package:fushi/src/models/store_compliance.dart';
import 'package:fushi/src/pages/implementations/manual_download_task_dialog.dart';
import 'package:fushi/src/pages/implementations/video_fushi_page.dart';
import 'package:fushi/src/utils/adaptive/adaptive_widgets.dart';
import 'package:fushi/src/utils/components/fushi_floating_chrome.dart';
import 'package:fushi/src/utils/components/fushi_icon_button.dart';
import 'package:fushi/src/utils/components/fushi_inline_notice.dart';
import 'package:fushi/src/utils/components/fushi_material_components.dart';
import 'package:fushi/src/utils/components/fushi_staggered_entrance.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_buttons.dart';
import 'package:fushi/src/utils/components/glass/fushi_icon.dart';
import 'package:fushi/src/utils/fushi_icons.dart';
import 'package:fushi_engine/media/video/video_book_repository.dart';
import 'package:fushi_engine/sync/fushi_library_host_service.dart'
    show RemoteVideoInfo;
import 'package:fushi_stremio/fushi_stremio.dart';
import 'package:material_ui/material_ui.dart';

/// `movie` -> `Movie`, `tv` -> `TV`, anything else capitalized.
String stremioTypeLabel(String type) {
  final String t = type.trim();
  if (t.isEmpty) return StremioText.sectionOther;
  if (t.toLowerCase() == 'tv') return StremioText.sectionTv;
  return '${t[0].toUpperCase()}${t.substring(1)}';
}

/// A small rounded label (type, year, quality, provider).
///
/// Layout only: it takes its colors from the theme and works under both design
/// systems.
class StremioPill extends StatelessWidget {
  const StremioPill({
    super.key,
    required this.label,
    this.emphasis = false,
    this.onImage = false,
  });

  final String label;

  /// Accent fill (the provider badge) instead of the neutral one.
  final bool emphasis;

  /// Drawn on top of artwork: translucent light fill and white text.
  final bool onImage;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final Color fill = onImage
        ? Colors.white24
        : (emphasis
              ? colors.secondaryContainer
              : colors.surfaceContainerHighest);
    final Color text = onImage
        ? Colors.white
        : (emphasis ? colors.onSecondaryContainer : colors.onSurfaceVariant);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall?.copyWith(color: text),
        ),
      ),
    );
  }
}

/// What stands where an addon image is missing, still loading or broken.
///
/// A `const` widget, so every card shares one canonical instance per variant
/// (no per-card allocation); it reads its colors from the theme when built.
class StremioImagePlaceholder extends StatelessWidget {
  const StremioImagePlaceholder({
    super.key,
    this.icon = false,
    this.elevated = false,
  });

  /// Draws the broken-image glyph in the middle (posters); a plain tinted
  /// surface otherwise (backdrops).
  final bool icon;

  /// One surface step lighter (the poster sitting on a backdrop).
  final bool elevated;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: elevated
          ? colors.surfaceContainerHigh
          : colors.surfaceContainerHighest,
      child: icon
          ? const Center(child: FushiIcon(FushiIcons.brokenImage))
          : null,
    );
  }
}

/// An addon-supplied image: only a plain, safe http(s) address is fetched, and a
/// missing or broken image shows [placeholder].
///
/// It is decoded small, never at full size: [cacheWidth] is the **cap** in
/// pixels (320 for a poster, 960 for a backdrop), which keeps a low-memory
/// device safe. With [logicalWidth] (the width it is drawn at) the decode width
/// follows the screen instead, `logicalWidth x devicePixelRatio` (the ratio held
/// to 1..2.5), but never above the cap.
class StremioNetworkImage extends StatelessWidget {
  const StremioNetworkImage({
    super.key,
    required this.url,
    required this.cacheWidth,
    required this.placeholder,
    this.logicalWidth,
    this.fit = BoxFit.cover,
  });

  final String? url;
  final int cacheWidth;
  final Widget placeholder;
  final double? logicalWidth;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final String? safe = stremioSafeImageUrl(url);
    if (safe == null) return placeholder;
    final double? logical = logicalWidth;
    final int decodeWidth = logical == null || logical <= 0
        ? cacheWidth
        : math.min(
            cacheWidth,
            (logical *
                    MediaQuery.devicePixelRatioOf(
                      context,
                    ).clamp(1.0, 2.5).toDouble())
                .ceil(),
          );
    return Image.network(
      safe,
      cacheWidth: decodeWidth,
      fit: fit,
      filterQuality: FilterQuality.low,
      gaplessPlayback: true,
      errorBuilder:
          (BuildContext context, Object error, StackTrace? stackTrace) =>
              placeholder,
    );
  }
}

/// A thin watched-progress bar (`0..1`). Layout only.
class StremioProgressBar extends StatelessWidget {
  const StremioProgressBar({
    super.key,
    required this.fraction,
    this.onImage = false,
  });

  final double fraction;

  /// Drawn on artwork: a translucent track.
  final bool onImage;

  @override
  Widget build(BuildContext context) {
    if (!fraction.isFinite || fraction <= 0) return const SizedBox.shrink();
    final ColorScheme colors = Theme.of(context).colorScheme;
    final double f = fraction.clamp(0.0, 1.0).toDouble();
    return SizedBox(
      width: double.infinity,
      height: 3,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: onImage ? Colors.white30 : colors.surfaceContainerHigh,
          ),
          child: Align(
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: f,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(color: colors.primary),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class StremioMediaDetailPage extends StatefulWidget {
  const StremioMediaDetailPage({
    super.key,
    required this.client,
    required this.item,
    required this.appModel,
    this.initialVideo,
    this.openPickerOnLoad = false,
    this.sourceMemory,
    this.autoPickEnabled = false,
    this.onPlaybackEnded,
  });

  final StremioClient client;
  final MediaItem item;
  final AppModel appModel;

  /// What was watched through which addon; null disables remembering.
  final StremioSourceMemory? sourceMemory;

  /// The "auto-select last provider" preference.
  final bool autoPickEnabled;

  /// Called after the player closes (the way back from playback): the Stremio
  /// tab uses it to run a quiet sync. Never throws into the page.
  final Future<void> Function()? onPlaybackEnded;

  /// The episode (or movie) to pick a source for first: where the user left
  /// off. Matched by id against the loaded details.
  final StremioVideo? initialVideo;

  /// Open the stream picker as soon as the details are in.
  final bool openPickerOnLoad;

  @override
  State<StremioMediaDetailPage> createState() => _StremioMediaDetailPageState();
}

class _StremioMediaDetailPageState extends State<StremioMediaDetailPage> {
  static const int _allSeasons = -1;

  late MediaItem _item = widget.item;
  bool _loading = false;

  /// Details arrived (the item may still have no videos).
  bool _loaded = false;
  String? _error;
  String? _notice;
  bool _favoriteBusy = false;
  bool _itemWatchedBusy = false;
  final Set<String> _watchedBusyIds = <String>{};
  Set<String> _watchedVideoIds = const <String>{};
  bool _picking = false;
  bool _autoOpened = false;
  int? _season;
  StreamSubscription<StremioEvent>? _clientEvents;
  bool _playerOpen = false;
  String? _lastEntryVideoId;
  int _lastEntryPositionMs = 0;
  int _lastEntryDurationMs = 0;
  bool _lastEntryFavorite = false;
  String? _lastEntryWatchedRaw;

  @override
  void initState() {
    super.initState();
    _syncEntrySnapshot();
    _clientEvents = widget.client.events.listen(_onClientEvent);
    unawaited(_loadDetails());
  }

  @override
  void didUpdateWidget(covariant StremioMediaDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.client, widget.client)) {
      unawaited(_clientEvents?.cancel());
      _clientEvents = widget.client.events.listen(_onClientEvent);
      _syncEntrySnapshot();
    }
  }

  @override
  void dispose() {
    unawaited(_clientEvents?.cancel());
    _clientEvents = null;
    super.dispose();
  }

  void _syncEntrySnapshot() {
    _ensureDerived();
    final LibraryEntry? entry = _itemEntryCache;
    _lastEntryVideoId = entry?.videoId;
    _lastEntryPositionMs = entry?.positionMs ?? 0;
    _lastEntryDurationMs = entry?.durationMs ?? 0;
    _lastEntryFavorite = entry?.favorite ?? false;
    _lastEntryWatchedRaw = entry?.watchedRaw;
  }

  void _onClientEvent(StremioEvent event) {
    if (!mounted || event.loading || event.error != null) return;
    final String op = event.operation;
    if (op != 'progress' &&
        op != 'mark_watched' &&
        op != 'favorite' &&
        op != 'sync') {
      return;
    }
    if (_playerOpen && op == 'progress') return;
    _ensureDerived();
    final LibraryEntry? entry = _itemEntryCache;
    final String? videoId = entry?.videoId;
    final int positionMs = entry?.positionMs ?? 0;
    final int durationMs = entry?.durationMs ?? 0;
    final bool favorite = entry?.favorite ?? false;
    final String? watchedRaw = entry?.watchedRaw;
    final bool watchedChanged = watchedRaw != _lastEntryWatchedRaw;
    final bool videoChanged = videoId != _lastEntryVideoId;
    final bool anyChanged =
        videoChanged ||
        positionMs != _lastEntryPositionMs ||
        durationMs != _lastEntryDurationMs ||
        favorite != _lastEntryFavorite ||
        watchedChanged;
    _syncEntrySnapshot();
    if (_item.videos.isNotEmpty &&
        (op == 'mark_watched' ||
            op == 'sync' ||
            watchedChanged ||
            videoChanged)) {
      unawaited(_refreshWatchedIds());
    }
    if (anyChanged ||
        op == 'sync' ||
        op == 'mark_watched' ||
        op == 'favorite') {
      setState(() {});
    }
  }

  Future<void> _loadDetails() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final MediaItem detailed = await widget.client.details(widget.item);
      Set<String> watched = const <String>{};
      if (detailed.videos.isNotEmpty) {
        try {
          watched = await widget.client.watchedVideoIds(detailed);
        } on Object {
          watched = const <String>{};
        }
      }
      if (!mounted) return;
      setState(() {
        _item = detailed;
        _watchedVideoIds = watched;
        _loaded = true;
        _syncEntrySnapshot();
      });
    } on StremioException catch (e) {
      if (mounted) setState(() => _error = StremioText.errorFor(e.code));
    } on Object {
      if (mounted) {
        setState(() => _error = StremioText.errorFor(StremioText.unexpected));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
    _maybeAutoOpen();
  }

  void _maybeAutoOpen() {
    if (!mounted || _autoOpened || !widget.openPickerOnLoad) return;
    _autoOpened = true;
    final StremioVideo? video = _initialOrDefaultVideo();
    if (video != null) unawaited(_openPicker(video, allowAutoPick: true));
  }

  // ── what can be played ───────────────────────────────────────────────────

  // Everything derived from the title and the user's library is computed once
  // and reused until one of them changes (the library list is replaced, never
  // mutated, so an identity check is enough): `build` and every episode card
  // used to sort the videos and scan the whole library again and again.
  MediaItem? _derivedItem;
  List<LibraryEntry>? _derivedLibrary;
  bool _derivedLoaded = false;
  List<StremioVideo> _videosCache = const <StremioVideo>[];
  List<int> _seasonsCache = const <int>[];
  Map<String, StremioVideo> _videoByIdCache = const <String, StremioVideo>{};

  /// This title's library entry per video id (the newest one wins).
  Map<String, LibraryEntry> _libraryByVideoId = const <String, LibraryEntry>{};
  LibraryEntry? _itemEntryCache;
  LibraryEntry? _resumeCache;
  bool _favoriteCache = false;
  int? _shownSeasonCache;
  List<StremioVideo>? _shownCache;

  /// A series whose episode list is not (yet) known has nothing to play: the
  /// title's own id is not a video id, so no "Play" may stand in for it.
  bool get _episodeListPending =>
      _item.videos.isEmpty &&
      (_item.type == 'series' || (_item.type == 'anime' && !_loaded));

  void _ensureDerived() {
    final List<LibraryEntry> library = widget.client.library;
    if (identical(_derivedItem, _item) &&
        identical(_derivedLibrary, library) &&
        _derivedLoaded == _loaded) {
      return;
    }
    _derivedItem = _item;
    _derivedLibrary = library;
    _derivedLoaded = _loaded;
    final List<StremioVideo> videos = _episodeListPending
        ? const <StremioVideo>[]
        : StremioVideoClient.orderedVideos(_item);
    _videosCache = videos;
    _seasonsCache =
        <int>{for (final StremioVideo v in videos) v.season ?? 0}.toList()
          ..sort((int a, int b) {
            final bool aSpecial = a <= 0;
            final bool bSpecial = b <= 0;
            if (aSpecial != bSpecial) return aSpecial ? 1 : -1;
            return a.compareTo(b);
          });
    final Map<String, StremioVideo> byId = <String, StremioVideo>{};
    for (final StremioVideo v in videos) {
      byId.putIfAbsent(v.id, () => v);
    }
    _videoByIdCache = byId;
    final Map<String, LibraryEntry> byVideo = <String, LibraryEntry>{};
    LibraryEntry? itemEntry;
    LibraryEntry? resume;
    bool? favorite;
    for (final LibraryEntry entry in library) {
      if (entry.item.id != _item.id) continue;
      itemEntry ??= entry;
      favorite ??= entry.favorite;
      final String? videoId = entry.videoId;
      if (videoId == null) continue;
      resume ??= entry;
      byVideo.putIfAbsent(videoId, () => entry);
    }
    _libraryByVideoId = byVideo;
    _itemEntryCache = itemEntry;
    _resumeCache = resume;
    _favoriteCache = favorite ?? false;
    _shownCache = null;
    _shownSeasonCache = null;
  }

  List<StremioVideo> get _videos {
    _ensureDerived();
    return _videosCache;
  }

  bool get _isMultiVideo => _videos.length > 1;

  List<int> get _seasons {
    _ensureDerived();
    return _seasonsCache;
  }

  LibraryEntry? _entryFor(String videoId) {
    _ensureDerived();
    return _libraryByVideoId[videoId];
  }

  LibraryEntry? get _itemEntry {
    _ensureDerived();
    return _itemEntryCache;
  }

  LibraryEntry? get _resumeEntry {
    _ensureDerived();
    return _resumeCache;
  }

  StremioVideo? _videoById(String id) {
    _ensureDerived();
    return _videoByIdCache[id];
  }

  int get _effectiveSeason {
    final List<int> seasons = _seasons;
    if (seasons.length < 2) return _allSeasons;
    final int? chosen = _season;
    if (chosen != null && (chosen == _allSeasons || seasons.contains(chosen))) {
      return chosen;
    }
    final String? resumeId = _resumeEntry?.videoId;
    final StremioVideo? resume = resumeId == null ? null : _videoById(resumeId);
    if (resume?.season != null) return resume!.season!;
    for (final int season in seasons) {
      if (season > 0) return season;
    }
    return seasons.first;
  }

  List<StremioVideo> get _shownVideos {
    final int season = _effectiveSeason;
    final List<StremioVideo>? cached = _shownCache;
    if (cached != null && _shownSeasonCache == season) return cached;
    final List<StremioVideo> shown = season == _allSeasons
        ? _videos
        : <StremioVideo>[
            for (final StremioVideo v in _videos)
              if (season == 0
                  ? (v.season == 0 || v.season == null)
                  : v.season == season)
                v,
          ];
    _shownSeasonCache = season;
    return _shownCache = shown;
  }

  /// The video the main button works on: where the user left off, else the
  /// first of the shown season, else the first.
  StremioVideo? _initialOrDefaultVideo() {
    final StremioVideo? asked = widget.initialVideo;
    if (asked != null) return _videoById(asked.id) ?? asked;
    final List<StremioVideo> videos = _videos;
    if (videos.isEmpty) return null;
    final String? resumeId = _resumeEntry?.videoId;
    final StremioVideo? resume = resumeId == null ? null : _videoById(resumeId);
    if (resume != null) return resume;
    final List<StremioVideo> shown = _shownVideos;
    return shown.isNotEmpty ? shown.first : videos.first;
  }

  bool get _isFavorite {
    _ensureDerived();
    return _favoriteCache;
  }

  String _episodeTitle(StremioVideo video) {
    final String title = video.title.trim();
    if (title.isNotEmpty) return title;
    final int? episode = video.episode;
    return episode == null
        ? _item.name
        : '${StremioText.episodeNumber} $episode';
  }

  String? _episodeCode(StremioVideo video) {
    final int? season = video.season;
    final int? episode = video.episode;
    if (episode == null) return null;
    final String e = 'E${episode.toString().padLeft(2, '0')}';
    return season == null ? e : 'S${season.toString().padLeft(2, '0')}$e';
  }

  // ── actions ──────────────────────────────────────────────────────────────

  Future<void> _toggleFavorite() async {
    setState(() {
      _favoriteBusy = true;
      _notice = null;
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
      if (mounted) setState(() => _favoriteBusy = false);
    }
  }

  Future<void> _refreshWatchedIds() async {
    if (_item.videos.isEmpty) return;
    try {
      final Set<String> watched = await widget.client.watchedVideoIds(_item);
      if (mounted) setState(() => _watchedVideoIds = watched);
    } on Object {
      // Keep the last known watched snapshot.
    }
  }

  Future<void> _toggleItemWatched() async {
    final bool next = !(_itemEntry?.watched ?? false);
    setState(() {
      _itemWatchedBusy = true;
      _error = null;
      _notice = null;
    });
    try {
      final Set<String> updated = await widget.client.markWatched(
        _item,
        watched: next,
      );
      if (mounted) setState(() => _watchedVideoIds = updated);
    } on StremioException catch (e) {
      if (mounted) setState(() => _error = StremioText.errorFor(e.code));
    } on Object {
      if (mounted) {
        setState(() => _error = StremioText.errorFor(StremioText.unexpected));
      }
    } finally {
      if (mounted) setState(() => _itemWatchedBusy = false);
    }
  }

  Future<void> _toggleEpisodeWatched(StremioVideo video, bool watched) async {
    if (_watchedBusyIds.contains(video.id)) return;
    setState(() {
      _watchedBusyIds.add(video.id);
      _error = null;
      _notice = null;
    });
    try {
      final Set<String> updated = await widget.client.markWatched(
        _item,
        videoId: video.id,
        watched: watched,
      );
      if (mounted) setState(() => _watchedVideoIds = updated);
    } on StremioException catch (e) {
      if (mounted) setState(() => _error = StremioText.errorFor(e.code));
    } on Object {
      if (mounted) {
        setState(() => _error = StremioText.errorFor(StremioText.unexpected));
      }
    } finally {
      if (mounted) setState(() => _watchedBusyIds.remove(video.id));
    }
  }

  /// Opens the stream picker for [video]. With [allowAutoPick] it may start the
  /// remembered source by itself (Watch / Resume / an episode); the "Sources"
  /// button passes false and always shows the list.
  Future<void> _openPicker(
    StremioVideo video, {
    bool allowAutoPick = false,
  }) async {
    if (_picking || !mounted) return;
    setState(() {
      _picking = true;
      _notice = null;
    });
    final bool multi = _isMultiVideo;
    final String subtitle = multi
        ? '${_item.name} · ${_episodeCode(video) ?? _episodeTitle(video)}'
        : _item.name;
    _PickerOutcome? outcome;
    try {
      outcome = await adaptiveModalSheet<_PickerOutcome>(
        context: context,
        builder: (BuildContext sheetContext) => _StreamPickerSheet(
          client: widget.client,
          item: _item,
          video: video,
          subtitle: subtitle,
          downloadsAvailable: StoreRestrictedCapability.downloads.isAvailable,
          sourceMemory: widget.sourceMemory,
          autoPickEnabled: widget.autoPickEnabled,
          allowAutoPick: allowAutoPick,
        ),
      );
    } finally {
      if (mounted) setState(() => _picking = false);
    }
    if (outcome == null || !mounted) return;
    final StremioClassifiedStream chosen = outcome.chosen;
    switch (chosen.kind) {
      case StremioStreamKind.direct:
        await _play(video, outcome);
      case StremioStreamKind.magnet:
        final String? magnet = chosen.magnetUri;
        if (magnet == null) return;
        final String title = multi
            ? '${_item.name} - ${_episodeTitle(video)}'
            : _item.name;
        await showManualDownloadTaskDialog(
          context: context,
          appModel: widget.appModel,
          initialMagnet: magnet,
          initialTitle: title,
        );
      case StremioStreamKind.external:
      case StremioStreamKind.refused:
        break;
    }
  }

  Future<void> _play(StremioVideo video, _PickerOutcome outcome) async {
    final String playerId = stremioPlayerVideoId(_item.type, video.id);
    final StremioVideoClient videoClient = StremioVideoClient(
      stremio: StremioClientPlayback(widget.client),
      item: _item,
      // The list the user chose from: the addons are not asked again, and the
      // exact stream stays selected.
      preloadedStreams: <String, List<StremioStream>>{
        video.id: outcome.streams,
      },
      initialPinnedStreamKeys: <String, String>{playerId: outcome.chosen.key},
      initialWatchedVideoIds: _watchedVideoIds,
      sourceMemory: widget.sourceMemory,
      autoPickEnabled: widget.autoPickEnabled,
    );
    final List<RemoteVideoInfo> members = videoClient.remoteVideos;
    final int index = members.indexWhere(
      (RemoteVideoInfo info) => info.id == playerId,
    );
    if (index < 0) {
      videoClient.close();
      return;
    }
    _playerOpen = true;
    try {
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
    } finally {
      _playerOpen = false;
    }
    _notifyPlaybackEnded();
    await _refreshWatchedIds();
    _syncEntrySnapshot();
    if (mounted) setState(() {});
  }

  /// The way back from the player: lets the Stremio tab sync quietly. A failure
  /// there never reaches this page.
  void _notifyPlaybackEnded() {
    final Future<void> Function()? callback = widget.onPlaybackEnded;
    if (callback == null) return;
    try {
      unawaited(callback().catchError((Object _) {}));
    } on Object {
      // Quiet by design.
    }
  }

  // ── view ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return FushiPageScaffold(
      title: _item.name,
      body: Builder(
        builder: (BuildContext context) => FushiFloatingChromeInset(
          top: MediaQuery.paddingOf(context).top,
          child: _content(context),
        ),
      ),
    );
  }

  Widget _content(BuildContext context) {
    final double top = FushiFloatingChromeInset.of(context) + 8;
    final List<StremioVideo> shown = _shownVideos;
    final List<int> seasons = _seasons;
    return FushiEntranceScope(
      child: CustomScrollView(
        slivers: <Widget>[
          SliverPadding(
            padding: EdgeInsets.fromLTRB(16, top, 16, 0),
            sliver: SliverList.list(
              children: <Widget>[
                FushiStaggeredEntrance(index: 0, child: _header(context)),
                const SizedBox(height: 12),
                FushiStaggeredEntrance(index: 1, child: _actions(context)),
                const SizedBox(height: 12),
                if (seasons.length > 1) _seasonStrip(seasons),
              ],
            ),
          ),
          if (_isMultiVideo || _episodeListPending)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverList.builder(
                itemCount: shown.length,
                itemBuilder: (BuildContext context, int i) =>
                    _episodeCard(context, shown[i]),
              ),
            ),
          if (_episodeListPending)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverToBoxAdapter(child: _pendingEpisodes(context)),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 96)),
        ],
      ),
    );
  }

  Widget _header(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String? releaseInfo = _item.releaseInfo?.trim();
    return FushiCard(
      padding: EdgeInsets.zero,
      child: SizedBox(
        height: 240,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            StremioNetworkImage(
              url: _item.background ?? _item.poster,
              cacheWidth: 960,
              placeholder: const StremioImagePlaceholder(),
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
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  SizedBox(
                    width: 84,
                    height: 126,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: StremioNetworkImage(
                        url: _item.poster,
                        cacheWidth: 320,
                        logicalWidth: 84,
                        placeholder: const StremioImagePlaceholder(
                          icon: true,
                          elevated: true,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          _item.name,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleLarge?.copyWith(
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: <Widget>[
                            StremioPill(
                              label: stremioTypeLabel(_item.type),
                              onImage: true,
                            ),
                            if (releaseInfo != null && releaseInfo.isNotEmpty)
                              StremioPill(label: releaseInfo, onImage: true),
                            if (!_isMultiVideo &&
                                !_episodeListPending &&
                                (_itemEntry?.watched ?? false))
                              const StremioPill(
                                label: StremioText.watched,
                                onImage: true,
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _actions(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String? description = _item.description?.trim();
    final StremioVideo? main = _initialOrDefaultVideo();
    final bool hasResume =
        _resumeEntry != null &&
        main != null &&
        _resumeEntry!.positionMs > kStremioResumeMinPositionMs;
    final bool showItemWatchedButton = !_isMultiVideo && !_episodeListPending;
    final bool itemWatched = _itemEntry?.watched ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (_error != null) ...<Widget>[
          FushiInlineNotice(
            severity: FushiNoticeSeverity.error,
            message: _error!,
            actions: <Widget>[
              FushiTextButton(
                onPressed: _loading ? null : () => unawaited(_loadDetails()),
                child: const Text(StremioText.retry),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        if (_notice != null) ...<Widget>[
          FushiInlineNotice(message: _notice!),
          const SizedBox(height: 12),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            FushiFilledButton.icon(
              onPressed: main == null || _picking
                  ? null
                  : () => unawaited(_openPicker(main, allowAutoPick: true)),
              icon: const FushiIcon(FushiIcons.play),
              label: Text(hasResume ? StremioText.resume : StremioText.watch),
            ),
            // The plain list of sources, never skipped by the auto-pick.
            FushiOutlinedButton(
              onPressed: main == null || _picking
                  ? null
                  : () => unawaited(_openPicker(main)),
              child: const Text(StremioText.sources),
            ),
            FushiOutlinedButton(
              onPressed: _favoriteBusy
                  ? null
                  : () => unawaited(_toggleFavorite()),
              child: Text(
                _isFavorite ? StremioText.unfavorite : StremioText.favorite,
              ),
            ),
            if (showItemWatchedButton)
              FushiOutlinedButton(
                onPressed: _itemWatchedBusy
                    ? null
                    : () => unawaited(_toggleItemWatched()),
                child: Text(
                  itemWatched
                      ? StremioText.markUnwatched
                      : StremioText.markWatched,
                ),
              ),
            if (_loading || _favoriteBusy || _itemWatchedBusy)
              SizedBox.square(
                dimension: 20,
                child: adaptiveIndicator(context: context, strokeWidth: 2),
              ),
          ],
        ),
        if (description != null && description.isNotEmpty) ...<Widget>[
          const SizedBox(height: 12),
          Text(description, style: theme.textTheme.bodyMedium),
        ],
      ],
    );
  }

  Widget _seasonStrip(List<int> seasons) {
    final int selected = _effectiveSeason;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: <Widget>[
            FushiSelectableChip(
              label: StremioText.seasonAll,
              selected: selected == _allSeasons,
              allowLabelOverflow: true,
              onSelected: (bool _) => setState(() => _season = _allSeasons),
            ),
            for (final int season in seasons) ...<Widget>[
              const SizedBox(width: 8),
              FushiSelectableChip(
                label: StremioText.seasonLabel(season),
                selected: selected == season,
                allowLabelOverflow: true,
                onSelected: (bool _) => setState(() => _season = season),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// What stands where the episodes would be, for a series without any yet.
  Widget _pendingEpisodes(BuildContext context) {
    if (_loading) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Row(
          children: <Widget>[
            SizedBox.square(
              dimension: 20,
              child: adaptiveIndicator(context: context, strokeWidth: 2),
            ),
            const SizedBox(width: 12),
            const Text(StremioText.detailsLoading),
          ],
        ),
      );
    }
    // A failed load already shows its notice with Retry above.
    if (_error != null) return const SizedBox.shrink();
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 24),
      child: Text(StremioText.noEpisodes),
    );
  }

  Widget _episodeCard(BuildContext context, StremioVideo video) {
    final ThemeData theme = Theme.of(context);
    final LibraryEntry? entry = _entryFor(video.id);
    final bool watched = _watchedVideoIds.contains(video.id);
    final bool busy = _watchedBusyIds.contains(video.id);
    final double? fraction = stremioProgressFraction(entry);
    final String? code = _episodeCode(video);
    final int? number = video.episode;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: FushiCard(
        onTap: _picking
            ? null
            : () => unawaited(_openPicker(video, allowAutoPick: true)),
        padding: const EdgeInsets.all(12),
        child: Row(
          children: <Widget>[
            SizedBox(
              width: 40,
              child: Text(
                number == null ? '·' : '$number',
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    _episodeTitle(video),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge,
                  ),
                  if (code != null || watched)
                    Text(
                      <String>[
                        if (code != null) code,
                        if (watched) StremioText.watched,
                      ].join(' · '),
                      style: theme.textTheme.bodySmall,
                    ),
                  if (fraction != null) ...<Widget>[
                    const SizedBox(height: 6),
                    StremioProgressBar(fraction: fraction),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 4),
            SizedBox(
              width: 48,
              height: 48,
              child: Center(
                child: FushiIconButton(
                  icon: watched
                      ? FushiIcons.filled(FushiIcons.check)
                      : FushiIcons.radioUnchecked,
                  tooltip: watched
                      ? StremioText.markUnwatched
                      : StremioText.markWatched,
                  selected: watched,
                  enabled: !busy,
                  onTap: busy
                      ? null
                      : () => unawaited(_toggleEpisodeWatched(video, !watched)),
                ),
              ),
            ),
            const FushiIcon(FushiIcons.chevronRight),
          ],
        ),
      ),
    );
  }
}

/// What the picker hands back: the stream picked and the list it came from.
class _PickerOutcome {
  const _PickerOutcome({required this.chosen, required this.streams});

  final StremioClassifiedStream chosen;

  /// The raw streams the picker showed (inline ones first), for the player.
  final List<StremioStream> streams;
}

class _StreamPickerSheet extends StatefulWidget {
  const _StreamPickerSheet({
    required this.client,
    required this.item,
    required this.video,
    required this.subtitle,
    required this.downloadsAvailable,
    this.sourceMemory,
    this.autoPickEnabled = false,
    this.allowAutoPick = false,
  });

  final StremioClient client;
  final MediaItem item;
  final StremioVideo video;
  final String subtitle;
  final bool downloadsAvailable;

  /// What was watched before; also where a manual choice is remembered.
  final StremioSourceMemory? sourceMemory;

  /// The "auto-select last provider" preference.
  final bool autoPickEnabled;

  /// This opening may start the remembered source by itself (Watch, Resume, an
  /// episode); false for the explicit "Sources" list.
  final bool allowAutoPick;

  @override
  State<_StreamPickerSheet> createState() => _StreamPickerSheetState();
}

class _StreamPickerSheetState extends State<_StreamPickerSheet> {
  /// The live request: addons answer one by one and the list grows with them.
  StreamSubscription<StremioStreamResult>? _sub;

  /// Every addon has answered (or the request ended or was stopped).
  bool _done = false;
  String? _error;
  String? _note;
  List<StremioStream> _raw = const <StremioStream>[];
  List<StremioClassifiedStream> _classified = const <StremioClassifiedStream>[];
  List<StremioProviderStatus> _providers = const <StremioProviderStatus>[];

  /// Streams already classified. Every update re-sends the streams received so
  /// far, so without this the regular expressions would run over the same
  /// streams again on each answer.
  final Expando<StremioClassifiedStream> _classifiedCache =
      Expando<StremioClassifiedStream>();

  /// Provider id the list is narrowed to; null = all.
  String? _filter;

  /// Latest request; an answer to an older one is dropped.
  int _seq = 0;

  // Auto-pick: what to keep, and where the attempt stands.
  StremioRememberedSource? _remembered;

  /// The user pressed Cancel, or the remembered source did not come: the list
  /// shows and stays.
  bool _autoCancelled = false;
  String? _autoNotice;

  /// The sheet is already closing with a choice (guards a second pop).
  bool _popped = false;

  /// The request has reported at least once, so [_providers] is the real list
  /// of addons (until then it is empty and says nothing about the remembered
  /// addon).
  bool _heard = false;

  bool get _loading => !_done;

  /// The "waiting for your usual addon" card shows instead of the list.
  bool get _autoConnecting =>
      _remembered != null && !_autoCancelled && !_popped;

  @override
  void initState() {
    super.initState();
    if (widget.allowAutoPick && widget.autoPickEnabled) {
      _remembered = widget.sourceMemory?.lookup(
        widget.item.id,
        season: widget.video.season,
      );
    }
    _begin();
    if (_autoConnecting) {
      // The title's own streams may already match; popping is not allowed
      // while the route is still being built, so look after the first frame.
      WidgetsBinding.instance.addPostFrameCallback((Duration _) {
        if (mounted) _evaluateAuto();
      });
    }
  }

  @override
  void dispose() {
    // The sheet may be dismissed while addons are still answering: stop asking.
    _halt();
    super.dispose();
  }

  StremioClassifiedStream _classify(StremioStream stream) =>
      _classifiedCache[stream] ??= classifyStremioStream(stream);

  /// Shows the title's own streams plus [fetched] (what the addons returned so
  /// far), re-sorted, with [status] as the provider strip.
  void _adopt(List<StremioStream> fetched, List<StremioProviderStatus> status) {
    final List<StremioStream> merged = mergeStremioStreams(
      widget.video.streams,
      fetched,
    );
    _raw = merged;
    _providers = status;
    _classified = sortClassifiedStreams(merged.map(_classify));
    if (_filter != null &&
        !status.any((StremioProviderStatus p) => p.id == _filter)) {
      _filter = null;
    }
  }

  /// Starts (or restarts) the request. Callers outside [initState] run it
  /// inside `setState`.
  void _begin() {
    _halt();
    final int seq = ++_seq;
    _done = false;
    _heard = false;
    _error = null;
    _note = null;
    // The title's own streams are usable at once, before any addon answers.
    _adopt(const <StremioStream>[], const <StremioProviderStatus>[]);
    _sub = widget.client
        .watchStreams(widget.item.type, widget.video.id)
        .listen(
          (StremioStreamResult update) => _onUpdate(seq, update),
          onError: (Object error) => _onError(seq, error),
          onDone: () => _onDone(seq),
        );
  }

  /// Ignores whatever the current request still has to say and tells the core
  /// to stop the addons that have not answered.
  void _halt() {
    _seq++;
    final StreamSubscription<StremioStreamResult>? sub = _sub;
    _sub = null;
    if (sub != null) unawaited(sub.cancel());
  }

  void _onUpdate(int seq, StremioStreamResult update) {
    if (!mounted || seq != _seq) return;
    _heard = true;
    setState(() {
      _adopt(update.streams, update.providers);
      _done = update.done;
    });
    _evaluateAuto();
  }

  void _onError(int seq, Object error) {
    if (!mounted || seq != _seq) return;
    _heard = true;
    setState(() {
      // What already arrived stays usable next to the error.
      _error = StremioText.errorFor(
        error is StremioException ? error.code : StremioText.unexpected,
      );
      _finish();
    });
    _evaluateAuto();
  }

  void _onDone(int seq) {
    if (!mounted || seq != _seq || _done) return;
    // The request ended without a final update: it was cut short.
    _heard = true;
    setState(_finish);
    _evaluateAuto();
  }

  /// No more answers are coming: addons that never replied read as stopped.
  void _finish() {
    _done = true;
    _providers = <StremioProviderStatus>[
      for (final StremioProviderStatus p in _providers)
        if (p.status == 'loading')
          StremioProviderStatus(
            id: p.id,
            name: p.name,
            status: 'error',
            count: 0,
            error: 'cancelled',
            index: p.index,
          )
        else
          p,
    ];
  }

  /// A manual refresh is the user taking over: no more auto-pick.
  void _refresh() => setState(() {
    _autoCancelled = true;
    _autoNotice = null;
    _begin();
  });

  /// Stops asking the remaining addons; what has arrived stays usable.
  void _cancel() {
    _halt();
    setState(_finish);
  }

  // ── auto-pick ────────────────────────────────────────────────────────────

  /// Starts the remembered source when it is here, shows the list when it
  /// cannot be (its addon answered without it, failed, or the request ended).
  /// Called with every change of the request; does nothing outside the
  /// "waiting" card.
  void _evaluateAuto() {
    final StremioRememberedSource? remembered = _remembered;
    if (!_autoConnecting || remembered == null) return;
    final StremioClassifiedStream? matched = matchRememberedStream(
      _classified,
      remembered,
    );
    if (matched != null) {
      _commit(matched);
      return;
    }
    if (_heard && !isRememberedAddonPending(remembered, _providers, _done)) {
      setState(() {
        _autoCancelled = true;
        _autoNotice = StremioText.autoPickFallbackNotice;
      });
    }
  }

  /// "Cancel" on the waiting card: the list shows now, with the streams that
  /// have arrived, and the other addons keep loading into it.
  void _cancelAutoPick() => setState(() => _autoCancelled = true);

  // ── choosing ─────────────────────────────────────────────────────────────

  List<StremioClassifiedStream> get _visible {
    final String? filter = _filter;
    if (filter == null) return _classified;
    return <StremioClassifiedStream>[
      for (final StremioClassifiedStream c in _classified)
        if (c.stream.addonId == filter) c,
    ];
  }

  /// Closes the sheet with [chosen]. Only once, whichever of a tap and an
  /// auto-pick gets here first. A playable choice is remembered (metadata only)
  /// so the next "Watch" can keep it.
  void _commit(StremioClassifiedStream chosen) {
    if (_popped) return;
    _popped = true;
    if (chosen.kind == StremioStreamKind.direct) {
      unawaited(
        widget.sourceMemory?.record(
          widget.item.id,
          chosen,
          season: widget.video.season,
        ),
      );
    }
    // Addons still answering are not waited for: playback starts now with the
    // list gathered so far.
    _halt();
    Navigator.of(context).pop(_PickerOutcome(chosen: chosen, streams: _raw));
  }

  void _select(StremioClassifiedStream chosen) {
    if (_popped) return;
    switch (chosen.kind) {
      case StremioStreamKind.direct:
        _commit(chosen);
      case StremioStreamKind.magnet:
        if (!widget.downloadsAvailable) {
          setState(() => _note = StremioText.pickerDownloadsUnavailable);
          return;
        }
        _commit(chosen);
      case StremioStreamKind.external:
        setState(() => _note = StremioText.pickerExternalNote);
      case StremioStreamKind.refused:
        final StremioRejection? why = chosen.rejection;
        setState(
          () => _note = why == null
              ? StremioText.pickerRefusedNote
              : StremioText.refusal(why.name),
        );
    }
  }

  // ── view ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    if (_autoConnecting) return _connecting(context);
    // Filtered once per build and handed down (the controls only need the
    // count).
    final List<StremioClassifiedStream> visible = _visible;
    return FushiModalSheetFrame(
      title: StremioText.pickerTitle,
      subtitle: widget.subtitle,
      leadingIcon: FushiIcons.video,
      maxHeightFactor: 0.9,
      // The list is the body's own scroller (the frame bounds it); the
      // controls are its first row so everything scrolls together.
      body: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        itemCount: visible.length + 1,
        itemBuilder: (BuildContext context, int index) {
          if (index == 0) return _controls(context, visible.length);
          final StremioClassifiedStream classified = visible[index - 1];
          return _StreamCard(
            classified: classified,
            onTap: () => _select(classified),
          );
        },
      ),
    );
  }

  /// The card shown while the remembered source is awaited: the title, what is
  /// being waited for and how far the addons are, and a Cancel that reveals the
  /// list.
  Widget _connecting(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final StremioRememberedSource remembered = _remembered!;
    final int total = _providers.length;
    final int answered = _providers
        .where((StremioProviderStatus p) => p.status != 'loading')
        .length;
    return FushiModalSheetFrame(
      title: widget.subtitle,
      leadingIcon: FushiIcons.video,
      maxHeightFactor: 0.9,
      body: Padding(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            SizedBox.square(
              dimension: 36,
              child: adaptiveIndicator(context: context),
            ),
            const SizedBox(height: 20),
            Text(
              StremioText.autoPickWaiting(
                safeStremioProviderName(remembered.addonName),
              ),
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              StremioText.autoPickKeeping,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (total > 0) ...<Widget>[
              const SizedBox(height: 12),
              Text(
                StremioText.streamLoading(answered, total),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 24),
            FushiFilledButton.tonal(
              onPressed: _cancelAutoPick,
              child: const Text(StremioText.cancel),
            ),
          ],
        ),
      ),
    );
  }

  Widget _controls(BuildContext context, int visibleCount) {
    final ThemeData theme = Theme.of(context);
    final bool noAnswer =
        _done && _error == null && _providers.isEmpty && _raw.isEmpty;
    final bool noStreams =
        _done && _error == null && _providers.isNotEmpty && _raw.isEmpty;
    final int total = _providers.length;
    final int answered = _providers
        .where((StremioProviderStatus p) => p.status != 'loading')
        .length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (_autoNotice != null) ...<Widget>[
            FushiInlineNotice(message: _autoNotice!),
            const SizedBox(height: 12),
          ],
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: <Widget>[
                FushiSelectableChip(
                  label: StremioText.pickerRefresh,
                  selected: false,
                  leadingIcon: FushiIcons.refresh,
                  allowLabelOverflow: true,
                  onSelected: _loading ? null : (bool _) => _refresh(),
                ),
                const SizedBox(width: 8),
                FushiSelectableChip(
                  label: StremioText.pickerAll(_classified.length),
                  selected: _filter == null,
                  allowLabelOverflow: true,
                  onSelected: (bool _) => setState(() => _filter = null),
                ),
                for (final StremioProviderStatus p in _providers) ...<Widget>[
                  const SizedBox(width: 8),
                  FushiSelectableChip(
                    label: stremioProviderPillLabel(p),
                    selected: _filter == p.id,
                    allowLabelOverflow: true,
                    // Only a provider that returned something can narrow the
                    // list; the others explain themselves in their label.
                    onSelected: p.count > 0
                        ? (bool _) => setState(
                            () => _filter = _filter == p.id ? null : p.id,
                          )
                        : null,
                  ),
                ],
              ],
            ),
          ),
          if (_loading) ...<Widget>[
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                SizedBox.square(
                  dimension: 20,
                  child: adaptiveIndicator(context: context, strokeWidth: 2),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(StremioText.streamLoading(answered, total)),
                ),
                FushiTextButton(
                  onPressed: _cancel,
                  child: const Text(StremioText.cancel),
                ),
              ],
            ),
          ],
          if (_error != null) ...<Widget>[
            const SizedBox(height: 12),
            FushiInlineNotice(
              severity: FushiNoticeSeverity.error,
              message: _error!,
              actions: <Widget>[
                FushiTextButton(
                  onPressed: _loading ? null : _refresh,
                  child: const Text(StremioText.retry),
                ),
              ],
            ),
          ],
          if (_note != null) ...<Widget>[
            const SizedBox(height: 12),
            FushiInlineNotice(
              severity: FushiNoticeSeverity.warning,
              message: _note!,
            ),
          ],
          if (noAnswer) ...<Widget>[
            const SizedBox(height: 12),
            const FushiInlineNotice(message: StremioText.pickerNoProviders),
          ],
          if (noStreams) ...<Widget>[
            const SizedBox(height: 12),
            FushiInlineNotice(
              message:
                  '${StremioText.pickerNoStreams} '
                  '${describeStremioProviders(_providers)}',
            ),
          ],
          if (_classified.isNotEmpty) const SizedBox(height: 12),
          if (_classified.isNotEmpty && visibleCount == 0)
            Text(StremioText.resultsEmpty, style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }
}

/// One stream in the picker: where it came from, what it is, how it looks.
class _StreamCard extends StatelessWidget {
  const _StreamCard({required this.classified, required this.onTap});

  final StremioClassifiedStream classified;
  final VoidCallback onTap;

  String get _note => switch (classified.kind) {
    StremioStreamKind.direct => StremioText.pickerDirectNote,
    StremioStreamKind.magnet => StremioText.pickerMagnetNote,
    StremioStreamKind.external => StremioText.pickerExternalNote,
    StremioStreamKind.refused =>
      classified.rejection == null
          ? StremioText.pickerRefusedNote
          : StremioText.refusal(classified.rejection!.name),
  };

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String? provider = classified.providerLabel;
    final String? description = classified.description;
    final bool usable =
        classified.kind == StremioStreamKind.direct ||
        classified.kind == StremioStreamKind.magnet;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: FushiCard(
        onTap: onTap,
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                if (provider != null)
                  StremioPill(
                    label: safeStremioProviderName(provider),
                    emphasis: true,
                  ),
                for (final String badge in classified.badges)
                  StremioPill(label: badge),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              classified.title,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: usable ? null : theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (description != null) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                description,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 6),
            Text(
              _note,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

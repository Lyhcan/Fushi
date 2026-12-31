/// Plays one Stremio title through the existing player.
///
/// [StremioVideoClient] adapts a Stremio [MediaItem] (a movie, or a series with
/// its episode list) to the [RemoteVideoClient] contract that `VideoFushiPage`
/// already consumes for media servers and Aniyomi sources. The page retains
/// ownership of subtitle cues, lookup, mining and study statistics.
///
/// * **Streams.** Only http(s) streams that pass [assessStremioStream] are
///   offered; headers go through [RemoteVideoStreamHeaders] already reduced to
///   the safe set. Magnet-only titles throw [AnimeSourceTorrentVideoException],
///   which the player turns into the existing "download with torrent" action.
/// * **Subtitles.** Addon subtitles become external subtitle tracks, fetched by
///   the app with [fetchStremioSubtitle] (bounded, redirect-validated).
/// * **Progress.** Position ticks go through [StremioProgressReporter]
///   (throttled; flushed on pause and stop) into `StremioClient.progress`.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fushi/src/media/video/online/anime_source_video_client.dart'
    show AnimeSourceTorrentVideoException;
import 'package:fushi/src/media/video/stremio/stremio_progress_reporter.dart';
import 'package:fushi/src/media/video/stremio/stremio_source_memory.dart';
import 'package:fushi/src/media/video/stremio/stremio_strings.dart';
import 'package:fushi/src/media/video/stremio/stremio_stream_resolver.dart';
import 'package:fushi/src/media/video/stremio/stremio_stream_safety.dart';
import 'package:fushi/src/media/video/stremio/stremio_subtitle_fetch.dart';
import 'package:fushi/src/media/video/stremio/stremio_subtitle_tracks.dart';
import 'package:fushi/src/sync/remote_cover_fetcher.dart';
import 'package:fushi/src/sync/remote_video_client.dart';
import 'package:fushi_engine/media/collections/collection_season_groups.dart'
    show kCollectionExtrasGroupKey;
import 'package:fushi_engine/sync/fushi_library_host_service.dart'
    show
        RemoteCollectionMembership,
        RemoteVideoEmbeddedSubtitleTrack,
        RemoteVideoInfo,
        RemoteVideoStreamUrls;
import 'package:fushi_engine/utils/net/app_http.dart'
    show createAppHttpIoClient;
import 'package:fushi_stremio/fushi_stremio.dart';
import 'package:http/http.dart' as http;

/// `RemoteVideoInfo.id` prefix of a Stremio video. The player uses the id as
/// the `bookUid` for resume position and subtitle memory, so it is stable
/// across sessions: `stremio:<type>:<videoId>`.
const String kStremioVideoIdPrefix = 'stremio:';

/// Metadata kept alongside each validated Stremio external subtitle track so
/// the player can render clean 2-line rows and rank HI/Forced accurately.
final class StremioExternalSubtitleMeta {
  const StremioExternalSubtitleMeta({
    required this.addonLabel,
    this.addonId,
    this.title,
    this.rawLang,
    this.canonicalLang,
    this.hearingImpaired = false,
    this.forced = false,
    this.official = false,
  });

  final String addonLabel;
  final String? addonId;
  final String? title;
  final String? rawLang;
  final String? canonicalLang;
  final bool hearingImpaired;
  final bool forced;
  final bool official;
}

/// Snapshot emitted by [StremioVideoClient.watchProgressiveSubtitles] as each
/// subtitle addon replies. Track indices remain stable across updates.
final class StremioProgressiveSubtitleSnapshot {
  const StremioProgressiveSubtitleSnapshot({
    required this.tracks,
    required this.metaByStreamIndex,
    required this.done,
  });

  final List<RemoteVideoEmbeddedSubtitleTrack> tracks;
  final Map<int, StremioExternalSubtitleMeta> metaByStreamIndex;
  final bool done;
}

/// Official `stremio-core` `advance_to_video` writes `time_offset = 1` (1 ms)
/// as a Continue Watching sentinel pointing at the next episode. Positions at
/// or below this threshold are displayed as unwatched/00:00 with no fake bar.
const int kStremioResumeMinPositionMs = 1000;

/// Normalizes a Stremio `time_offset` so the `advance_to_video` sentinel starts
/// playback and UI progress cleanly at `0`.
int stremioEffectivePositionMs(int positionMs) =>
    positionMs > kStremioResumeMinPositionMs ? positionMs : 0;

/// Returns the watched fraction (`(0, 1]`) for [entry] when it holds real
/// playback progress beyond [kStremioResumeMinPositionMs] and a positive
/// duration; returns `null` for absent entries, unknown duration, or the
/// 1 ms Continue Watching sentinel (`<= kStremioResumeMinPositionMs`).
double? stremioProgressFraction(LibraryEntry? entry) {
  if (entry == null || entry.durationMs <= 0) return null;
  if (entry.positionMs <= kStremioResumeMinPositionMs) return null;
  return (entry.positionMs / entry.durationMs).clamp(0.0, 1.0).toDouble();
}

/// Builds the player-facing id of [videoId] of a title of [type].
String stremioPlayerVideoId(String type, String videoId) =>
    '$kStremioVideoIdPrefix$type:$videoId';

/// The slice of the Stremio core that playback needs.
///
/// `StremioClient` is a `final class`, so it cannot be faked in tests; the video
/// client depends on this interface instead and [StremioClientPlayback] adapts
/// the real thing.
abstract interface class StremioPlayback {
  /// Streams plus which addons answered (see [StremioProviderStatus]).
  Future<StremioStreamResult> resolveStreams(String type, String videoId);
  Future<List<StremioStream>> streams(String type, String videoId);
  Future<List<StremioSubtitle>> subtitles(
    String type,
    String videoId, {
    String? imdbId,
    int? season,
    int? episode,
    String? canonicalId,
    Map<String, Object?> extra = const <String, Object?>{},
  });
  Stream<StremioSubtitleResult> watchSubtitles(
    String type,
    String videoId, {
    String? imdbId,
    int? season,
    int? episode,
    String? canonicalId,
    Map<String, Object?> extra = const <String, Object?>{},
  });
  Future<void> progress(
    MediaItem item,
    String videoId,
    int positionMs,
    int durationMs, {
    bool flush = false,
  });

  /// Manually marks a movie or one series episode watched/unwatched.
  Future<Set<String>> markWatched(
    MediaItem item, {
    String? videoId,
    required bool watched,
  });

  /// The account library (resume points). Read-only snapshot.
  List<LibraryEntry> get library;
}

/// [StremioPlayback] over the real [StremioClient].
final class StremioClientPlayback implements StremioPlayback {
  const StremioClientPlayback(this._client);

  final StremioClient _client;

  @override
  Future<StremioStreamResult> resolveStreams(String type, String videoId) =>
      _client.resolveStreams(type, videoId);

  @override
  Future<List<StremioStream>> streams(String type, String videoId) =>
      _client.streams(type, videoId);

  @override
  Future<List<StremioSubtitle>> subtitles(
    String type,
    String videoId, {
    String? imdbId,
    int? season,
    int? episode,
    String? canonicalId,
    Map<String, Object?> extra = const <String, Object?>{},
  }) => _client.subtitles(
    type,
    videoId,
    imdbId: imdbId,
    season: season,
    episode: episode,
    canonicalId: canonicalId,
    extra: extra,
  );

  @override
  Stream<StremioSubtitleResult> watchSubtitles(
    String type,
    String videoId, {
    String? imdbId,
    int? season,
    int? episode,
    String? canonicalId,
    Map<String, Object?> extra = const <String, Object?>{},
  }) => _client.watchSubtitles(
    type,
    videoId,
    imdbId: imdbId,
    season: season,
    episode: episode,
    canonicalId: canonicalId,
    extra: extra,
  );

  @override
  Future<void> progress(
    MediaItem item,
    String videoId,
    int positionMs,
    int durationMs, {
    bool flush = false,
  }) => _client.progress(item, videoId, positionMs, durationMs, flush: flush);

  @override
  Future<Set<String>> markWatched(
    MediaItem item, {
    String? videoId,
    required bool watched,
  }) => _client.markWatched(item, videoId: videoId, watched: watched);

  @override
  List<LibraryEntry> get library => _client.library;
}

class StremioVideoClient
    implements
        RemoteVideoStreamHeaders,
        RemoteVideoStreamVariants,
        RemoteVideoPlaybackSession,
        RemoteVideoDurationAware,
        RemoteVideoEpisodeNumber,
        RemoteVideoCollectionIsWork,
        RemoteVideoPlayedMark,
        RemoteCoverFetcher,
        RemoteVideoAiSubtitleMetadata,
        RemoteVideoClientConnections {
  StremioVideoClient({
    required StremioPlayback stremio,
    required this.item,
    http.Client? httpClient,
    StremioProgressReporter? reporter,
    this.subtitleTimeout = kStremioSubtitleTimeout,
    this.preloadedStreams = const <String, List<StremioStream>>{},
    Map<String, String> initialPinnedStreamKeys = const <String, String>{},
    Set<String> initialWatchedVideoIds = const <String>{},
    this.sourceMemory,
    this.autoPickEnabled = false,
    this.preferredSubtitleLanguages = const <String>[],
  }) : _stremio = stremio,
       _ownsHttpClient = httpClient == null,
       _http = httpClient ?? createAppHttpIoClient() {
    _videos = orderedVideos(item);
    _pinnedKeyById.addAll(initialPinnedStreamKeys);
    _watchedVideoIds.addAll(initialWatchedVideoIds);
    _reporter =
        reporter ??
        StremioProgressReporter(
          send: _sendProgress,
          onError: (Object error, StackTrace stack) =>
              _lastProgressError = error,
        );
  }

  final StremioPlayback _stremio;
  final http.Client _http;
  final bool _ownsHttpClient;
  late final StremioProgressReporter _reporter;
  late final List<StremioVideo> _videos;
  final Set<String> _watchedVideoIds = <String>{};

  /// Remembers the user's preferred addon / bingeGroup for next-episode switches.
  final StremioSourceMemory? sourceMemory;

  /// Whether next-episode switches apply [sourceMemory] automatically.
  final bool autoPickEnabled;

  /// User's preferred subtitle languages for fair-share quota selection.
  final List<String> preferredSubtitleLanguages;

  /// The title this client plays.
  final MediaItem item;

  /// Budget of one subtitle download (tests shorten it).
  final Duration subtitleTimeout;

  /// Streams the stream picker already resolved, keyed by the Stremio video id
  /// (not the player id). A video listed here is not asked of the addons again:
  /// the picker's list is the one the user chose from.
  final Map<String, List<StremioStream>> preloadedStreams;

  /// How long playback waits for addon subtitles once the streams are known.
  /// Subtitles never delay playback for longer than this.
  static const Duration kSubtitleWait = Duration(seconds: 6);

  /// Last progress-delivery failure, kept for diagnostics (never shown: a
  /// failed checkpoint must not interrupt playback).
  Object? _lastProgressError;
  Object? get lastProgressError => _lastProgressError;

  /// State of the stream picked by the latest [remoteVideoStreamUrls] call.
  _Resolved? _current;

  /// Subtitle tracks per player id, kept so a later track pick finds them even
  /// after the next episode resolved its own streams. Map is `streamIndex -> track`
  /// with monotonic indices per episode so late addon updates never shift IDs.
  final Map<String, Map<int, _SubtitleTrack>> _tracksById =
      <String, Map<int, _SubtitleTrack>>{};

  /// Stable URL -> streamIndex allocation per player id.
  final Map<String, Map<String, int>> _trackIndexByUrlById =
      <String, Map<String, int>>{};

  /// Display/selection metadata per player id and streamIndex.
  final Map<String, Map<int, StremioExternalSubtitleMeta>> _metaById =
      <String, Map<int, StremioExternalSubtitleMeta>>{};

  /// Latest raw addon subtitles received per player id.
  final Map<String, List<StremioSubtitle>> _addonSubtitlesById =
      <String, List<StremioSubtitle>>{};

  /// Chosen stream per player id (headers and URL scope subtitle requests).
  final Map<String, _Candidate> _chosenById = <String, _Candidate>{};

  final Map<String, String> _pinnedKeyById = <String, String>{};
  bool _reuseCandidatesOnce = false;

  // ── listing ──────────────────────────────────────────────────────────────

  @override
  String get remoteLibrarySourceId => 'stremio';

  /// The title's playable videos in play order (episodes of a series; one entry
  /// for a movie), as the player's collection members.
  List<RemoteVideoInfo> get remoteVideos {
    final Map<String?, LibraryEntry> entries = <String?, LibraryEntry>{
      for (final LibraryEntry entry in _stremio.library)
        if (entry.item.id == item.id) entry.videoId: entry,
    };
    final bool isMovie = _videos.length == 1 && item.videos.isEmpty;
    return <RemoteVideoInfo>[
      for (int i = 0; i < _videos.length; i++)
        _infoFor(
          _videos[i],
          i,
          entries[_videos[i].id] ?? (isMovie ? entries[null] : null),
        ),
    ];
  }

  @override
  Future<List<RemoteVideoInfo>> listRemoteVideos() async => remoteVideos;

  /// The player id of [video].
  String playerIdOf(StremioVideo video) =>
      stremioPlayerVideoId(item.type, video.id);

  @override
  String get coverCacheNamespace => 'stremio';

  @override
  Future<Uint8List> fetchRemoteCover(String coverUrl) async {
    final StremioAssessment assessment = assessStremioSubtitleUrl(coverUrl);
    final Uri? uri = assessment.uri;
    if (uri == null) {
      throw ArgumentError.value(coverUrl, 'coverUrl', 'unsafe image URL');
    }
    return fetchStremioBytes(
      client: _http,
      uri: uri,
      headersFor: (_) => const <String, String>{},
      maxBytes: 8 * 1024 * 1024,
      timeout: const Duration(seconds: 15),
      maxRedirects: 3,
    );
  }

  /// Whether [video] is currently considered watched in the player.
  bool _isVideoWatched(StremioVideo video, LibraryEntry? entry) {
    if (_watchedVideoIds.contains(video.id)) return true;
    return _videos.length == 1 &&
        item.videos.isEmpty &&
        (entry?.watched ?? false);
  }

  String? _firstSafeUrl(List<String?> candidates) {
    for (final String? url in candidates) {
      if (url != null && assessStremioSubtitleUrl(url).accepted) return url;
    }
    return null;
  }

  RemoteVideoInfo _infoFor(StremioVideo video, int index, LibraryEntry? entry) {
    final String? coverUrl = _firstSafeUrl(<String?>[
      video.thumbnail,
      item.background,
      item.poster,
    ]);
    final int? season = video.season;
    final String? sectionKey = _videos.length > 1
        ? (season != null && season > 0
              ? 's$season'
              : kCollectionExtrasGroupKey)
        : null;
    final int pos = entry != null
        ? stremioEffectivePositionMs(entry.positionMs)
        : 0;
    final bool watched = _isVideoWatched(video, entry);
    return RemoteVideoInfo(
      id: playerIdOf(video),
      title: _videoTitle(video),
      hasCover: coverUrl != null,
      coverUrl: coverUrl,
      positionMs: pos,
      positionUpdatedAtMs: pos > 0 ? (entry?.updatedAtMs ?? 0) : 0,
      durationMs: entry != null && entry.durationMs > 0
          ? entry.durationMs
          : null,
      completedAt: watched
          ? (entry != null && entry.updatedAtMs > 0 ? entry.updatedAtMs : 1)
          : null,
      sectionKey: sectionKey,
      collection: RemoteCollectionMembership(
        collectionName: item.name,
        collectionType: 'playlist',
        sortIndex: index,
      ),
    );
  }

  String _videoTitle(StremioVideo video) {
    final int? season = video.season;
    final int? episode = video.episode;
    final String title = video.title.trim();
    if (season == null && episode == null) {
      return title.isEmpty ? item.name : title;
    }
    final String code = season == null
        ? 'E$episode'
        : 'S${season.toString().padLeft(2, '0')}'
              'E${(episode ?? 0).toString().padLeft(2, '0')}';
    return title.isEmpty ? '${item.name} $code' : '$code · $title';
  }

  LibraryEntry? _entryFor(StremioVideo video) {
    final bool isMovie = _videos.length == 1 && item.videos.isEmpty;
    LibraryEntry? fallback;
    for (final LibraryEntry entry in _stremio.library) {
      if (entry.item.id != item.id) continue;
      if (entry.videoId == video.id) return entry;
      if (isMovie && entry.videoId == null) fallback ??= entry;
    }
    return fallback;
  }

  StremioVideo? _videoForPlayerId(String id) {
    for (final StremioVideo video in _videos) {
      if (playerIdOf(video) == id) return video;
    }
    return null;
  }

  StremioVideo _requireVideo(String id) {
    final StremioVideo? video = _videoForPlayerId(id);
    if (video == null) {
      throw ArgumentError.value(id, 'id', 'not a video of this title');
    }
    return video;
  }

  /// Videos in play order (season, episode); a title without an episode list is
  /// one synthetic video (the movie itself).
  static List<StremioVideo> orderedVideos(MediaItem item) {
    final Set<String> seen = <String>{};
    final List<StremioVideo> unique = <StremioVideo>[
      for (final StremioVideo video in item.videos)
        if (seen.add(video.id)) video,
    ];
    if (unique.isEmpty) {
      return <StremioVideo>[
        StremioVideo(id: item.defaultVideoId, title: item.name),
      ];
    }
    final List<(int, StremioVideo)> indexed = <(int, StremioVideo)>[
      for (int i = 0; i < unique.length; i++) (i, unique[i]),
    ];
    indexed.sort(((int, StremioVideo) a, (int, StremioVideo) b) {
      int rank(StremioVideo v) => v.season != null && v.season! > 0
          ? 0
          : v.season == 0
          ? 1
          : 2;
      final int r = rank(a.$2).compareTo(rank(b.$2));
      if (r != 0) return r;
      final int season = (a.$2.season ?? 0).compareTo(b.$2.season ?? 0);
      if (season != 0) return season;
      final int episode = (a.$2.episode ?? 0).compareTo(b.$2.episode ?? 0);
      return episode != 0 ? episode : a.$1.compareTo(b.$1);
    });
    return <StremioVideo>[for (final (int, StremioVideo) e in indexed) e.$2];
  }

  @override
  int? remoteVideoEpisodeNumber(String id) {
    final int? number = _videoForPlayerId(id)?.episode;
    return number != null && number > 0 ? number : null;
  }

  // ── streams ──────────────────────────────────────────────────────────────

  @override
  Future<RemoteVideoStreamUrls> remoteVideoStreamUrls(
    String id, {
    int episodeIndex = 0,
  }) async {
    final StremioVideo video = _requireVideo(id);
    final bool reuse = _reuseCandidatesOnce && _current?.id == id;
    _reuseCandidatesOnce = false;

    final _Resolved resolved;
    if (reuse) {
      resolved = _current!;
    } else {
      // Streams first, subtitles after: the core serializes its requests, and
      // a slow subtitle addon queued ahead of the streams held playback back
      // for as long as its own timeout.
      List<StremioStream> fetched = const <StremioStream>[];
      List<StremioProviderStatus> providers = const <StremioProviderStatus>[];
      final List<StremioStream>? preloaded = preloadedStreams[video.id];
      if (preloaded != null) {
        fetched = preloaded;
      } else {
        try {
          final StremioStreamResult result = await _stremio.resolveStreams(
            item.type,
            video.id,
          );
          fetched = result.streams;
          providers = result.providers;
        } on StremioException catch (e) {
          // Streams the title's own metadata already lists still play when the
          // stream addons are unreachable.
          if (video.streams.isEmpty) {
            throw RemoteVideoStreamRefusedException(
              StremioText.errorFor(e.code),
              e,
            );
          }
        }
      }
      final List<StremioStream> streams = mergeStremioStreams(
        video.streams,
        fetched,
      );
      resolved = _resolve(
        id,
        video,
        streams,
        const <StremioSubtitle>[],
        providers,
      );
    }

    // Choose the stream candidate FIRST, then return immediately with only the
    // stream's inline subtitles. Slow subtitle addons are fetched asynchronously
    // via [watchProgressiveSubtitles] so playback never stalls.
    final _Candidate? chosen = _pickCandidate(id, video, resolved);
    if (chosen == null) throw resolved.failure;
    _current = resolved;
    _chosenById[id] = chosen;
    final List<StremioSubtitle> existingAddons = reuse
        ? (_addonSubtitlesById[id] ?? const <StremioSubtitle>[])
        : const <StremioSubtitle>[];
    if (!reuse) {
      _tracksById.remove(id);
      _trackIndexByUrlById.remove(id);
      _metaById.remove(id);
      _addonSubtitlesById.remove(id);
    }
    final StremioProgressiveSubtitleSnapshot initialSnapshot =
        _mergeAndStoreSubtitles(
          id,
          chosen,
          existingAddons,
          preferredLanguages: preferredSubtitleLanguages,
          done: false,
        );
    return RemoteVideoStreamUrls(
      streamUrl: chosen.uri.toString(),
      embeddedSubtitleTracks: initialSnapshot.tracks,
      streamIsOriginalContainer: !_isHls(chosen.uri),
    );
  }

  /// Watches addon subtitles progressively for the currently chosen stream of
  /// [id], sending `imdbId`, `season`, `episode`, and `extra` (`videoHash`,
  /// `videoSize`, `filename`). Cancelling the subscription cancels the native
  /// job immediately.
  Stream<StremioProgressiveSubtitleSnapshot> watchProgressiveSubtitles(
    String id, {
    List<String>? preferredLanguages,
  }) {
    final StremioVideo? video = _videoForPlayerId(id);
    final _Candidate? chosen = _chosenById[id];
    if (video == null || chosen == null) {
      return Stream<StremioProgressiveSubtitleSnapshot>.value(
        const StremioProgressiveSubtitleSnapshot(
          tracks: <RemoteVideoEmbeddedSubtitleTrack>[],
          metaByStreamIndex: <int, StremioExternalSubtitleMeta>{},
          done: true,
        ),
      );
    }
    final List<String> prefs = preferredLanguages ?? preferredSubtitleLanguages;
    final String? imdbId = _resolveImdbId(item, video);
    final Map<String, Object?> extra = <String, Object?>{
      if (chosen.stream.videoHash != null &&
          chosen.stream.videoHash!.trim().isNotEmpty)
        'videoHash': chosen.stream.videoHash!.trim(),
      if (chosen.stream.videoSize != null && chosen.stream.videoSize! > 0)
        'videoSize': chosen.stream.videoSize,
      if (chosen.stream.filename != null &&
          chosen.stream.filename!.trim().isNotEmpty)
        'filename': chosen.stream.filename!.trim(),
    };

    late final StreamController<StremioProgressiveSubtitleSnapshot> controller;
    StreamSubscription<StremioSubtitleResult>? sub;
    controller = StreamController<StremioProgressiveSubtitleSnapshot>(
      onListen: () {
        try {
          sub = _stremio
              .watchSubtitles(
                item.type,
                video.id,
                imdbId: imdbId,
                season: video.season,
                episode: video.episode,
                extra: extra,
              )
              .listen(
                (StremioSubtitleResult event) {
                  if (controller.isClosed) return;
                  final _Candidate? active = _chosenById[id];
                  if (active == null) return;
                  _addonSubtitlesById[id] = event.subtitles;
                  final StremioProgressiveSubtitleSnapshot snapshot =
                      _mergeAndStoreSubtitles(
                        id,
                        active,
                        event.subtitles,
                        preferredLanguages: prefs,
                        done: event.done,
                      );
                  controller.add(snapshot);
                  if (event.done) {
                    unawaited(controller.close());
                  }
                },
                onError: (Object _) {
                  if (controller.isClosed) return;
                  final _Candidate? active = _chosenById[id];
                  if (active != null) {
                    controller.add(
                      _mergeAndStoreSubtitles(
                        id,
                        active,
                        _addonSubtitlesById[id] ?? const <StremioSubtitle>[],
                        preferredLanguages: prefs,
                        done: true,
                      ),
                    );
                  }
                  unawaited(controller.close());
                },
                onDone: () {
                  if (!controller.isClosed) {
                    final _Candidate? active = _chosenById[id];
                    if (active != null) {
                      controller.add(
                        _mergeAndStoreSubtitles(
                          id,
                          active,
                          _addonSubtitlesById[id] ?? const <StremioSubtitle>[],
                          preferredLanguages: prefs,
                          done: true,
                        ),
                      );
                    }
                    unawaited(controller.close());
                  }
                },
              );
        } on Object {
          final _Candidate? active = _chosenById[id];
          if (active != null) {
            controller.add(
              _mergeAndStoreSubtitles(
                id,
                active,
                _addonSubtitlesById[id] ?? const <StremioSubtitle>[],
                preferredLanguages: prefs,
                done: true,
              ),
            );
          }
          unawaited(controller.close());
        }
      },
      onCancel: () async {
        await sub?.cancel();
        sub = null;
      },
    );
    return controller.stream;
  }

  /// Display / selection metadata for a previously emitted external subtitle.
  StremioExternalSubtitleMeta? subtitleMetaFor(
    String playerId,
    int streamIndex,
  ) => _metaById[playerId]?[streamIndex];

  /// Remembered audio language for [playerId]'s series/season, or `null`.
  String? rememberedAudioLanguageFor(String playerId) {
    final StremioSourceMemory? memory = sourceMemory;
    if (memory == null) return null;
    final StremioVideo? video = _videoForPlayerId(playerId);
    return memory.lookupAudioLanguage(item.id, season: video?.season);
  }

  /// Records a valid user-chosen audio language for [playerId]'s series/season.
  /// Unknown / `und` / empty values are ignored safely inside [StremioSourceMemory].
  Future<void> recordAudioLanguageFor(String playerId, String? rawLanguage) {
    final StremioSourceMemory? memory = sourceMemory;
    if (memory == null) return Future<void>.value();
    final StremioVideo? video = _videoForPlayerId(playerId);
    return memory.recordAudioLanguage(
      item.id,
      rawLanguage,
      season: video?.season,
    );
  }

  static String? _resolveImdbId(MediaItem item, StremioVideo video) {
    for (final String? raw in <String?>[video.imdbId, item.imdbId]) {
      final String trimmed = (raw ?? '').trim();
      if (trimmed.isNotEmpty) return trimmed;
    }
    for (final String candidate in <String>[video.id, item.id]) {
      final Match? match = RegExp(r'^(tt\d+)\b').firstMatch(candidate.trim());
      if (match != null) return match.group(1);
    }
    return null;
  }

  _Resolved _resolve(
    String id,
    StremioVideo video,
    List<StremioStream> streams,
    List<StremioSubtitle> addonSubtitles,
    List<StremioProviderStatus> providers,
  ) {
    final List<_Candidate> secure = <_Candidate>[];
    final List<_Candidate> cleartext = <_Candidate>[];
    final List<_Candidate> candidates = <_Candidate>[];
    String? magnet;
    int? magnetFileIndex;
    bool externalSeen = false;
    StremioRejection? firstRejection;
    for (final StremioStream stream in streams) {
      final StremioClassifiedStream classified = classifyStremioStream(stream);
      switch (classified.kind) {
        case StremioStreamKind.direct:
          final Uri uri = classified.uri!;
          final _Candidate candidate = _Candidate(
            stream: stream,
            classified: classified,
            uri: uri,
            headers: classified.headers,
            label: _streamLabel(classified, uri),
            key: classified.key,
          );
          (uri.scheme == 'https' ? secure : cleartext).add(candidate);
        case StremioStreamKind.magnet:
          if (magnet == null) {
            magnet = classified.magnetUri;
            magnetFileIndex = classified.fileIndex;
          }
        case StremioStreamKind.external:
          externalSeen = true;
        case StremioStreamKind.refused:
          firstRejection ??= classified.rejection;
      }
    }
    candidates.addAll(<_Candidate>[...secure, ...cleartext]);
    // What the addons said, as names and counts only.
    final String summary = describeStremioProviders(providers);
    String withSummary(String message) =>
        summary.isEmpty ? message : '$message $summary';
    Exception failure = RemoteVideoStreamRefusedException(
      withSummary(
        externalSeen ? StremioText.streamExternalOnly : StremioText.streamNone,
      ),
    );
    if (candidates.isEmpty) {
      if (magnet != null) {
        failure = AnimeSourceTorrentVideoException(
          magnetUri: magnet,
          title: _videoTitleForTorrent(video),
          fileIndex: magnetFileIndex,
        );
      } else if (firstRejection != null) {
        failure = RemoteVideoStreamRefusedException(
          withSummary(StremioText.refusal(firstRejection.name)),
        );
      }
    }
    return _Resolved(
      id: id,
      candidates: candidates,
      addonSubtitles: addonSubtitles,
      failure: failure,
    );
  }

  String _videoTitleForTorrent(StremioVideo video) {
    final String episode = _videoTitle(video);
    return _videos.length > 1 && episode != item.name
        ? '${item.name} - $episode'
        : item.name;
  }

  /// `provider · name · host`, leaving out whatever the addon did not say.
  static String _streamLabel(StremioClassifiedStream classified, Uri uri) {
    final String name = classified.title.length > 60
        ? '${classified.title.substring(0, 59)}…'
        : classified.title;
    final String? provider = classified.providerLabel;
    return <String>[
      if (provider != null && provider != name) provider,
      if (name.isNotEmpty) name,
      uri.host,
    ].join(' · ');
  }

  static bool _isHls(Uri uri) {
    final String path = uri.path.toLowerCase();
    return path.endsWith('.m3u8') || path.endsWith('.m3u');
  }

  // ── headers + stream menu ────────────────────────────────────────────────

  /// Safe headers of the stream chosen by the latest resolve (empty before the
  /// first). The player applies them to the whole playback.
  @override
  Map<String, String> get httpHeaderFields {
    final _Resolved? current = _current;
    if (current == null) return const <String, String>{};
    return _chosenById[current.id]?.headers ?? const <String, String>{};
  }

  @override
  RemoteVideoAiSubtitleDescriptor? describeAiSubtitleSource(String videoId) {
    final StremioVideo? video = _videoForPlayerId(videoId);
    if (video == null) return null;
    final _Candidate? chosen = _chosenById[videoId];
    return RemoteVideoAiSubtitleDescriptor(
      kind: RemoteVideoAiSourceKind.stremio,
      canonicalId: stremioPlayerVideoId(item.type, video.id),
      streamUrl: chosen?.uri.toString(),
      headers: chosen?.headers ?? httpHeaderFields,
      isLive: false,
      isHls: chosen != null && _isHls(chosen.uri),
      videoHash: chosen?.stream.videoHash,
      filename: chosen?.stream.filename,
      videoSize: chosen?.stream.videoSize,
      fileIdx: chosen?.stream.fileIndex,
      imdbId: _resolveImdbId(item, video),
    );
  }

  @override
  List<RemoteVideoStreamVariant> get streamVariants {
    final _Resolved? current = _current;
    if (current == null) return const <RemoteVideoStreamVariant>[];
    return <RemoteVideoStreamVariant>[
      for (final _Candidate c in current.candidates)
        RemoteVideoStreamVariant(label: c.label),
    ];
  }

  @override
  int get streamVariantIndex {
    final _Resolved? current = _current;
    final _Candidate? chosen = current == null ? null : _chosenById[current.id];
    if (current == null || chosen == null) return -1;
    return current.candidates.indexOf(chosen);
  }

  _Candidate? _pickCandidate(
    String id,
    StremioVideo video,
    _Resolved resolved,
  ) {
    final String? pinned = _pinnedKeyById[id];
    if (pinned != null) return resolved.pick(pinned);
    final StremioSourceMemory? memory = sourceMemory;
    if (autoPickEnabled && memory != null && resolved.candidates.isNotEmpty) {
      final StremioRememberedSource? remembered = memory.lookup(
        item.id,
        season: video.season,
      );
      if (remembered != null) {
        final StremioClassifiedStream? matched = matchRememberedStream(
          <StremioClassifiedStream>[
            for (final _Candidate c in resolved.candidates) c.classified,
          ],
          remembered,
        );
        if (matched != null) {
          for (final _Candidate c in resolved.candidates) {
            if (c.key == matched.key) {
              unawaited(memory.record(item.id, matched, season: video.season));
              return c;
            }
          }
        }
      }
    }
    return resolved.pick(null);
  }

  @override
  set streamVariantIndex(int index) {
    final _Resolved? current = _current;
    if (current == null || index < 0 || index >= current.candidates.length) {
      return;
    }
    final _Candidate chosen = current.candidates[index];
    _pinnedKeyById[current.id] = chosen.key;
    final StremioSourceMemory? memory = sourceMemory;
    final StremioVideo? video = _videoForPlayerId(current.id);
    if (memory != null && video != null) {
      unawaited(
        memory.record(item.id, chosen.classified, season: video.season),
      );
    }
    // The menu the user just picked from is the batch we hold: reuse it for the
    // reload instead of asking every addon again.
    _reuseCandidatesOnce = true;
  }

  // ── subtitles ────────────────────────────────────────────────────────────

  StremioProgressiveSubtitleSnapshot _mergeAndStoreSubtitles(
    String playerId,
    _Candidate chosen,
    List<StremioSubtitle> addonSubtitles, {
    required List<String> preferredLanguages,
    required bool done,
  }) {
    final List<SelectedStremioExternalSubtitle> selected =
        selectStremioExternalSubtitles(
          inlineSubtitles: chosen.stream.subtitles,
          addonSubtitles: addonSubtitles,
          preferredLanguages: preferredLanguages,
          maxTracks: kStremioMaxSubtitleTracks,
        );
    final Map<String, int> indexByUrl = _trackIndexByUrlById.putIfAbsent(
      playerId,
      () => <String, int>{},
    );
    final Map<int, _SubtitleTrack> tracksByIndex = _tracksById.putIfAbsent(
      playerId,
      () => <int, _SubtitleTrack>{},
    );
    final Map<int, StremioExternalSubtitleMeta> metaByIndex = _metaById
        .putIfAbsent(playerId, () => <int, StremioExternalSubtitleMeta>{});

    final List<RemoteVideoEmbeddedSubtitleTrack> output =
        <RemoteVideoEmbeddedSubtitleTrack>[];
    final Map<int, StremioExternalSubtitleMeta> snapshotMeta =
        <int, StremioExternalSubtitleMeta>{};

    for (final SelectedStremioExternalSubtitle sel in selected) {
      final String key = sel.uri.toString();
      final int streamIndex = indexByUrl.putIfAbsent(
        key,
        () => indexByUrl.length,
      );
      final _SubtitleTrack track = _SubtitleTrack.from(
        sel.subtitle,
        sel.uri,
        ordinal: streamIndex,
        canonicalLanguage: sel.canonicalLanguage,
      );
      tracksByIndex[streamIndex] = track;
      final StremioExternalSubtitleMeta meta = StremioExternalSubtitleMeta(
        addonLabel: sel.addonLabel,
        addonId: sel.subtitle.addonId,
        title: sel.subtitle.title,
        rawLang: sel.subtitle.lang,
        canonicalLang: sel.canonicalLanguage,
        hearingImpaired: sel.hearingImpaired,
        forced: sel.forced,
        official: sel.official,
      );
      metaByIndex[streamIndex] = meta;
      snapshotMeta[streamIndex] = meta;
      output.add(
        RemoteVideoEmbeddedSubtitleTrack(
          streamIndex: streamIndex,
          codec: track.extension,
          language: sel.canonicalLanguage ?? track.language,
          title: sel.subtitle.title ?? sel.addonLabel,
          url: key,
          fileName: track.fileName,
          isExternalFile: true,
        ),
      );
    }

    return StremioProgressiveSubtitleSnapshot(
      tracks: List<RemoteVideoEmbeddedSubtitleTrack>.unmodifiable(output),
      metaByStreamIndex: Map<int, StremioExternalSubtitleMeta>.unmodifiable(
        snapshotMeta,
      ),
      done: done,
    );
  }

  @override
  Future<void> getRemoteVideoSubtitle(
    String id,
    File dest, {
    int? embeddedStreamIndex,
    int episodeIndex = 0,
    void Function(double progress)? onProgress,
  }) async {
    final Map<int, _SubtitleTrack> tracks =
        _tracksById[id] ?? const <int, _SubtitleTrack>{};
    final _Candidate? chosen = _chosenById[id];
    if (chosen == null) return;
    final int index = embeddedStreamIndex ?? 0;
    if (embeddedStreamIndex == null && tracks.isEmpty) return;
    final _SubtitleTrack? track = tracks[index];
    if (track == null) {
      // A menu entry from a stream that is no longer current: report it rather
      // than parsing an empty file as a subtitle.
      throw RangeError.index(index, tracks.values.toList(), 'subtitle track');
    }
    await fetchStremioSubtitle(
      client: _http,
      uri: track.uri,
      dest: dest,
      timeout: subtitleTimeout,
      headersFor: (Uri hop) => stremioSubtitleRequestHeaders(
        streamUri: chosen.uri,
        subtitleUri: hop,
        streamHeaders: chosen.headers,
      ),
    );
    onProgress?.call(1.0);
  }

  // ── progress ─────────────────────────────────────────────────────────────

  Future<void> _sendProgress(
    StremioProgressSample sample, {
    required bool flush,
  }) async {
    final StremioVideo? video = _videoForPlayerId(sample.id);
    if (video == null) return;
    if (sample.durationMs > 0 &&
        sample.positionMs * 100 >= sample.durationMs * 90) {
      _watchedVideoIds.add(video.id);
    }
    await _stremio.progress(
      item,
      video.id,
      sample.positionMs,
      sample.durationMs,
      flush: flush,
    );
  }

  @override
  Future<void> setRemoteVideoPlayed(String id, {required bool played}) async {
    final StremioVideo? video = _videoForPlayerId(id);
    if (video == null) return;
    final bool isMovie = _videos.length == 1 && item.videos.isEmpty;
    final Set<String> updated = await _stremio.markWatched(
      item,
      videoId: isMovie ? null : video.id,
      watched: played,
    );
    _watchedVideoIds
      ..clear()
      ..addAll(updated);
    if (isMovie) {
      if (played) {
        _watchedVideoIds.add(video.id);
      } else {
        _watchedVideoIds.remove(video.id);
      }
    }
  }

  @override
  void noteRemoteVideoDuration(String id, int durationMs) =>
      _reporter.noteDuration(id, durationMs);

  @override
  Future<void> putRemoteVideoPosition(
    String id,
    int positionMs,
    int updatedAtMs, {
    int episodeIndex = 0,
  }) async => _reporter.note(id, positionMs);

  /// The resume point the Stremio library holds for [id]; (0, 0) when none.
  @override
  Future<({int positionMs, int updatedAtMs})> remoteVideoPosition(
    String id, {
    int episodeIndex = 0,
  }) async {
    final StremioVideo? video = _videoForPlayerId(id);
    final LibraryEntry? entry = video == null ? null : _entryFor(video);
    final int pos = entry != null
        ? stremioEffectivePositionMs(entry.positionMs)
        : 0;
    return (
      positionMs: pos,
      updatedAtMs: pos > 0 ? (entry?.updatedAtMs ?? 0) : 0,
    );
  }

  @override
  Future<void> startRemoteVideoPlayback(String id, int positionMs) async {
    // A new playback session starts from a clean throttle: the first tick
    // after this is delivered at once.
    _reporter.reset(id);
  }

  @override
  Future<void> setRemoteVideoPlaybackPaused(
    String id,
    int positionMs, {
    required bool paused,
  }) async {
    if (paused) await _reporter.flush(id, positionMs: positionMs);
  }

  @override
  Future<void> stopRemoteVideoPlayback(String id, int positionMs) =>
      _reporter.stop(id, positionMs);

  // ── lifecycle ────────────────────────────────────────────────────────────

  /// Stremio streams are play-only: there is no file to download over HTTP, and
  /// torrents go through the download center instead.
  @override
  Future<void> downloadRemoteVideo(
    String id,
    File dest, {
    void Function(double progress)? onProgress,
    void Function(int received, int? total)? onBytes,
    Future<void>? cancelSignal,
  }) => throw UnsupportedError('Stremio streams are play-only');

  /// Flushes any pending progress, then releases the HTTP client. The player
  /// calls this after its own stop report when it owns the client.
  @override
  void close() => unawaited(_closeAsync());

  Future<void> _closeAsync() async {
    try {
      await _reporter.flushAll();
    } finally {
      if (_ownsHttpClient) _http.close();
    }
  }
}

/// One stream that passed the safety policy.
final class _Candidate {
  const _Candidate({
    required this.stream,
    required this.classified,
    required this.uri,
    required this.headers,
    required this.label,
    required this.key,
  });

  final StremioStream stream;
  final StremioClassifiedStream classified;
  final Uri uri;
  final Map<String, String> headers;
  final String label;

  /// Identity of the stream across re-resolves (addons reorder results).
  final String key;
}

/// The outcome of resolving one video's streams.
final class _Resolved {
  const _Resolved({
    required this.id,
    required this.candidates,
    required this.addonSubtitles,
    required this.failure,
  });

  final String id;
  final List<_Candidate> candidates;
  final List<StremioSubtitle> addonSubtitles;

  /// What to throw when [candidates] is empty.
  final Exception failure;

  /// The pinned candidate when still present, else the first (https first).
  _Candidate? pick(String? pinnedKey) {
    if (candidates.isEmpty) return null;
    if (pinnedKey != null) {
      for (final _Candidate c in candidates) {
        if (c.key == pinnedKey) return c;
      }
    }
    return candidates.first;
  }
}

/// One validated external subtitle.
final class _SubtitleTrack {
  const _SubtitleTrack({
    required this.uri,
    required this.language,
    required this.title,
    required this.extension,
    required this.fileName,
  });

  final Uri uri;
  final String? language;
  final String? title;
  final String extension;
  final String fileName;

  static const Set<String> _extensions = <String>{'vtt', 'srt', 'ass', 'ssa'};

  factory _SubtitleTrack.from(
    StremioSubtitle sub,
    Uri uri, {
    required int ordinal,
    String? canonicalLanguage,
  }) {
    final String path = uri.path.toLowerCase();
    final int dot = path.lastIndexOf('.');
    final String ext = dot >= 0 && _extensions.contains(path.substring(dot + 1))
        ? path.substring(dot + 1)
        : 'srt';
    final String? language =
        canonicalLanguage ?? normalizeStremioSubtitleLanguage(sub.lang);
    final String safeLang = (language ?? 'und').replaceAll(
      RegExp(r'[^A-Za-z0-9\-]'),
      '_',
    );
    return _SubtitleTrack(
      uri: uri,
      language: language,
      title: sub.title ?? (sub.lang.trim().isEmpty ? null : sub.lang.trim()),
      extension: ext,
      fileName: 'stremio_${safeLang}_$ordinal.$ext',
    );
  }
}

/// Stremio subtitle languages are ISO 639-2 codes (`eng`, `jpn`, `por`); the
/// player's language preferences are canonicalized codes. Unknown values
/// return `null` when empty or `und`.
String? normalizeStremioSubtitleLanguage(String raw) {
  final String? canonical = normalizeSubtitleLanguageCode(raw);
  if (canonical != null) return canonical;
  final String lang = raw.trim().toLowerCase();
  if (lang.isEmpty || lang == 'und' || lang == 'unknown') return null;
  return lang;
}

/// Streams listed by the title's metadata first (the metadata addon chose them
/// explicitly), then the ones the stream addons returned; one entry per
/// distinct URL / magnet.
List<StremioStream> mergeStremioStreams(
  List<StremioStream> embedded,
  List<StremioStream> fetched,
) {
  final Set<String> seen = <String>{};
  return <StremioStream>[
    for (final StremioStream stream in <StremioStream>[...embedded, ...fetched])
      if (seen.add(
        stream.url ??
            stream.magnet ??
            stream.externalUrl ??
            stream.youtubeId ??
            stream.name,
      ))
        stream,
  ];
}

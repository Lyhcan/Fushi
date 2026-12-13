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

import 'package:fushi/src/media/video/online/anime_source_video_client.dart'
    show AnimeSourceTorrentVideoException;
import 'package:fushi/src/media/video/stremio/stremio_progress_reporter.dart';
import 'package:fushi/src/media/video/stremio/stremio_strings.dart';
import 'package:fushi/src/media/video/stremio/stremio_stream_resolver.dart';
import 'package:fushi/src/media/video/stremio/stremio_stream_safety.dart';
import 'package:fushi/src/media/video/stremio/stremio_subtitle_fetch.dart';
import 'package:fushi/src/sync/remote_video_client.dart';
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

/// Most subtitle tracks offered for one video (addons can return hundreds).
const int kStremioMaxSubtitleTracks = 48;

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
  Future<List<StremioSubtitle>> subtitles(String type, String videoId);
  Future<void> progress(
    MediaItem item,
    String videoId,
    int positionMs,
    int durationMs, {
    bool flush = false,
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
  Future<List<StremioSubtitle>> subtitles(String type, String videoId) =>
      _client.subtitles(type, videoId);

  @override
  Future<void> progress(
    MediaItem item,
    String videoId,
    int positionMs,
    int durationMs, {
    bool flush = false,
  }) => _client.progress(item, videoId, positionMs, durationMs, flush: flush);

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
        RemoteVideoClientConnections {
  StremioVideoClient({
    required StremioPlayback stremio,
    required this.item,
    http.Client? httpClient,
    StremioProgressReporter? reporter,
    this.subtitleTimeout = kStremioSubtitleTimeout,
    this.preloadedStreams = const <String, List<StremioStream>>{},
    Map<String, String> initialPinnedStreamKeys = const <String, String>{},
  }) : _stremio = stremio,
       _ownsHttpClient = httpClient == null,
       _http = httpClient ?? createAppHttpIoClient() {
    _videos = orderedVideos(item);
    _pinnedKeyById.addAll(initialPinnedStreamKeys);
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
  /// after the next episode resolved its own streams.
  final Map<String, List<_SubtitleTrack>> _tracksById =
      <String, List<_SubtitleTrack>>{};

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
    return <RemoteVideoInfo>[
      for (int i = 0; i < _videos.length; i++)
        _infoFor(_videos[i], i, entries[_videos[i].id]),
    ];
  }

  @override
  Future<List<RemoteVideoInfo>> listRemoteVideos() async => remoteVideos;

  /// The player id of [video].
  String playerIdOf(StremioVideo video) =>
      stremioPlayerVideoId(item.type, video.id);

  RemoteVideoInfo _infoFor(StremioVideo video, int index, LibraryEntry? entry) {
    final String? poster = item.poster;
    final bool posterOk =
        poster != null && assessStremioSubtitleUrl(poster).accepted;
    return RemoteVideoInfo(
      id: playerIdOf(video),
      title: _videoTitle(video),
      hasCover: posterOk,
      coverUrl: posterOk ? poster : null,
      positionMs: entry?.positionMs ?? 0,
      positionUpdatedAtMs: entry?.updatedAtMs ?? 0,
      durationMs: entry != null && entry.durationMs > 0
          ? entry.durationMs
          : null,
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
    for (final LibraryEntry entry in _stremio.library) {
      if (entry.item.id == item.id && entry.videoId == video.id) return entry;
    }
    return null;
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
      final List<StremioSubtitle> addonSubtitles = await _subtitlesOrEmpty(
        video,
      ).timeout(kSubtitleWait, onTimeout: () => const <StremioSubtitle>[]);
      resolved = _resolve(id, video, streams, addonSubtitles, providers);
    }

    final _Candidate? chosen = resolved.pick(_pinnedKeyById[id]);
    if (chosen == null) throw resolved.failure;
    _current = resolved;
    _chosenById[id] = chosen;
    final List<_SubtitleTrack> tracks = _tracksFor(
      chosen,
      resolved.addonSubtitles,
    );
    _tracksById[id] = tracks;
    return RemoteVideoStreamUrls(
      streamUrl: chosen.uri.toString(),
      embeddedSubtitleTracks: <RemoteVideoEmbeddedSubtitleTrack>[
        for (int i = 0; i < tracks.length; i++)
          RemoteVideoEmbeddedSubtitleTrack(
            streamIndex: i,
            codec: tracks[i].extension,
            language: tracks[i].language,
            title: tracks[i].title,
            url: tracks[i].uri.toString(),
            fileName: tracks[i].fileName,
            isExternalFile: true,
          ),
      ],
      streamIsOriginalContainer: !_isHls(chosen.uri),
    );
  }

  Future<List<StremioSubtitle>> _subtitlesOrEmpty(StremioVideo video) async {
    try {
      return await _stremio.subtitles(item.type, video.id);
    } on StremioException {
      // Addon subtitles are optional: a failing subtitle addon must not stop
      // the video from playing.
      return const <StremioSubtitle>[];
    }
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
    String? magnet;
    bool externalSeen = false;
    StremioRejection? firstRejection;
    for (final StremioStream stream in streams) {
      final StremioClassifiedStream classified = classifyStremioStream(stream);
      switch (classified.kind) {
        case StremioStreamKind.direct:
          final Uri uri = classified.uri!;
          final _Candidate candidate = _Candidate(
            stream: stream,
            uri: uri,
            headers: classified.headers,
            label: _streamLabel(classified, uri),
            key: classified.key,
          );
          (uri.scheme == 'https' ? secure : cleartext).add(candidate);
        case StremioStreamKind.magnet:
          magnet ??= classified.magnetUri;
        case StremioStreamKind.external:
          externalSeen = true;
        case StremioStreamKind.refused:
          firstRejection ??= classified.rejection;
      }
    }
    final List<_Candidate> candidates = <_Candidate>[...secure, ...cleartext];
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

  @override
  set streamVariantIndex(int index) {
    final _Resolved? current = _current;
    if (current == null || index < 0 || index >= current.candidates.length) {
      return;
    }
    _pinnedKeyById[current.id] = current.candidates[index].key;
    // The menu the user just picked from is the batch we hold: reuse it for the
    // reload instead of asking every addon again.
    _reuseCandidatesOnce = true;
  }

  // ── subtitles ────────────────────────────────────────────────────────────

  List<_SubtitleTrack> _tracksFor(
    _Candidate chosen,
    List<StremioSubtitle> addonSubtitles,
  ) {
    final Set<String> seen = <String>{};
    final List<_SubtitleTrack> tracks = <_SubtitleTrack>[];
    for (final StremioSubtitle sub in <StremioSubtitle>[
      ...chosen.stream.subtitles,
      ...addonSubtitles,
    ]) {
      if (tracks.length >= kStremioMaxSubtitleTracks) break;
      final StremioAssessment assessment = assessStremioSubtitleUrl(sub.url);
      final Uri? uri = assessment.uri;
      if (uri == null || !seen.add(uri.toString())) continue;
      tracks.add(_SubtitleTrack.from(sub, uri, ordinal: tracks.length));
    }
    return tracks;
  }

  @override
  Future<void> getRemoteVideoSubtitle(
    String id,
    File dest, {
    int? embeddedStreamIndex,
    int episodeIndex = 0,
    void Function(double progress)? onProgress,
  }) async {
    final List<_SubtitleTrack> tracks =
        _tracksById[id] ?? const <_SubtitleTrack>[];
    final _Candidate? chosen = _chosenById[id];
    if (chosen == null) return;
    final int index = embeddedStreamIndex ?? 0;
    if (embeddedStreamIndex == null && tracks.isEmpty) return;
    if (index < 0 || index >= tracks.length) {
      // A menu entry from a stream that is no longer current: report it rather
      // than parsing an empty file as a subtitle.
      throw RangeError.index(index, tracks, 'subtitle track');
    }
    await fetchStremioSubtitle(
      client: _http,
      uri: tracks[index].uri,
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
    await _stremio.progress(
      item,
      video.id,
      sample.positionMs,
      sample.durationMs,
      flush: flush,
    );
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
    return (
      positionMs: entry?.positionMs ?? 0,
      updatedAtMs: entry?.updatedAtMs ?? 0,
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
    required this.uri,
    required this.headers,
    required this.label,
    required this.key,
  });

  final StremioStream stream;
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
  }) {
    final String path = uri.path.toLowerCase();
    final int dot = path.lastIndexOf('.');
    final String ext = dot >= 0 && _extensions.contains(path.substring(dot + 1))
        ? path.substring(dot + 1)
        : 'srt';
    final String? language = normalizeStremioSubtitleLanguage(sub.lang);
    final String safeLang = (language ?? 'und').replaceAll(
      RegExp(r'[^A-Za-z0-9\-]'),
      '_',
    );
    return _SubtitleTrack(
      uri: uri,
      language: language,
      title: sub.lang.trim().isEmpty ? null : sub.lang.trim(),
      extension: ext,
      fileName: 'stremio_${safeLang}_$ordinal.$ext',
    );
  }
}

/// Stremio subtitle languages are ISO 639-2 codes (`eng`, `jpn`, `por`); the
/// player's language preferences are two-letter codes. Unknown values are kept
/// as given (lower-cased) so a preference can still match by name.
String? normalizeStremioSubtitleLanguage(String raw) {
  final String lang = raw.trim().toLowerCase();
  if (lang.isEmpty) return null;
  return _iso639Two[lang] ?? lang;
}

const Map<String, String> _iso639Two = <String, String>{
  'eng': 'en',
  'jpn': 'ja',
  'zho': 'zh',
  'chi': 'zh',
  'zht': 'zh',
  'kor': 'ko',
  'spa': 'es',
  'por': 'pt',
  'pob': 'pt',
  'fra': 'fr',
  'fre': 'fr',
  'deu': 'de',
  'ger': 'de',
  'ita': 'it',
  'rus': 'ru',
  'ara': 'ar',
  'tur': 'tr',
  'vie': 'vi',
  'tha': 'th',
  'ind': 'id',
  'nld': 'nl',
  'dut': 'nl',
  'pol': 'pl',
  'swe': 'sv',
  'nor': 'no',
  'dan': 'da',
  'fin': 'fi',
  'heb': 'he',
  'hin': 'hi',
  'ukr': 'uk',
  'ces': 'cs',
  'cze': 'cs',
  'ell': 'el',
  'gre': 'el',
  'hun': 'hu',
  'ron': 'ro',
  'rum': 'ro',
};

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

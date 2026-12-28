part of '../fushi_stremio.dart';

typedef _Json = Map<String, dynamic>;
Iterable<_Json> _rows(Object? value) =>
    (value as List? ?? const []).whereType<_Json>();

final class StremioException implements Exception {
  const StremioException(this.code);
  final String code;
  @override
  String toString() => 'StremioException($code)';
}

/// A single secure record keeps session credentials and the offline queue
/// together. A null write must delete the record.
abstract interface class StremioVault {
  Future<String?> read();
  Future<void> write(String? value);
}

final class StremioEvent {
  const StremioEvent(this.operation, {required this.loading, this.error});
  final String operation;
  final bool loading;
  final String? error;
}

final class StremioAddon {
  StremioAddon._(_Json data)
    : key =
          data['key']?.toString() ??
          '${data['id'] ?? ''}#${data['index'] ?? 0}',
      id = data['id']?.toString() ?? '',
      name = data['name']?.toString() ?? '',
      version = data['version']?.toString(),
      description = data['description']?.toString(),
      protected = data['protected'] == true,
      usable = data['usable'] != false,
      configurable = data['configurable'] == true,
      configureUrl = data['configureUrl']?.toString(),
      disabled = data['disabled'] == true,
      resources = List<String>.unmodifiable(
        (data['resources'] as List? ?? const []).whereType<String>(),
      ),
      _index = (data['index'] as num?)?.toInt() ?? 0,
      _revision = (data['revision'] as num?)?.toInt() ?? 0;

  /// Creates an addon descriptor from JSON for unit tests without native FFI.
  factory StremioAddon.fromJson(Map<String, dynamic> data) =>
      StremioAddon._(data);

  final String key, id, name;
  final String? version, description, configureUrl;
  final bool protected, usable, configurable, disabled;
  final List<String> resources;
  final int _index, _revision;
  _Json get _ref => {'index': _index, 'revision': _revision};
}

final class StremioCatalog {
  StremioCatalog._(this._addon, _Json data)
    : id = data['id'],
      type = data['type'],
      name = data['name'] ?? data['id'],
      filters = Map.unmodifiable({
        for (final _Json e in _rows(data['extras']))
          if (e['name'] is String)
            e['name'] as String: List<String>.unmodifiable(
              (e['options'] as List? ?? const []).whereType<String>(),
            ),
      }),
      requiredFilters = Set.unmodifiable(
        _rows(
          data['extras'],
        ).where((e) => e['required'] == true).map((e) => e['name'] as String),
      );

  /// Creates a catalog descriptor from JSON for unit tests without native FFI.
  factory StremioCatalog.fromJson(
    StremioAddon addon,
    Map<String, dynamic> data,
  ) => StremioCatalog._(addon, data);

  final StremioAddon _addon;
  final String name, id, type;
  String get provider => _addon.name;
  String get addonId => _addon.id;
  String get addonKey => _addon.key;
  String get catalogKey => '${_addon.key}|$type|$id';
  bool get usable => _addon.usable;
  bool get disabled => _addon.disabled;
  final Map<String, List<String>> filters;
  final Set<String> requiredFilters;

  String? get genreExtraName {
    if (filters.containsKey('genre')) return 'genre';
    for (final key in filters.keys) {
      if (key.toLowerCase() == 'genre') return key;
    }
    return null;
  }

  List<String> get genres {
    final key = genreExtraName;
    return key == null ? const [] : filters[key] ?? const [];
  }

  bool get searchable => filters.keys.any((k) => k.toLowerCase() == 'search');
  bool get paginated => filters.keys.any((k) => k.toLowerCase() == 'skip');
  bool get searchRequired =>
      requiredFilters.any((k) => k.toLowerCase() == 'search');

  Map<String, String>? get defaultRequiredFilters {
    final out = <String, String>{};
    for (final req in requiredFilters) {
      if (req.toLowerCase() == 'search') return null;
      final opts = filters[req];
      if (opts == null || opts.isEmpty) return null;
      out[req] = opts.first;
    }
    return Map.unmodifiable(out);
  }

  bool get browsable =>
      usable &&
      !disabled &&
      type.toLowerCase() != 'addon_catalog' &&
      !searchRequired &&
      defaultRequiredFilters != null;
}

final class StremioVideo {
  const StremioVideo({
    required this.id,
    required this.title,
    this.season,
    this.episode,
    this.thumbnail,
    this.released,
    this.overview,
    this.runtime,
    this.imdbId,
    this.streams = const [],
  });
  final String id, title;
  final int? season, episode;
  final String? thumbnail, released, overview, runtime, imdbId;
  final List<StremioStream> streams;
  _Json get _summaryJson => {
    'id': id,
    if (season != null) 'season': season,
    if (episode != null) 'episode': episode,
    if (released != null) 'released': released,
  };
  factory StremioVideo._(_Json v) => StremioVideo(
    id: v['id']?.toString() ?? '',
    title: v['title']?.toString() ?? '',
    season: v['season'] is int ? v['season'] as int : null,
    episode: v['episode'] is int ? v['episode'] as int : null,
    thumbnail: v['thumbnail']?.toString(),
    released: v['released']?.toString(),
    overview: v['overview']?.toString(),
    runtime: v['runtime']?.toString(),
    imdbId: (v['imdb_id'] ?? v['imdbId'])?.toString(),
    streams: List.unmodifiable(_rows(v['streams']).map(StremioStream.fromJson)),
  );
}

final class MediaItem {
  const MediaItem({
    required this.id,
    required this.type,
    required this.name,
    this.poster,
    this.background,
    this.description,
    this.releaseInfo,
    this.originAddonId,
    this.imdbId,
    this.videos = const [],
    String? defaultVideoId,
  }) : _default = defaultVideoId;
  final String id, type, name;
  final String? poster,
      background,
      description,
      releaseInfo,
      originAddonId,
      imdbId,
      _default;
  final List<StremioVideo> videos;
  String get defaultVideoId =>
      _default ?? (videos.isEmpty ? id : videos.first.id);
  factory MediaItem.fromJson(Map<String, dynamic> m) => MediaItem(
    id: m['id']?.toString() ?? '',
    type: m['type']?.toString() ?? 'other',
    name: m['name']?.toString() ?? m['id']?.toString() ?? '',
    poster: m['poster']?.toString(),
    background: m['background']?.toString(),
    description: m['description']?.toString(),
    releaseInfo: m['releaseInfo']?.toString(),
    originAddonId: m['originAddonId']?.toString(),
    imdbId: (m['imdb_id'] ?? m['imdbId'])?.toString(),
    defaultVideoId: (m['behaviorHints'] as Map?)?['defaultVideoId']?.toString(),
    videos: List.unmodifiable(_rows(m['videos']).map(StremioVideo._)),
  );
  _Json get _preview => {
    'id': id,
    'type': type,
    'name': name,
    'poster': poster,
    if (releaseInfo != null) 'releaseInfo': releaseInfo,
    if (imdbId != null) 'imdb_id': imdbId,
    'behaviorHints': {'defaultVideoId': _default},
  };
}

final class StremioSubtitle {
  const StremioSubtitle({
    required this.id,
    required this.lang,
    required this.url,
    this.addonId,
    this.addonName,
    this.title,
    this.hearingImpaired = false,
    this.forced = false,
  });
  final String id, lang, url;
  final String? addonId, addonName, title;
  final bool hearingImpaired, forced;

  factory StremioSubtitle.fromJson(Map<String, dynamic> s) {
    final rawTitle = (s['title'] ?? s['name'] ?? s['label'])?.toString().trim();
    return StremioSubtitle(
      id: s['id']?.toString() ?? '',
      lang: s['lang']?.toString() ?? '',
      url: s['url']?.toString() ?? '',
      addonId: s['addonId']?.toString(),
      addonName: s['addonName']?.toString(),
      title: rawTitle == null || rawTitle.isEmpty ? null : rawTitle,
      hearingImpaired:
          s['hearingImpaired'] == true ||
          s['hearing_impaired'] == true ||
          s['sdh'] == true ||
          s['hi'] == true,
      forced: s['forced'] == true,
    );
  }

  factory StremioSubtitle._(_Json s) => StremioSubtitle.fromJson(s);
}

final class StremioSubtitleResult {
  const StremioSubtitleResult({
    required this.subtitles,
    required this.providers,
    this.done = true,
  });

  final List<StremioSubtitle> subtitles;
  final List<StremioProviderStatus> providers;
  final bool done;
}

final class StremioStream {
  const StremioStream({
    required this.name,
    this.addonId,
    this.addonName,
    this.url,
    this.magnet,
    this.externalUrl,
    this.youtubeId,
    this.fileIndex,
    this.headers = const {},
    this.subtitles = const [],
    this.description,
    this.filename,
    this.bingeGroup,
    this.videoSize,
    this.videoHash,
    this.requiresProxy = false,
  });
  final String name;
  final String? addonId,
      addonName,
      url,
      magnet,
      externalUrl,
      youtubeId,
      description,
      filename,
      bingeGroup,
      videoHash;
  final bool requiresProxy;
  final int? fileIndex, videoSize;
  final Map<String, String> headers;
  final List<StremioSubtitle> subtitles;
  bool get supported {
    if (magnet != null) return true;
    final uri = Uri.tryParse(url ?? '');
    return uri != null &&
        const {'https', 'http'}.contains(uri.scheme) &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty;
  }

  factory StremioStream.fromJson(Map<String, dynamic> s) {
    final String? hash = s['infoHash']?.toString();
    final hints = s['behaviorHints'] as _Json?;
    final proxy = hints?['proxyHeaders'] as _Json?;
    final rawHeaders = proxy?['request'] as Map?;
    final safeHeaders = <String, String>{
      if (rawHeaders != null)
        for (final entry in rawHeaders.entries)
          if (entry.key is String && entry.value is String)
            entry.key as String: entry.value as String,
    };
    final rawFileIdx = (s['fileIdx'] as num?)?.toInt();
    final fileIndex = rawFileIdx != null && rawFileIdx >= 0 ? rawFileIdx : null;
    final rawVideoSize = (hints?['videoSize'] as num?)?.toInt();
    final videoSize = rawVideoSize != null && rawVideoSize > 0
        ? rawVideoSize
        : null;
    final rawVideoHash = hints?['videoHash']?.toString().trim();
    final videoHash = rawVideoHash == null || rawVideoHash.isEmpty
        ? null
        : rawVideoHash;
    final trackers = LinkedHashSet<String>();
    for (final rawList in [s['announce'], s['sources']]) {
      for (final raw in (rawList as List? ?? const []).whereType<String>()) {
        final cleaned = raw.trim().replaceFirst(RegExp('^tracker:'), '');
        final scheme = Uri.tryParse(cleaned)?.scheme.toLowerCase();
        if (const {'https', 'http', 'udp'}.contains(scheme)) {
          trackers.add(cleaned);
        }
      }
    }
    final magnet = hash != null && RegExp(r'^[a-fA-F0-9]{40}$').hasMatch(hash)
        ? 'magnet:?xt=urn:btih:$hash'
              '${trackers.map((t) => '&tr=${Uri.encodeComponent(t)}').join()}'
              '${fileIndex != null ? '&so=$fileIndex' : ''}'
        : null;
    return StremioStream(
      name:
          (s['name'] ?? s['description'] ?? s['title'])?.toString() ?? 'Stream',
      addonId: s['addonId']?.toString(),
      addonName: s['addonName']?.toString(),
      url: s['url']?.toString(),
      magnet: magnet,
      externalUrl: s['externalUrl']?.toString(),
      youtubeId: s['ytId']?.toString(),
      fileIndex: fileIndex,
      description: (s['description'] ?? s['title'])?.toString(),
      filename: hints?['filename']?.toString(),
      bingeGroup: hints?['bingeGroup']?.toString(),
      videoSize: videoSize,
      videoHash: videoHash,
      headers: Map<String, String>.unmodifiable(safeHeaders),
      requiresProxy: (proxy?['response'] as Map?)?.isNotEmpty ?? false,
      subtitles: List.unmodifiable(
        _rows(
          s['subtitles'],
        ).map(StremioSubtitle._).where((sub) => sub.url.isNotEmpty),
      ),
    );
  }
}

final class StremioProviderStatus {
  const StremioProviderStatus({
    required this.id,
    required this.name,
    required this.status,
    required this.count,
    this.error,
    this.index,
  });

  factory StremioProviderStatus._(_Json data) => StremioProviderStatus(
    id: data['id']?.toString() ?? '',
    name: data['name']?.toString() ?? '',
    status: data['status']?.toString() ?? 'error',
    count: (data['count'] as num?)?.toInt() ?? 0,
    error: data['error']?.toString(),
    index: (data['index'] as num?)?.toInt(),
  );

  final String id, name, status;
  final int count;
  final String? error;
  final int? index;
}

final class StremioStreamResult {
  const StremioStreamResult({
    required this.streams,
    required this.providers,
    this.done = true,
  });

  final List<StremioStream> streams;
  final List<StremioProviderStatus> providers;
  final bool done;
}

final class StremioShelfEvent {
  const StremioShelfEvent({
    required this.slot,
    required this.items,
    this.error,
  });

  final int slot;
  final List<MediaItem> items;
  final String? error;
}

final class StremioSearchUpdate {
  const StremioSearchUpdate({
    required this.items,
    required this.completed,
    required this.total,
    required this.done,
  });

  final List<MediaItem> items;
  final int completed;
  final int total;
  final bool done;
}

final class LibraryEntry {
  LibraryEntry._(_Json v)
    : item = MediaItem.fromJson(v),
      videoId = v['video']?.toString(),
      positionMs = (v['position'] as num?)?.toInt() ?? 0,
      durationMs = (v['duration'] as num?)?.toInt() ?? 0,
      updatedAtMs = (v['updated'] as num?)?.toInt() ?? 0,
      favorite = v['favorite'] == true,
      continueWatching = v['continue'] == true,
      watched = v['watched'] == true,
      watchedRaw = v['watchedRaw']?.toString();

  /// Creates a library entry from JSON for unit tests without native FFI.
  factory LibraryEntry.fromJson(Map<String, dynamic> v) => LibraryEntry._(v);

  final MediaItem item;
  final String? videoId, watchedRaw;
  final int positionMs, durationMs, updatedAtMs;
  final bool favorite, continueWatching, watched;
}

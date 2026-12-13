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
    : id = data['id'],
      name = data['name'],
      protected = data['protected'],
      _index = data['index'],
      _revision = data['revision'];
  final String id, name;
  final bool protected;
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
          e['name'] as String: List<String>.unmodifiable(e['options'] as List),
      }),
      requiredFilters = Set.unmodifiable(
        _rows(
          data['extras'],
        ).where((e) => e['required'] == true).map((e) => e['name'] as String),
      );
  final StremioAddon _addon;
  final String name, id, type;
  String get provider => _addon.name;
  final Map<String, List<String>> filters;
  final Set<String> requiredFilters;
  List<String> get genres => filters['genre'] ?? const [];
  bool get searchable => filters.containsKey('search');
  bool get paginated => filters.containsKey('skip');
  bool get searchRequired => requiredFilters.contains('search');
}

final class StremioVideo {
  const StremioVideo({
    required this.id,
    required this.title,
    this.season,
    this.episode,
    this.streams = const [],
  });
  final String id, title;
  final int? season, episode;
  final List<StremioStream> streams;
  factory StremioVideo._(_Json v) => StremioVideo(
    id: v['id'],
    title: v['title'] ?? '',
    season: v['season'],
    episode: v['episode'],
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
    this.videos = const [],
    String? defaultVideoId,
  }) : _default = defaultVideoId;
  final String id, type, name;
  final String? poster, background, description, _default;
  final List<StremioVideo> videos;
  String get defaultVideoId =>
      _default ?? (videos.isEmpty ? id : videos.first.id);
  factory MediaItem.fromJson(Map<String, dynamic> m) => MediaItem(
    id: m['id'],
    type: m['type'],
    name: m['name'],
    poster: m['poster'],
    background: m['background'],
    description: m['description'],
    defaultVideoId: m['behaviorHints']?['defaultVideoId'],
    videos: List.unmodifiable(_rows(m['videos']).map(StremioVideo._)),
  );
  _Json get _preview => {
    'id': id,
    'type': type,
    'name': name,
    'poster': poster,
    'behaviorHints': {'defaultVideoId': _default},
  };
}

final class StremioSubtitle {
  const StremioSubtitle({
    required this.id,
    required this.lang,
    required this.url,
  });
  final String id, lang, url;
  factory StremioSubtitle._(_Json s) =>
      StremioSubtitle(id: s['id'], lang: s['lang'], url: s['url']);
}

final class StremioStream {
  const StremioStream({
    required this.name,
    this.url,
    this.magnet,
    this.fileIndex,
    this.headers = const {},
    this.subtitles = const [],
    this.description,
    this.filename,
    this.requiresProxy = false,
  });
  final String name;
  final String? url, magnet, description, filename;
  final bool requiresProxy;
  final int? fileIndex;
  final Map<String, String> headers;
  final List<StremioSubtitle> subtitles;
  bool get supported {
    if (requiresProxy) return false;
    if (magnet != null) return true;
    final uri = Uri.tryParse(url ?? '');
    return uri != null &&
        const {'https', 'http'}.contains(uri.scheme) &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty;
  }

  factory StremioStream.fromJson(Map<String, dynamic> s) {
    final String? hash = s['infoHash'];
    final hints = s['behaviorHints'] as _Json?;
    final proxy = hints?['proxyHeaders'] as _Json?;
    final trackers = (s['announce'] as List? ?? const [])
        .whereType<String>()
        .map((e) => e.replaceFirst(RegExp('^tracker:'), ''))
        .where(
          (t) =>
              const {'https', 'http', 'udp'}.contains(Uri.tryParse(t)?.scheme),
        );
    final magnet = hash != null && RegExp(r'^[a-fA-F0-9]{40}$').hasMatch(hash)
        ? 'magnet:?xt=urn:btih:$hash${trackers.map((t) => '&tr=${Uri.encodeComponent(t)}').join()}'
        : null;
    return StremioStream(
      name: s['name'] ?? s['description'] ?? s['title'] ?? 'Stream',
      url: s['url'],
      magnet: magnet,
      fileIndex: s['fileIdx'],
      description: s['description'],
      filename: hints?['filename'],
      headers: Map<String, String>.unmodifiable(
        proxy?['request'] as Map? ?? const {},
      ),
      requiresProxy: (proxy?['response'] as Map?)?.isNotEmpty ?? false,
      subtitles: List.unmodifiable(
        _rows(s['subtitles']).map(StremioSubtitle._),
      ),
    );
  }
}

final class LibraryEntry {
  LibraryEntry._(_Json v)
    : item = MediaItem.fromJson(v),
      videoId = v['video'],
      positionMs = v['position'],
      durationMs = v['duration'],
      updatedAtMs = v['updated'],
      favorite = v['favorite'],
      continueWatching = v['continue'],
      watched = v['watched'];
  final MediaItem item;
  final String? videoId;
  final int positionMs, durationMs, updatedAtMs;
  final bool favorite, continueWatching, watched;
}

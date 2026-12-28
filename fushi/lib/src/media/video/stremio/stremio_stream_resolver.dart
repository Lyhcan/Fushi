/// Classifies the raw streams an addon returned, for the stream picker and for
/// [StremioVideoClient].
///
/// One pure function, [classifyStremioStream], decides what a stream *is*:
///
/// * [StremioStreamKind.direct]: an http(s) URL that passed
///   [assessStremioStream] (safe host, only allowlisted headers);
/// * [StremioStreamKind.magnet]: a torrent, handed to the download center;
/// * [StremioStreamKind.external]: a link meant for another app (a web page,
///   YouTube), never opened by this route;
/// * [StremioStreamKind.refused]: unusable or unsafe, with the reason.
///
/// The picker and the video client both go through it, so the key the picker
/// pins is the key the client finds again. Nothing here logs or returns a URL,
/// header or token in a message: summaries carry addon names, counts and short
/// status codes only.
library;

import 'package:fushi/src/media/video/stremio/stremio_stream_safety.dart';
import 'package:fushi_engine/media/torrent/magnet_utils.dart'
    show isMagnetUri, magnetUriFromInfoHash;
import 'package:fushi_stremio/fushi_stremio.dart';

/// What a stream is, as far as this app can use it.
enum StremioStreamKind { direct, magnet, external, refused }

/// One raw [StremioStream] with the decision made about it.
final class StremioClassifiedStream {
  const StremioClassifiedStream({
    required this.kind,
    required this.stream,
    required this.key,
    required this.title,
    this.providerLabel,
    this.uri,
    this.headers = const <String, String>{},
    this.magnetUri,
    this.externalUri,
    this.rejection,
    this.description,
    this.badges = const <String>[],
    this.fileIndex,
  });

  final StremioStreamKind kind;
  final StremioStream stream;

  /// Identity of the stream across re-resolves (addons reorder results):
  /// `<addon>|<name>|<locator>`. In memory only; never shown or logged.
  final String key;

  /// The addon that produced it, when it said so.
  final String? providerLabel;

  /// The playable URL ([StremioStreamKind.direct] only).
  final Uri? uri;

  /// The safe request headers ([StremioStreamKind.direct] only).
  final Map<String, String> headers;

  /// A well-formed magnet URI ([StremioStreamKind.magnet] only).
  final String? magnetUri;

  /// The off-app target ([StremioStreamKind.external] only). Kept for the
  /// decision, never displayed.
  final String? externalUri;

  /// Why it was refused ([StremioStreamKind.refused] only).
  final StremioRejection? rejection;

  /// One-line name with the whitespace collapsed.
  final String title;

  /// The addon's longer description, when it adds something to [title].
  final String? description;

  /// Quality and transport tags: `4K`, `1080p`, `HDR`, `HEVC`, `HTTPS`, ...
  final List<String> badges;

  /// Optional torrent file index (`&so=<fileIndex>`) forwarded to downloads.
  final int? fileIndex;
}

String? _nonEmpty(String? value) {
  final String trimmed = (value ?? '').trim();
  return trimmed.isEmpty ? null : trimmed;
}

String _collapse(String value) => value.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Classifies [stream]. Never throws.
StremioClassifiedStream classifyStremioStream(StremioStream stream) {
  final String? providerLabel = _nonEmpty(stream.addonName);
  final String name = _collapse(stream.name);
  final String title = name.isNotEmpty ? name : (providerLabel ?? 'Stream');
  final String? rawDescription = _nonEmpty(stream.description);
  final String? description =
      rawDescription == null || _collapse(rawDescription) == title
      ? null
      : rawDescription;
  final List<String> quality = _qualityBadges(<String?>[
    stream.name,
    stream.description,
    stream.filename,
  ]);

  StremioClassifiedStream make(
    StremioStreamKind kind, {
    required String locator,
    required String transport,
    Uri? uri,
    Map<String, String> headers = const <String, String>{},
    String? magnetUri,
    String? externalUri,
    StremioRejection? rejection,
  }) => StremioClassifiedStream(
    kind: kind,
    stream: stream,
    key: '${stream.addonId ?? stream.addonName ?? ''}|${stream.name}|$locator',
    title: title,
    providerLabel: providerLabel,
    description: description,
    uri: uri,
    headers: headers,
    magnetUri: magnetUri,
    externalUri: externalUri,
    rejection: rejection,
    badges: <String>[...quality, transport],
    fileIndex: stream.fileIndex,
  );

  final String? url = _nonEmpty(stream.url);
  if (url != null) {
    final StremioAssessment assessment = assessStremioStream(
      url: url,
      headers: stream.headers,
    );
    final Uri? uri = assessment.uri;
    if (assessment.accepted && uri != null) {
      return make(
        StremioStreamKind.direct,
        locator: uri.toString(),
        transport: uri.scheme == 'https' ? 'HTTPS' : 'HTTP',
        uri: uri,
        headers: assessment.headers,
      );
    }
    return make(
      StremioStreamKind.refused,
      locator: url,
      transport: 'Refused',
      rejection: assessment.rejection ?? StremioRejection.badUrl,
    );
  }

  final String? magnetRaw = _nonEmpty(stream.magnet);
  if (magnetRaw != null) {
    final String? magnet = isMagnetUri(magnetRaw)
        ? magnetRaw
        : magnetUriFromInfoHash(magnetRaw);
    if (magnet != null && magnet.isNotEmpty) {
      return make(
        StremioStreamKind.magnet,
        locator: magnet,
        transport: 'Torrent',
        magnetUri: magnet,
      );
    }
    return make(
      StremioStreamKind.refused,
      locator: magnetRaw,
      transport: 'Refused',
      rejection: StremioRejection.badUrl,
    );
  }

  final String? external =
      _nonEmpty(stream.externalUrl) ?? _nonEmpty(stream.youtubeId);
  if (external != null) {
    return make(
      StremioStreamKind.external,
      locator: external,
      transport: 'External',
      externalUri: external,
    );
  }

  return make(
    StremioStreamKind.refused,
    locator: '',
    transport: 'Refused',
    rejection: StremioRejection.badUrl,
  );
}

/// Orders [classified] for a list: direct streams first (https before http),
/// then torrents, external links and refused ones. Stable within a group, so
/// each addon's own ranking survives.
List<StremioClassifiedStream> sortClassifiedStreams(
  Iterable<StremioClassifiedStream> classified,
) {
  int rank(StremioClassifiedStream c) => switch (c.kind) {
    StremioStreamKind.direct => c.uri?.scheme == 'https' ? 0 : 1,
    StremioStreamKind.magnet => 2,
    StremioStreamKind.external => 3,
    StremioStreamKind.refused => 4,
  };
  final List<(int, StremioClassifiedStream)> indexed =
      <(int, StremioClassifiedStream)>[
        for (final StremioClassifiedStream c in classified) (rank(c), c),
      ];
  final List<int> order = List<int>.generate(indexed.length, (int i) => i)
    ..sort((int a, int b) {
      final int byRank = indexed[a].$1.compareTo(indexed[b].$1);
      return byRank != 0 ? byRank : a.compareTo(b);
    });
  return <StremioClassifiedStream>[for (final int i in order) indexed[i].$2];
}

final RegExp _res4k = RegExp(r'\b(4k|2160p|uhd)\b', caseSensitive: false);
final RegExp _res1440 = RegExp(r'\b1440p\b', caseSensitive: false);
final RegExp _res1080 = RegExp(r'\b1080p\b', caseSensitive: false);
final RegExp _res720 = RegExp(r'\b720p\b', caseSensitive: false);
final RegExp _res480 = RegExp(r'\b480p\b', caseSensitive: false);
final RegExp _dolbyVision = RegExp(
  r'\b(dv|dolby[\s._-]*vision)\b',
  caseSensitive: false,
);
final RegExp _hdr = RegExp(r'\bhdr(10\+?)?\b', caseSensitive: false);
final RegExp _hevc = RegExp(
  r'\b(hevc|x265|h[\s.]?265)\b',
  caseSensitive: false,
);
final RegExp _atmos = RegExp(r'\batmos\b', caseSensitive: false);

/// Resolution first (the highest one found), then the technical tags.
List<String> _qualityBadges(List<String?> sources) {
  final String text = sources.whereType<String>().join(' ');
  if (text.isEmpty) return const <String>[];
  return <String>[
    if (_res4k.hasMatch(text))
      '4K'
    else if (_res1440.hasMatch(text))
      '1440p'
    else if (_res1080.hasMatch(text))
      '1080p'
    else if (_res720.hasMatch(text))
      '720p'
    else if (_res480.hasMatch(text))
      '480p',
    if (_dolbyVision.hasMatch(text)) 'DV',
    if (_hdr.hasMatch(text)) 'HDR',
    if (_hevc.hasMatch(text)) 'HEVC',
    if (_atmos.hasMatch(text)) 'Atmos',
  ];
}

/// An addon name that is safe to put in a message or a pill: control
/// characters removed, whitespace collapsed, bounded, and never a URL.
String safeStremioProviderName(String raw) {
  String name = _collapse(
    raw.replaceAll(RegExp(r'[\u0000-\u001f\u007f]'), ' '),
  );
  if (name.contains('://')) name = '';
  if (name.length > 40) name = '${name.substring(0, 39)}…';
  return name.isEmpty ? 'Addon' : name;
}

/// A short status code, or an empty string when [error] is not one (core codes
/// are lower-case words such as `network`; anything else could carry data).
String _safeCode(String? error) {
  final String code = (error ?? '').trim();
  return RegExp(r'^[a-z][a-z_]{0,23}$').hasMatch(code) ? code : '';
}

String _providerResult(StremioProviderStatus provider) {
  switch (provider.status) {
    case 'ok':
    case 'empty':
      return '${provider.count}';
    case 'loading':
      return 'loading';
    case 'timeout':
      return 'timeout';
    case 'skipped':
      return 'skipped';
    default:
      final String code = _safeCode(provider.error);
      return code.isEmpty ? 'error' : 'error ($code)';
  }
}

/// A compact, secret-free summary of which addons answered:
/// `AIOStreams: 12 · NoTorrent: 0 · Local Files: skipped`. An addon that has
/// not answered yet (a progressive request) reads `loading`. Empty when
/// [providers] is.
String describeStremioProviders(List<StremioProviderStatus> providers) {
  return providers
      .map(
        (StremioProviderStatus p) =>
            '${safeStremioProviderName(p.name)}: ${_providerResult(p)}',
      )
      .join(' · ');
}

/// The label of one provider filter pill: `AIOStreams (12)`,
/// `NoTorrent (error: network)`, `Local Files (skipped)`, and `AIOStreams (…)`
/// while the addon is still answering.
String stremioProviderPillLabel(StremioProviderStatus provider) {
  final String name = safeStremioProviderName(provider.name);
  switch (provider.status) {
    case 'ok':
    case 'empty':
      return '$name (${provider.count})';
    case 'loading':
      return '$name (…)';
    case 'timeout':
      return '$name (timeout)';
    case 'skipped':
      return '$name (skipped)';
    default:
      final String code = _safeCode(provider.error);
      return code.isEmpty ? '$name (error)' : '$name (error: $code)';
  }
}

/// [url] when it is a plain http(s) image address that is safe to fetch (no
/// userinfo, not a loopback / link-local host), else null. Poster and backdrop
/// URLs come from addons, which are third parties.
String? stremioSafeImageUrl(String? url) {
  final String trimmed = (url ?? '').trim();
  if (trimmed.isEmpty) return null;
  final StremioAssessment assessment = assessStremioSubtitleUrl(trimmed);
  return assessment.accepted ? assessment.uri?.toString() : null;
}

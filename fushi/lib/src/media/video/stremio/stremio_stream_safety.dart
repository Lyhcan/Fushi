/// Safety policy for URLs and request headers that come from Stremio addons.
///
/// An addon is third-party code running on somebody else's server: everything it
/// returns (stream URLs, `proxyHeaders`, subtitle URLs) is untrusted input. The
/// player applies stream headers to libmpv as one global `http-header-fields`
/// value, which is sent on **every** request for that file, including redirects
/// to other hosts and external tracks. Headers therefore cannot be scoped to one
/// host once they reach the player, so this policy only lets through headers that
/// are not secret, and refuses the whole stream when an addon asks for a secret
/// one (a stream that needs a cookie or token we cannot protect is not played
/// "without it", which would just fail confusingly).
///
/// Pure Dart (no Flutter, no app imports) so it is unit-testable in isolation.
library;

import 'dart:io' show InternetAddress, InternetAddressType;

/// Why a stream or subtitle was refused. Never carries URL or header values.
enum StremioRejection {
  /// Not a well-formed absolute http(s) URL, or it embeds credentials.
  badUrl,

  /// Loopback, link-local or unspecified target (SSRF into the local machine).
  blockedHost,

  /// The addon asked for a secret header (cookie, authorization, token ...).
  sensitiveHeaders,

  /// Header names or values are malformed (injection attempt or oversized).
  malformedHeaders,
}

/// Result of [assessStremioStream] / [assessStremioSubtitleUrl].
final class StremioAssessment {
  const StremioAssessment._({
    this.uri,
    this.headers = const {},
    this.rejection,
  });

  const StremioAssessment.accepted(
    Uri uri, {
    Map<String, String> headers = const <String, String>{},
  }) : this._(uri: uri, headers: headers);

  const StremioAssessment.rejected(StremioRejection rejection)
    : this._(rejection: rejection);

  /// The normalized URL when accepted.
  final Uri? uri;

  /// Headers that are safe to hand to the player (lower-cased names kept in
  /// their canonical `Title-Case` form).
  final Map<String, String> headers;

  /// Null when accepted.
  final StremioRejection? rejection;

  bool get accepted => rejection == null;
}

/// Longest URL accepted from an addon.
const int kStremioMaxUrlLength = 4096;

/// Header limits: addon input is bounded before it is forwarded anywhere.
const int kStremioMaxHeaderCount = 16;
const int kStremioMaxHeaderNameLength = 64;
const int kStremioMaxHeaderValueLength = 2048;

/// Headers that are forwarded to the player. Everything else is either secret
/// (-> refusal) or something the HTTP stack must own (Host, Range, ...), which
/// is silently dropped.
const Set<String> kStremioForwardedHeaders = <String>{
  'accept',
  'accept-language',
  'origin',
  'referer',
  'user-agent',
};

/// Names that make an addon-supplied header secret. Exact names plus a fragment
/// scan, because addons invent names (`x-auth-token`, `x-session-id` ...).
const Set<String> _sensitiveExact = <String>{
  'cookie',
  'set-cookie',
  'authorization',
  'proxy-authorization',
  'www-authenticate',
};

const List<String> _sensitiveFragments = <String>[
  'auth',
  'token',
  'secret',
  'session',
  'cookie',
  'password',
  'passwd',
  'credential',
  'apikey',
  'api-key',
  'api_key',
  'signature',
];

final RegExp _headerName = RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$");

/// True when [name] (any case) must never be forwarded.
bool isStremioSensitiveHeader(String name) {
  final String lower = name.toLowerCase();
  if (_sensitiveExact.contains(lower)) return true;
  for (final String fragment in _sensitiveFragments) {
    if (lower.contains(fragment)) return true;
  }
  return false;
}

/// Assesses a stream URL plus the `proxyHeaders.request` an addon attached to it.
StremioAssessment assessStremioStream({
  required String url,
  Map<String, String> headers = const <String, String>{},
}) {
  final StremioRejection? urlProblem = _urlProblem(url);
  if (urlProblem != null) return StremioAssessment.rejected(urlProblem);
  final Uri uri = Uri.parse(url.trim());

  if (headers.length > kStremioMaxHeaderCount * 4) {
    return const StremioAssessment.rejected(StremioRejection.malformedHeaders);
  }
  final Map<String, String> forwarded = <String, String>{};
  bool sensitive = false;
  for (final MapEntry<String, String> entry in headers.entries) {
    final String name = entry.key.trim();
    final String value = entry.value;
    if (name.isEmpty ||
        name.length > kStremioMaxHeaderNameLength ||
        !_headerName.hasMatch(name) ||
        value.length > kStremioMaxHeaderValueLength ||
        _hasControlChars(value)) {
      return const StremioAssessment.rejected(
        StremioRejection.malformedHeaders,
      );
    }
    if (isStremioSensitiveHeader(name)) {
      // Keep scanning: a malformed header later in the map must still win as
      // `malformedHeaders` only if it is structurally broken, which the checks
      // above already cover per entry. Remember the secret and refuse at the end.
      sensitive = true;
      continue;
    }
    final String lower = name.toLowerCase();
    if (!kStremioForwardedHeaders.contains(lower)) continue;
    if ((lower == 'referer' || lower == 'origin') && !_isHttpUrl(value)) {
      return const StremioAssessment.rejected(
        StremioRejection.malformedHeaders,
      );
    }
    forwarded[_canonical(lower)] = value;
  }
  if (sensitive) {
    return const StremioAssessment.rejected(StremioRejection.sensitiveHeaders);
  }
  if (forwarded.length > kStremioMaxHeaderCount) {
    return const StremioAssessment.rejected(StremioRejection.malformedHeaders);
  }
  return StremioAssessment.accepted(uri, headers: forwarded);
}

/// Assesses an addon-supplied subtitle URL (no headers: subtitle requests use
/// [stremioSubtitleRequestHeaders]).
StremioAssessment assessStremioSubtitleUrl(String url) {
  final StremioRejection? problem = _urlProblem(url);
  if (problem != null) return StremioAssessment.rejected(problem);
  return StremioAssessment.accepted(Uri.parse(url.trim()));
}

/// Standard browser User-Agent sent to third-party subtitle hosts when the
/// video stream itself did not provide a safe User-Agent header.
const String kStremioThirdPartySubtitleUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
    'AppleWebKit/537.36 (KHTML, like Gecko) '
    'Chrome/131.0.0.0 Safari/537.36';

/// Headers for fetching a subtitle: the stream's safe headers only when the
/// subtitle lives on the same site (scheme, host, port) as the stream; for any
/// other host only the non-identifying ones (`User-Agent` and
/// `Accept-Language`), defaulting `User-Agent` to a standard browser string so
/// third-party subtitle hosts do not reject Dart's default agent while never
/// leaking the stream's `Referer`, `Origin`, or sensitive headers.
Map<String, String> stremioSubtitleRequestHeaders({
  required Uri streamUri,
  required Uri subtitleUri,
  required Map<String, String> streamHeaders,
}) {
  final bool sameSite =
      streamUri.scheme == subtitleUri.scheme &&
      streamUri.host.toLowerCase() == subtitleUri.host.toLowerCase() &&
      streamUri.port == subtitleUri.port;
  if (sameSite) return Map<String, String>.unmodifiable(streamHeaders);
  final Map<String, String> out = <String, String>{
    for (final MapEntry<String, String> e in streamHeaders.entries)
      if (e.key == 'User-Agent' || e.key == 'Accept-Language') e.key: e.value,
  };
  final String? ua = out['User-Agent']?.trim();
  if (ua == null || ua.isEmpty) {
    out['User-Agent'] = kStremioThirdPartySubtitleUserAgent;
  }
  return out;
}

StremioRejection? _urlProblem(String raw) {
  final String url = raw.trim();
  if (url.isEmpty || url.length > kStremioMaxUrlLength) {
    return StremioRejection.badUrl;
  }
  if (_hasControlChars(url)) return StremioRejection.badUrl;
  final Uri? uri = Uri.tryParse(url);
  if (uri == null || !uri.hasAuthority || uri.host.isEmpty) {
    return StremioRejection.badUrl;
  }
  final String scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return StremioRejection.badUrl;
  // `user:pass@host` is Basic auth smuggled through the URL: treat as secret.
  if (uri.userInfo.isNotEmpty) return StremioRejection.badUrl;
  if (isStremioBlockedHost(uri.host)) return StremioRejection.blockedHost;
  return null;
}

/// True for hosts an addon must not be able to point the player at: loopback,
/// unspecified and link-local (cloud metadata lives on 169.254.169.254).
/// Private LAN ranges are intentionally allowed: users run their own media
/// servers behind addons. DNS names are not resolved here (a name that resolves
/// to loopback is a known limitation of a pre-flight check).
bool isStremioBlockedHost(String rawHost) {
  String host = rawHost.trim().toLowerCase();
  if (host.endsWith('.')) host = host.substring(0, host.length - 1);
  if (host.startsWith('[') && host.endsWith(']')) {
    host = host.substring(1, host.length - 1);
  }
  if (host.isEmpty) return true;
  if (host == 'localhost' || host.endsWith('.localhost')) return true;

  final InternetAddress? address = InternetAddress.tryParse(host);
  if (address != null) return _blockedAddress(address);

  // `http://2130706433/`, `http://0x7f.1/` and `http://017700000001/` are IPv4
  // spellings that inet_aton-style parsers (ffmpeg) accept but InternetAddress
  // does not. A real DNS name always contains a letter outside the hex-prefix
  // forms, so an all-numeric host is refused outright.
  if (_numericHost.hasMatch(host)) return true;
  return false;
}

final RegExp _numericHost = RegExp(
  r'^(0x[0-9a-f]+|\d+)(\.(0x[0-9a-f]+|\d+)){0,3}$',
);

bool _blockedAddress(InternetAddress address) {
  if (address.isLoopback || address.isLinkLocal) return true;
  final List<int> b = address.rawAddress;
  if (address.type == InternetAddressType.IPv4) {
    return b[0] == 0; // 0.0.0.0/8
  }
  // IPv6: unspecified, and IPv4-mapped (::ffff:a.b.c.d) judged by the v4 part.
  final bool allZeroPrefix = b.sublist(0, 10).every((int v) => v == 0);
  if (allZeroPrefix && b[10] == 0xff && b[11] == 0xff) {
    return b[12] == 127 || b[12] == 0 || (b[12] == 169 && b[13] == 254);
  }
  return b.every((int v) => v == 0);
}

bool _isHttpUrl(String value) {
  final Uri? uri = Uri.tryParse(value.trim());
  return uri != null &&
      uri.hasAuthority &&
      (uri.scheme == 'http' || uri.scheme == 'https');
}

bool _hasControlChars(String value) {
  for (final int unit in value.codeUnits) {
    if ((unit < 0x20 && unit != 0x09) || unit == 0x7f) return true;
  }
  return false;
}

String _canonical(String lowerName) => lowerName
    .split('-')
    .map((String p) => p.isEmpty ? p : '${p[0].toUpperCase()}${p.substring(1)}')
    .join('-');

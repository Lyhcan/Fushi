/// Shared pure-Dart YouTube Innertube transport and JSON helpers.
///
/// All outbound HTTP flows through [createAppHttpIoClient] (with
/// [kYoutubeConnectTimeout]) so proxy routing and connect timeouts stay in a
/// single place (`outbound_http_discipline_guard_test`). JSON decoding runs on
/// a background isolate via top-level [decodeYoutubeJsonOffMainIsolate] to
/// avoid capturing HTTP client sockets in isolate messages (BUG-5411).
library;

import 'dart:async';
import 'dart:isolate' show Isolate;

import 'package:fushi_engine/media/video/youtube_source_resolver.dart'
    show kYoutubeConnectTimeout;
import 'package:fushi_engine/utils/net/app_http.dart'
    show createAppHttpIoClient;
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yt;

/// Innertube WEB client version (verified 2026-11).
const String kYoutubeInnertubeWebClientVersion = '2.20261119.07.00';

/// Innertube IOS client name / version / OS version used for native `SORT_BY_TIMED`.
const String kYoutubeInnertubeIosClientName = 'IOS';
const String kYoutubeInnertubeIosClientId = '5';
const String kYoutubeInnertubeIosClientVersion = '21.03.1';
const String kYoutubeInnertubeIosOsVersion = '18.2.22C152';
const String kYoutubeInnertubeIosUserAgent =
    'com.google.ios.youtube/21.03.1 (iPhone16,2; U; CPU iOS 18_2 like Mac OS X;)';

/// Request timeout applied to Innertube POST calls.
const Duration kYoutubeInnertubeRequestTimeout = Duration(seconds: 20);

/// Builds the `context` object for Innertube WEB client requests.
Map<String, Object?> youtubeInnertubeWebContext({
  String hl = 'en',
  String? visitorData,
}) => <String, Object?>{
  'client': <String, Object?>{
    'clientName': 'WEB',
    'clientVersion': kYoutubeInnertubeWebClientVersion,
    'hl': hl,
    if (visitorData != null && visitorData.isNotEmpty)
      'visitorData': visitorData,
  },
};

/// Builds the `context` object for Innertube IOS client requests.
Map<String, Object?> youtubeInnertubeIosContext({
  String hl = 'en',
  String? visitorData,
}) => <String, Object?>{
  'client': <String, Object?>{
    'clientName': kYoutubeInnertubeIosClientName,
    'clientVersion': kYoutubeInnertubeIosClientVersion,
    'osVersion': kYoutubeInnertubeIosOsVersion,
    'hl': hl,
    if (visitorData != null && visitorData.isNotEmpty)
      'visitorData': visitorData,
  },
};

/// Builds a [yt.YoutubeHttpClient] backed by [createAppHttpIoClient] (or
/// [transport] in unit tests).
yt.YoutubeHttpClient createYoutubeInnertubeHttpClient({
  http.Client? transport,
}) => yt.YoutubeHttpClient(
  transport ?? createAppHttpIoClient(connectionTimeout: kYoutubeConnectTimeout),
);

/// Default headers injected by `youtube_explode_dart`'s `YoutubeHttpClient`
/// only when the exact lowercase key is absent (case-sensitive map lookup).
const Set<String> _kYoutubeHttpClientLowercaseHeaderKeys = <String>{
  'user-agent',
  'cookie',
  'accept',
  'accept-language',
};

/// Sends a JSON POST to `https://www.youtube.com/youtubei/v1/<endpoint>`.
Future<String> postYoutubeInnertube(
  yt.YoutubeHttpClient client,
  String endpoint,
  Map<String, Object?> body, {
  String? visitorData,
  Map<String, String>? extraHeaders,
}) async {
  final Map<String, String> headers = <String, String>{
    'content-type': 'application/json',
    if (visitorData != null && visitorData.isNotEmpty)
      'X-Goog-Visitor-Id': visitorData,
  };
  if (extraHeaders != null) {
    for (final MapEntry<String, String> entry in extraHeaders.entries) {
      final String lower = entry.key.toLowerCase();
      final String normalizedKey =
          _kYoutubeHttpClientLowercaseHeaderKeys.contains(lower)
          ? lower
          : entry.key;
      headers[normalizedKey] = entry.value;
    }
  }
  return client
      .postString(
        Uri.parse(
          'https://www.youtube.com/youtubei/v1/$endpoint?prettyPrint=false',
        ),
        body: body,
        headers: headers,
      )
      .timeout(kYoutubeInnertubeRequestTimeout);
}

/// Top-level helper that decodes [input] in a background isolate (BUG-5411).
///
/// Must stay top-level so [Isolate.run] never captures an enclosing HTTP client
/// or socket in the isolate message closure.
Future<T> decodeYoutubeJsonOffMainIsolate<A, T>(
  A input,
  T Function(A) decode,
) => Isolate.run(() => decode(input));

Map<String, Object?>? ytMap(Object? v) =>
    v is Map ? v.cast<String, Object?>() : null;

List<Object?> ytList(Object? v) => v is List ? v : const <Object?>[];

String? ytStr(Object? v) => v is String ? v : null;

int? ytInt(Object? v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v);
  return null;
}

bool ytBool(Object? v) {
  if (v is bool) return v;
  if (v is String) return v == 'true';
  return false;
}

/// Reads `{simpleText}` or `{runs:[{text|emoji}]}` as plain text.
String ytPlainText(Object? field) {
  final Map<String, Object?>? m = ytMap(field);
  if (m == null) return '';
  final String? simple = ytStr(m['simpleText']);
  if (simple != null) return simple;
  return ytRunsText(m['runs']);
}

/// Concatenates text runs and emoji runs verbatim without losing UTF-16 alignment.
String ytRunsText(Object? runs) {
  final StringBuffer out = StringBuffer();
  for (final Object? raw in ytList(runs)) {
    final Map<String, Object?>? run = ytMap(raw);
    if (run == null) continue;
    final String? text = ytStr(run['text']);
    if (text != null) {
      out.write(text);
      continue;
    }
    final Map<String, Object?>? emoji = ytMap(run['emoji']);
    if (emoji == null) continue;
    if (emoji['isCustomEmoji'] == true) {
      final List<Object?> shortcuts = ytList(emoji['shortcuts']);
      final String? shortcut = shortcuts.isEmpty
          ? null
          : ytStr(shortcuts.first);
      if (shortcut != null) out.write(shortcut);
    } else {
      final String? id = ytStr(emoji['emojiId']);
      if (id != null) out.write(id);
    }
  }
  return out.toString();
}

/// Normalizes protocol-relative image URLs (`//...`) to `https://...`.
String ytNormalizeImageUrl(String url) {
  final String trimmed = url.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.startsWith('//')) return 'https:$trimmed';
  return trimmed;
}

/// Returns the highest-resolution thumbnail URL (`url` or `uri`) from a
/// YouTube thumbnail/sources object or list, normalized to `https://`.
String? ytBestThumbnailUrl(Object? node) {
  final Map<String, Object?>? m = ytMap(node);
  final List<Object?> items = m == null
      ? ytList(node)
      : (m['thumbnails'] is List
            ? ytList(m['thumbnails'])
            : ytList(m['sources']));
  if (items.isEmpty) return null;
  String? bestUrl;
  int bestArea = -1;
  for (final Object? raw in items) {
    final Map<String, Object?>? item = ytMap(raw);
    if (item == null) continue;
    final String? url = ytStr(item['url']) ?? ytStr(item['uri']);
    if (url == null || url.isEmpty) continue;
    final int width = ytInt(item['width']) ?? 0;
    final int height = ytInt(item['height']) ?? 0;
    final int area = width * (height > 0 ? height : 1);
    if (area >= bestArea) {
      bestArea = area;
      bestUrl = url;
    }
  }
  return bestUrl == null ? null : ytNormalizeImageUrl(bestUrl);
}

/// Extracts `responseContext.visitorData` if present and non-empty.
String? ytResponseVisitorData(Map<String, Object?> json) {
  final String? value = ytStr(ytMap(json['responseContext'])?['visitorData']);
  return value == null || value.isEmpty ? null : value;
}

/// Extracts a continuation token from a `continuationItemRenderer` object.
String? ytContinuationToken(Map<String, Object?> renderer) {
  final String? endpointToken = ytStr(
    ytMap(
      ytMap(renderer['continuationEndpoint'])?['continuationCommand'],
    )?['token'],
  );
  if (endpointToken != null && endpointToken.isNotEmpty) return endpointToken;
  final String? buttonToken = ytStr(
    ytMap(
      ytMap(
        ytMap(ytMap(renderer['button'])?['buttonRenderer'])?['command'],
      )?['continuationCommand'],
    )?['token'],
  );
  if (buttonToken != null && buttonToken.isNotEmpty) return buttonToken;
  return null;
}

/// Finds the first map value anywhere inside [node] keyed by [key].
Object? ytFindFirstKey(Object? node, String key) {
  if (node is Map) {
    if (node.containsKey(key)) return node[key];
    for (final Object? value in node.values) {
      final Object? found = ytFindFirstKey(value, key);
      if (found != null) return found;
    }
  } else if (node is List) {
    for (final Object? item in node) {
      final Object? found = ytFindFirstKey(item, key);
      if (found != null) return found;
    }
  }
  return null;
}

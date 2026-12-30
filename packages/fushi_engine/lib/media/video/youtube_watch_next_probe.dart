/// Unified single-request `/youtubei/v1/next` probe for YouTube comments and
/// live chat (realtime or replay).
///
/// One call discovers simultaneously:
/// - Comments availability (`available` with continuation + panel header count
///   & sort tokens, `disabled` with notice text, or `unavailable`);
/// - Live chat availability (`live` when `isReplay != true`, `replay` when
///   `isReplay == true`, or `absent`) without depending on
///   `YoutubeResolvedSource.isLive`.
///
/// Verified against YouTube's 2026 Innertube watch-next structure (reference
/// `Flow-Tube/Flow` `VideoCommentsPage.kt`).
library;

import 'dart:async';
import 'dart:convert' show jsonDecode;

import 'package:fushi_engine/foundation/engine_log.dart' show engineLog;
import 'package:fushi_engine/media/video/youtube_innertube.dart';
import 'package:fushi_engine/media/video/youtube_source_resolver.dart'
    show YoutubeVisitorIdentityCache, cachedYoutubeVisitorData;
import 'package:http/http.dart' as http;
import 'package:meta/meta.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yt;

const String _kCommentSectionIdentifier = 'comment-item-section';
const String _kCommentsPanelIdentifier = 'engagement-panel-comments-section';

/// Supported YouTube comment sort orders (`oldest` intentionally excluded).
enum YoutubeCommentSort { top, newest, timed }

/// Comments section discovery outcome from `/youtubei/v1/next`.
sealed class YoutubeCommentsProbe {
  const YoutubeCommentsProbe();
}

/// Comments are enabled and loadable from [continuation].
final class YoutubeCommentsAvailable extends YoutubeCommentsProbe {
  const YoutubeCommentsAvailable({
    required this.continuation,
    this.totalCountText,
    this.sortTokens = const <YoutubeCommentSort, String>{},
  });

  final String continuation;
  final String? totalCountText;
  final Map<YoutubeCommentSort, String> sortTokens;
}

/// Uploader turned comments off (`messageRenderer` notice inside the section).
final class YoutubeCommentsDisabled extends YoutubeCommentsProbe {
  const YoutubeCommentsDisabled({this.message});

  final String? message;
}

/// Response was valid watch-next JSON, but contained no comments section.
final class YoutubeCommentsUnavailable extends YoutubeCommentsProbe {
  const YoutubeCommentsUnavailable();
}

/// Live chat discovery outcome from `/youtubei/v1/next`.
sealed class YoutubeLiveChatProbe {
  const YoutubeLiveChatProbe();
}

/// Active realtime live chat (`isReplay != true`).
final class YoutubeLiveChatLiveAvailable extends YoutubeLiveChatProbe {
  const YoutubeLiveChatLiveAvailable(this.entryContinuation);

  final String entryContinuation;
}

/// Finished livestream chat replay (`isReplay == true`).
final class YoutubeLiveChatReplayAvailable extends YoutubeLiveChatProbe {
  const YoutubeLiveChatReplayAvailable(this.entryContinuation);

  final String entryContinuation;
}

/// Video has no live chat renderer or no usable entry continuation.
final class YoutubeLiveChatAbsent extends YoutubeLiveChatProbe {
  const YoutubeLiveChatAbsent();
}

/// Combined outcome of a single `/youtubei/v1/next` probe.
sealed class YoutubeWatchNextProbe {
  const YoutubeWatchNextProbe();
}

/// Watch-next JSON parsed successfully for both comments and live chat.
final class YoutubeWatchNextResolved extends YoutubeWatchNextProbe {
  const YoutubeWatchNextResolved({
    required this.comments,
    required this.liveChat,
    this.visitorData,
  });

  final YoutubeCommentsProbe comments;
  final YoutubeLiveChatProbe liveChat;
  final String? visitorData;
}

/// Network, HTTP, timeout, or invalid/blocked watch-next payload failure.
final class YoutubeWatchNextFailed extends YoutubeWatchNextProbe {
  const YoutubeWatchNextFailed(this.error);

  final Object error;
}

/// Classifies a sort menu entry title across common YouTube locales.
YoutubeCommentSort? classifyYoutubeCommentSortTitle(String title) {
  final String lower = title.trim().toLowerCase();
  if (lower.isEmpty) return null;
  // Timed keywords (EN, JA, PT, ES, FR, DE, ZH, KO).
  if (lower.contains('timed') ||
      lower.contains('タイム') ||
      lower.contains('時間指定') ||
      lower.contains('por tempo') ||
      lower.contains('sincronizad') ||
      lower.contains('cronometrad') ||
      lower.contains('按时间') ||
      lower.contains('時間') ||
      lower.contains('시간순') ||
      lower.contains('zeit')) {
    return YoutubeCommentSort.timed;
  }
  // Newest keywords.
  if (lower.contains('newest') ||
      lower.contains('recent') ||
      lower.contains('新しい') ||
      lower.contains('mais recentes') ||
      lower.contains('recientes') ||
      lower.contains('récent') ||
      lower.contains('neueste') ||
      lower.contains('最新') ||
      lower.contains('최신')) {
    return YoutubeCommentSort.newest;
  }
  // Top keywords.
  if (lower.contains('top') ||
      lower.contains('popular') ||
      lower.contains('評価') ||
      lower.contains('人気') ||
      lower.contains('principais') ||
      lower.contains('destacados') ||
      lower.contains('pertinence') ||
      lower.contains('beliebteste') ||
      lower.contains('热门') ||
      lower.contains('熱門') ||
      lower.contains('인기')) {
    return YoutubeCommentSort.top;
  }
  return null;
}

/// Parses sort continuation tokens from a `menu` or `sortMenu` object holding
/// a `sortFilterSubMenuRenderer`.
Map<YoutubeCommentSort, String> parseYoutubeCommentSortTokens(
  Map<String, Object?>? menuHolder,
) {
  final List<Object?> items = ytList(
    ytMap(menuHolder?['sortFilterSubMenuRenderer'])?['subMenuItems'],
  );
  if (items.isEmpty) return const <YoutubeCommentSort, String>{};
  final List<({String title, String token})> entries =
      <({String title, String token})>[];
  for (final Object? raw in items) {
    final Map<String, Object?>? item = ytMap(raw);
    if (item == null) continue;
    final String? token =
        ytStr(
          ytMap(
            ytMap(item['serviceEndpoint'])?['continuationCommand'],
          )?['token'],
        ) ??
        ytStr(
          ytMap(
            ytMap(item['continuation'])?['reloadContinuationData'],
          )?['continuation'],
        );
    if (token == null || token.isEmpty) continue;
    final String title =
        ytStr(item['title']) ?? ytPlainText(item['title']).trim();
    entries.add((title: title, token: token));
  }
  if (entries.isEmpty) return const <YoutubeCommentSort, String>{};
  final Map<YoutubeCommentSort, String> tokens = <YoutubeCommentSort, String>{};
  for (final ({String title, String token}) entry in entries) {
    final YoutubeCommentSort? sort = classifyYoutubeCommentSortTitle(
      entry.title,
    );
    if (sort != null) {
      tokens.putIfAbsent(sort, () => entry.token);
    }
  }
  // Safe positional fallback when YouTube serves the standard 2-item
  // (Top, Newest) menu in a locale whose labels did not match above.
  if (tokens.isEmpty && entries.length >= 2) {
    tokens[YoutubeCommentSort.top] = entries[0].token;
    tokens[YoutubeCommentSort.newest] = entries[1].token;
  }
  return tokens;
}

/// Parses a `/youtubei/v1/next` JSON map for both comments and live chat.
YoutubeWatchNextResolved parseYoutubeWatchNextProbe(Map<String, Object?> json) {
  final String? visitorData = ytResponseVisitorData(json);
  final YoutubeCommentsProbe comments = _parseCommentsProbe(json);
  final YoutubeLiveChatProbe liveChat = parseYoutubeLiveChatProbe(json);
  return YoutubeWatchNextResolved(
    comments: comments,
    liveChat: liveChat,
    visitorData: visitorData,
  );
}

/// Parses only the live chat renderer from a `/youtubei/v1/next` JSON map.
YoutubeLiveChatProbe parseYoutubeLiveChatProbe(Map<String, Object?> json) {
  final Map<String, Object?>? renderer = ytMap(
    ytMap(
      ytMap(
        ytMap(json['contents'])?['twoColumnWatchNextResults'],
      )?['conversationBar'],
    )?['liveChatRenderer'],
  );
  if (renderer == null) return const YoutubeLiveChatAbsent();
  String? token;
  for (final Object? raw in ytList(renderer['continuations'])) {
    final Map<String, Object?>? c = ytMap(raw);
    if (c == null) continue;
    token =
        ytStr(ytMap(c['reloadContinuationData'])?['continuation']) ??
        ytStr(ytMap(c['invalidationContinuationData'])?['continuation']) ??
        ytStr(ytMap(c['timedContinuationData'])?['continuation']);
    if (token != null && token.isNotEmpty) break;
    token = null;
  }
  if (token == null) return const YoutubeLiveChatAbsent();
  if (renderer['isReplay'] == true) {
    return YoutubeLiveChatReplayAvailable(token);
  }
  return YoutubeLiveChatLiveAvailable(token);
}

YoutubeCommentsProbe _parseCommentsProbe(Map<String, Object?> json) {
  final Map<String, Object?>? panel = _findCommentsEngagementPanel(json);
  String? panelTotalText;
  Map<YoutubeCommentSort, String> panelSortTokens =
      const <YoutubeCommentSort, String>{};
  if (panel != null) {
    final Map<String, Object?>? titleHeader = ytMap(
      ytMap(panel['header'])?['engagementPanelTitleHeaderRenderer'],
    );
    if (titleHeader != null) {
      final String rawTotal = ytPlainText(titleHeader['contextualInfo']).trim();
      if (rawTotal.isNotEmpty) panelTotalText = rawTotal;
      panelSortTokens = parseYoutubeCommentSortTokens(
        ytMap(titleHeader['menu']),
      );
    }
  }

  // Primary path: watch-next results contents.
  final List<Object?> primaryItems = ytList(
    ytMap(
      ytMap(
        ytMap(
          ytMap(json['contents'])?['twoColumnWatchNextResults'],
        )?['results'],
      )?['results'],
    )?['contents'],
  );
  List<Object?>? sectionContents = _findCommentItemSection(primaryItems);

  // Fallback path: comments engagement panel sectionListRenderer.
  if (sectionContents == null && panel != null) {
    final List<Object?> panelItems = ytList(
      ytMap(ytMap(panel['content'])?['sectionListRenderer'])?['contents'],
    );
    sectionContents = _findCommentItemSection(panelItems);
  }

  if (sectionContents == null) {
    return const YoutubeCommentsUnavailable();
  }

  String? continuation;
  String? disabledMessage;
  bool hasMessageRenderer = false;
  for (final Object? raw in sectionContents) {
    final Map<String, Object?>? item = ytMap(raw);
    if (item == null) continue;
    final Map<String, Object?>? contRenderer = ytMap(
      item['continuationItemRenderer'],
    );
    if (contRenderer != null && continuation == null) {
      continuation = ytContinuationToken(contRenderer);
    }
    final Map<String, Object?>? msgRenderer = ytMap(item['messageRenderer']);
    if (msgRenderer != null) {
      hasMessageRenderer = true;
      final String msg = ytPlainText(msgRenderer['text']).trim();
      if (msg.isNotEmpty && disabledMessage == null) disabledMessage = msg;
    }
  }

  if (continuation != null && continuation.isNotEmpty) {
    return YoutubeCommentsAvailable(
      continuation: continuation,
      totalCountText: panelTotalText,
      sortTokens: panelSortTokens,
    );
  }
  if (hasMessageRenderer) {
    return YoutubeCommentsDisabled(message: disabledMessage);
  }
  return const YoutubeCommentsUnavailable();
}

Map<String, Object?>? _findCommentsEngagementPanel(Map<String, Object?> json) {
  for (final Object? raw in ytList(json['engagementPanels'])) {
    final Map<String, Object?>? panel = ytMap(
      ytMap(raw)?['engagementPanelSectionListRenderer'],
    );
    if (panel == null) continue;
    final String? panelId = ytStr(panel['panelIdentifier']);
    final String? targetId = ytStr(panel['targetId']);
    if (panelId == _kCommentsPanelIdentifier ||
        targetId == _kCommentsPanelIdentifier) {
      return panel;
    }
  }
  return null;
}

List<Object?>? _findCommentItemSection(List<Object?> items) {
  for (final Object? raw in items) {
    final Map<String, Object?>? section = ytMap(
      ytMap(raw)?['itemSectionRenderer'],
    );
    if (section == null) continue;
    if (ytStr(section['sectionIdentifier']) == _kCommentSectionIdentifier) {
      return ytList(section['contents']);
    }
  }
  return null;
}

/// Top-level JSON decoder run inside `Isolate.run` (BUG-5411 safe).
///
/// Throws [FormatException] when the body is not a JSON object or lacks
/// `contents.twoColumnWatchNextResults` (e.g. error / blocked / login walls).
YoutubeWatchNextResolved decodeYoutubeWatchNextProbe(String body) {
  final Object? decoded = jsonDecode(body);
  if (decoded is! Map) {
    throw const FormatException('youtube next: not a JSON object');
  }
  final Map<String, Object?> json = decoded.cast<String, Object?>();
  if (ytMap(ytMap(json['contents'])?['twoColumnWatchNextResults']) == null) {
    final String? error = ytStr(ytMap(json['error'])?['message']);
    final String? playability = ytStr(
      ytMap(json['playabilityStatus'])?['status'],
    );
    throw FormatException(
      'youtube next: no watch-page results'
      '${error == null ? '' : ' (error: $error)'}'
      '${playability == null ? '' : ' (playability: $playability)'}',
    );
  }
  return parseYoutubeWatchNextProbe(json);
}

/// Issues a single `/youtubei/v1/next` call for [videoId] and returns both
/// comments and live chat (live or replay) availability.
Future<YoutubeWatchNextProbe> probeYoutubeWatchNext(
  String videoId, {
  String hl = 'en',
  String? visitorData,
  YoutubeVisitorIdentityCache? visitorIdentityCache,
  @visibleForTesting http.Client? transport,
}) async {
  final String? effectiveVisitorData =
      visitorData ?? cachedYoutubeVisitorData(cache: visitorIdentityCache);
  final yt.YoutubeHttpClient client = createYoutubeInnertubeHttpClient(
    transport: transport,
  );
  try {
    final String body =
        await postYoutubeInnertube(client, 'next', <String, Object?>{
          'context': youtubeInnertubeWebContext(
            hl: hl,
            visitorData: effectiveVisitorData,
          ),
          'videoId': videoId,
        }, visitorData: effectiveVisitorData);
    return await decodeYoutubeJsonOffMainIsolate(
      body,
      decodeYoutubeWatchNextProbe,
    );
  } catch (e, st) {
    engineLog.log('YoutubeWatchNext.probe', 'videoId=$videoId: $e', st);
    return YoutubeWatchNextFailed(e);
  } finally {
    client.close();
  }
}

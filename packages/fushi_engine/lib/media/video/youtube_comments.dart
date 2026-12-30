/// Pure-Dart YouTube Comments engine using Innertube (`/youtubei/v1/next`).
///
/// Does not use `youtube_explode_dart`'s broken `CommentsClient`. Supports:
/// - Dual parser: modern `commentViewModel` + `frameworkUpdates.entityBatchUpdate.mutations`
///   AND legacy `commentRenderer` fallback;
/// - Verified 2026 native `Timed` comments (`IOS` client + `SORT_BY_TIMED` +
///   `X-Goog-FieldMask: frameworkUpdates.entityBatchUpdate.mutations` ->
///   `timedMarkersListSyncEntity`, reference `Flow-Tube/Flow`), plus a strictly
///   bounded fallback when a video lacks native timed results;
/// - Strict UTF-16 timestamp extraction safe for CJK text and ranges;
/// - Pure `Follow the video` helper computing reached comments and next offset;
/// - On-demand paginated replies.
///
/// Designed to be reusable by future standalone YouTube modules.
library;

import 'dart:async';
import 'dart:convert' show base64, jsonDecode, utf8;

import 'package:fushi_engine/media/video/youtube_innertube.dart';
import 'package:fushi_engine/media/video/youtube_source_resolver.dart'
    show YoutubeVisitorIdentityCache, cachedYoutubeVisitorData;
import 'package:fushi_engine/media/video/youtube_watch_next_probe.dart';
import 'package:http/http.dart' as http;
import 'package:meta/meta.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yt;

export 'package:fushi_engine/media/video/youtube_watch_next_probe.dart'
    show
        YoutubeCommentSort,
        YoutubeCommentsAvailable,
        YoutubeCommentsDisabled,
        YoutubeCommentsProbe,
        YoutubeCommentsUnavailable,
        YoutubeWatchNextFailed,
        YoutubeWatchNextProbe,
        YoutubeWatchNextResolved;

const String _kPinnedRenderingPriority = 'RENDERING_PRIORITY_PINNED_COMMENT';
const String _kTimedWelcomeSyncId = 'timed_comments_welcome_sync_id';
const String _kTimedEndSyncId = 'timed_comments_end_sync_id';
const Set<String> _kHeartedStates = <String>{
  'TOOLBAR_HEART_STATE_HEARTED',
  'TOOLBAR_HEART_STATE_HEARTED_EDITABLE',
};

/// Maximum extra comment pages fetched when falling back to client-side Timed
/// filtering (prevents unbounded download loops).
const int kYoutubeTimedFallbackMaxExtraPages = 3;

/// Indicates whether the active Timed comment list came from YouTube's native
/// `SORT_BY_TIMED` endpoint or from the bounded client-side fallback.
enum YoutubeTimedCommentsOrigin { native, fallback }

/// A clickable timestamp span aligned by exact UTF-16 indices to a comment's
/// original `text` (`text.substring(start, end) == label`).
@immutable
class YoutubeCommentTimestamp {
  const YoutubeCommentTimestamp({
    required this.start,
    required this.end,
    required this.offsetMs,
    required this.label,
  });

  final int start;
  final int end;
  final int offsetMs;
  final String label;

  @override
  bool operator ==(Object other) =>
      other is YoutubeCommentTimestamp &&
      other.start == start &&
      other.end == end &&
      other.offsetMs == offsetMs &&
      other.label == label;

  @override
  int get hashCode => Object.hash(start, end, offsetMs, label);

  @override
  String toString() =>
      'YoutubeCommentTimestamp($start..$end, $offsetMs, $label)';
}

/// Rich parsed YouTube comment or reply.
@immutable
class YoutubeComment {
  const YoutubeComment({
    required this.id,
    required this.author,
    required this.authorChannelId,
    required this.avatarUrl,
    required this.text,
    required this.publishedTimeText,
    required this.likeCountText,
    this.likeCount = 0,
    required this.replyCount,
    required this.isPinned,
    required this.isAuthorChannelOwner,
    required this.isHearted,
    this.heartCreatorAvatarUrl,
    this.repliesContinuationToken,
    this.timestamps = const <YoutubeCommentTimestamp>[],
    this.timedAtMs,
  });

  final String id;
  final String author;
  final String authorChannelId;
  final String avatarUrl;
  final String text;
  final String publishedTimeText;
  final String likeCountText;
  final int likeCount;
  final int replyCount;
  final bool isPinned;
  final bool isAuthorChannelOwner;
  final bool isHearted;
  final String? heartCreatorAvatarUrl;
  final String? repliesContinuationToken;
  final List<YoutubeCommentTimestamp> timestamps;

  /// Video offset reported by YouTube's native `timedMarkersListSyncEntity`.
  final int? timedAtMs;

  /// Offset used to place this comment on the video timeline in Timed mode.
  int? get effectiveTimedOffsetMs =>
      timedAtMs ?? (timestamps.isEmpty ? null : timestamps.first.offsetMs);

  YoutubeComment copyWith({
    bool? isPinned,
    int? timedAtMs,
    List<YoutubeCommentTimestamp>? timestamps,
  }) => YoutubeComment(
    id: id,
    author: author,
    authorChannelId: authorChannelId,
    avatarUrl: avatarUrl,
    text: text,
    publishedTimeText: publishedTimeText,
    likeCountText: likeCountText,
    likeCount: likeCount,
    replyCount: replyCount,
    isPinned: isPinned ?? this.isPinned,
    isAuthorChannelOwner: isAuthorChannelOwner,
    isHearted: isHearted,
    heartCreatorAvatarUrl: heartCreatorAvatarUrl,
    repliesContinuationToken: repliesContinuationToken,
    timestamps: timestamps ?? this.timestamps,
    timedAtMs: timedAtMs ?? this.timedAtMs,
  );

  @override
  bool operator ==(Object other) =>
      other is YoutubeComment &&
      other.id == id &&
      other.author == author &&
      other.authorChannelId == authorChannelId &&
      other.avatarUrl == avatarUrl &&
      other.text == text &&
      other.publishedTimeText == publishedTimeText &&
      other.likeCountText == likeCountText &&
      other.likeCount == likeCount &&
      other.replyCount == replyCount &&
      other.isPinned == isPinned &&
      other.isAuthorChannelOwner == isAuthorChannelOwner &&
      other.isHearted == isHearted &&
      other.heartCreatorAvatarUrl == heartCreatorAvatarUrl &&
      other.repliesContinuationToken == repliesContinuationToken &&
      other.timedAtMs == timedAtMs &&
      _listEquals(other.timestamps, timestamps);

  @override
  int get hashCode => Object.hash(
    id,
    author,
    authorChannelId,
    avatarUrl,
    text,
    publishedTimeText,
    likeCountText,
    likeCount,
    replyCount,
    isPinned,
    isAuthorChannelOwner,
    isHearted,
    heartCreatorAvatarUrl,
    repliesContinuationToken,
    timedAtMs,
    Object.hashAll(timestamps),
  );
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// One page of top-level comments or paginated replies.
@immutable
class YoutubeCommentPage {
  const YoutubeCommentPage({
    required this.comments,
    required this.nextContinuation,
    this.totalCountText,
    this.sortTokens = const <YoutubeCommentSort, String>{},
    this.visitorData,
  });

  final List<YoutubeComment> comments;
  final String? nextContinuation;
  final String? totalCountText;
  final Map<YoutubeCommentSort, String> sortTokens;
  final String? visitorData;
}

/// Result of computing `Follow the video` state for a Timed comment list.
@immutable
class YoutubeTimedFollowState {
  const YoutubeTimedFollowState({
    required this.reached,
    required this.reachedCount,
    required this.totalTimedCount,
    required this.nextTimedOffsetMs,
    this.anchorCommentId,
  });

  final List<YoutubeComment> reached;
  final int reachedCount;
  final int totalTimedCount;
  final int? nextTimedOffsetMs;
  final String? anchorCommentId;

  bool get waitingForFirst => reachedCount == 0 && nextTimedOffsetMs != null;
}

final RegExp _kTimestampTokenPattern = RegExp(r'\d+(?::\d+)+');

bool _isAsciiLetterOrDigitOrUnderscore(int codeUnit) {
  return (codeUnit >= 0x30 && codeUnit <= 0x39) || // 0-9
      (codeUnit >= 0x41 && codeUnit <= 0x5A) || // A-Z
      (codeUnit >= 0x61 && codeUnit <= 0x7A) || // a-z
      codeUnit == 0x5F; // _
}

bool _isAsciiDigit(int codeUnit) => codeUnit >= 0x30 && codeUnit <= 0x39;

/// Strictly extracts clickable timestamp spans (`m:ss`, `mm:ss`, `h:mm:ss`)
/// from [text], returning spans with exact UTF-16 indices (`start`, `end`).
///
/// CJK surrounding text (e.g. `ここの1:05:20が最高`) and ranges (`0:45-1:20`)
/// are accepted. Invalid seconds/minutes (`>= 60`), 4-part tokens
/// (`1:02:03:04`), partial matches inside invalid tokens (`1:05:99`), times
/// adjacent to ASCII letters/versions (`12:30pm`, `v1:20`, `1.2:30`,
/// `1:23.45`), and timestamps beyond [maxDurationMs] are rejected.
List<YoutubeCommentTimestamp> extractYoutubeCommentTimestamps(
  String text, {
  int? maxDurationMs,
}) {
  if (text.isEmpty) return const <YoutubeCommentTimestamp>[];
  final List<YoutubeCommentTimestamp> out = <YoutubeCommentTimestamp>[];
  for (final RegExpMatch match in _kTimestampTokenPattern.allMatches(text)) {
    final int start = match.start;
    final int end = match.end;
    if (!_hasValidTimestampStartBoundary(text, start)) continue;
    if (!_hasValidTimestampEndBoundary(text, end)) continue;

    final String label = text.substring(start, end);
    final int? offsetMs = _parseTimestampOffsetMs(label);
    if (offsetMs == null) continue;
    if (maxDurationMs != null &&
        maxDurationMs > 0 &&
        offsetMs > maxDurationMs) {
      continue;
    }
    out.add(
      YoutubeCommentTimestamp(
        start: start,
        end: end,
        offsetMs: offsetMs,
        label: label,
      ),
    );
  }
  return out;
}

bool _hasValidTimestampStartBoundary(String text, int start) {
  if (start == 0) return true;
  final int prev = text.codeUnitAt(start - 1);
  if (_isAsciiLetterOrDigitOrUnderscore(prev) || prev == 0x3A /* : */ ) {
    return false;
  }
  // Reject decimal/version prefixes such as `1.2:30` or `v1.2:30`.
  if (prev == 0x2E /* . */ &&
      start >= 2 &&
      _isAsciiDigit(text.codeUnitAt(start - 2))) {
    return false;
  }
  // Reject URL authority tokens like `://12:34`.
  if (start >= 3 && text.substring(start - 3, start) == '://') {
    return false;
  }
  return true;
}

bool _hasValidTimestampEndBoundary(String text, int end) {
  if (end >= text.length) return true;
  final int next = text.codeUnitAt(end);
  if (_isAsciiLetterOrDigitOrUnderscore(next) || next == 0x3A /* : */ ) {
    return false;
  }
  // Reject fractional seconds / versions like `1:23.45`, while allowing
  // sentence-ending punctuation like `Watch 0:45.` or `0:45...`.
  if (next == 0x2E /* . */ &&
      end + 1 < text.length &&
      _isAsciiDigit(text.codeUnitAt(end + 1))) {
    return false;
  }
  return true;
}

int? _parseTimestampOffsetMs(String label) {
  final List<String> parts = label.split(':');
  if (parts.length == 2) {
    final String mStr = parts[0];
    final String sStr = parts[1];
    if (mStr.isEmpty || mStr.length > 2 || sStr.length != 2) return null;
    final int? minutes = int.tryParse(mStr);
    final int? seconds = int.tryParse(sStr);
    if (minutes == null || seconds == null) return null;
    if (minutes < 0 || minutes >= 60 || seconds < 0 || seconds >= 60) {
      return null;
    }
    return (minutes * 60 + seconds) * 1000;
  }
  if (parts.length == 3) {
    final String hStr = parts[0];
    final String mStr = parts[1];
    final String sStr = parts[2];
    if (hStr.isEmpty ||
        hStr.length > 2 ||
        mStr.length != 2 ||
        sStr.length != 2) {
      return null;
    }
    final int? hours = int.tryParse(hStr);
    final int? minutes = int.tryParse(mStr);
    final int? seconds = int.tryParse(sStr);
    if (hours == null || minutes == null || seconds == null) return null;
    if (hours < 0 || hours >= 100 || minutes < 0 || minutes >= 60) return null;
    if (seconds < 0 || seconds >= 60) return null;
    return ((hours * 60 + minutes) * 60 + seconds) * 1000;
  }
  return null;
}

/// Computes `Follow the video` state for Timed comments at [positionMs].
///
/// By default orders reached comments latest-first (matching Flow Tube),
/// breaking ties by [YoutubeComment.likeCount] descending then original order.
/// When [durationMs] is positive, comments placed past the end of the video
/// are excluded.
YoutubeTimedFollowState computeYoutubeTimedFollowState(
  List<YoutubeComment> comments,
  int positionMs, {
  int? durationMs,
  bool latestFirst = true,
}) {
  final int safePos = positionMs < 0 ? 0 : positionMs;
  final List<({int index, int offsetMs, YoutubeComment comment})> timed =
      <({int index, int offsetMs, YoutubeComment comment})>[];
  for (int i = 0; i < comments.length; i++) {
    final YoutubeComment c = comments[i];
    final int? offsetMs = c.effectiveTimedOffsetMs;
    if (offsetMs == null || offsetMs < 0) continue;
    if (durationMs != null && durationMs > 0 && offsetMs > durationMs) continue;
    timed.add((index: i, offsetMs: offsetMs, comment: c));
  }
  if (timed.isEmpty) {
    return const YoutubeTimedFollowState(
      reached: <YoutubeComment>[],
      reachedCount: 0,
      totalTimedCount: 0,
      nextTimedOffsetMs: null,
    );
  }
  timed.sort((a, b) {
    final int byOffset = latestFirst
        ? b.offsetMs.compareTo(a.offsetMs)
        : a.offsetMs.compareTo(b.offsetMs);
    if (byOffset != 0) return byOffset;
    final int byLikes = b.comment.likeCount.compareTo(a.comment.likeCount);
    if (byLikes != 0) return byLikes;
    return a.index.compareTo(b.index);
  });

  final List<YoutubeComment> reached = <YoutubeComment>[];
  int? nextOffsetMs;
  for (final item in timed) {
    if (item.offsetMs <= safePos) {
      reached.add(item.comment);
    } else if (nextOffsetMs == null || item.offsetMs < nextOffsetMs) {
      nextOffsetMs = item.offsetMs;
    }
  }
  final String? anchorId = reached.isEmpty
      ? null
      : (latestFirst ? reached.first.id : reached.last.id);
  return YoutubeTimedFollowState(
    reached: reached,
    reachedCount: reached.length,
    totalTimedCount: timed.length,
    nextTimedOffsetMs: nextOffsetMs,
    anchorCommentId: anchorId,
  );
}

/// Parses a comments page response (modern `commentViewModel` +
/// `frameworkUpdates` AND legacy `commentRenderer` fallback).
YoutubeCommentPage parseYoutubeCommentsPage(
  Map<String, Object?> json, {
  String? ownVideoId,
  int? maxDurationMs,
}) {
  final Map<String, Map<String, Object?>> mutations = _commentMutations(json);
  final List<Object?> items = _continuationItems(json);
  Map<String, Object?>? header;
  final List<YoutubeComment> comments = <YoutubeComment>[];
  final Set<String> seenIds = <String>{};
  String? nextContinuation;

  for (final Object? raw in items) {
    final Map<String, Object?>? entry = ytMap(raw);
    if (entry == null) continue;
    final Map<String, Object?>? maybeHeader = ytMap(
      entry['commentsHeaderRenderer'],
    );
    if (maybeHeader != null) {
      header ??= maybeHeader;
      continue;
    }
    final Map<String, Object?>? thread = ytMap(entry['commentThreadRenderer']);
    if (thread != null) {
      final YoutubeComment? parsed = _parseThreadComment(
        thread,
        mutations,
        ownVideoId: ownVideoId,
        maxDurationMs: maxDurationMs,
      );
      if (parsed != null && seenIds.add(parsed.id)) {
        comments.add(parsed);
      }
      continue;
    }
    final Map<String, Object?>? cont = ytMap(entry['continuationItemRenderer']);
    if (cont != null && nextContinuation == null) {
      nextContinuation = ytContinuationToken(cont);
    }
  }

  String? totalCountText;
  Map<YoutubeCommentSort, String> sortTokens =
      const <YoutubeCommentSort, String>{};
  if (header != null) {
    final String rawCount = ytPlainText(header['commentsCount']).trim();
    final String altCount = ytPlainText(header['countText']).trim();
    if (rawCount.isNotEmpty) {
      totalCountText = rawCount;
    } else if (altCount.isNotEmpty) {
      totalCountText = altCount;
    }
    sortTokens = parseYoutubeCommentSortTokens(ytMap(header['sortMenu']));
  }

  return YoutubeCommentPage(
    comments: comments,
    nextContinuation: nextContinuation,
    totalCountText: totalCountText,
    sortTokens: sortTokens,
    visitorData: ytResponseVisitorData(json),
  );
}

/// Parses a paginated replies response (bare `commentViewModel`,
/// `commentThreadRenderer`, or bare `commentRenderer`).
YoutubeCommentPage parseYoutubeCommentRepliesPage(
  Map<String, Object?> json, {
  String? ownVideoId,
  int? maxDurationMs,
}) {
  final Map<String, Map<String, Object?>> mutations = _commentMutations(json);
  final List<YoutubeComment> replies = <YoutubeComment>[];
  final Set<String> seenIds = <String>{};
  String? nextContinuation;

  for (final Object? raw in _continuationItems(json)) {
    final Map<String, Object?>? entry = ytMap(raw);
    if (entry == null) continue;
    YoutubeComment? parsed;
    final Map<String, Object?>? rawView = ytMap(entry['commentViewModel']);
    if (rawView != null) {
      final Map<String, Object?> model =
          ytMap(rawView['commentViewModel']) ?? rawView;
      parsed = _parseModernComment(
        model,
        mutations,
        repliesRenderer: null,
        ownVideoId: ownVideoId,
        maxDurationMs: maxDurationMs,
      );
    } else if (ytMap(entry['commentThreadRenderer'])
        case final Map<String, Object?> thread) {
      parsed = _parseThreadComment(
        thread,
        mutations,
        ownVideoId: ownVideoId,
        maxDurationMs: maxDurationMs,
      );
    } else if (ytMap(entry['commentRenderer'])
        case final Map<String, Object?> legacy) {
      parsed = _parseLegacyComment(
        legacy,
        repliesRenderer: null,
        maxDurationMs: maxDurationMs,
      );
    } else if (ytMap(entry['continuationItemRenderer'])
        case final Map<String, Object?> cont) {
      nextContinuation ??= ytContinuationToken(cont);
    }
    if (parsed != null && seenIds.add(parsed.id)) {
      replies.add(parsed);
    }
  }

  return YoutubeCommentPage(
    comments: replies,
    nextContinuation: nextContinuation,
    visitorData: ytResponseVisitorData(json),
  );
}

/// Parses YouTube's native `SORT_BY_TIMED` response
/// (`frameworkUpdates.entityBatchUpdate.mutations` ->
/// `timedMarkersListSyncEntity` + `commentEntityPayload` +
/// `commentPinnedStateEntityPayload`).
List<YoutubeComment> parseYoutubeTimedCommentsPage(
  Map<String, Object?> json, {
  String? ownVideoId,
  int? maxDurationMs,
}) {
  final Map<String, Map<String, Object?>> mutations = _commentMutations(json);
  if (mutations.isEmpty) return const <YoutubeComment>[];

  final Map<String, String> keyById = <String, String>{};
  final Set<String> pinnedIds = <String>{};
  Map<String, Object?>? syncEntity;
  for (final MapEntry<String, Map<String, Object?>> e in mutations.entries) {
    final Map<String, Object?> payload = e.value;
    final String? commentId = ytStr(
      ytMap(
        ytMap(payload['commentEntityPayload'])?['properties'],
      )?['commentId'],
    );
    if (commentId != null && commentId.isNotEmpty) {
      keyById[commentId] = e.key;
    }
    final Map<String, Object?>? pinnedState = ytMap(
      payload['commentPinnedStateEntityPayload'],
    );
    if (pinnedState != null && ytBool(pinnedState['isPinned'])) {
      final String? pinnedId =
          ytStr(pinnedState['commentId']) ??
          _extractEntityKeyCommentId(e.key) ??
          _extractEntityKeyCommentId(ytStr(pinnedState['key']));
      if (pinnedId != null && pinnedId.isNotEmpty) {
        pinnedIds.add(pinnedId);
      }
    }
    syncEntity ??= ytMap(payload['timedMarkersListSyncEntity']);
  }
  if (syncEntity == null) return const <YoutubeComment>[];

  final List<YoutubeComment> out = <YoutubeComment>[];
  final Set<String> seenIds = <String>{};
  for (final Object? rawSection in ytList(
    ytMap(syncEntity['timedListData'])?['sections'],
  )) {
    final Map<String, Object?>? section = ytMap(rawSection);
    if (section == null) continue;
    for (final Object? rawItem in ytList(section['timedSyncDataList'])) {
      final Map<String, Object?>? item = ytMap(rawItem);
      if (item == null) continue;
      final String? syncId = ytStr(item['syncItemId']);
      if (syncId == null ||
          syncId.isEmpty ||
          syncId == _kTimedWelcomeSyncId ||
          syncId == _kTimedEndSyncId) {
        continue;
      }
      final int? atMs = ytInt(item['videoTimeMs']);
      if (atMs == null || atMs < 0) continue;
      if (maxDurationMs != null && maxDurationMs > 0 && atMs > maxDurationMs) {
        continue;
      }
      final String? key = keyById[syncId];
      if (key == null) continue;
      final YoutubeComment? parsed = _parseModernComment(
        <String, Object?>{'commentKey': key},
        mutations,
        repliesRenderer: null,
        ownVideoId: ownVideoId,
        maxDurationMs: maxDurationMs,
      );
      if (parsed != null && seenIds.add(parsed.id)) {
        out.add(
          parsed.copyWith(
            timedAtMs: atMs,
            isPinned: parsed.isPinned || pinnedIds.contains(parsed.id),
          ),
        );
      }
    }
  }
  return out;
}

/// Extracts the `commentId` stored in protobuf field 2 (wire tag `0x12`) of a
/// URL-encoded base64 YouTube entity key (e.g.
/// `commentPinnedStateEntityPayload` in `SORT_BY_TIMED`).
String? _extractEntityKeyCommentId(String? entityKey) {
  if (entityKey == null || entityKey.isEmpty) return null;
  try {
    final String unescaped = Uri.decodeComponent(entityKey);
    final String normalized = base64.normalize(
      unescaped.replaceAll('-', '+').replaceAll('_', '/'),
    );
    final List<int> bytes = base64.decode(normalized);
    if (bytes.length < 3 || bytes[0] != 0x12) return null;
    int offset = 1;
    int length = 0;
    int shift = 0;
    while (offset < bytes.length) {
      final int b = bytes[offset++];
      length |= (b & 0x7F) << shift;
      if ((b & 0x80) == 0) break;
      shift += 7;
      if (shift > 28) return null;
    }
    if (length <= 0 || offset + length > bytes.length) return null;
    return utf8.decode(bytes.sublist(offset, offset + length));
  } catch (_) {
    return null;
  }
}

Map<String, Map<String, Object?>> _commentMutations(Map<String, Object?> json) {
  final List<Object?> rawMutations = ytList(
    ytMap(ytMap(json['frameworkUpdates'])?['entityBatchUpdate'])?['mutations'],
  );
  if (rawMutations.isEmpty) return const <String, Map<String, Object?>>{};
  final Map<String, Map<String, Object?>> map =
      <String, Map<String, Object?>>{};
  for (final Object? raw in rawMutations) {
    final Map<String, Object?>? m = ytMap(raw);
    if (m == null) continue;
    final String? key = ytStr(m['entityKey']);
    final Map<String, Object?>? payload = ytMap(m['payload']);
    if (key != null && key.isNotEmpty && payload != null) {
      map[key] = payload;
    }
  }
  return map;
}

List<Object?> _continuationItems(Map<String, Object?> json) {
  final List<Object?> items = <Object?>[];
  for (final Object? raw in ytList(json['onResponseReceivedEndpoints'])) {
    final Map<String, Object?>? endpoint = ytMap(raw);
    if (endpoint == null) continue;
    final Map<String, Object?>? command =
        ytMap(endpoint['reloadContinuationItemsCommand']) ??
        ytMap(endpoint['appendContinuationItemsAction']);
    if (command == null) continue;
    items.addAll(ytList(command['continuationItems']));
  }
  return items;
}

YoutubeComment? _parseThreadComment(
  Map<String, Object?> thread,
  Map<String, Map<String, Object?>> mutations, {
  String? ownVideoId,
  int? maxDurationMs,
}) {
  final Map<String, Object?>? rawView = ytMap(thread['commentViewModel']);
  final Map<String, Object?>? model = rawView == null
      ? null
      : (ytMap(rawView['commentViewModel']) ?? rawView);
  final Map<String, Object?>? repliesRenderer = ytMap(
    ytMap(thread['replies'])?['commentRepliesRenderer'],
  );
  YoutubeComment? comment;
  if (model != null) {
    comment = _parseModernComment(
      model,
      mutations,
      repliesRenderer: repliesRenderer,
      ownVideoId: ownVideoId,
      maxDurationMs: maxDurationMs,
    );
  }
  if (comment == null) {
    final Map<String, Object?>? legacy = ytMap(
      ytMap(thread['comment'])?['commentRenderer'],
    );
    if (legacy != null) {
      comment = _parseLegacyComment(
        legacy,
        repliesRenderer: repliesRenderer,
        maxDurationMs: maxDurationMs,
      );
    }
  }
  if (comment == null) return null;
  if (ytStr(thread['renderingPriority']) == _kPinnedRenderingPriority &&
      !comment.isPinned) {
    return comment.copyWith(isPinned: true);
  }
  return comment;
}

YoutubeComment? _parseModernComment(
  Map<String, Object?> viewModel,
  Map<String, Map<String, Object?>> mutations, {
  required Map<String, Object?>? repliesRenderer,
  String? ownVideoId,
  int? maxDurationMs,
}) {
  final String? commentKey = ytStr(viewModel['commentKey']);
  if (commentKey == null) return null;
  final Map<String, Object?>? entity = ytMap(
    mutations[commentKey]?['commentEntityPayload'],
  );
  if (entity == null) return null;
  final Map<String, Object?>? properties = ytMap(entity['properties']);
  if (properties == null) return null;
  final Map<String, Object?>? author = ytMap(entity['author']);
  final Map<String, Object?>? toolbar = ytMap(entity['toolbar']);

  final String? id =
      ytStr(properties['commentId']) ?? ytStr(viewModel['commentId']);
  if (id == null || id.isEmpty) return null;

  final String? toolbarStateKey =
      ytStr(properties['toolbarStateKey']) ??
      ytStr(viewModel['toolbarStateKey']);
  final Map<String, Object?>? toolbarState = toolbarStateKey == null
      ? null
      : ytMap(
          mutations[toolbarStateKey]?['engagementToolbarStateEntityPayload'],
        );

  final Map<String, Object?>? contentMap = ytMap(properties['content']);
  final String text =
      ytStr(contentMap?['content']) ?? ytPlainText(properties['content']);

  final List<YoutubeCommentTimestamp> timestamps = _mergeTimestamps(
    text,
    contentMap,
    ownVideoId: ownVideoId,
    maxDurationMs: maxDurationMs,
  );

  final String rawAvatar =
      ytStr(author?['avatarThumbnailUrl']) ??
      ytBestThumbnailUrl(ytMap(ytMap(entity['avatar'])?['image'])) ??
      ytBestThumbnailUrl(ytMap(ytMap(author?['avatar'])?['image'])) ??
      '';
  final String avatarUrl = ytNormalizeImageUrl(rawAvatar);

  final String authorChannelId =
      ytStr(author?['channelId']) ??
      ytStr(
        ytMap(
          ytMap(author?['navigationEndpoint'])?['browseEndpoint'],
        )?['browseId'],
      ) ??
      '';

  final String likeCountText = _stringOrPlainText(
    toolbar?['likeCountNotliked'],
  );
  final int likeCount = _parseCompactCount(
    likeCountText.isEmpty ? (toolbar?['likeCountNotliked']) : likeCountText,
  );
  final int replyCount = _parseCompactCount(toolbar?['replyCount']);

  final String pinnedLabel =
      _stringOrPlainText(viewModel['pinnedText']).isNotEmpty
      ? _stringOrPlainText(viewModel['pinnedText'])
      : _stringOrPlainText(properties['pinnedText']);
  final bool isPinned = pinnedLabel.isNotEmpty;

  final String? heartState = ytStr(toolbarState?['heartState']);
  final bool isHearted =
      heartState != null && _kHeartedStates.contains(heartState);
  final String? rawCreatorThumb = ytStr(toolbar?['creatorThumbnailUrl']);
  final String? heartCreatorAvatarUrl =
      rawCreatorThumb == null || rawCreatorThumb.trim().isEmpty
      ? null
      : ytNormalizeImageUrl(rawCreatorThumb);

  final String? repliesToken = _findReplyContinuation(repliesRenderer);

  return YoutubeComment(
    id: id,
    author: ytStr(author?['displayName']) ?? '',
    authorChannelId: authorChannelId,
    avatarUrl: avatarUrl,
    text: text,
    publishedTimeText: ytStr(properties['publishedTime']) ?? '',
    likeCountText: likeCountText,
    likeCount: likeCount,
    replyCount: replyCount,
    isPinned: isPinned,
    isAuthorChannelOwner: ytBool(author?['isCreator']),
    isHearted: isHearted,
    heartCreatorAvatarUrl: heartCreatorAvatarUrl,
    repliesContinuationToken: repliesToken,
    timestamps: timestamps,
  );
}

YoutubeComment? _parseLegacyComment(
  Map<String, Object?> renderer, {
  required Map<String, Object?>? repliesRenderer,
  int? maxDurationMs,
}) {
  final String? id = ytStr(renderer['commentId']);
  if (id == null || id.isEmpty) return null;
  final String text = ytPlainText(renderer['contentText']);
  final String authorChannelId =
      ytStr(
        ytMap(
          ytMap(renderer['authorEndpoint'])?['browseEndpoint'],
        )?['browseId'],
      ) ??
      '';
  final String avatarUrl =
      ytBestThumbnailUrl(renderer['authorThumbnail']) ?? '';
  final String likeCountText = ytPlainText(renderer['voteCount']).trim();
  final int likeCount = _parseCompactCount(
    likeCountText.isEmpty ? renderer['voteCount'] : likeCountText,
  );
  final int replyCount = _parseCompactCount(renderer['replyCount']);
  final bool isPinned = renderer['pinnedCommentBadge'] != null;
  final bool isOwner =
      ytBool(renderer['authorIsChannelOwner']) ||
      renderer['authorCommentBadge'] != null;
  final Map<String, Object?>? creatorHeart = ytMap(
    ytFindFirstKey(renderer, 'creatorHeartRenderer'),
  );
  final bool isHearted = ytBool(creatorHeart?['isHearted']);
  final String? heartCreatorAvatarUrl = creatorHeart == null
      ? null
      : ytBestThumbnailUrl(creatorHeart['creatorThumbnail']);

  return YoutubeComment(
    id: id,
    author: ytPlainText(renderer['authorText']),
    authorChannelId: authorChannelId,
    avatarUrl: avatarUrl,
    text: text,
    publishedTimeText: ytPlainText(renderer['publishedTimeText']),
    likeCountText: likeCountText,
    likeCount: likeCount,
    replyCount: replyCount,
    isPinned: isPinned,
    isAuthorChannelOwner: isOwner,
    isHearted: isHearted,
    heartCreatorAvatarUrl: heartCreatorAvatarUrl,
    repliesContinuationToken: _findReplyContinuation(repliesRenderer),
    timestamps: extractYoutubeCommentTimestamps(
      text,
      maxDurationMs: maxDurationMs,
    ),
  );
}

List<YoutubeCommentTimestamp> _mergeTimestamps(
  String text,
  Map<String, Object?>? contentMap, {
  String? ownVideoId,
  int? maxDurationMs,
}) {
  final List<YoutubeCommentTimestamp> spans = <YoutubeCommentTimestamp>[];
  if (ownVideoId != null && ownVideoId.isNotEmpty && contentMap != null) {
    for (final Object? raw in ytList(contentMap['commandRuns'])) {
      final Map<String, Object?>? run = ytMap(raw);
      if (run == null) continue;
      final int? start = ytInt(run['startIndex']);
      final int? length = ytInt(run['length']);
      if (start == null || length == null || start < 0 || length <= 0) continue;
      final int end = start + length;
      if (end > text.length) continue;
      final Map<String, Object?>? watch = ytMap(
        ytMap(ytMap(run['onTap'])?['innertubeCommand'])?['watchEndpoint'],
      );
      if (watch == null) continue;
      if (ytStr(watch['videoId']) != ownVideoId) continue;
      final int? startSeconds =
          ytInt(watch['startTimeSeconds']) ??
          (ytBool(watch['continuePlayback']) ? 0 : null);
      if (startSeconds == null || startSeconds < 0) continue;
      final int offsetMs = startSeconds * 1000;
      if (maxDurationMs != null &&
          maxDurationMs > 0 &&
          offsetMs > maxDurationMs) {
        continue;
      }
      spans.add(
        YoutubeCommentTimestamp(
          start: start,
          end: end,
          offsetMs: offsetMs,
          label: text.substring(start, end),
        ),
      );
    }
  }
  final List<YoutubeCommentTimestamp> extracted =
      extractYoutubeCommentTimestamps(text, maxDurationMs: maxDurationMs);
  for (final YoutubeCommentTimestamp candidate in extracted) {
    final bool overlaps = spans.any(
      (YoutubeCommentTimestamp existing) =>
          candidate.start < existing.end && candidate.end > existing.start,
    );
    if (!overlaps) spans.add(candidate);
  }
  spans.sort((a, b) => a.start.compareTo(b.start));
  return spans;
}

String? _findReplyContinuation(Map<String, Object?>? repliesRenderer) {
  if (repliesRenderer == null) return null;
  for (final Object? raw in ytList(repliesRenderer['contents'])) {
    final Map<String, Object?>? cont = ytMap(
      ytMap(raw)?['continuationItemRenderer'],
    );
    if (cont == null) continue;
    final String? token = ytContinuationToken(cont);
    if (token != null && token.isNotEmpty) return token;
  }
  return null;
}

String _stringOrPlainText(Object? field) {
  if (field is String) return field.trim();
  return ytPlainText(field).trim();
}

int _parseCompactCount(Object? field) {
  if (field is int) return field < 0 ? 0 : field;
  if (field is num) return field < 0 ? 0 : field.toInt();
  final String raw = _stringOrPlainText(field);
  if (raw.isEmpty) return 0;
  final String compact = raw.replaceAll(' ', '').replaceAll('\u00A0', '');
  final int? exact = int.tryParse(compact.replaceAll(',', ''));
  if (exact != null) return exact < 0 ? 0 : exact;

  final RegExpMatch? m = RegExp(
    r'^(\d+(?:[.,]\d+)?)\s*([KMBkmb万億亿千]?)$',
  ).firstMatch(compact);
  if (m == null) return 0;
  final String numStr = m.group(1)!.replaceAll(',', '.');
  final double? base = double.tryParse(numStr);
  if (base == null) return 0;
  final String suffix = m.group(2)!.toUpperCase();
  final double mult = switch (suffix) {
    'K' || '千' => 1e3,
    '万' => 1e4,
    'M' => 1e6,
    '億' || '亿' => 1e8,
    'B' => 1e9,
    _ => 1,
  };
  return (base * mult).round();
}

/// Top-level decoders executed via `Isolate.run` (BUG-5411 safe).
YoutubeCommentPage decodeYoutubeCommentsPageWithOptions(
  ({String body, String? ownVideoId, int? maxDurationMs}) args,
) {
  final Object? decoded = jsonDecode(args.body);
  if (decoded is! Map) {
    throw const FormatException('youtube comments: not a JSON object');
  }
  return parseYoutubeCommentsPage(
    decoded.cast<String, Object?>(),
    ownVideoId: args.ownVideoId,
    maxDurationMs: args.maxDurationMs,
  );
}

YoutubeCommentPage decodeYoutubeCommentsPage(String body) =>
    decodeYoutubeCommentsPageWithOptions((
      body: body,
      ownVideoId: null,
      maxDurationMs: null,
    ));

YoutubeCommentPage decodeYoutubeCommentRepliesPageWithOptions(
  ({String body, String? ownVideoId, int? maxDurationMs}) args,
) {
  final Object? decoded = jsonDecode(args.body);
  if (decoded is! Map) {
    throw const FormatException('youtube replies: not a JSON object');
  }
  return parseYoutubeCommentRepliesPage(
    decoded.cast<String, Object?>(),
    ownVideoId: args.ownVideoId,
    maxDurationMs: args.maxDurationMs,
  );
}

YoutubeCommentPage decodeYoutubeCommentRepliesPage(String body) =>
    decodeYoutubeCommentRepliesPageWithOptions((
      body: body,
      ownVideoId: null,
      maxDurationMs: null,
    ));

List<YoutubeComment> decodeYoutubeTimedCommentsPageWithOptions(
  ({String body, String? ownVideoId, int? maxDurationMs}) args,
) {
  final Object? decoded = jsonDecode(args.body);
  if (decoded is! Map) {
    throw const FormatException('youtube timed comments: not a JSON object');
  }
  return parseYoutubeTimedCommentsPage(
    decoded.cast<String, Object?>(),
    ownVideoId: args.ownVideoId,
    maxDurationMs: args.maxDurationMs,
  );
}

List<YoutubeComment> decodeYoutubeTimedCommentsPage(String body) =>
    decodeYoutubeTimedCommentsPageWithOptions((
      body: body,
      ownVideoId: null,
      maxDurationMs: null,
    ));

/// HTTP client for fetching YouTube comments, replies, and native Timed lists.
///
/// Reuses a single [yt.YoutubeHttpClient] backed by `createAppHttpIoClient` and
/// optionally reads an already-validated `visitorData` from
/// [YoutubeVisitorIdentityCache] (without ever writing unvalidated data back to
/// the stream cache).
class YoutubeCommentsClient {
  YoutubeCommentsClient({
    this.hl = 'en',
    String? visitorData,
    YoutubeVisitorIdentityCache? visitorIdentityCache,
    @visibleForTesting http.Client? transport,
  }) : _visitorData =
           visitorData ?? cachedYoutubeVisitorData(cache: visitorIdentityCache),
       _http = createYoutubeInnertubeHttpClient(transport: transport);

  final String hl;
  final yt.YoutubeHttpClient _http;
  String? _visitorData;

  /// Updates the session `visitorData` sent on subsequent requests when
  /// [visitorData] is non-empty (e.g. propagated from a shared `/next` probe).
  void setVisitorData(String? visitorData) {
    if (visitorData != null && visitorData.isNotEmpty) {
      _visitorData = visitorData;
    }
  }

  /// Probes comments and live chat availability in a single `/next` request.
  Future<YoutubeWatchNextProbe> probe(String videoId) async {
    try {
      final String body =
          await postYoutubeInnertube(_http, 'next', <String, Object?>{
            'context': youtubeInnertubeWebContext(
              hl: hl,
              visitorData: _visitorData,
            ),
            'videoId': videoId,
          }, visitorData: _visitorData);
      final YoutubeWatchNextResolved resolved =
          await decodeYoutubeJsonOffMainIsolate(
            body,
            decodeYoutubeWatchNextProbe,
          );
      if (resolved.visitorData != null) {
        _visitorData = resolved.visitorData;
      }
      return resolved;
    } catch (e) {
      return YoutubeWatchNextFailed(e);
    }
  }

  /// Fetches a page of top-level comments for [continuation].
  Future<YoutubeCommentPage> fetchPage(
    String continuation, {
    String? ownVideoId,
    int? maxDurationMs,
  }) async {
    final String body =
        await postYoutubeInnertube(_http, 'next', <String, Object?>{
          'context': youtubeInnertubeWebContext(
            hl: hl,
            visitorData: _visitorData,
          ),
          'continuation': continuation,
        }, visitorData: _visitorData);
    final YoutubeCommentPage page = await decodeYoutubeJsonOffMainIsolate((
      body: body,
      ownVideoId: ownVideoId,
      maxDurationMs: maxDurationMs,
    ), decodeYoutubeCommentsPageWithOptions);
    if (page.visitorData != null) {
      _visitorData = page.visitorData;
    }
    return page;
  }

  /// Fetches a page of replies for [continuation].
  Future<YoutubeCommentPage> fetchReplies(
    String continuation, {
    String? ownVideoId,
    int? maxDurationMs,
  }) async {
    final String body =
        await postYoutubeInnertube(_http, 'next', <String, Object?>{
          'context': youtubeInnertubeWebContext(
            hl: hl,
            visitorData: _visitorData,
          ),
          'continuation': continuation,
        }, visitorData: _visitorData);
    final YoutubeCommentPage page = await decodeYoutubeJsonOffMainIsolate((
      body: body,
      ownVideoId: ownVideoId,
      maxDurationMs: maxDurationMs,
    ), decodeYoutubeCommentRepliesPageWithOptions);
    if (page.visitorData != null) {
      _visitorData = page.visitorData;
    }
    return page;
  }

  /// Fetches YouTube's native `SORT_BY_TIMED` comment list using the verified
  /// Innertube `IOS` client request shape.
  Future<List<YoutubeComment>> fetchTimedNative(
    String sectionContinuation, {
    String? ownVideoId,
    int? maxDurationMs,
  }) async {
    final String body = await postYoutubeInnertube(
      _http,
      'next',
      <String, Object?>{
        'context': youtubeInnertubeIosContext(
          hl: hl,
          visitorData: _visitorData,
        ),
        'continuation': sectionContinuation,
        'formData': const <String, Object?>{
          'commentsFilterFormData': <String, Object?>{
            'commentsFilter': <String, Object?>{'sortBy': 'SORT_BY_TIMED'},
          },
        },
      },
      visitorData: _visitorData,
      extraHeaders: const <String, String>{
        'user-agent': kYoutubeInnertubeIosUserAgent,
        'X-YouTube-Client-Name': kYoutubeInnertubeIosClientId,
        'X-YouTube-Client-Version': kYoutubeInnertubeIosClientVersion,
        'X-Goog-FieldMask': 'frameworkUpdates.entityBatchUpdate.mutations',
      },
    );
    return decodeYoutubeJsonOffMainIsolate((
      body: body,
      ownVideoId: ownVideoId,
      maxDurationMs: maxDurationMs,
    ), decodeYoutubeTimedCommentsPageWithOptions);
  }

  void close() => _http.close();
}

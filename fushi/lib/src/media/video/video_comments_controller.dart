import 'dart:async';
import 'dart:collection' show UnmodifiableListView, UnmodifiableSetView;

import 'package:flutter/foundation.dart';
import 'package:fushi_engine/media/video/youtube_comments.dart';
import 'package:fushi_engine/media/video/youtube_source_resolver.dart'
    show YoutubeVisitorIdentityCache;

/// Lifecycle state for the active comment sort list.
enum VideoCommentsStatus { idle, loading, ready, disabled, unavailable, failed }

/// Saved scroll offset / anchor comment for one sort tab in the current video.
typedef VideoCommentsScrollState = ({double offset, String? anchorCommentId});

/// Pagination and expansion state for one parent comment's replies.
@immutable
class VideoCommentRepliesState {
  const VideoCommentRepliesState({
    this.replies = const <YoutubeComment>[],
    this.nextContinuation,
    this.loading = false,
    this.failed = false,
    this.expanded = false,
  });

  final List<YoutubeComment> replies;
  final String? nextContinuation;
  final bool loading;
  final bool failed;
  final bool expanded;

  bool get hasMore => nextContinuation != null && nextContinuation!.isNotEmpty;

  VideoCommentRepliesState copyWith({
    List<YoutubeComment>? replies,
    Object? nextContinuation = _kUnset,
    bool? loading,
    bool? failed,
    bool? expanded,
  }) => VideoCommentRepliesState(
    replies: replies ?? this.replies,
    nextContinuation: nextContinuation == _kUnset
        ? this.nextContinuation
        : nextContinuation as String?,
    loading: loading ?? this.loading,
    failed: failed ?? this.failed,
    expanded: expanded ?? this.expanded,
  );
}

const Object _kUnset = Object();

class _SortBucket {
  final List<YoutubeComment> comments = <YoutubeComment>[];
  final Set<String> ids = <String>{};
  String? nextContinuation;
  bool loaded = false;
  bool loadingMore = false;
  bool failed = false;
  String? fallbackSourceContinuation;
  int fallbackExtraPagesUsed = 0;
  bool fallbackExhausted = false;

  void clear() {
    comments.clear();
    ids.clear();
    nextContinuation = null;
    loaded = false;
    loadingMore = false;
    failed = false;
    fallbackSourceContinuation = null;
    fallbackExtraPagesUsed = 0;
    fallbackExhausted = false;
  }
}

/// UI-decoupled session controller for YouTube comments.
///
/// Guarantees:
/// - **100% lazy**: zero network calls until [attachViewer] or [ensureLoaded];
/// - **Full per-video session memory**: preserves loaded lists per sort,
///   scroll/anchor positions per sort, `expandedReplyIds`, loaded reply pages,
///   `totalCountText`, `followVideo`, and `timedOrigin` until switching to a
///   different `videoId`;
/// - **Race-condition safety**: generation counters discard stale responses on
///   rapid sort changes, rapid Video A -> Video B switches, and `dispose()`.
class VideoCommentsController extends ChangeNotifier {
  VideoCommentsController({
    YoutubeCommentsClient? client,
    Future<YoutubeWatchNextProbe> Function(String videoId)? probe,
    Future<YoutubeCommentPage> Function(
      String continuation, {
      String? ownVideoId,
      int? maxDurationMs,
    })?
    fetchPage,
    Future<YoutubeCommentPage> Function(
      String continuation, {
      String? ownVideoId,
      int? maxDurationMs,
    })?
    fetchReplies,
    Future<List<YoutubeComment>> Function(
      String sectionContinuation, {
      String? ownVideoId,
      int? maxDurationMs,
    })?
    fetchTimedNative,
    String hl = 'en',
    YoutubeVisitorIdentityCache? visitorIdentityCache,
    this.maxTimedFallbackExtraPages = kYoutubeTimedFallbackMaxExtraPages,
  }) : assert(maxTimedFallbackExtraPages >= 0) {
    final bool hasCustomFetchDelegates =
        fetchPage != null || fetchReplies != null || fetchTimedNative != null;
    if (client != null) {
      _client = client;
      _ownsClient = false;
    } else if (!hasCustomFetchDelegates) {
      _client = YoutubeCommentsClient(
        hl: hl,
        visitorIdentityCache: visitorIdentityCache,
      );
      _ownsClient = true;
    } else {
      _client = null;
      _ownsClient = false;
    }
    _probe = probe ?? _client?.probe;
    _fetchPage = fetchPage ?? _client?.fetchPage;
    _fetchReplies = fetchReplies ?? _client?.fetchReplies;
    _fetchTimedNative = fetchTimedNative ?? _client?.fetchTimedNative;
  }

  late final YoutubeCommentsClient? _client;
  late final bool _ownsClient;
  late final Future<YoutubeWatchNextProbe> Function(String videoId)? _probe;
  late final Future<YoutubeCommentPage> Function(
    String continuation, {
    String? ownVideoId,
    int? maxDurationMs,
  })?
  _fetchPage;
  late final Future<YoutubeCommentPage> Function(
    String continuation, {
    String? ownVideoId,
    int? maxDurationMs,
  })?
  _fetchReplies;
  late final Future<List<YoutubeComment>> Function(
    String sectionContinuation, {
    String? ownVideoId,
    int? maxDurationMs,
  })?
  _fetchTimedNative;

  final int maxTimedFallbackExtraPages;

  String? _videoId;
  int? _videoDurationMs;
  int _viewers = 0;
  bool _disposed = false;

  int _videoGen = 0;
  int _listGen = 0;
  final Map<String, int> _replyGens = <String, int>{};

  YoutubeCommentSort _activeSort = YoutubeCommentSort.top;
  VideoCommentsStatus _status = VideoCommentsStatus.idle;
  String? _sectionContinuation;
  String? _totalCountText;
  String? _disabledMessage;
  bool _probed = false;
  bool _followVideo = true;
  YoutubeTimedCommentsOrigin? _timedOrigin;

  final Map<YoutubeCommentSort, String> _sortTokens =
      <YoutubeCommentSort, String>{};
  final Map<YoutubeCommentSort, _SortBucket> _buckets =
      <YoutubeCommentSort, _SortBucket>{
        YoutubeCommentSort.top: _SortBucket(),
        YoutubeCommentSort.newest: _SortBucket(),
        YoutubeCommentSort.timed: _SortBucket(),
      };
  final Map<YoutubeCommentSort, VideoCommentsScrollState> _scrollStates =
      <YoutubeCommentSort, VideoCommentsScrollState>{};
  final Set<String> _expandedReplyIds = <String>{};
  final Map<String, VideoCommentRepliesState> _repliesByCommentId =
      <String, VideoCommentRepliesState>{};

  String? get videoId => _videoId;
  int? get videoDurationMs => _videoDurationMs;
  YoutubeCommentSort get activeSort => _activeSort;
  VideoCommentsStatus get status => _status;
  String? get totalCountText => _totalCountText;
  String? get disabledMessage => _disabledMessage;
  bool get followVideo => _followVideo;
  YoutubeTimedCommentsOrigin? get timedOrigin => _timedOrigin;
  bool get timedFallbackExhausted =>
      _buckets[YoutubeCommentSort.timed]!.fallbackExhausted;

  /// True when the bounded Timed fallback hit its automatic page cap, yet
  /// YouTube still returned a continuation token that the user may fetch
  /// manually via `"Load more"`.
  bool get canLoadMoreTimedFallbackManually {
    final _SortBucket bucket = _buckets[YoutubeCommentSort.timed]!;
    return _activeSort == YoutubeCommentSort.timed &&
        _timedOrigin == YoutubeTimedCommentsOrigin.fallback &&
        bucket.fallbackSourceContinuation != null &&
        bucket.fallbackSourceContinuation!.isNotEmpty;
  }

  bool get hasMore {
    final _SortBucket bucket = _buckets[_activeSort]!;
    if (_activeSort == YoutubeCommentSort.timed &&
        _timedOrigin == YoutubeTimedCommentsOrigin.fallback) {
      return bucket.fallbackSourceContinuation != null &&
          !bucket.fallbackExhausted;
    }
    return bucket.nextContinuation != null &&
        bucket.nextContinuation!.isNotEmpty;
  }

  bool get loadingMore => _buckets[_activeSort]!.loadingMore;
  bool get active => _viewers > 0;

  Map<YoutubeCommentSort, String> get sortTokens =>
      Map<YoutubeCommentSort, String>.unmodifiable(_sortTokens);

  late final Set<String> expandedReplyIds = UnmodifiableSetView<String>(
    _expandedReplyIds,
  );

  List<YoutubeComment> get comments =>
      UnmodifiableListView<YoutubeComment>(_buckets[_activeSort]!.comments);

  VideoCommentsScrollState scrollStateFor(YoutubeCommentSort sort) =>
      _scrollStates[sort] ?? (offset: 0.0, anchorCommentId: null);

  void saveScrollState(
    YoutubeCommentSort sort, {
    required double offset,
    String? anchorCommentId,
  }) {
    _scrollStates[sort] = (
      offset: offset < 0 ? 0.0 : offset,
      anchorCommentId: anchorCommentId,
    );
  }

  VideoCommentRepliesState repliesStateFor(String commentId) =>
      _repliesByCommentId[commentId] ?? const VideoCommentRepliesState();

  /// Updates the active video. Switching to the same [videoId] preserves all
  /// session state; switching to a different [videoId] resets everything and
  /// cancels in-flight requests from the previous video.
  void setVideo(
    String? videoId, {
    YoutubeCommentsProbe? initialProbe,
    int? videoDurationMs,
    String? visitorData,
  }) {
    if (_disposed) return;
    if (visitorData != null && visitorData.isNotEmpty) {
      _client?.setVisitorData(visitorData);
    }
    if (videoId == _videoId) {
      if (videoDurationMs != null && videoDurationMs != _videoDurationMs) {
        _videoDurationMs = videoDurationMs;
        notifyListeners();
      }
      if (initialProbe != null && !_probed) {
        _applyProbe(initialProbe);
        if (_viewers > 0 &&
            _status == VideoCommentsStatus.idle &&
            _sectionContinuation != null) {
          unawaited(_loadSort(_activeSort));
        } else {
          notifyListeners();
        }
      }
      return;
    }

    _videoGen++;
    _listGen++;
    _replyGens.clear();
    _videoId = videoId;
    _videoDurationMs = videoDurationMs;
    _activeSort = YoutubeCommentSort.top;
    _status = VideoCommentsStatus.idle;
    _sectionContinuation = null;
    _totalCountText = null;
    _disabledMessage = null;
    _probed = false;
    _followVideo = true;
    _timedOrigin = null;
    _sortTokens.clear();
    _scrollStates.clear();
    _expandedReplyIds.clear();
    _repliesByCommentId.clear();
    for (final _SortBucket bucket in _buckets.values) {
      bucket.clear();
    }

    if (initialProbe != null) {
      _applyProbe(initialProbe);
    }
    notifyListeners();

    if (_viewers > 0 && _videoId != null) {
      unawaited(ensureLoaded());
    }
  }

  void attachViewer() {
    if (_disposed) return;
    _viewers++;
    if (_viewers == 1 && _videoId != null) {
      unawaited(ensureLoaded());
    }
  }

  void detachViewer() {
    if (_disposed || _viewers == 0) return;
    _viewers--;
  }

  void setFollowVideo(bool enabled) {
    if (_disposed || _followVideo == enabled) return;
    _followVideo = enabled;
    notifyListeners();
  }

  /// Lazily ensures the current video's active sort has been loaded.
  Future<void> ensureLoaded() async {
    if (_disposed || _videoId == null) return;
    if (_status == VideoCommentsStatus.disabled ||
        _status == VideoCommentsStatus.unavailable) {
      return;
    }
    final _SortBucket bucket = _buckets[_activeSort]!;
    if (bucket.loaded) {
      if (_status != VideoCommentsStatus.ready) {
        _status = VideoCommentsStatus.ready;
        notifyListeners();
      }
      return;
    }
    if (_status == VideoCommentsStatus.loading) return;
    await _loadSort(_activeSort);
  }

  /// Switches the active sort order, reusing cached pages when available.
  Future<void> setSort(YoutubeCommentSort sort) async {
    if (_disposed) return;
    if (sort == _activeSort &&
        (_buckets[sort]!.loaded || _status == VideoCommentsStatus.loading)) {
      return;
    }
    _activeSort = sort;
    _listGen++;
    final _SortBucket bucket = _buckets[sort]!;
    if (_status == VideoCommentsStatus.disabled ||
        _status == VideoCommentsStatus.unavailable) {
      notifyListeners();
      return;
    }
    if (bucket.loaded) {
      _status = VideoCommentsStatus.ready;
      notifyListeners();
      return;
    }
    if (bucket.failed) {
      _status = VideoCommentsStatus.failed;
      notifyListeners();
      return;
    }
    if (_videoId == null ||
        _viewers == 0 && !_probed && _status == VideoCommentsStatus.idle) {
      notifyListeners();
      return;
    }
    await _loadSort(sort);
  }

  /// Retries probing or loading the active sort after a failure.
  Future<void> retry() async {
    if (_disposed || _videoId == null) return;
    final _SortBucket bucket = _buckets[_activeSort]!;
    bucket.failed = false;
    bucket.loaded = false;
    bucket.loadingMore = false;
    await _loadSort(_activeSort);
  }

  /// Loads the next page for the active sort (bounded in Timed fallback mode).
  Future<void> loadMore() async {
    if (_disposed || _videoId == null) return;
    final _SortBucket bucket = _buckets[_activeSort]!;
    if (!bucket.loaded || bucket.loadingMore) return;
    if (_status != VideoCommentsStatus.ready) return;

    if (_activeSort == YoutubeCommentSort.timed &&
        _timedOrigin == YoutubeTimedCommentsOrigin.fallback) {
      await _loadMoreTimedFallback(bucket);
      return;
    }

    final String? token = bucket.nextContinuation;
    final fetchPage = _fetchPage;
    if (token == null || token.isEmpty || fetchPage == null) return;

    final int videoGen = _videoGen;
    final int listGen = _listGen;
    final String currentVideoId = _videoId!;
    bucket.loadingMore = true;
    notifyListeners();
    try {
      final YoutubeCommentPage page = await fetchPage(
        token,
        ownVideoId: currentVideoId,
        maxDurationMs: _videoDurationMs,
      );
      if (_disposed || videoGen != _videoGen || listGen != _listGen) return;
      _appendUnique(bucket, page.comments);
      bucket.nextContinuation = _nonEmptyOrNull(page.nextContinuation);
      _mergeHeaderMetadata(page);
    } catch (_) {
      if (_disposed || videoGen != _videoGen || listGen != _listGen) return;
      bucket.failed = true;
    } finally {
      if (!_disposed && videoGen == _videoGen && listGen == _listGen) {
        bucket.loadingMore = false;
        notifyListeners();
      }
    }
  }

  /// Expands or collapses a parent comment's replies, loading page 1 lazily on
  /// first expand.
  Future<void> toggleReplies(String commentId) async {
    if (_disposed) return;
    if (_expandedReplyIds.contains(commentId)) {
      _expandedReplyIds.remove(commentId);
      final VideoCommentRepliesState prev = repliesStateFor(commentId);
      _repliesByCommentId[commentId] = prev.copyWith(expanded: false);
      notifyListeners();
      return;
    }
    _expandedReplyIds.add(commentId);
    final VideoCommentRepliesState prev = repliesStateFor(commentId);
    _repliesByCommentId[commentId] = prev.copyWith(expanded: true);
    notifyListeners();
    if (prev.replies.isEmpty && !prev.loading) {
      await loadReplies(commentId);
    }
  }

  /// Loads the first page of replies for [commentId] if not already loaded.
  Future<void> loadReplies(String commentId) async {
    if (_disposed || _videoId == null) return;
    final fetchReplies = _fetchReplies;
    final YoutubeComment? parent = _findCommentById(commentId);
    final String? token = parent?.repliesContinuationToken;
    if (fetchReplies == null || token == null || token.isEmpty) return;

    final int videoGen = _videoGen;
    final int replyGen = (_replyGens[commentId] ?? 0) + 1;
    _replyGens[commentId] = replyGen;
    final String currentVideoId = _videoId!;
    _expandedReplyIds.add(commentId);
    _repliesByCommentId[commentId] = repliesStateFor(
      commentId,
    ).copyWith(loading: true, failed: false, expanded: true);
    notifyListeners();

    try {
      final YoutubeCommentPage page = await fetchReplies(
        token,
        ownVideoId: currentVideoId,
        maxDurationMs: _videoDurationMs,
      );
      if (_disposed ||
          videoGen != _videoGen ||
          _replyGens[commentId] != replyGen) {
        return;
      }
      _repliesByCommentId[commentId] = VideoCommentRepliesState(
        replies: _dedupeComments(page.comments),
        nextContinuation: _nonEmptyOrNull(page.nextContinuation),
        loading: false,
        failed: false,
        expanded: _expandedReplyIds.contains(commentId),
      );
    } catch (_) {
      if (_disposed ||
          videoGen != _videoGen ||
          _replyGens[commentId] != replyGen) {
        return;
      }
      _repliesByCommentId[commentId] = repliesStateFor(
        commentId,
      ).copyWith(loading: false, failed: true);
    } finally {
      if (!_disposed &&
          videoGen == _videoGen &&
          _replyGens[commentId] == replyGen) {
        notifyListeners();
      }
    }
  }

  /// Loads the next page of replies for [commentId].
  Future<void> loadMoreReplies(String commentId) async {
    if (_disposed || _videoId == null) return;
    final fetchReplies = _fetchReplies;
    final VideoCommentRepliesState current = repliesStateFor(commentId);
    final String? token = current.nextContinuation;
    if (fetchReplies == null ||
        current.loading ||
        token == null ||
        token.isEmpty) {
      return;
    }

    final int videoGen = _videoGen;
    final int replyGen = (_replyGens[commentId] ?? 0) + 1;
    _replyGens[commentId] = replyGen;
    final String currentVideoId = _videoId!;
    _repliesByCommentId[commentId] = current.copyWith(
      loading: true,
      failed: false,
    );
    notifyListeners();

    try {
      final YoutubeCommentPage page = await fetchReplies(
        token,
        ownVideoId: currentVideoId,
        maxDurationMs: _videoDurationMs,
      );
      if (_disposed ||
          videoGen != _videoGen ||
          _replyGens[commentId] != replyGen) {
        return;
      }
      final Set<String> seen = <String>{
        for (final YoutubeComment r in current.replies) r.id,
      };
      final List<YoutubeComment> merged = <YoutubeComment>[
        ...current.replies,
        for (final YoutubeComment r in page.comments)
          if (seen.add(r.id)) r,
      ];
      _repliesByCommentId[commentId] = VideoCommentRepliesState(
        replies: merged,
        nextContinuation: _nonEmptyOrNull(page.nextContinuation),
        loading: false,
        failed: false,
        expanded: _expandedReplyIds.contains(commentId),
      );
    } catch (_) {
      if (_disposed ||
          videoGen != _videoGen ||
          _replyGens[commentId] != replyGen) {
        return;
      }
      _repliesByCommentId[commentId] = repliesStateFor(
        commentId,
      ).copyWith(loading: false, failed: true);
    } finally {
      if (!_disposed &&
          videoGen == _videoGen &&
          _replyGens[commentId] == replyGen) {
        notifyListeners();
      }
    }
  }

  /// Pure `Follow the video` computation over the currently loaded Timed list.
  YoutubeTimedFollowState timedFollowStateFor(
    int positionMs, {
    bool latestFirst = true,
  }) => computeYoutubeTimedFollowState(
    _buckets[YoutubeCommentSort.timed]!.comments,
    positionMs,
    durationMs: _videoDurationMs,
    latestFirst: latestFirst,
  );

  void _applyProbe(YoutubeCommentsProbe probe) {
    _probed = true;
    switch (probe) {
      case YoutubeCommentsAvailable(
        :final String continuation,
        :final String? totalCountText,
        :final Map<YoutubeCommentSort, String> sortTokens,
      ):
        _sectionContinuation = continuation;
        if (totalCountText != null && totalCountText.isNotEmpty) {
          _totalCountText = totalCountText;
        }
        _sortTokens.addAll(sortTokens);
        _disabledMessage = null;
        _status = VideoCommentsStatus.idle;
      case YoutubeCommentsDisabled(:final String? message):
        _sectionContinuation = null;
        _disabledMessage = message;
        _status = VideoCommentsStatus.disabled;
      case YoutubeCommentsUnavailable():
        _sectionContinuation = null;
        _disabledMessage = null;
        _status = VideoCommentsStatus.unavailable;
    }
  }

  Future<void> _loadSort(YoutubeCommentSort sort) async {
    final int videoGen = _videoGen;
    final int listGen = ++_listGen;
    final String currentVideoId = _videoId!;
    final _SortBucket bucket = _buckets[sort]!;
    _status = VideoCommentsStatus.loading;
    bucket.failed = false;
    notifyListeners();

    if (!_probed) {
      final probe = _probe;
      if (probe == null) {
        if (!_disposed && videoGen == _videoGen && listGen == _listGen) {
          _status = VideoCommentsStatus.failed;
          bucket.failed = true;
          notifyListeners();
        }
        return;
      }
      final YoutubeWatchNextProbe result = await probe(currentVideoId);
      if (_disposed || videoGen != _videoGen || listGen != _listGen) return;
      switch (result) {
        case YoutubeWatchNextResolved(
          :final YoutubeCommentsProbe comments,
          :final String? visitorData,
        ):
          if (visitorData != null && visitorData.isNotEmpty) {
            _client?.setVisitorData(visitorData);
          }
          _applyProbe(comments);
          if (_status == VideoCommentsStatus.disabled ||
              _status == VideoCommentsStatus.unavailable) {
            notifyListeners();
            return;
          }
        case YoutubeWatchNextFailed():
          _status = VideoCommentsStatus.failed;
          bucket.failed = true;
          notifyListeners();
          return;
      }
    }

    if (sort == YoutubeCommentSort.timed) {
      await _loadTimed(bucket, currentVideoId, videoGen, listGen);
      return;
    }

    final String? token =
        _sortTokens[sort] ??
        (sort == YoutubeCommentSort.top ? _sectionContinuation : null);
    final fetchPage = _fetchPage;
    if (fetchPage == null) {
      if (!_disposed && videoGen == _videoGen && listGen == _listGen) {
        bucket.failed = true;
        _status = VideoCommentsStatus.failed;
        notifyListeners();
      }
      return;
    }
    if (token == null || token.isEmpty) {
      // Reserve global `VideoCommentsStatus.unavailable` for the `/next` probe;
      // a missing token on one sort must not lock switching back to other sorts.
      if (!_disposed && videoGen == _videoGen && listGen == _listGen) {
        bucket.clear();
        bucket.nextContinuation = null;
        bucket.loaded = true;
        bucket.failed = false;
        _status = VideoCommentsStatus.ready;
        notifyListeners();
      }
      return;
    }

    try {
      final YoutubeCommentPage page = await fetchPage(
        token,
        ownVideoId: currentVideoId,
        maxDurationMs: _videoDurationMs,
      );
      if (_disposed || videoGen != _videoGen || listGen != _listGen) return;
      bucket.clear();
      _appendUnique(bucket, page.comments);
      bucket.nextContinuation = _nonEmptyOrNull(page.nextContinuation);
      bucket.loaded = true;
      bucket.failed = false;
      _mergeHeaderMetadata(page);
      _status = VideoCommentsStatus.ready;
    } catch (_) {
      if (_disposed || videoGen != _videoGen || listGen != _listGen) return;
      bucket.failed = true;
      _status = VideoCommentsStatus.failed;
    }
    notifyListeners();
  }

  Future<void> _loadTimed(
    _SortBucket bucket,
    String currentVideoId,
    int videoGen,
    int listGen,
  ) async {
    final fetchPage = _fetchPage;
    final fetchTimedNative = _fetchTimedNative;

    // 1. WEB sort menu native Timed token (if ever exposed).
    final String? webTimedToken = _sortTokens[YoutubeCommentSort.timed];
    if (webTimedToken != null &&
        webTimedToken.isNotEmpty &&
        fetchPage != null) {
      try {
        final YoutubeCommentPage page = await fetchPage(
          webTimedToken,
          ownVideoId: currentVideoId,
          maxDurationMs: _videoDurationMs,
        );
        if (_disposed || videoGen != _videoGen || listGen != _listGen) return;
        if (page.comments.isNotEmpty) {
          bucket.clear();
          _appendUnique(bucket, page.comments);
          bucket.nextContinuation = _nonEmptyOrNull(page.nextContinuation);
          bucket.loaded = true;
          _timedOrigin = YoutubeTimedCommentsOrigin.native;
          _mergeHeaderMetadata(page);
          _status = VideoCommentsStatus.ready;
          notifyListeners();
          return;
        }
      } catch (_) {
        if (_disposed || videoGen != _videoGen || listGen != _listGen) return;
      }
    }

    // 2. Verified 2026 IOS `SORT_BY_TIMED` endpoint.
    final String? sectionToken = _sectionContinuation;
    if (sectionToken != null &&
        sectionToken.isNotEmpty &&
        fetchTimedNative != null) {
      try {
        final List<YoutubeComment> native = await fetchTimedNative(
          sectionToken,
          ownVideoId: currentVideoId,
          maxDurationMs: _videoDurationMs,
        );
        if (_disposed || videoGen != _videoGen || listGen != _listGen) return;
        if (native.isNotEmpty) {
          bucket.clear();
          _appendUnique(bucket, native);
          bucket.nextContinuation = null;
          bucket.loaded = true;
          _timedOrigin = YoutubeTimedCommentsOrigin.native;
          _status = VideoCommentsStatus.ready;
          notifyListeners();
          return;
        }
      } catch (_) {
        if (_disposed || videoGen != _videoGen || listGen != _listGen) return;
      }
    }

    // 3. Bounded client-side fallback: seed from already-loaded comments and
    //    fetch at most `maxTimedFallbackExtraPages` extra pages.
    bucket.clear();
    _timedOrigin = YoutubeTimedCommentsOrigin.fallback;
    for (final YoutubeCommentSort src in const <YoutubeCommentSort>[
      YoutubeCommentSort.top,
      YoutubeCommentSort.newest,
    ]) {
      final _SortBucket sourceBucket = _buckets[src]!;
      for (final YoutubeComment c in sourceBucket.comments) {
        if (c.effectiveTimedOffsetMs != null && bucket.ids.add(c.id)) {
          bucket.comments.add(c);
        }
      }
    }

    final _SortBucket topBucket = _buckets[YoutubeCommentSort.top]!;
    String? sourceCont = topBucket.loaded
        ? topBucket.nextContinuation
        : _sectionContinuation;
    int extraUsed = 0;
    if (fetchPage != null) {
      while (sourceCont != null &&
          sourceCont.isNotEmpty &&
          extraUsed < maxTimedFallbackExtraPages) {
        extraUsed++;
        YoutubeCommentPage page;
        try {
          page = await fetchPage(
            sourceCont,
            ownVideoId: currentVideoId,
            maxDurationMs: _videoDurationMs,
          );
        } catch (_) {
          if (_disposed || videoGen != _videoGen || listGen != _listGen) return;
          sourceCont = null;
          break;
        }
        if (_disposed || videoGen != _videoGen || listGen != _listGen) return;
        _mergeHeaderMetadata(page);
        final int before = bucket.comments.length;
        for (final YoutubeComment c in page.comments) {
          if (c.effectiveTimedOffsetMs != null && bucket.ids.add(c.id)) {
            bucket.comments.add(c);
          }
        }
        final String? nextCont = _nonEmptyOrNull(page.nextContinuation);
        if (page.comments.isEmpty ||
            nextCont == null ||
            nextCont == sourceCont ||
            (bucket.comments.length == before && page.comments.isEmpty)) {
          sourceCont = null;
          break;
        }
        sourceCont = nextCont;
      }
    }

    bucket.fallbackSourceContinuation = sourceCont;
    bucket.fallbackExtraPagesUsed = extraUsed;
    bucket.fallbackExhausted =
        sourceCont == null || extraUsed >= maxTimedFallbackExtraPages;
    bucket.nextContinuation = null;
    bucket.loaded = true;
    _status = VideoCommentsStatus.ready;
    notifyListeners();
  }

  Future<void> _loadMoreTimedFallback(_SortBucket bucket) async {
    final fetchPage = _fetchPage;
    String? sourceCont = bucket.fallbackSourceContinuation;
    if (fetchPage == null || sourceCont == null || sourceCont.isEmpty) {
      return;
    }

    final int videoGen = _videoGen;
    final int listGen = _listGen;
    final String currentVideoId = _videoId!;
    bucket.loadingMore = true;
    notifyListeners();

    int batchPages = 0;
    try {
      while (sourceCont != null &&
          sourceCont.isNotEmpty &&
          batchPages < maxTimedFallbackExtraPages) {
        batchPages++;
        bucket.fallbackExtraPagesUsed++;
        final YoutubeCommentPage page = await fetchPage(
          sourceCont,
          ownVideoId: currentVideoId,
          maxDurationMs: _videoDurationMs,
        );
        if (_disposed || videoGen != _videoGen || listGen != _listGen) return;
        _mergeHeaderMetadata(page);
        for (final YoutubeComment c in page.comments) {
          if (c.effectiveTimedOffsetMs != null && bucket.ids.add(c.id)) {
            bucket.comments.add(c);
          }
        }
        final String? nextCont = _nonEmptyOrNull(page.nextContinuation);
        if (page.comments.isEmpty ||
            nextCont == null ||
            nextCont == sourceCont) {
          sourceCont = null;
          break;
        }
        sourceCont = nextCont;
      }
      bucket.fallbackSourceContinuation = sourceCont;
      bucket.fallbackExhausted = sourceCont == null;
    } catch (_) {
      if (_disposed || videoGen != _videoGen || listGen != _listGen) return;
      bucket.failed = true;
    } finally {
      if (!_disposed && videoGen == _videoGen && listGen == _listGen) {
        bucket.loadingMore = false;
        notifyListeners();
      }
    }
  }

  void _mergeHeaderMetadata(YoutubeCommentPage page) {
    if (page.totalCountText != null && page.totalCountText!.isNotEmpty) {
      _totalCountText = page.totalCountText;
    }
    if (page.sortTokens.isNotEmpty) {
      _sortTokens.addAll(page.sortTokens);
    }
  }

  void _appendUnique(_SortBucket bucket, List<YoutubeComment> incoming) {
    for (final YoutubeComment c in incoming) {
      if (bucket.ids.add(c.id)) {
        bucket.comments.add(c);
      }
    }
  }

  List<YoutubeComment> _dedupeComments(List<YoutubeComment> incoming) {
    final Set<String> seen = <String>{};
    return <YoutubeComment>[
      for (final YoutubeComment c in incoming)
        if (seen.add(c.id)) c,
    ];
  }

  YoutubeComment? _findCommentById(String id) {
    final _SortBucket activeBucket = _buckets[_activeSort]!;
    for (final YoutubeComment c in activeBucket.comments) {
      if (c.id == id) return c;
    }
    for (final _SortBucket bucket in _buckets.values) {
      if (identical(bucket, activeBucket)) continue;
      for (final YoutubeComment c in bucket.comments) {
        if (c.id == id) return c;
      }
    }
    return null;
  }

  String? _nonEmptyOrNull(String? value) =>
      value == null || value.isEmpty ? null : value;

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _videoGen++;
    _listGen++;
    _replyGens.clear();
    if (_ownsClient) {
      _client?.close();
    }
    super.dispose();
  }
}

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/focus/fushi_focus_scroll.dart';
import 'package:fushi/src/media/video/subtitle_transcript_text.dart';
import 'package:fushi/src/media/video/video_comments_controller.dart';
import 'package:fushi/src/media/video/video_sidebar_gamepad_host.dart';
import 'package:fushi/src/media/video/video_sidebar_policy.dart';
import 'package:fushi/src/media/video/video_sidebar_style_theme.dart';
import 'package:fushi/src/media/video/video_subtitle_jump_panel.dart'
    show VideoSubtitleJumpPanel, formatCueTimestamp;
import 'package:fushi/src/utils/adaptive/adaptive_platform.dart';
import 'package:fushi/src/utils/components/fushi_motion_tokens.dart';
import 'package:fushi/src/utils/components/fushi_press_scale.dart';
import 'package:fushi/src/utils/components/fushi_staggered_entrance.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_buttons.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_chips.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_feedback.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_lists.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_toggles.dart';
import 'package:fushi/src/utils/components/glass/fushi_icon.dart';
import 'package:fushi/src/utils/fushi_icons.dart';
import 'package:fushi/src/utils/misc/platform_utils.dart'
    show HorizontalDragScrollable;
import 'package:fushi/src/utils/net/app_http_image.dart';
import 'package:fushi_engine/media/video/youtube_comments.dart';
import 'package:material_ui/material_ui.dart';

/// Character hit resolved inside a mounted YouTube comment or reply paragraph.
typedef CommentWordHit = ({
  YoutubeComment comment,
  int graphemeIndex,
  Rect charRect,
  Rect anchorRect,
});

/// Hit-test bridge used by the player's dictionary popup dismiss barrier and
/// hover lookup to resolve words or clickable timestamps in mounted comments.
class VideoCommentsHitTester {
  CommentWordHit? Function(Offset globalPos, {bool exactOnly})? _wordImpl;
  int? Function(Offset globalPos)? _timestampImpl;

  void bind({
    required CommentWordHit? Function(Offset globalPos, {bool exactOnly})
    hitWord,
    required int? Function(Offset globalPos) hitTimestamp,
  }) {
    _wordImpl = hitWord;
    _timestampImpl = hitTimestamp;
  }

  void unbind({
    required CommentWordHit? Function(Offset globalPos, {bool exactOnly})
    hitWord,
    required int? Function(Offset globalPos) hitTimestamp,
  }) {
    if (_wordImpl == hitWord) _wordImpl = null;
    if (_timestampImpl == hitTimestamp) _timestampImpl = null;
  }

  /// Resolves a word hit at [globalPos]. Always returns `null` when the point
  /// lands inside a clickable timestamp span.
  CommentWordHit? hitTest(Offset globalPos, {bool exactOnly = false}) =>
      _wordImpl?.call(globalPos, exactOnly: exactOnly);

  /// Resolves a clickable timestamp offset (milliseconds) at [globalPos],
  /// including both inline comment timestamps and the Timed waiting card's
  /// clickable next-timestamp link.
  int? hitTestTimestamp(Offset globalPos) => _timestampImpl?.call(globalPos);
}

/// Flow-Tube-inspired YouTube comments panel adapted to Fushi's Material,
/// Cupertino/Glass, and OLED themes (no hardcoded YouTube red, no `Oldest`
/// sort chip).
class VideoCommentsPanel extends StatefulWidget {
  const VideoCommentsPanel({
    super.key,
    required this.controller,
    required this.position,
    required this.onSeek,
    required this.onLookup,
    required this.colorScheme,
    required this.width,
    this.safeAreaInsets = EdgeInsets.zero,
    this.side = VideoSidebarSide.right,
    this.showInlineCount = true,
    this.onClose,
    this.hitTester,
    this.lookupHighlightOf,
    this.fontSize = 14,
    this.fontFamily,
    this.gamepadController,
    this.resolvedPalette,
    this.onCustomizeSidebar,
  });

  final VideoCommentsController controller;
  final ValueListenable<int?> position;
  final ValueChanged<int> onSeek;
  final void Function(YoutubeComment comment, int graphemeIndex, Rect charRect)
  onLookup;
  final ColorScheme colorScheme;
  final double width;
  final EdgeInsets safeAreaInsets;
  final VideoSidebarSide side;
  final ResolvedVideoSidebarPalette? resolvedPalette;
  final VoidCallback? onCustomizeSidebar;

  /// When `null` (hosted inside `VideoSidebarHost` or `VideoPortraitPane`),
  /// the panel omits the redundant large `"Comments"` header row to maximize
  /// reading height.
  final VoidCallback? onClose;

  /// Whether to show the compact total count at the right end of the sort bar
  /// when [onClose] is `null`. `VideoSidebarHost` already displays the count
  /// on the `Comments` tab and passes `false` to prevent duplicating it and
  /// clipping `Timed`.
  final bool showInlineCount;

  final VideoCommentsHitTester? hitTester;
  final SubtitleTranscriptHighlightRange? Function(YoutubeComment comment)?
  lookupHighlightOf;
  final double fontSize;
  final String? fontFamily;
  final VideoSidebarGamepadController? gamepadController;

  @override
  State<VideoCommentsPanel> createState() => _VideoCommentsPanelState();
}

typedef _MountedParagraphEntry = ({
  YoutubeComment comment,
  GlobalKey paragraphKey,
});

typedef _NavItem = ({
  String id,
  YoutubeComment comment,
  YoutubeComment? parentComment,
  bool isReply,
});

class _VideoCommentsPanelState extends State<VideoCommentsPanel> {
  final ScrollController _scroll = ScrollController();

  /// Only currently mounted comment/reply paragraphs are held here (pruned on
  /// dispose of each [_MountedCommentParagraph]).
  final Map<String, _MountedParagraphEntry> _mountedParagraphs =
      <String, _MountedParagraphEntry>{};
  final Map<String, GlobalKey> _rowKeys = <String, GlobalKey>{};
  final GlobalKey _nextTimestampCardKey = GlobalKey();
  int? _nextTimestampCardOffsetMs;

  YoutubeCommentSort _lastSort = YoutubeCommentSort.top;
  String? _lastVideoId;
  bool _viewerAttached = false;
  bool _userScrolledTimed = false;
  bool _loadingMoreTriggered = false;
  ({int reachedCount, int? nextOffsetMs, String? anchorId})? _lastTimedKey;

  int? _gamepadSelectedIndex;
  List<_NavItem> _navItems = const <_NavItem>[];
  VideoSidebarGamepadController? _attachedGamepadController;

  late final VideoSidebarGamepadDelegate _gamepadDelegate =
      VideoSidebarGamepadDelegate(
        onEnter: _onGamepadEnter,
        onExit: _onGamepadExit,
        onMove: _onGamepadMove,
        onPage: _onGamepadPage,
        onActivate: _onGamepadActivate,
        onSecondaryAction: _onGamepadSecondaryAction,
        onScrollBy: _onGamepadScrollBy,
        onSelectAtGlobalPosition: _onGamepadSelectAtGlobalPosition,
      );

  VideoSidebarGamepadController? get _effectiveGamepadController =>
      widget.gamepadController ?? VideoSidebarGamepadHost.maybeOf(context);

  @override
  void initState() {
    super.initState();
    _lastSort = widget.controller.activeSort;
    _lastVideoId = widget.controller.videoId;
    widget.controller.addListener(_onControllerChanged);
    widget.position.addListener(_onPositionChanged);
    _attachViewer();
    widget.hitTester?.bind(hitWord: _hitWord, hitTimestamp: _hitTimestamp);
    _restoreScrollFor(_lastSort);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final VideoSidebarGamepadController? next = _effectiveGamepadController;
    if (!identical(_attachedGamepadController, next)) {
      _attachedGamepadController?.detach(_gamepadDelegate);
      _attachedGamepadController = next;
      next?.attach(_gamepadDelegate);
    }
  }

  @override
  void didUpdateWidget(VideoCommentsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.gamepadController, widget.gamepadController)) {
      final VideoSidebarGamepadController? next = _effectiveGamepadController;
      if (!identical(_attachedGamepadController, next)) {
        _attachedGamepadController?.detach(_gamepadDelegate);
        _attachedGamepadController = next;
        next?.attach(_gamepadDelegate);
      }
    }
    if (!identical(oldWidget.position, widget.position)) {
      oldWidget.position.removeListener(_onPositionChanged);
      widget.position.addListener(_onPositionChanged);
      _lastTimedKey = null;
    }
    if (!identical(oldWidget.controller, widget.controller)) {
      _saveCurrentScroll(oldWidget.controller, oldWidget.controller.activeSort);
      oldWidget.controller.removeListener(_onControllerChanged);
      if (_viewerAttached) {
        _viewerAttached = false;
        oldWidget.controller.detachViewer();
      }
      _lastSort = widget.controller.activeSort;
      _lastVideoId = widget.controller.videoId;
      _lastTimedKey = null;
      _userScrolledTimed = false;
      _gamepadSelectedIndex = null;
      widget.controller.addListener(_onControllerChanged);
      _attachViewer();
      _restoreScrollFor(_lastSort);
    }
    if (!identical(oldWidget.hitTester, widget.hitTester)) {
      oldWidget.hitTester?.unbind(
        hitWord: _hitWord,
        hitTimestamp: _hitTimestamp,
      );
      widget.hitTester?.bind(hitWord: _hitWord, hitTimestamp: _hitTimestamp);
    }
  }

  @override
  void dispose() {
    _saveCurrentScroll(widget.controller, widget.controller.activeSort);
    _attachedGamepadController?.detach(_gamepadDelegate);
    _attachedGamepadController = null;
    widget.controller.removeListener(_onControllerChanged);
    widget.position.removeListener(_onPositionChanged);
    if (_viewerAttached) {
      _viewerAttached = false;
      widget.controller.detachViewer();
    }
    widget.hitTester?.unbind(hitWord: _hitWord, hitTimestamp: _hitTimestamp);
    _mountedParagraphs.clear();
    _rowKeys.clear();
    _scroll.dispose();
    super.dispose();
  }

  void _attachViewer() {
    if (_viewerAttached) return;
    _viewerAttached = true;
    widget.controller.attachViewer();
  }

  void _saveCurrentScroll(
    VideoCommentsController controller,
    YoutubeCommentSort sort,
  ) {
    if (!_scroll.hasClients) return;
    controller.saveScrollState(sort, offset: _scroll.offset);
  }

  void _restoreScrollFor(YoutubeCommentSort sort) {
    final double saved = widget.controller.scrollStateFor(sort).offset;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final ScrollPosition pos = _scroll.position;
      if (!pos.hasContentDimensions) return;
      final double clamped = saved.clamp(
        pos.minScrollExtent,
        pos.maxScrollExtent,
      );
      if ((pos.pixels - clamped).abs() > 0.5) {
        pos.jumpTo(clamped);
      }
    });
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final String? nextVideoId = widget.controller.videoId;
    final YoutubeCommentSort nextSort = widget.controller.activeSort;
    final bool videoChanged = nextVideoId != _lastVideoId;
    final bool sortChanged = nextSort != _lastSort;
    if (videoChanged || sortChanged) {
      _lastVideoId = nextVideoId;
      _lastSort = nextSort;
      _lastTimedKey = null;
      _userScrolledTimed = false;
      _gamepadSelectedIndex = null;
      _rowKeys.clear();
      _restoreScrollFor(nextSort);
    }
    if (!widget.controller.loadingMore) {
      _loadingMoreTriggered = false;
    }
    setState(() {});
  }

  void _onPositionChanged() {
    if (!mounted) return;
    if (widget.controller.activeSort != YoutubeCommentSort.timed ||
        !widget.controller.followVideo) {
      return;
    }
    final int posMs = widget.position.value ?? 0;
    final YoutubeTimedFollowState state = widget.controller.timedFollowStateFor(
      posMs,
    );
    final ({int reachedCount, int? nextOffsetMs, String? anchorId}) nextKey = (
      reachedCount: state.reachedCount,
      nextOffsetMs: state.nextTimedOffsetMs,
      anchorId: state.anchorCommentId,
    );
    if (nextKey == _lastTimedKey) return;
    final int? prevReached = _lastTimedKey?.reachedCount;
    _lastTimedKey = nextKey;
    setState(() {});
    if (!_userScrolledTimed &&
        prevReached != null &&
        nextKey.reachedCount > prevReached &&
        _scroll.hasClients &&
        _scroll.offset > 0) {
      _scroll.animateTo(
        0,
        duration: fushiMotionDuration(context, FushiMotion.short),
        curve: FushiMotion.enter,
      );
    }
  }

  void _selectSort(YoutubeCommentSort sort) {
    if (sort == widget.controller.activeSort) return;
    _saveCurrentScroll(widget.controller, widget.controller.activeSort);
    _userScrolledTimed = false;
    _lastTimedKey = null;
    unawaited(widget.controller.setSort(sort));
  }

  bool _onScrollNotification(ScrollNotification n) {
    if (n.metrics.axis != Axis.vertical) return false;
    final bool userDriven =
        (n is ScrollUpdateNotification && n.dragDetails != null) ||
        n is UserScrollNotification;
    if (userDriven) {
      if (widget.controller.activeSort == YoutubeCommentSort.timed &&
          widget.controller.followVideo) {
        _userScrolledTimed = n.metrics.pixels > 24;
      }
      widget.controller.saveScrollState(
        widget.controller.activeSort,
        offset: n.metrics.pixels,
      );
    }
    if (n.metrics.pixels >= n.metrics.maxScrollExtent - 300) {
      _maybeAutoLoadMore();
    }
    return false;
  }

  void _maybeAutoLoadMore() {
    final VideoCommentsController c = widget.controller;
    final bool isTimedFallback =
        c.activeSort == YoutubeCommentSort.timed &&
        c.timedOrigin == YoutubeTimedCommentsOrigin.fallback;
    if (isTimedFallback ||
        !c.hasMore ||
        c.loadingMore ||
        _loadingMoreTriggered) {
      return;
    }
    if (c.status != VideoCommentsStatus.ready) return;
    _loadingMoreTriggered = true;
    unawaited(c.loadMore());
  }

  void _registerParagraph(
    String keyId,
    YoutubeComment comment,
    GlobalKey paragraphKey,
  ) {
    _mountedParagraphs[keyId] = (comment: comment, paragraphKey: paragraphKey);
  }

  void _unregisterParagraph(String keyId, GlobalKey paragraphKey) {
    final _MountedParagraphEntry? existing = _mountedParagraphs[keyId];
    if (existing != null && identical(existing.paragraphKey, paragraphKey)) {
      _mountedParagraphs.remove(keyId);
    }
  }

  YoutubeCommentTimestamp? _timestampAtUtf16(
    YoutubeComment comment,
    int utf16Offset,
  ) {
    for (final YoutubeCommentTimestamp ts in comment.timestamps) {
      if (utf16Offset >= ts.start && utf16Offset < ts.end) return ts;
    }
    return null;
  }

  CommentWordHit? _hitWord(Offset globalPos, {bool exactOnly = false}) {
    for (final _MountedParagraphEntry entry in _mountedParagraphs.values) {
      final RenderObject? ro = entry.paragraphKey.currentContext
          ?.findRenderObject();
      if (ro is! RenderParagraph || !ro.attached || !ro.hasSize) continue;
      final Offset local = ro.globalToLocal(globalPos);
      if (!(Offset.zero & ro.size).contains(local)) continue;
      final SubtitleListCharHit? hit = subtitleListCharHitFromParagraph(
        ro,
        entry.comment.text,
        localPosition: local,
        globalPosition: globalPos,
        exactOnly: exactOnly,
      );
      if (hit == null) continue;
      final int? utf16Start = subtitleUtf16StartOfGrapheme(
        entry.comment.text,
        hit.graphemeIndex,
      );
      if (utf16Start != null &&
          _timestampAtUtf16(entry.comment, utf16Start) != null) {
        return null;
      }
      return (
        comment: entry.comment,
        graphemeIndex: hit.graphemeIndex,
        charRect: hit.charRect,
        anchorRect: hit.anchorRect,
      );
    }
    return null;
  }

  int? _hitTimestamp(Offset globalPos) {
    final int? cardMs = _nextTimestampCardOffsetMs;
    if (cardMs != null) {
      final RenderObject? cardRo = _nextTimestampCardKey.currentContext
          ?.findRenderObject();
      if (cardRo is RenderBox && cardRo.attached && cardRo.hasSize) {
        final Offset local = cardRo.globalToLocal(globalPos);
        if ((Offset.zero & cardRo.size).contains(local)) {
          return cardMs;
        }
      }
    }
    for (final _MountedParagraphEntry entry in _mountedParagraphs.values) {
      if (entry.comment.timestamps.isEmpty) continue;
      final RenderObject? ro = entry.paragraphKey.currentContext
          ?.findRenderObject();
      if (ro is! RenderParagraph || !ro.attached || !ro.hasSize) continue;
      final Offset local = ro.globalToLocal(globalPos);
      if (!(Offset.zero & ro.size).contains(local)) continue;
      final SubtitleListCharHit? hit = subtitleListCharHitFromParagraph(
        ro,
        entry.comment.text,
        localPosition: local,
        globalPosition: globalPos,
        exactOnly: true,
      );
      if (hit == null) continue;
      final int? utf16Start = subtitleUtf16StartOfGrapheme(
        entry.comment.text,
        hit.graphemeIndex,
      );
      if (utf16Start == null) continue;
      final YoutubeCommentTimestamp? ts = _timestampAtUtf16(
        entry.comment,
        utf16Start,
      );
      if (ts != null) return ts.offsetMs;
    }
    return null;
  }

  // ── Gamepad / D-pad navigation (never steals desktop video focus) ──

  void _onGamepadEnter() {
    if (!mounted || _navItems.isEmpty) return;
    setState(() => _gamepadSelectedIndex = 0);
    _revealNavIndex(0);
  }

  void _onGamepadExit() {
    if (!mounted || _gamepadSelectedIndex == null) return;
    setState(() => _gamepadSelectedIndex = null);
  }

  bool _onGamepadSelectAtGlobalPosition(Offset globalPos) {
    if (!mounted || _navItems.isEmpty) return false;
    final int? hit = hitTestVideoSidebarRowIndex(
      owner: this,
      globalPos: globalPos,
      viewId: View.maybeOf(context)?.viewId,
    );
    if (hit == null || hit < 0 || hit >= _navItems.length) return false;
    if (_gamepadSelectedIndex == hit) return false;
    setState(() => _gamepadSelectedIndex = hit);
    return true;
  }

  bool _onGamepadMove(int delta) {
    if (!mounted || _navItems.isEmpty) return false;
    final int current = _gamepadSelectedIndex ?? 0;
    final int next = (current + delta).clamp(0, _navItems.length - 1);
    setState(() => _gamepadSelectedIndex = next);
    _revealNavIndex(next);
    return true;
  }

  bool _onGamepadPage(int delta) => _onGamepadMove(delta.sign * 5);

  bool _onGamepadActivate() {
    if (!mounted || _navItems.isEmpty) return false;
    final int idx = (_gamepadSelectedIndex ?? 0).clamp(0, _navItems.length - 1);
    final _NavItem item = _navItems[idx];
    final YoutubeComment c = item.comment;
    if (!item.isReply &&
        ((c.repliesContinuationToken?.isNotEmpty ?? false) ||
            widget.controller.repliesStateFor(c.id).replies.isNotEmpty)) {
      unawaited(widget.controller.toggleReplies(c.id));
      return true;
    }
    final int? tsMs = c.timestamps.isNotEmpty
        ? c.timestamps.first.offsetMs
        : c.effectiveTimedOffsetMs;
    if (tsMs != null) {
      widget.onSeek(tsMs);
      return true;
    }
    return _onGamepadSecondaryAction();
  }

  bool _onGamepadSecondaryAction() {
    if (!mounted || _navItems.isEmpty) return false;
    final int idx = (_gamepadSelectedIndex ?? 0).clamp(0, _navItems.length - 1);
    final _NavItem item = _navItems[idx];
    final YoutubeComment c = item.comment;
    if (c.text.trim().isEmpty) return false;
    final _MountedParagraphEntry? mountedEntry = _mountedParagraphs[item.id];
    final RenderObject? ro = mountedEntry?.paragraphKey.currentContext
        ?.findRenderObject();
    final Rect anchor = ro is RenderBox && ro.attached && ro.hasSize
        ? ro.localToGlobal(Offset.zero) & ro.size
        : const Rect.fromLTWH(0, 0, 1, 1);
    final List<String> chars = c.text.characters.toList();
    final int firstGrapheme = chars.indexWhere(
      (String ch) => ch.trim().isNotEmpty,
    );
    widget.onLookup(c, firstGrapheme >= 0 ? firstGrapheme : 0, anchor);
    return true;
  }

  bool _onGamepadScrollBy(double dy) {
    if (!mounted || !_scroll.hasClients) return false;
    final ScrollPosition p = _scroll.position;
    if (!p.hasContentDimensions) return false;
    final double next = (p.pixels + dy).clamp(
      p.minScrollExtent,
      p.maxScrollExtent,
    );
    if (next == p.pixels) return false;
    if (widget.controller.activeSort == YoutubeCommentSort.timed &&
        widget.controller.followVideo) {
      _userScrolledTimed = next > 24;
    }
    p.jumpTo(next);
    widget.controller.saveScrollState(
      widget.controller.activeSort,
      offset: next,
    );
    return true;
  }

  void _revealNavIndex(int index) {
    if (index < 0 || index >= _navItems.length) return;
    final String id = _navItems[index].id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final BuildContext? ctx = _rowKeys[id]?.currentContext;
      if (ctx != null) {
        FushiFocusScroll.ensureVisible(
          ctx,
          duration: fushiMotionDuration(context, FushiMotion.short),
          alignment: 0.4,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = widget.colorScheme;
    final VideoCommentsController c = widget.controller;
    final bool isTimed = c.activeSort == YoutubeCommentSort.timed;
    final bool showTimedFollow = isTimed && c.followVideo;
    final YoutubeTimedFollowState? followState = showTimedFollow
        ? c.timedFollowStateFor(widget.position.value ?? 0)
        : null;
    if (followState != null) {
      _lastTimedKey = (
        reachedCount: followState.reachedCount,
        nextOffsetMs: followState.nextTimedOffsetMs,
        anchorId: followState.anchorCommentId,
      );
    }
    _nextTimestampCardOffsetMs =
        (followState != null && followState.waitingForFirst)
        ? followState.nextTimedOffsetMs
        : null;

    final ResolvedVideoSidebarPalette? palette = widget.resolvedPalette;
    final bool hasCustomPalette = palette != null && !palette.isFollowTheme;
    final ColorScheme effectiveCs = hasCustomPalette
        ? palette.harmonizedColorScheme
        : cs;
    final Color surface = hasCustomPalette
        ? palette.surfaceColor
        : VideoSubtitleJumpPanel.columnSurfaceColor(context, colorScheme: cs);

    final Widget panel = Material(
      type: MaterialType.transparency,
      child: Container(
        key: const ValueKey<String>('video-comments-panel'),
        width: widget.width + widget.safeAreaInsets.horizontal,
        padding: EdgeInsets.only(
          top: widget.safeAreaInsets.top,
          left: widget.safeAreaInsets.left,
          right: widget.safeAreaInsets.right,
        ),
        color: surface,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (widget.onClose != null) ...<Widget>[
              GestureDetector(
                behavior: HitTestBehavior.translucent,
                onLongPress: widget.onCustomizeSidebar,
                child: _buildStandaloneHeader(context, effectiveCs, c),
              ),
              FushiDividerControl(
                height: 1,
                color: hasCustomPalette ? palette.dividerColor : null,
              ),
            ],
            _buildSortBar(context, effectiveCs, c),
            if (isTimed &&
                c.status != VideoCommentsStatus.disabled &&
                c.status != VideoCommentsStatus.unavailable)
              _buildFollowVideoRow(effectiveCs, c),
            FushiDividerControl(
              height: 1,
              color: hasCustomPalette ? palette.dividerColor : null,
            ),
            Expanded(child: _buildBody(context, effectiveCs, c, followState)),
          ],
        ),
      ),
    );
    if (!hasCustomPalette) return panel;
    return Theme(
      data: Theme.of(context).copyWith(colorScheme: effectiveCs),
      child: panel,
    );
  }

  Widget _buildStandaloneHeader(
    BuildContext context,
    ColorScheme cs,
    VideoCommentsController c,
  ) {
    final String? count = c.totalCountText;
    final bool isLeft = widget.side == VideoSidebarSide.left;
    final Widget titleGroup = Expanded(
      child: Row(
        children: <Widget>[
          Flexible(
            child: Text(
              t.video_comments_title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: cs.onSurface,
                fontSize: widget.fontSize + 1,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (count != null && count.isNotEmpty) ...<Widget>[
            const SizedBox(width: 6),
            Text(
              count,
              style: TextStyle(
                color: cs.onSurfaceVariant,
                fontSize: widget.fontSize - 1,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ],
        ],
      ),
    );
    final Widget closeButton = isGlassDesign(context)
        ? FushiTextButton(
            key: const ValueKey<String>('video-comments-close'),
            onPressed: widget.onClose,
            child: Text(t.video_live_chat_done),
          )
        : FushiIconButtonControl(
            key: const ValueKey<String>('video-comments-close'),
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            icon: FushiIcon(FushiIcons.close, size: widget.fontSize + 4),
            color: cs.onSurfaceVariant,
            onPressed: widget.onClose,
          );
    return Padding(
      padding: EdgeInsets.only(
        left: isLeft ? 4 : 16,
        right: isLeft ? 16 : 4,
        top: 4,
        bottom: 4,
      ),
      child: Row(
        children: isLeft
            ? <Widget>[closeButton, const SizedBox(width: 4), titleGroup]
            : <Widget>[titleGroup, closeButton],
      ),
    );
  }

  /// Compact sort bar (only `Top`, `Newest`, `Timed` — never `Oldest`).
  /// When embedded inside `VideoPortraitPane` (`onClose == null` and
  /// [VideoCommentsPanel.showInlineCount] is `true`), also shows the compact
  /// comment count inline so no redundant `"Comments"` header wastes vertical
  /// space. When hosted in `VideoSidebarHost`, the tab already carries the
  /// count so [VideoCommentsPanel.showInlineCount] is `false`.
  Widget _buildSortBar(
    BuildContext context,
    ColorScheme cs,
    VideoCommentsController c,
  ) {
    final String? inlineCount =
        widget.showInlineCount &&
            widget.onClose == null &&
            c.totalCountText != null &&
            c.totalCountText!.isNotEmpty
        ? c.totalCountText
        : null;
    final List<({YoutubeCommentSort sort, String label})> chips =
        <({YoutubeCommentSort sort, String label})>[
          (sort: YoutubeCommentSort.top, label: t.video_comments_sort_top),
          (
            sort: YoutubeCommentSort.newest,
            label: t.video_comments_sort_newest,
          ),
          (sort: YoutubeCommentSort.timed, label: t.video_comments_sort_timed),
        ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Row(
        children: <Widget>[
          Expanded(
            child: HorizontalDragScrollable(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    for (int i = 0; i < chips.length; i++) ...<Widget>[
                      if (i > 0) const SizedBox(width: 6),
                      FushiChoiceChip(
                        key: ValueKey<String>(
                          'video-comments-sort-${chips[i].sort.name}',
                        ),
                        label: Text(
                          chips[i].label,
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: (widget.fontSize - 1).clamp(11.0, 14.0),
                          ),
                        ),
                        selected: c.activeSort == chips[i].sort,
                        showCheckmark: false,
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        onSelected: (bool _) => _selectSort(chips[i].sort),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          if (inlineCount != null) ...<Widget>[
            const SizedBox(width: 8),
            Text(
              inlineCount,
              key: const ValueKey<String>('video-comments-count'),
              style: TextStyle(
                color: cs.onSurfaceVariant,
                fontSize: (widget.fontSize - 1.5).clamp(11.0, 13.0),
                fontWeight: FontWeight.w500,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFollowVideoRow(ColorScheme cs, VideoCommentsController c) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 10, 4),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              t.video_comments_follow_video,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: cs.onSurface,
                fontSize: widget.fontSize,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          FushiSwitch(
            key: const ValueKey<String>('video-comments-follow-switch'),
            value: c.followVideo,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onChanged: (bool next) {
              _userScrolledTimed = false;
              _lastTimedKey = null;
              c.setFollowVideo(next);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    ColorScheme cs,
    VideoCommentsController c,
    YoutubeTimedFollowState? followState,
  ) {
    final VideoCommentsStatus status = c.status;
    final bool isTimed = c.activeSort == YoutubeCommentSort.timed;
    final bool isTimedFallback =
        isTimed && c.timedOrigin == YoutubeTimedCommentsOrigin.fallback;

    if (status == VideoCommentsStatus.disabled) {
      return _buildNotice(
        cs,
        icon: FushiIcons.danmakuOff,
        text: (c.disabledMessage?.trim().isNotEmpty ?? false)
            ? c.disabledMessage!
            : t.video_comments_disabled,
      );
    }

    if (status == VideoCommentsStatus.loading ||
        status == VideoCommentsStatus.idle) {
      return _buildLoading(cs);
    }

    if (status == VideoCommentsStatus.failed && c.comments.isEmpty) {
      return _buildFailed(cs, onRetry: () => unawaited(c.retry()));
    }

    if (status == VideoCommentsStatus.unavailable && c.comments.isEmpty) {
      return _buildNotice(
        cs,
        icon: FushiIcons.danmakuOff,
        text: t.video_comments_empty,
      );
    }

    if (followState != null && followState.waitingForFirst) {
      _navItems = const <_NavItem>[];
      return ListView(
        controller: _scroll,
        padding: EdgeInsets.fromLTRB(
          12,
          10,
          12,
          16 + widget.safeAreaInsets.bottom,
        ),
        children: <Widget>[
          _buildTimedWaitingCard(cs, followState.nextTimedOffsetMs!),
          if (isTimedFallback &&
              c.canLoadMoreTimedFallbackManually) ...<Widget>[
            const SizedBox(height: 12),
            _buildTimedLoadMoreButton(cs, c),
          ],
        ],
      );
    }

    final List<YoutubeComment> displayed = followState != null
        ? followState.reached
        : c.comments;

    if (displayed.isEmpty) {
      _navItems = const <_NavItem>[];
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                isTimed ? t.video_comments_timed_empty : t.video_comments_empty,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: cs.onSurfaceVariant,
                  fontSize: widget.fontSize,
                ),
              ),
              if (isTimedFallback &&
                  c.canLoadMoreTimedFallbackManually) ...<Widget>[
                const SizedBox(height: 12),
                _buildTimedLoadMoreButton(cs, c),
              ],
            ],
          ),
        ),
      );
    }

    // Build flat navigation table for D-pad/GameSir traversal across parent
    // comments and currently expanded replies.
    final List<_NavItem> nav = <_NavItem>[];
    final Map<String, int> navIndexById = <String, int>{};
    for (final YoutubeComment parent in displayed) {
      navIndexById[parent.id] = nav.length;
      nav.add((
        id: parent.id,
        comment: parent,
        parentComment: null,
        isReply: false,
      ));
      final VideoCommentRepliesState rs = c.repliesStateFor(parent.id);
      if (rs.expanded) {
        for (final YoutubeComment reply in rs.replies) {
          final String replyNavId = '${parent.id}::${reply.id}';
          navIndexById[replyNavId] = nav.length;
          nav.add((
            id: replyNavId,
            comment: reply,
            parentComment: parent,
            isReply: true,
          ));
        }
      }
    }
    _navItems = nav;

    final bool showNextChip =
        followState != null && followState.nextTimedOffsetMs != null;
    final bool showFooter =
        c.loadingMore ||
        c.hasMore ||
        (isTimedFallback && c.canLoadMoreTimedFallbackManually);
    final int topExtra = showNextChip ? 1 : 0;
    final int itemCount = topExtra + displayed.length + (showFooter ? 1 : 0);

    return NotificationListener<ScrollNotification>(
      onNotification: _onScrollNotification,
      child: FushiEntranceScope(
        replayKey: '${c.videoId}:${c.activeSort.name}',
        child: ListView.builder(
          key: const ValueKey<String>('video-comments-list'),
          controller: _scroll,
          padding: EdgeInsets.fromLTRB(
            12,
            6,
            12,
            16 + widget.safeAreaInsets.bottom,
          ),
          itemCount: itemCount,
          itemBuilder: fushiStaggeredItemBuilder((BuildContext context, int i) {
            if (showNextChip && i == 0) {
              return _buildTimedNextChip(cs, followState.nextTimedOffsetMs!);
            }
            final int commentIdx = i - topExtra;
            if (commentIdx >= displayed.length) {
              return _buildFooter(cs, c, isTimedFallback: isTimedFallback);
            }
            final YoutubeComment comment = displayed[commentIdx];
            return _buildCommentThread(
              context,
              cs,
              c,
              comment,
              navIndexById: navIndexById,
            );
          }),
        ),
      ),
    );
  }

  Widget _buildTimedWaitingCard(ColorScheme cs, int nextOffsetMs) {
    final String timeStr = formatCueTimestamp(nextOffsetMs);
    const String sentinel = '\u0000';
    final String raw = t.video_comments_timed_next_card(time: sentinel);
    final int split = raw.indexOf(sentinel);
    final String before = split >= 0 ? raw.substring(0, split) : raw;
    final String after = split >= 0 ? raw.substring(split + 1) : '';

    return GestureDetector(
      key: const ValueKey<String>('video-comments-timed-waiting-card'),
      onTap: () => widget.onSeek(nextOffsetMs),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.45)),
        ),
        child: Text.rich(
          key: _nextTimestampCardKey,
          TextSpan(
            style: TextStyle(
              color: cs.onSurfaceVariant,
              fontSize: widget.fontSize - 0.5,
              height: 1.4,
            ),
            children: <InlineSpan>[
              TextSpan(text: before),
              TextSpan(
                text: timeStr,
                style: TextStyle(
                  color: cs.primary,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
              TextSpan(text: after),
            ],
          ),
          textAlign: TextAlign.center,
        ),
      ),
    );
  }

  Widget _buildTimedNextChip(ColorScheme cs, int nextOffsetMs) {
    final String timeStr = formatCueTimestamp(nextOffsetMs);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: FushiPressScale(
          child: InkWell(
            key: const ValueKey<String>('video-comments-timed-next-chip'),
            borderRadius: BorderRadius.circular(16),
            onTap: () => widget.onSeek(nextOffsetMs),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: ShapeDecoration(
                shape: StadiumBorder(
                  side: BorderSide(color: cs.primary.withValues(alpha: 0.45)),
                ),
                color: cs.primaryContainer.withValues(alpha: 0.4),
              ),
              child: Text(
                t.video_comments_timed_next_chip(time: timeStr),
                style: TextStyle(
                  color: cs.primary,
                  fontSize: widget.fontSize - 2,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFooter(
    ColorScheme cs,
    VideoCommentsController c, {
    required bool isTimedFallback,
  }) {
    if (c.loadingMore) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: FushiCircularProgressIndicator(strokeWidth: 2.2),
          ),
        ),
      );
    }
    if (isTimedFallback && c.canLoadMoreTimedFallbackManually) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(child: _buildTimedLoadMoreButton(cs, c)),
      );
    }
    if (c.hasMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: FushiTextButton(
            key: const ValueKey<String>('video-comments-load-more'),
            onPressed: () => unawaited(c.loadMore()),
            child: Text(t.video_comments_load_more),
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }

  Widget _buildTimedLoadMoreButton(ColorScheme cs, VideoCommentsController c) {
    return FushiTextButton(
      key: const ValueKey<String>('video-comments-timed-load-more'),
      onPressed: c.loadingMore ? null : () => unawaited(c.loadMore()),
      child: Text(
        t.video_comments_load_more,
        style: TextStyle(color: cs.primary),
      ),
    );
  }

  Widget _buildCommentThread(
    BuildContext context,
    ColorScheme cs,
    VideoCommentsController c,
    YoutubeComment comment, {
    required Map<String, int> navIndexById,
  }) {
    final VideoCommentRepliesState rs = c.repliesStateFor(comment.id);
    final bool hasReplies =
        (comment.repliesContinuationToken?.isNotEmpty ?? false) ||
        rs.replies.isNotEmpty;
    final int? parentNavIdx = navIndexById[comment.id];
    final bool parentGamepadSelected =
        parentNavIdx != null && parentNavIdx == _gamepadSelectedIndex;

    final List<Widget> threadChildren = <Widget>[
      _buildCommentCard(
        context,
        cs,
        comment,
        navId: comment.id,
        navIndex: parentNavIdx,
        avatarSize: 28,
        gamepadSelected: parentGamepadSelected,
        trailingMeta: hasReplies
            ? _buildRepliesToggleButton(cs, c, comment, rs)
            : null,
      ),
    ];

    if (rs.expanded) {
      final List<Widget> replyNodes = <Widget>[];
      for (final YoutubeComment reply in rs.replies) {
        final String replyNavId = '${comment.id}::${reply.id}';
        final int? replyNavIdx = navIndexById[replyNavId];
        replyNodes.add(
          _buildReplyConnectorItem(
            cs,
            isLast: false,
            child: _buildCommentCard(
              context,
              cs,
              reply,
              navId: replyNavId,
              navIndex: replyNavIdx,
              avatarSize: 22,
              gamepadSelected:
                  replyNavIdx != null && replyNavIdx == _gamepadSelectedIndex,
            ),
          ),
        );
      }

      Widget? tail;
      if (rs.loading) {
        tail = Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: <Widget>[
              const SizedBox(
                width: 16,
                height: 16,
                child: FushiCircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 8),
              Text(
                t.video_comments_loading,
                style: TextStyle(
                  color: cs.onSurfaceVariant,
                  fontSize: widget.fontSize - 2,
                ),
              ),
            ],
          ),
        );
      } else if (rs.failed) {
        tail = Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: <Widget>[
              Flexible(
                child: Text(
                  t.video_comments_failed,
                  style: TextStyle(
                    color: cs.onSurfaceVariant,
                    fontSize: widget.fontSize - 2,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              FushiTextButton(
                key: ValueKey<String>(
                  'video-comments-reply-retry-${comment.id}',
                ),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => unawaited(
                  rs.replies.isEmpty
                      ? c.loadReplies(comment.id)
                      : c.loadMoreReplies(comment.id),
                ),
                child: Text(t.retry),
              ),
            ],
          ),
        );
      } else if (rs.hasMore) {
        tail = Align(
          alignment: Alignment.centerLeft,
          child: FushiTextButton(
            key: ValueKey<String>(
              'video-comments-load-more-replies-${comment.id}',
            ),
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 30),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: () => unawaited(c.loadMoreReplies(comment.id)),
            child: Text(
              t.video_comments_load_more_replies,
              style: TextStyle(
                color: cs.primary,
                fontSize: widget.fontSize - 1.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        );
      }

      if (tail != null) {
        replyNodes.add(_buildReplyConnectorItem(cs, isLast: true, child: tail));
      } else if (replyNodes.isNotEmpty) {
        final YoutubeComment lastReply = rs.replies.last;
        final String lastNavId = '${comment.id}::${lastReply.id}';
        final int? lastNavIdx = navIndexById[lastNavId];
        replyNodes[replyNodes.length - 1] = _buildReplyConnectorItem(
          cs,
          isLast: true,
          child: _buildCommentCard(
            context,
            cs,
            lastReply,
            navId: lastNavId,
            navIndex: lastNavIdx,
            avatarSize: 22,
            gamepadSelected:
                lastNavIdx != null && lastNavIdx == _gamepadSelectedIndex,
          ),
        );
      }

      threadChildren.addAll(replyNodes);
    }

    return Padding(
      key: ValueKey<String>('video-comments-thread-${comment.id}'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: threadChildren,
      ),
    );
  }

  Widget _buildReplyConnectorItem(
    ColorScheme cs, {
    required bool isLast,
    required Widget child,
  }) {
    return CustomPaint(
      painter: _CommentReplyConnectorPainter(
        color: cs.outlineVariant.withValues(alpha: 0.72),
        spineX: 14,
        branchEndX: 28,
        branchY: 16,
        isLast: isLast,
      ),
      child: Padding(
        padding: const EdgeInsets.only(left: 32, top: 6),
        child: child,
      ),
    );
  }

  Widget _buildRepliesToggleButton(
    ColorScheme cs,
    VideoCommentsController c,
    YoutubeComment comment,
    VideoCommentRepliesState rs,
  ) {
    final String label = rs.expanded
        ? t.video_comments_hide_replies
        : (comment.replyCount == 1
              ? t.video_comments_view_replies_one
              : t.video_comments_view_replies_many(
                  count: math.max(1, comment.replyCount),
                ));
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Align(
        alignment: Alignment.centerLeft,
        child: FushiPressScale(
          child: InkWell(
            key: ValueKey<String>(
              'video-comments-toggle-replies-${comment.id}',
            ),
            borderRadius: BorderRadius.circular(14),
            onTap: () => unawaited(c.toggleReplies(comment.id)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  FushiIcon(
                    rs.expanded ? FushiIcons.expandLess : FushiIcons.expandMore,
                    size: 16,
                    color: cs.primary,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: TextStyle(
                      color: cs.primary,
                      fontSize: widget.fontSize - 1.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCommentCard(
    BuildContext context,
    ColorScheme cs,
    YoutubeComment comment, {
    required String navId,
    required int? navIndex,
    required double avatarSize,
    required bool gamepadSelected,
    Widget? trailingMeta,
  }) {
    final GlobalKey rowKey = _rowKeys.putIfAbsent(navId, GlobalKey.new);
    final TextStyle bodyStyle = TextStyle(
      color: cs.onSurface,
      fontSize: widget.fontSize,
      fontFamily: widget.fontFamily,
      height: 1.35,
    );
    final bool showLikes =
        comment.likeCountText.isNotEmpty || comment.likeCount > 0;
    final String likesLabel = comment.likeCountText.isNotEmpty
        ? comment.likeCountText
        : '${comment.likeCount}';

    final Widget card = DecoratedBox(
      key: rowKey,
      position: DecorationPosition.foreground,
      decoration: gamepadSelected
          ? BoxDecoration(
              border: Border.all(color: cs.primary, width: 2),
              borderRadius: BorderRadius.circular(10),
            )
          : const BoxDecoration(),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: _CommentAvatar(
              url: comment.avatarUrl,
              author: comment.author,
              size: avatarSize,
              colorScheme: cs,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _buildAuthorRow(cs, comment),
                if (comment.text.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 3),
                  _MountedCommentParagraph(
                    key: ValueKey<String>('video-comment-text-$navId'),
                    id: navId,
                    comment: comment,
                    onRegister: _registerParagraph,
                    onUnregister: _unregisterParagraph,
                    builder: (BuildContext _, GlobalKey paragraphKey) =>
                        SubtitleTranscriptText(
                          text: comment.text,
                          textKey: paragraphKey,
                          richSpan: _buildCommentRichSpan(
                            comment,
                            bodyStyle,
                            cs.primary,
                          ),
                          style: bodyStyle,
                          lookupHighlight: widget.lookupHighlightOf?.call(
                            comment,
                          ),
                          onInterceptTap: (int _, int utf16Offset) {
                            final YoutubeCommentTimestamp? ts =
                                _timestampAtUtf16(comment, utf16Offset);
                            if (ts == null) return false;
                            widget.onSeek(ts.offsetMs);
                            return true;
                          },
                          onLookup: (int graphemeIndex, Rect anchor) =>
                              widget.onLookup(comment, graphemeIndex, anchor),
                        ),
                  ),
                ],
                if (showLikes || comment.isHearted) ...<Widget>[
                  const SizedBox(height: 6),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      if (showLikes) ...<Widget>[
                        SizedBox(
                          width: 14,
                          height: 14,
                          child: CustomPaint(
                            key: ValueKey<String>('video-comment-thumb-$navId'),
                            painter: _CommentThumbUpPainter(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          likesLabel,
                          style: TextStyle(
                            color: cs.onSurfaceVariant,
                            fontSize: widget.fontSize - 2,
                            fontFeatures: const <FontFeature>[
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                      ],
                      if (showLikes && comment.isHearted)
                        const SizedBox(width: 12),
                      if (comment.isHearted)
                        _CreatorHeartBadge(
                          avatarUrl: comment.heartCreatorAvatarUrl,
                          authorFallback: comment.author,
                          colorScheme: cs,
                        ),
                    ],
                  ),
                ],
                if (trailingMeta != null) trailingMeta,
              ],
            ),
          ),
        ],
      ),
    );

    if (navIndex == null) return card;
    return MetaData(
      behavior: HitTestBehavior.translucent,
      metaData: VideoSidebarRowHitTag(owner: this, index: navIndex),
      child: card,
    );
  }

  Widget _buildAuthorRow(ColorScheme cs, YoutubeComment comment) {
    final TextStyle metaStyle = TextStyle(
      color: cs.onSurfaceVariant,
      fontSize: widget.fontSize - 2,
      fontWeight: FontWeight.w500,
    );
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 5,
      runSpacing: 2,
      children: <Widget>[
        if (comment.isAuthorChannelOwner)
          Container(
            key: ValueKey<String>('video-comment-owner-pill-${comment.id}'),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
            decoration: ShapeDecoration(
              shape: const StadiumBorder(),
              color: cs.secondaryContainer,
            ),
            child: Text(
              comment.author,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: cs.onSecondaryContainer,
                fontSize: widget.fontSize - 2,
                fontWeight: FontWeight.w600,
              ),
            ),
          )
        else
          Text(
            comment.author,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: metaStyle,
          ),
        if (comment.publishedTimeText.isNotEmpty)
          Text('· ${comment.publishedTimeText}', style: metaStyle),
        if (comment.isPinned)
          FushiTooltip(
            message: t.video_comments_pinned,
            child: FushiIcon(
              FushiIcons.pin,
              size: 13,
              color: cs.onSurfaceVariant,
            ),
          ),
      ],
    );
  }

  InlineSpan? _buildCommentRichSpan(
    YoutubeComment comment,
    TextStyle baseStyle,
    Color accent,
  ) {
    if (comment.timestamps.isEmpty) return null;
    final String text = comment.text;
    final List<InlineSpan> children = <InlineSpan>[];
    int cursor = 0;
    for (final YoutubeCommentTimestamp ts in comment.timestamps) {
      if (ts.start < cursor || ts.end > text.length || ts.start >= ts.end) {
        continue;
      }
      if (ts.start > cursor) {
        children.add(TextSpan(text: text.substring(cursor, ts.start)));
      }
      children.add(
        TextSpan(
          text: text.substring(ts.start, ts.end),
          style: TextStyle(
            color: accent,
            fontWeight: FontWeight.w600,
            fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
      );
      cursor = ts.end;
    }
    if (cursor < text.length) {
      children.add(TextSpan(text: text.substring(cursor)));
    }
    if (children.isEmpty) return null;
    return TextSpan(style: baseStyle, children: children);
  }

  Widget _buildLoading(ColorScheme cs) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const FushiCircularProgressIndicator(),
            const SizedBox(height: 14),
            Text(
              t.video_comments_loading,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: cs.onSurfaceVariant,
                fontSize: widget.fontSize,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNotice(
    ColorScheme cs, {
    required IconData icon,
    required String text,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            FushiIcon(icon, size: 28, color: cs.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: cs.onSurfaceVariant,
                fontSize: widget.fontSize,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFailed(ColorScheme cs, {required VoidCallback onRetry}) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              t.video_comments_failed,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: cs.onSurfaceVariant,
                fontSize: widget.fontSize,
              ),
            ),
            const SizedBox(height: 12),
            FushiPressScale(
              child: FushiFilledButton.tonal(
                key: const ValueKey<String>('video-comments-retry'),
                onPressed: onRetry,
                child: Text(t.retry),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Registers a comment/reply paragraph key strictly while mounted in the list
/// viewport, keeping the hit-test table bounded regardless of scroll depth.
class _MountedCommentParagraph extends StatefulWidget {
  const _MountedCommentParagraph({
    super.key,
    required this.id,
    required this.comment,
    required this.onRegister,
    required this.onUnregister,
    required this.builder,
  });

  final String id;
  final YoutubeComment comment;
  final void Function(String id, YoutubeComment comment, GlobalKey key)
  onRegister;
  final void Function(String id, GlobalKey key) onUnregister;
  final Widget Function(BuildContext context, GlobalKey key) builder;

  @override
  State<_MountedCommentParagraph> createState() =>
      _MountedCommentParagraphState();
}

class _MountedCommentParagraphState extends State<_MountedCommentParagraph> {
  final GlobalKey _paragraphKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    widget.onRegister(widget.id, widget.comment, _paragraphKey);
  }

  @override
  void didUpdateWidget(_MountedCommentParagraph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) {
      oldWidget.onUnregister(oldWidget.id, _paragraphKey);
    }
    widget.onRegister(widget.id, widget.comment, _paragraphKey);
  }

  @override
  void dispose() {
    widget.onUnregister(widget.id, _paragraphKey);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _paragraphKey);
}

class _CommentAvatar extends StatelessWidget {
  const _CommentAvatar({
    required this.url,
    required this.author,
    required this.size,
    required this.colorScheme,
  });

  final String url;
  final String author;
  final double size;
  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context) {
    final Widget fallback = _InitialAvatarFallback(
      author: author,
      size: size,
      colorScheme: colorScheme,
    );
    final bool hasHttpUrl =
        url.startsWith('https://') || url.startsWith('http://');
    if (!hasHttpUrl) return fallback;
    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: Image(
          image: AppCachedHttpImage(url),
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (BuildContext _, Object __, StackTrace? ___) =>
              fallback,
          frameBuilder:
              (BuildContext _, Widget child, int? frame, bool wasSync) =>
                  (wasSync || frame != null) ? child : fallback,
        ),
      ),
    );
  }
}

class _InitialAvatarFallback extends StatelessWidget {
  const _InitialAvatarFallback({
    required this.author,
    required this.size,
    required this.colorScheme,
  });

  final String author;
  final double size;
  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context) {
    final String cleaned = author.replaceFirst('@', '').trim();
    final String initial = cleaned.isEmpty
        ? '?'
        : cleaned.characters.first.toUpperCase();
    final bool dark = colorScheme.brightness == Brightness.dark;
    final double hue = (author.hashCode.abs() % 360).toDouble();
    final Color bg = HSLColor.fromAHSL(
      1,
      hue,
      dark ? 0.36 : 0.42,
      dark ? 0.34 : 0.84,
    ).toColor();
    final Color fg = dark ? Colors.white : Colors.black87;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      child: Text(
        initial,
        style: TextStyle(
          color: fg,
          fontSize: (size * 0.44).clamp(9.0, 14.0),
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _CreatorHeartBadge extends StatelessWidget {
  const _CreatorHeartBadge({
    required this.avatarUrl,
    required this.authorFallback,
    required this.colorScheme,
  });

  final String? avatarUrl;
  final String authorFallback;
  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context) {
    final String? url = avatarUrl;
    final bool hasUrl =
        url != null &&
        (url.startsWith('https://') || url.startsWith('http://'));
    if (!hasUrl) {
      return FushiIcon(
        FushiIcons.filled(FushiIcons.favorite),
        size: 14,
        color: colorScheme.error,
      );
    }
    return SizedBox(
      key: const ValueKey<String>('video-comment-creator-heart'),
      width: 22,
      height: 20,
      child: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          _CommentAvatar(
            url: url,
            author: authorFallback,
            size: 18,
            colorScheme: colorScheme,
          ),
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: 11,
              height: 11,
              decoration: BoxDecoration(
                color: colorScheme.surface,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: FushiIcon(
                FushiIcons.filled(FushiIcons.favorite),
                size: 8.5,
                color: colorScheme.error,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Clean 14 dp vector thumbs-up outline so viewer likes stay visually distinct
/// from the creator heart badge while remaining 100% compliant with
/// `fushi_icons_guard_test` (no legacy `Icons.*`, no `.ttf` edit).
class _CommentThumbUpPainter extends CustomPainter {
  const _CommentThumbUpPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final double sx = size.width / 14;
    final double sy = size.height / 14;
    final Paint paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.35 * math.min(sx, sy)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Cuff (left vertical box).
    final RRect cuff = RRect.fromRectAndRadius(
      Rect.fromLTWH(1.3 * sx, 6.2 * sy, 2.5 * sx, 6.0 * sy),
      Radius.circular(0.8 * sx),
    );
    canvas.drawRRect(cuff, paint);

    // Thumb & palm contour.
    final Path palm = Path()
      ..moveTo(3.8 * sx, 6.8 * sy)
      ..lineTo(6.6 * sx, 2.4 * sy)
      ..quadraticBezierTo(7.4 * sx, 1.4 * sy, 8.3 * sx, 2.0 * sy)
      ..quadraticBezierTo(8.9 * sx, 2.5 * sy, 8.5 * sx, 3.8 * sy)
      ..lineTo(7.9 * sx, 5.7 * sy)
      ..lineTo(11.0 * sx, 5.7 * sy)
      ..quadraticBezierTo(12.5 * sx, 5.7 * sy, 12.2 * sx, 7.2 * sy)
      ..lineTo(11.5 * sx, 10.7 * sy)
      ..quadraticBezierTo(11.2 * sx, 12.2 * sy, 9.7 * sx, 12.2 * sy)
      ..lineTo(3.8 * sx, 12.2 * sy);
    canvas.drawPath(palm, paint);
  }

  @override
  bool shouldRepaint(_CommentThumbUpPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Thin vertical L-shaped thread connector linking replies to their parent
/// comment avatar (Flow-Tube-inspired).
class _CommentReplyConnectorPainter extends CustomPainter {
  const _CommentReplyConnectorPainter({
    required this.color,
    required this.spineX,
    required this.branchEndX,
    required this.branchY,
    required this.isLast,
  });

  final Color color;
  final double spineX;
  final double branchEndX;
  final double branchY;
  final bool isLast;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    const double radius = 8;
    final double effectiveY = math.min(branchY, size.height);
    if (!isLast) {
      canvas.drawLine(Offset(spineX, 0), Offset(spineX, size.height), paint);
    }
    final Path branch = Path()
      ..moveTo(spineX, 0)
      ..lineTo(spineX, math.max(0, effectiveY - radius))
      ..quadraticBezierTo(
        spineX,
        effectiveY,
        math.min(branchEndX, spineX + radius),
        effectiveY,
      )
      ..lineTo(branchEndX, effectiveY);
    canvas.drawPath(branch, paint);
  }

  @override
  bool shouldRepaint(_CommentReplyConnectorPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.spineX != spineX ||
      oldDelegate.branchEndX != branchEndX ||
      oldDelegate.branchY != branchY ||
      oldDelegate.isLast != isLast;
}

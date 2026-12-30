part of '../video_fushi_page.dart';

/// 推挤式侧栏（字幕列表 / 聊天回放栏）里按全局坐标命中的字符：句文本 + 字位 + 起查入口。
/// 查词浮层的 dismiss barrier / 悬停换词 / Shift 查词都经它反查，两种侧栏同一口径
/// （BUG-874 / BUG-879 / BUG-910）。
typedef _SideListHit = ({
  String text,
  int graphemeIndex,
  void Function({bool fromHover}) lookup,
});

/// YouTube sidebar integration (comments + realtime live chat + chat replay).
///
/// Uses the single-request [probeYoutubeWatchNext] probe so each YouTube video
/// triggers at most one `/youtubei/v1/next` call, feeding both:
/// - [VideoCommentsController] (100% lazy — zero comment page fetches until
///   the user opens the `Comments` tab);
/// - [VideoYoutubeLiveChat] (`realtime: true`) or [VideoLiveChatReplay].
///
/// [VideoLiveChatSource] stays supported for future non-YouTube chat providers.
extension _VideoLiveChat on _VideoFushiPageState {
  /// Whether the current video has live chat (realtime or replay).
  bool get _hasLiveChat => _liveChat != null;

  /// Whether the current video supports YouTube comments.
  bool get _hasYoutubeComments => _youtubeVideoId != null;

  /// Tabs currently available in the unified landscape push-aside sidebar.
  List<VideoSidebarTab> get _availableSidebarTabs => <VideoSidebarTab>[
    VideoSidebarTab.subtitles,
    if (_hasYoutubeComments) VideoSidebarTab.comments,
    if (_hasLiveChat) VideoSidebarTab.chat,
  ];

  bool get _isSidebarOpen => _activeSidebarTab.value != null;
  bool get _isSubtitleSidebarOpen =>
      _activeSidebarTab.value == VideoSidebarTab.subtitles;
  bool get _isCommentsSidebarOpen =>
      _activeSidebarTab.value == VideoSidebarTab.comments;
  bool get _isLiveChatSidebarOpen =>
      _activeSidebarTab.value == VideoSidebarTab.chat;

  String? get _liveChatYoutubeWatchUrl {
    final WebVideoSession? session = _webSession;
    return liveChatWatchUrl(
      streamUrl: _currentYoutubeWatchUrl,
      boundEpisodeUrl: session == null ? null : _webBoundEpisodeUrl,
      lastHref: session?.lastState?.href,
    );
  }

  int? _effectiveDurationMs(VideoPlayerController? controller) {
    final int? d = controller?.durationMs;
    return d != null && d > 0 ? d : null;
  }

  /// Deduplicated single `/next` probe per YouTube `videoId`. Calling this from
  /// both the player loader and `VideoCommentsController` guarantees at most
  /// one `/next` request even when the user opens `Comments` before the first
  /// probe completes.
  Future<YoutubeWatchNextProbe> _ensureWatchNextProbe(
    String videoId, {
    bool forceRefresh = false,
  }) {
    if (!forceRefresh) {
      final Future<YoutubeWatchNextProbe>? inFlight = _inFlightWatchNextProbe;
      if (inFlight != null && _inFlightWatchNextVideoId == videoId) {
        return inFlight;
      }
      final YoutubeWatchNextProbe? cached = _cachedWatchNextProbe;
      if (cached != null && _cachedWatchNextVideoId == videoId) {
        return Future<YoutubeWatchNextProbe>.value(cached);
      }
    }
    late final Future<YoutubeWatchNextProbe> future;
    future = probeYoutubeWatchNext(videoId).then((
      YoutubeWatchNextProbe result,
    ) {
      if (identical(_inFlightWatchNextProbe, future)) {
        _inFlightWatchNextProbe = null;
        _inFlightWatchNextVideoId = null;
      }
      if (result is YoutubeWatchNextResolved && _youtubeVideoId == videoId) {
        _cachedWatchNextProbe = result;
        _cachedWatchNextVideoId = videoId;
      }
      return result;
    });
    _inFlightWatchNextProbe = future;
    _inFlightWatchNextVideoId = videoId;
    return future;
  }

  Future<YoutubeWatchNextProbe> _probeYoutubeWatchNextForComments(
    String videoId,
  ) => _ensureWatchNextProbe(videoId, forceRefresh: false);

  /// Runs once per video load / source change / web-video change.
  Future<void> _loadYoutubeWatchNextForCurrentVideo({
    bool forceRefresh = false,
  }) async {
    final int seq = ++_liveChatProbeSeq;
    final VideoPlayerController? controller = _controller;

    // Preserve future non-YouTube providers implementing VideoLiveChatSource.
    if (controller != null && controller is VideoLiveChatSource) {
      final VideoLiveChatController? custom =
          (controller as VideoLiveChatSource).createLiveChat(
            controller.positionMsListenable,
          );
      if (custom != null) {
        _youtubeVideoId = null;
        _cachedWatchNextProbe = null;
        _cachedWatchNextVideoId = null;
        _commentsController.setVideo(null);
        _commentLookupHighlight = null;
        _replaceLiveChat(custom, controller: controller);
        return;
      }
    }

    final String? watchUrl = _liveChatYoutubeWatchUrl;
    final String? videoId = watchUrl == null
        ? null
        : youtubeVideoIdOrNull(watchUrl);
    final VideoLiveChatController? currentChat = _liveChat;
    final bool sameVideo =
        videoId != null &&
        _youtubeVideoId == videoId &&
        identical(_liveChatController, controller);
    if (!forceRefresh &&
        sameVideo &&
        (currentChat == null || !currentChat.probeFailed) &&
        _cachedWatchNextVideoId == videoId) {
      return;
    }

    final bool wasChatOpen = _isLiveChatSidebarOpen;
    if (videoId != _youtubeVideoId) {
      _youtubeVideoId = videoId;
      _cachedWatchNextProbe = null;
      _cachedWatchNextVideoId = null;
      _inFlightWatchNextProbe = null;
      _inFlightWatchNextVideoId = null;
      _commentLookupHighlight = null;
      _commentsController.setVideo(
        videoId,
        videoDurationMs: _effectiveDurationMs(controller),
      );
      if (videoId == null) {
        if (_activeSidebarTab.value == VideoSidebarTab.comments) {
          _activeSidebarTab.value = VideoSidebarTab.subtitles;
        }
        if (_portraitTab.value == VideoPortraitTab.comments) {
          _portraitTab.value = VideoPortraitTab.subtitles;
        }
      }
      _replaceLiveChat(null, controller: null);
    } else if (videoId != null && controller != null) {
      _commentsController.setVideo(
        videoId,
        videoDurationMs: _effectiveDurationMs(controller),
      );
    }

    if (videoId == null || controller == null) return;

    final YoutubeWatchNextProbe probe = await _ensureWatchNextProbe(
      videoId,
      forceRefresh: forceRefresh,
    );
    if (!mounted || seq != _liveChatProbeSeq) return;
    if (!identical(_controller, controller)) return;

    switch (probe) {
      case YoutubeWatchNextResolved(
        :final YoutubeCommentsProbe comments,
        :final YoutubeLiveChatProbe liveChat,
        :final String? visitorData,
      ):
        _commentsController.setVideo(
          videoId,
          initialProbe: comments,
          videoDurationMs: _effectiveDurationMs(controller),
          visitorData: visitorData,
        );
        final VideoLiveChatController? next = switch (liveChat) {
          YoutubeLiveChatLiveAvailable(:final String entryContinuation) =>
            VideoYoutubeLiveChat(
              videoId: videoId,
              entryContinuation: entryContinuation,
              position: controller.positionMsListenable,
              visitorData: visitorData,
            ),
          YoutubeLiveChatReplayAvailable(:final String entryContinuation) =>
            VideoLiveChatReplay(
              videoId: videoId,
              entryContinuation: entryContinuation,
              position: controller.positionMsListenable,
            ),
          YoutubeLiveChatAbsent() => null,
        };
        _replaceLiveChat(next, controller: next == null ? null : controller);
        if (next != null &&
            !_isLiveChatSidebarOpen &&
            videoLiveChatOpensOnLoad(
              wasOpen: wasChatOpen,
              autoOpen: appModel.videoLiveChatAutoOpen,
              probeFailed: next.probeFailed,
            )) {
          _openLiveChat();
        }
      case YoutubeWatchNextFailed():
        final VideoLiveChatReplay failed = VideoLiveChatReplay.probeFailed(
          videoId: videoId,
          position: controller.positionMsListenable,
          reprobe: () =>
              _loadYoutubeWatchNextForCurrentVideo(forceRefresh: true),
        );
        _replaceLiveChat(failed, controller: controller);
    }
  }

  void _replaceLiveChat(
    VideoLiveChatController? next, {
    required VideoPlayerController? controller,
  }) {
    final VideoLiveChatController? old = _liveChat;
    if (old == null && next == null) return;
    _rebuild(() {
      _liveChat = next;
      _liveChatController = controller;
      _liveChatLookupHighlight = null;
    });
    if (next == null) {
      if (_activeSidebarTab.value == VideoSidebarTab.chat) {
        _activeSidebarTab.value = VideoSidebarTab.subtitles;
      }
      if (_portraitTab.value == VideoPortraitTab.chat) {
        _portraitTab.value = VideoPortraitTab.subtitles;
      }
    }
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
  }

  void _onCommentsControllerChangedForHost() {
    if (!mounted) return;
    final String? nextCount = _commentsController.totalCountText;
    if (nextCount != _lastCommentsCountText) {
      _lastCommentsCountText = nextCount;
      _sidebarMetaRevision.value++;
    }
  }

  VideoPortraitTab _portraitTabForSidebar(VideoSidebarTab tab) => switch (tab) {
    VideoSidebarTab.subtitles => VideoPortraitTab.subtitles,
    VideoSidebarTab.comments => VideoPortraitTab.comments,
    VideoSidebarTab.chat => VideoPortraitTab.chat,
  };

  void _openSidebarTab(VideoSidebarTab tab) {
    if (tab == VideoSidebarTab.comments && !_hasYoutubeComments) return;
    if (tab == VideoSidebarTab.chat && !_hasLiveChat) return;
    unawaited(appModel.setLastVideoSidebarTab(tab.name));
    final VideoPortraitTab portraitTarget = _portraitTabForSidebar(tab);
    if (_routeToPortraitPane(portraitTarget)) return;
    _portraitTab.value = portraitTarget;
    _clearRailHover();
    _hideVideoControlEditOverlay(revealControls: false);
    if (_episodeListVisible.value) _closeEpisodeList();
    if (_videoSidePanel.value != null &&
        _videoSidePanel.value?.kind != _VideoSidePanelKind.sidebarStyle) {
      _hideVideoSidePanel();
    }
    if (tab == VideoSidebarTab.subtitles) {
      _subtitleSearchRequests.value = 0;
    }
    _activeSidebarTab.value = tab;
    if (FocusManager.instance.highlightMode == FocusHighlightMode.traditional) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _isSidebarOpen) {
          _sidebarGamepadController.enterGamepadMode();
        }
      });
    }
    _focusOwnership.reclaim(FocusReclaimCause.overlayClosed);
  }

  void _closeSidebar() {
    if (!_isSidebarOpen) return;
    _sidebarGamepadController.exitGamepadMode();
    _activeSidebarTab.value = null;
    _pokeControlsVisible();
    _focusOwnership.reclaim(FocusReclaimCause.overlayClosed);
  }

  void _toggleComments() {
    if (!_hasYoutubeComments) return;
    if (_isCommentsSidebarOpen) {
      _closeSidebar();
    } else {
      _openSidebarTab(VideoSidebarTab.comments);
    }
  }

  void _toggleLiveChat() {
    if (_isLiveChatSidebarOpen) {
      _closeSidebar();
    } else {
      _openLiveChat();
    }
  }

  void _openLiveChat() => _openSidebarTab(VideoSidebarTab.chat);

  void _handleLiveChatLookup(
    YoutubeChatMessage message,
    int graphemeIndex,
    Rect charRect, {
    bool fromHover = false,
  }) {
    if (!_immersiveAllowsLookup) return;
    final VideoPlayerController? controller = _controller;
    if (controller == null || message.text.trim().isEmpty) return;
    _lookupOpenedByHover = fromHover;
    if (!fromHover) _cancelHoverLeaveResume();
    final AudioCue? anchor = _liveChat?.realtime == true
        ? null
        : resolveMiningCueForPosition(
            cues: controller.miningCues,
            positionMs: message.offsetMs,
            delayMs: controller.miningDelayMs,
          );
    final int spanStart = subtitleLookupSpan(message.text, graphemeIndex).start;
    unawaited(
      _lookupAt(
        message.text,
        graphemeIndex,
        charRect,
        overrideCue: anchor,
        externalSideText: true,
      ).then((int count) {
        if (!mounted) return;
        final ({String messageId, int start, int count})? next =
            count > 0 && spanStart >= 0
            ? (messageId: message.id, start: spanStart, count: count)
            : null;
        if (next != _liveChatLookupHighlight) {
          _rebuild(() {
            _liveChatLookupHighlight = next;
            if (next != null) _commentLookupHighlight = null;
          });
        }
      }),
    );
  }

  void _handleCommentLookup(
    YoutubeComment comment,
    int graphemeIndex,
    Rect charRect, {
    bool fromHover = false,
  }) {
    if (!_immersiveAllowsLookup) return;
    if (_controller == null || comment.text.trim().isEmpty) return;
    _lookupOpenedByHover = fromHover;
    if (!fromHover) _cancelHoverLeaveResume();
    final int spanStart = subtitleLookupSpan(comment.text, graphemeIndex).start;
    unawaited(
      _lookupAt(
        comment.text,
        graphemeIndex,
        charRect,
        externalSideText: true,
      ).then((int count) {
        if (!mounted) return;
        final ({String commentId, int start, int count})? next =
            count > 0 && spanStart >= 0
            ? (commentId: comment.id, start: spanStart, count: count)
            : null;
        if (next != _commentLookupHighlight) {
          _rebuild(() {
            _commentLookupHighlight = next;
            if (next != null) _liveChatLookupHighlight = null;
          });
        }
      }),
    );
  }

  SubtitleTranscriptHighlightRange? _liveChatHighlightFor(
    YoutubeChatMessage message,
  ) {
    final ({String messageId, int start, int count})? h =
        _liveChatLookupHighlight;
    if (h == null || !_hasVisiblePopup || h.messageId != message.id) {
      return null;
    }
    return (start: h.start, count: h.count);
  }

  SubtitleTranscriptHighlightRange? _commentHighlightFor(
    YoutubeComment comment,
  ) {
    final ({String commentId, int start, int count})? h =
        _commentLookupHighlight;
    if (h == null || !_hasVisiblePopup || h.commentId != comment.id) {
      return null;
    }
    return (start: h.start, count: h.count);
  }

  /// Unified sidebar hit test (`Subtitles` -> `Comments` -> `Chat`).
  _SideListHit? _sideListHitAt(Offset globalPos, {bool exactOnly = false}) {
    final SubtitleListHit? listHit = _subtitleListHitTester.hitTest(
      globalPos,
      exactOnly: exactOnly,
    );
    if (listHit != null) {
      return (
        text: listHit.cue.text,
        graphemeIndex: listHit.graphemeIndex,
        lookup: ({bool fromHover = false}) => _handleSubtitleListLookup(
          listHit.cue,
          listHit.graphemeIndex,
          listHit.anchorRect,
          fromHover: fromHover,
        ),
      );
    }
    final CommentWordHit? commentHit = _commentsHitTester.hitTest(
      globalPos,
      exactOnly: exactOnly,
    );
    if (commentHit != null) {
      return (
        text: commentHit.comment.text,
        graphemeIndex: commentHit.graphemeIndex,
        lookup: ({bool fromHover = false}) => _handleCommentLookup(
          commentHit.comment,
          commentHit.graphemeIndex,
          commentHit.anchorRect,
          fromHover: fromHover,
        ),
      );
    }
    final LiveChatHit? chatHit = _liveChatHitTester.hitTest(
      globalPos,
      exactOnly: exactOnly,
    );
    if (chatHit != null) {
      return (
        text: chatHit.message.text,
        graphemeIndex: chatHit.graphemeIndex,
        lookup: ({bool fromHover = false}) => _handleLiveChatLookup(
          chatHit.message,
          chatHit.graphemeIndex,
          chatHit.anchorRect,
          fromHover: fromHover,
        ),
      );
    }
    return null;
  }

  Widget _buildLiveChatPanel(
    VideoLiveChatController chat, {
    required double width,
    required EdgeInsets safeInsets,
    required ColorScheme colorScheme,
    bool showHeader = true,
    bool showRealtimeBadge = true,
    bool active = true,
    VoidCallback? onClose,
    ResolvedVideoSidebarPalette? resolvedPalette,
    Key? key,
  }) {
    return VideoLiveChatPanel(
      key: key,
      chat: chat,
      onLookup: _handleLiveChatLookup,
      colorScheme: colorScheme,
      width: width,
      safeAreaInsets: safeInsets,
      side: _sidebarSidePref,
      showAuthor: _liveChatShowAuthorPref,
      showHeader: showHeader,
      showRealtimeBadge: showRealtimeBadge,
      active: active,
      freezeListenable: _lookupOverlayActive,
      onClose: onClose,
      hitTester: _liveChatHitTester,
      lookupHighlightOf: _liveChatHighlightFor,
      fontSize: (context.fushiType.bodyMedium.fontSize ?? 14) * _videoUiScale,
      fontFamily: appModel.subtitleFontFamily,
      resolvedPalette: resolvedPalette,
      onCustomizeSidebar: _openSidebarCustomizer,
    );
  }

  Widget _buildCommentsPanel(
    VideoPlayerController controller, {
    required double width,
    required EdgeInsets safeInsets,
    required ColorScheme colorScheme,
    bool showInlineCount = true,
    VoidCallback? onClose,
    ResolvedVideoSidebarPalette? resolvedPalette,
    Key? key,
  }) {
    return VideoCommentsPanel(
      key: key,
      controller: _commentsController,
      position: controller.positionMsListenable,
      onSeek: (int offsetMs) {
        _pokeControlsVisible();
        unawaited(controller.seekMs(offsetMs));
      },
      onLookup: _handleCommentLookup,
      colorScheme: colorScheme,
      width: width,
      safeAreaInsets: safeInsets,
      side: _sidebarSidePref,
      showInlineCount: showInlineCount,
      onClose: onClose,
      hitTester: _commentsHitTester,
      lookupHighlightOf: _commentHighlightFor,
      fontSize: (context.fushiType.bodyMedium.fontSize ?? 14) * _videoUiScale,
      fontFamily: appModel.subtitleFontFamily,
      resolvedPalette: resolvedPalette,
      onCustomizeSidebar: _openSidebarCustomizer,
    );
  }

  /// Single unified landscape push-aside sidebar hosting `Subtitles`,
  /// `Comments` (YouTube), and `Chat` (live or replay) with one shared
  /// resizable width and one surface color source (`columnSurfaceColor`).
  Widget _unifiedSidePanel(
    VideoPlayerController controller,
    VideoSidebarTab? activeTab,
    Widget content,
  ) {
    final ColorScheme cs = _videoChromeColorScheme(context);
    final double screenWidth = MediaQuery.sizeOf(context).width;
    final double autoWidth = (screenWidth * 0.28).clamp(240.0, 420.0);
    const double minPanelWidth = 240.0;
    final double maxPanelWidth = (screenWidth * 0.6).clamp(
      minPanelWidth,
      720.0,
    );
    final double storedWidth = appModel.videoSubtitleListWidth;
    final double panelWidth =
        (_subtitleListWidthDrag ?? (storedWidth > 0 ? storedWidth : autoWidth))
            .clamp(minPanelWidth, maxPanelWidth);
    final bool isLeft = _sidebarSidePref == VideoSidebarSide.left;
    final EdgeInsets systemPadding = obstructedSafeInsets(
      MediaQuery.paddingOf(context),
      sensorHousingEdge.value,
    );
    final EdgeInsets panelSafeInsets = EdgeInsets.only(
      top: systemPadding.top,
      left: isLeft ? systemPadding.left : 0,
      right: isLeft ? 0 : systemPadding.right,
      bottom: systemPadding.bottom,
    );
    final double sideSafeInset = isLeft
        ? panelSafeInsets.left
        : panelSafeInsets.right;
    final double columnWidth = panelWidth + panelSafeInsets.horizontal;
    final List<VideoSidebarTab> availableTabs = _availableSidebarTabs;
    final bool isOpen = activeTab != null;
    final VideoSidebarTab resolvedTab =
        (activeTab != null && availableTabs.contains(activeTab))
        ? activeTab
        : availableTabs.first;
    if (isOpen) {
      _lastShownSidebarTab = resolvedTab;
    }
    final VideoSidebarTab displayTab = isOpen
        ? resolvedTab
        : (availableTabs.contains(_lastShownSidebarTab)
              ? _lastShownSidebarTab
              : availableTabs.first);
    final bool chatActive = isOpen && displayTab == VideoSidebarTab.chat;
    final bool subtitlesActive =
        isOpen && displayTab == VideoSidebarTab.subtitles;
    final ResolvedVideoSidebarPalette sidebarPalette =
        resolveVideoSidebarPalette(
          context,
          _sidebarStylePref,
          isLandscape: true,
        );
    final Color gapColor = sidebarPalette.isFollowTheme
        ? VideoSubtitleJumpPanel.columnSurfaceColor(context, colorScheme: cs)
        : sidebarPalette.surfaceColor;

    return VideoPushAsideRow(
      open: isOpen,
      width: columnWidth,
      side: _sidebarSidePref,
      overlayMode: sidebarPalette.usesOverlayMode,
      freezeContentDuringTransition:
          defaultTargetPlatform == TargetPlatform.windows,
      controller: _sidebarPushAsideController,
      onSwipeDismissed: _closeSidebar,
      content: content,
      gapColor: gapColor,
      duration: fushiMotionDuration(context, FushiMotion.short),
      curve: FushiMotion.standard,
      builder: (BuildContext _) => _withSidePanelOpaqueCursor(
        _withSubtitleListCursorReveal(
          Stack(
            children: <Widget>[
              VideoSidebarSwipeDismissRegion(
                side: _sidebarSidePref,
                panelWidth: columnWidth,
                controller: _sidebarPushAsideController,
                child: VideoSidebarGamepadHost.wrap(
                  controller: _sidebarGamepadController,
                  child: ValueListenableBuilder<int>(
                    valueListenable: _sidebarMetaRevision,
                    builder: (BuildContext _, int __, Widget? ___) {
                      return VideoSidebarHost(
                        activeTab: displayTab,
                        availableTabs: availableTabs,
                        onSelectTab: (VideoSidebarTab tab) =>
                            _openSidebarTab(tab),
                        onClose: _closeSidebar,
                        width: panelWidth,
                        safeAreaInsets: panelSafeInsets,
                        side: _sidebarSidePref,
                        colorScheme: cs,
                        resolvedPalette: sidebarPalette,
                        onCustomizeSidebar: _openSidebarCustomizer,
                        isLiveChatRealtime: _liveChat?.realtime == true,
                        commentsCountText: _commentsController.totalCountText,
                        fontSize:
                            (context.fushiType.bodyMedium.fontSize ?? 14) *
                            _videoUiScale,
                        bodyBuilder:
                            (
                              BuildContext _,
                              VideoSidebarTab tab,
                              EdgeInsets bodySafeInsets,
                              VoidCallback? panelOnClose,
                            ) {
                              switch (tab) {
                                case VideoSidebarTab.subtitles:
                                  return _buildSubtitleJumpPanel(
                                    controller,
                                    key: const ValueKey<String>(
                                      'video-subtitle-jump-panel',
                                    ),
                                    width: panelWidth,
                                    safeInsets: bodySafeInsets,
                                    colorScheme: cs,
                                    active: subtitlesActive,
                                    onClose: panelOnClose,
                                    resolvedPalette: sidebarPalette,
                                    supportsSwitchSide: true,
                                  );
                                case VideoSidebarTab.comments:
                                  return _buildCommentsPanel(
                                    controller,
                                    key: const ValueKey<String>(
                                      'video-comments-panel-host',
                                    ),
                                    width: panelWidth,
                                    safeInsets: bodySafeInsets,
                                    colorScheme: cs,
                                    showInlineCount: panelOnClose != null,
                                    onClose: panelOnClose,
                                    resolvedPalette: sidebarPalette,
                                  );
                                case VideoSidebarTab.chat:
                                  final VideoLiveChatController? live =
                                      _liveChat;
                                  if (live == null) {
                                    return const SizedBox.shrink();
                                  }
                                  return _buildLiveChatPanel(
                                    live,
                                    key: const ValueKey<String>(
                                      'video-live-chat-panel',
                                    ),
                                    width: panelWidth,
                                    safeInsets: bodySafeInsets,
                                    colorScheme: cs,
                                    showHeader: panelOnClose != null,
                                    showRealtimeBadge: panelOnClose != null,
                                    active: chatActive,
                                    onClose: panelOnClose,
                                    resolvedPalette: sidebarPalette,
                                  );
                              }
                            },
                      );
                    },
                  ),
                ),
              ),
              Positioned(
                left: isLeft ? null : 0,
                right: isLeft ? 0 : null,
                top: 0,
                bottom: 0,
                child: _subtitleListResizeHandle(
                  currentWidth: panelWidth,
                  minWidth: minPanelWidth,
                  maxWidth: maxPanelWidth,
                  colorScheme: cs,
                  side: _sidebarSidePref,
                  columnSafeInset: sideSafeInset,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  VideoPortraitTabSpec _portraitCommentsTab(
    VideoPlayerController controller, {
    ResolvedVideoSidebarPalette? resolvedPalette,
  }) {
    return VideoPortraitTabSpec(
      tab: VideoPortraitTab.comments,
      icon: FushiIcons.danmaku,
      label: t.video_comments_title,
      builder: (BuildContext context, EdgeInsets insets) => LayoutBuilder(
        builder: (BuildContext _, BoxConstraints box) => _buildCommentsPanel(
          controller,
          key: const ValueKey<String>('video-portrait-comments-panel'),
          width: box.maxWidth,
          safeInsets: EdgeInsets.only(bottom: insets.bottom),
          colorScheme: _videoChromeColorScheme(context),
          resolvedPalette: resolvedPalette,
        ),
      ),
    );
  }

  VideoPortraitTabSpec _portraitLiveChatTab(
    VideoLiveChatController chat, {
    ResolvedVideoSidebarPalette? resolvedPalette,
  }) {
    return VideoPortraitTabSpec(
      tab: VideoPortraitTab.chat,
      icon: FushiIcons.forum,
      label: chat.realtime
          ? t.video_live_chat_live_title
          : t.video_live_chat_title,
      builder: (BuildContext context, EdgeInsets insets) => LayoutBuilder(
        builder: (BuildContext _, BoxConstraints box) => _buildLiveChatPanel(
          chat,
          key: const ValueKey<String>('video-portrait-live-chat-panel'),
          width: box.maxWidth,
          safeInsets: EdgeInsets.only(bottom: insets.bottom),
          colorScheme: _videoChromeColorScheme(context),
          showHeader: false,
          active: _portraitTab.value == VideoPortraitTab.chat,
          resolvedPalette: resolvedPalette,
        ),
      ),
    );
  }

  void _onLiveChatPrefsChanged() {
    if (!mounted) return;
    final bool value = appModel.videoLiveChatShowAuthor;
    if (value == _liveChatShowAuthorPref) return;
    _rebuild(() => _liveChatShowAuthorPref = value);
  }

  void _onSidebarPrefsChanged() {
    if (!mounted) return;
    final VideoSidebarSide nextSide = appModel.videoSidebarSide;
    final int nextAutoReturn = appModel.videoSidebarAutoReturnSeconds;
    final VideoSidebarDefaultTab nextDefaultTab =
        appModel.videoSidebarDefaultTab;
    final VideoSidebarStyleConfig nextStyle = appModel.videoSidebarStyle;
    if (nextSide == _sidebarSidePref &&
        nextAutoReturn == _sidebarAutoReturnSecondsPref &&
        nextDefaultTab == _sidebarDefaultTabPref &&
        nextStyle == _sidebarStylePref) {
      return;
    }
    _rebuild(() {
      _sidebarSidePref = nextSide;
      _sidebarAutoReturnSecondsPref = nextAutoReturn;
      _sidebarDefaultTabPref = nextDefaultTab;
      _sidebarStylePref = nextStyle;
    });
  }

  void _openSidebarCustomizer() {
    if (!mounted) return;
    final bool isLandscape =
        _portraitLayoutKind(context) == VideoPortraitLayoutKind.none;
    if (isLandscape && _activeSidebarTab.value == null) {
      _activeSidebarTab.value = _resolveDefaultSidebarTab();
    }
    _showVideoSidePanel(_VideoSidePanelKind.sidebarStyle);
  }

  void _toggleSidebarSideLive() {
    final VideoSidebarSide next = _sidebarSidePref == VideoSidebarSide.right
        ? VideoSidebarSide.left
        : VideoSidebarSide.right;
    _rebuild(() => _sidebarSidePref = next);
    unawaited(appModel.setVideoSidebarSide(next));
  }

  double _currentSidebarColumnWidth(BuildContext context) {
    final double screenWidth = MediaQuery.sizeOf(context).width;
    final double autoWidth = (screenWidth * 0.28).clamp(240.0, 420.0);
    const double minPanelWidth = 240.0;
    final double maxPanelWidth = (screenWidth * 0.6).clamp(
      minPanelWidth,
      720.0,
    );
    final double storedWidth = appModel.videoSubtitleListWidth;
    final double panelWidth =
        (_subtitleListWidthDrag ?? (storedWidth > 0 ? storedWidth : autoWidth))
            .clamp(minPanelWidth, maxPanelWidth);
    final bool isLeft = _sidebarSidePref == VideoSidebarSide.left;
    final EdgeInsets systemPadding = obstructedSafeInsets(
      MediaQuery.paddingOf(context),
      sensorHousingEdge.value,
    );
    final double sideSafe = isLeft ? systemPadding.left : systemPadding.right;
    return panelWidth + sideSafe;
  }

  VideoSidebarTab _resolveDefaultSidebarTab() {
    final List<VideoSidebarTab> available = _availableSidebarTabs;
    final String resolvedName = resolveDefaultSidebarTabName(
      mode: _sidebarDefaultTabPref,
      lastTabName: appModel.lastVideoSidebarTab,
      availableTabNames: <String>[
        for (final VideoSidebarTab tab in available) tab.name,
      ],
    );
    return available.firstWhere(
      (VideoSidebarTab tab) => tab.name == resolvedName,
      orElse: () => VideoSidebarTab.subtitles,
    );
  }
}

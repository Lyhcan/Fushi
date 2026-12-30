// GENERATED-NOTE: extracted from video_fushi_page.dart (TODO-590 batch10).
part of '../video_fushi_page.dart';

/// Side-panel domain methods extracted via part-of (TODO-590 batch10); shared
/// private scope. Behaviour-preserving: every body is moved
/// character-for-character. None of these methods call `State.setState` — the
/// open/close lifecycle is driven entirely through the `_videoSidePanel`
/// [ValueNotifier], so there is no `setState→_rebuild` normalisation here (and
/// none of the moved members is `static`, so no `_VideoFushiPageState.`
/// qualification is needed either).
///
/// Covers the slot-aware alignment helper ([_sidePanelAlignmentForSlot]), the
/// generic open/close entry points ([_showVideoSidePanel] / [_hideVideoSidePanel]),
/// per-kind title/width tables ([_videoSidePanelTitle] / [_videoSidePanelWidth]),
/// the kind→child dispatcher ([_buildVideoSidePanelChild]), the tap-outside
/// barrier overlay ([_buildVideoSidePanelOverlay]) and the content/position
/// builder ([_buildVideoSidePanelContent]).
///
/// The `_videoSidePanel` notifier, the `_VideoSidePanelState`/`_VideoSidePanelKind`
/// types, the per-kind child builders (`_buildSpeedSidePanel`,
/// `_buildVideoQuickSettingsSheet`, `_buildChapterSidePanel`), the controls/rail
/// collaborators (`_clearRailHover`, `_hideVideoControlEditOverlay`,
/// `_hideControlPopover`, `_markControlsVisible`, `_pokeControlsVisible`,
/// `_focusOwnership`), the `_subtitleListVisible` /
/// `_episodeListVisible` notifiers and `_videoUiScale` all stay in the main
/// shell; the extension reads/calls them through the shared private scope.
extension _VideoSidePanel on _VideoFushiPageState {
  Alignment _sidePanelAlignmentForSlot(VideoControlSlot? sourceSlot) {
    switch (sourceSlot) {
      case VideoControlSlot.topLeft:
      case VideoControlSlot.bottomLeft:
      case VideoControlSlot.screenLeft:
        return Alignment.centerLeft;
      case VideoControlSlot.topRight:
      case VideoControlSlot.bottomRight:
      case VideoControlSlot.screenRight:
      case VideoControlSlot.bottomCenter:
      case VideoControlSlot.topCenter:
      case VideoControlSlot.hidden:
      case null:
        return Alignment.centerRight;
    }
  }

  void _showVideoSidePanel(
    _VideoSidePanelKind kind, {
    VideoControlSlot? sourceSlot,
  }) {
    _clearRailHover();
    _hideVideoControlEditOverlay(revealControls: false);
    _hideControlPopover();
    _videoSidePanel.value = _VideoSidePanelState(
      kind: kind,
      alignment: _sidePanelAlignmentForSlot(sourceSlot),
    );
    // Close unified push-aside sidebar (subtitles / comments / chat).
    if (_activeSidebarTab.value != null &&
        kind != _VideoSidePanelKind.sidebarStyle) {
      _activeSidebarTab.value = null;
    }
    // TODO-638：开任何浮层都关掉 push-aside 剧集列表（与字幕列表同处右栏，互斥）。
    if (_episodeListVisible.value) {
      _episodeListVisible.value = false;
    }
    // BUG-253：开面板时不再唤起背景控制条（旧 [_pokeControlsVisible]），而是立刻把
    // 已经在显示的 media_kit 控制条 / 右侧 rail 镜像收起，避免它们冒在面板后面。
    // 面板开着期间 [_markControlsVisible] / [_pokeControlsVisible] 都被门控成不可见。
    _markControlsVisible(false);
    _focusOwnership.reclaim(FocusReclaimCause.overlayClosed);
  }

  void _hideVideoSidePanel() {
    _videoSidePanel.value = null;
    _settingsInitialCategory = null;
    // BUG-253：面板关闭后唤回一次控制条（poke 在 [_videoSidePanel] 复位为 null 之后才
    // 放行），给用户「面板已关、控制条回来了」的即时反馈，与解锁沉浸态的范式一致。
    _pokeControlsVisible();
    _focusOwnership.reclaim(FocusReclaimCause.overlayClosed);
  }

  String _videoSidePanelTitle(_VideoSidePanelKind kind) {
    switch (kind) {
      case _VideoSidePanelKind.speed:
        return t.video_setting_speed;
      case _VideoSidePanelKind.settings:
        return t.video_settings_title;
      case _VideoSidePanelKind.subtitle:
        return t.video_settings_cat_subtitle;
      case _VideoSidePanelKind.audio:
        return t.video_settings_cat_audio;
      case _VideoSidePanelKind.chapters:
        return t.video_chapters;
      case _VideoSidePanelKind.quality:
        return t.video_quality;
      case _VideoSidePanelKind.danmakuMatch:
        return t.video_danmaku_manual_match_title;
      case _VideoSidePanelKind.statistics:
        return t.video_stats_title;
      case _VideoSidePanelKind.sidebarStyle:
        return t.video_sidebar_customize;
    }
  }

  /// 侧栏页头图标（M3E 下画成标题前的饼干形徽标；Apple / 墨水屏不画）。
  IconData _videoSidePanelIcon(_VideoSidePanelKind kind) {
    switch (kind) {
      case _VideoSidePanelKind.speed:
        return FushiIcons.speed;
      case _VideoSidePanelKind.settings:
        return FushiIcons.settings;
      case _VideoSidePanelKind.subtitle:
        return FushiIcons.subtitles;
      case _VideoSidePanelKind.audio:
        return FushiIcons.music;
      case _VideoSidePanelKind.chapters:
        return FushiIcons.numberedList;
      case _VideoSidePanelKind.quality:
        return FushiIcons.highQuality;
      case _VideoSidePanelKind.danmakuMatch:
        return FushiIcons.forum;
      case _VideoSidePanelKind.statistics:
        return FushiIcons.statistics;
      case _VideoSidePanelKind.sidebarStyle:
        return FushiIcons.appearance;
    }
  }

  double _videoSidePanelWidth(_VideoSidePanelKind kind) {
    switch (kind) {
      // 切换条成员（字幕 / 音频 / 章节 / 画质 / 统计 / 设置）同宽：原地互换时面板不跳宽。
      case _VideoSidePanelKind.settings:
      case _VideoSidePanelKind.statistics:
      case _VideoSidePanelKind.subtitle:
      case _VideoSidePanelKind.audio:
      case _VideoSidePanelKind.chapters:
      case _VideoSidePanelKind.quality:
        final Size window = MediaQuery.sizeOf(context);
        // 手机横屏（最短边 < 600）：与阅读器设置侧板同宽档（400 上限），不再占掉
        // 大半个画面；手机竖屏走贴底面板，宽度由外壳决定。
        if (videoQuickSettingsCompact(window)) {
          return readerSideSheetWidth(window.width);
        }
        // BUG-1546：桌面设置侧栏不固定 560——大窗口下随窗口宽度自适应放宽
        // （560..900）；上限与快捷设置弹窗同源。
        return fushiQuickSettingsPanelWidth(window.width);
      case _VideoSidePanelKind.danmakuMatch:
        return 480;
      case _VideoSidePanelKind.speed:
        return 320;
      case _VideoSidePanelKind.sidebarStyle:
        return 336;
    }
  }

  Widget _buildVideoSidePanelChild(
    _VideoSidePanelKind kind,
    VideoPlayerController controller,
  ) {
    switch (kind) {
      case _VideoSidePanelKind.speed:
        return _buildSpeedSidePanel();
      case _VideoSidePanelKind.settings:
        return _buildVideoQuickSettingsSheet();
      case _VideoSidePanelKind.subtitle:
        return _buildVideoQuickSettingsSheet(
          groups: const <settings_dest.VideoGroup>[
            settings_dest.VideoGroup.subtitle,
          ],
        );
      case _VideoSidePanelKind.audio:
        return _buildVideoQuickSettingsSheet(
          groups: const <settings_dest.VideoGroup>[
            settings_dest.VideoGroup.audio,
          ],
        );
      case _VideoSidePanelKind.chapters:
        return _buildChapterSidePanel(controller);
      case _VideoSidePanelKind.quality:
        return _buildQualitySidePanel(controller);
      case _VideoSidePanelKind.danmakuMatch:
        return _buildDanmakuMatchSidePanel();
      case _VideoSidePanelKind.statistics:
        return _buildVideoStatisticsPanel();
      case _VideoSidePanelKind.sidebarStyle:
        final VideoPortraitLayoutKind portraitKind = _portraitLayoutKind(
          context,
        );
        final ResolvedVideoSidebarPalette palette = resolveVideoSidebarPalette(
          context,
          _sidebarStylePref,
          isLandscape: portraitKind == VideoPortraitLayoutKind.none,
        );
        return VideoSidebarCustomizerPanel(
          config: _sidebarStylePref,
          resolvedPalette: palette,
          side: _sidebarSidePref,
          autoReturnSeconds: _sidebarAutoReturnSecondsPref,
          defaultTab: _sidebarDefaultTabPref,
          showSideControl: portraitKind == VideoPortraitLayoutKind.none,
          compactTopSheet: portraitKind == VideoPortraitLayoutKind.stacked,
          onConfigChanged: (VideoSidebarStyleConfig next) {
            _rebuild(() => _sidebarStylePref = next);
            unawaited(appModel.setVideoSidebarStyle(next));
          },
          onSideChanged: (VideoSidebarSide next) {
            _rebuild(() => _sidebarSidePref = next);
            unawaited(appModel.setVideoSidebarSide(next));
          },
          onAutoReturnChanged: (int seconds) {
            _rebuild(() => _sidebarAutoReturnSecondsPref = seconds);
            unawaited(appModel.setVideoSidebarAutoReturnSeconds(seconds));
          },
          onDefaultTabChanged: (VideoSidebarDefaultTab tab) {
            _rebuild(() => _sidebarDefaultTabPref = tab);
            unawaited(appModel.setVideoSidebarDefaultTab(tab));
          },
          onResetToTheme: () {
            final VideoSidebarStyleConfig reset = _sidebarStylePref
                .resetToTheme();
            _rebuild(() => _sidebarStylePref = reset);
            unawaited(appModel.setVideoSidebarStyle(reset));
          },
          onClose: _hideVideoSidePanel,
        );
    }
  }

  Widget _buildVideoSidePanelOverlay(VideoPlayerController controller) {
    return Positioned.fill(
      child: ValueListenableBuilder<_VideoSidePanelState?>(
        valueListenable: _videoSidePanel,
        builder: (BuildContext context, _VideoSidePanelState? panelState, __) {
          if (panelState == null) return const SizedBox.shrink();
          // Phase G3: while the live visual gesture editor is open, keep the
          // side panel state mounted (so draft gesture dialogs & awaiters stay
          // alive) while hiding it visually and from hit-testing.
          return ValueListenableBuilder<VideoMiniSurface>(
            valueListenable: _miniSurface,
            builder:
                (BuildContext context, VideoMiniSurface surface, Widget? _) {
                  final bool hiddenForPip =
                      surface == VideoMiniSurface.pictureInPicture;
                  return ValueListenableBuilder<_VideoTouchEditorSession?>(
                    valueListenable: _touchGestureEditorSession,
                    builder:
                        (
                          BuildContext context,
                          _VideoTouchEditorSession? editorSession,
                          Widget? _,
                        ) {
                          final bool hidden =
                              editorSession != null || hiddenForPip;
                          final Widget panelContent = PanelFocusScope(
                            visible: !hidden,
                            restoreFocus: () => _focusOwnership.reclaim(
                              FocusReclaimCause.overlayClosed,
                            ),
                            child: _buildVideoSidePanelContent(
                              panelState,
                              controller,
                            ),
                          );
                          final bool isSidebarCustomizer =
                              panelState.kind ==
                              _VideoSidePanelKind.sidebarStyle;
                          final VideoPortraitLayoutKind portraitKind =
                              _portraitLayoutKind(context);
                          final bool isStackedCustomizer =
                              isSidebarCustomizer &&
                              portraitKind == VideoPortraitLayoutKind.stacked;
                          return Offstage(
                            offstage: hidden,
                            child: isStackedCustomizer
                                ? panelContent
                                : Stack(
                                    fit: StackFit.expand,
                                    children: <Widget>[
                                      GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: _hideVideoSidePanel,
                                      ),
                                      panelContent,
                                    ],
                                  ),
                          );
                        },
                  );
                },
          );
        },
      ),
    );
  }

  /// 面板切换条成员：字幕 / 音频 / 章节（有章节时）/ 画质（有可选档时）/ 统计（在计
  /// 观看统计时）/ 设置。
  /// 倍速与弹幕手动匹配是一次性的小弹层，不进切换条。
  List<_VideoSidePanelKind> _videoPanelSwitcherKinds() {
    return <_VideoSidePanelKind>[
      _VideoSidePanelKind.subtitle,
      // 网页档的音轨只有站点上报了才有（目前只有 Netflix）。
      if (!_webMode || (_controller?.audioTracks.isNotEmpty ?? false))
        _VideoSidePanelKind.audio,
      if (_hasChapters) _VideoSidePanelKind.chapters,
      if (_qualityCurrentLabel != null || _isYoutubeStream)
        _VideoSidePanelKind.quality,
      // 回看态 / 原盘菜单不建观看统计（[_ensureWatchTracker]），没有可看的数字。
      if (_watchTracker != null) _VideoSidePanelKind.statistics,
      _VideoSidePanelKind.settings,
    ];
  }

  /// 切换条上点了某个面板：原地换内容（停靠位不变），各面板打开时的副作用
  /// （画质懒解析）与按钮入口一致；字幕面板挂载时自己触发字幕源加载。
  void _switchVideoSidePanel(_VideoSidePanelKind kind) {
    final _VideoSidePanelState? current = _videoSidePanel.value;
    if (current == null || current.kind == kind) return;
    if (kind == _VideoSidePanelKind.quality &&
        _isYoutubeStream &&
        !_youtubeVariantsResolved &&
        !_youtubeVariantsLoading) {
      unawaited(_ensureYoutubeVariantsLoaded());
    }
    _videoSidePanel.value = _VideoSidePanelState(
      kind: kind,
      alignment: current.alignment,
    );
  }

  ReaderPanelSwitcher? _videoPanelSwitcher(_VideoSidePanelKind kind) {
    final List<_VideoSidePanelKind> kinds = _videoPanelSwitcherKinds();
    if (!kinds.contains(kind)) return null;
    return ReaderPanelSwitcher(
      items: <({String id, IconData icon, String label})>[
        for (final _VideoSidePanelKind k in kinds)
          (
            id: k.name,
            icon: _videoSidePanelIcon(k),
            label: _videoSidePanelTitle(k),
          ),
      ],
      // 整块面板随 [_videoSidePanel] 重建，当前项是固定值即可。
      current: AlwaysStoppedAnimation<String>(kind.name),
      onSelect: (String id) {
        for (final _VideoSidePanelKind k in kinds) {
          if (k.name == id) _switchVideoSidePanel(k);
        }
      },
    );
  }

  /// 单纯构造侧栏面板的「内容 + 定位」部分（不含 BUG-254 的点外关闭 barrier）。
  /// 字幕跳转列表已改 push-aside（TODO-314），不再经此 overlay 路径。
  ///
  /// 切换条成员共用同一个外壳实例：互换时外壳不重新进场，只有内容交叉淡入
  /// （与阅读器侧板原地换内容同款）。
  Widget _buildVideoSidePanelContent(
    _VideoSidePanelState panelState,
    VideoPlayerController controller,
  ) {
    final _VideoSidePanelKind kind = panelState.kind;
    if (kind == _VideoSidePanelKind.sidebarStyle) {
      return _buildSidebarCustomizerContent(controller);
    }
    final ReaderPanelSwitcher? switcher = _videoPanelSwitcher(kind);
    final bool member = switcher != null;
    // 设置面板顶上就是分类页签，不画大标题页头（反馈 nGxUGtYot9）；字幕 / 音频
    // 只有一个分组、统计面板首卡就是本次会话秒表，同样不画——切换条本身已经标明
    // 当前面板。
    final bool headerless =
        kind == _VideoSidePanelKind.settings ||
        kind == _VideoSidePanelKind.statistics ||
        kind == _VideoSidePanelKind.subtitle ||
        kind == _VideoSidePanelKind.audio;
    final Widget child = _buildVideoSidePanelChild(kind, controller);
    final Widget panel = VideoTranslucentSidePanel(
      key: member ? const ValueKey<String>('video-switchable-panel') : null,
      title: headerless ? null : _videoSidePanelTitle(kind),
      icon: _videoSidePanelIcon(kind),
      width: _videoSidePanelWidth(kind),
      alignment: panelState.alignment,
      // 切换条成员手机竖屏都改贴底面板（与阅读器设置面板同一判据）。
      bottomSheetWhenCompact: member,
      // 成片文字与控件背后不能透出字幕。
      opaque: member,
      switcher: switcher,
      onClose: _hideVideoSidePanel,
      child: member
          ? AnimatedSwitcher(
              duration: fushiMotionDuration(context, FushiMotion.medium),
              switchInCurve: FushiMotion.enter,
              switchOutCurve: FushiMotion.exit,
              layoutBuilder: (Widget? current, List<Widget> previous) => Stack(
                alignment: Alignment.topCenter,
                children: <Widget>[...previous, if (current != null) current],
              ),
              child: KeyedSubtree(
                key: ValueKey<String>('video-panel-${kind.name}'),
                child: child,
              ),
            )
          : child,
    );
    if (!member) return panel;
    return FushiAppUiScale(scale: _videoUiScale, child: panel);
  }

  /// Positions the live `Customize sidebar` panel so it NEVER covers the open
  /// Sidebar:
  /// - Landscape: dynamically tracks the OPPOSITE side of `_sidebarSidePref`
  ///   and reserves exact clearance when `Translucent` overlay mode is active.
  /// - Portrait `split`: anchors in the left video column.
  /// - Portrait `stacked` (360dp phone): compact top sheet over the video band
  ///   leaving the bottom subtitle list live-visible and interactive.
  Widget _buildSidebarCustomizerContent(VideoPlayerController controller) {
    final VideoPortraitLayoutKind portraitKind = _portraitLayoutKind(context);
    final Size screen = MediaQuery.sizeOf(context);
    final EdgeInsets pad = MediaQuery.paddingOf(context);
    final ColorScheme cs = Theme.of(context).colorScheme;
    final Widget body = _buildVideoSidePanelChild(
      _VideoSidePanelKind.sidebarStyle,
      controller,
    );

    if (portraitKind == VideoPortraitLayoutKind.stacked) {
      final double sheetHeight = (screen.height * 0.44).clamp(240.0, 360.0);
      return Stack(
        fit: StackFit.expand,
        children: <Widget>[
          Positioned(
            key: const ValueKey<String>('video-sidebar-customizer-top-sheet'),
            top: 0,
            left: 0,
            right: 0,
            height: sheetHeight,
            child: Material(
              elevation: 8,
              color: cs.surfaceContainerLow,
              borderRadius: const BorderRadius.vertical(
                bottom: Radius.circular(18),
              ),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: EdgeInsets.only(
                  top: pad.top,
                  left: pad.left,
                  right: pad.right,
                ),
                child: body,
              ),
            ),
          ),
        ],
      );
    }

    if (portraitKind == VideoPortraitLayoutKind.split) {
      final double splitPaneWidth = (screen.width * 0.42).clamp(280.0, 420.0);
      final double available = (screen.width - splitPaneWidth - 20.0).clamp(
        240.0,
        360.0,
      );
      return VideoTranslucentSidePanel(
        key: const ValueKey<String>('video-sidebar-customizer-shell'),
        title: null,
        icon: FushiIcons.appearance,
        width: available,
        alignment: Alignment.centerLeft,
        bottomSheetWhenCompact: false,
        opaque: true,
        onClose: _hideVideoSidePanel,
        child: body,
      );
    }

    // Landscape: ALWAYS opposite the docked Sidebar!
    final bool sidebarOnRight = _sidebarSidePref == VideoSidebarSide.right;
    final Alignment liveAlignment = sidebarOnRight
        ? Alignment.centerLeft
        : Alignment.centerRight;
    final ResolvedVideoSidebarPalette sidebarPalette =
        resolveVideoSidebarPalette(
          context,
          _sidebarStylePref,
          isLandscape: true,
        );
    final bool reserveOverlaySidebar =
        sidebarPalette.usesOverlayMode && _isSidebarOpen;
    final double sidebarColWidth = reserveOverlaySidebar
        ? _currentSidebarColumnWidth(context)
        : 0.0;
    final double panelWidth = reserveOverlaySidebar
        ? (screen.width - sidebarColWidth - 24.0).clamp(220.0, 336.0)
        : _videoSidePanelWidth(_VideoSidePanelKind.sidebarStyle);

    final Widget panel = VideoTranslucentSidePanel(
      key: const ValueKey<String>('video-sidebar-customizer-shell'),
      title: null,
      icon: FushiIcons.appearance,
      width: panelWidth,
      alignment: liveAlignment,
      bottomSheetWhenCompact: false,
      opaque: true,
      onClose: _hideVideoSidePanel,
      child: body,
    );

    if (!reserveOverlaySidebar) return panel;
    return Padding(
      key: const ValueKey<String>('video-sidebar-customizer-overlay-clearance'),
      padding: EdgeInsets.only(
        left: sidebarOnRight ? 0 : sidebarColWidth + 12.0,
        right: sidebarOnRight ? sidebarColWidth + 12.0 : 0,
      ),
      child: panel,
    );
  }
}

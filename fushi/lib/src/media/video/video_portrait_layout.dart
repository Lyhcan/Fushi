import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:fushi/src/media/video/subtitle_transcript_text.dart';
import 'package:fushi/src/media/video/video_orientation_policy.dart';
import 'package:fushi/src/media/video/video_swipe_lookup_overlay_state.dart';
import 'package:fushi/src/utils/adaptive/adaptive_widgets.dart';
import 'package:fushi/src/utils/components/fushi_animated_size.dart';
import 'package:fushi/src/utils/components/fushi_floating_toolbar.dart';
import 'package:fushi/src/utils/components/fushi_motion_tokens.dart';
import 'package:fushi/src/utils/components/fushi_staggered_entrance.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_chips.dart';
import 'package:fushi/src/utils/components/glass/fushi_icon.dart';
import 'package:fushi/src/utils/misc/platform_utils.dart'
    show HorizontalDragScrollable;
import 'package:fushi_audio/fushi_audio.dart' show AudioCue;

/// 竖屏学习版式下半屏的页签（拍板台 P9AS-fvjJh 设计图 B）。
enum VideoPortraitTab { subtitles, episodes, chapters, comments, chat }

/// 页签描述：页面层按当前视频有没有选集 / 章节决定给哪几个。
class VideoPortraitTabSpec {
  const VideoPortraitTabSpec({
    required this.tab,
    required this.icon,
    required this.label,
    required this.builder,
  });

  final VideoPortraitTab tab;
  final IconData icon;
  final String label;

  /// 页签内容。[insets] 是内容要让出的边距（顶部安全区 / 底部浮动工具栏 + 底部安全区），
  /// 列表类内容应把它当作滚动区的内边距，让最后一行能滚到工具栏上方。
  final Widget Function(BuildContext context, EdgeInsets insets) builder;
}

/// 竖屏学习版式（拍板台 P9AS-fvjJh 设计图 A / B，平板分栏见第 6 点）。
///
/// * [VideoPortraitLayoutKind.stacked]（手机）：视频按比例贴顶（控件只盖在这一条上），
///   下面是当前句大字、页签面板，底部一条纯图标浮动工具栏。
/// * [VideoPortraitLayoutKind.split]（平板竖屏，宽 ≥ 600dp）：左边视频 + 当前句 + 工具栏，
///   右边页签面板。
///
/// 只管几何与进场动效；内容全由页面层传入（视频 / 当前句 / 页签 / 工具栏），这里不碰
/// 播放器。视频条高度与页面层算查词卡停靠位置用同一个 [videoPortraitVideoBottom]。
class VideoPortraitLayout extends StatelessWidget {
  const VideoPortraitLayout({
    required this.kind,
    required this.video,
    required this.currentCue,
    required this.pane,
    required this.toolbar,
    this.videoAspectRatio,
    super.key,
  }) : assert(kind != VideoPortraitLayoutKind.none);

  final VideoPortraitLayoutKind kind;
  final Widget video;
  final double? videoAspectRatio;

  /// 当前句大字（[VideoPortraitCurrentCue]）。
  final Widget currentCue;

  /// 页签面板（[VideoPortraitPane]），收到的边距由本组件决定。
  final Widget Function(EdgeInsets insets) pane;

  /// 底部浮动工具栏。
  final Widget toolbar;

  /// 浮动工具栏占的高度（含上下留白），页签内容据此让位。
  static const double toolbarReserve = 76;

  @override
  Widget build(BuildContext context) {
    final Size screen = MediaQuery.sizeOf(context);
    final EdgeInsets padding = MediaQuery.paddingOf(context);
    final double videoBottom = videoPortraitVideoBottom(
      kind: kind,
      screen: screen,
      topInset: padding.top,
      videoAspectRatio: videoAspectRatio,
    );
    final Widget strip = ColoredBox(
      key: const ValueKey<String>('video-portrait-strip'),
      color: Colors.black,
      child: Padding(
        padding: EdgeInsets.only(top: padding.top),
        child: SizedBox(
          height: videoBottom - padding.top,
          width: double.infinity,
          child: video,
        ),
      ),
    );
    final Widget floatingToolbar = Padding(
      padding: EdgeInsets.only(bottom: padding.bottom + 12),
      child: Center(child: toolbar),
    );
    final Color surface = Theme.of(context).colorScheme.surface;
    return FushiEntranceScope(
      child: ColoredBox(
        color: surface,
        child: switch (kind) {
          VideoPortraitLayoutKind.split => Row(
            key: const ValueKey<String>('video-portrait-split'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    strip,
                    Expanded(
                      child: FushiStaggeredEntrance(
                        index: 0,
                        child: SingleChildScrollView(child: currentCue),
                      ),
                    ),
                    FushiStaggeredEntrance(index: 2, child: floatingToolbar),
                  ],
                ),
              ),
              SizedBox(
                width: videoPortraitSplitPaneWidth(screen.width),
                child: FushiStaggeredEntrance(
                  index: 1,
                  child: pane(
                    EdgeInsets.only(top: padding.top, bottom: padding.bottom),
                  ),
                ),
              ),
            ],
          ),
          _ => Column(
            key: const ValueKey<String>('video-portrait-stacked'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              strip,
              FushiStaggeredEntrance(index: 0, child: currentCue),
              Expanded(
                child: Stack(
                  children: <Widget>[
                    Positioned.fill(
                      child: FushiStaggeredEntrance(
                        index: 1,
                        child: pane(
                          EdgeInsets.only(
                            bottom: padding.bottom + toolbarReserve,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: FushiStaggeredEntrance(
                        index: 2,
                        child: floatingToolbar,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        },
      ),
    );
  }
}

/// 当前句大字（设计图 A）：跟着播放走，点字从该字起查词（与字幕列表行同一套逐字命中
/// [SubtitleTranscriptText]），点空白跳回本句开头。没有当前句时显示 [emptyHint]。
class VideoPortraitCurrentCue extends StatelessWidget {
  const VideoPortraitCurrentCue({
    required this.listenable,
    required this.currentCue,
    required this.onLookup,
    required this.onTapCue,
    required this.emptyHint,
    this.swipeLookupListenable,
    this.fontFamily,
    this.fontSize = 22,
    super.key,
  });

  /// 当前句变化时通知（页面层传播放器）。
  final Listenable listenable;
  final AudioCue? Function() currentCue;
  final void Function(AudioCue cue, int graphemeIndex, Rect anchor) onLookup;
  final void Function(AudioCue cue) onTapCue;
  final String emptyHint;

  /// Phase G4: isolated 120 Hz Swipe-to-Lookup highlight & frozen-cue snapshot.
  final ValueListenable<VideoSwipeLookupOverlayState?>? swipeLookupListenable;
  final String? fontFamily;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ValueListenable<VideoSwipeLookupOverlayState?>? swipe =
        swipeLookupListenable;
    final Listenable merged = swipe == null
        ? listenable
        : Listenable.merge(<Listenable>[listenable, swipe]);
    return ListenableBuilder(
      listenable: merged,
      builder: (BuildContext context, Widget? _) {
        final VideoSwipeLookupOverlayState? swipeState = swipe?.value;
        // Blindagem #3: keep the frozen snapshot visible even when
        // autoPause == false and live playback cues change.
        final AudioCue? cue = swipeState?.cue ?? currentCue();
        final String text = cue?.text.trim() ?? '';
        final AudioCue? shown = text.isEmpty ? null : cue;
        final Key contentKey = shown == null
            ? const ValueKey<String>('video-portrait-cue-empty')
            : ValueKey<String>('video-portrait-cue-${shown.startMs}');

        VideoSwipeLookupHighlightSpec? swipeSpec;
        Color accentColor = theme.colorScheme.primary;
        if (swipeState != null && shown != null) {
          final int leadingTrim =
              shown.text.length - shown.text.trimLeft().length;
          final int start = (swipeState.graphemeStart - leadingTrim).clamp(
            0,
            text.length,
          );
          final int count = (swipeState.graphemeEnd - swipeState.graphemeStart)
              .clamp(0, 128);
          accentColor = resolveVideoSwipeLookupHighlightColor(
            swipeState.color,
            theme.colorScheme,
            customColorArgb: swipeState.customColorArgb,
          );
          swipeSpec = VideoSwipeLookupHighlightSpec(
            start: start,
            count: count,
            style: swipeState.style,
            color: accentColor,
            dimmed: swipeState.isCancelling,
          );
        }

        final Widget content = shown == null
            ? Text(
                emptyHint,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            : SubtitleTranscriptText(
                text: text,
                style: TextStyle(
                  fontSize: fontSize,
                  height: 1.45,
                  fontFamily: fontFamily,
                  color: theme.colorScheme.onSurface,
                  fontWeight: FontWeight.w500,
                ),
                swipeLookupHighlight: swipeSpec,
                onLookup: (int index, Rect anchor) =>
                    onLookup(shown, index, anchor),
                onBackgroundTap: () => onTapCue(shown),
              );
        final bool allowPeekSlot =
            swipeState != null && swipeState.showPeekOffsetBadge;
        final bool showCancel =
            swipeState != null &&
            swipeState.showCancelPill &&
            swipeState.isCancelling;
        final bool showLeftEdge =
            swipeState != null &&
            swipeState.showEdgeIndicator &&
            swipeState.edgeDirection < 0 &&
            swipeState.edgeTension > 0.02;
        final bool showRightEdge =
            swipeState != null &&
            swipeState.showEdgeIndicator &&
            swipeState.edgeDirection > 0 &&
            swipeState.edgeTension > 0.02;
        return Padding(
          key: const ValueKey<String>('video-portrait-current-cue'),
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (allowPeekSlot || showCancel)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      if (allowPeekSlot)
                        VideoSwipeLookupPeekBadgeSlot(
                          visible: swipeState.peekCueOffset != 0,
                          offset: swipeState.peekCueOffset,
                          accentColor: accentColor,
                          padding: EdgeInsets.only(
                            bottom: 6,
                            right: showCancel ? 6 : 0,
                          ),
                        ),
                      if (showCancel)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 6),
                          child: VideoSwipeLookupCancelPill(),
                        ),
                    ],
                  ),
                ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  if (showLeftEdge)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: VideoSwipeLookupEdgeBadge(
                        direction: -1,
                        tension: swipeState.edgeTension,
                        accentColor: accentColor,
                      ),
                    ),
                  Expanded(
                    child: FushiAnimatedSize(
                      duration: fushiMotionDuration(context, FushiMotion.short),
                      curve: FushiMotion.standard,
                      alignment: Alignment.topCenter,
                      child: AnimatedSwitcher(
                        duration: fushiMotionDuration(
                          context,
                          FushiMotion.short,
                        ),
                        switchInCurve: FushiMotion.enter,
                        switchOutCurve: FushiMotion.exit,
                        layoutBuilder:
                            (Widget? current, List<Widget> previous) => Stack(
                              alignment: Alignment.topLeft,
                              children: <Widget>[
                                ...previous,
                                if (current != null) current,
                              ],
                            ),
                        child: Align(
                          key: contentKey,
                          alignment: Alignment.topLeft,
                          child: content,
                        ),
                      ),
                    ),
                  ),
                  if (showRightEdge)
                    Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: VideoSwipeLookupEdgeBadge(
                        direction: 1,
                        tension: swipeState.edgeTension,
                        accentColor: accentColor,
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 页签面板（设计图 B）：少于 3 个页签且宽度充裕时使用分段按钮
/// （[adaptiveSegmentedButton]）；3+ 页签或窄屏（如 360 dp 同时展示字幕/选集/章节/
/// 评论/聊天）时自动切换为可横拖的紧凑胶囊条（[FushiChoiceChip]），避免任何标签截断
/// 或溢出。
class VideoPortraitPane extends StatefulWidget {
  const VideoPortraitPane({
    required this.tabs,
    required this.selected,
    required this.onSelect,
    required this.insets,
    this.trailing = const <Widget>[],
    this.onLongPressTabBar,
    this.surfaceColor,
    super.key,
  });

  final List<VideoPortraitTabSpec> tabs;
  final ValueListenable<VideoPortraitTab> selected;
  final ValueChanged<VideoPortraitTab> onSelect;
  final EdgeInsets insets;

  /// 页签行尾部的动作（如待制卡列表入口）。
  final List<Widget> trailing;

  /// Optional long-press callback on the tab bar (clean-mode escape hatch to
  /// reopen `Customize sidebar`).
  final VoidCallback? onLongPressTabBar;

  /// Optional resolved surface color matching the selected sidebar preset.
  final Color? surfaceColor;

  @override
  State<VideoPortraitPane> createState() => _VideoPortraitPaneState();
}

class _VideoPortraitPaneState extends State<VideoPortraitPane> {
  final Map<VideoPortraitTab, GlobalKey> _chipKeys =
      <VideoPortraitTab, GlobalKey>{};

  @override
  void initState() {
    super.initState();
    widget.selected.addListener(_onSelectedChanged);
  }

  @override
  void didUpdateWidget(VideoPortraitPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.selected, widget.selected)) {
      oldWidget.selected.removeListener(_onSelectedChanged);
      widget.selected.addListener(_onSelectedChanged);
    }
  }

  @override
  void dispose() {
    widget.selected.removeListener(_onSelectedChanged);
    super.dispose();
  }

  void _onSelectedChanged() {
    final VideoPortraitTab active = widget.selected.value;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final BuildContext? ctx = _chipKeys[active]?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.5,
          duration: fushiMotionDuration(context, FushiMotion.short),
          curve: FushiMotion.standard,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final List<VideoPortraitTabSpec> tabs = widget.tabs;
    final List<Widget> trailing = widget.trailing;
    final EdgeInsets insets = widget.insets;
    return ValueListenableBuilder<VideoPortraitTab>(
      valueListenable: widget.selected,
      builder: (BuildContext context, VideoPortraitTab value, Widget? _) {
        final VideoPortraitTabSpec spec = tabs.firstWhere(
          (VideoPortraitTabSpec s) => s.tab == value,
          orElse: () => tabs.first,
        );
        final Widget paneBody = Padding(
          padding: EdgeInsets.only(top: insets.top),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (tabs.length > 1 || trailing.isNotEmpty)
                GestureDetector(
                  key: const ValueKey<String>('video-portrait-tab-bar'),
                  behavior: HitTestBehavior.translucent,
                  onLongPress: widget.onLongPressTabBar,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                    child: Row(
                      children: <Widget>[
                        if (tabs.length > 1)
                          Expanded(
                            child: LayoutBuilder(
                              builder: (BuildContext context, BoxConstraints box) {
                                final bool useScrollableChips =
                                    tabs.length >= 3 ||
                                    box.maxWidth < tabs.length * 110;
                                if (!useScrollableChips) {
                                  return adaptiveSegmentedButton<
                                    VideoPortraitTab
                                  >(
                                    context: context,
                                    segments: <ButtonSegment<VideoPortraitTab>>[
                                      for (final VideoPortraitTabSpec s in tabs)
                                        ButtonSegment<VideoPortraitTab>(
                                          value: s.tab,
                                          icon: Icon(s.icon),
                                          label: Text(
                                            s.label,
                                            key: ValueKey<String>(
                                              'video-portrait-tab-${s.tab.name}',
                                            ),
                                          ),
                                        ),
                                    ],
                                    selected: <VideoPortraitTab>{spec.tab},
                                    onSelectionChanged:
                                        (Set<VideoPortraitTab> next) {
                                          if (next.isNotEmpty) {
                                            widget.onSelect(next.first);
                                          }
                                        },
                                  );
                                }
                                return HorizontalDragScrollable(
                                  child: SingleChildScrollView(
                                    key: const ValueKey<String>(
                                      'video-portrait-tab-strip',
                                    ),
                                    scrollDirection: Axis.horizontal,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        for (
                                          int i = 0;
                                          i < tabs.length;
                                          i++
                                        ) ...<Widget>[
                                          if (i > 0) const SizedBox(width: 6),
                                          FushiChoiceChip(
                                            key: _chipKeys.putIfAbsent(
                                              tabs[i].tab,
                                              GlobalKey.new,
                                            ),
                                            avatar: FushiIcon(
                                              tabs[i].icon,
                                              size: 16,
                                            ),
                                            label: Text(
                                              tabs[i].label,
                                              key: ValueKey<String>(
                                                'video-portrait-tab-${tabs[i].tab.name}',
                                              ),
                                              maxLines: 1,
                                              softWrap: false,
                                            ),
                                            selected: tabs[i].tab == spec.tab,
                                            showCheckmark: false,
                                            visualDensity:
                                                VisualDensity.compact,
                                            materialTapTargetSize:
                                                MaterialTapTargetSize
                                                    .shrinkWrap,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 2,
                                            ),
                                            onSelected: (bool _) =>
                                                widget.onSelect(tabs[i].tab),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          )
                        else
                          const Spacer(),
                        ...trailing,
                      ],
                    ),
                  ),
                ),
              Expanded(
                child: AnimatedSwitcher(
                  duration: fushiMotionDuration(context, FushiMotion.medium),
                  switchInCurve: FushiMotion.enter,
                  switchOutCurve: FushiMotion.exit,
                  child: KeyedSubtree(
                    key: ValueKey<String>(
                      'video-portrait-pane-${spec.tab.name}',
                    ),
                    child: spec.builder(
                      context,
                      EdgeInsets.only(bottom: insets.bottom),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
        if (widget.surfaceColor == null) return paneBody;
        return ColoredBox(color: widget.surfaceColor!, child: paneBody);
      },
    );
  }
}

/// 竖屏学习版式底部的纯图标浮动工具栏（设计图 A）：文字只进 tooltip 与 Semantics，
/// 命中区由 [FushiFloatingToolbar] 保证 ≥ 48dp。
Widget videoPortraitToolbar({required List<FushiToolbarItem> items}) {
  return FushiFloatingToolbar(
    key: const ValueKey<String>('video-portrait-toolbar'),
    groups: <List<FushiToolbarItem>>[items],
  );
}

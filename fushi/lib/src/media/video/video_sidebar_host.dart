import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/video/video_sidebar_policy.dart';
import 'package:fushi/src/media/video/video_sidebar_style_theme.dart';
import 'package:fushi/src/media/video/video_subtitle_jump_panel.dart'
    show VideoSubtitleJumpPanel;
import 'package:fushi/src/utils/adaptive/adaptive_platform.dart';
import 'package:fushi/src/utils/components/fushi_design_tokens.dart';
import 'package:fushi/src/utils/components/fushi_motion_tokens.dart';
import 'package:fushi/src/utils/components/fushi_press_scale.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_buttons.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_lists.dart';
import 'package:fushi/src/utils/components/glass/fushi_icon.dart';
import 'package:fushi/src/utils/fushi_icons.dart';
import 'package:fushi/src/utils/misc/platform_utils.dart'
    show HorizontalDragScrollable;
import 'package:material_ui/material_ui.dart';

/// Tabs hosted inside the unified landscape push-aside player sidebar.
enum VideoSidebarTab { subtitles, comments, chat }

/// Builder signature for the active sidebar tab content.
///
/// When the host renders the multi-tab strip, [panelOnClose] is `null` so
/// inner panels do not draw a duplicate close button, and [bodySafeInsets]
/// carries only the remaining bottom safe-area inset.
typedef VideoSidebarBodyBuilder =
    Widget Function(
      BuildContext context,
      VideoSidebarTab tab,
      EdgeInsets bodySafeInsets,
      VoidCallback? panelOnClose,
    );

/// Unified landscape push-aside sidebar host.
///
/// Keeps non-YouTube / non-chat playback 100% uncluttered: when
/// [availableTabs] contains only a single tab (`subtitles`), it delegates
/// straight to [bodyBuilder] with no extra tab strip chrome. When `comments`
/// and/or `chat` are available, it displays a compact horizontal tab strip
/// aligned with one shared close button over
/// [VideoSubtitleJumpPanel.columnSurfaceColor].
class VideoSidebarHost extends StatelessWidget {
  const VideoSidebarHost({
    super.key,
    required this.activeTab,
    required this.availableTabs,
    required this.onSelectTab,
    required this.onClose,
    required this.width,
    required this.colorScheme,
    required this.bodyBuilder,
    this.safeAreaInsets = EdgeInsets.zero,
    this.side = VideoSidebarSide.right,
    this.isLiveChatRealtime = false,
    this.commentsCountText,
    this.fontSize = 14,
    this.resolvedPalette,
    this.onCustomizeSidebar,
  });

  final VideoSidebarTab activeTab;
  final List<VideoSidebarTab> availableTabs;
  final ValueChanged<VideoSidebarTab> onSelectTab;
  final VoidCallback onClose;
  final double width;
  final ColorScheme colorScheme;
  final EdgeInsets safeAreaInsets;
  final VideoSidebarSide side;
  final VideoSidebarBodyBuilder bodyBuilder;

  /// Shows a subtle live dot on the `Chat` tab when realtime chat is active.
  final bool isLiveChatRealtime;

  /// Optional compact count text displayed subtly inside the `Comments` tab.
  final String? commentsCountText;

  final double fontSize;

  /// Optional resolved appearance palette shared across all sidebar tabs.
  final ResolvedVideoSidebarPalette? resolvedPalette;

  /// Optional callback invoked on long-pressing the tab strip (clean-mode
  /// escape hatch to reopen `Customize sidebar`).
  final VoidCallback? onCustomizeSidebar;

  @override
  Widget build(BuildContext context) {
    final List<VideoSidebarTab> tabs = availableTabs.isEmpty
        ? const <VideoSidebarTab>[VideoSidebarTab.subtitles]
        : availableTabs;
    final VideoSidebarTab resolvedTab = tabs.contains(activeTab)
        ? activeTab
        : tabs.first;
    final ResolvedVideoSidebarPalette? palette = resolvedPalette;
    final bool hasCustomPalette = palette != null && !palette.isFollowTheme;
    final bool isLeft = side == VideoSidebarSide.left;
    final Border? overlayBorder = (palette?.usesOverlayMode == true)
        ? Border(
            left: isLeft
                ? BorderSide.none
                : BorderSide(color: palette!.dividerColor),
            right: isLeft
                ? BorderSide(color: palette!.dividerColor)
                : BorderSide.none,
          )
        : null;

    // Zero chrome overhead outside YouTube/Chat: identical to the legacy
    // standalone subtitle sidebar.
    if (tabs.length <= 1) {
      final Widget body = bodyBuilder(
        context,
        resolvedTab,
        safeAreaInsets,
        onClose,
      );
      if (overlayBorder == null && !hasCustomPalette) return body;
      return DecoratedBox(
        decoration: BoxDecoration(border: overlayBorder),
        child: hasCustomPalette
            ? Theme(
                data: Theme.of(
                  context,
                ).copyWith(colorScheme: palette.harmonizedColorScheme),
                child: body,
              )
            : body,
      );
    }

    final Color surface = hasCustomPalette
        ? palette.surfaceColor
        : VideoSubtitleJumpPanel.columnSurfaceColor(
            context,
            colorScheme: colorScheme,
          );
    final ColorScheme effectiveScheme = hasCustomPalette
        ? palette.harmonizedColorScheme
        : colorScheme;
    final EdgeInsets bodyInsets = EdgeInsets.only(
      bottom: safeAreaInsets.bottom,
    );

    final Widget host = Material(
      type: MaterialType.transparency,
      child: Container(
        key: const ValueKey<String>('video-sidebar-host'),
        width: width + safeAreaInsets.horizontal,
        padding: EdgeInsets.only(
          top: safeAreaInsets.top,
          left: safeAreaInsets.left,
          right: safeAreaInsets.right,
        ),
        decoration: BoxDecoration(color: surface, border: overlayBorder),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            GestureDetector(
              key: const ValueKey<String>('video-sidebar-tab-strip'),
              behavior: HitTestBehavior.translucent,
              onLongPress: onCustomizeSidebar,
              child: _buildTopStrip(
                context,
                tabs,
                resolvedTab,
                effectiveScheme: effectiveScheme,
              ),
            ),
            FushiDividerControl(
              height: 1,
              color: hasCustomPalette ? palette.dividerColor : null,
            ),
            Expanded(
              child: bodyBuilder(context, resolvedTab, bodyInsets, null),
            ),
          ],
        ),
      ),
    );
    if (!hasCustomPalette) return host;
    return Theme(
      data: Theme.of(context).copyWith(colorScheme: effectiveScheme),
      child: host,
    );
  }

  Widget _buildTopStrip(
    BuildContext context,
    List<VideoSidebarTab> tabs,
    VideoSidebarTab resolvedTab, {
    required ColorScheme effectiveScheme,
  }) {
    final bool glass = isGlassDesign(context);
    final bool isLeft = side == VideoSidebarSide.left;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final bool isCompact = constraints.maxWidth < 280.0;
        final EdgeInsets stripPadding = isCompact
            ? (isLeft
                  ? EdgeInsets.fromLTRB(glass ? 4 : 2, 0, 4, 0)
                  : EdgeInsets.fromLTRB(4, 0, glass ? 4 : 2, 0))
            : (isLeft
                  ? const EdgeInsets.fromLTRB(6, 0, 8, 0)
                  : const EdgeInsets.fromLTRB(8, 0, 6, 0));
        final double beforeDivider = isCompact ? 2.0 : 6.0;
        final double afterDivider = isCompact ? (glass ? 4.0 : 1.0) : 6.0;
        final double tabGap = isCompact ? 2.0 : 4.0;

        final Widget tabsStrip = Expanded(
          child: _ScrollableTabStrip(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (int i = 0; i < tabs.length; i++) ...<Widget>[
                  if (i > 0) SizedBox(width: tabGap),
                  _buildTabItem(
                    context,
                    tabs[i],
                    selected: tabs[i] == resolvedTab,
                    compact: isCompact,
                    effectiveScheme: effectiveScheme,
                  ),
                ],
              ],
            ),
          ),
        );

        final Widget divider = Container(
          width: 1,
          height: 22,
          color: effectiveScheme.outlineVariant.withValues(alpha: 0.45),
        );

        final Widget closeButton = glass
            ? ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 48, minHeight: 44),
                child: FushiTextButton(
                  key: const ValueKey<String>('video-sidebar-close'),
                  onPressed: onClose,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    tapTargetSize: MaterialTapTargetSize.padded,
                  ),
                  child: Text(t.video_live_chat_done),
                ),
              )
            : FushiIconButtonControl(
                key: const ValueKey<String>('video-sidebar-close'),
                tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                icon: const FushiIcon(FushiIcons.close, size: 20),
                color: effectiveScheme.onSurface,
                style: IconButton.styleFrom(
                  fixedSize: const Size.square(36),
                  minimumSize: const Size.square(36),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.padded,
                  backgroundColor: FushiDesignTokens.of(
                    context,
                  ).surfaces.search,
                ),
                onPressed: onClose,
              );

        return Padding(
          padding: stripPadding,
          child: SizedBox(
            height: 48,
            child: Row(
              children: isLeft
                  ? <Widget>[
                      closeButton,
                      SizedBox(width: afterDivider),
                      divider,
                      SizedBox(width: beforeDivider),
                      tabsStrip,
                    ]
                  : <Widget>[
                      tabsStrip,
                      SizedBox(width: beforeDivider),
                      divider,
                      SizedBox(width: afterDivider),
                      closeButton,
                    ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildTabItem(
    BuildContext context,
    VideoSidebarTab tab, {
    required bool selected,
    required bool compact,
    ColorScheme? effectiveScheme,
  }) {
    final ColorScheme cs = effectiveScheme ?? colorScheme;
    final String label = switch (tab) {
      VideoSidebarTab.subtitles => t.video_sidebar_tab_subtitles,
      VideoSidebarTab.comments => t.video_comments_title,
      VideoSidebarTab.chat =>
        isLiveChatRealtime
            ? t.video_live_chat_live_title
            : t.video_sidebar_tab_chat,
    };
    final String? count =
        tab == VideoSidebarTab.comments &&
            commentsCountText != null &&
            commentsCountText!.isNotEmpty
        ? commentsCountText
        : null;
    final bool showLiveDot = tab == VideoSidebarTab.chat && isLiveChatRealtime;
    final Color fg = selected ? cs.onSurface : cs.onSurfaceVariant;
    final Duration duration = fushiMotionDuration(context, FushiMotion.short);

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: FushiPressScale(
        child: InkWell(
          key: ValueKey<String>('video-sidebar-tab-${tab.name}'),
          borderRadius: BorderRadius.circular(10),
          onTap: () {
            if (!selected) onSelectTab(tab);
          },
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: compact ? 5.0 : 10.0),
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (showLiveDot) ...<Widget>[
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: cs.error,
                          shape: BoxShape.circle,
                        ),
                      ),
                      SizedBox(width: compact ? 4.0 : 5.0),
                    ],
                    Text(
                      label,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        color: fg,
                        fontSize: compact
                            ? (fontSize - 1.5).clamp(11.0, 13.5)
                            : (fontSize - 0.5).clamp(11.5, 14.5),
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                    if (count != null) ...<Widget>[
                      SizedBox(width: compact ? 3.0 : 5.0),
                      Text(
                        count,
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          color: selected
                              ? cs.onSurface.withValues(alpha: 0.72)
                              : cs.onSurfaceVariant.withValues(alpha: 0.78),
                          fontSize: compact
                              ? (fontSize - 3.0).clamp(10.0, 11.5)
                              : (fontSize - 2.0).clamp(10.5, 12.5),
                          fontWeight: FontWeight.w500,
                          fontFeatures: const <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
                Positioned(
                  left: compact ? 1 : 2,
                  right: compact ? 1 : 2,
                  bottom: 0,
                  child: AnimatedContainer(
                    duration: duration,
                    curve: FushiMotion.standard,
                    height: 3,
                    decoration: BoxDecoration(
                      color: selected ? cs.primary : Colors.transparent,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(3),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ScrollableTabStrip extends StatefulWidget {
  const _ScrollableTabStrip({required this.child});

  final Widget child;

  @override
  State<_ScrollableTabStrip> createState() => _ScrollableTabStripState();
}

class _ScrollableTabStripState extends State<_ScrollableTabStrip> {
  static const double _kEdgeEpsilon = 1.0;
  static const double _kFadeWidth = 16.0;

  final ScrollController _scrollController = ScrollController();
  bool _fadeLeft = false;
  bool _fadeRight = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScrollChanged);
    _scheduleFadeSync();
  }

  @override
  void didUpdateWidget(covariant _ScrollableTabStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    _scheduleFadeSync();
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_onScrollChanged)
      ..dispose();
    super.dispose();
  }

  void _onScrollChanged() {
    if (!_scrollController.hasClients) return;
    _updateFade(_scrollController.position);
  }

  void _scheduleFadeSync() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _updateFade(_scrollController.position);
    });
  }

  void _updateFade(ScrollMetrics metrics) {
    final bool nextLeft =
        metrics.maxScrollExtent > _kEdgeEpsilon &&
        metrics.pixels > _kEdgeEpsilon;
    final bool nextRight =
        metrics.maxScrollExtent > _kEdgeEpsilon &&
        (metrics.maxScrollExtent - metrics.pixels) > _kEdgeEpsilon;
    if (nextLeft == _fadeLeft && nextRight == _fadeRight) return;
    if (!mounted) return;
    setState(() {
      _fadeLeft = nextLeft;
      _fadeRight = nextRight;
    });
  }

  @override
  Widget build(BuildContext context) {
    final Widget scrollable = NotificationListener<ScrollMetricsNotification>(
      onNotification: (ScrollMetricsNotification notification) {
        _updateFade(notification.metrics);
        return false;
      },
      child: HorizontalDragScrollable(
        child: SingleChildScrollView(
          controller: _scrollController,
          scrollDirection: Axis.horizontal,
          child: widget.child,
        ),
      ),
    );

    if (!_fadeLeft && !_fadeRight) {
      return scrollable;
    }

    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (Rect bounds) {
        final double stop = bounds.width <= 0
            ? 0.0
            : (_kFadeWidth / bounds.width).clamp(0.0, 0.25);
        final List<Color> colors;
        final List<double> stops;
        if (_fadeLeft && _fadeRight) {
          colors = const <Color>[
            Colors.transparent,
            Colors.white,
            Colors.white,
            Colors.transparent,
          ];
          stops = <double>[0.0, stop, 1.0 - stop, 1.0];
        } else if (_fadeLeft) {
          colors = const <Color>[Colors.transparent, Colors.white];
          stops = <double>[0.0, stop];
        } else {
          colors = const <Color>[Colors.white, Colors.transparent];
          stops = <double>[1.0 - stop, 1.0];
        }
        return LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: colors,
          stops: stops,
        ).createShader(bounds);
      },
      child: scrollable,
    );
  }
}

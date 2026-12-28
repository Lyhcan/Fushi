/// Minimalist horizontal shelf for externally opened and YouTube video history.
///
/// Renders cleanly across Portrait & Landscape viewports and all three themes
/// (`Material M3E`, `Cupertino / Glass`, and `Pure black dark (OLED)`).
/// Never adds overlay buttons on top of thumbnails; removal is exposed via
/// long-press / secondary-tap menu, and clearing history always prompts for
/// destructive confirmation.
library;

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/video/external/external_video_history_entry.dart';
import 'package:fushi/src/media/video/video_library_overview.dart'
    show formatVideoPosition;
import 'package:fushi/src/utils/adaptive/adaptive_platform.dart'
    show isGlassDesign;
import 'package:fushi/src/utils/components/fushi_continue_blocks.dart'
    show FushiBlockSectionTitle, FushiContinueBlocks;
import 'package:fushi/src/utils/components/fushi_design_tokens.dart';
import 'package:fushi/src/utils/components/fushi_hover_lift.dart';
import 'package:fushi/src/utils/components/fushi_m3e_overlays.dart'
    show FushiChoiceOption, showFushiChoiceDialog, showFushiConfirmDialog;
import 'package:fushi/src/utils/components/fushi_material_components.dart'
    show FushiCard;
import 'package:fushi/src/utils/components/fushi_press_scale.dart';
import 'package:fushi/src/utils/components/fushi_staggered_entrance.dart';
import 'package:fushi/src/utils/components/glass/fushi_apple_palette.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_buttons.dart';
import 'package:fushi/src/utils/components/glass/fushi_icon.dart';
import 'package:fushi/src/utils/components/section_swipe_navigator.dart'
    show SectionSwipeCascade;
import 'package:fushi/src/utils/fushi_icons.dart';
import 'package:fushi/src/utils/misc/platform_utils.dart'
    show HorizontalDragScrollable, desktopAwareScrollPhysics;
import 'package:fushi/src/utils/net/app_http_image.dart';
import 'package:material_ui/material_ui.dart';

enum _ExternalVideoMenuAction { resume, remove }

/// Formats the compact playback position/duration label for an external video.
String formatExternalVideoProgressLabel(
  ExternalVideoHistoryEntry entry, {
  required String fallbackExternalLabel,
}) {
  if (entry.lastPositionMs > 0 && entry.durationMs > 0) {
    return '${formatVideoPosition(entry.lastPositionMs)} / '
        '${formatVideoPosition(entry.durationMs)}';
  }
  if (entry.lastPositionMs > 0) {
    return formatVideoPosition(entry.lastPositionMs);
  }
  return externalVideoOriginLabel(
    entry,
    fallbackExternalLabel: fallbackExternalLabel,
  );
}

/// Shows the discrete context menu for an external video card (`Resume` /
/// `Remove from history`).
Future<void> showExternalVideoItemMenu({
  required BuildContext context,
  required ExternalVideoHistoryEntry entry,
  required VoidCallback onResume,
  required Future<void> Function() onRemove,
}) async {
  final _ExternalVideoMenuAction? picked =
      await showFushiChoiceDialog<_ExternalVideoMenuAction>(
        context: context,
        title: entry.title,
        options: <FushiChoiceOption<_ExternalVideoMenuAction>>[
          FushiChoiceOption<_ExternalVideoMenuAction>(
            value: _ExternalVideoMenuAction.resume,
            label: t.video_continue_watching,
            icon: FushiIcons.play,
          ),
          FushiChoiceOption<_ExternalVideoMenuAction>(
            value: _ExternalVideoMenuAction.remove,
            label: t.external_video_remove_from_history,
            icon: FushiIcons.delete,
          ),
        ],
      );
  if (picked == _ExternalVideoMenuAction.resume) {
    onResume();
  } else if (picked == _ExternalVideoMenuAction.remove) {
    await onRemove();
  }
}

/// Shared destructive confirmation dialog for clearing external video history.
Future<bool> confirmClearExternalVideoHistory(BuildContext context) {
  return showFushiConfirmDialog(
    context: context,
    title: t.external_video_clear_history,
    message: t.external_video_clear_history_confirm,
    confirmLabel: t.clear,
    icon: FushiIcons.deleteSweep,
    destructive: true,
  );
}

/// Dedicated `External & YouTube` horizontal shelf for Video Home.
class ExternalVideoHistoryShelf extends StatelessWidget {
  const ExternalVideoHistoryShelf({
    super.key,
    required this.entries,
    required this.onTapEntry,
    required this.onRemoveEntry,
    required this.onClearAll,
    this.controller,
  });

  final List<ExternalVideoHistoryEntry> entries;
  final ValueChanged<ExternalVideoHistoryEntry> onTapEntry;
  final Future<void> Function(ExternalVideoHistoryEntry entry) onRemoveEntry;
  final Future<void> Function() onClearAll;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) return const SizedBox.shrink();
    final FushiDesignTokens tokens = FushiDesignTokens.of(context);
    final bool blocks = FushiContinueBlocks.active(context);
    final double textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final double textBlockHeight = (78.0 * textScale.clamp(1.0, 1.6))
        .roundToDouble();

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 360.0;
        final double cardWidth = (width >= 600 ? 264.0 : 220.0)
            .clamp(180.0, width)
            .toDouble();
        final double thumbHeight = (cardWidth * 9 / 16).roundToDouble();
        final double cardHeight = thumbHeight + textBlockHeight;
        final double liftHeadroom = cardHeight * (kFushiHoverLiftScale - 1) / 2;
        final double liftSideRoom = cardWidth * (kFushiHoverLiftScale - 1) / 2;

        return Padding(
          padding: EdgeInsets.only(
            bottom: blocks ? tokens.spacing.card * 1.5 : tokens.spacing.gap,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Padding(
                padding: EdgeInsets.symmetric(vertical: tokens.spacing.gap / 2),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: blocks
                          ? FushiBlockSectionTitle(t.external_video_shelf_title)
                          : Text(
                              t.external_video_shelf_title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: tokens.type.sectionLabel,
                            ),
                    ),
                    FushiTextButton(
                      key: const ValueKey<String>('external_video_shelf_clear'),
                      onPressed: () async {
                        final bool confirmed =
                            await confirmClearExternalVideoHistory(context);
                        if (confirmed) await onClearAll();
                      },
                      child: Text(t.clear),
                    ),
                  ],
                ),
              ),
              SizedBox(height: tokens.spacing.gap / 2),
              SizedBox(
                height: cardHeight + liftHeadroom * 2,
                child: SectionSwipeCascade(
                  child: HorizontalDragScrollable(
                    child: ListView.separated(
                      controller: controller,
                      scrollDirection: Axis.horizontal,
                      padding: EdgeInsets.symmetric(horizontal: liftSideRoom),
                      physics: desktopAwareScrollPhysics(),
                      itemCount: entries.length,
                      separatorBuilder: (BuildContext _, int __) =>
                          SizedBox(width: tokens.spacing.gap),
                      itemBuilder: (BuildContext context, int index) {
                        final ExternalVideoHistoryEntry entry = entries[index];
                        return Padding(
                          padding: EdgeInsets.symmetric(vertical: liftHeadroom),
                          child: FushiStaggeredEntrance(
                            index: index,
                            child: _ExternalVideoHistoryCard(
                              entry: entry,
                              width: cardWidth,
                              thumbHeight: thumbHeight,
                              onTap: () => onTapEntry(entry),
                              onOpenMenu: () => showExternalVideoItemMenu(
                                context: context,
                                entry: entry,
                                onResume: () => onTapEntry(entry),
                                onRemove: () => onRemoveEntry(entry),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ExternalVideoHistoryCard extends StatelessWidget {
  const _ExternalVideoHistoryCard({
    required this.entry,
    required this.width,
    required this.thumbHeight,
    required this.onTap,
    required this.onOpenMenu,
  });

  final ExternalVideoHistoryEntry entry;
  final double width;
  final double thumbHeight;
  final VoidCallback onTap;
  final VoidCallback onOpenMenu;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    final bool apple = isGlassDesign(context);
    final FushiAppleColors appleColors = appleColorsOf(context);
    final bool pureDark =
        theme.brightness == Brightness.dark &&
        theme.scaffoldBackgroundColor == Colors.black;
    final Color surfaceColor = apple
        ? appleColors.secondaryFill
        : (pureDark ? const Color(0xFF101010) : cs.surfaceContainerHigh);
    final Color borderColor = apple
        ? appleColors.separator
        : (pureDark
              ? Colors.white24
              : cs.outlineVariant.withValues(alpha: 0.4));
    final Color primaryText = apple ? appleColors.label : cs.onSurface;
    final Color secondaryText = apple
        ? appleColors.secondaryLabel
        : cs.onSurfaceVariant;
    final Color progressColor = apple ? appleColors.accent : cs.primary;
    final String? thumb = entry.thumbnailUrl?.trim();
    final double? progress = entry.progress;
    final String origin = externalVideoOriginLabel(
      entry,
      fallbackExternalLabel: t.external_video_source_label,
    );
    final String posLabel = formatExternalVideoProgressLabel(
      entry,
      fallbackExternalLabel: origin,
    );
    final String metaLine = posLabel == origin ? origin : '$origin · $posLabel';

    final Widget card = SizedBox(
      width: width,
      child: FushiPressScale(
        child: FushiCard(
          key: ValueKey<String>('external_video_card_${entry.id}'),
          padding: EdgeInsets.zero,
          pressScale: false,
          onTap: onTap,
          onLongPress: onOpenMenu,
          onSecondaryTap: onOpenMenu,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Container(
                height: thumbHeight,
                decoration: BoxDecoration(
                  color: surfaceColor,
                  border: Border(
                    bottom: BorderSide(color: borderColor, width: 0.5),
                  ),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    if (thumb != null && thumb.isNotEmpty)
                      Image(
                        image: AppCachedHttpImage(
                          thumb,
                          cacheKey: 'extvid:${entry.id}',
                        ),
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => _ExternalVideoPlaceholder(
                          iconColor: secondaryText,
                          backgroundColor: surfaceColor,
                        ),
                      )
                    else
                      _ExternalVideoPlaceholder(
                        iconColor: secondaryText,
                        backgroundColor: surfaceColor,
                      ),
                    if (progress != null && progress > 0)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: 3,
                        child: DecoratedBox(
                          decoration: const BoxDecoration(
                            color: Colors.black45,
                          ),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: FractionallySizedBox(
                              widthFactor: progress.clamp(0.0, 1.0).toDouble(),
                              heightFactor: 1,
                              child: DecoratedBox(
                                decoration: BoxDecoration(color: progressColor),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Flexible(
                        child: Text(
                          entry.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: primaryText,
                            fontWeight: apple
                                ? FontWeight.w600
                                : FontWeight.w500,
                            height: 1.2,
                          ),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        metaLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: secondaryText,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return FushiHoverLift(builder: (BuildContext _, bool __) => card);
  }
}

class _ExternalVideoPlaceholder extends StatelessWidget {
  const _ExternalVideoPlaceholder({
    required this.iconColor,
    required this.backgroundColor,
  });

  final Color iconColor;
  final Color backgroundColor;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: backgroundColor,
      child: Center(
        child: FushiIcon(FushiIcons.video, size: 32, color: iconColor),
      ),
    );
  }
}

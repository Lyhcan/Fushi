/// Pure helpers for Stremio episode metadata formatting, local calendar-day
/// upcoming countdowns, and safe batch-watch target selection.
library;

import 'package:fushi/src/media/video/stremio/stremio_strings.dart';
import 'package:fushi_stremio/fushi_stremio.dart';

/// Viewport width at or above which episodes default to the landscape/wide
/// layout bucket (and persist their layout preference separately from portrait).
const double kStremioEpisodeWideBreakpoint = 600;

/// Returns whether a viewport width of [maxWidth] belongs to the landscape /
/// wide layout bucket.
bool isStremioEpisodeWideLayout(double maxWidth) =>
    maxWidth >= kStremioEpisodeWideBreakpoint;

/// Grid column count for a given usable content width [availableWidth].
///
/// * `< 640 dp` (portrait / narrow split): 2 compact columns
/// * `640–1019 dp` (phone landscape, e.g. Galaxy S25+): 3 columns
/// * `1020–1359 dp` (tablet / medium desktop): 4 columns
/// * `≥ 1360 dp` (wide desktop): 5 columns
int stremioEpisodeGridColumns(double availableWidth) {
  if (availableWidth >= 1360) return 5;
  if (availableWidth >= 1020) return 4;
  if (availableWidth >= 640) return 3;
  return 2;
}

/// Computes the vertical extent of a grid episode card for [tileWidth],
/// [textScale], and [compact] density (1-line overview on narrow portrait
/// 2-col tiles, 2-line overview otherwise).
double stremioEpisodeGridMainAxisExtent({
  required double tileWidth,
  required double textScale,
  required bool compact,
}) {
  final double clampedScale = textScale.clamp(1.0, 1.6).toDouble();
  final double thumbHeight = tileWidth * 9 / 16;
  final double textBudget = (compact ? 74.0 : 94.0) * clampedScale;
  return thumbHeight + 18.0 + textBudget.roundToDouble();
}

const List<String> _kMonths = <String>[
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

DateTime? parseStremioReleaseDate(String? raw) {
  final String? trimmed = raw?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  return DateTime.tryParse(trimmed);
}

bool isStremioEpisodeUpcoming(DateTime? released, {DateTime? now}) {
  if (released == null) return false;
  final DateTime ref = (now ?? DateTime.now()).toUtc();
  return released.toUtc().isAfter(ref);
}

/// Calendar-day countdown in the user's local timezone.
///
/// Subtracts pure `(year, month, day)` values in UTC so DST transitions (23h /
/// 25h days) never shift the day count, and never outputs `"In 0 days"`.
String stremioUpcomingCountdown(DateTime released, {DateTime? now}) {
  final DateTime relLocal = released.toLocal();
  final DateTime nowLocal = (now ?? DateTime.now()).toLocal();
  final int days = DateTime.utc(relLocal.year, relLocal.month, relLocal.day)
      .difference(DateTime.utc(nowLocal.year, nowLocal.month, nowLocal.day))
      .inDays;
  if (days <= 0) return StremioText.today;
  if (days == 1) return StremioText.tomorrow;
  return StremioText.inDays(days);
}

String stremioFormatReleaseDate(DateTime released) {
  final DateTime local = released.toLocal();
  final String month = _kMonths[local.month - 1];
  return '$month ${local.day}, ${local.year}';
}

String? stremioFormatRuntime(String? raw) {
  final String? trimmed = raw?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  if (RegExp(r'^\d+$').hasMatch(trimmed)) return '${trimmed}m';
  final RegExpMatch? minsMatch = RegExp(
    r'^(\d+)\s*mins?\.?$',
    caseSensitive: false,
  ).firstMatch(trimmed);
  if (minsMatch != null) return '${minsMatch.group(1)}m';
  return trimmed;
}

typedef StremioBatchTargets = ({List<String> videoIds, int skippedUpcoming});

/// Selects episodes in [season] (or all seasons when [season] is null or `< 0`)
/// that actually change state for a batch mark/unmark operation.
StremioBatchTargets stremioBatchTargetsForScope(
  List<StremioVideo> orderedVideos, {
  int? season,
  required bool watched,
  required Set<String> currentlyWatched,
  DateTime? now,
}) {
  final DateTime ref = now ?? DateTime.now();
  final List<String> ids = <String>[];
  int skippedUpcoming = 0;
  for (final StremioVideo v in orderedVideos) {
    if (season != null && season >= 0) {
      final int vs = v.season ?? 0;
      if (season == 0 ? vs > 0 : vs != season) continue;
    }
    if (watched) {
      final DateTime? rel = parseStremioReleaseDate(v.released);
      if (isStremioEpisodeUpcoming(rel, now: ref)) {
        skippedUpcoming++;
        continue;
      }
      if (!currentlyWatched.contains(v.id)) {
        ids.add(v.id);
      }
    } else if (currentlyWatched.contains(v.id)) {
      ids.add(v.id);
    }
  }
  return (videoIds: ids, skippedUpcoming: skippedUpcoming);
}

/// Selects episodes up to and including [target] for `Mark watched up to here`.
///
/// Regular-season targets (`season > 0`) never include `S00` / Specials or
/// unseasoned entries; Specials targets (`season <= 0`) stay strictly within
/// Specials. Future unreleased episodes are always skipped and counted.
StremioBatchTargets stremioBatchTargetsUpTo(
  List<StremioVideo> orderedVideos,
  StremioVideo target, {
  required Set<String> currentlyWatched,
  DateTime? now,
}) {
  final DateTime ref = now ?? DateTime.now();
  final int targetSeason = target.season ?? 0;
  final List<String> ids = <String>[];
  int skippedUpcoming = 0;
  for (final StremioVideo v in orderedVideos) {
    final int vs = v.season ?? 0;
    final bool samePool = targetSeason > 0 ? vs > 0 : vs <= 0;
    if (samePool) {
      final DateTime? rel = parseStremioReleaseDate(v.released);
      if (isStremioEpisodeUpcoming(rel, now: ref)) {
        skippedUpcoming++;
      } else if (!currentlyWatched.contains(v.id)) {
        ids.add(v.id);
      }
    }
    if (v.id == target.id) break;
  }
  return (videoIds: ids, skippedUpcoming: skippedUpcoming);
}

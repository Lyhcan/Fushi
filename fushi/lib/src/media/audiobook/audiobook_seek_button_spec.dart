import 'package:flutter/widgets.dart' show IconData;
import 'package:fushi/src/utils/fushi_icons.dart';

/// Bounds and defaults for configurable audiobook relative seek seconds.
const int kAudiobookSeekSecondsMin = 1;
const int kAudiobookSeekSecondsMax = 60;
const int kAudiobookSeekSecondsDefault = 10;

/// Clamps [seconds] into [kAudiobookSeekSecondsMin]..[kAudiobookSeekSecondsMax].
int clampAudiobookSeekSeconds(int seconds) =>
    seconds.clamp(kAudiobookSeekSecondsMin, kAudiobookSeekSecondsMax);

/// Semantic icon for an audiobook relative seek button.
///
/// Uses the numbered `replay10` / `forward10` glyph only when [seconds] is
/// exactly `10`; otherwise uses symmetric `fastRewind` / `fastForward` so no
/// button displays a misleading "10".
IconData audiobookSeekIcon({required bool forward, required int seconds}) {
  if (seconds.abs() == 10) {
    return forward ? FushiIcons.forward10 : FushiIcons.replay10;
  }
  return forward ? FushiIcons.fastForward : FushiIcons.fastRewind;
}

/// Short tooltip/label matching the configured seek step (e.g. `-3s` / `+15s`).
String audiobookSeekTooltip({required bool forward, required int seconds}) {
  final int s = seconds.abs();
  return forward ? '+${s}s' : '-${s}s';
}

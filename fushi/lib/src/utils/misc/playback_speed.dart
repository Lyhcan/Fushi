/// 播放倍速的统一范围与吸附规则：有声书倍速拖动条、galgame 台词 TTS 倍速、
/// TTS 兜底发音倍速共用这一份（0.25×–3.0×，0.05× 一档）。
library;

/// 倍速下限。
const double kPlaybackSpeedMin = 0.25;

/// 倍速上限。
const double kPlaybackSpeedMax = 3.0;

/// 吸附步长：0.05× 一档。
const double kPlaybackSpeedStep = 0.05;

/// 拖动吸附档数：(3.0 - 0.25) / 0.05 = 55 档。
const int kPlaybackSpeedDivisions = 55;

/// 吸附到 [kPlaybackSpeedStep] 一档并夹进 [kPlaybackSpeedMin]..[kPlaybackSpeedMax]
/// （键盘步进累加的浮点误差也在这里抹平）。乘 20 取整再除以 20（整数除法结果是
/// 最近的 double），不乘 0.05：0.05 不可精确表示，`23 * 0.05` 会得 1.1500000000000001。
double snapPlaybackSpeed(double value) =>
    ((value * _kStepsPerUnit).roundToDouble() / _kStepsPerUnit).clamp(
      kPlaybackSpeedMin,
      kPlaybackSpeedMax,
    );

/// 1 / [kPlaybackSpeedStep]。
const double _kStepsPerUnit = 20;

/// Video playback speed bounds (0.25x–4.0x, 0.05x step = 75 divisions).
const double kVideoPlaybackSpeedMin = 0.25;
const double kVideoPlaybackSpeedMax = 4.0;
const double kVideoPlaybackSpeedStep = 0.05;
const int kVideoPlaybackSpeedDivisions = 75;

/// Default custom speed toggle presets (Speed A / Speed B).
const double kCustomSpeedToggleADefault = 1.0;
const double kCustomSpeedToggleBDefault = 0.5;

/// Snap [value] to [kPlaybackSpeedStep] within [min]..[max]. Returns exact
/// `1.0` when within `0.001` so returning to normal speed matches reset.
double snapSpeedInRange(
  double value, {
  required double min,
  required double max,
}) {
  final double snapped =
      ((value * _kStepsPerUnit).roundToDouble() / _kStepsPerUnit).clamp(
        min,
        max,
      );
  return (snapped - 1.0).abs() < 0.001 ? 1.0 : snapped;
}

/// Video variant of [snapPlaybackSpeed] (`0.25x–4.0x`, `0.05x` step).
double snapVideoPlaybackSpeed(double value) => snapSpeedInRange(
  value,
  min: kVideoPlaybackSpeedMin,
  max: kVideoPlaybackSpeedMax,
);

/// Deterministic 2-speed toggle between [speedA] and [speedB].
///
/// - Normalizes both targets into [min]..[max] on `0.05x` steps (exact `1.0`).
/// - If `|A - B| <= tolerance`, returns normalized `A`.
/// - If `|current - A| <= tolerance`, returns normalized `B`.
/// - If `|current - B| <= tolerance`, returns normalized `A`.
/// - Otherwise (e.g. manual `1.25x`), returns normalized `A`.
double resolveCustomSpeedToggle({
  required double current,
  required double speedA,
  required double speedB,
  required double min,
  required double max,
  double tolerance = 0.02,
}) {
  final double a = snapSpeedInRange(speedA, min: min, max: max);
  final double b = snapSpeedInRange(speedB, min: min, max: max);
  if ((a - b).abs() <= tolerance) return a;
  if ((current - a).abs() <= tolerance) return b;
  if ((current - b).abs() <= tolerance) return a;
  return a;
}

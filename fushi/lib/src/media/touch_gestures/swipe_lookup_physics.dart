import 'dart:math' as math;

import 'package:meta/meta.dart';

import 'package:fushi/src/media/touch_gestures/touch_gesture_types.dart';

/// Immutable Swipe-to-Lookup configuration resolved from gesture `params`.
@immutable
class SwipeLookupSettings {
  const SwipeLookupSettings({
    this.autoPauseOnStart = true,
    this.startMode = SwipeLookupStartMode.directional,
    this.sensitivity = 1.0,
    this.speedCurve = SwipeLookupSpeedCurve.balanced,
    this.invertDirection = false,
    this.edgeNavigation = true,
    this.edgeNavigationMode = SwipeLookupEdgeNavigationMode.peek,
    this.edgeResistanceDp = 56.0,
    this.cancelThresholdDp = 56.0,
    this.highlightStyle = SwipeLookupHighlightStyle.pill,
    this.highlightColor = SwipeLookupHighlightColor.amber,
    this.highlightCustomColorArgb,
    this.showPeekOffsetBadge = true,
    this.showEdgeIndicator = true,
    this.showCancelPill = true,
    this.hapticOnWord = true,
    this.hapticOnEdgeAndCancel = true,
    this.fallbackToVisibleSentence = true,
    this.offscreenSource = SwipeLookupOffscreenSource.smartByAudioState,
    this.autoScrollOnPeek = false,
    this.floatingStripPosition = SwipeLookupFloatingStripPosition.upperThird,
  });

  factory SwipeLookupSettings.fromParams(Map<String, Object?> params) {
    final Object? autoPauseRaw = params[TouchParamKeys.autoPauseOnStart];
    final Object? startModeRaw = params[TouchParamKeys.startMode];
    final Object? sensRaw = params[TouchParamKeys.sensitivity];
    final Object? curveRaw = params[TouchParamKeys.speedCurve];
    final Object? invertRaw = params[TouchParamKeys.invertDirection];
    final Object? edgeNavRaw = params[TouchParamKeys.edgeNavigation];
    final Object? edgeModeRaw = params[TouchParamKeys.edgeNavigationMode];
    final Object? edgeResRaw = params[TouchParamKeys.edgeResistanceDp];
    final Object? cancelRaw = params[TouchParamKeys.cancelThresholdDp];
    final Object? styleRaw = params[TouchParamKeys.highlightStyle];
    final Object? colorRaw = params[TouchParamKeys.highlightColor];
    final Object? showPeekRaw = params[TouchParamKeys.showPeekOffsetBadge];
    final Object? showEdgeRaw = params[TouchParamKeys.showEdgeIndicator];
    final Object? showCancelRaw = params[TouchParamKeys.showCancelPill];
    final Object? hapticWordRaw = params[TouchParamKeys.hapticOnWord];
    final Object? hapticEdgeRaw = params[TouchParamKeys.hapticOnEdgeAndCancel];
    final Object? fallbackVisibleRaw =
        params[TouchParamKeys.fallbackToVisibleSentence];
    final Object? offscreenSourceRaw = params[TouchParamKeys.offscreenSource];
    final Object? autoScrollOnPeekRaw = params[TouchParamKeys.autoScrollOnPeek];
    final Object? floatingStripPosRaw =
        params[TouchParamKeys.floatingStripPosition];

    final SwipeLookupHighlightColorSpec colorSpec =
        SwipeLookupHighlightColorSpec.fromWire(
          colorRaw is String ? colorRaw : null,
        );
    return SwipeLookupSettings(
      autoPauseOnStart: autoPauseRaw is bool ? autoPauseRaw : true,
      startMode: SwipeLookupStartMode.fromWire(
        startModeRaw is String ? startModeRaw : null,
      ),
      sensitivity: sensRaw is num && sensRaw.isFinite
          ? sensRaw.toDouble().clamp(0.5, 2.0)
          : 1.0,
      speedCurve: SwipeLookupSpeedCurve.fromWire(
        curveRaw is String ? curveRaw : null,
      ),
      invertDirection: invertRaw is bool ? invertRaw : false,
      edgeNavigation: edgeNavRaw is bool ? edgeNavRaw : true,
      edgeNavigationMode: SwipeLookupEdgeNavigationMode.fromWire(
        edgeModeRaw is String ? edgeModeRaw : null,
      ),
      edgeResistanceDp: edgeResRaw is num && edgeResRaw.isFinite
          ? edgeResRaw.toDouble().clamp(24.0, 120.0)
          : 56.0,
      cancelThresholdDp: cancelRaw is num && cancelRaw.isFinite
          ? cancelRaw.toDouble().clamp(36.0, 100.0)
          : 56.0,
      highlightStyle: SwipeLookupHighlightStyle.fromWire(
        styleRaw is String ? styleRaw : null,
      ),
      highlightColor: colorSpec.preset ?? SwipeLookupHighlightColor.amber,
      highlightCustomColorArgb: colorSpec.customArgb,
      showPeekOffsetBadge: showPeekRaw is bool ? showPeekRaw : true,
      showEdgeIndicator: showEdgeRaw is bool ? showEdgeRaw : true,
      showCancelPill: showCancelRaw is bool ? showCancelRaw : true,
      hapticOnWord: hapticWordRaw is bool ? hapticWordRaw : true,
      hapticOnEdgeAndCancel: hapticEdgeRaw is bool ? hapticEdgeRaw : true,
      fallbackToVisibleSentence: fallbackVisibleRaw is bool
          ? fallbackVisibleRaw
          : true,
      offscreenSource: SwipeLookupOffscreenSource.fromWire(
        offscreenSourceRaw is String ? offscreenSourceRaw : null,
      ),
      autoScrollOnPeek: autoScrollOnPeekRaw is bool
          ? autoScrollOnPeekRaw
          : false,
      floatingStripPosition: SwipeLookupFloatingStripPosition.fromWire(
        floatingStripPosRaw is String ? floatingStripPosRaw : null,
      ),
    );
  }

  final bool autoPauseOnStart;
  final SwipeLookupStartMode startMode;
  final double sensitivity;
  final SwipeLookupSpeedCurve speedCurve;
  final bool invertDirection;
  final bool edgeNavigation;
  final SwipeLookupEdgeNavigationMode edgeNavigationMode;
  final double edgeResistanceDp;
  final double cancelThresholdDp;
  final SwipeLookupHighlightStyle highlightStyle;
  final SwipeLookupHighlightColor highlightColor;
  final int? highlightCustomColorArgb;
  final bool showPeekOffsetBadge;
  final bool showEdgeIndicator;
  final bool showCancelPill;
  final bool hapticOnWord;
  final bool hapticOnEdgeAndCancel;

  /// For Reader EPUB books without a synchronized audiobook: target the
  /// visible sentence at the touch Y coordinate (default `true`).
  final bool fallbackToVisibleSentence;

  /// Target selection policy when the active audiobook cue is off-screen.
  final SwipeLookupOffscreenSource offscreenSource;

  /// Whether `peek` mode smoothly scrolls inside the same chapter when a
  /// neighbor sentence is off-screen (default `false`; never crosses chapters).
  final bool autoScrollOnPeek;

  /// Vertical placement of the floating mini-strip in Reader (default `upperThird`).
  final SwipeLookupFloatingStripPosition floatingStripPosition;
}

/// Pure-Dart cue metadata for initial silence & edge resolution.
@immutable
class SwipeLookupCueMeta {
  const SwipeLookupCueMeta({
    required this.startMs,
    required this.endMs,
    required this.hasLookupableText,
  });

  final int startMs;
  final int endMs;
  final bool hasLookupableText;
}

/// Resolves the initial cue index to snapshot when Swipe-to-Lookup starts.
///
/// 1. Prefers an active lookupable cue containing [effectivePositionMs].
/// 2. In silence gaps:
///    - Dragging backward (`forward == false`): picks the most recent prior
///      cue (or falls back to next cue before the first cue).
///    - Dragging forward (`forward == true`): if the previous cue ended within
///      [recentSilenceWindowMs] (default `2500 ms`), pulls that just-spoken cue;
///      otherwise pulls the upcoming cue (falling back to the last cue after
///      the end of the track).
int? resolveInitialSwipeLookupCueIndex({
  required List<SwipeLookupCueMeta> cues,
  required int effectivePositionMs,
  required bool forward,
  int recentSilenceWindowMs = 2500,
}) {
  if (cues.isEmpty) return null;

  int? activeIdx;
  int? prevIdx;
  int? nextIdx;

  for (int i = 0; i < cues.length; i++) {
    final SwipeLookupCueMeta cue = cues[i];
    if (!cue.hasLookupableText) continue;
    if (cue.startMs <= effectivePositionMs && effectivePositionMs < cue.endMs) {
      activeIdx = i;
    }
    if (cue.startMs <= effectivePositionMs) {
      prevIdx = i;
    } else {
      nextIdx ??= i;
    }
  }

  if (activeIdx != null) return activeIdx;
  if (!forward) return prevIdx ?? nextIdx;

  if (prevIdx != null) {
    final int sinceEndedMs = effectivePositionMs - cues[prevIdx].endMs;
    if (sinceEndedMs >= 0 && sinceEndedMs <= recentSilenceWindowMs) {
      return prevIdx;
    }
  }
  return nextIdx ?? prevIdx;
}

/// Strictly steps backward from [snapshotIndex] to the previous lookupable cue
/// group (strictly earlier `startMs`), never consulting live playback time.
int? prevLookupableCueIndex(List<SwipeLookupCueMeta> cues, int snapshotIndex) {
  if (cues.isEmpty || snapshotIndex < 0 || snapshotIndex >= cues.length) {
    return null;
  }
  final int currentStartMs = cues[snapshotIndex].startMs;
  int? foundStartMs;
  int? groupFirstIdx;

  for (int i = snapshotIndex - 1; i >= 0; i--) {
    final SwipeLookupCueMeta cue = cues[i];
    if (!cue.hasLookupableText) continue;
    if (foundStartMs == null) {
      if (cue.startMs < currentStartMs) {
        foundStartMs = cue.startMs;
        groupFirstIdx = i;
      }
    } else if (cue.startMs == foundStartMs) {
      groupFirstIdx = i;
    } else {
      break;
    }
  }
  return groupFirstIdx;
}

/// Strictly steps forward from [snapshotIndex] to the next lookupable cue
/// group (strictly later `startMs`), never consulting live playback time.
int? nextLookupableCueIndex(List<SwipeLookupCueMeta> cues, int snapshotIndex) {
  if (cues.isEmpty || snapshotIndex < 0 || snapshotIndex >= cues.length) {
    return null;
  }
  final int currentStartMs = cues[snapshotIndex].startMs;
  for (int i = snapshotIndex + 1; i < cues.length; i++) {
    final SwipeLookupCueMeta cue = cues[i];
    if (cue.hasLookupableText && cue.startMs > currentStartMs) {
      return i;
    }
  }
  return null;
}

/// Resolved edge jump transition: always indexed from `snapshotIndex` and seeks
/// the player ONLY when [edgeNavigationMode] is
/// [SwipeLookupEdgeNavigationMode.seek] on the primary track.
@immutable
class SwipeLookupEdgeTransition {
  const SwipeLookupEdgeTransition({
    required this.targetCueIndex,
    required this.shouldSkipToCue,
    required this.enterFromEnd,
  });

  final int targetCueIndex;
  final bool shouldSkipToCue;
  final bool enterFromEnd;
}

SwipeLookupEdgeTransition? resolveSwipeLookupEdgeTransition({
  required List<SwipeLookupCueMeta> cues,
  required int snapshotIndex,
  required int edgeJumpDirection,
  required SwipeLookupEdgeNavigationMode edgeNavigationMode,
  required bool usePrimaryStream,
}) {
  if (edgeJumpDirection == 0) return null;
  final int? targetIdx = edgeJumpDirection < 0
      ? prevLookupableCueIndex(cues, snapshotIndex)
      : nextLookupableCueIndex(cues, snapshotIndex);
  if (targetIdx == null) return null;
  final bool shouldSkipToCue =
      edgeNavigationMode == SwipeLookupEdgeNavigationMode.seek &&
      usePrimaryStream;
  return SwipeLookupEdgeTransition(
    targetCueIndex: targetIdx,
    shouldSkipToCue: shouldSkipToCue,
    enterFromEnd: edgeJumpDirection < 0,
  );
}

/// Output frame produced by [SwipeLookupPhysics.update].
@immutable
class SwipeLookupStepResult {
  const SwipeLookupStepResult({
    required this.wordIndex,
    required this.wordChanged,
    required this.isCancelling,
    required this.cancelEntered,
    required this.cancelExited,
    required this.cancelProgress,
    required this.edgeDirection,
    required this.edgeTension,
    required this.edgeJumpDirection,
  });

  final int wordIndex;
  final bool wordChanged;
  final bool isCancelling;
  final bool cancelEntered;
  final bool cancelExited;
  final double cancelProgress;

  /// `-1` pushing left/previous cue, `+1` pushing right/next cue, `0` neutral.
  final int edgeDirection;

  /// Normalized tension `[0.0, 1.0]` while pushing against a cue edge.
  final double edgeTension;

  /// Non-zero (`-1` or `+1`) on the exact frame an edge jump threshold is met.
  final int edgeJumpDirection;
}

/// Pure-Dart 120 Hz adaptive physics state machine for Swipe-to-Lookup.
class SwipeLookupPhysics {
  SwipeLookupPhysics({required this.settings});

  static const double kShortBaseStepDp = 26.0;
  static const double kMinBaseStepDp = 15.0;
  static const double kTargetSpanDp = 240.0;
  static const double kVelocityLowDpPerSec = 180.0;
  static const double kVelocityHighDpPerSec = 950.0;
  static const double kWordStepThreshold = 0.68; // 0.5 ± 0.18 deadband
  static const double kCancelExitRatio = 0.52;
  static const int kEdgeJumpCooldownMs = 220;
  static const double kEdgeResistanceScale = 0.75;

  final SwipeLookupSettings settings;

  int _tokenCount = 0;
  int _currentIndex = 0;
  double _cursor = 0.0;
  bool _isCancelling = false;
  double _edgeAccumDp = 0.0;
  Duration? _lastEdgeJumpTime;

  int get currentIndex => _currentIndex;
  int get tokenCount => _tokenCount;
  bool get isCancelling => _isCancelling;

  /// Computes the base step per word in dp balanced across phrase lengths.
  double baseStepDpFor(int count) {
    final int safeCount = count < 1 ? 1 : count;
    final double raw = (kTargetSpanDp / safeCount).clamp(
      kMinBaseStepDp,
      kShortBaseStepDp,
    );
    return raw / settings.sensitivity;
  }

  /// Smoothstep velocity gain in `[1.0, settings.speedCurve.maxGain]`.
  double velocityGainFor(double speedDpPerSec) {
    final double maxGain = settings.speedCurve.maxGain;
    if (maxGain <= 1.0) return 1.0;
    final double t =
        ((speedDpPerSec.abs() - kVelocityLowDpPerSec) /
                (kVelocityHighDpPerSec - kVelocityLowDpPerSec))
            .clamp(0.0, 1.0);
    final double smooth = t * t * (3.0 - 2.0 * t);
    return 1.0 + (maxGain - 1.0) * smooth;
  }

  /// Initializes the session and chooses the starting word.
  int start({
    required int tokenCount,
    required double initialDeltaPrimary,
    required Duration timestamp,
  }) {
    _tokenCount = tokenCount < 1 ? 0 : tokenCount;
    _isCancelling = false;
    _edgeAccumDp = 0.0;
    _lastEdgeJumpTime = null;
    if (_tokenCount == 0) {
      _currentIndex = 0;
      _cursor = 0.0;
      return 0;
    }
    final double effDelta = settings.invertDirection
        ? -initialDeltaPrimary
        : initialDeltaPrimary;
    final bool chooseLast =
        settings.startMode == SwipeLookupStartMode.directional &&
        effDelta < 0.0;
    _currentIndex = chooseLast ? _tokenCount - 1 : 0;
    _cursor = _currentIndex.toDouble();
    return _currentIndex;
  }

  /// Processes one 120 Hz update frame and returns the resolved word/edge/cancel state.
  SwipeLookupStepResult update({
    required double deltaPrimary,
    required double velocityPrimary,
    required double cumulativePerpendicular,
    required Duration timestamp,
    required bool hasPrevCue,
    required bool hasNextCue,
  }) {
    if (_tokenCount <= 0) {
      return const SwipeLookupStepResult(
        wordIndex: 0,
        wordChanged: false,
        isCancelling: false,
        cancelEntered: false,
        cancelExited: false,
        cancelProgress: 0.0,
        edgeDirection: 0,
        edgeTension: 0.0,
        edgeJumpDirection: 0,
      );
    }

    final double absPerp = cumulativePerpendicular.abs();
    final double enterThreshold = settings.cancelThresholdDp;
    final double exitThreshold = enterThreshold * kCancelExitRatio;

    bool cancelEntered = false;
    bool cancelExited = false;
    if (!_isCancelling && absPerp >= enterThreshold) {
      _isCancelling = true;
      cancelEntered = true;
      _edgeAccumDp = 0.0;
    } else if (_isCancelling && absPerp <= exitThreshold) {
      _isCancelling = false;
      cancelExited = true;
      _cursor = _currentIndex.toDouble();
      _edgeAccumDp = 0.0;
    }

    final double cancelProgress = (absPerp / enterThreshold).clamp(0.0, 1.0);
    if (_isCancelling) {
      return SwipeLookupStepResult(
        wordIndex: _currentIndex,
        wordChanged: false,
        isCancelling: true,
        cancelEntered: cancelEntered,
        cancelExited: false,
        cancelProgress: 1.0,
        edgeDirection: 0,
        edgeTension: 0.0,
        edgeJumpDirection: 0,
      );
    }

    final double effDelta = settings.invertDirection
        ? -deltaPrimary
        : deltaPrimary;

    // 1. Drain opposite edge tension before stepping back inside the sentence.
    if (_edgeAccumDp != 0.0 && effDelta != 0.0) {
      final bool pushingSameSide =
          (_edgeAccumDp < 0.0 && effDelta < 0.0) ||
          (_edgeAccumDp > 0.0 && effDelta > 0.0);
      if (!pushingSameSide) {
        final double drained = _edgeAccumDp + effDelta * kEdgeResistanceScale;
        final bool crossedZero =
            (_edgeAccumDp < 0.0 && drained >= 0.0) ||
            (_edgeAccumDp > 0.0 && drained <= 0.0);
        if (!crossedZero) {
          _edgeAccumDp = drained;
          return SwipeLookupStepResult(
            wordIndex: _currentIndex,
            wordChanged: false,
            isCancelling: false,
            cancelEntered: false,
            cancelExited: cancelExited,
            cancelProgress: cancelProgress,
            edgeDirection: _edgeAccumDp < 0.0 ? -1 : 1,
            edgeTension: (_edgeAccumDp.abs() / settings.edgeResistanceDp).clamp(
              0.0,
              1.0,
            ),
            edgeJumpDirection: 0,
          );
        }
        _edgeAccumDp = 0.0;
      }
    }

    // 2. Check edge push against first/last word.
    final bool cooldownActive =
        _lastEdgeJumpTime != null &&
        (timestamp - _lastEdgeJumpTime!).inMilliseconds < kEdgeJumpCooldownMs;
    final bool atStartEdge =
        _currentIndex == 0 && effDelta < 0.0 && settings.edgeNavigation;
    final bool atEndEdge =
        _currentIndex == _tokenCount - 1 &&
        effDelta > 0.0 &&
        settings.edgeNavigation;

    if ((atStartEdge && hasPrevCue) || (atEndEdge && hasNextCue)) {
      _cursor = _currentIndex.toDouble();
      if (!cooldownActive) {
        _edgeAccumDp += effDelta * kEdgeResistanceScale;
        final double absEdge = _edgeAccumDp.abs();
        final int dir = _edgeAccumDp < 0.0 ? -1 : 1;
        if (absEdge >= settings.edgeResistanceDp) {
          _edgeAccumDp = 0.0;
          _lastEdgeJumpTime = timestamp;
          return SwipeLookupStepResult(
            wordIndex: _currentIndex,
            wordChanged: false,
            isCancelling: false,
            cancelEntered: false,
            cancelExited: cancelExited,
            cancelProgress: cancelProgress,
            edgeDirection: dir,
            edgeTension: 1.0,
            edgeJumpDirection: dir,
          );
        }
        return SwipeLookupStepResult(
          wordIndex: _currentIndex,
          wordChanged: false,
          isCancelling: false,
          cancelEntered: false,
          cancelExited: cancelExited,
          cancelProgress: cancelProgress,
          edgeDirection: dir,
          edgeTension: (absEdge / settings.edgeResistanceDp).clamp(0.0, 1.0),
          edgeJumpDirection: 0,
        );
      }
      return SwipeLookupStepResult(
        wordIndex: _currentIndex,
        wordChanged: false,
        isCancelling: false,
        cancelEntered: false,
        cancelExited: cancelExited,
        cancelProgress: cancelProgress,
        edgeDirection: 0,
        edgeTension: 0.0,
        edgeJumpDirection: 0,
      );
    }

    _edgeAccumDp = 0.0;

    // 3. Adaptive word stepping with anti-jitter hysteresis deadband.
    final int prevIndex = _currentIndex;
    final double baseStep = baseStepDpFor(_tokenCount);
    final double gain = velocityGainFor(velocityPrimary);
    final double maxIndex = math.max(0, _tokenCount - 1).toDouble();
    _cursor = (_cursor + (effDelta * gain) / baseStep).clamp(0.0, maxIndex);

    while (_currentIndex < _tokenCount - 1 &&
        _cursor >= _currentIndex + kWordStepThreshold) {
      _currentIndex++;
    }
    while (_currentIndex > 0 && _cursor <= _currentIndex - kWordStepThreshold) {
      _currentIndex--;
    }

    return SwipeLookupStepResult(
      wordIndex: _currentIndex,
      wordChanged: _currentIndex != prevIndex,
      isCancelling: false,
      cancelEntered: false,
      cancelExited: cancelExited,
      cancelProgress: cancelProgress,
      edgeDirection: 0,
      edgeTension: 0.0,
      edgeJumpDirection: 0,
    );
  }

  /// Resets word cursor after jumping to a neighbor cue at an edge.
  int onCueSwitched({required int newTokenCount, required bool enterFromEnd}) {
    _tokenCount = newTokenCount < 1 ? 0 : newTokenCount;
    _edgeAccumDp = 0.0;
    if (_tokenCount == 0) {
      _currentIndex = 0;
      _cursor = 0.0;
      return 0;
    }
    _currentIndex = enterFromEnd ? _tokenCount - 1 : 0;
    _cursor = _currentIndex.toDouble();
    return _currentIndex;
  }
}

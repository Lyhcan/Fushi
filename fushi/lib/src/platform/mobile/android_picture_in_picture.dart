/// Android 系统画中画（Picture-in-Picture）的唯一 Dart 门面。
///
/// 原生实现在 `android/app/src/main/java/app/fushi/reader/PictureInPictureChannelHandler.java`，
/// 方法名与参数名是跨语言契约，改一边必须改另一边。
///
/// **四条真实约束**：
///
/// 1. **版本门**：`PictureInPictureParams` 是 API 26 才有的，电视 / 部分定制 ROM 会整块关掉
///    PiP。非 Android 平台恒 false，且**不发任何通道调用**。
/// 2. **宽高比钳制**：系统只接受 `[1/2.39, 2.39]` 区间内的比例，送进原生前先过
///    [clampPictureInPictureAspectRatio]。
/// 3. **退出不走 enter()**：用户从小窗的关闭 / 还原按钮出来时不经过 [enter]，只有原生回程
///    `onChanged` 驱动 [isActive] / [modeChanges] / [modeChangeEvents]。
/// 4. **小窗上的按钮由 app 提供**：Android 只在 `setActions` 交了 `RemoteAction` 时才画控件，
///    点击经 `onAction` 回程落到 [actions]。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:fushi/src/utils/misc/channel_constants.dart';

/// Android PiP 允许的最小宽高比（1:2.39，竖向极限）。
const double kPictureInPictureMinAspectRatio = 1 / 2.39;

/// Android PiP 允许的最大宽高比（2.39:1，横向极限）。
const double kPictureInPictureMaxAspectRatio = 2.39;

/// 拿不到可用比例时的兜底（16:9，落在允许区间内）。
const double kPictureInPictureDefaultAspectRatio = 16 / 9;

/// 把任意宽高比钳制进 Android PiP 允许的 `[1/2.39, 2.39]` 区间；
/// `<= 0` 或非有限值（NaN / ±Infinity）退回 16:9。
double clampPictureInPictureAspectRatio(double aspectRatio) {
  if (!aspectRatio.isFinite || aspectRatio <= 0) {
    return kPictureInPictureDefaultAspectRatio;
  }
  if (aspectRatio < kPictureInPictureMinAspectRatio) {
    return kPictureInPictureMinAspectRatio;
  }
  if (aspectRatio > kPictureInPictureMaxAspectRatio) {
    return kPictureInPictureMaxAspectRatio;
  }
  return aspectRatio;
}

/// PiP 窗口上的动作键（用户点了哪一个）。wire 名即枚举名，是跨语言契约。
enum PictureInPictureAction {
  /// 退出 PiP 并继续后台播放音频。
  backgroundAudio,

  /// 播放 / 暂停。
  playPause,

  /// 下一集 / 下一视频。
  next,
}

/// 物理像素矩形，用于 Android 12+ `setSourceRectHint` 的平滑缩放过渡。
@immutable
class PictureInPictureRect {
  const PictureInPictureRect({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  final int left;
  final int top;
  final int right;
  final int bottom;

  bool get isValid => right > left && bottom > top;

  Map<String, int> toMap() => <String, int>{
    'left': left,
    'top': top,
    'right': right,
    'bottom': bottom,
  };

  @override
  bool operator ==(Object other) =>
      other is PictureInPictureRect &&
      other.left == left &&
      other.top == top &&
      other.right == right &&
      other.bottom == bottom;

  @override
  int get hashCode => Object.hash(left, top, right, bottom);
}

/// Computes the physical-pixel `sourceRectHint` inside
/// [containerOrigin]/[containerSize] (logical dp) whose aspect ratio matches
/// the clamped PiP [aspectRatio].
///
/// - For [BoxFit.contain] (`Fit`): matches the exact painted video rectangle
///   (stripping letterbox/pillarbox black bars).
/// - For [BoxFit.cover] (`Fill`) / [BoxFit.fill] (`Stretch`) / other fits:
///   computes the largest centered rectangle inside the container with the same
///   clamped [aspectRatio], keeping 100% live video content and exact
///   aspect-ratio parity with Android `PipTransition`'s destination bounds.
PictureInPictureRect? computePictureInPictureSourceRectHint({
  required Offset containerOrigin,
  required Size containerSize,
  required double devicePixelRatio,
  required double aspectRatio,
  BoxFit fit = BoxFit.contain,
}) {
  if (!containerOrigin.dx.isFinite ||
      !containerOrigin.dy.isFinite ||
      !containerSize.width.isFinite ||
      !containerSize.height.isFinite ||
      containerSize.width <= 0 ||
      containerSize.height <= 0 ||
      !devicePixelRatio.isFinite ||
      devicePixelRatio <= 0) {
    return null;
  }
  final double targetRatio = clampPictureInPictureAspectRatio(aspectRatio);
  final BoxFit geometryFit = switch (fit) {
    // Strip letterbox/pillarbox black bars for contain; for cover/fill/others,
    // pick the largest centered rect inside the live-filled surface matching
    // the clamped PiP destination aspect ratio.
    BoxFit.contain ||
    BoxFit.cover ||
    BoxFit.fill ||
    BoxFit.fitWidth ||
    BoxFit.fitHeight ||
    BoxFit.none ||
    BoxFit.scaleDown => BoxFit.contain,
  };
  final FittedSizes fitted = applyBoxFit(
    geometryFit,
    Size(targetRatio, 1.0),
    containerSize,
  );
  final Size fittedSize = fitted.destination;
  if (!fittedSize.width.isFinite ||
      !fittedSize.height.isFinite ||
      fittedSize.width <= 0 ||
      fittedSize.height <= 0) {
    return null;
  }
  final double rectLeft =
      containerOrigin.dx + (containerSize.width - fittedSize.width) / 2;
  final double rectTop =
      containerOrigin.dy + (containerSize.height - fittedSize.height) / 2;
  final PictureInPictureRect rect = PictureInPictureRect(
    left: (rectLeft * devicePixelRatio).round(),
    top: (rectTop * devicePixelRatio).round(),
    right: ((rectLeft + fittedSize.width) * devicePixelRatio).round(),
    bottom: ((rectTop + fittedSize.height) * devicePixelRatio).round(),
  );
  return rect.isValid ? rect : null;
}

/// 原生 `onChanged` 回程事件，区分「点 X 关闭」「还原全屏」「切到后台音频」。
@immutable
class PictureInPictureModeChange {
  const PictureInPictureModeChange({
    required this.active,
    this.dismissed = false,
    this.backgroundAudio = false,
  });

  final bool active;
  final bool dismissed;
  final bool backgroundAudio;

  @override
  bool operator ==(Object other) =>
      other is PictureInPictureModeChange &&
      other.active == active &&
      other.dismissed == dismissed &&
      other.backgroundAudio == backgroundAudio;

  @override
  int get hashCode => Object.hash(active, dismissed, backgroundAudio);
}

/// PiP 窗口上那组动作键此刻该长什么样。
@immutable
class PictureInPictureControls {
  const PictureInPictureControls({
    required this.playing,
    required this.playPauseLabel,
    this.backgroundAudioLabel,
    this.hasNext = false,
    this.nextLabel,
  });

  /// 当前是否在播放：决定按钮画「暂停」还是「播放」图标。
  final bool playing;

  /// 播放 / 暂停键标题 / 无障碍描述（已本地化）。
  final String playPauseLabel;

  /// 「后台听声音」键标题（非空时展示）。
  final String? backgroundAudioLabel;

  /// 队列中是否有下一集 / 下一个视频（为 false 时原生侧省略 `next` 键）。
  final bool hasNext;

  /// 「下一集」键标题 / 无障碍描述（已本地化）。
  final String? nextLabel;

  @override
  bool operator ==(Object other) =>
      other is PictureInPictureControls &&
      other.playing == playing &&
      other.playPauseLabel == playPauseLabel &&
      other.backgroundAudioLabel == backgroundAudioLabel &&
      other.hasNext == hasNext &&
      other.nextLabel == nextLabel;

  @override
  int get hashCode => Object.hash(
    playing,
    playPauseLabel,
    backgroundAudioLabel,
    hasNext,
    nextLabel,
  );
}

/// Android 系统画中画的唯一 Dart 门面。
abstract final class AndroidPictureInPicture {
  static const String _methodIsSupported = 'isSupported';
  static const String _methodEnter = 'enter';
  static const String _methodUpdate = 'update';
  static const String _methodIsActive = 'isActive';
  static const String _methodExitToBackgroundAudio = 'exitToBackgroundAudio';
  static const String _methodOnChanged = 'onChanged';
  static const String _methodOnAction = 'onAction';

  static const String _argAspectRatio = 'aspectRatio';
  static const String _argPlaying = 'playing';
  static const String _argPlayPauseLabel = 'playPauseLabel';
  static const String _argBackgroundAudioLabel = 'backgroundAudioLabel';
  static const String _argHasNext = 'hasNext';
  static const String _argNextLabel = 'nextLabel';
  static const String _argAutoEnter = 'autoEnter';
  static const String _argSourceRectHint = 'sourceRectHint';

  static const String _keyActive = 'active';
  static const String _keyDismissed = 'dismissed';
  static const String _keyBackgroundAudio = 'backgroundAudio';

  static final StreamController<bool> _modeChanges =
      StreamController<bool>.broadcast();

  static final StreamController<PictureInPictureModeChange> _modeChangeEvents =
      StreamController<PictureInPictureModeChange>.broadcast();

  static final StreamController<PictureInPictureAction> _actions =
      StreamController<PictureInPictureAction>.broadcast();

  /// 上一次送进原生的参数（[enter] / [update] 共用），供 [update] 去重。
  static double? _sentAspectRatio;
  static PictureInPictureControls? _sentControls;
  static bool? _sentAutoEnter;
  static PictureInPictureRect? _sentSourceRectHint;

  /// 能力探测结果缓存。
  static bool? _supported;

  /// 是否已挂上原生回程的接收 handler。
  static bool _listening = false;

  /// 进程内的「当前在不在 PiP 里」。
  static bool _active = false;

  static MethodChannel get _channel => FushiChannels.pictureInPicture;

  /// 本机是否支持（非 Android 恒 false；Android 上问原生）。结果缓存。
  static Future<bool> isSupported() async {
    final bool? cached = _supported;
    if (cached != null) {
      return cached;
    }
    if (defaultTargetPlatform != TargetPlatform.android) {
      return _supported = false;
    }
    _ensureListening();
    bool supported = false;
    try {
      supported =
          await _channel.invokeMethod<bool>(_methodIsSupported) ?? false;
    } on MissingPluginException {
      supported = false;
    } on PlatformException {
      supported = false;
    }
    return _supported = supported;
  }

  /// 请求进入 PiP。[aspectRatio] `<= 0`（或非有限值）时用 16:9。
  static Future<bool> enter({
    required double aspectRatio,
    PictureInPictureControls? controls,
    bool autoEnter = false,
    PictureInPictureRect? sourceRectHint,
  }) async {
    if (!await isSupported()) {
      return false;
    }
    final double clamped = clampPictureInPictureAspectRatio(aspectRatio);
    final PictureInPictureRect? validRect =
        sourceRectHint != null && sourceRectHint.isValid
        ? sourceRectHint
        : null;
    bool entered = false;
    try {
      entered =
          await _channel.invokeMethod<bool>(_methodEnter, <String, Object?>{
            _argAspectRatio: clamped,
            _argAutoEnter: autoEnter,
            if (validRect != null) _argSourceRectHint: validRect.toMap(),
            if (controls != null) ..._controlsArguments(controls),
          }) ??
          false;
    } on MissingPluginException {
      entered = false;
    } on PlatformException {
      entered = false;
    }
    if (entered) {
      if (!_active) {
        _emit(const PictureInPictureModeChange(active: true));
      }
      _sentAspectRatio = clamped;
      _sentControls = controls;
      _sentAutoEnter = autoEnter;
      _sentSourceRectHint = validRect;
    }
    return entered;
  }

  /// 刷新 PiP 参数（PiP 内实时刷新；PiP 外也可用于武装 / 解除 Auto-PiP）。
  ///
  /// 不在 PiP 内且既不武装（`autoEnter == false`）也未曾武装时直接早退，零通道调用。
  static Future<bool> update({
    required double? aspectRatio,
    required PictureInPictureControls? controls,
    bool autoEnter = false,
    PictureInPictureRect? sourceRectHint,
  }) async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    if (!_active && !autoEnter && _sentAutoEnter != true) {
      return false;
    }
    if (!await isSupported()) {
      return false;
    }
    final double? clamped = aspectRatio == null
        ? _sentAspectRatio
        : clampPictureInPictureAspectRatio(aspectRatio);
    final PictureInPictureRect? validRect =
        sourceRectHint != null && sourceRectHint.isValid
        ? sourceRectHint
        : null;
    if (clamped == _sentAspectRatio &&
        controls == _sentControls &&
        autoEnter == _sentAutoEnter &&
        validRect == _sentSourceRectHint) {
      return false;
    }
    // 先记账再发，避免 await 期间下一帧进度 tick 重复发送同一份参数。
    _sentAspectRatio = clamped;
    _sentControls = controls;
    _sentAutoEnter = autoEnter;
    _sentSourceRectHint = validRect;
    try {
      await _channel.invokeMethod<void>(_methodUpdate, <String, Object?>{
        _argAspectRatio: clamped,
        _argAutoEnter: autoEnter,
        if (validRect != null) _argSourceRectHint: validRect.toMap(),
        if (controls != null) ..._controlsArguments(controls),
      });
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
    return true;
  }

  /// 解除 Auto-PiP 武装并撤掉动作键（不在 PiP 且未武装时零通道调用）。
  static Future<bool> disarmAutoEnter() => update(
    aspectRatio: null,
    controls: null,
    autoEnter: false,
    sourceRectHint: null,
  );

  /// 由 PiP 中的「🎧」键调用：原生侧先同步解除 Auto-PiP、标记 backgroundAudio 退出，
  /// 再执行 `moveTaskToBack(true)`。
  static Future<bool> exitToBackgroundAudio() async {
    if (!await isSupported()) {
      return false;
    }
    _sentAutoEnter = false;
    try {
      return await _channel.invokeMethod<bool>(_methodExitToBackgroundAudio) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  static Map<String, Object?> _controlsArguments(
    PictureInPictureControls controls,
  ) => <String, Object?>{
    _argPlaying: controls.playing,
    _argPlayPauseLabel: controls.playPauseLabel,
    if (controls.backgroundAudioLabel != null &&
        controls.backgroundAudioLabel!.isNotEmpty)
      _argBackgroundAudioLabel: controls.backgroundAudioLabel,
    _argHasNext: controls.hasNext,
    if (controls.hasNext &&
        controls.nextLabel != null &&
        controls.nextLabel!.isNotEmpty)
      _argNextLabel: controls.nextLabel,
  };

  /// PiP 模式变化流（true = 进入，false = 退出）。保留供应用外悬浮球等旧订阅者使用。
  static Stream<bool> get modeChanges {
    _ensureListening();
    return _modeChanges.stream;
  }

  /// 完整的 PiP 模式变化事件流（含 `dismissed` 与 `backgroundAudio`）。
  static Stream<PictureInPictureModeChange> get modeChangeEvents {
    _ensureListening();
    return _modeChangeEvents.stream;
  }

  /// 用户在 PiP 窗口上点了动作键。多订阅者安全（broadcast）。
  static Stream<PictureInPictureAction> get actions {
    _ensureListening();
    return _actions.stream;
  }

  /// 当前是否在 PiP 中（进程内缓存）。
  static bool get isActive => _active;

  /// 向原生问一次真值并更新缓存（原生兜底）。
  static Future<bool> refreshActive() async {
    if (!await isSupported()) {
      if (_active) _emit(const PictureInPictureModeChange(active: false));
      return false;
    }
    bool active = _active;
    try {
      active = await _channel.invokeMethod<bool>(_methodIsActive) ?? false;
    } on MissingPluginException {
      active = false;
    } on PlatformException {
      return _active;
    }
    if (active != _active) {
      _emit(PictureInPictureModeChange(active: active));
    }
    return active;
  }

  static void _ensureListening() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((MethodCall call) async {
      final Object? arguments = call.arguments;
      switch (call.method) {
        case _methodOnChanged:
          if (arguments is Map<Object?, Object?>) {
            final bool active = arguments[_keyActive] is bool
                ? arguments[_keyActive]! as bool
                : false;
            final bool dismissed = arguments[_keyDismissed] is bool
                ? arguments[_keyDismissed]! as bool
                : false;
            final bool backgroundAudio = arguments[_keyBackgroundAudio] is bool
                ? arguments[_keyBackgroundAudio]! as bool
                : false;
            debugHandleModeChanged(
              active,
              dismissed: dismissed,
              backgroundAudio: backgroundAudio,
            );
          } else {
            debugHandleModeChanged(arguments is bool && arguments);
          }
        case _methodOnAction:
          if (arguments is String) debugHandleAction(arguments);
      }
      return null;
    });
  }

  static void _emit(PictureInPictureModeChange event) {
    if (_active == event.active) return;
    _active = event.active;
    if (!event.active) {
      _sentAspectRatio = null;
      _sentControls = null;
      _sentAutoEnter = null;
      _sentSourceRectHint = null;
    }
    if (!_modeChanges.isClosed) {
      _modeChanges.add(event.active);
    }
    if (!_modeChangeEvents.isClosed) {
      _modeChangeEvents.add(event);
    }
  }

  /// 测试入口：模拟原生回程。生产路径也复用它。
  @visibleForTesting
  static void debugHandleModeChanged(
    bool active, {
    bool dismissed = false,
    bool backgroundAudio = false,
  }) => _emit(
    PictureInPictureModeChange(
      active: active,
      dismissed: dismissed,
      backgroundAudio: backgroundAudio,
    ),
  );

  /// 测试入口：模拟原生的动作键回程。不认识的名字丢弃。
  @visibleForTesting
  static void debugHandleAction(String wireName) {
    final PictureInPictureAction? action = PictureInPictureAction.values
        .asNameMap()[wireName];
    if (action == null || _actions.isClosed) return;
    _actions.add(action);
  }

  /// 测试入口：清掉能力缓存与 PiP 状态缓存。
  @visibleForTesting
  static void resetForTesting() {
    _supported = null;
    _active = false;
    _sentAspectRatio = null;
    _sentControls = null;
    _sentAutoEnter = null;
    _sentSourceRectHint = null;
    _listening = false;
    _channel.setMethodCallHandler(null);
  }
}

/// 把播放器的状态持续同步进 PiP 参数（含 PiP 外 Auto-PiP 武装），并把动作键接回播放器。
class AndroidPictureInPicturePlaybackSync extends StatefulWidget {
  const AndroidPictureInPicturePlaybackSync({
    required this.playback,
    required this.isPlaying,
    required this.aspectRatio,
    required this.playPauseLabel,
    required this.onPlayPause,
    this.autoEnterEnabled,
    this.sourceRectHint,
    this.backgroundAudioLabel,
    this.onBackgroundAudio,
    this.hasNext,
    this.nextLabel,
    this.onNext,
    super.key,
  });

  final Listenable playback;
  final bool Function() isPlaying;
  final double? Function() aspectRatio;
  final String playPauseLabel;
  final VoidCallback onPlayPause;

  /// PiP 外是否应该武装 Auto-PiP（API 31+ `setAutoEnterEnabled` / API 26–30 回退）。
  final bool Function()? autoEnterEnabled;

  /// 物理像素的画面区域（供 API 31+ `setSourceRectHint`）。
  final PictureInPictureRect? Function()? sourceRectHint;

  final String? backgroundAudioLabel;
  final VoidCallback? onBackgroundAudio;
  final bool Function()? hasNext;
  final String? nextLabel;
  final VoidCallback? onNext;

  static PictureInPictureControls? currentControls() {
    final List<_AndroidPictureInPicturePlaybackSyncState> mounted =
        _AndroidPictureInPicturePlaybackSyncState._mounted;
    return mounted.isEmpty ? null : mounted.last._controls;
  }

  static PictureInPictureRect? currentSourceRectHint() {
    final List<_AndroidPictureInPicturePlaybackSyncState> mounted =
        _AndroidPictureInPicturePlaybackSyncState._mounted;
    return mounted.isEmpty ? null : mounted.last.widget.sourceRectHint?.call();
  }

  @override
  State<AndroidPictureInPicturePlaybackSync> createState() =>
      _AndroidPictureInPicturePlaybackSyncState();
}

class _AndroidPictureInPicturePlaybackSyncState
    extends State<AndroidPictureInPicturePlaybackSync> {
  static final List<_AndroidPictureInPicturePlaybackSyncState> _mounted =
      <_AndroidPictureInPicturePlaybackSyncState>[];

  StreamSubscription<PictureInPictureAction>? _actionSub;
  bool _wasAutoEnterArmed = false;
  bool _postFramePushScheduled = false;
  Size? _lastMediaSize;
  double? _lastDevicePixelRatio;

  bool get _isCurrent => _mounted.isNotEmpty && identical(_mounted.last, this);

  bool get _autoEnter => widget.autoEnterEnabled?.call() ?? false;

  PictureInPictureControls get _controls => PictureInPictureControls(
    playing: widget.isPlaying(),
    playPauseLabel: widget.playPauseLabel,
    backgroundAudioLabel: widget.onBackgroundAudio != null
        ? widget.backgroundAudioLabel
        : null,
    hasNext: widget.onNext != null && (widget.hasNext?.call() ?? false),
    nextLabel: widget.nextLabel,
  );

  void _schedulePostFramePush() {
    if (_postFramePushScheduled) return;
    _postFramePushScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _postFramePushScheduled = false;
      if (!mounted) return;
      _push();
    });
  }

  @override
  void initState() {
    super.initState();
    _mounted.add(this);
    widget.playback.addListener(_push);
    _actionSub = AndroidPictureInPicture.actions.listen(_handleAction);
    _schedulePostFramePush();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final Size? size = MediaQuery.maybeSizeOf(context);
    final double? dpr = MediaQuery.maybeDevicePixelRatioOf(context);
    if (size != _lastMediaSize || dpr != _lastDevicePixelRatio) {
      _lastMediaSize = size;
      _lastDevicePixelRatio = dpr;
      _schedulePostFramePush();
    }
  }

  @override
  void didUpdateWidget(AndroidPictureInPicturePlaybackSync oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.playback, widget.playback)) {
      oldWidget.playback.removeListener(_push);
      widget.playback.addListener(_push);
    }
    _schedulePostFramePush();
  }

  @override
  void dispose() {
    widget.playback.removeListener(_push);
    unawaited(_actionSub?.cancel());
    _actionSub = null;
    _mounted.remove(this);
    if (_mounted.isNotEmpty) {
      _mounted.last._push();
    } else {
      unawaited(
        AndroidPictureInPicture.update(
          aspectRatio: null,
          controls: null,
          autoEnter: false,
          sourceRectHint: null,
        ),
      );
    }
    super.dispose();
  }

  void _push() {
    if (!_isCurrent) return;
    final bool inPip = AndroidPictureInPicture.isActive;
    final bool autoEnter = _autoEnter;
    if (!inPip && !autoEnter && !_wasAutoEnterArmed) return;
    _wasAutoEnterArmed = autoEnter;
    unawaited(
      AndroidPictureInPicture.update(
        aspectRatio: widget.aspectRatio(),
        controls: _controls,
        autoEnter: autoEnter,
        sourceRectHint: inPip ? null : widget.sourceRectHint?.call(),
      ),
    );
  }

  void _handleAction(PictureInPictureAction action) {
    if (!_isCurrent) return;
    switch (action) {
      case PictureInPictureAction.backgroundAudio:
        widget.onBackgroundAudio?.call();
      case PictureInPictureAction.playPause:
        widget.onPlayPause();
      case PictureInPictureAction.next:
        widget.onNext?.call();
    }
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

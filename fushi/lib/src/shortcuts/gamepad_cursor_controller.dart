import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:fushi/src/focus/fushi_focus_scroll.dart';
import 'package:fushi/src/shortcuts/dictionary_popup_gamepad.dart';
import 'package:fushi/src/shortcuts/gamepad_analog_bridge.dart';
import 'package:fushi/src/shortcuts/gamepad_analog_math.dart';
import 'package:fushi/src/shortcuts/gamepad_analog_surface_registry.dart';
import 'package:fushi/src/shortcuts/gamepad_cursor_settings.dart';
import 'package:fushi/src/shortcuts/input_binding.dart';
import 'package:fushi/src/shortcuts/shortcut_action.dart';
import 'package:fushi/src/shortcuts/shortcut_registry.dart';

/// Callback used to query the currently active video sidebar's scroll hook
/// without importing `media/video/` from `shortcuts/`.
typedef SidebarScrollCallback = bool Function(double dy);

/// Lightweight registry for the currently attached push-aside player sidebar.
/// `VideoSidebarGamepadController` attaches/detaches automatically.
class ActiveVideoSidebarScrollRegistry {
  ActiveVideoSidebarScrollRegistry._();

  static Object? _owner;
  static SidebarScrollCallback? _scrollBy;

  static bool get isAttached => _scrollBy != null;

  static void attach(Object owner, SidebarScrollCallback scrollBy) {
    _owner = owner;
    _scrollBy = scrollBy;
  }

  static void detach(Object owner) {
    if (identical(_owner, owner)) {
      _owner = null;
      _scrollBy = null;
    }
  }

  static bool scrollBy(double dy) => _scrollBy?.call(dy) ?? false;

  @visibleForTesting
  static void resetForTest() {
    _owner = null;
    _scrollBy = null;
  }
}

/// Snapshot of runtime cursor configuration pushed from `AppModel`.
@immutable
class GamepadCursorConfig {
  const GamepadCursorConfig({
    this.enabled = GamepadCursorDefaults.enabled,
    this.activationMode = GamepadCursorDefaults.activationMode,
    this.shortcutAutoHide = GamepadCursorDefaults.shortcutAutoHide,
    this.cursorStick = GamepadCursorDefaults.cursorStick,
    this.cursorSpeed = GamepadCursorDefaults.cursorSpeed,
    this.scrollSpeed = GamepadCursorDefaults.scrollSpeed,
    this.deadzone = GamepadCursorDefaults.deadzone,
    this.autoHide = GamepadCursorDefaults.autoHide,
    this.hoverLookup = GamepadCursorDefaults.hoverLookup,
    this.style = GamepadCursorDefaults.style,
    this.sizeScale = GamepadCursorDefaults.sizeScale,
    this.colorPreset = GamepadCursorDefaults.color,
    this.customColor,
    this.opacity = GamepadCursorDefaults.opacity,
    this.outline = GamepadCursorDefaults.outline,
    this.clickAnimation = GamepadCursorDefaults.clickAnimation,
  });

  final bool enabled;
  final GamepadCursorActivationMode activationMode;
  final bool shortcutAutoHide;
  final GamepadCursorStick cursorStick;
  final double cursorSpeed;
  final double scrollSpeed;
  final double deadzone;
  final GamepadCursorAutoHide autoHide;
  final bool hoverLookup;
  final GamepadCursorStyleKind style;
  final double sizeScale;
  final GamepadCursorColorPreset colorPreset;
  final Color? customColor;
  final double opacity;

  GamepadCursorColorSelection get colorSelection {
    final Color? custom = customColor;
    if (custom != null) return GamepadCursorColorSelection.custom(custom);
    return GamepadCursorColorSelection.preset(colorPreset);
  }

  final GamepadCursorOutline outline;
  final bool clickAnimation;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GamepadCursorConfig &&
          enabled == other.enabled &&
          activationMode == other.activationMode &&
          shortcutAutoHide == other.shortcutAutoHide &&
          cursorStick == other.cursorStick &&
          cursorSpeed == other.cursorSpeed &&
          scrollSpeed == other.scrollSpeed &&
          deadzone == other.deadzone &&
          autoHide == other.autoHide &&
          hoverLookup == other.hoverLookup &&
          style == other.style &&
          sizeScale == other.sizeScale &&
          colorPreset == other.colorPreset &&
          customColor == other.customColor &&
          opacity == other.opacity &&
          outline == other.outline &&
          clickAnimation == other.clickAnimation;

  @override
  int get hashCode => Object.hash(
    enabled,
    activationMode,
    shortcutAutoHide,
    cursorStick,
    cursorSpeed,
    scrollSpeed,
    deadzone,
    autoHide,
    hoverLookup,
    style,
    sizeScale,
    colorPreset,
    customColor,
    opacity,
    outline,
    clickAnimation,
  );
}

enum _ActiveWebViewScrollTarget { none, popup, epub }

/// Central 120 Hz controller for the virtual cursor and continuous analog
/// scroll engine (Stage 2.3B).
///
/// Performance contract:
/// - The 120 Hz [Ticker] runs **ONLY** while at least one active stick is
///   outside the deadzone. When neutral, stowed, or in touch mode, **0 tickers**
///   and **0 rebuilds** run.
/// - Auto-hide uses a single one-shot [Timer].
/// - Hover never dispatches `PointerHoverEvent` / `ACTION_HOVER_MOVE` / JS
///   `mousemove`. Opt-in hover lookup fires only when [GamepadCursorConfig.hoverLookup]
///   is `true`.
class GamepadCursorController extends ChangeNotifier
    implements GamepadAnalogBridgeListener {
  GamepadCursorController({
    GamepadAnalogBridge? bridge,
    TickerProvider? tickerProvider,
    DateTime Function()? clock,
  }) : _bridge = bridge ?? GamepadAnalogBridge.createDefault(),
       _clock = clock ?? DateTime.now {
    _webViewVelocityDriver = WebViewAnalogVelocityDriver(
      onSend: _sendWebViewVelocity,
    );
    if (tickerProvider != null) {
      attachTickerProvider(tickerProvider);
    }
  }

  static final GamepadCursorController instance = GamepadCursorController();

  static const Duration _hoverLookupThrottle = Duration(milliseconds: 120);

  GamepadAnalogBridge _bridge;
  final DateTime Function() _clock;
  late final WebViewAnalogVelocityDriver _webViewVelocityDriver;
  _ActiveWebViewScrollTarget _activeWebViewTarget =
      _ActiveWebViewScrollTarget.none;
  DictionaryPopupGamepadHooks? _activeWebViewPopupHooks;
  EpubAnalogSurfaceHost? _activeWebViewEpubHost;
  Ticker? _ticker;
  Duration? _lastElapsed;
  Timer? _autoHideTimer;
  Timer? _hoverLookupTimer;

  GamepadCursorConfig _config = const GamepadCursorConfig();
  Color? _themePrimaryColor;
  late ResolvedGamepadCursorVisuals _visuals = resolveGamepadCursorVisuals(
    style: GamepadCursorDefaults.style,
    sizeScale: GamepadCursorDefaults.sizeScale,
    colorPreset: GamepadCursorDefaults.color,
    opacity: GamepadCursorDefaults.opacity,
    outline: GamepadCursorDefaults.outline,
    clickAnimation: GamepadCursorDefaults.clickAnimation,
  );
  late final ValueNotifier<ResolvedGamepadCursorVisuals> _visualsNotifier =
      ValueNotifier<ResolvedGamepadCursorVisuals>(_visuals);
  GamepadAnalogSample _sample = GamepadAnalogSample.zero;
  AnalogScrollAxisLock _scrollAxisLock = AnalogScrollAxisLock.none;
  final SubPixelAccumulator _cursorAccum = SubPixelAccumulator();
  final SubPixelAccumulator _scrollAccum = SubPixelAccumulator();

  GlobalKey<NavigatorState>? navigatorKey;
  FushiShortcutRegistry? _registry;
  bool _attached = false;

  Size _viewportSize = Size.zero;
  double _devicePixelRatio = 1.0;
  int? _viewId;

  bool _visible = false;
  final ValueNotifier<bool> _visibleNotifier = ValueNotifier<bool>(false);
  bool _hasPosition = false;
  Offset _position = Offset.zero;
  Offset? _lastHiddenByDpadPosition;
  DateTime? _lastHiddenByDpadAt;
  bool _primaryPressed = false;
  final ValueNotifier<bool> _primaryPressedNotifier = ValueNotifier<bool>(
    false,
  );
  int _syntheticPointerDepth = 0;

  bool _rawInputClaimed = false;
  bool _suspendSelectForLookup = false;
  bool _shortcutCaptureActive = false;
  List<int> _toggleKeyCodes = const <int>[
    107,
  ]; // default R3 = KEYCODE_BUTTON_THUMBR
  List<int> _clickKeyCodes = const <int>[96]; // default A = KEYCODE_BUTTON_A

  /// Tracks Flutter pointer IDs belonging to synthetic cursor touches so global
  /// pointer listeners never mistake a cursor click for a real finger touch.
  final Set<int> _syntheticPointerIds = <int>{};

  bool get visible => _visible;
  ValueListenable<bool> get visibleListenable => _visibleNotifier;
  Offset get position => _position;
  Offset? get lastHiddenByDpadPosition => _lastHiddenByDpadPosition;
  bool get usesNativeCursorOverlay => _bridge.supportsNativeCursorOverlay;
  bool get primaryPressed => _primaryPressed;
  ValueListenable<bool> get primaryPressedListenable => _primaryPressedNotifier;
  GamepadCursorConfig get config => _config;
  ResolvedGamepadCursorVisuals get visuals => _visuals;
  ValueListenable<ResolvedGamepadCursorVisuals> get visualsListenable =>
      _visualsNotifier;
  List<int> get clickKeyCodes => List<int>.unmodifiable(_clickKeyCodes);
  bool get isTickerActive => _ticker?.isActive ?? false;
  bool get hasAutoHideTimer => _autoHideTimer?.isActive ?? false;
  bool get isSyntheticTouchActive => _syntheticPointerDepth > 0;
  bool isSyntheticPointer(int pointerId) =>
      _syntheticPointerDepth > 0 || _syntheticPointerIds.contains(pointerId);

  /// Records a pointer ID observed during an active synthetic touch window.
  void trackPointerDown(int pointerId) {
    if (_syntheticPointerDepth > 0) {
      _syntheticPointerIds.add(pointerId);
    }
  }

  void trackPointerUpOrCancel(int pointerId) {
    _syntheticPointerIds.remove(pointerId);
  }

  @visibleForTesting
  void setBridgeForTest(GamepadAnalogBridge bridge) {
    if (_attached) _bridge.detach(this);
    _bridge = bridge;
    if (_attached) _bridge.attach(this);
  }

  void attachTickerProvider(TickerProvider provider) {
    _ticker?.dispose();
    _ticker = provider.createTicker(_onTick);
  }

  void detachTickerProvider() {
    _stopTicker();
    _ticker?.dispose();
    _ticker = null;
  }

  void start({FushiShortcutRegistry? registry}) {
    if (!_attached) {
      _attached = true;
      _bridge.attach(this);
      GamepadShortcutCaptureGuard.onChanged = _onShortcutCaptureChanged;
    }
    bindShortcutRegistry(registry);
    _pushFullConfigToNative();
    _bridge.syncCursorStyle(_visuals);
  }

  void stop() {
    _cancelAutoHideTimer();
    _hoverLookupTimer?.cancel();
    _hoverLookupTimer = null;
    _stopActiveWebViewScroll();
    _stopTicker();
    if (_primaryPressed) {
      _primaryPressed = false;
      _primaryPressedNotifier.value = false;
      _syntheticPointerDepth = 0;
      _syntheticPointerIds.clear();
      _bridge.cancelSyntheticTouch();
    }
    if (_attached) {
      _attached = false;
      _bridge.detach(this);
      if (GamepadShortcutCaptureGuard.onChanged == _onShortcutCaptureChanged) {
        GamepadShortcutCaptureGuard.onChanged = null;
      }
    }
    bindShortcutRegistry(null);
  }

  void bindShortcutRegistry(FushiShortcutRegistry? registry) {
    if (identical(_registry, registry)) return;
    _registry?.removeListener(_onRegistryChanged);
    _registry = registry;
    _registry?.addListener(_onRegistryChanged);
    _refreshToggleKeyCodes();
    _refreshClickKeyCodes();
  }

  void _onRegistryChanged() {
    _refreshToggleKeyCodes();
    _refreshClickKeyCodes();
    _pushFullConfigToNative();
  }

  void _refreshToggleKeyCodes() {
    final FushiShortcutRegistry? reg = _registry;
    if (reg == null) {
      _toggleKeyCodes = const <int>[107]; // KEYCODE_BUTTON_THUMBR
      return;
    }
    final List<GamepadBinding> bindings = reg
        .bindingsFor(ShortcutAction.gamepadToggleVirtualCursor)
        .gamepadBindings;
    final List<int> codes = <int>[];
    for (final GamepadBinding b in bindings) {
      final int? code = androidKeyCodeForGamepadButton(b.button);
      if (code != null && !codes.contains(code)) {
        codes.add(code);
      }
    }
    _toggleKeyCodes = codes;
  }

  void _refreshClickKeyCodes() {
    final FushiShortcutRegistry? reg = _registry;
    if (reg == null) {
      _clickKeyCodes = const <int>[96]; // KEYCODE_BUTTON_A
      return;
    }
    final List<GamepadBinding> bindings = reg
        .bindingsFor(ShortcutAction.gamepadCursorClick)
        .gamepadBindings;
    final List<int> codes = <int>[];
    for (final GamepadBinding b in bindings) {
      final int? code = androidKeyCodeForGamepadButton(b.button);
      if (code != null && !codes.contains(code)) {
        codes.add(code);
      }
    }
    _clickKeyCodes = codes;
  }

  /// Updates the active theme primary color used when
  /// [GamepadCursorColorPreset.theme] is selected.
  void updateThemePrimaryColor(Color color) {
    if (_themePrimaryColor == color) return;
    _themePrimaryColor = color;
    _refreshVisualsAndSyncStyle();
  }

  void _refreshVisualsAndSyncStyle() {
    final ResolvedGamepadCursorVisuals next = resolveGamepadCursorVisuals(
      style: _config.style,
      sizeScale: _config.sizeScale,
      colorPreset: _config.colorPreset,
      customColor: _config.customColor,
      opacity: _config.opacity,
      outline: _config.outline,
      clickAnimation: _config.clickAnimation,
      themePrimary: _themePrimaryColor,
    );
    if (next == _visuals) return;
    _visuals = next;
    _visualsNotifier.value = next;
    _bridge.syncCursorStyle(next);
  }

  /// Clears any pending D-pad handoff position (e.g. route change / touch).
  void clearPendingDpadHandoff() {
    _lastHiddenByDpadPosition = null;
    _lastHiddenByDpadAt = null;
  }

  /// Consumes the cursor logical position for D-pad Option B handoff.
  /// On Desktop/iOS (where D-pad may arrive in Dart before a native hide
  /// event), hides the visible cursor immediately and returns its position.
  Offset? consumeDpadHandoffPosition({
    Duration maxAge = const Duration(milliseconds: 250),
  }) {
    if (_visible && _config.enabled && _hasPosition) {
      final Offset pos = _position;
      clearPendingDpadHandoff();
      _hideInternal(notifyNative: true);
      return pos;
    }
    final Offset? pending = _lastHiddenByDpadPosition;
    final DateTime? at = _lastHiddenByDpadAt;
    _lastHiddenByDpadPosition = null;
    _lastHiddenByDpadAt = null;
    if (pending == null) return null;
    if (at != null && _clock().difference(at) > maxAge) return null;
    return pending;
  }

  void _onShortcutCaptureChanged(bool active) {
    _shortcutCaptureActive = active;
    _bridge.setShortcutCaptureActive(active);
  }

  void updateConfig(GamepadCursorConfig next) {
    if (_config == next) return;
    final bool wasEnabled = _config.enabled;
    final GamepadCursorActivationMode prevMode = _config.activationMode;
    final bool prevShortcutAutoHide = _config.shortcutAutoHide;
    _config = next;

    if (!next.enabled) {
      clearPendingDpadHandoff();
      _sample = GamepadAnalogSample.zero;
      _scrollAxisLock = AnalogScrollAxisLock.none;
      _cursorAccum.reset();
      _scrollAccum.reset();
      _stopActiveWebViewScroll();
      EpubAnalogSurfaceRegistry.current?.resetScrollQueue();
      DictionaryPopupGamepadRegistry.current?.clearPendingScroll();
      _hideInternal(notifyNative: false);
      _stopTicker();
    } else if (_visible &&
        (prevMode != next.activationMode ||
            prevShortcutAutoHide != next.shortcutAutoHide ||
            wasEnabled != next.enabled)) {
      _syncAutoHideTimer();
    }

    _refreshVisualsAndSyncStyle();
    _pushFullConfigToNative();
    notifyListeners();
  }

  void updateSuspendState({
    required bool rawInputClaimed,
    required bool suspendSelectForLookup,
  }) {
    if (_rawInputClaimed == rawInputClaimed &&
        _suspendSelectForLookup == suspendSelectForLookup) {
      return;
    }
    _rawInputClaimed = rawInputClaimed;
    _suspendSelectForLookup = suspendSelectForLookup;
    _bridge.setSuspendToggle(
      rawInputClaimed: rawInputClaimed,
      suspendSelectForLookup: suspendSelectForLookup,
    );
  }

  void updateViewport({
    required Size size,
    required double devicePixelRatio,
    int? viewId,
  }) {
    _viewportSize = size;
    if (devicePixelRatio > 0 && devicePixelRatio.isFinite) {
      _devicePixelRatio = devicePixelRatio;
    }
    _viewId = viewId;
    if (_hasPosition && size != Size.zero) {
      final Offset clamped = _clampToViewport(_position);
      if (clamped != _position) {
        _position = clamped;
        if (_primaryPressed) {
          unawaited(
            _bridge.dispatchSyntheticTouch(
              action: GamepadSyntheticTouchAction.move,
              logicalX: _position.dx,
              logicalY: _position.dy,
              dpr: _devicePixelRatio,
            ),
          );
        }
        notifyListeners();
      }
    }
  }

  void _pushFullConfigToNative() {
    _bridge.syncConfig(
      enabled: _config.enabled,
      toggleKeyCodes: _toggleKeyCodes,
      clickKeyCodes: _clickKeyCodes,
      shortcutCaptureActive: _shortcutCaptureActive,
      rawInputClaimed: _rawInputClaimed,
      suspendSelectForLookup: _suspendSelectForLookup,
      cursorVisible: _visible,
      activationMode: _config.activationMode,
      shortcutAutoHide: _config.shortcutAutoHide,
      cursorStick: _config.cursorStick,
      cursorSpeed: _config.cursorSpeed,
      deadzone: _config.deadzone,
      autoHideSeconds: _config.autoHide.seconds,
      hoverLookup: _config.hoverLookup,
    );
  }

  Offset _clampToViewport(Offset pos) {
    if (_viewportSize == Size.zero) return pos;
    return Offset(
      pos.dx.clamp(0.0, _viewportSize.width),
      pos.dy.clamp(0.0, _viewportSize.height),
    );
  }

  void _ensureInitialPosition() {
    if (_hasPosition) {
      _position = _clampToViewport(_position);
      return;
    }
    _position = _viewportSize == Size.zero
        ? Offset.zero
        : Offset(_viewportSize.width / 2.0, _viewportSize.height / 2.0);
    _hasPosition = true;
  }

  void _show({bool resetTimer = true}) {
    if (!_config.enabled) return;
    clearPendingDpadHandoff();
    final bool wasVisible = _visible;
    _ensureInitialPosition();
    _visible = true;
    _visibleNotifier.value = true;
    if (!wasVisible) {
      _bridge.setCursorVisible(true);
      notifyListeners();
    }
    if (resetTimer) {
      _syncAutoHideTimer();
    }
  }

  void _hideInternal({required bool notifyNative}) {
    _cancelAutoHideTimer();
    _hoverLookupTimer?.cancel();
    _hoverLookupTimer = null;
    if (_primaryPressed) {
      _primaryPressed = false;
      _primaryPressedNotifier.value = false;
      _syntheticPointerDepth = 0;
      _syntheticPointerIds.clear();
      if (notifyNative) {
        _bridge.cancelSyntheticTouch();
      }
    }
    if (!_visible) return;
    _visible = false;
    _visibleNotifier.value = false;
    _cursorAccum.reset();
    if (notifyNative) {
      _bridge.setCursorVisible(false);
    }
    notifyListeners();
  }

  void hide({bool notifyNative = true}) {
    _hideInternal(notifyNative: notifyNative);
  }

  void toggleByShortcut() {
    if (!_config.enabled) return;
    if (usesNativeCursorOverlay) {
      _bridge.toggleCursor();
      return;
    }
    if (_visible) {
      _hideInternal(notifyNative: true);
    } else {
      _show(resetTimer: true);
    }
  }

  bool get _autoHideTimerEnabled {
    final Duration? timeout = _config.autoHide.duration;
    if (timeout == null) return false;
    if (_config.activationMode == GamepadCursorActivationMode.shortcutToggle) {
      return _config.shortcutAutoHide;
    }
    return true;
  }

  void _cancelAutoHideTimer() {
    _autoHideTimer?.cancel();
    _autoHideTimer = null;
  }

  void _syncAutoHideTimer() {
    _cancelAutoHideTimer();
    if (usesNativeCursorOverlay) return;
    if (!_visible || !_autoHideTimerEnabled || _primaryPressed) return;
    final Duration? timeout = _config.autoHide.duration;
    if (timeout == null) return;
    _autoHideTimer = Timer(timeout, () {
      _autoHideTimer = null;
      if (!_primaryPressed && _visible) {
        _hideInternal(notifyNative: true);
      }
    });
  }

  void _startTickerIfNeeded() {
    final Ticker? t = _ticker;
    if (t == null || t.isActive) return;
    _lastElapsed = null;
    t.start();
  }

  void _stopTicker() {
    _lastElapsed = null;
    final Ticker? t = _ticker;
    if (t != null && t.isActive) {
      t.stop();
    }
  }

  (double, double) _cursorStickRaw() =>
      _config.cursorStick == GamepadCursorStick.right
      ? (_sample.rightX, _sample.rightY)
      : (_sample.leftX, _sample.leftY);

  (double, double) _scrollStickRaw() =>
      _config.cursorStick == GamepadCursorStick.right
      ? (_sample.leftX, _sample.leftY)
      : (_sample.rightX, _sample.rightY);

  // ---- GamepadAnalogBridgeListener ----

  @override
  void onAnalogState(GamepadAnalogSample sample) {
    _sample = sample;
    if (sample.cursorPosition != null) {
      _position = sample.cursorPosition!;
      _hasPosition = true;
    }
    if (!_config.enabled) {
      _stopTicker();
      return;
    }

    final (double cx, double cy) = _cursorStickRaw();
    final AnalogStickVector cursorVec = GamepadAnalogMath.cursorVector(
      cx,
      cy,
      deadzone: _config.deadzone,
    );
    final (double sx, double sy) = _scrollStickRaw();
    final AnalogStickVector scrollVec = GamepadAnalogMath.scrollVector(
      sx,
      sy,
      deadzone: _config.deadzone,
    );

    if (!usesNativeCursorOverlay) {
      if (!cursorVec.isNeutral) {
        if (_config.activationMode == GamepadCursorActivationMode.autoWake) {
          if (!_visible) _show(resetTimer: false);
          _cancelAutoHideTimer();
        } else if (_visible) {
          // Already toggled visible in shortcutToggle mode: pause auto-hide while moving.
          _cancelAutoHideTimer();
        }
      } else if (_visible) {
        _cursorAccum.reset();
        _syncAutoHideTimer();
      }
    }

    bool needsFlutterScrollTick = false;
    if (scrollVec.isNeutral) {
      _scrollAxisLock = AnalogScrollAxisLock.none;
      _scrollAccum.reset();
      _stopActiveWebViewScroll();
      // Immediately clear pending WebView scroll deltas -> 0 ms stop latency.
      EpubAnalogSurfaceRegistry.current?.resetScrollQueue();
      DictionaryPopupGamepadRegistry.current?.clearPendingScroll();
    } else {
      _scrollAxisLock = GamepadAnalogMath.updateAxisLock(
        _scrollAxisLock,
        scrollVec,
      );
      needsFlutterScrollTick = _routeAnalogScrollVelocity(
        scrollVec,
        _scrollAxisLock,
      );
    }

    final bool needsCursorTick =
        !usesNativeCursorOverlay && _visible && !cursorVec.isNeutral;
    if (needsCursorTick || needsFlutterScrollTick) {
      _startTickerIfNeeded();
    } else {
      _stopTicker();
    }
  }

  @override
  void onToggleCursorShortcut() => toggleByShortcut();

  @override
  void onCursorStateChanged({required bool visible, Offset? position}) {
    if (position != null) {
      _position = position;
      _hasPosition = true;
    }
    if (visible) {
      if (!_config.enabled) return;
      clearPendingDpadHandoff();
      final bool wasVisible = _visible;
      _visible = true;
      _visibleNotifier.value = true;
      if (!wasVisible) {
        notifyListeners();
      }
    } else {
      _cancelAutoHideTimer();
      _hoverLookupTimer?.cancel();
      _hoverLookupTimer = null;
      if (_primaryPressed || _syntheticPointerDepth > 0) {
        _primaryPressed = false;
        _primaryPressedNotifier.value = false;
        _syntheticPointerDepth = 0;
        _syntheticPointerIds.clear();
      }
      if (_visible) {
        _visible = false;
        _visibleNotifier.value = false;
        _cursorAccum.reset();
        notifyListeners();
      }
    }
  }

  @override
  void onCursorHoverMove(Offset position) {
    _position = position;
    _hasPosition = true;
    if (!_visible || !_config.hoverLookup || _primaryPressed) return;
    _dispatchHoverLookupNow();
  }

  @override
  void onCursorPrimaryButton(bool down, {Offset? position}) {
    if (!_config.enabled) return;
    if (position != null) {
      _position = position;
      _hasPosition = true;
    }
    if (down) {
      if (!_visible) return;
      _primaryPressed = true;
      _primaryPressedNotifier.value = true;
      _syntheticPointerDepth += 1;
      _cancelAutoHideTimer();
      if (!usesNativeCursorOverlay) {
        unawaited(
          _bridge.dispatchSyntheticTouch(
            action: GamepadSyntheticTouchAction.down,
            logicalX: _position.dx,
            logicalY: _position.dy,
            dpr: _devicePixelRatio,
          ),
        );
      }
      notifyListeners();
    } else {
      if (!_primaryPressed && _syntheticPointerDepth == 0) return;
      _primaryPressed = false;
      _primaryPressedNotifier.value = false;
      if (usesNativeCursorOverlay) {
        if (_syntheticPointerDepth > 0) _syntheticPointerDepth -= 1;
        if (_syntheticPointerDepth == 0) _syntheticPointerIds.clear();
      } else {
        final Future<void> upDone = _bridge.dispatchSyntheticTouch(
          action: GamepadSyntheticTouchAction.up,
          logicalX: _position.dx,
          logicalY: _position.dy,
          dpr: _devicePixelRatio,
        );
        unawaited(
          upDone.whenComplete(() {
            if (_syntheticPointerDepth > 0) _syntheticPointerDepth -= 1;
            if (_syntheticPointerDepth == 0) _syntheticPointerIds.clear();
          }),
        );
      }
      _syncAutoHideTimer();
      notifyListeners();
    }
  }

  @override
  void onRealTouchDetected({Offset? position}) {
    if (position != null) {
      _position = position;
      _hasPosition = true;
    }
    clearPendingDpadHandoff();
    _stopActiveWebViewScroll();
    _hideInternal(notifyNative: false);
  }

  @override
  void onPhysicalDpadUsed({Offset? position}) {
    if (position != null) {
      _position = position;
      _hasPosition = true;
    }
    _lastHiddenByDpadPosition = position ?? _position;
    _lastHiddenByDpadAt = _clock();
    _hideInternal(notifyNative: false);
  }

  @override
  void onAnalogReset() {
    _sample = GamepadAnalogSample.zero;
    _scrollAxisLock = AnalogScrollAxisLock.none;
    _cursorAccum.reset();
    _scrollAccum.reset();
    _stopActiveWebViewScroll();
    EpubAnalogSurfaceRegistry.current?.resetScrollQueue();
    DictionaryPopupGamepadRegistry.current?.clearPendingScroll();
    if (_primaryPressed) {
      _primaryPressed = false;
      _primaryPressedNotifier.value = false;
      _syntheticPointerDepth = 0;
      _syntheticPointerIds.clear();
    }
    _stopTicker();
    if (_visible) _syncAutoHideTimer();
    notifyListeners();
  }

  // ---- Frame tick ----

  void _onTick(Duration elapsed) {
    final Duration? prev = _lastElapsed;
    _lastElapsed = elapsed;
    final double dtSeconds = prev == null
        ? (1.0 / 120.0)
        : (elapsed - prev).inMicroseconds / 1000000.0;
    stepFrame(dtSeconds);
  }

  /// Advances cursor and analog scroll by [dtSeconds]. Exposed for deterministic
  /// unit testing.
  @visibleForTesting
  void stepFrame(double dtSeconds) {
    if (!_config.enabled) {
      _stopTicker();
      return;
    }

    final (double cx, double cy) = _cursorStickRaw();
    final AnalogStickVector cursorVec = GamepadAnalogMath.cursorVector(
      cx,
      cy,
      deadzone: _config.deadzone,
    );
    final (double sx, double sy) = _scrollStickRaw();
    final AnalogStickVector scrollVec = GamepadAnalogMath.scrollVector(
      sx,
      sy,
      deadzone: _config.deadzone,
    );

    bool anyActive = false;

    if (!usesNativeCursorOverlay && _visible && !cursorVec.isNeutral) {
      anyActive = true;
      final Offset delta = GamepadAnalogMath.cursorDelta(
        cursorVec,
        speedPxPerSec: _config.cursorSpeed,
        dtSeconds: dtSeconds,
      );
      final double stepSize = _devicePixelRatio > 1.0
          ? (1.0 / _devicePixelRatio)
          : 1.0;
      final Offset step = _cursorAccum.consumeStep(
        delta.dx,
        delta.dy,
        stepSize: stepSize,
      );
      if (step != Offset.zero) {
        final Offset next = _clampToViewport(_position + step);
        if (next != _position) {
          _position = next;
          if (_primaryPressed) {
            unawaited(
              _bridge.dispatchSyntheticTouch(
                action: GamepadSyntheticTouchAction.move,
                logicalX: _position.dx,
                logicalY: _position.dy,
                dpr: _devicePixelRatio,
              ),
            );
          }
          notifyListeners();
          if (_config.hoverLookup) {
            _scheduleHoverLookup();
          }
        }
      }
    }

    if (!scrollVec.isNeutral) {
      _scrollAxisLock = GamepadAnalogMath.updateAxisLock(
        _scrollAxisLock,
        scrollVec,
      );
      final bool needsFlutterTick = _routeAnalogScrollVelocity(
        scrollVec,
        _scrollAxisLock,
      );
      if (needsFlutterTick) {
        anyActive = true;
        final Offset delta = GamepadAnalogMath.scrollDelta(
          scrollVec,
          _scrollAxisLock,
          speedPxPerSec: _config.scrollSpeed,
          dtSeconds: dtSeconds,
        );
        final Offset whole = _scrollAccum.consumeWhole(delta.dx, delta.dy);
        if (whole != Offset.zero) {
          _dispatchAnalogScroll(whole.dx, whole.dy, _scrollAxisLock);
        }
      }
    }

    if (!anyActive) {
      _stopTicker();
    }
  }

  void _sendWebViewVelocity(double vx, double vy) {
    switch (_activeWebViewTarget) {
      case _ActiveWebViewScrollTarget.popup:
        final DictionaryPopupGamepadHooks? hooks = _activeWebViewPopupHooks;
        if (hooks != null && hooks.setAnalogScrollVelocity != null) {
          unawaited(hooks.setAnalogScrollVelocity!(vy));
        }
        break;
      case _ActiveWebViewScrollTarget.epub:
        _activeWebViewEpubHost?.setAnalogScrollVelocity(vx, vy);
        break;
      case _ActiveWebViewScrollTarget.none:
        break;
    }
  }

  void _stopActiveWebViewScroll() {
    if (_activeWebViewTarget == _ActiveWebViewScrollTarget.none &&
        !_webViewVelocityDriver.isActive) {
      return;
    }
    _webViewVelocityDriver.stop();
    _activeWebViewTarget = _ActiveWebViewScrollTarget.none;
    _activeWebViewPopupHooks = null;
    _activeWebViewEpubHost = null;
  }

  void _activateEpubVelocity(EpubAnalogSurfaceHost epub, double vx, double vy) {
    if (_activeWebViewTarget != _ActiveWebViewScrollTarget.epub ||
        !identical(_activeWebViewEpubHost, epub)) {
      _stopActiveWebViewScroll();
      _activeWebViewTarget = _ActiveWebViewScrollTarget.epub;
      _activeWebViewEpubHost = epub;
    }
    _webViewVelocityDriver.setVelocity(vx, vy);
  }

  /// Routes a non-neutral scroll vector to either an in-WebView 120 Hz `rAF`
  /// velocity loop (returning `false` so Flutter's Ticker can sleep) or keeps
  /// Flutter's 120 Hz Ticker active for native Flutter scrollables (returning `true`).
  bool _routeAnalogScrollVelocity(
    AnalogStickVector scrollVec,
    AnalogScrollAxisLock lock,
  ) {
    final double speed = _config.scrollSpeed;
    final double vx = lock == AnalogScrollAxisLock.horizontal
        ? scrollVec.x * speed
        : 0.0;
    final double vy = lock == AnalogScrollAxisLock.vertical
        ? scrollVec.y * speed
        : 0.0;

    // Priority 1: Dictionary Popup open.
    final DictionaryPopupGamepadHooks? popup =
        DictionaryPopupGamepadRegistry.current;
    if (popup != null && popup.hasVisiblePopup()) {
      if (popup.setAnalogScrollVelocity != null) {
        if (_activeWebViewTarget != _ActiveWebViewScrollTarget.popup ||
            !identical(_activeWebViewPopupHooks, popup)) {
          _stopActiveWebViewScroll();
          _activeWebViewTarget = _ActiveWebViewScrollTarget.popup;
          _activeWebViewPopupHooks = popup;
        }
        _webViewVelocityDriver.setVelocity(0.0, vy);
        return false;
      }
      _stopActiveWebViewScroll();
      return true;
    }

    // Priority 2: Player Sidebar open.
    if (!_isTopRoutePopupModal() &&
        ActiveVideoSidebarScrollRegistry.isAttached) {
      _stopActiveWebViewScroll();
      return true;
    }

    // Priority 3: Top Flutter PopupRoute modal (never leak scroll to EPUB behind it).
    if (_isTopRoutePopupModal()) {
      _stopActiveWebViewScroll();
      return true;
    }

    // Priority 4: EPUB continuous mode vs Flutter scrollable under cursor.
    final EpubAnalogSurfaceHost? epub = EpubAnalogSurfaceRegistry.current;
    if (_visible) {
      if (epub != null && epub.isContinuousMode) {
        final Rect? epubRect = epub.viewportRect();
        if (epubRect != null && epubRect.contains(_position)) {
          _activateEpubVelocity(epub, vx, vy);
          return false;
        }
        // Cursor parked outside epubRect (e.g. reader toolbar/chrome margin):
        // stay on the 120 Hz in-WebView rAF loop unless there is actually a
        // Flutter scrollable under the cursor on the locked axis.
        final Axis desiredAxis = lock == AnalogScrollAxisLock.horizontal
            ? Axis.horizontal
            : Axis.vertical;
        final double probeDelta = desiredAxis == Axis.horizontal ? vx : vy;
        if (_findFlutterScrollableAtPoint(_position, desiredAxis, probeDelta) !=
            null) {
          _stopActiveWebViewScroll();
          return true;
        }
        _activateEpubVelocity(epub, vx, vy);
        return false;
      }
      _stopActiveWebViewScroll();
      return true;
    }

    if (epub != null && epub.isContinuousMode) {
      _activateEpubVelocity(epub, vx, vy);
      return false;
    }

    // Priority 4c (clean video neutral) / 4d (normal Flutter pages).
    _stopActiveWebViewScroll();
    return true;
  }

  void _dispatchHoverLookupNow() {
    final EpubAnalogSurfaceHost? epub = EpubAnalogSurfaceRegistry.current;
    final Rect? epubRect = epub?.viewportRect();
    if (epub != null && epubRect != null && epubRect.contains(_position)) {
      epub.lookupAtViewportPoint(_position - epubRect.topLeft);
      return;
    }
    VideoAnalogSurfaceRegistry.current?.lookupAtViewportPoint(_position);
  }

  void _scheduleHoverLookup() {
    if (_hoverLookupTimer != null) return;
    _hoverLookupTimer = Timer(_hoverLookupThrottle, () {
      _hoverLookupTimer = null;
      if (!_visible || !_config.hoverLookup || _primaryPressed) return;
      _dispatchHoverLookupNow();
    });
  }

  // ---- 4-Tier Analog Scroll Priority ----

  void _dispatchAnalogScroll(double dx, double dy, AnalogScrollAxisLock lock) {
    final double verticalDelta = dy != 0 ? dy : 0;

    // Priority 1: Dictionary Popup open (even if cursor hidden) — never leaks behind.
    final DictionaryPopupGamepadHooks? popup =
        DictionaryPopupGamepadRegistry.current;
    if (popup != null && popup.hasVisiblePopup()) {
      if (verticalDelta != 0) {
        popup.scrollBy(verticalDelta);
      }
      return;
    }

    // Priority 2: Player Sidebar open (no popup/modal above, even if cursor hidden).
    if (!_isTopRoutePopupModal() &&
        ActiveVideoSidebarScrollRegistry.isAttached) {
      if (verticalDelta != 0) {
        ActiveVideoSidebarScrollRegistry.scrollBy(verticalDelta);
      }
      return;
    }

    // Priority 3: Top Flutter PopupRoute modal (never leak scroll to EPUB behind it).
    if (_isTopRoutePopupModal()) {
      final Axis desiredAxis = lock == AnalogScrollAxisLock.horizontal
          ? Axis.horizontal
          : Axis.vertical;
      final double amount = desiredAxis == Axis.horizontal ? dx : dy;
      if (_visible &&
          amount != 0 &&
          _scrollFlutterAtPoint(_position, desiredAxis, amount)) {
        return;
      }
      if (verticalDelta != 0) {
        _scrollActivePageVertical(verticalDelta);
      }
      return;
    }

    // Priority 4: Cursor visible over any scrollable surface (EPUB WebView or Flutter Scrollable).
    if (_visible) {
      final EpubAnalogSurfaceHost? epub = EpubAnalogSurfaceRegistry.current;
      final Rect? epubRect = epub?.viewportRect();
      if (epub != null &&
          epub.isContinuousMode &&
          epubRect != null &&
          epubRect.contains(_position)) {
        epub.scrollContinuousBy(dx, dy);
        return;
      }
      final Axis desiredAxis = lock == AnalogScrollAxisLock.horizontal
          ? Axis.horizontal
          : Axis.vertical;
      final double amount = desiredAxis == Axis.horizontal ? dx : dy;
      if (amount != 0 &&
          _scrollFlutterAtPoint(_position, desiredAxis, amount)) {
        return;
      }
    }

    // Priority 5: Cursor hidden / fallback.
    // 5a. EPUB continuous mode (stops immediately at 0 ms on release).
    final EpubAnalogSurfaceHost? epub = EpubAnalogSurfaceRegistry.current;
    if (epub != null && epub.isContinuousMode) {
      epub.scrollContinuousBy(dx, dy);
      return;
    }
    // 5b. Clean video player (no popup, no sidebar) -> STRICTLY NEUTRAL (no-op).
    final VideoAnalogSurfaceHost? video = VideoAnalogSurfaceRegistry.current;
    if (video != null && video.isCleanPlayback) {
      return;
    }
    // 5c. Normal screens (Stremio, Details, Books, Manga, Settings).
    if (verticalDelta != 0) {
      _scrollActivePageVertical(verticalDelta);
    }
  }

  bool _isTopRoutePopupModal() {
    final BuildContext? candidate =
        FocusManager.instance.primaryFocus?.context ??
        navigatorKey?.currentContext;
    if (candidate == null || !candidate.mounted) return false;
    return ModalRoute.of(candidate) is PopupRoute;
  }

  /// Release-safe scroll lookup under [pos] (ZERO `debugCreator` usage).
  ///
  /// Fast path walks `HitTestResult.path` for [RenderViewportBase] (covers
  /// `ListView`, `GridView`, `CustomScrollView`, `PageView`, Stremio shelves).
  /// Fallback matches hit `RenderObject`s against mounted `ScrollableState`
  /// elements in the active route (covers `SingleChildScrollView`, whose private
  /// viewport does not extend [RenderViewportBase]).
  @visibleForTesting
  bool scrollFlutterAtPointForTest(Offset pos, Axis axis, double delta) =>
      _scrollFlutterAtPoint(pos, axis, delta);

  bool _scrollFlutterAtPoint(Offset pos, Axis axis, double delta) {
    final ScrollPosition? target = _findFlutterScrollableAtPoint(
      pos,
      axis,
      delta,
    );
    if (target == null) return false;
    final double next = (target.pixels + delta).clamp(
      target.minScrollExtent,
      target.maxScrollExtent,
    );
    if (next == target.pixels) return false;
    target.jumpTo(next);
    return true;
  }

  ScrollPosition? _findFlutterScrollableAtPoint(
    Offset pos,
    Axis axis,
    double delta,
  ) {
    final int? viewId = _viewId;
    if (viewId == null || delta == 0.0) return null;
    final HitTestResult result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, pos, viewId);

    // 1. Fast path: RenderViewportBase (works directly in --profile/--release).
    for (final HitTestEntry entry in result.path) {
      final HitTestTarget target = entry.target;
      if (target is RenderViewportBase) {
        final ViewportOffset offset = target.offset;
        if (offset is ScrollPosition &&
            offset.hasContentDimensions &&
            axisDirectionToAxis(target.axisDirection) == axis) {
          final double next = (offset.pixels + delta).clamp(
            offset.minScrollExtent,
            offset.maxScrollExtent,
          );
          if (next != offset.pixels) {
            return offset;
          }
        }
      }
    }

    // 2. Fallback: SingleChildScrollView & custom Scrollables in the hit path.
    final Map<RenderObject, int> hitOrder = <RenderObject, int>{};
    int idx = 0;
    for (final HitTestEntry entry in result.path) {
      final HitTestTarget target = entry.target;
      if (target is RenderObject) {
        hitOrder.putIfAbsent(target, () => idx);
      }
      idx++;
    }
    if (hitOrder.isEmpty) return null;

    final Element? root =
        (navigatorKey?.currentContext as Element?) ??
        WidgetsBinding.instance.rootElement;
    if (root == null) return null;

    ScrollPosition? bestPos;
    int bestOrder = hitOrder.length + 1;

    void visit(Element element) {
      final Widget widget = element.widget;
      if (_elementHidesSubtree(widget)) return;
      if (widget is FocusScope) {
        final ModalRoute<dynamic>? route = ModalRoute.of(element);
        if (route != null && !route.isCurrent) return;
      }
      if (element is StatefulElement && element.state is ScrollableState) {
        final ScrollableState scrollable = element.state as ScrollableState;
        final ScrollPosition p = scrollable.position;
        if (p.axis == axis && p.hasContentDimensions) {
          final RenderObject? ro = scrollable.context.findRenderObject();
          final int? order = ro == null ? null : hitOrder[ro];
          if (order != null && order < bestOrder) {
            final double next = (p.pixels + delta).clamp(
              p.minScrollExtent,
              p.maxScrollExtent,
            );
            if (next != p.pixels) {
              bestOrder = order;
              bestPos = p;
            }
          }
        }
      }
      element.visitChildren(visit);
    }

    visit(root);
    return bestPos;
  }

  static bool _elementHidesSubtree(Widget widget) {
    if (widget is Offstage) return widget.offstage;
    if (widget is Visibility) return !widget.visible;
    if (widget is Opacity) return widget.opacity == 0.0;
    return false;
  }

  bool _scrollActivePageVertical(double delta) {
    final BuildContext? focusCtx = FocusManager.instance.primaryFocus?.context;
    final NavigatorState? nav = navigatorKey?.currentState;
    final ScrollPosition? p = FushiFocusScroll.resolveActivePageScrollable(
      towardEnd: delta >= 0,
      focusContext: focusCtx,
      navigator: nav,
    );
    if (p == null || !p.hasContentDimensions) {
      return false;
    }
    final double next = (p.pixels + delta).clamp(
      p.minScrollExtent,
      p.maxScrollExtent,
    );
    if (next == p.pixels) return false;
    p.jumpTo(next);
    return true;
  }

  /// Resets mutable runtime state cleanly in unit tests.
  @visibleForTesting
  void resetForTest() {
    _cancelAutoHideTimer();
    _hoverLookupTimer?.cancel();
    _hoverLookupTimer = null;
    _stopActiveWebViewScroll();
    _stopTicker();
    _config = const GamepadCursorConfig();
    _sample = GamepadAnalogSample.zero;
    _scrollAxisLock = AnalogScrollAxisLock.none;
    _cursorAccum.reset();
    _scrollAccum.reset();
    _visible = false;
    _visibleNotifier.value = false;
    _hasPosition = false;
    _position = Offset.zero;
    _lastHiddenByDpadPosition = null;
    _primaryPressed = false;
    _primaryPressedNotifier.value = false;
    _syntheticPointerDepth = 0;
    _syntheticPointerIds.clear();
    _rawInputClaimed = false;
    _suspendSelectForLookup = false;
    _shortcutCaptureActive = false;
    _viewportSize = Size.zero;
    _devicePixelRatio = 1.0;
    _viewId = null;
    navigatorKey = null;
  }
}

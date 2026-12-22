import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:fushi/src/shortcuts/gamepad_cursor_settings.dart';
import 'package:fushi/src/shortcuts/input_binding.dart';
import 'package:fushi/src/utils/misc/channel_constants.dart';

/// Sample emitted by the native dual-stick analog bridge (values in `-1..1`).
@immutable
class GamepadAnalogSample {
  const GamepadAnalogSample({
    required this.leftX,
    required this.leftY,
    required this.rightX,
    required this.rightY,
    this.cursorPosition,
  });

  static const GamepadAnalogSample zero = GamepadAnalogSample(
    leftX: 0,
    leftY: 0,
    rightX: 0,
    rightY: 0,
  );

  final double leftX;
  final double leftY;
  final double rightX;
  final double rightY;

  /// Exact logical cursor position piggybacked from native Android when the
  /// scroll stick is active (zero extra IPC messages).
  final Offset? cursorPosition;

  bool get isZero => leftX == 0 && leftY == 0 && rightX == 0 && rightY == 0;
}

/// Callback listener receiving native analog & cursor-lifecycle events.
abstract interface class GamepadAnalogBridgeListener {
  void onAnalogState(GamepadAnalogSample sample);
  void onToggleCursorShortcut();
  void onCursorStateChanged({required bool visible, Offset? position});
  void onCursorHoverMove(Offset position);
  void onCursorPrimaryButton(bool down, {Offset? position});
  void onRealTouchDetected({Offset? position});
  void onPhysicalDpadUsed({Offset? position});
  void onAnalogReset();
}

/// Action kind for native synthetic touch events matching `GamepadAnalogBridge.java`.
enum GamepadSyntheticTouchAction { down, move, up, cancel }

/// Platform abstraction for the native 120 Hz dual-stick & synthetic-touch bridge.
/// Uses a no-op implementation on Desktop/iOS (never importing `dart:io`
/// `Platform.isIOS` so `ios_store_compliance_guard_test` stays clean).
abstract class GamepadAnalogBridge {
  bool get supportsNativeSyntheticTouch;

  /// Whether this platform renders and drives the virtual cursor inside an
  /// isolated native sub-window (Android `TYPE_APPLICATION_PANEL`).
  bool get supportsNativeCursorOverlay => false;

  void attach(GamepadAnalogBridgeListener listener);
  void detach(GamepadAnalogBridgeListener listener);

  void syncConfig({
    required bool enabled,
    required List<int> toggleKeyCodes,
    List<int> clickKeyCodes = const <int>[96],
    required bool shortcutCaptureActive,
    required bool rawInputClaimed,
    required bool suspendSelectForLookup,
    required bool cursorVisible,
    GamepadCursorActivationMode activationMode =
        GamepadCursorDefaults.activationMode,
    bool shortcutAutoHide = GamepadCursorDefaults.shortcutAutoHide,
    GamepadCursorStick cursorStick = GamepadCursorDefaults.cursorStick,
    double cursorSpeed = GamepadCursorDefaults.cursorSpeed,
    double deadzone = GamepadCursorDefaults.deadzone,
    int autoHideSeconds = 3,
    bool hoverLookup = GamepadCursorDefaults.hoverLookup,
  });

  void syncCursorStyle(ResolvedGamepadCursorVisuals visuals) {}

  void toggleCursor() {}
  void setCursorVisible(bool visible);
  Future<void> dispatchSyntheticTouch({
    required GamepadSyntheticTouchAction action,
    required double logicalX,
    required double logicalY,
    required double dpr,
  });
  void cancelSyntheticTouch();
  void setShortcutCaptureActive(bool active);
  void setSuspendToggle({
    required bool rawInputClaimed,
    required bool suspendSelectForLookup,
  });

  /// Creates the platform-appropriate bridge instance.
  static GamepadAnalogBridge createDefault() {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return MethodChannelGamepadAnalogBridge();
    }
    return NoopGamepadAnalogBridge();
  }
}

/// Safe no-op bridge used on Desktop, iOS, web, and headless widget tests.
class NoopGamepadAnalogBridge extends GamepadAnalogBridge {
  @override
  bool get supportsNativeSyntheticTouch => false;

  @override
  bool get supportsNativeCursorOverlay => false;

  @override
  void attach(GamepadAnalogBridgeListener listener) {}

  @override
  void detach(GamepadAnalogBridgeListener listener) {}

  @override
  void syncConfig({
    required bool enabled,
    required List<int> toggleKeyCodes,
    List<int> clickKeyCodes = const <int>[96],
    required bool shortcutCaptureActive,
    required bool rawInputClaimed,
    required bool suspendSelectForLookup,
    required bool cursorVisible,
    GamepadCursorActivationMode activationMode =
        GamepadCursorDefaults.activationMode,
    bool shortcutAutoHide = GamepadCursorDefaults.shortcutAutoHide,
    GamepadCursorStick cursorStick = GamepadCursorDefaults.cursorStick,
    double cursorSpeed = GamepadCursorDefaults.cursorSpeed,
    double deadzone = GamepadCursorDefaults.deadzone,
    int autoHideSeconds = 3,
    bool hoverLookup = GamepadCursorDefaults.hoverLookup,
  }) {}

  @override
  void syncCursorStyle(ResolvedGamepadCursorVisuals visuals) {}

  @override
  void setCursorVisible(bool visible) {}

  @override
  Future<void> dispatchSyntheticTouch({
    required GamepadSyntheticTouchAction action,
    required double logicalX,
    required double logicalY,
    required double dpr,
  }) => Future<void>.value();

  @override
  void cancelSyntheticTouch() {}

  @override
  void setShortcutCaptureActive(bool active) {}

  @override
  void setSuspendToggle({
    required bool rawInputClaimed,
    required bool suspendSelectForLookup,
  }) {}
}

/// Android implementation backed by `MainActivity` + `GamepadAnalogBridge.java`.
class MethodChannelGamepadAnalogBridge extends GamepadAnalogBridge {
  MethodChannelGamepadAnalogBridge({MethodChannel? channel})
    : _channel = channel ?? FushiChannels.gamepadAnalog;

  final MethodChannel _channel;
  GamepadAnalogBridgeListener? _listener;
  bool _handlerInstalled = false;

  @override
  bool get supportsNativeSyntheticTouch => true;

  @override
  bool get supportsNativeCursorOverlay => true;

  @override
  void attach(GamepadAnalogBridgeListener listener) {
    _listener = listener;
    if (!_handlerInstalled) {
      _channel.setMethodCallHandler(_handleCall);
      _handlerInstalled = true;
    }
  }

  @override
  void detach(GamepadAnalogBridgeListener listener) {
    if (identical(_listener, listener)) {
      _listener = null;
      _channel.setMethodCallHandler(null);
      _handlerInstalled = false;
    }
  }

  static Offset? _parseOffset(Object? args, [int offset = 0]) {
    if (args is List && args.length >= offset + 2) {
      final Object? x = args[offset];
      final Object? y = args[offset + 1];
      if (x is num && y is num) {
        return Offset(x.toDouble(), y.toDouble());
      }
    }
    return null;
  }

  Future<dynamic> _handleCall(MethodCall call) async {
    final GamepadAnalogBridgeListener? l = _listener;
    if (l == null) return null;
    switch (call.method) {
      case 'onAnalogState':
        final Object? args = call.arguments;
        if (args is List && args.length >= 4) {
          l.onAnalogState(
            GamepadAnalogSample(
              leftX: (args[0] as num).toDouble(),
              leftY: (args[1] as num).toDouble(),
              rightX: (args[2] as num).toDouble(),
              rightY: (args[3] as num).toDouble(),
              cursorPosition: _parseOffset(args, 4),
            ),
          );
        }
        break;
      case 'onToggleCursorShortcut':
        l.onToggleCursorShortcut();
        break;
      case 'onCursorStateChanged':
        final Object? args = call.arguments;
        if (args is List && args.isNotEmpty) {
          l.onCursorStateChanged(
            visible: args[0] == true,
            position: _parseOffset(args, 1),
          );
        } else if (args is Map) {
          final Object? x = args['x'];
          final Object? y = args['y'];
          l.onCursorStateChanged(
            visible: args['visible'] == true,
            position: (x is num && y is num)
                ? Offset(x.toDouble(), y.toDouble())
                : null,
          );
        }
        break;
      case 'onCursorHoverMove':
        final Offset? pos = _parseOffset(call.arguments);
        if (pos != null) {
          l.onCursorHoverMove(pos);
        }
        break;
      case 'onCursorPrimaryButton':
        final Object? args = call.arguments;
        if (args is List && args.isNotEmpty) {
          l.onCursorPrimaryButton(
            args[0] == true,
            position: _parseOffset(args, 1),
          );
        } else {
          l.onCursorPrimaryButton(args == true);
        }
        break;
      case 'onRealTouchDetected':
        l.onRealTouchDetected(position: _parseOffset(call.arguments));
        break;
      case 'onPhysicalDpadUsed':
        l.onPhysicalDpadUsed(position: _parseOffset(call.arguments));
        break;
      case 'onAnalogReset':
        l.onAnalogReset();
        break;
    }
    return null;
  }

  void _invoke(String method, [Object? arguments]) {
    unawaited(
      _channel.invokeMethod<void>(method, arguments).catchError((Object _) {
        // Channel unavailable in background/tests — safely ignore.
      }),
    );
  }

  @override
  void syncConfig({
    required bool enabled,
    required List<int> toggleKeyCodes,
    List<int> clickKeyCodes = const <int>[96],
    required bool shortcutCaptureActive,
    required bool rawInputClaimed,
    required bool suspendSelectForLookup,
    required bool cursorVisible,
    GamepadCursorActivationMode activationMode =
        GamepadCursorDefaults.activationMode,
    bool shortcutAutoHide = GamepadCursorDefaults.shortcutAutoHide,
    GamepadCursorStick cursorStick = GamepadCursorDefaults.cursorStick,
    double cursorSpeed = GamepadCursorDefaults.cursorSpeed,
    double deadzone = GamepadCursorDefaults.deadzone,
    int autoHideSeconds = 3,
    bool hoverLookup = GamepadCursorDefaults.hoverLookup,
  }) {
    _invoke('syncConfig', <String, Object>{
      'enabled': enabled,
      'toggleKeyCodes': toggleKeyCodes,
      'clickKeyCodes': clickKeyCodes,
      'shortcutCaptureActive': shortcutCaptureActive,
      'rawInputClaimed': rawInputClaimed,
      'suspendSelectForLookup': suspendSelectForLookup,
      'cursorVisible': cursorVisible,
      'activationMode': activationMode.wireValue,
      'shortcutAutoHide': shortcutAutoHide,
      'cursorStick': cursorStick.wireValue,
      'cursorSpeed': cursorSpeed,
      'deadzone': deadzone,
      'autoHideSeconds': autoHideSeconds,
      'hoverLookup': hoverLookup,
    });
  }

  @override
  void syncCursorStyle(ResolvedGamepadCursorVisuals visuals) {
    _invoke('syncCursorStyle', <String, Object>{
      'style': visuals.style.wireValue,
      'sizeDp': visuals.boxSizeDp,
      'sizeScale': visuals.sizeScale,
      'colorArgb': visuals.color.toARGB32(),
      'pressedColorArgb': visuals.pressedColor.toARGB32(),
      'pressedFillArgb': visuals.pressedFill.toARGB32(),
      'outlineColorArgb': visuals.outlineColor.toARGB32(),
      'centerHaloColorArgb': visuals.centerHaloColor.toARGB32(),
      'centerDotColorArgb': visuals.centerDotColor.toARGB32(),
      'opacity': visuals.opacity,
      'outlineScale': visuals.outlineScale,
      'clickFeedback': visuals.clickFeedback,
    });
  }

  @override
  void toggleCursor() => _invoke('toggleCursor');

  @override
  void setCursorVisible(bool visible) => _invoke('setCursorVisible', visible);

  @override
  Future<void> dispatchSyntheticTouch({
    required GamepadSyntheticTouchAction action,
    required double logicalX,
    required double logicalY,
    required double dpr,
  }) => _channel
      .invokeMethod<void>('dispatchSyntheticTouch', <String, Object>{
        'action': action.index,
        'x': logicalX,
        'y': logicalY,
        'dpr': dpr,
      })
      .catchError((Object _) {
        // Channel unavailable in background/tests — safely ignore.
      });

  @override
  void cancelSyntheticTouch() => _invoke('cancelSyntheticTouch');

  @override
  void setShortcutCaptureActive(bool active) =>
      _invoke('setShortcutCaptureActive', active);

  @override
  void setSuspendToggle({
    required bool rawInputClaimed,
    required bool suspendSelectForLookup,
  }) {
    _invoke('setSuspendToggle', <String, bool>{
      'rawInputClaimed': rawInputClaimed,
      'suspendSelectForLookup': suspendSelectForLookup,
    });
  }
}

/// Maps [GamepadButton] values to Android `KeyEvent.KEYCODE_*` constants so
/// `GamepadAnalogBridge.java` intercepts the user's exact remapped binding.
int? androidKeyCodeForGamepadButton(GamepadButton button) => switch (button) {
  GamepadButton.a => 96, // KEYCODE_BUTTON_A
  GamepadButton.b => 97, // KEYCODE_BUTTON_B
  GamepadButton.x => 99, // KEYCODE_BUTTON_X
  GamepadButton.y => 100, // KEYCODE_BUTTON_Y
  GamepadButton.lb => 102, // KEYCODE_BUTTON_L1
  GamepadButton.rb => 103, // KEYCODE_BUTTON_R1
  GamepadButton.lt => 104, // KEYCODE_BUTTON_L2
  GamepadButton.rt => 105, // KEYCODE_BUTTON_R2
  GamepadButton.thumbLeft => 106, // KEYCODE_BUTTON_THUMBL
  GamepadButton.thumbRight => 107, // KEYCODE_BUTTON_THUMBR
  GamepadButton.start => 108, // KEYCODE_BUTTON_START
  GamepadButton.select => 109, // KEYCODE_BUTTON_SELECT
  GamepadButton.mode => 110, // KEYCODE_BUTTON_MODE
  GamepadButton.dpadUp => 19, // KEYCODE_DPAD_UP
  GamepadButton.dpadDown => 20, // KEYCODE_DPAD_DOWN
  GamepadButton.dpadLeft => 21, // KEYCODE_DPAD_LEFT
  GamepadButton.dpadRight => 22, // KEYCODE_DPAD_RIGHT
  GamepadButton.rightStickLeft => 202, // KEYCODE_BUTTON_15
  GamepadButton.rightStickRight => 203, // KEYCODE_BUTTON_16
};

/// Reference-counted guard signaling that a shortcut recorder is currently
/// active so native interception lets the user record `R3` / `Select` / etc.
class GamepadShortcutCaptureGuard {
  GamepadShortcutCaptureGuard._();

  static int _depth = 0;
  static void Function(bool active)? onChanged;

  static bool get isActive => _depth > 0;

  static void enter() {
    _depth += 1;
    if (_depth == 1) onChanged?.call(true);
  }

  static void exit() {
    if (_depth == 0) return;
    _depth -= 1;
    if (_depth == 0) onChanged?.call(false);
  }

  @visibleForTesting
  static void resetForTest() {
    _depth = 0;
    onChanged = null;
  }
}

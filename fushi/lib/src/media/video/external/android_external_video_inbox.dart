import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:fushi/src/utils/misc/channel_constants.dart';

/// Prevents `ReceiveIntent` / `handleIntent` from double-processing Android
/// intents that belong to `ExternalVideoChannel` (`.WatchInFushiShareAlias` or
/// `.ExternalVideoViewAlias`).
///
/// Deep links using `fushi://` or `fushi-bench://` continue flowing untouched.
bool shouldIgnoreReceiveIntentForExternalVideo({
  required String? action,
  required String? data,
}) {
  if (action == null) return false;
  if (action == 'android.intent.action.SEND') return true;
  if (action == 'android.intent.action.VIEW') {
    if (data == null || data.isEmpty) return false;
    final Uri? uri = Uri.tryParse(data);
    final String scheme = uri?.scheme.toLowerCase() ?? '';
    if (scheme == 'fushi' || scheme == 'fushi-bench') return false;
    return scheme == 'content' ||
        scheme == 'http' ||
        scheme == 'https' ||
        scheme == 'file';
  }
  return false;
}

/// Dart inbox for Android `ExternalVideoChannel` (`app.fushi.reader/external_video`).
class AndroidExternalVideoInbox {
  AndroidExternalVideoInbox({MethodChannel? channel})
    : _channel = channel ?? FushiChannels.externalVideo;

  static const String _methodTake = 'takeIncomingExternalVideos';
  static const String _methodAvailable = 'incomingExternalVideoAvailable';

  final MethodChannel _channel;
  Future<void> Function(Map<Object?, Object?> payload)? _onPayload;
  Future<void>? _draining;
  bool _drainAgain = false;

  /// Drains any pending payloads immediately (used during cold start before
  /// the first frame of `HomePage` renders).
  Future<List<Map<Object?, Object?>>> takeInitial() async {
    final List<Object?> raw;
    try {
      raw =
          await _channel.invokeListMethod<Object?>(_methodTake) ??
          const <Object?>[];
    } on MissingPluginException {
      return const <Map<Object?, Object?>>[];
    } on PlatformException catch (e) {
      debugPrint('[Fushi] external video takeInitial failed: $e');
      return const <Map<Object?, Object?>>[];
    }
    return <Map<Object?, Object?>>[
      for (final Object? entry in raw)
        if (entry is Map) entry,
    ];
  }

  /// Registers the warm-start push handler and drains any queued payloads.
  Future<void> start({
    required Future<void> Function(Map<Object?, Object?> payload) onPayload,
  }) {
    _onPayload = onPayload;
    _channel.setMethodCallHandler((MethodCall call) async {
      if (call.method == _methodAvailable) await drain();
      return null;
    });
    return drain();
  }

  void stop() {
    _channel.setMethodCallHandler(null);
    _onPayload = null;
  }

  Future<void> drain() {
    final Future<void>? running = _draining;
    if (running != null) {
      _drainAgain = true;
      return running;
    }
    final Future<void> run = _drainLoop().whenComplete(() => _draining = null);
    _draining = run;
    return run;
  }

  Future<void> _drainLoop() async {
    do {
      _drainAgain = false;
      final List<Map<Object?, Object?>> items = await takeInitial();
      final Future<void> Function(Map<Object?, Object?> payload)? handler =
          _onPayload;
      if (handler == null) continue;
      for (final Map<Object?, Object?> payload in items) {
        try {
          await handler(payload);
        } catch (e, st) {
          debugPrint('[Fushi] external video deliver failed: $e\n$st');
        }
      }
    } while (_drainAgain);
  }
}

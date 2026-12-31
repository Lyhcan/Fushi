/// Flutter ↔ Android bridge for `AiSubtitleKeepAliveService` (`dataSync`
/// foreground service).
///
/// Safe no-op on Desktop, iOS, and Web. Uses `defaultTargetPlatform` (never
/// `Platform.isIOS`) to comply with `ios_store_compliance_guard_test`.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:fushi/src/utils/misc/channel_constants.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_rate_limit.dart';

/// Indeterminate progress value matching the Android service contract.
const int kAiSubtitleKeepAliveIndeterminate = -1;

/// Minimum interval between consecutive non-terminal progress updates.
const Duration kAiSubtitleKeepAliveMinInterval = Duration(milliseconds: 500);

/// Cross-platform contract for keeping AI subtitle generation alive.
abstract interface class AiSubtitleKeepAliveBridge {
  /// Starts the foreground service (if idle) or updates its notification.
  ///
  /// [percent] outside `0..100` (or `null`) renders an indeterminate bar.
  Future<void> startOrUpdate({
    required String title,
    required String text,
    int? percent,
    String cancelLabel = 'Cancel',
  });

  /// Stops the foreground service and removes its notification.
  Future<void> stop();

  /// Registers callbacks for the notification Cancel button and Android 15+
  /// `dataSync` timeout.
  void bindCallbacks({
    VoidCallback? onCancelRequested,
    VoidCallback? onTimeout,
  });

  /// Convenience helper that cancels [token] on notification cancel or timeout.
  void attachCancellationToken(
    AiCancellationToken token, {
    VoidCallback? onTimeout,
  });

  /// Detaches method-call handlers and clears callbacks.
  void dispose();
}

/// Returns the Android channel bridge on Android, or a safe no-op everywhere else.
AiSubtitleKeepAliveBridge createAiSubtitleKeepAliveBridge({
  bool? isAndroidOverride,
  MethodChannel? channel,
  DateTime Function()? clock,
  Duration minInterval = kAiSubtitleKeepAliveMinInterval,
}) {
  final bool isAndroid =
      isAndroidOverride ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);
  if (isAndroid) {
    return ChannelAiSubtitleKeepAliveBridge(
      channel: channel,
      clock: clock,
      minInterval: minInterval,
    );
  }
  return const NoopAiSubtitleKeepAliveBridge();
}

/// No-op implementation for Desktop, iOS, and Web.
final class NoopAiSubtitleKeepAliveBridge implements AiSubtitleKeepAliveBridge {
  const NoopAiSubtitleKeepAliveBridge();

  @override
  Future<void> startOrUpdate({
    required String title,
    required String text,
    int? percent,
    String cancelLabel = 'Cancel',
  }) async {}

  @override
  Future<void> stop() async {}

  @override
  void bindCallbacks({
    VoidCallback? onCancelRequested,
    VoidCallback? onTimeout,
  }) {}

  @override
  void attachCancellationToken(
    AiCancellationToken token, {
    VoidCallback? onTimeout,
  }) {}

  @override
  void dispose() {}
}

/// Android implementation backed by [FushiChannels.aiSubtitlesKeepAlive].
final class ChannelAiSubtitleKeepAliveBridge
    implements AiSubtitleKeepAliveBridge {
  ChannelAiSubtitleKeepAliveBridge({
    MethodChannel? channel,
    DateTime Function()? clock,
    this.minInterval = kAiSubtitleKeepAliveMinInterval,
  }) : _channel = channel ?? FushiChannels.aiSubtitlesKeepAlive,
       _clock = clock ?? DateTime.now {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  final MethodChannel _channel;
  final DateTime Function() _clock;
  final Duration minInterval;

  VoidCallback? _onCancelRequested;
  VoidCallback? _onTimeout;

  bool _active = false;
  DateTime? _lastSentAt;
  String? _lastKey;
  bool _disposed = false;

  Future<Object?> _handleNativeCall(MethodCall call) async {
    if (_disposed) return null;
    switch (call.method) {
      case 'onCancelRequested':
        _onCancelRequested?.call();
        return null;
      case 'onTimeout':
        _onTimeout?.call();
        return null;
      default:
        return null;
    }
  }

  @override
  void bindCallbacks({
    VoidCallback? onCancelRequested,
    VoidCallback? onTimeout,
  }) {
    _onCancelRequested = onCancelRequested;
    _onTimeout = onTimeout;
  }

  @override
  void attachCancellationToken(
    AiCancellationToken token, {
    VoidCallback? onTimeout,
  }) {
    bindCallbacks(
      onCancelRequested: token.cancel,
      onTimeout: () {
        token.cancel();
        onTimeout?.call();
      },
    );
  }

  @override
  Future<void> startOrUpdate({
    required String title,
    required String text,
    int? percent,
    String cancelLabel = 'Cancel',
  }) async {
    if (_disposed) return;
    final int normalized = (percent == null || percent < 0 || percent > 100)
        ? kAiSubtitleKeepAliveIndeterminate
        : percent;
    final String safeCancelLabel = cancelLabel.trim().isEmpty
        ? 'Cancel'
        : cancelLabel.trim();
    final String key =
        '$title\u0000$text\u0000$normalized\u0000$safeCancelLabel';

    if (_active && key == _lastKey) return;

    final DateTime now = _clock();
    final bool isTerminal = normalized == 100;
    final DateTime? lastAt = _lastSentAt;
    if (_active &&
        !isTerminal &&
        lastAt != null &&
        now.difference(lastAt) < minInterval) {
      return;
    }

    try {
      await _channel.invokeMethod<void>('update', <String, Object?>{
        'title': title,
        'text': text,
        'progress': normalized,
        'cancelLabel': safeCancelLabel,
      });
      _active = true;
      _lastKey = key;
      _lastSentAt = now;
    } on MissingPluginException {
      // Non-main engines or tests without native registration.
    } on PlatformException catch (e) {
      debugPrint('[Fushi] AiSubtitleKeepAlive update failed: $e');
    }
  }

  @override
  Future<void> stop() async {
    final bool wasActive = _active;
    _active = false;
    _lastKey = null;
    _lastSentAt = null;
    if (_disposed || !wasActive) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException {
      // Safe no-op when native channel is absent.
    } on PlatformException catch (e) {
      debugPrint('[Fushi] AiSubtitleKeepAlive stop failed: $e');
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _onCancelRequested = null;
    _onTimeout = null;
    _channel.setMethodCallHandler(null);
  }
}

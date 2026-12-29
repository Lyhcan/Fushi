import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Route;

final class _ExternalMediaRegistration {
  const _ExternalMediaRegistration({
    required this.owner,
    required this.close,
    this.videoUid,
    this.remoteVideoId,
    this.returnToReading,
    this.isSourceReview,
    this.ownsRoute,
    this.isVideoPlayer = false,
  });

  final Object owner;
  final Future<bool> Function() close;
  final String? Function()? videoUid;
  final String? Function()? remoteVideoId;
  final Future<void> Function()? returnToReading;
  final bool Function()? isSourceReview;
  final bool Function(Route<dynamic> route)? ownsRoute;
  final bool isVideoPlayer;
}

/// The current media page owns its shutdown. External navigation must await
/// that shutdown instead of removing a route before its final writes finish.
///
/// Tracks registrations as a stack so pushing an external video player over an
/// open EPUB/manga preserves the underlying reader and automatically restores
/// it as the active owner when the video page unregisters.
class ExternalMediaNavigation {
  ExternalMediaNavigation._();
  static final ExternalMediaNavigation instance = ExternalMediaNavigation._();

  /// 测试专用的独立实例：[navigate] 的队列尾是跨调用存活的 future，单例在
  /// testWidgets 之间复用时它属于上一个用例的 FakeAsync zone，后续用例 await 它
  /// 永远等不到微任务。
  @visibleForTesting
  ExternalMediaNavigation.forTesting();

  final List<_ExternalMediaRegistration> _stack =
      <_ExternalMediaRegistration>[];
  Future<void> _navigation = Future<void>.value();
  Future<bool>? _closing;

  _ExternalMediaRegistration? get _top => _stack.isEmpty ? null : _stack.last;

  Future<void> Function()? get returnToReading {
    final _ExternalMediaRegistration? top = _top;
    if (top == null) return null;
    return (top.isSourceReview?.call() ?? true) ? top.returnToReading : null;
  }

  String? get activeVideoUid => _top?.videoUid?.call();
  String? get activeRemoteVideoId => _top?.remoteVideoId?.call();
  bool get isActiveVideoPlayer => _top?.isVideoPlayer ?? false;
  bool get hasActive => _stack.isNotEmpty;

  @visibleForTesting
  int get stackDepth => _stack.length;

  /// [route] 是不是当前登记的媒体页自己的路由。外部导航据此决定「这层交给
  /// [closeActive]」，而不是先按返回键（媒体页的返回回调是 async 的，`maybePop`
  /// 不等它；先按返回再 closeActive 会让同一页的退出流程跑两遍）。
  bool ownsRoute(Route<dynamic> route) => _top?.ownsRoute?.call(route) ?? false;

  /// [owner] 是不是当前登记的媒体页。[closeActive] 收的是「当前登记的那页」；
  /// 只想关某一页（如手机遥控「关闭视频」只关被遥控的视频页）的调用方先问这里，
  /// 别把压在它上面的另一个媒体页关掉。
  bool isActive(Object owner) {
    final _ExternalMediaRegistration? top = _top;
    return top != null && identical(top.owner, owner);
  }

  void register(
    Object owner,
    Future<bool> Function() close, {
    String? Function()? videoUid,
    String? Function()? remoteVideoId,
    Future<void> Function()? returnToReading,
    bool Function()? isSourceReview,
    bool Function(Route<dynamic> route)? ownsRoute,
    bool isVideoPlayer = false,
  }) {
    _stack.removeWhere(
      (_ExternalMediaRegistration entry) => identical(entry.owner, owner),
    );
    _stack.add(
      _ExternalMediaRegistration(
        owner: owner,
        close: close,
        videoUid: videoUid,
        remoteVideoId: remoteVideoId,
        returnToReading: returnToReading,
        isSourceReview: isSourceReview,
        ownsRoute: ownsRoute,
        isVideoPlayer: isVideoPlayer,
      ),
    );
  }

  void unregister(Object owner) {
    _stack.removeWhere(
      (_ExternalMediaRegistration entry) => identical(entry.owner, owner),
    );
  }

  Future<bool> closeActive() async {
    final Future<bool>? pending = _closing;
    if (pending != null) return pending;
    final _ExternalMediaRegistration? top = _top;
    final Future<bool> closing = top?.close.call() ?? Future<bool>.value(true);
    _closing = closing;
    try {
      return await closing;
    } finally {
      if (identical(_closing, closing)) _closing = null;
    }
  }

  /// URL opens and the return button share one queue, so two route transitions
  /// cannot both restore media after awaiting the same outgoing page.
  Future<void> navigate(Future<void> Function() action) async {
    final Future<void> previous = _navigation;
    final Completer<void> finished = Completer<void>();
    _navigation = finished.future;
    await previous;
    try {
      await action();
    } finally {
      finished.complete();
    }
  }
}

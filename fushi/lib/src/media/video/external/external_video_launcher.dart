import 'dart:async';
import 'dart:io' show HandshakeException, HttpException, SocketException;

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/anki/source_review_navigation.dart';
import 'package:fushi/src/media/video/external/external_playback_progress_reporter.dart'
    show disposeExternalPlaybackSyncSession;
import 'package:fushi/src/media/video/external/external_video_client.dart';
import 'package:fushi/src/media/video/external/external_video_history_store.dart';
import 'package:fushi/src/media/video/external/external_video_request.dart';
import 'package:fushi/src/media/video/video_exit_flush.dart'
    show exitExternalVideoToCaller;
import 'package:fushi/src/models/app_model.dart';
import 'package:fushi/src/models/module_id.dart';
import 'package:fushi/src/pages/implementations/video_fushi_page.dart';
import 'package:fushi/src/platform/mobile/android_picture_in_picture.dart';
import 'package:fushi/src/utils/components/fushi_icon_button.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_controls.dart';
import 'package:fushi/src/utils/components/glass/fushi_icon.dart';
import 'package:fushi/src/utils/fushi_icons.dart';
import 'package:fushi/src/utils/misc/error_log_service.dart';
import 'package:fushi/src/utils/misc/fushi_toast.dart';
import 'package:fushi_engine/media/video/video_book_repository.dart';
import 'package:fushi_engine/media/video/youtube_source_resolver.dart'
    show YoutubeManifestException;
import 'package:fushi_engine/sync/fushi_library_host_service.dart'
    show
        RemoteVideoInfo,
        videoRemotePositionEpisodeAtPrefKey,
        videoRemotePositionEpisodePrefKey;
import 'package:http/http.dart' as http show ClientException;
import 'package:material_ui/material_ui.dart';

/// Maps an [ExternalVideoLaunchPage] resolution failure to an existing
/// localized user-facing message (no new i18n keys).
String describeExternalVideoLaunchError(Object? error) {
  if (error is ExternalVideoExpiredException) {
    return t.external_video_expired_message;
  }
  if (error is TimeoutException) {
    return t.video_load_failed_timeout;
  }
  if (error is YoutubeManifestException) {
    if (error.isTransportFailure) return t.video_load_failed_network;
    if (error.isPermanentlyUnavailable) return t.video_load_failed_unavailable;
  }
  if (error is SocketException ||
      error is HandshakeException ||
      error is HttpException ||
      error is http.ClientException) {
    return t.video_load_failed_network;
  }
  return t.video_load_failed_generic;
}

/// Sanitizes an error before logging so signed stream URLs, query parameters,
/// cookies, or tokens are never written to `logcat` or `ErrorLogService`.
Object _sanitizeExternalVideoError(Object error) {
  if (error is ExternalVideoExpiredException) {
    final Uri? uri = Uri.tryParse(error.url);
    final String safeUrl = uri != null && uri.host.isNotEmpty
        ? '${uri.scheme}://${uri.host}${uri.path}'
        : '<redacted-url>';
    return ExternalVideoExpiredException(
      url: safeUrl,
      statusCode: error.statusCode,
      message: error.message,
    );
  }
  return error;
}

String _sanitizeExternalVideoErrorMessage(Object error) {
  final Object sanitized = _sanitizeExternalVideoError(error);
  return sanitized.toString().split('\n').first;
}

/// Builds the default [ExternalVideoHistoryStore] wired to clear mirrored
/// `video_remote_position_*` preference keys on remove/clear.
Future<ExternalVideoHistoryStore> openExternalVideoHistoryStore(
  AppModel appModel,
) {
  return ExternalVideoHistoryStore.instance(
    maxEntries: appModel.prefsRepo.externalVideoHistoryLimit,
    onClearRemotePositionPrefs: (String id) async {
      await appModel.prefsRepo.removePref(
        videoRemotePositionEpisodePrefKey(id, 0),
      );
      await appModel.prefsRepo.removePref(
        videoRemotePositionEpisodeAtPrefKey(id, 0),
      );
    },
  );
}

/// Zero-duration route wrapper so external video launches appear immediately
/// without flashing the underlying Home or reader surface.
Route<void> buildExternalVideoPageRoute({
  required ExternalVideoRequest request,
  required AppModel appModel,
  ExternalVideoHistoryStore? historyStore,
  TemporaryStreamProbe? temporaryStreamProbe,
  ExternalMediaNavigation? navigation,
}) {
  return PageRouteBuilder<void>(
    settings: RouteSettings(name: '/external-video/${request.id}'),
    transitionDuration: Duration.zero,
    reverseTransitionDuration: Duration.zero,
    pageBuilder:
        (
          BuildContext context,
          Animation<double> animation,
          Animation<double> secondaryAnimation,
        ) => ExternalVideoLaunchPage(
          request: request,
          appModel: appModel,
          historyStore: historyStore,
          temporaryStreamProbe: temporaryStreamProbe,
          navigation: navigation,
        ),
  );
}

/// Launches [request] according to the active media stack:
/// - If a video player is currently on top and shows the same video, no-op.
/// - If a different video player is on top, closes it cleanly (`closeActive`) first.
/// - If an EPUB/manga reader is on top (or stack is empty), pushes directly on top
///   so the reader stays alive underneath and is restored when the user presses Back.
Future<void> launchExternalVideoRequest({
  required ExternalVideoRequest request,
  required AppModel appModel,
  ExternalVideoHistoryStore? historyStore,
  ExternalMediaNavigation? navigation,
  TemporaryStreamProbe? temporaryStreamProbe,
}) async {
  if (!appModel.moduleVisibility.isEnabled(ModuleId.video)) {
    FushiToast.show(msg: t.module_disabled_hint, severity: ToastSeverity.info);
    if (request.returnToCallerOnExit) {
      await appModel.moveToBack();
    }
    return;
  }

  final ExternalMediaNavigation media =
      navigation ?? ExternalMediaNavigation.instance;
  await media.navigate(() async {
    if (media.isActiveVideoPlayer) {
      if (media.activeRemoteVideoId == request.id ||
          media.activeVideoUid == request.id) {
        if (request.hasProgressSync) {
          disposeExternalPlaybackSyncSession(request.syncSessionId);
        }
        return;
      }
      final bool closed = await media.closeActive();
      if (!closed) return;
    }
    final NavigatorState? navigator = appModel.navigatorKey.currentState;
    if (navigator == null) return;
    unawaited(
      navigator.push<void>(
        buildExternalVideoPageRoute(
          request: request,
          appModel: appModel,
          historyStore: historyStore,
          temporaryStreamProbe: temporaryStreamProbe,
          navigation: media,
        ),
      ),
    );
  });
}

/// Hosts stream resolution and swaps in-place into [VideoFushiPage.neutralizedRemote]
/// on the same route (zero double push, zero Home flash).
class ExternalVideoLaunchPage extends StatefulWidget {
  const ExternalVideoLaunchPage({
    required this.request,
    required this.appModel,
    this.historyStore,
    this.temporaryStreamProbe,
    this.navigation,
    super.key,
  });

  final ExternalVideoRequest request;
  final AppModel appModel;
  final ExternalVideoHistoryStore? historyStore;
  final TemporaryStreamProbe? temporaryStreamProbe;
  final ExternalMediaNavigation? navigation;

  @override
  State<ExternalVideoLaunchPage> createState() =>
      _ExternalVideoLaunchPageState();
}

class _ExternalVideoLaunchPageState extends State<ExternalVideoLaunchPage> {
  ({ExternalVideoClient client, RemoteVideoInfo info})? _launch;
  ExternalVideoHistoryStore? _store;
  Object? _error;
  bool _existsInHistory = false;
  bool _loading = true;
  bool _removing = false;
  bool _leaving = false;
  bool _syncSessionDisposed = false;
  int _resolveGeneration = 0;

  ExternalMediaNavigation get _mediaNavigation =>
      widget.navigation ?? ExternalMediaNavigation.instance;

  @override
  void initState() {
    super.initState();
    unawaited(AndroidPictureInPicture.disarmAutoEnter());
    _mediaNavigation.register(
      this,
      _closeForExternalNavigation,
      remoteVideoId: () => widget.request.id,
      ownsRoute: _ownsRouteForExternalNavigation,
      isVideoPlayer: true,
    );
    unawaited(_resolve());
  }

  void _disposeUnusedSyncSession() {
    if (_syncSessionDisposed || _launch != null) return;
    if (!widget.request.hasProgressSync) return;
    _syncSessionDisposed = true;
    disposeExternalPlaybackSyncSession(widget.request.syncSessionId);
  }

  @override
  void dispose() {
    _resolveGeneration++;
    _disposeUnusedSyncSession();
    _mediaNavigation.unregister(this);
    super.dispose();
  }

  bool _ownsRouteForExternalNavigation(Route<dynamic> route) {
    if (!mounted) return false;
    return identical(ModalRoute.of(context), route);
  }

  Future<bool> _closeForExternalNavigation() async {
    // Already handed off to VideoFushiPage (which owns its own registration).
    if (_launch != null || !mounted) return true;
    _leaving = true;
    _resolveGeneration++;
    _disposeUnusedSyncSession();
    _mediaNavigation.unregister(this);
    final NavigatorState navigator = Navigator.of(context);
    final ModalRoute<dynamic>? route = ModalRoute.of(context);
    if (route == null || !route.isActive) return true;
    if (route.isCurrent) {
      navigator.pop();
      await route.completed;
    } else {
      navigator.removeRoute(route);
    }
    return true;
  }

  Future<void> _resolve() async {
    if (_leaving || !mounted) return;
    final int generation = ++_resolveGeneration;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final ExternalVideoHistoryStore store =
          widget.historyStore ??
          await openExternalVideoHistoryStore(widget.appModel);
      await store.ensureLoaded();
      if (!mounted || _leaving || generation != _resolveGeneration) return;
      _store = store;
      final bool existedBefore = store.getById(widget.request.id) != null;
      _existsInHistory = existedBefore;
      final ({ExternalVideoClient client, RemoteVideoInfo info})
      resolved = await buildExternalVideoLaunch(
        widget.request,
        historyStore: store,
        recordHistory: widget.appModel.prefsRepo.externalVideoHistoryEnabled,
        youtubeTargetHeight: widget.appModel.youtubeQualityTargetHeightOrNull,
        temporaryStreamProbe: widget.temporaryStreamProbe,
      );
      if (!mounted || _leaving || generation != _resolveGeneration) {
        resolved.client.close();
        return;
      }
      // Hand off ownership cleanly before mounting VideoFushiPage so no ghost
      // launcher entry remains underneath the player on ExternalMediaNavigation.
      _mediaNavigation.unregister(this);
      setState(() {
        _launch = resolved;
        _loading = false;
      });
    } catch (e, stack) {
      if (!mounted || _leaving || generation != _resolveGeneration) return;
      final Object sanitized = _sanitizeExternalVideoError(e);
      debugPrint(
        '[ExternalVideoLaunch] resolve failed (${widget.request.id}): '
        '${e.runtimeType}: ${_sanitizeExternalVideoErrorMessage(e)}',
      );
      ErrorLogService.instance.log(
        'ExternalVideoLaunch.resolve',
        sanitized,
        stack,
      );
      final bool stillInHistory = _store?.getById(widget.request.id) != null;
      setState(() {
        _error = e;
        _existsInHistory = stillInHistory;
        _loading = false;
      });
    }
  }

  Future<void> _removeFromHistoryAndExit() async {
    if (_removing || _leaving) return;
    setState(() => _removing = true);
    try {
      final ExternalVideoHistoryStore store =
          _store ??
          widget.historyStore ??
          await openExternalVideoHistoryStore(widget.appModel);
      await store.remove(widget.request.id);
    } finally {
      if (mounted) _exitPage();
    }
  }

  void _exitPage() {
    if (_leaving || !mounted) return;
    _leaving = true;
    _resolveGeneration++;
    _disposeUnusedSyncSession();
    unawaited(AndroidPictureInPicture.disarmAutoEnter());
    _mediaNavigation.unregister(this);
    setState(() {});
    final NavigatorState nav = Navigator.of(context);
    final ModalRoute<dynamic>? route = ModalRoute.of(context);
    if (widget.request.returnToCallerOnExit) {
      unawaited(
        exitExternalVideoToCaller(
          moveToBackUntilStopped: widget.appModel.moveToBackUntilStopped,
          navigator: nav,
          route: route,
          releaseAfterStopped: () {},
        ),
      );
      return;
    }
    nav.pop();
  }

  @override
  Widget build(BuildContext context) {
    final ({ExternalVideoClient client, RemoteVideoInfo info})? ready = _launch;
    if (ready != null) {
      return VideoFushiPage.neutralizedRemote(
        info: ready.info,
        repo: VideoBookRepository(widget.appModel.database),
        client: ready.client,
        ownsRemoteClient: true,
        returnToCallerOnExit: widget.request.returnToCallerOnExit,
        initialCueStartMs: widget.request.initialPositionMs,
      );
    }

    final ColorScheme cs = Theme.of(context).colorScheme;
    final bool isExpired = _error is ExternalVideoExpiredException;
    final String errorText = describeExternalVideoLaunchError(_error);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? _) {
        if (!didPop) _exitPage();
      },
      child: IgnorePointer(
        ignoring: _leaving,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(
            child: Stack(
              children: <Widget>[
                Positioned(
                  top: 8,
                  left: 8,
                  child: FushiIconButton(
                    tooltip: t.video_load_failed_back,
                    icon: FushiIcons.back,
                    enabledColor: Colors.white,
                    onTap: _exitPage,
                  ),
                ),
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: _loading
                        ? Column(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              const FushiCircularProgressIndicator(
                                color: Colors.white,
                              ),
                              const SizedBox(height: 16),
                              Text(
                                widget.request.displayTitle,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white70),
                              ),
                            ],
                          )
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              FushiIcon(
                                FushiIcons.error,
                                color: cs.error,
                                size: 48,
                              ),
                              const SizedBox(height: 16),
                              Text(
                                t.video_load_failed_title,
                                textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.titleLarge
                                    ?.copyWith(color: Colors.white),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                errorText,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white70),
                              ),
                              const SizedBox(height: 20),
                              Wrap(
                                spacing: 12,
                                runSpacing: 12,
                                alignment: WrapAlignment.center,
                                children: <Widget>[
                                  if (isExpired && _existsInHistory)
                                    FushiFilledButton.icon(
                                      onPressed: _removing
                                          ? null
                                          : () => unawaited(
                                              _removeFromHistoryAndExit(),
                                            ),
                                      icon: const FushiIcon(FushiIcons.delete),
                                      label: Text(
                                        t.external_video_remove_from_history,
                                      ),
                                    ),
                                  FushiFilledButton.icon(
                                    onPressed: _removing
                                        ? null
                                        : () => unawaited(_resolve()),
                                    icon: const FushiIcon(FushiIcons.refresh),
                                    label: Text(t.video_load_failed_retry),
                                  ),
                                  FushiOutlinedButton(
                                    onPressed: _removing ? null : _exitPage,
                                    child: Text(t.video_load_failed_back),
                                  ),
                                ],
                              ),
                            ],
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

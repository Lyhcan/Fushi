part of '../reader_fushi_page.dart';

const double _kReaderVerticalGestureSensitivity = 220.0;
const Duration _kReaderTouchDiscreteOsdDuration = Duration(milliseconds: 1100);
const Duration _kReaderTouchContinuousReleaseOsdDuration = Duration(
  milliseconds: 450,
);
const Duration _kReaderTouchPersistDebounce = Duration(milliseconds: 350);

class _ReaderTouchCancelNotifier extends ChangeNotifier {
  void cancelAll() => notifyListeners();
}

String _formatReaderTouchTime(Duration duration) {
  final int totalSeconds = math.max(0, duration.inSeconds);
  final int hours = totalSeconds ~/ 3600;
  final int minutes = (totalSeconds % 3600) ~/ 60;
  final int seconds = totalSeconds % 60;
  final String mm = hours > 0 ? minutes.toString().padLeft(2, '0') : '$minutes';
  final String ss = seconds.toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
}

String _formatSignedSeconds(int seconds) {
  if (seconds == 0) return '0s';
  return seconds > 0 ? '+${seconds}s' : '${seconds}s';
}

/// Phase R2: unified 120 Hz touch gesture wiring for [ReaderFushiPage].
///
/// Connects [ReaderPageSelectiveGestureHost], [ReaderBottomTrackpadStrip],
/// [ReaderTouchOsdOverlay], unified blank-tap routing, all 37
/// [ReaderTouchAction] values, continuous sessions (brightness with `Auto`
/// below `0%`, audiobook volume with silent no-op when unloaded, scrub seek,
/// scrub speed), Hold & Release sessions, and guaranteed
/// `PopupBodyStaticLayerGate.gestureOsdChanged(false)` cleanup.
extension _ReaderTouchGestures on _ReaderFushiPageState {
  TouchPlatform get _currentReaderTouchPlatform =>
      switch (defaultTargetPlatform) {
        TargetPlatform.android => TouchPlatform.android,
        TargetPlatform.iOS => TouchPlatform.ios,
        TargetPlatform.windows => TouchPlatform.windows,
        TargetPlatform.macOS => TouchPlatform.macos,
        TargetPlatform.linux => TouchPlatform.linux,
        TargetPlatform.fuchsia => TouchPlatform.android,
      };

  TouchOrientation get _currentReaderTouchOrientation {
    final Size screen = MediaQuery.sizeOf(context);
    return screen.height > screen.width
        ? TouchOrientation.portrait
        : TouchOrientation.landscape;
  }

  bool get _readerHasActiveAudiobook =>
      _audiobookController != null &&
      _moduleVisibility.isEnabled(ModuleId.listening);

  bool get _isLyricsVerticalWriting =>
      ReaderFushiSource.instance.lyricsVerticalWriting;

  ReaderTouchModeContext get _currentReaderTouchModeContext {
    final String viewMode = _settings?.viewMode ?? 'paginated';
    return ReaderTouchModeContext(
      isContinuous: viewMode == 'continuous',
      isVerticalWriting: _isRtlReading,
      isPaginatedOrCurl: viewMode == 'paginated',
      isVnMode: viewMode == 'vn',
      isLyricsMode: _lyricsMode,
      hasAudiobook: _readerHasActiveAudiobook,
      canControlBrightness: _readerBrightness.canControl,
      isLyricsVerticalWriting: _isLyricsVerticalWriting,
      swipeToLookupRuntimeEnabled: true,
    );
  }

  bool get _readerTouchGesturesSuspended =>
      (_lyricsMode ? !_lyricsPageReady : !_readerContentReady) ||
      isDictionaryShown ||
      _appearanceSheetOpen ||
      _sideSheetOpen ||
      _readerTouchAreaEditorOpen ||
      _readerTextContextMenuActive ||
      _selectionActionBarEntry != null ||
      _pageCurlDrag != null ||
      _isNavigatingToChapter ||
      _chapterTransitionSnapshot != null;

  bool get _readerTouchTrackpadEnabled =>
      !_lyricsMode && !_readerTouchGesturesSuspended && !_bottomBarShouldPaint;

  // ── OSD + Static Layer Gate (guaranteed release) ──────────────────────────

  void _setReaderTouchOsd(ReaderTouchOsdState? state, {Duration? autoHide}) {
    _readerTouchOsdTimer?.cancel();
    _readerTouchOsdTimer = null;
    if (state == null) {
      _readerTouchOsd.value = null;
      _syncGestureOsdStaticLayer();
      return;
    }
    if (!mounted) {
      _readerTouchOsd.value = null;
      _syncGestureOsdStaticLayer();
      return;
    }
    _readerTouchOsd.value = state;
    _syncGestureOsdStaticLayer();
    if (autoHide != null) {
      _readerTouchOsdTimer = Timer(autoHide, _clearReaderTouchOsd);
    }
  }

  void _clearReaderTouchOsd() {
    _readerTouchOsdTimer?.cancel();
    _readerTouchOsdTimer = null;
    _readerTouchOsd.value = null;
    _syncGestureOsdStaticLayer();
  }

  void _showReaderDiscreteOsd(String label, {required IconData icon}) {
    if (!_readerTouchConfig.value.settings.osdFeedbackEnabled) return;
    _setReaderTouchOsd(
      ReaderTouchOsdState(
        label: label,
        icon: icon,
        alignment: Alignment.topCenter,
      ),
      autoHide: _kReaderTouchDiscreteOsdDuration,
    );
  }

  void _showReaderBrightnessOsd(double level) {
    final double clamped = level.clamp(0.0, 1.0).toDouble();
    final int pct = (clamped * 100.0).round();
    _setReaderTouchOsd(
      ReaderTouchOsdState(
        label: '$pct%',
        icon: FushiIcons.lightMode,
        progress: clamped,
        alignment: Alignment.centerLeft,
      ),
    );
  }

  void _showReaderBrightnessAutoOsd() {
    _setReaderTouchOsd(
      const ReaderTouchOsdState(
        label: 'Auto',
        icon: FushiIcons.brightnessAuto,
        alignment: Alignment.centerLeft,
      ),
    );
  }

  void _showReaderVolumeOsd(double volume) {
    const double maxVol = AudiobookVolumeSlider.maxVolume;
    final double clamped = volume.clamp(0.0, maxVol).toDouble();
    final IconData icon = clamped <= 0.001
        ? FushiIcons.volumeOff
        : (clamped < 0.5 ? FushiIcons.volumeDown : FushiIcons.volumeUp);
    _setReaderTouchOsd(
      ReaderTouchOsdState(
        label: AudiobookVolumeSlider.format(clamped),
        icon: icon,
        progress: clamped / maxVol,
        alignment: Alignment.centerRight,
      ),
    );
  }

  void _triggerReaderTouchHaptic([
    ReaderTouchHapticEvent event = ReaderTouchHapticEvent.holdStart,
  ]) {
    if (!isMobilePlatform) return;
    if (!_readerTouchConfig.value.settings.hapticFeedbackEnabled) return;
    final ReaderTrackpadSettings ts = _readerTouchConfig.value.trackpadSettings;
    if (event == ReaderTouchHapticEvent.discreteAction &&
        ts.hapticScope != ReaderTouchHapticScope.trackpadAndGestures) {
      return;
    }
    unawaited(
      ts.hapticStrength == ReaderTouchHapticStrength.medium
          ? HapticFeedback.lightImpact()
          : HapticFeedback.selectionClick(),
    );
  }

  /// Applies a new [ReaderTouchGestureConfig], syncing structural trackpad
  /// layout (only calling `_rebuild` when strip geometry/mode/activity changes)
  /// and scheduling debounced persistence.
  void _applyReaderTouchConfigChange(ReaderTouchGestureConfig next) {
    _readerTouchConfig.value = next;
    _syncReaderTrackpadLayoutAfterConfigChange();
    _queuePersistReaderTouchGestures(next);
  }

  /// Rebuilds the page only when structural trackpad layout changes (`active`,
  /// `isReservedSpace`, `stripHeightDp`, `reservedBottomBandDp`) so 120 Hz
  /// marker opacity/color/style slider drags never rebuild the whole reader.
  void _syncReaderTrackpadLayoutAfterConfigChange() {
    if (!mounted) return;
    final ReaderTrackpadResolvedLayout next = _readerTrackpadLayout;
    final bool layoutChanged = _lastRenderedTrackpadLayout != next;
    _lastRenderedTrackpadLayout = next;
    _maybeSyncReservedTrackpadBandChange();
    if (layoutChanged) {
      _rebuild(() {});
    }
  }

  /// Synchronizes WebView viewport height and chrome insets ONLY when the
  /// reserved trackpad band actually changes (mode, height, orientation, or
  /// audiobook presence). Never runs on play/pause or bar show/hide.
  void _maybeSyncReservedTrackpadBandChange() {
    if (!mounted) return;
    final double nextBand = _reservedTrackpadBand;
    if ((nextBand - _lastAppliedReservedTrackpadBand).abs() <= 0.5) return;
    _lastAppliedReservedTrackpadBand = nextBand;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_syncPageSize());
      unawaited(_applyChromeInsetsAndReanchor());
    });
  }

  // ── Cancellation & cleanup ────────────────────────────────────────────────

  void _cancelReaderTouchGestures() {
    _readerTouchCancelSignal.cancelAll();
    _revertReaderHoldState(cancelled: true);
    _clearReaderTouchOsd();
    _clearReaderSwipeLookupOverlay(clearJs: true);
  }

  void _revertReaderHoldState({required bool cancelled}) {
    final AudiobookPlayerController? ctrl = _audiobookController;

    final double? prevSpeed = _readerHoldPreviousSpeed;
    _readerHoldPreviousSpeed = null;
    _readerHoldBaseSpeed = null;
    if (prevSpeed != null && ctrl != null) {
      unawaited(ctrl.setSpeed(prevSpeed, persist: false));
    }

    final double? prevVol = _readerHoldPreviousVolume;
    _readerHoldPreviousVolume = null;
    if (prevVol != null && ctrl != null) {
      unawaited(ctrl.setVolume(prevVol, persist: false));
    }

    if (_readerHoldAppliedPause) {
      _readerHoldAppliedPause = false;
      if (ctrl != null &&
          !ctrl.isPlaying &&
          (cancelled || !isDictionaryShown)) {
        unawaited(ctrl.play());
      }
    }
  }

  // ── Brightness lifecycle ──────────────────────────────────────────────────

  Future<void> _ensureReaderEnterBrightness() async {
    if (_readerEnterBrightness != null || !_readerBrightness.canControl) return;
    final double? current = await _readerBrightness.currentBrightness();
    if (current == null || !mounted) return;
    _readerEnterBrightness = current;
    _readerAutoSystemBrightness ??= current;
    _readerCurrentBrightness ??= current;
  }

  Future<void> _refreshReaderAutoSystemBrightness() async {
    if (!_readerBrightness.canControl) return;
    final double? current = await _readerBrightness.currentBrightness();
    if (current == null || !mounted) return;
    _readerAutoSystemBrightness = current;
  }

  Future<void> _applyReaderBrightnessAuto() async {
    await _readerBrightness.restore(previous: _readerEnterBrightness);
    if (_readerBrightnessIsAuto) {
      await _refreshReaderAutoSystemBrightness();
    }
  }

  void _restoreReaderBrightnessOnExit() {
    if (!_readerBrightnessTouched) return;
    _readerBrightnessTouched = false;
    unawaited(_readerBrightness.restore(previous: _readerEnterBrightness));
  }

  // ── Config sync & debounced persistence ───────────────────────────────────

  void _onReaderTouchPrefsChanged() {
    if (!mounted) return;
    if (_pendingReaderTouchConfigPersist != null) return;
    final ReaderTouchGestureConfig next = appModelNoUpdate.readerTouchGestures;
    if (next != _readerTouchConfig.value) {
      _readerTouchConfig.value = next;
      _syncReaderTrackpadLayoutAfterConfigChange();
    }
  }

  void _queuePersistReaderTouchGestures(ReaderTouchGestureConfig config) {
    _pendingReaderTouchConfigPersist = config;
    _readerTouchPersistDebounce?.cancel();
    _readerTouchPersistDebounce = Timer(
      _kReaderTouchPersistDebounce,
      () => unawaited(_flushPersistedReaderTouchGestures()),
    );
  }

  Future<void> _flushPersistedReaderTouchGestures() async {
    final ReaderTouchGestureConfig? pending = _pendingReaderTouchConfigPersist;
    if (pending == null) return;
    _readerTouchPersistDebounce?.cancel();
    _readerTouchPersistDebounce = null;
    _pendingReaderTouchConfigPersist = null;
    await appModelNoUpdate.setReaderTouchGestures(pending);
  }

  ReaderAreaGuideGeometry _buildReaderAreaGuideGeometry() {
    final ReaderSettings? s = _settings;
    final ReaderFushiSource src = ReaderFushiSource.instance;
    final List<String> parts = <String>[];
    if (src.showReadingTimer) {
      parts.add(
        _formatReaderTouchTime(
          Duration(milliseconds: _readingSessionTotals().durationMs),
        ),
      );
    }
    final int? curChars = _progressCurrentChars;
    final int? totalChars = _progressTotalChars;
    if (src.showTopProgressBar &&
        curChars != null &&
        totalChars != null &&
        totalChars > 0) {
      final double pct = (curChars / totalChars).clamp(0.0, 1.0);
      parts.add('${(pct * 100.0).toStringAsFixed(1)}%');
    } else if (src.showTopProgressBar && parts.isEmpty) {
      parts.add('6.7%');
    }
    final String sample = parts.join(' · ');
    final EdgeInsets viewPad = MediaQuery.viewPaddingOf(context);
    final PreferencesRepository prefs = appModelNoUpdate.prefsRepo;
    final bool ballEnabled =
        prefs.floatingBallInApp &&
        (_toolbarsHidden ||
            prefs.floatingBallButtons(FloatingBallScope.reader).isNotEmpty);
    final bool ballOnLeft =
        ReaderFloatingBallDock.decode(prefs.floatingBallDock) ==
        ReaderFloatingBallDock.left;
    return ReaderAreaGuideGeometry(
      marginTopPercent: s?.marginTop ?? ReaderSettings.defaultMarginTopPercent,
      marginBottomPercent:
          s?.marginBottom ?? ReaderSettings.defaultMarginBottomPercent,
      marginLeftPercent:
          s?.marginLeft ?? ReaderSettings.defaultMarginLeftPercent,
      marginRightPercent:
          s?.marginRight ?? ReaderSettings.defaultMarginRightPercent,
      statusFooterEnabled: _statusFooterEnabled,
      footerSampleText: sample,
      bottomSafeDp: _stableTrackpadBottomInset,
      horizontalSafeInset: math.max(viewPad.left, viewPad.right),
      floatingBallEnabled: ballEnabled,
      floatingBallOnLeft: ballOnLeft,
      floatingBallVerticalFraction: prefs.floatingBallVerticalFraction,
      modeContext: _currentReaderTouchModeContext,
    );
  }

  /// Opens the live Visual Area Editor over the real book page using a
  /// `RawDialogRoute` so `FloatingBallRouteObserver` keeps the Reader page as
  /// `_topPage`, cleanly hiding and restoring the Reader Floating Ball across
  /// Save, Cancel, and Android Back without leaking to the side sheet.
  Future<ReaderTouchAreaEditorResult?> _openReaderTouchGestureAreaEditor(
    ReaderTouchAreaEditorRequest request,
  ) async {
    if (_readerTouchAreaEditorOpen || !mounted) return null;
    _cancelReaderTouchGestures();
    final AudiobookPlayerController? ctrl = _audiobookController;
    final bool wasPlaying = ctrl?.isPlaying ?? false;
    if (wasPlaying && ctrl != null) {
      unawaited(ctrl.pause());
    }
    _readerSideSheetOffstage.value = true;
    if (mounted) {
      _rebuild(() => _readerTouchAreaEditorOpen = true);
    }
    try {
      return await Navigator.of(context).push<ReaderTouchAreaEditorResult>(
        RawDialogRoute<ReaderTouchAreaEditorResult>(
          barrierColor: Colors.transparent,
          barrierDismissible: false,
          transitionDuration: Duration.zero,
          pageBuilder:
              (
                BuildContext routeCtx,
                Animation<double> animation,
                Animation<double> secondaryAnimation,
              ) => ReaderTouchGestureAreaEditor(
                config: request.config,
                profileId: request.profileId,
                orientation: request.orientation,
                gesture: request.gesture,
                scope: request.scope,
                platform: request.platform,
                guideGeometry: request.guideGeometry,
                hideToolbarsEnabled: _toolbarsHidden,
                liveOverlay: true,
                onCancel: () => Navigator.of(routeCtx).maybePop(),
                onSave: (ReaderTouchAreaEditorResult res) =>
                    Navigator.of(routeCtx).pop(res),
              ),
        ),
      );
    } finally {
      if (mounted) {
        _readerSideSheetOffstage.value = false;
        _rebuild(() => _readerTouchAreaEditorOpen = false);
      } else {
        _readerTouchAreaEditorOpen = false;
      }
      if (wasPlaying && ctrl != null && mounted) {
        unawaited(ctrl.play());
      }
    }
  }

  // ── Surface builders ──────────────────────────────────────────────────────

  Widget _buildReaderLyricsSelectiveGestureHost(Widget child) =>
      _buildReaderPageSelectiveGestureHost(child);

  Widget _buildReaderPageSelectiveGestureHost(Widget child) {
    return ReaderPageSelectiveGestureHost(
      configListenable: _readerTouchConfig,
      platform: _currentReaderTouchPlatform,
      coordinateMapper: _readerTrackpadCoordinateMapper,
      modeResolver: () => _currentReaderTouchModeContext,
      isSuspended: () => _readerTouchGesturesSuspended,
      isSyntheticPointer: GamepadCursorController.instance.isSyntheticPointer,
      hitsChrome: (Offset globalPosition, int viewId) =>
          readerPointerHitsChrome(
            globalPosition: globalPosition,
            viewId: viewId,
          ),
      cancelSignal: _readerTouchCancelSignal,
      onDiscreteAction:
          (
            ReaderTouchGesture gesture, {
            required TouchPoint localPos,
            required TouchPoint globalPos,
            required TouchSize surfaceSize,
          }) => _executeReaderTouchDiscreteAction(gesture, fromEngine: true),
      onHoldStart:
          (
            ReaderTouchGesture gesture, {
            required TouchPoint localPos,
            required TouchPoint globalPos,
            required TouchSize surfaceSize,
          }) => _handleReaderTouchHoldStart(gesture),
      onHoldMove:
          (
            ReaderTouchGesture gesture, {
            required double dxFromAnchor,
            required double dyFromAnchor,
            required TouchPoint localPos,
            required TouchPoint globalPos,
          }) => _handleReaderTouchHoldMove(gesture, dxFromAnchor),
      onHoldEnd: (ReaderTouchGesture gesture, {required bool cancelled}) =>
          _handleReaderTouchHoldEnd(gesture, cancelled: cancelled),
      createContinuousSession: _createReaderTouchContinuousSession,
      onHapticFeedback: _triggerReaderTouchHaptic,
      onHapticEvent: _triggerReaderTouchHaptic,
      child: child,
    );
  }

  Widget _buildReaderBottomTrackpadStrip() {
    final bool barPainted = _bottomBarShouldPaint;
    if (_wasBottomBarPaintedForTrackpadMarkers && !barPainted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _readerTrackpadRevealSignal.cancelAll();
      });
    }
    _wasBottomBarPaintedForTrackpadMarkers = barPainted;
    _maybeSyncReservedTrackpadBandChange();
    final ReaderTrackpadResolvedLayout layout = _readerTrackpadLayout;
    _lastRenderedTrackpadLayout = layout;
    return ReaderBottomTrackpadStrip(
      enabled: _readerTouchTrackpadEnabled,
      previewVisible: _touchGesturesPanelActive,
      suppressVisuals: _readerTouchAreaEditorOpen,
      configListenable: _readerTouchConfig,
      platform: _currentReaderTouchPlatform,
      stableBottomInset: _stableTrackpadBottomInset,
      paperBackgroundColor: _themeBackgroundColor(),
      defaultMarkerColor: _themeTextColor(),
      hostedFooter: _statusFooterHostedInTrackpad
          ? _buildHostedTrackpadStatusFooter()
          : null,
      overlayFooterVisible: false,
      revealMarkerSignal: _readerTrackpadRevealSignal,
      isAudiobookPlaying: _audiobookController?.isPlaying ?? false,
      modeResolver: () => _currentReaderTouchModeContext,
      isSuspended: () => _readerTouchGesturesSuspended,
      isSyntheticPointer: GamepadCursorController.instance.isSyntheticPointer,
      hitsChrome: (Offset globalPosition, int viewId) =>
          readerPointerHitsChrome(
            globalPosition: globalPosition,
            viewId: viewId,
          ),
      cancelSignal: _readerTouchCancelSignal,
      onDiscreteAction:
          (
            ReaderTouchGesture gesture, {
            required TouchPoint localPos,
            required TouchPoint globalPos,
            required TouchSize surfaceSize,
          }) => _executeReaderTouchDiscreteAction(gesture, fromEngine: true),
      onHoldStart:
          (
            ReaderTouchGesture gesture, {
            required TouchPoint localPos,
            required TouchPoint globalPos,
            required TouchSize surfaceSize,
          }) => _handleReaderTouchHoldStart(gesture),
      onHoldMove:
          (
            ReaderTouchGesture gesture, {
            required double dxFromAnchor,
            required double dyFromAnchor,
            required TouchPoint localPos,
            required TouchPoint globalPos,
          }) => _handleReaderTouchHoldMove(gesture, dxFromAnchor),
      onHoldEnd: (ReaderTouchGesture gesture, {required bool cancelled}) =>
          _handleReaderTouchHoldEnd(gesture, cancelled: cancelled),
      createContinuousSession: _createReaderTouchContinuousSession,
      onHapticFeedback: _triggerReaderTouchHaptic,
      onHapticEvent: _triggerReaderTouchHaptic,
    );
  }

  Widget _buildReaderTouchOsdOverlay() {
    return Positioned.fill(
      child: ReaderTouchOsdOverlay(stateListenable: _readerTouchOsd),
    );
  }

  // ── Unified blank-tap & collapsed-bar tap routing ─────────────────────────

  ({double nx, double ny}) _normalizeReaderArgsPoint(
    List<dynamic> args, {
    required int xIndex,
    required int sizeIndex,
  }) {
    double? at(int i) =>
        i < args.length ? _ReaderFushiPageState._toDouble(args[i]) : null;
    if (args.length >= sizeIndex + 2) {
      final double? rawY = at(xIndex + 1);
      final double? rawH = at(sizeIndex + 1);
      final ({double x, double y})? pt = normalizeReaderTapPoint(
        x: at(xIndex),
        y: rawY,
        viewportWidth: at(sizeIndex),
        viewportHeight: rawH,
      );
      if (pt != null) {
        final ReaderTrackpadCoordinateMapper mapper =
            _readerTrackpadCoordinateMapper;
        final double ny =
            mapper.stripHeightDp > 0.0 &&
                rawY != null &&
                rawH != null &&
                rawH > 0
            ? mapper.pageLocalYToNormalized(rawY, rawH)
            : pt.y;
        return (nx: pt.x, ny: ny);
      }
    }
    return (nx: 0.5, ny: 0.5);
  }

  ReaderTouchGesture? _findExecutableReaderSingleTap(double nx, double ny) {
    final ReaderTouchModeContext mode = _currentReaderTouchModeContext;
    for (final ReaderTouchScopedGesture scoped
        in _readerTouchConfig.value.hitTestAll(
          nx,
          ny,
          orientation: _currentReaderTouchOrientation,
          trigger: TouchTrigger.singleTap,
          enabledOnly: true,
        )) {
      final ReaderTouchGesture g = scoped.gesture;
      if (!isReaderTriggerCompatibleWithAction(g.trigger, g.action)) continue;
      if (!isReaderTouchActionExecutable(g.action, mode)) continue;
      return g;
    }
    return null;
  }

  void _toggleReaderControlsFromTouchTap() {
    if (_anyChromeFloating) {
      _handleFloatingChromeReveal();
    } else if (ReaderFushiSource.instance.tapEmptyToHideChrome) {
      _toggleChrome();
    }
  }

  /// Routes mobile blank-content taps through [ReaderTouchGestureConfig] so
  /// legacy `tap_zone_layout` never double-turns pages.
  bool _handleReaderTouchBlankTap(
    List<dynamic> args, {
    required int sizeIndex,
  }) {
    if (!_currentReaderTouchPlatform.isMobile) return false;
    final ({double nx, double ny}) pt = _normalizeReaderArgsPoint(
      args,
      xIndex: 0,
      sizeIndex: sizeIndex,
    );
    final ReaderTouchGesture? gesture = _findExecutableReaderSingleTap(
      pt.nx,
      pt.ny,
    );
    if (gesture != null) {
      if (gesture.action == ReaderTouchAction.toggleControls) {
        _toggleReaderControlsFromTouchTap();
        _focusOwnership.reclaim(FocusReclaimCause.gesture);
        return true;
      }
      _triggerReaderTouchHaptic(ReaderTouchHapticEvent.discreteAction);
      _executeReaderTouchDiscreteAction(gesture, fromEngine: true);
      return true;
    }
    if (needsReaderEmergencyControlsFallback(
      _readerTouchConfig.value,
      orientation: _currentReaderTouchOrientation,
      hideToolbarsEnabled: _toolbarsHidden,
    )) {
      _toggleReaderControlsFromTouchTap();
    }
    _focusOwnership.reclaim(FocusReclaimCause.gesture);
    return true;
  }

  /// Routes mobile docked collapsed-chrome taps (`!shiftKey && !_tapGateChrome`)
  /// through [ReaderTouchGestureConfig] without firing legacy `tap_zone_layout`.
  bool _handleReaderTouchCollapsedTap(List<dynamic> args) {
    if (!_currentReaderTouchPlatform.isMobile) return false;
    final ({double nx, double ny}) pt = _normalizeReaderArgsPoint(
      args,
      xIndex: 0,
      sizeIndex: 3,
    );
    final ReaderTouchGesture? gesture = _findExecutableReaderSingleTap(
      pt.nx,
      pt.ny,
    );
    if (gesture != null &&
        (gesture.action == ReaderTouchAction.previousPage ||
            gesture.action == ReaderTouchAction.nextPage)) {
      _triggerReaderTouchHaptic(ReaderTouchHapticEvent.discreteAction);
      _executeReaderTouchDiscreteAction(gesture, fromEngine: true);
      return true;
    }
    _toggleChrome();
    _focusOwnership.reclaim(FocusReclaimCause.gesture);
    return true;
  }

  // ── Discrete actions (all 37 ReaderTouchAction variants) ──────────────────

  void _executeReaderTouchDiscreteAction(
    ReaderTouchGesture gesture, {
    bool fromEngine = false,
  }) {
    _focusOwnership.reclaim(FocusReclaimCause.gesture);
    final AudiobookPlayerController? ctrl = _readerHasActiveAudiobook
        ? _audiobookController
        : null;
    final ReaderFushiSource src = ReaderFushiSource.instance;
    final bool rtlFlip = gesture.respectsRtlParam && _isRtlReading;

    switch (gesture.action) {
      // System / control
      case ReaderTouchAction.toggleControls:
        if (_anyChromeFloating) {
          _handleFloatingChromeReveal();
        } else {
          _toggleChrome();
        }
        return;
      case ReaderTouchAction.dismissDictionary:
        if (isDictionaryShown) clearDictionaryResult();
        return;
      case ReaderTouchAction.switchGestureProfile:
        final ReaderTouchSwitchProfileResult result = _readerTouchConfig.value
            .resolveSwitchProfileAction(gesture);
        if (!result.didSwitch) return;
        _readerTouchConfig.value = result.config;
        _syncReaderTrackpadLayoutAfterConfigChange();
        _queuePersistReaderTouchGestures(result.config);
        if (!fromEngine) {
          _triggerReaderTouchHaptic(ReaderTouchHapticEvent.discreteAction);
        }
        if (result.switchedTo != null) {
          _showReaderDiscreteOsd(
            result.switchedTo!.name,
            icon: FushiIcons.touch,
          );
        }
        return;

      // Audiobook discrete actions (silent no-op when ctrl == null)
      case ReaderTouchAction.togglePlayPause:
        if (ctrl == null) return;
        final bool willPlay = !ctrl.isPlaying;
        ctrl.togglePlayPause();
        _showReaderDiscreteOsd(
          willPlay ? 'Play' : 'Pause',
          icon: willPlay ? FushiIcons.play : FushiIcons.pause,
        );
        return;
      case ReaderTouchAction.previousSentence:
        if (ctrl == null) return;
        unawaited(ctrl.skipToPrevCue());
        return;
      case ReaderTouchAction.nextSentence:
        if (ctrl == null) return;
        unawaited(ctrl.skipToNextCue());
        return;
      case ReaderTouchAction.replaySentence:
        if (ctrl == null) return;
        unawaited(ctrl.replayCurrentCue());
        return;
      case ReaderTouchAction.rewindAudio:
        if (ctrl == null) return;
        final int sec = gesture.seekSecondsParam ?? src.audiobookRewindSeconds;
        unawaited(ctrl.seekRelative(-sec));
        _showReaderDiscreteOsd(
          _formatSignedSeconds(-sec),
          icon: FushiIcons.fastRewind,
        );
        return;
      case ReaderTouchAction.forwardAudio:
        if (ctrl == null) return;
        final int sec = gesture.seekSecondsParam ?? src.audiobookForwardSeconds;
        unawaited(ctrl.seekRelative(sec));
        _showReaderDiscreteOsd(
          _formatSignedSeconds(sec),
          icon: FushiIcons.fastForward,
        );
        return;
      case ReaderTouchAction.toggleCustomSpeed:
        if (ctrl == null) return;
        final double next = resolveCustomSpeedToggle(
          current: ctrl.speed,
          speedA: src.audiobookCustomSpeedA,
          speedB: src.audiobookCustomSpeedB,
          min: kPlaybackSpeedMin,
          max: kPlaybackSpeedMax,
        );
        unawaited(ctrl.setSpeed(next));
        _showReaderDiscreteOsd(
          AudiobookSpeedSlider.format(next),
          icon: FushiIcons.speed,
        );
        return;
      case ReaderTouchAction.resetSpeed:
        if (ctrl == null) return;
        unawaited(ctrl.setSpeed(1.0));
        _showReaderDiscreteOsd(
          AudiobookSpeedSlider.format(1.0),
          icon: FushiIcons.speed,
        );
        return;
      case ReaderTouchAction.speedUp:
        if (ctrl == null) return;
        final double next = AudiobookSpeedSlider.snap(ctrl.speed + 0.1);
        unawaited(ctrl.setSpeed(next));
        _showReaderDiscreteOsd(
          AudiobookSpeedSlider.format(next),
          icon: FushiIcons.speed,
        );
        return;
      case ReaderTouchAction.speedDown:
        if (ctrl == null) return;
        final double next = AudiobookSpeedSlider.snap(ctrl.speed - 0.1);
        unawaited(ctrl.setSpeed(next));
        _showReaderDiscreteOsd(
          AudiobookSpeedSlider.format(next),
          icon: FushiIcons.speed,
        );
        return;
      case ReaderTouchAction.toggleFollowAudio:
        if (ctrl == null) return;
        final bool next = !ctrl.followAudio.value;
        ctrl.setFollowAudio(next);
        _showReaderDiscreteOsd(
          next ? t.follow_audio_on_tooltip : t.follow_audio_off_tooltip,
          icon: next ? FushiIcons.link : FushiIcons.linkOff,
        );
        return;
      case ReaderTouchAction.audioDelayDecrease:
        if (ctrl == null) return;
        final int nextMs =
            ctrl.delayMs.value - AudiobookAvSyncStepper.fineStepMs;
        ctrl.setDelayMs(nextMs);
        _showReaderDiscreteOsd(
          '${t.av_sync}: ${AudiobookAvSyncStepper.format(ctrl.delayMs.value)}',
          icon: FushiIcons.sync,
        );
        return;
      case ReaderTouchAction.audioDelayIncrease:
        if (ctrl == null) return;
        final int nextMs =
            ctrl.delayMs.value + AudiobookAvSyncStepper.fineStepMs;
        ctrl.setDelayMs(nextMs);
        _showReaderDiscreteOsd(
          '${t.av_sync}: ${AudiobookAvSyncStepper.format(ctrl.delayMs.value)}',
          icon: FushiIcons.sync,
        );
        return;
      case ReaderTouchAction.toggleLyricsMode:
        if (ctrl == null) return;
        unawaited(_toggleLyricsMode());
        return;
      case ReaderTouchAction.toggleLyricsMask:
        if (ctrl == null) return;
        unawaited(_toggleLyricsMask());
        return;
      case ReaderTouchAction.openAudiobookPanel:
        if (!_moduleVisibility.isEnabled(ModuleId.listening)) return;
        if (isDictionaryShown) clearDictionaryResult();
        if (_audiobookController != null) {
          unawaited(_showAppearanceSheet(initialSubPage: 'audiobook'));
        } else {
          unawaited(_openListenEntry());
        }
        return;

      // Reader navigation & panels
      case ReaderTouchAction.previousPage:
        final ReaderNavigationDirection dir = rtlFlip
            ? ReaderNavigationDirection.forward
            : ReaderNavigationDirection.backward;
        unawaited(_paginate(dir));
        return;
      case ReaderTouchAction.nextPage:
        final ReaderNavigationDirection dir = rtlFlip
            ? ReaderNavigationDirection.backward
            : ReaderNavigationDirection.forward;
        unawaited(_paginate(dir));
        return;
      case ReaderTouchAction.previousChapter:
        if (ctrl != null) {
          unawaited(_handleBoundarySkip(-1));
        } else if (_book != null && _currentChapter > 0) {
          unawaited(_navigateToChapter(_currentChapter - 1, manual: true));
        }
        return;
      case ReaderTouchAction.nextChapter:
        if (ctrl != null) {
          unawaited(_handleBoundarySkip(1));
        } else if (_book != null &&
            _currentChapter < _book!.chapters.length - 1) {
          unawaited(_navigateToChapter(_currentChapter + 1, manual: true));
        }
        return;
      case ReaderTouchAction.addBookmark:
        unawaited(() async {
          final Bookmark? added = await _addBookmarkAtCurrentPosition();
          if (added != null && mounted) {
            _showReaderDiscreteOsd(
              t.reader_bookmark_added,
              icon: FushiIcons.bookmarkAdd,
            );
          }
        }());
        return;
      case ReaderTouchAction.jumpHistoryBack:
        unawaited(_jumpHistoryBack());
        return;
      case ReaderTouchAction.jumpHistoryForward:
        unawaited(_jumpHistoryForward());
        return;
      case ReaderTouchAction.toggleFurigana:
        _controller?.evaluateJavascript(
          source: "document.body.classList.toggle('show-all-rt');",
        );
        return;
      case ReaderTouchAction.openNavigation:
        if (isDictionaryShown) clearDictionaryResult();
        unawaited(_showAppearanceSheet(initialSubPage: 'location'));
        return;
      case ReaderTouchAction.openBookmarks:
        if (isDictionaryShown) clearDictionaryResult();
        unawaited(
          _showAppearanceSheet(initialSubPage: _kReaderNavSubPageBookmarks),
        );
        return;
      case ReaderTouchAction.openStatistics:
        if (isDictionaryShown) clearDictionaryResult();
        _openReadingStatistics();
        return;
      case ReaderTouchAction.toggleStudyTimer:
        _toggleStudyClockManualPause();
        return;
      case ReaderTouchAction.openGallery:
        if (isDictionaryShown) clearDictionaryResult();
        unawaited(_openGallery());
        return;
      case ReaderTouchAction.openSettings:
        if (isDictionaryShown) clearDictionaryResult();
        unawaited(_showAppearanceSheet());
        return;

      // Continuous & Hold actions are handled outside discrete dispatch.
      case ReaderTouchAction.swipeToLookup:
      case ReaderTouchAction.adjustBrightness:
      case ReaderTouchAction.adjustAudiobookVolume:
      case ReaderTouchAction.audiobookScrubSeek:
      case ReaderTouchAction.scrubSpeed:
      case ReaderTouchAction.temporarySpeed:
      case ReaderTouchAction.temporaryPause:
      case ReaderTouchAction.temporaryMute:
        return;
    }
  }

  // ── Continuous 120 Hz sessions ────────────────────────────────────────────

  TouchContinuousSession<ReaderTouchAction>?
  _createReaderTouchContinuousSession(
    TouchContinuousStart<ReaderTouchAction> start,
  ) {
    final AudiobookPlayerController? ctrl = _readerHasActiveAudiobook
        ? _audiobookController
        : null;
    final double sensMult = _extractSensitivityMultiplier(start.params);
    final bool invert =
        start.params[ReaderTouchParamKeys.invertDirection] == true;

    switch (start.action) {
      case ReaderTouchAction.swipeToLookup:
        return _createReaderSwipeLookupSession(start);

      case ReaderTouchAction.adjustBrightness:
        if (!_readerBrightness.canControl) return null;
        final bool startedInAuto = _readerBrightnessIsAuto;
        final double startLevel = startedInAuto
            ? (_readerAutoSystemBrightness ?? _readerEnterBrightness ?? 0.5)
            : (_readerCurrentBrightness ?? _readerEnterBrightness ?? 0.5);
        return TouchBrightnessDragSession<ReaderTouchAction>(
          startBrightness: startLevel,
          startedInAuto: startedInAuto,
          sensitivityPx: _kReaderVerticalGestureSensitivity / sensMult,
          enterAutoThresholdDp:
              TouchBrightnessDragSession.enterAutoThresholdDpFor(sensMult),
          exitAutoHysteresisDp:
              TouchBrightnessDragSession.exitAutoHysteresisDpFor(sensMult),
          invertDirection: invert,
          onManualChanged: (double level) {
            _readerBrightnessTouched = true;
            _readerBrightnessIsAuto = false;
            _readerCurrentBrightness = level;
            _showReaderBrightnessOsd(level);
            unawaited(_readerBrightness.setBrightness(level));
          },
          onEnterAuto: () {
            _readerBrightnessTouched = true;
            _readerBrightnessIsAuto = true;
            _readerCurrentBrightness = null;
            _showReaderBrightnessAutoOsd();
            unawaited(_applyReaderBrightnessAuto());
          },
          onKeepHudAlive: (bool isAuto, double level) {
            if (isAuto) {
              _showReaderBrightnessAutoOsd();
            } else {
              _showReaderBrightnessOsd(level);
            }
          },
          onBoundaryHaptic: () =>
              _triggerReaderTouchHaptic(ReaderTouchHapticEvent.boundaryCross),
          onCommit: (bool endedInAuto, double lastManualLevel) {
            _setReaderTouchOsd(
              endedInAuto
                  ? const ReaderTouchOsdState(
                      label: 'Auto',
                      icon: FushiIcons.brightnessAuto,
                      alignment: Alignment.centerLeft,
                    )
                  : ReaderTouchOsdState(
                      label:
                          '${(lastManualLevel.clamp(0.0, 1.0) * 100).round()}%',
                      icon: FushiIcons.lightMode,
                      progress: lastManualLevel.clamp(0.0, 1.0).toDouble(),
                      alignment: Alignment.centerLeft,
                    ),
              autoHide: _kReaderTouchContinuousReleaseOsdDuration,
            );
            if (endedInAuto) {
              unawaited(_refreshReaderAutoSystemBrightness());
            }
          },
          onRevertManual: (double level) {
            _readerBrightnessIsAuto = false;
            _readerCurrentBrightness = level;
            _clearReaderTouchOsd();
            unawaited(_readerBrightness.setBrightness(level));
          },
          onRevertAuto: () {
            _readerBrightnessIsAuto = true;
            _readerCurrentBrightness = null;
            _clearReaderTouchOsd();
            unawaited(_applyReaderBrightnessAuto());
          },
        );

      case ReaderTouchAction.adjustAudiobookVolume:
        if (ctrl == null) return null;
        return _ReaderVolumeContinuousSession(
          controller: ctrl,
          startVolume: ctrl.volume.clamp(0.0, AudiobookVolumeSlider.maxVolume),
          maxVolume: AudiobookVolumeSlider.maxVolume,
          sensitivityPx: _kReaderVerticalGestureSensitivity / sensMult,
          invertDirection: invert,
          onPreview: (double vol) {
            _showReaderVolumeOsd(vol);
            unawaited(ctrl.setVolume(vol, persist: false));
          },
          onCommit: (double vol, bool changed) {
            if (changed) {
              unawaited(ctrl.setVolume(vol, persist: true, forcePersist: true));
            }
            _setReaderTouchOsd(
              _readerTouchOsd.value,
              autoHide: _kReaderTouchContinuousReleaseOsdDuration,
            );
          },
          onRevert: (double startVol) {
            _clearReaderTouchOsd();
            unawaited(ctrl.setVolume(startVol, persist: false));
          },
        );

      case ReaderTouchAction.audiobookScrubSeek:
        if (ctrl == null) return null;
        final Duration total = ctrl.totalDuration;
        if (total <= Duration.zero) return null;
        final Object? rawSpanSec = start.params[ReaderTouchParamKeys.seconds];
        final int baseSpanSec = rawSpanSec is num && rawSpanSec.isFinite
            ? rawSpanSec.round().clamp(15, 600)
            : (total.inSeconds * 0.25).round().clamp(30, 180);
        final double spanSec = (baseSpanSec / sensMult).clamp(10.0, 900.0);
        final int startMs = ctrl.globalPosition.inMilliseconds.clamp(
          0,
          total.inMilliseconds,
        );
        return _ReaderScrubSeekSession(
          startMs: startMs,
          totalMs: total.inMilliseconds,
          fullWidthSpanMs: (spanSec * 1000.0).round(),
          invertDirection: invert,
          onPreview: (int targetMs, int deltaMs) {
            final int deltaSec = (deltaMs / 1000.0).round();
            final double frac = total.inMilliseconds > 0
                ? (targetMs / total.inMilliseconds).clamp(0.0, 1.0)
                : 0.0;
            _setReaderTouchOsd(
              ReaderTouchOsdState(
                label: _formatReaderTouchTime(Duration(milliseconds: targetMs)),
                subtitle: _formatSignedSeconds(deltaSec),
                icon: deltaMs >= 0
                    ? FushiIcons.fastForward
                    : FushiIcons.fastRewind,
                progress: frac,
                alignment: Alignment.topCenter,
              ),
            );
          },
          onCommit: (int targetMs, bool didChange) {
            if (didChange) {
              unawaited(
                ctrl.seekGlobalMs(targetMs, jumpSource: JumpSource.progressBar),
              );
            }
            _setReaderTouchOsd(
              _readerTouchOsd.value,
              autoHide: _kReaderTouchContinuousReleaseOsdDuration,
            );
          },
          onCancelSession: _clearReaderTouchOsd,
        );

      case ReaderTouchAction.scrubSpeed:
        if (ctrl == null) return null;
        return _ReaderScrubSpeedSession(
          startSpeed: ctrl.speed,
          multiplier: sensMult,
          invertDirection: invert,
          onPreview: (double speed) {
            final double progress =
                ((speed - AudiobookSpeedSlider.minSpeed) /
                        (AudiobookSpeedSlider.maxSpeed -
                            AudiobookSpeedSlider.minSpeed))
                    .clamp(0.0, 1.0);
            _setReaderTouchOsd(
              ReaderTouchOsdState(
                label: AudiobookSpeedSlider.format(speed),
                icon: FushiIcons.speed,
                progress: progress,
                alignment: Alignment.topCenter,
              ),
            );
            if ((speed - ctrl.speed).abs() >= 0.001) {
              unawaited(ctrl.setSpeed(speed, persist: false));
            }
          },
          onCommit: (double speed, bool changed) {
            if (changed) {
              unawaited(
                ctrl.setSpeed(speed, persist: true, forcePersist: true),
              );
            }
            _setReaderTouchOsd(
              _readerTouchOsd.value,
              autoHide: _kReaderTouchContinuousReleaseOsdDuration,
            );
          },
          onRevert: (double startSpeed) {
            _clearReaderTouchOsd();
            unawaited(ctrl.setSpeed(startSpeed, persist: false));
          },
        );

      default:
        return null;
    }
  }

  // ── Hold & Release sessions ───────────────────────────────────────────────

  void _handleReaderTouchHoldStart(ReaderTouchGesture gesture) {
    final AudiobookPlayerController? ctrl = _readerHasActiveAudiobook
        ? _audiobookController
        : null;
    if (ctrl == null) return;
    _focusOwnership.reclaim(FocusReclaimCause.gesture);

    switch (gesture.action) {
      case ReaderTouchAction.temporarySpeed:
        if (_readerHoldPreviousSpeed != null) return;
        _readerHoldPreviousSpeed = ctrl.speed;
        final double speed = gesture.holdSpeedParam;
        _readerHoldBaseSpeed = speed;
        _readerHoldModulatesSpeed = gesture.dragModulatesSpeedParam;
        unawaited(ctrl.setSpeed(speed, persist: false));
        _setReaderTouchOsd(
          ReaderTouchOsdState(
            label: AudiobookSpeedSlider.format(speed),
            icon: FushiIcons.speed,
            alignment: Alignment.topCenter,
          ),
        );
        return;

      case ReaderTouchAction.temporaryPause:
        if (!ctrl.isPlaying) return;
        _readerHoldAppliedPause = true;
        unawaited(ctrl.pause());
        _setReaderTouchOsd(
          const ReaderTouchOsdState(
            label: 'Pause',
            icon: FushiIcons.pause,
            alignment: Alignment.topCenter,
          ),
        );
        return;

      case ReaderTouchAction.temporaryMute:
        if (_readerHoldPreviousVolume != null) return;
        _readerHoldPreviousVolume = ctrl.volume;
        unawaited(ctrl.setVolume(0.0, persist: false));
        _setReaderTouchOsd(
          const ReaderTouchOsdState(
            label: '0%',
            icon: FushiIcons.volumeOff,
            progress: 0.0,
            alignment: Alignment.topCenter,
          ),
        );
        return;

      default:
        return;
    }
  }

  void _handleReaderTouchHoldMove(
    ReaderTouchGesture gesture,
    double dxFromAnchor,
  ) {
    if (gesture.action != ReaderTouchAction.temporarySpeed) return;
    final AudiobookPlayerController? ctrl = _readerHasActiveAudiobook
        ? _audiobookController
        : null;
    final double? base = _readerHoldBaseSpeed;
    if (ctrl == null || base == null) return;
    final double target = _readerHoldModulatesSpeed
        ? ReaderTouchGestureEngine.modulatedHoldSpeedFor(base, dxFromAnchor)
        : base;
    _setReaderTouchOsd(
      ReaderTouchOsdState(
        label: AudiobookSpeedSlider.format(target),
        icon: FushiIcons.speed,
        alignment: Alignment.topCenter,
      ),
    );
    if ((target - ctrl.speed).abs() >= 0.001) {
      unawaited(ctrl.setSpeed(target, persist: false));
    }
  }

  void _handleReaderTouchHoldEnd(
    ReaderTouchGesture gesture, {
    required bool cancelled,
  }) {
    final AudiobookPlayerController? ctrl = _audiobookController;
    switch (gesture.action) {
      case ReaderTouchAction.temporarySpeed:
        final double? prev = _readerHoldPreviousSpeed;
        _readerHoldPreviousSpeed = null;
        _readerHoldBaseSpeed = null;
        if (prev != null && ctrl != null) {
          unawaited(ctrl.setSpeed(prev, persist: false));
        }
        _clearReaderTouchOsd();
        return;

      case ReaderTouchAction.temporaryPause:
        if (!_readerHoldAppliedPause) return;
        _readerHoldAppliedPause = false;
        if (ctrl != null &&
            !ctrl.isPlaying &&
            (cancelled || !isDictionaryShown)) {
          unawaited(ctrl.play());
        }
        _clearReaderTouchOsd();
        return;

      case ReaderTouchAction.temporaryMute:
        final double? prevVol = _readerHoldPreviousVolume;
        _readerHoldPreviousVolume = null;
        if (prevVol != null && ctrl != null) {
          unawaited(ctrl.setVolume(prevVol, persist: false));
        }
        _clearReaderTouchOsd();
        return;

      default:
        return;
    }
  }
}

double _extractSensitivityMultiplier(Map<String, Object?> params) {
  final Object? raw = params[ReaderTouchParamKeys.sensitivity];
  if (raw is num && raw.isFinite) {
    return raw.toDouble().clamp(0.2, 3.0);
  }
  return 1.0;
}

class _ReaderVolumeContinuousSession
    implements TouchContinuousSession<ReaderTouchAction> {
  _ReaderVolumeContinuousSession({
    required this.controller,
    required this.startVolume,
    required this.maxVolume,
    required this.sensitivityPx,
    required this.invertDirection,
    required this.onPreview,
    required this.onCommit,
    required this.onRevert,
  });

  final AudiobookPlayerController controller;
  final double startVolume;
  final double maxVolume;
  final double sensitivityPx;
  final bool invertDirection;
  final void Function(double volume) onPreview;
  final void Function(double volume, bool changed) onCommit;
  final void Function(double startVolume) onRevert;

  TouchAxis _axis = TouchAxis.vertical;
  late double _lastVolume = startVolume;

  @override
  void onStart(TouchContinuousStart<ReaderTouchAction> event) {
    _axis = event.axis;
    _lastVolume = startVolume;
    onPreview(_lastVolume);
  }

  @override
  void onUpdate(TouchContinuousUpdate event) {
    final double baseSign = _axis == TouchAxis.vertical ? -1.0 : 1.0;
    final double sign = invertDirection ? -baseSign : baseSign;
    final double next =
        (startVolume +
                (sign * event.cumulativePrimary / sensitivityPx) * maxVolume)
            .clamp(0.0, maxVolume)
            .toDouble();
    final double snapped = (next * 100.0).round() / 100.0;
    _lastVolume = snapped;
    onPreview(snapped);
  }

  @override
  void onEnd(TouchContinuousEnd event) {
    onCommit(_lastVolume, (_lastVolume - startVolume).abs() >= 0.001);
  }

  @override
  void onCancel() => onRevert(startVolume);
}

class _ReaderScrubSeekSession
    implements TouchContinuousSession<ReaderTouchAction> {
  _ReaderScrubSeekSession({
    required this.startMs,
    required this.totalMs,
    required this.fullWidthSpanMs,
    required this.invertDirection,
    required this.onPreview,
    required this.onCommit,
    required this.onCancelSession,
  });

  final int startMs;
  final int totalMs;
  final int fullWidthSpanMs;
  final bool invertDirection;
  final void Function(int targetMs, int deltaMs) onPreview;
  final void Function(int targetMs, bool didChange) onCommit;
  final VoidCallback onCancelSession;

  late int _targetMs = startMs;

  @override
  void onStart(TouchContinuousStart<ReaderTouchAction> event) {
    _targetMs = startMs;
    onPreview(_targetMs, 0);
  }

  @override
  void onUpdate(TouchContinuousUpdate event) {
    final double width = event.surfaceSize.width > 0
        ? event.surfaceSize.width
        : 360.0;
    final double sign = invertDirection ? -1.0 : 1.0;
    final double ratio = (sign * event.cumulativePrimary) / width;
    final int deltaMs = (ratio * fullWidthSpanMs).round();
    final int target = (startMs + deltaMs).clamp(0, totalMs);
    _targetMs = target;
    onPreview(target, target - startMs);
  }

  @override
  void onEnd(TouchContinuousEnd event) {
    onCommit(_targetMs, _targetMs != startMs);
  }

  @override
  void onCancel() => onCancelSession();
}

class _ReaderScrubSpeedSession
    implements TouchContinuousSession<ReaderTouchAction> {
  _ReaderScrubSpeedSession({
    required this.startSpeed,
    required this.multiplier,
    required this.invertDirection,
    required this.onPreview,
    required this.onCommit,
    required this.onRevert,
  });

  final double startSpeed;
  final double multiplier;
  final bool invertDirection;
  final void Function(double speed) onPreview;
  final void Function(double speed, bool changed) onCommit;
  final void Function(double startSpeed) onRevert;

  late double _lastSpeed = startSpeed;

  @override
  void onStart(TouchContinuousStart<ReaderTouchAction> event) {
    _lastSpeed = startSpeed;
    onPreview(_lastSpeed);
  }

  @override
  void onUpdate(TouchContinuousUpdate event) {
    final double sign = invertDirection ? -1.0 : 1.0;
    final double delta =
        sign *
        event.cumulativePrimary *
        ReaderTouchGestureEngine.kHoldDragSpeedPerPixel *
        multiplier;
    final double snapped = AudiobookSpeedSlider.snap(startSpeed + delta);
    _lastSpeed = snapped;
    onPreview(snapped);
  }

  @override
  void onEnd(TouchContinuousEnd event) {
    onCommit(_lastSpeed, (_lastSpeed - startSpeed).abs() >= 0.001);
  }

  @override
  void onCancel() => onRevert(startSpeed);
}

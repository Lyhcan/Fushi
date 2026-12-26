part of '../video_fushi_page.dart';

/// Unified 120 Hz touch gesture wiring for [VideoFushiPage] (Phase G2).
///
/// Connects [VideoTouchGestureSurface] to all player actions, continuous 2-axis
/// sessions (seek, volume, brightness, modulated speed, and Phase G4
/// Swipe-to-Lookup placeholder), Hold & Release sessions, GameSir X5 synthetic
/// cursor rules, Immersive Lock 4-level gating, and instant profile switching
/// with debounced persistence.
extension _VideoTouchGestures on _VideoFushiPageState {
  VideoTouchPlatform get _currentTouchPlatform =>
      switch (defaultTargetPlatform) {
        TargetPlatform.android => VideoTouchPlatform.android,
        TargetPlatform.iOS => VideoTouchPlatform.ios,
        TargetPlatform.windows => VideoTouchPlatform.windows,
        TargetPlatform.macOS => VideoTouchPlatform.macos,
        TargetPlatform.linux => VideoTouchPlatform.linux,
        TargetPlatform.fuchsia => VideoTouchPlatform.android,
      };

  VideoTouchImmersiveState get _currentTouchImmersiveState {
    if (!_immersiveLocked.value) return VideoTouchImmersiveState.unlocked;
    return _videoImmersiveMode == VideoImmersiveMode.full
        ? VideoTouchImmersiveState.full
        : VideoTouchImmersiveState.restricted;
  }

  bool get _touchGesturesSuspended =>
      _miniSurface.value != VideoMiniSurface.none ||
      _videoSidePanel.value != null ||
      _episodeListVisible.value ||
      _videoControlEditMode.value ||
      _touchGestureEditorSession.value != null ||
      _subtitleDragAdjustActive ||
      _discLearningBlocked ||
      _hasVisiblePopup;

  void _onTouchGesturePrefsChanged() {
    if (!mounted) return;
    if (_pendingTouchGesturePersist != null) return;
    final VideoTouchGestureConfig next = appModel.videoTouchGestures;
    if (next != _touchGestureConfig.value) {
      _touchGestureConfig.value = next;
    }
  }

  void _queuePersistTouchGestures(VideoTouchGestureConfig config) {
    _pendingTouchGesturePersist = config;
    _touchGesturePersistDebounce?.cancel();
    _touchGesturePersistDebounce = Timer(
      const Duration(milliseconds: 350),
      () => unawaited(_flushPersistedTouchGestures()),
    );
  }

  Future<void> _flushPersistedTouchGestures() async {
    final VideoTouchGestureConfig? pending = _pendingTouchGesturePersist;
    if (pending == null) return;
    _touchGesturePersistDebounce?.cancel();
    _touchGesturePersistDebounce = null;
    _pendingTouchGesturePersist = null;
    await appModel.setVideoTouchGestures(pending);
  }

  void _triggerTouchHaptic() {
    if (!isMobilePlatform) return;
    unawaited(HapticFeedback.selectionClick());
  }

  void _sendVideoControlsCommand(VideoTouchControlsCommand command) {
    switch (command) {
      case VideoTouchControlsCommand.toggle:
        _controlsCommandSignal.toggle();
      case VideoTouchControlsCommand.show:
        _controlsCommandSignal.show();
      case VideoTouchControlsCommand.hide:
        _controlsCommandSignal.hide();
      case VideoTouchControlsCommand.keepAlive:
        _controlsCommandSignal.keepAlive();
    }
  }

  void _handleTouchImmersiveLockedTap(VideoTouchPoint globalPos) {
    _focusOwnership.reclaim(FocusReclaimCause.gesture);
    _pokeLockButton();
    _maybeToggleImmersiveSubtitleReveal(Offset(globalPos.x, globalPos.y));
  }

  void _handleSyntheticEmptyAreaTap(VideoTouchPoint globalPos) {
    _focusOwnership.reclaim(FocusReclaimCause.gesture);
    if (_immersiveLocked.value) {
      _pokeLockButton();
      _maybeToggleImmersiveSubtitleReveal(Offset(globalPos.x, globalPos.y));
      return;
    }
    _controlsCommandSignal.toggle();
  }

  Widget _buildTouchGestureSurface(VideoPlayerController controller) {
    return Positioned.fill(
      child: VideoTouchGestureSurface(
        configListenable: _touchGestureConfig,
        platform: _currentTouchPlatform,
        controlsVisibleListenable: _mediaKitControlsVisible,
        isSuspended: () => _touchGesturesSuspended,
        immersiveState: () => _currentTouchImmersiveState,
        isSyntheticPointer: GamepadCursorController.instance.isSyntheticPointer,
        hitsChrome: (Offset globalPosition, int viewId) =>
            videoPointerHitsChrome(
              globalPosition: globalPosition,
              viewId: viewId,
            ),
        hitsSubtitleGlyph: (Offset globalPosition) =>
            _subtitleHitTester.hitTest(globalPosition) != null,
        subtitleRevealTapSeq: () => _subtitleRevealHandle.revealTapSeq,
        cancelSignal: _touchGestureCancelSignal,
        onDiscreteAction:
            (
              VideoTouchGesture gesture, {
              required VideoTouchPoint localPos,
              required VideoTouchPoint globalPos,
              required VideoTouchSize surfaceSize,
            }) => _executeTouchDiscreteAction(
              controller,
              gesture,
              localPos: localPos,
              globalPos: globalPos,
            ),
        onControlsCommand: _sendVideoControlsCommand,
        onImmersiveLockedTap: _handleTouchImmersiveLockedTap,
        onSyntheticEmptyAreaTap: _handleSyntheticEmptyAreaTap,
        onHoldStart:
            (
              VideoTouchGesture gesture, {
              required VideoTouchPoint localPos,
              required VideoTouchPoint globalPos,
              required VideoTouchSize surfaceSize,
            }) => _handleTouchHoldStart(controller, gesture, localPos),
        onHoldMove:
            (
              VideoTouchGesture gesture, {
              required double dxFromAnchor,
              required double dyFromAnchor,
              required VideoTouchPoint localPos,
              required VideoTouchPoint globalPos,
            }) => _handleTouchHoldMove(gesture, dxFromAnchor, localPos),
        onHoldEnd: (VideoTouchGesture gesture, {required bool cancelled}) =>
            _handleTouchHoldEnd(controller, gesture, cancelled: cancelled),
        createContinuousSession: (VideoTouchContinuousStart start) =>
            _createTouchContinuousSession(controller, start),
        onHapticFeedback: _triggerTouchHaptic,
      ),
    );
  }

  void _emitSeekFeedback({
    required bool forward,
    required String label,
    required VideoTouchTrigger trigger,
    required VideoTouchPoint localPos,
  }) {
    if (trigger == VideoTouchTrigger.doubleTap && _m3eChrome) {
      _doubleTapRipple.value = VideoM3eRippleEvent(
        forward: forward,
        label: label,
        origin: Offset(localPos.x, localPos.y),
        serial: (_doubleTapRipple.value?.serial ?? 0) + 1,
      );
      return;
    }
    if (!_touchGestureConfig.value.settings.osdFeedbackEnabled) return;
    _showOsd(
      label,
      icon: forward ? FushiIcons.fastForward : FushiIcons.fastRewind,
    );
  }

  void _executeTouchDiscreteAction(
    VideoPlayerController controller,
    VideoTouchGesture gesture, {
    required VideoTouchPoint localPos,
    required VideoTouchPoint globalPos,
  }) {
    _focusOwnership.reclaim(FocusReclaimCause.gesture);
    _pokeLockButton();
    if (_immersiveLocked.value &&
        gesture.trigger == VideoTouchTrigger.singleTap) {
      _maybeToggleImmersiveSubtitleReveal(Offset(globalPos.x, globalPos.y));
    }

    final bool osdEnabled =
        _touchGestureConfig.value.settings.osdFeedbackEnabled;
    final VideoTouchAction action = gesture.action;
    switch (action) {
      case VideoTouchAction.none:
      case VideoTouchAction.adjustVolume:
      case VideoTouchAction.adjustBrightness:
      case VideoTouchAction.scrubSeek:
      case VideoTouchAction.scrubSpeed:
      case VideoTouchAction.swipeToLookup:
      case VideoTouchAction.temporarySpeed:
      case VideoTouchAction.temporaryMute:
      case VideoTouchAction.temporaryPause:
      case VideoTouchAction.temporaryRevealSubtitle:
      case VideoTouchAction.temporaryRevealSecondarySubtitle:
        return;

      case VideoTouchAction.toggleControls:
        if (!_immersiveLocked.value) {
          _controlsCommandSignal.toggle();
        }
        return;

      case VideoTouchAction.switchGestureProfile:
        final VideoTouchSwitchProfileResult result = _touchGestureConfig.value
            .resolveSwitchProfileAction(gesture);
        if (!result.didSwitch) return;
        _touchGestureConfig.value = result.config;
        _queuePersistTouchGestures(result.config);
        if (result.config.settings.hapticFeedbackEnabled) {
          _triggerTouchHaptic();
        }
        if (result.config.settings.osdFeedbackEnabled &&
            result.switchedTo != null) {
          _showOsd(result.switchedTo!.name, icon: FushiIcons.touch);
        }
        return;

      case VideoTouchAction.seekBackward:
        final int sec = gesture.seekSecondsParam ?? _asbConfig.seekSeconds;
        unawaited(_seekRelative(-sec * 1000));
        _emitSeekFeedback(
          forward: false,
          label: '-${sec}s',
          trigger: gesture.trigger,
          localPos: localPos,
        );
        return;

      case VideoTouchAction.seekForward:
        final int sec = gesture.seekSecondsParam ?? _asbConfig.seekSeconds;
        unawaited(_seekRelative(sec * 1000));
        _emitSeekFeedback(
          forward: true,
          label: '+${sec}s',
          trigger: gesture.trigger,
          localPos: localPos,
        );
        return;

      case VideoTouchAction.previousSubtitle:
        unawaited(_skipCueAndPokeControls(forward: false));
        _emitSeekFeedback(
          forward: false,
          label: t.video_double_tap_prev_cue,
          trigger: gesture.trigger,
          localPos: localPos,
        );
        return;

      case VideoTouchAction.nextSubtitle:
        unawaited(_skipCueAndPokeControls(forward: true));
        _emitSeekFeedback(
          forward: true,
          label: t.video_double_tap_next_cue,
          trigger: gesture.trigger,
          localPos: localPos,
        );
        return;

      case VideoTouchAction.toggleOrientation:
        if (isMobilePlatform) {
          _toggleVideoScreenOrientation();
        }
        return;

      case VideoTouchAction.cycleVideoFitMode:
        final VideoFitMode next = switch (_videoFitMode) {
          VideoFitMode.contain => VideoFitMode.cover,
          VideoFitMode.cover => VideoFitMode.fill,
          VideoFitMode.fill => VideoFitMode.contain,
        };
        unawaited(_setVideoFitMode(next));
        if (osdEnabled) {
          final String label = switch (next) {
            VideoFitMode.cover => t.video_setting_picture_fit_cover_short,
            VideoFitMode.contain => t.video_setting_picture_fit_contain_short,
            VideoFitMode.fill => t.video_setting_picture_fit_fill_short,
          };
          _showOsd(label, icon: FushiIcons.fullscreen);
        }
        return;

      case VideoTouchAction.toggleDanmaku:
        unawaited(_setVideoDanmakuEnabled(!appModel.videoDanmakuEnabled));
        return;

      case VideoTouchAction.toggleLiveChat:
        _toggleLiveChat();
        return;

      case VideoTouchAction.openMineQueue:
        unawaited(_openVideoMineQueue());
        return;

      case VideoTouchAction.setSpeedPreset:
        final double speed = gesture.holdSpeedParam;
        unawaited(_setSpeed(speed));
        if (osdEnabled) {
          _showOsd('${speed}x', icon: FushiIcons.speed);
        }
        return;

      case VideoTouchAction.dismissDictionary:
        if (_hasVisiblePopup) {
          _dismissTopVisiblePopup();
        }
        return;

      case VideoTouchAction.back:
        _handleVideoEscapeAction();
        return;

      case VideoTouchAction.togglePlayPause:
      case VideoTouchAction.play:
      case VideoTouchAction.pause:
      case VideoTouchAction.longSeekBackward:
      case VideoTouchAction.longSeekForward:
      case VideoTouchAction.previousFrame:
      case VideoTouchAction.nextFrame:
      case VideoTouchAction.speedUp:
      case VideoTouchAction.speedDown:
      case VideoTouchAction.resetSpeed:
      case VideoTouchAction.toggleCustomSpeed:
      case VideoTouchAction.replayCurrentSubtitle:
      case VideoTouchAction.replayPreviousSubtitle:
      case VideoTouchAction.copyCurrentSubtitle:
      case VideoTouchAction.copyCurrentSecondarySubtitle:
      case VideoTouchAction.toggleLoopCurrentSubtitle:
      case VideoTouchAction.replayCueThenPause:
      case VideoTouchAction.toggleAutoPauseAtCueEnd:
      case VideoTouchAction.toggleAbLoop:
      case VideoTouchAction.previousChapter:
      case VideoTouchAction.nextChapter:
      case VideoTouchAction.toggleChapterList:
      case VideoTouchAction.toggleSubtitleList:
      case VideoTouchAction.searchSubtitleList:
      case VideoTouchAction.toggleSubtitleBlur:
      case VideoTouchAction.cycleSubtitleObscure:
      case VideoTouchAction.toggleSubtitleHide:
      case VideoTouchAction.cycleSecondarySubtitleObscure:
      case VideoTouchAction.toggleSecondarySubtitleHide:
      case VideoTouchAction.openSubtitleAlign:
      case VideoTouchAction.subtitleDelayIncrease:
      case VideoTouchAction.subtitleDelayDecrease:
      case VideoTouchAction.alignSubtitleToPrev:
      case VideoTouchAction.alignSubtitleToNext:
      case VideoTouchAction.volumeUp:
      case VideoTouchAction.volumeDown:
      case VideoTouchAction.toggleMute:
      case VideoTouchAction.toggleFullscreen:
      case VideoTouchAction.toggleMiniWindow:
      case VideoTouchAction.toggleMiniChrome:
      case VideoTouchAction.screenshot:
      case VideoTouchAction.screenshotSubtitled:
      case VideoTouchAction.ocrFrame:
      case VideoTouchAction.toggleShaderCompare:
      case VideoTouchAction.toggleImmersiveLock:
      case VideoTouchAction.toggleFavoriteSentence:
      case VideoTouchAction.enterCaret:
      case VideoTouchAction.openStatistics:
      case VideoTouchAction.toggleStudyClock:
      case VideoTouchAction.toggleEpisodeList:
      case VideoTouchAction.previousEpisode:
      case VideoTouchAction.nextEpisode:
      case VideoTouchAction.openSubtitleTrack:
      case VideoTouchAction.openAudioTrack:
      case VideoTouchAction.openSettings:
        final ShortcutAction? shortcut = action.shortcutAction;
        if (shortcut == null) return;
        videoActionCallbacks(
          _buildVideoShortcutActions(controller),
        )[shortcut]?.call();
        return;
    }
  }

  // ── Hold & Release sessions ───────────────────────────────────────────────

  void _handleTouchHoldStart(
    VideoPlayerController controller,
    VideoTouchGesture gesture,
    VideoTouchPoint localPos,
  ) {
    final bool osdEnabled =
        _touchGestureConfig.value.settings.osdFeedbackEnabled;
    switch (gesture.action) {
      case VideoTouchAction.temporarySpeed:
        if (_holdSpeedActive || _longPressPreviousSpeed != null) return;
        _longPressPreviousSpeed = _playbackSpeed;
        final double speed = gesture.holdSpeedParam;
        _touchHoldBaseSpeed = speed;
        _touchHoldModulatesSpeed = gesture.dragModulatesSpeedParam;
        unawaited(_setSpeed(speed, persist: false, rebuild: false));
        _longPressSpeedBadge.value = (
          position: Offset(localPos.x, localPos.y),
          speed: speed,
        );
        return;

      case VideoTouchAction.temporaryMute:
        if (controller.muted) return;
        _touchHoldAppliedMute = true;
        unawaited(
          controller.toggleMute().then((_) {
            if (mounted) _syncVolumeDisplay(0.0);
          }),
        );
        if (osdEnabled) {
          _showOsd(
            t.shortcut_action_video_toggle_mute,
            icon: FushiIcons.volumeOff,
          );
        }
        return;

      case VideoTouchAction.temporaryPause:
        if (!controller.isPlaying) return;
        _touchHoldAppliedPause = true;
        unawaited(controller.pause());
        if (osdEnabled) {
          _showOsd(t.video_control_play_pause, icon: FushiIcons.pause);
        }
        return;

      case VideoTouchAction.temporaryRevealSubtitle:
        _subtitleRevealHandle.setMainHoldReveal(true);
        return;

      case VideoTouchAction.temporaryRevealSecondarySubtitle:
        _subtitleRevealHandle.setSecondaryHoldReveal(true);
        return;

      default:
        return;
    }
  }

  void _handleTouchHoldMove(
    VideoTouchGesture gesture,
    double dxFromAnchor,
    VideoTouchPoint localPos,
  ) {
    if (gesture.action != VideoTouchAction.temporarySpeed) return;
    final double? base = _touchHoldBaseSpeed;
    if (base == null) return;
    final double targetSpeed = _touchHoldModulatesSpeed
        ? VideoTouchGestureEngine.modulatedHoldSpeedFor(base, dxFromAnchor)
        : base;
    _longPressSpeedBadge.value = (
      position: Offset(localPos.x, localPos.y),
      speed: targetSpeed,
    );
    if ((targetSpeed - _playbackSpeed).abs() < 0.001) return;
    unawaited(_setSpeed(targetSpeed, persist: false, rebuild: false));
  }

  void _handleTouchHoldEnd(
    VideoPlayerController controller,
    VideoTouchGesture gesture, {
    required bool cancelled,
  }) {
    switch (gesture.action) {
      case VideoTouchAction.temporarySpeed:
        if (_holdSpeedActive) {
          _touchHoldBaseSpeed = null;
          if (mounted) _longPressSpeedBadge.value = null;
          return;
        }
        final double? previous = _longPressPreviousSpeed;
        _longPressPreviousSpeed = null;
        _touchHoldBaseSpeed = null;
        if (mounted) _longPressSpeedBadge.value = null;
        if (previous != null) {
          unawaited(_setSpeed(previous, persist: false, rebuild: mounted));
        }
        return;

      case VideoTouchAction.temporaryMute:
        if (!_touchHoldAppliedMute) return;
        _touchHoldAppliedMute = false;
        if (controller.muted) {
          unawaited(
            controller.toggleMute().then((double next) {
              if (mounted) _syncVolumeDisplay(next);
            }),
          );
        }
        return;

      case VideoTouchAction.temporaryPause:
        if (!_touchHoldAppliedPause) return;
        _touchHoldAppliedPause = false;
        if (!controller.isPlaying && (!_hasVisiblePopup || cancelled)) {
          unawaited(controller.play());
        }
        return;

      case VideoTouchAction.temporaryRevealSubtitle:
        _subtitleRevealHandle.setMainHoldReveal(false);
        return;

      case VideoTouchAction.temporaryRevealSecondarySubtitle:
        _subtitleRevealHandle.setSecondaryHoldReveal(false);
        return;

      default:
        return;
    }
  }

  // ── Phase G3: live full-screen area editor overlay ────────────────────────

  Future<VideoTouchAreaEditorResult?> _openTouchGestureAreaEditor(
    VideoTouchAreaEditorRequest request,
  ) {
    final _VideoTouchEditorSession? existing = _touchGestureEditorSession.value;
    if (existing != null) {
      existing.completer.complete(null);
    }
    final VideoPlayerController? controller = _controller;
    final bool wasPlaying = controller?.isPlaying ?? false;

    // Keep `_videoSidePanel` mounted via `Offstage` (see side_panel.part.dart)
    // so VideoTouchGestureManager stays alive to receive the editor result
    // (including unsaved draft creation flows).
    _markControlsVisible(false);
    if (wasPlaying && controller != null) {
      unawaited(controller.pause());
    }

    final Completer<VideoTouchAreaEditorResult?> completer =
        Completer<VideoTouchAreaEditorResult?>();
    _touchGestureEditorSession.value = _VideoTouchEditorSession(
      request: request,
      completer: completer,
      resumePlaybackOnExit: wasPlaying,
    );
    return completer.future;
  }

  void _closeTouchGestureAreaEditor(VideoTouchAreaEditorResult? result) {
    final _VideoTouchEditorSession? session = _touchGestureEditorSession.value;
    if (session == null) return;
    _touchGestureEditorSession.value = null;

    if (session.resumePlaybackOnExit && _controller != null) {
      unawaited(_controller!.play());
    }
    if (mounted) {
      _focusOwnership.reclaim(FocusReclaimCause.overlayClosed);
    }
    if (!session.completer.isCompleted) {
      session.completer.complete(result);
    }
  }

  Widget _buildTouchGestureEditorOverlay({bool splitPortrait = false}) {
    return Positioned.fill(
      child: ValueListenableBuilder<_VideoTouchEditorSession?>(
        valueListenable: _touchGestureEditorSession,
        builder: (BuildContext context, _VideoTouchEditorSession? session, _) {
          if (session == null) return const SizedBox.shrink();
          final Size size = MediaQuery.sizeOf(context);
          final Rect? splitRect = splitPortrait && _portraitVideoBottom > 0
              ? Rect.fromLTWH(0, 0, size.width, _portraitVideoBottom)
              : null;
          return VideoTouchGestureAreaEditor(
            config: session.request.config,
            profileId: session.request.profileId,
            orientation: session.request.orientation,
            gesture: session.request.gesture,
            scope: session.request.scope,
            platform: session.request.platform,
            subtitleStyle: session.request.subtitleStyle,
            liveVideoOverlay: true,
            liveVideoRect: splitRect,
            onCancel: () => _closeTouchGestureAreaEditor(null),
            onSave: (VideoTouchAreaEditorResult res) =>
                _closeTouchGestureAreaEditor(res),
          );
        },
      ),
    );
  }

  // ── Continuous 2-axis sessions ────────────────────────────────────────────

  VideoTouchContinuousSession? _createTouchContinuousSession(
    VideoPlayerController controller,
    VideoTouchContinuousStart start,
  ) {
    switch (start.action) {
      case VideoTouchAction.scrubSeek:
        final Object? rawSens = start.params[VideoTouchParamKeys.sensitivity];
        final VideoSeekSensitivity sensitivity = rawSens is String
            ? VideoSeekSensitivity.fromName(rawSens)
            : _asbConfig.dragSeekSensitivity;
        final Object? rawSpanSec = start.params[VideoTouchParamKeys.seconds];
        final Duration? customSpan = rawSpanSec is num && rawSpanSec.isFinite
            ? Duration(seconds: rawSpanSec.round().clamp(15, 600))
            : null;
        return _ScrubSeekContinuousSession(
          controller: controller,
          previewNotifier: _touchSeekPreviewDelta,
          sensitivity: sensitivity,
          fullWidthSpanOverride: customSpan,
        );

      case VideoTouchAction.adjustVolume:
        final Object? rawSens = start.params[VideoTouchParamKeys.sensitivity];
        final double multiplier = rawSens is num && rawSens.isFinite
            ? rawSens.toDouble().clamp(0.2, 3.0)
            : 1.0;
        final bool invert =
            start.params[VideoTouchParamKeys.invertDirection] == true;
        return _VolumeContinuousSession(
          startVolume: _volumeDisplay.value,
          maxVolume: _maxVideoVolume,
          sensitivityPx:
              _VideoFushiPageState._videoVerticalGestureSensitivity /
              multiplier,
          invertDirection: invert,
          onApply: (double vol) {
            if (!mounted) return;
            _syncVolumeDisplay(vol);
            _showVolumeOsd(vol);
            unawaited(controller.setVolume(vol));
          },
          onCommit: (double vol) {
            _playbackVolume = vol;
            _queuePersistVideoVolume(vol);
          },
          onRevert: (double vol) {
            if (mounted) _syncVolumeDisplay(vol);
            unawaited(controller.setVolume(vol));
          },
        );

      case VideoTouchAction.adjustBrightness:
        if (!_brightness.canControl) return null;
        final Object? rawSens = start.params[VideoTouchParamKeys.sensitivity];
        final double multiplier = rawSens is num && rawSens.isFinite
            ? rawSens.toDouble().clamp(0.2, 3.0)
            : 1.0;
        final bool invert =
            start.params[VideoTouchParamKeys.invertDirection] == true;
        final bool startedInAuto = _screenBrightnessIsAuto;
        final double startLevel = startedInAuto
            ? (_autoSystemBrightness ?? _enterBrightness ?? 0.5)
            : (_currentScreenBrightness ?? _enterBrightness ?? 0.5);
        return VideoTouchBrightnessSession(
          startBrightness: startLevel,
          startedInAuto: startedInAuto,
          sensitivityPx:
              _VideoFushiPageState._videoVerticalGestureSensitivity /
              multiplier,
          enterAutoThresholdDp:
              VideoTouchBrightnessSession.enterAutoThresholdDpFor(multiplier),
          exitAutoHysteresisDp:
              VideoTouchBrightnessSession.exitAutoHysteresisDpFor(multiplier),
          invertDirection: invert,
          onManualChanged: (double level) {
            _screenBrightnessIsAuto = false;
            _currentScreenBrightness = level;
            if (mounted) _showBrightnessOsd(level * 100.0);
            unawaited(_brightness.setBrightness(level));
          },
          onEnterAuto: () {
            _screenBrightnessIsAuto = true;
            _currentScreenBrightness = null;
            if (mounted) _showBrightnessAutoOsd();
            unawaited(_applyBrightnessAuto());
          },
          onKeepHudAlive: (bool isAuto, double level) {
            if (!mounted) return;
            if (isAuto) {
              _showBrightnessAutoOsd();
            } else {
              _showBrightnessOsd(level * 100.0);
            }
          },
          onBoundaryHaptic: () {
            if (_touchGestureConfig.value.settings.hapticFeedbackEnabled) {
              _triggerTouchHaptic();
            }
          },
          onCommit: (bool endedInAuto, double lastManualLevel) {
            if (endedInAuto) {
              unawaited(_refreshAutoSystemBrightness());
            }
          },
          onRevertManual: (double level) {
            _screenBrightnessIsAuto = false;
            _currentScreenBrightness = level;
            _hideLevelHud();
            unawaited(_brightness.setBrightness(level));
          },
          onRevertAuto: () {
            _screenBrightnessIsAuto = true;
            _currentScreenBrightness = null;
            _hideLevelHud();
            unawaited(_applyBrightnessAuto());
          },
        );

      case VideoTouchAction.scrubSpeed:
        final Object? rawSens = start.params[VideoTouchParamKeys.sensitivity];
        final double multiplier = rawSens is num && rawSens.isFinite
            ? rawSens.toDouble().clamp(0.2, 3.0)
            : 1.0;
        return _SpeedContinuousSession(
          startSpeed: _playbackSpeed,
          multiplier: multiplier,
          onPreview: (Offset pos, double speed) {
            if (mounted) {
              _longPressSpeedBadge.value = (position: pos, speed: speed);
            }
            if ((speed - _playbackSpeed).abs() >= 0.001) {
              unawaited(_setSpeed(speed, persist: false, rebuild: false));
            }
          },
          onCommit: (double speed) {
            if (mounted) _longPressSpeedBadge.value = null;
            unawaited(_setSpeed(speed, persist: true, rebuild: mounted));
          },
          onRevert: (double speed) {
            if (mounted) _longPressSpeedBadge.value = null;
            unawaited(_setSpeed(speed, persist: false, rebuild: false));
          },
        );

      case VideoTouchAction.swipeToLookup:
        return _createSwipeToLookupSession(controller, start);

      default:
        return null;
    }
  }

  VideoTouchContinuousSession? _createSwipeToLookupSession(
    VideoPlayerController controller,
    VideoTouchContinuousStart start,
  ) {
    if (!_immersiveAllowsLookup) return null;
    final bool mainObscured =
        appModel.videoSubtitleObscureMode != VideoSubtitleObscureMode.none;
    if (mainObscured && !appModel.videoSubtitleObscureReveal) return null;

    final bool usePrimary = controller.cues.isNotEmpty;
    final List<AudioCue> stream = usePrimary
        ? controller.cues
        : controller.secondaryCues;
    final VideoSwipeLookupSettings settings =
        VideoSwipeLookupSettings.fromParams(start.params);
    final bool osdEnabled =
        _touchGestureConfig.value.settings.osdFeedbackEnabled;
    if (stream.isEmpty) {
      if (osdEnabled) {
        _showOsd(
          t.video_touch_swipe_lookup_no_subtitles,
          icon: FushiIcons.subtitlesOff,
        );
      }
      return null;
    }

    final List<SwipeLookupCueMeta> meta = <SwipeLookupCueMeta>[
      for (final AudioCue cue in stream)
        SwipeLookupCueMeta(
          startMs: cue.startMs,
          endMs: cue.endMs,
          hasLookupableText: hasSwipeLookupableText(cue.text),
        ),
    ];
    final int delayMs = usePrimary
        ? controller.delayMs
        : controller.effectiveSecondaryDelayMs;
    final int effectivePosMs = effectiveSubtitlePositionMs(
      controller.subtitleClockMs ?? controller.positionMs ?? 0,
      delayMs,
    );
    final bool forward =
        (settings.invertDirection
            ? -start.initialDeltaPrimary
            : start.initialDeltaPrimary) >=
        0.0;
    final int? initialCueIndex = resolveInitialSwipeLookupCueIndex(
      cues: meta,
      effectivePositionMs: effectivePosMs,
      forward: forward,
    );
    if (initialCueIndex == null) {
      if (osdEnabled) {
        _showOsd(
          t.video_touch_swipe_lookup_no_subtitles,
          icon: FushiIcons.subtitlesOff,
        );
      }
      return null;
    }

    final bool wasActiveAtPos =
        meta[initialCueIndex].startMs <= effectivePosMs &&
        effectivePosMs < meta[initialCueIndex].endMs;

    return _SwipeToLookupContinuousSession(
      controller: controller,
      cues: stream,
      cueMeta: meta,
      usePrimaryStream: usePrimary,
      initialCueIndex: initialCueIndex,
      fromSilence: !wasActiveAtPos,
      settings: settings,
      overlayNotifier: _swipeLookupOverlay,
      globalHapticEnabled: () =>
          _touchGestureConfig.value.settings.hapticFeedbackEnabled,
      onHoldReveal: mainObscured && appModel.videoSubtitleObscureReveal
          ? (bool revealed) => _subtitleRevealHandle.setMainHoldReveal(revealed)
          : null,
      resolveWordAnchorRect: (AudioCue cue, SwipeLookupToken token) {
        final Rect? overlayRect = _subtitleHitTester.wordAnchorRectFor(
          cue: cue,
          sentence: cue.text,
          graphemeStart: token.graphemeStart,
          graphemeEnd: token.graphemeEnd,
        );
        if (overlayRect != null && !overlayRect.isEmpty) return overlayRect;
        final BuildContext? portraitCtx = _portraitCurrentCueKey.currentContext;
        if (portraitCtx != null && portraitCtx.mounted) {
          final RenderObject? ro = portraitCtx.findRenderObject();
          if (ro is RenderBox && ro.hasSize && ro.attached) {
            return ro.localToGlobal(Offset.zero) & ro.size;
          }
        }
        return null;
      },
      onCommitLookup:
          ({
            required AudioCue cue,
            required SwipeLookupToken token,
            required Rect anchorRect,
            required bool pausedBySession,
          }) {
            if (!mounted) return;
            if (pausedBySession && !lookupOwnerRouteCovered) {
              _pausedForLookup = true;
            }
            unawaited(
              _handleSubtitleLookupTap(
                cue.text,
                token.graphemeStart,
                anchorRect,
                cue,
              ),
            );
          },
    );
  }
}

class _ScrubSeekContinuousSession implements VideoTouchContinuousSession {
  _ScrubSeekContinuousSession({
    required this.controller,
    required this.previewNotifier,
    required this.sensitivity,
    this.fullWidthSpanOverride,
  });

  final VideoPlayerController controller;
  final ValueNotifier<Duration?> previewNotifier;
  final VideoSeekSensitivity sensitivity;
  final Duration? fullWidthSpanOverride;

  int _baseMs = 0;
  int _durationMs = 0;
  Duration _lastDelta = Duration.zero;

  @override
  void onStart(VideoTouchContinuousStart event) {
    _baseMs = controller.captureRelativeSeekBaseMs() ?? 0;
    _durationMs = controller.durationMs ?? 0;
    _lastDelta = Duration.zero;
    previewNotifier.value = Duration.zero;
  }

  @override
  void onUpdate(VideoTouchContinuousUpdate event) {
    final Duration delta = VideoHorizontalSeekGesture.resolveDelta(
      dragDx: event.cumulativePrimary,
      surfaceWidth: event.surfaceSize.width,
      duration: Duration(milliseconds: _durationMs),
      position: Duration(milliseconds: _baseMs),
      sensitivity: sensitivity,
      fullWidthSpanOverride: fullWidthSpanOverride,
    );
    _lastDelta = delta;
    previewNotifier.value = delta;
  }

  @override
  void onEnd(VideoTouchContinuousEnd event) {
    if (_lastDelta != Duration.zero && _durationMs > 0) {
      final int targetMs = (_baseMs + _lastDelta.inMilliseconds).clamp(
        0,
        _durationMs,
      );
      controller.notifyExternalSeek(targetMs);
      final Future<void> seek = controller.seekMs(targetMs);
      controller.noteExternalSeekDispatched(seek);
    }
    previewNotifier.value = null;
  }

  @override
  void onCancel() {
    _lastDelta = Duration.zero;
    previewNotifier.value = null;
  }
}

class _VolumeContinuousSession implements VideoTouchContinuousSession {
  _VolumeContinuousSession({
    required this.startVolume,
    required this.maxVolume,
    required this.sensitivityPx,
    this.invertDirection = false,
    required this.onApply,
    required this.onCommit,
    required this.onRevert,
  });

  final double startVolume;
  final double maxVolume;
  final double sensitivityPx;
  final bool invertDirection;
  final ValueChanged<double> onApply;
  final ValueChanged<double> onCommit;
  final ValueChanged<double> onRevert;

  VideoTouchAxis _axis = VideoTouchAxis.vertical;
  late double _lastVolume = startVolume;

  @override
  void onStart(VideoTouchContinuousStart event) {
    _axis = event.axis;
    _lastVolume = startVolume;
  }

  @override
  void onUpdate(VideoTouchContinuousUpdate event) {
    final double baseSign = _axis == VideoTouchAxis.vertical ? -1.0 : 1.0;
    final double sign = invertDirection ? -baseSign : baseSign;
    final double next =
        (startVolume +
                sign * (event.cumulativePrimary / sensitivityPx) * maxVolume)
            .clamp(0.0, maxVolume)
            .toDouble();
    _lastVolume = next;
    onApply(next);
  }

  @override
  void onEnd(VideoTouchContinuousEnd event) {
    onCommit(_lastVolume);
  }

  @override
  void onCancel() {
    onRevert(startVolume);
  }
}

class _SpeedContinuousSession implements VideoTouchContinuousSession {
  _SpeedContinuousSession({
    required this.startSpeed,
    required this.multiplier,
    required this.onPreview,
    required this.onCommit,
    required this.onRevert,
  });

  final double startSpeed;
  final double multiplier;
  final void Function(Offset pos, double speed) onPreview;
  final ValueChanged<double> onCommit;
  final ValueChanged<double> onRevert;

  VideoTouchAxis _axis = VideoTouchAxis.horizontal;
  late double _lastSpeed = startSpeed;

  @override
  void onStart(VideoTouchContinuousStart event) {
    _axis = event.axis;
    _lastSpeed = startSpeed;
    onPreview(Offset(event.localPos.x, event.localPos.y), startSpeed);
  }

  @override
  void onUpdate(VideoTouchContinuousUpdate event) {
    final double sign = _axis == VideoTouchAxis.vertical ? -1.0 : 1.0;
    final double next = VideoTouchGestureEngine.modulatedHoldSpeedFor(
      startSpeed,
      sign * event.cumulativePrimary * multiplier,
    );
    _lastSpeed = next;
    onPreview(Offset(event.localPos.x, event.localPos.y), next);
  }

  @override
  void onEnd(VideoTouchContinuousEnd event) {
    onCommit(_lastSpeed);
  }

  @override
  void onCancel() {
    onRevert(startSpeed);
  }
}

class _VideoTouchEditorSession {
  const _VideoTouchEditorSession({
    required this.request,
    required this.completer,
    required this.resumePlaybackOnExit,
  });

  final VideoTouchAreaEditorRequest request;
  final Completer<VideoTouchAreaEditorResult?> completer;
  final bool resumePlaybackOnExit;
}

class _SwipeToLookupContinuousSession implements VideoTouchContinuousSession {
  _SwipeToLookupContinuousSession({
    required this.controller,
    required this.cues,
    required this.cueMeta,
    required this.usePrimaryStream,
    required this.initialCueIndex,
    required this.fromSilence,
    required this.settings,
    required this.overlayNotifier,
    required this.globalHapticEnabled,
    required this.onHoldReveal,
    required this.resolveWordAnchorRect,
    required this.onCommitLookup,
  }) : _physics = VideoSwipeLookupPhysics(settings: settings),
       _snapshotCueIndex = initialCueIndex;

  final VideoPlayerController controller;
  final List<AudioCue> cues;
  final List<SwipeLookupCueMeta> cueMeta;
  final bool usePrimaryStream;
  final int initialCueIndex;
  final bool fromSilence;
  final VideoSwipeLookupSettings settings;
  final ValueNotifier<VideoSwipeLookupOverlayState?> overlayNotifier;
  final bool Function() globalHapticEnabled;
  final ValueChanged<bool>? onHoldReveal;
  final Rect? Function(AudioCue cue, SwipeLookupToken token)
  resolveWordAnchorRect;
  final void Function({
    required AudioCue cue,
    required SwipeLookupToken token,
    required Rect anchorRect,
    required bool pausedBySession,
  })
  onCommitLookup;

  final VideoSwipeLookupPhysics _physics;
  int _snapshotCueIndex;
  int _peekCueOffset = 0;
  List<SwipeLookupToken> _tokens = const <SwipeLookupToken>[];
  bool _pausedBySession = false;
  bool _revealedForSession = false;
  bool _active = false;
  bool _currentFromSilence = false;

  void _emitState({
    bool isCancelling = false,
    double cancelProgress = 0.0,
    int edgeDirection = 0,
    double edgeTension = 0.0,
  }) {
    if (_tokens.isEmpty ||
        _snapshotCueIndex < 0 ||
        _snapshotCueIndex >= cues.length) {
      return;
    }
    final int idx = _physics.currentIndex.clamp(0, _tokens.length - 1);
    final SwipeLookupToken token = _tokens[idx];
    overlayNotifier.value = VideoSwipeLookupOverlayState(
      cue: cues[_snapshotCueIndex],
      sentence: cues[_snapshotCueIndex].text,
      graphemeStart: token.graphemeStart,
      graphemeEnd: token.graphemeEnd,
      tokenIndex: idx,
      tokenCount: _tokens.length,
      style: settings.highlightStyle,
      color: settings.highlightColor,
      customColorArgb: settings.highlightCustomColorArgb,
      isCancelling: isCancelling,
      cancelProgress: cancelProgress,
      edgeDirection: edgeDirection,
      edgeTension: edgeTension,
      fromSilence: _currentFromSilence,
      peekCueOffset: _peekCueOffset,
      showPeekOffsetBadge: settings.showPeekOffsetBadge,
      showEdgeIndicator: settings.showEdgeIndicator,
      showCancelPill: settings.showCancelPill,
    );
  }

  void _hapticWord() {
    if (!isMobilePlatform || !globalHapticEnabled() || !settings.hapticOnWord) {
      return;
    }
    unawaited(HapticFeedback.selectionClick());
  }

  void _hapticEdge() {
    if (!isMobilePlatform ||
        !globalHapticEnabled() ||
        !settings.hapticOnEdgeAndCancel) {
      return;
    }
    unawaited(HapticFeedback.mediumImpact());
  }

  void _hapticCancel({required bool entered}) {
    if (!isMobilePlatform ||
        !globalHapticEnabled() ||
        !settings.hapticOnEdgeAndCancel) {
      return;
    }
    unawaited(
      entered ? HapticFeedback.lightImpact() : HapticFeedback.selectionClick(),
    );
  }

  void _cleanupOverlayAndReveal() {
    overlayNotifier.value = null;
    if (_revealedForSession) {
      _revealedForSession = false;
      onHoldReveal?.call(false);
    }
  }

  @override
  void onStart(VideoTouchContinuousStart event) {
    _currentFromSilence = fromSilence;
    _peekCueOffset = 0;
    _tokens = buildSwipeLookupTokens(cues[_snapshotCueIndex].text);
    if (_tokens.isEmpty) {
      _active = false;
      return;
    }
    _active = true;
    if (settings.autoPauseOnStart && controller.isPlaying) {
      _pausedBySession = true;
      unawaited(controller.pause());
    }
    if (onHoldReveal != null) {
      _revealedForSession = true;
      onHoldReveal!(true);
    }
    _physics.start(
      tokenCount: _tokens.length,
      initialDeltaPrimary: event.initialDeltaPrimary,
      timestamp: event.timestamp,
    );
    _emitState();
    _hapticWord();
  }

  @override
  void onUpdate(VideoTouchContinuousUpdate event) {
    if (!_active || _tokens.isEmpty) return;

    // Blindagem #2: neighbor availability is ALWAYS resolved from the frozen
    // snapshotCueIndex, never from live playback position.
    final int? prevCueIdx = prevLookupableCueIndex(cueMeta, _snapshotCueIndex);
    final int? nextCueIdx = nextLookupableCueIndex(cueMeta, _snapshotCueIndex);

    final VideoSwipeLookupStepResult step = _physics.update(
      deltaPrimary: event.deltaPrimary,
      velocityPrimary: event.velocityPrimary,
      cumulativePerpendicular: event.cumulativePerpendicular,
      timestamp: event.timestamp,
      hasPrevCue: prevCueIdx != null,
      hasNextCue: nextCueIdx != null,
    );

    if (step.cancelEntered) {
      _hapticCancel(entered: true);
    } else if (step.cancelExited) {
      _hapticCancel(entered: false);
    }

    final SwipeLookupEdgeTransition? transition =
        resolveSwipeLookupEdgeTransition(
          cues: cueMeta,
          snapshotIndex: _snapshotCueIndex,
          edgeJumpDirection: step.edgeJumpDirection,
          edgeNavigationMode: settings.edgeNavigationMode,
          usePrimaryStream: usePrimaryStream,
        );
    if (transition != null) {
      final List<SwipeLookupToken> nextTokens = buildSwipeLookupTokens(
        cues[transition.targetCueIndex].text,
      );
      if (nextTokens.isNotEmpty) {
        _snapshotCueIndex = transition.targetCueIndex;
        _tokens = nextTokens;
        _currentFromSilence = false;
        _physics.onCueSwitched(
          newTokenCount: nextTokens.length,
          enterFromEnd: transition.enterFromEnd,
        );
        // Seek only when edge navigation mode is `seek` on the primary stream.
        // In `peek` mode (or secondary-stream fallback), switch ONLY the frozen
        // snapshot and track the relative peek offset without seeking the video.
        if (transition.shouldSkipToCue) {
          _peekCueOffset = 0;
          unawaited(controller.skipToCue(cues[transition.targetCueIndex]));
        } else {
          _peekCueOffset = _snapshotCueIndex == initialCueIndex
              ? 0
              : _peekCueOffset + step.edgeJumpDirection;
        }
        _hapticEdge();
        _emitState(
          isCancelling: step.isCancelling,
          cancelProgress: step.cancelProgress,
        );
        return;
      }
    }

    if (step.wordChanged) {
      _hapticWord();
    }
    _emitState(
      isCancelling: step.isCancelling,
      cancelProgress: step.cancelProgress,
      edgeDirection: step.edgeDirection,
      edgeTension: step.edgeTension,
    );
  }

  @override
  void onEnd(VideoTouchContinuousEnd event) {
    if (!_active) {
      _cleanupOverlayAndReveal();
      return;
    }
    _active = false;
    final bool cancelled = _physics.isCancelling || _tokens.isEmpty;
    if (cancelled) {
      _cleanupOverlayAndReveal();
      if (_pausedBySession) {
        _pausedBySession = false;
        unawaited(controller.resumePlayback());
      }
      return;
    }

    final AudioCue cue = cues[_snapshotCueIndex];
    final SwipeLookupToken token =
        _tokens[_physics.currentIndex.clamp(0, _tokens.length - 1)];
    final Rect anchorRect =
        resolveWordAnchorRect(cue, token) ??
        Rect.fromCenter(
          center: Offset(event.globalPos.x, event.globalPos.y),
          width: 24,
          height: 24,
        );
    final bool pausedBySession = _pausedBySession;
    _pausedBySession = false;
    _cleanupOverlayAndReveal();
    onCommitLookup(
      cue: cue,
      token: token,
      anchorRect: anchorRect,
      pausedBySession: pausedBySession,
    );
  }

  @override
  void onCancel() {
    _active = false;
    _cleanupOverlayAndReveal();
    if (_pausedBySession) {
      _pausedBySession = false;
      unawaited(controller.resumePlayback());
    }
  }
}

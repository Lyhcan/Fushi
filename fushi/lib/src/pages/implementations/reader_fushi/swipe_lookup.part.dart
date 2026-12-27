part of '../reader_fushi_page.dart';

/// Phase R4a: 120 Hz Swipe-to-Lookup runtime wiring for EPUB (`paginated`,
/// `continuous`, `vn`), synchronized Audiobook (single/multi-file), and Lyrics
/// mode (`fushi_lyrics_webview`).
extension _ReaderSwipeLookup on _ReaderFushiPageState {
  bool get _swipeLookupOverlayNeedsStaticLayer =>
      _readerSwipeLookupOverlay.value?.needsStaticLayer ?? false;

  /// Unified `PopupBodyStaticLayerGate` sync covering both the standard Reader
  /// gesture OSD and the Swipe-to-Lookup floating mini-strip / HUD.
  ///
  /// Stays `false` when Swipe-to-Lookup highlights purely inside the WebView
  /// with zero Flutter chrome painted on top (true 120 Hz without `ImageReader`
  /// recomposition).
  void _syncGestureOsdStaticLayer() {
    final bool active =
        _readerTouchOsd.value != null || _swipeLookupOverlayNeedsStaticLayer;
    setPopupBodyGestureOsdStaticLayer(active);
  }

  /// Clears any active or pinned Swipe-to-Lookup overlay state, resets
  /// horizontal popup override, optionally clears the JS pool/CSS highlight,
  /// and releases `PopupBodyStaticLayerGate`.
  void _clearReaderSwipeLookupOverlay({bool clearJs = true}) {
    _readerSwipeLookupWordRect = null;
    _popupForceHorizontalAnchor = false;
    if (_readerSwipeLookupOverlay.value != null) {
      _readerSwipeLookupOverlay.value = null;
    }
    if (clearJs) {
      unawaited(_clearSwipeLookupJs());
    }
    _syncGestureOsdStaticLayer();
  }

  Future<void> _clearSwipeLookupJs({bool preserveLyricsNoSweep = false}) async {
    final InAppWebViewController? surface = _surfaceController;
    if (surface == null) return;
    try {
      await surface.evaluateJavascript(
        source: ReaderSwipeLookupScripts.clearInvocation(
          preserveLyricsNoSweep: preserveLyricsNoSweep,
        ),
      );
    } catch (e, stack) {
      ErrorLogService.instance.log('ReaderFushi.swipeLookup.clear', e, stack);
    }
  }

  Widget _buildReaderSwipeLookupOverlay() {
    return Positioned.fill(
      child: ReaderSwipeLookupOverlay(
        stateListenable: _readerSwipeLookupOverlay,
        topChromeInset: _topChromeInset,
        bottomReserve: math.max(_reservedTrackpadBand, _statusFooterBand),
        onActiveWordRectChanged: (Rect? rect) {
          _readerSwipeLookupWordRect = rect;
        },
      ),
    );
  }

  /// Populates matchable/study ranges and section index from an audio cue
  /// fragment so cross-chapter favorites, sentence mining audio, and Anki
  /// links stay anchored to the cue's true chapter.
  void _cacheAudioFragmentRanges(AudioCue cue, String selectedText) {
    _cachedSelectionRange = null;
    _cachedSentenceRange = null;
    _cachedSelectionSectionIndex = null;
    final SubtitleRematchFragment? frag = SubtitleRematchCodec.tryDecode(
      cue.textFragmentId,
    );
    if (frag == null) return;
    final int length = math.max(0, frag.normCharEnd - frag.normCharStart);
    _cachedMatchableSelectionRange = (
      offset: frag.normCharStart,
      length: length,
      text: selectedText,
    );
    _cachedMatchableSentenceRange = (
      offset: frag.normCharStart,
      length: length,
    );
    final ({int offset, int length})? studyRange = _studyRangeForAudioFragment(
      frag,
    );
    _cachedSelectionRange = studyRange == null
        ? null
        : (
            offset: studyRange.offset,
            length: studyRange.length,
            text: selectedText,
          );
    _cachedSentenceRange = studyRange;
    _cachedSelectionSectionIndex = frag.sectionIndex;
  }

  /// Neighboring sentence context (`-N/+N`) for cue-based / cross-chapter /
  /// floating mini-strip EPUB lookups using the whole-book cue timeline.
  int _setAudioCueSentenceContextToDraft(int prevCount, int nextCount) {
    final AudioCue? anchor = _lookupCue;
    final AudiobookPlayerController? ctrl = _audiobookController;
    final List<AudioCue> bookCues =
        ctrl?.allBookCuesSnapshot ?? const <AudioCue>[];
    final int anchorIndex = anchor == null ? -1 : bookCues.indexOf(anchor);
    if (anchorIndex < 0) {
      _miningDraft.setContext();
      return _miningDraft.length;
    }
    final EpubBook? book = _book;
    final ({List<MiningDraftSentence> prev, List<MiningDraftSentence> next})
    ctx = cueContextDraftSentences(
      cues: bookCues,
      anchorIndex: anchorIndex,
      prevCount: prevCount,
      nextCount: nextCount,
      audioFileCount: ctrl?.audioFiles.length ?? 0,
      textOf: book == null ? null : _lyricsCueTextResolverFor(book).textForCue,
      delayMs: ctrl?.delayMs.value ?? 0,
      headPadMs: appModel.miningAudioHeadPadMs,
      tailPadMs: appModel.miningAudioTailPadMs,
    );
    _miningDraft.setContext(prev: ctx.prev, next: ctx.next);
    return _miningDraft.length;
  }

  String _swipeLookupCueDisplayText(AudioCue cue) {
    final EpubBook? book = _book;
    if (book != null) {
      return _lyricsCueTextResolverFor(book).textForCue(cue);
    }
    return cue.text;
  }

  String? _swipeLookupChapterLabelForCue(AudioCue cue) {
    final SubtitleRematchFragment? frag = SubtitleRematchCodec.tryDecode(
      cue.textFragmentId,
    );
    if (frag == null || frag.sectionIndex == _currentChapter) return null;
    if (_book == null) return null;
    final String label = _currentChapterLabelFor(
      frag.sectionIndex,
      charOffset: frag.normCharStart,
    );
    return label.trim().isNotEmpty ? label.trim() : null;
  }

  int _swipeLookupCueSectionIndex(AudioCue cue) {
    final SubtitleRematchFragment? frag = SubtitleRematchCodec.tryDecode(
      cue.textFragmentId,
    );
    return frag?.sectionIndex ?? _currentChapter;
  }

  int _lyricsDomCueIndexFor(AudioCue cue) => _lyricsCueList.indexOf(cue);

  TouchContinuousSession<ReaderTouchAction>? _createReaderSwipeLookupSession(
    TouchContinuousStart<ReaderTouchAction> start,
  ) {
    if (!mounted) return null;
    final InAppWebViewController? surface = _surfaceController;
    if (surface == null) return null;

    final SwipeLookupSettings settings = SwipeLookupSettings.fromParams(
      start.params,
    );
    final AudiobookPlayerController? ctrl = _readerHasActiveAudiobook
        ? _audiobookController
        : null;
    return _ReaderSwipeLookupSession(
      host: this,
      surface: surface,
      ctrl: ctrl,
      settings: settings,
      isLyricsMode: _lyricsMode,
      accentScheme: Theme.of(context).colorScheme,
    );
  }
}

List<List<int>> _swipeLookupUtf16Spans(
  String sentence,
  List<SwipeLookupToken> tokens,
) {
  final List<String> gs = sentence.characters.toList(growable: false);
  final List<int> prefix = List<int>.filled(gs.length + 1, 0);
  for (int i = 0; i < gs.length; i++) {
    prefix[i + 1] = prefix[i] + gs[i].length;
  }
  return <List<int>>[
    for (final SwipeLookupToken tok in tokens)
      <int>[
        prefix[tok.graphemeStart.clamp(0, gs.length)],
        prefix[tok.graphemeEnd.clamp(0, gs.length)],
      ],
  ];
}

String _cssHexColor(Color color, {double alpha = 1.0}) {
  final int r = (color.r * 255.0).round().clamp(0, 255);
  final int g = (color.g * 255.0).round().clamp(0, 255);
  final int b = (color.b * 255.0).round().clamp(0, 255);
  if (alpha >= 0.999) {
    return 'rgb($r,$g,$b)';
  }
  return 'rgba($r,$g,$b,${alpha.toStringAsFixed(3)})';
}

Map<String, dynamic>? _decodeJsObject(Object? raw) {
  if (raw == null) return null;
  if (raw is Map) return Map<String, dynamic>.from(raw);
  if (raw is String) {
    final String trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed == 'null' || trimmed == 'undefined') {
      return null;
    }
    try {
      final Object? decoded = jsonDecode(trimmed);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      return null;
    }
  }
  return null;
}

class _ReaderSwipeLookupSession
    implements TouchContinuousSession<ReaderTouchAction> {
  _ReaderSwipeLookupSession({
    required this.host,
    required this.surface,
    required this.ctrl,
    required this.settings,
    required this.isLyricsMode,
    required this.accentScheme,
  }) : _physics = SwipeLookupPhysics(settings: settings);

  final _ReaderFushiPageState host;
  final InAppWebViewController surface;
  final AudiobookPlayerController? ctrl;
  final SwipeLookupSettings settings;
  final bool isLyricsMode;
  final ColorScheme accentScheme;
  final SwipeLookupPhysics _physics;

  late final Color _accentColor = resolveSwipeLookupHighlightColor(
    settings.highlightColor,
    accentScheme,
    customColorArgb: settings.highlightCustomColorArgb,
  );

  bool _disposed = false;
  bool _autoPaused = false;
  bool _usingMiniStrip = false;
  bool _audioBacked = false;
  bool _isCancelling = false;
  double _cancelProgress = 0.0;
  int _edgeDirection = 0;
  double _edgeTension = 0.0;
  int _peekOffset = 0;
  int _sessionGen = 0;
  int _highlightInFlightToken = -1;
  bool _highlightInFlight = false;
  int? _pendingHighlightToken;

  List<AudioCue> _bookCues = const <AudioCue>[];
  List<SwipeLookupCueMeta> _cueMetas = const <SwipeLookupCueMeta>[];
  int _initialCueIndex = -1;
  int _currentCueIndex = -1;
  String _sentence = '';
  List<SwipeLookupToken> _tokens = const <SwipeLookupToken>[];
  Set<int> _offPageTokenIndices = const <int>{};
  int _wordIndex = 0;
  Duration _lastTimestamp = Duration.zero;
  double _initialDeltaPrimary = 0.0;
  Offset _startLocal = Offset.zero;
  bool _ready = false;

  AudioCue? get _activeCue =>
      _audioBacked &&
          _currentCueIndex >= 0 &&
          _currentCueIndex < _bookCues.length
      ? _bookCues[_currentCueIndex]
      : null;

  @override
  void onStart(TouchContinuousStart<ReaderTouchAction> event) {
    _disposed = false;
    _lastTimestamp = event.timestamp;
    _initialDeltaPrimary = event.initialDeltaPrimary;
    _startLocal = Offset(event.localPos.x, event.localPos.y);

    host._clearReaderSwipeLookupOverlay(clearJs: false);
    if (host.isDictionaryShown) host.clearDictionaryResult();

    // Auto-pause playing audiobook cleanly using transient lookup pause.
    final AudiobookPlayerController? c = ctrl;
    if (settings.autoPauseOnStart && c != null && c.isPlaying) {
      _autoPaused = true;
      host.appModel.audiobookSession.noteTransientLookupPause();
      unawaited(c.pause(deferPositionSave: true));
    }

    // Build global multi-file cue timeline using globalMsOfCue + globalPosition.
    if (c != null) {
      final List<AudioCue> all = c.allBookCuesSnapshot;
      _bookCues = all;
      _cueMetas = <SwipeLookupCueMeta>[
        for (final AudioCue cue in all)
          () {
            final int startMs = c.globalMsOfCue(cue);
            final int durationMs = math.max(0, cue.endMs - cue.startMs);
            final String text = host._swipeLookupCueDisplayText(cue);
            return SwipeLookupCueMeta(
              startMs: startMs,
              endMs: startMs + durationMs,
              hasLookupableText: hasSwipeLookupableText(text),
            );
          }(),
      ];
      final int posMs = c.globalPosition.inMilliseconds;
      final bool forward = settings.invertDirection
          ? _initialDeltaPrimary < 0.0
          : _initialDeltaPrimary >= 0.0;
      final int? resolved = resolveInitialSwipeLookupCueIndex(
        cues: _cueMetas,
        effectivePositionMs: posMs,
        forward: forward,
      );
      if (resolved != null) {
        _initialCueIndex = resolved;
        _currentCueIndex = resolved;
      }
    }

    unawaited(_bootstrap(++_sessionGen));
  }

  Future<void> _bootstrap(int gen) async {
    final bool hasAudioCue =
        _currentCueIndex >= 0 && _currentCueIndex < _bookCues.length;
    final bool isPlaying = _autoPaused || (ctrl?.isPlaying ?? false);

    // Quick path when user forced visible sentence under finger or no audiobook cue exists.
    if (!isLyricsMode &&
        (!hasAudioCue ||
            settings.offscreenSource ==
                SwipeLookupOffscreenSource.alwaysUnderFinger)) {
      final ReaderSwipeLookupInitialTarget target =
          resolveReaderSwipeLookupInitialTarget(
            hasAudiobook: ctrl != null,
            isAudioPlaying: isPlaying,
            hasLookupableAudioCue: hasAudioCue,
            audioCueVisibleInViewport: false,
            isLyricsMode: isLyricsMode,
            settings: settings,
          );
      if (target == ReaderSwipeLookupInitialTarget.visibleSentenceUnderFinger) {
        await _prepareVisibleUnderFinger(gen);
        return;
      }
      if (target == ReaderSwipeLookupInitialTarget.none) {
        _abortSilent();
        return;
      }
    }

    if (!hasAudioCue) {
      _abortSilent();
      return;
    }

    final AudioCue cue = _bookCues[_currentCueIndex];
    final bool isSameChapter =
        !isLyricsMode &&
        host._swipeLookupCueSectionIndex(cue) == host._currentChapter;
    Map<String, dynamic>? prep;
    if (isLyricsMode || isSameChapter) {
      prep = await _evalPrepareAudioCue(cue, autoScroll: false);
      if (_disposed || gen != _sessionGen || !host.mounted) return;
    }
    final bool cueVisible = prep != null && prep['status'] == 'inline';
    final ReaderSwipeLookupInitialTarget target =
        resolveReaderSwipeLookupInitialTarget(
          hasAudiobook: ctrl != null,
          isAudioPlaying: isPlaying,
          hasLookupableAudioCue: true,
          audioCueVisibleInViewport: cueVisible,
          isLyricsMode: isLyricsMode,
          settings: settings,
        );

    switch (target) {
      case ReaderSwipeLookupInitialTarget.audiobookInline:
        _audioBacked = true;
        _usingMiniStrip = false;
        final String? prepSentence = prep?['sentence'] as String?;
        final String text =
            prepSentence != null && prepSentence.trim().isNotEmpty
            ? prepSentence
            : host._swipeLookupCueDisplayText(cue);
        await _activateSentence(
          text,
          inline: true,
          enterFromEnd: null,
          gen: gen,
        );
        return;
      case ReaderSwipeLookupInitialTarget.audiobookFloatingStrip:
        if (shouldAutoScrollOnInitialPeek(
          settings: settings,
          initialTarget: target,
          isSameChapter: isSameChapter,
        )) {
          final Map<String, dynamic>? scrolledPrep = await _evalPrepareAudioCue(
            cue,
            autoScroll: true,
          );
          if (_disposed || gen != _sessionGen || !host.mounted) return;
          if (scrolledPrep != null && scrolledPrep['status'] == 'inline') {
            _audioBacked = true;
            _usingMiniStrip = false;
            final String? scrolledSentence =
                scrolledPrep['sentence'] as String?;
            final String text =
                scrolledSentence != null && scrolledSentence.trim().isNotEmpty
                ? scrolledSentence
                : host._swipeLookupCueDisplayText(cue);
            await _activateSentence(
              text,
              inline: true,
              enterFromEnd: null,
              gen: gen,
            );
            return;
          }
        }
        _audioBacked = true;
        _usingMiniStrip = true;
        await _activateSentence(
          host._swipeLookupCueDisplayText(cue),
          inline: false,
          enterFromEnd: null,
          gen: gen,
        );
        return;
      case ReaderSwipeLookupInitialTarget.visibleSentenceUnderFinger:
        await _prepareVisibleUnderFinger(gen);
        return;
      case ReaderSwipeLookupInitialTarget.none:
        _abortSilent();
        return;
    }
  }

  Future<void> _prepareVisibleUnderFinger(int gen) async {
    try {
      final Object? raw = await surface.evaluateJavascript(
        source: ReaderSwipeLookupScripts.prepareVisibleSentenceAtInvocation(
          _startLocal.dx,
          _startLocal.dy,
        ),
      );
      if (_disposed || gen != _sessionGen || !host.mounted) return;
      final Map<String, dynamic>? res = _decodeJsObject(raw);
      final String? text = res?['sentence'] as String?;
      if (res == null ||
          res['status'] != 'inline' ||
          text == null ||
          text.isEmpty) {
        _abortSilent();
        return;
      }
      _audioBacked = false;
      _usingMiniStrip = false;
      await _activateSentence(text, inline: true, enterFromEnd: null, gen: gen);
    } catch (e, stack) {
      ErrorLogService.instance.log('ReaderFushi.swipeLookup.visible', e, stack);
      _abortSilent();
    }
  }

  Future<Map<String, dynamic>?> _evalPrepareAudioCue(
    AudioCue cue, {
    required bool autoScroll,
  }) async {
    final SubtitleRematchFragment? frag = SubtitleRematchCodec.tryDecode(
      cue.textFragmentId,
    );
    final int normStart = frag?.normCharStart ?? -1;
    final int normEnd = frag?.normCharEnd ?? -1;
    final String fallback = host._swipeLookupCueDisplayText(cue);
    final int domCueIdx = isLyricsMode ? host._lyricsDomCueIndexFor(cue) : -1;
    try {
      final Object? raw = await surface.evaluateJavascript(
        source: ReaderSwipeLookupScripts.prepareAudioSentenceInvocation(
          mode: isLyricsMode ? 'lyrics' : 'epub',
          textFragmentId: cue.textFragmentId,
          cueIndex: domCueIdx,
          fallbackText: fallback,
          normStart: normStart,
          normEnd: normEnd,
          autoScroll: autoScroll,
        ),
      );
      return _decodeJsObject(raw);
    } catch (e, stack) {
      ErrorLogService.instance.log('ReaderFushi.swipeLookup.prepare', e, stack);
      return null;
    }
  }

  Future<void> _activateSentence(
    String text, {
    required bool inline,
    required bool? enterFromEnd,
    required int gen,
  }) async {
    final List<SwipeLookupToken> tokens = buildSwipeLookupTokens(text);
    if (tokens.isEmpty) {
      _abortSilent();
      return;
    }
    _sentence = text;
    _tokens = tokens;
    _offPageTokenIndices = const <int>{};
    _usingMiniStrip = !inline;

    if (!_ready) {
      _wordIndex = _physics.start(
        tokenCount: tokens.length,
        initialDeltaPrimary: _initialDeltaPrimary,
        timestamp: _lastTimestamp,
      );
      _ready = true;
    } else if (enterFromEnd != null) {
      _wordIndex = _physics.onCueSwitched(
        newTokenCount: tokens.length,
        enterFromEnd: enterFromEnd,
      );
    } else {
      _wordIndex = _wordIndex.clamp(0, tokens.length - 1);
    }

    if (inline) {
      try {
        final List<List<int>> spans = _swipeLookupUtf16Spans(text, tokens);
        final Object? raw = await surface.evaluateJavascript(
          source: ReaderSwipeLookupScripts.measureTokensInvocation(spans),
        );
        if (_disposed || gen != _sessionGen || !host.mounted) return;
        final Map<String, dynamic>? res = _decodeJsObject(raw);
        final Object? offList = res?['offPageIndices'];
        if (offList is List) {
          _offPageTokenIndices = <int>{
            for (final Object? item in offList)
              if (item is num) item.toInt(),
          };
        }
      } catch (e, stack) {
        ErrorLogService.instance.log(
          'ReaderFushi.swipeLookup.measure',
          e,
          stack,
        );
        _usingMiniStrip = true;
      }
      if (_offPageTokenIndices.contains(_wordIndex)) {
        _usingMiniStrip = true;
      }
    }

    if (settings.hapticOnWord) _triggerSelectionClick();
    _emitHighlightOrOverlay(forceJs: !_usingMiniStrip);
  }

  void _triggerSelectionClick() {
    if (!isMobilePlatform) return;
    if (!host._readerTouchConfig.value.settings.hapticFeedbackEnabled) return;
    unawaited(HapticFeedback.selectionClick());
  }

  void _triggerEdgeOrCancelHaptic({required bool heavy}) {
    if (!isMobilePlatform) return;
    if (!host._readerTouchConfig.value.settings.hapticFeedbackEnabled) return;
    unawaited(
      heavy ? HapticFeedback.lightImpact() : HapticFeedback.selectionClick(),
    );
  }

  @override
  void onUpdate(TouchContinuousUpdate event) {
    if (_disposed || !_ready || _tokens.isEmpty) return;
    _lastTimestamp = event.timestamp;

    final bool hasPrev = _hasNeighbor(-1);
    final bool hasNext = _hasNeighbor(1);
    final SwipeLookupStepResult step = _physics.update(
      deltaPrimary: event.deltaPrimary,
      velocityPrimary: event.velocityPrimary,
      cumulativePerpendicular: event.cumulativePerpendicular,
      timestamp: event.timestamp,
      hasPrevCue: hasPrev,
      hasNextCue: hasNext,
    );

    final bool visualMetaChanged =
        step.isCancelling != _isCancelling ||
        (step.cancelProgress - _cancelProgress).abs() > 0.02 ||
        step.edgeDirection != _edgeDirection ||
        (step.edgeTension - _edgeTension).abs() > 0.02;

    _isCancelling = step.isCancelling;
    _cancelProgress = step.cancelProgress;
    _edgeDirection = step.edgeDirection;
    _edgeTension = step.edgeTension;

    if (step.cancelEntered || step.cancelExited) {
      if (settings.hapticOnEdgeAndCancel) {
        _triggerEdgeOrCancelHaptic(heavy: step.cancelEntered);
      }
    }

    if (step.edgeJumpDirection != 0) {
      if (settings.hapticOnEdgeAndCancel) {
        _triggerEdgeOrCancelHaptic(heavy: true);
      }
      unawaited(_handleEdgeJump(step.edgeJumpDirection));
      return;
    }

    if (step.wordChanged) {
      _wordIndex = step.wordIndex;
      if (settings.hapticOnWord) _triggerSelectionClick();
      if (!_usingMiniStrip && _offPageTokenIndices.contains(_wordIndex)) {
        _usingMiniStrip = true;
        unawaited(host._clearSwipeLookupJs());
      }
      _emitHighlightOrOverlay(forceJs: !_usingMiniStrip);
      return;
    }

    if (visualMetaChanged) {
      _pushOverlayState(pinnedForPopup: false);
    }
  }

  bool _hasNeighbor(int dir) {
    if (!settings.edgeNavigation) return false;
    if (_audioBacked) {
      return dir < 0
          ? prevLookupableCueIndex(_cueMetas, _currentCueIndex) != null
          : nextLookupableCueIndex(_cueMetas, _currentCueIndex) != null;
    }
    return true;
  }

  Future<void> _handleEdgeJump(int dir) async {
    final int gen = ++_sessionGen;
    if (_audioBacked) {
      final SwipeLookupEdgeTransition? tr = resolveSwipeLookupEdgeTransition(
        cues: _cueMetas,
        snapshotIndex: _currentCueIndex,
        edgeJumpDirection: dir,
        edgeNavigationMode: settings.edgeNavigationMode,
        usePrimaryStream: true,
      );
      if (tr == null) return;
      _currentCueIndex = tr.targetCueIndex;
      _peekOffset = _currentCueIndex - _initialCueIndex;
      final AudioCue nextCue = _bookCues[_currentCueIndex];
      final bool isSameChapter =
          !isLyricsMode &&
          host._swipeLookupCueSectionIndex(nextCue) == host._currentChapter;
      if (tr.shouldSkipToCue) {
        final AudiobookPlayerController? c = ctrl;
        if (c != null) {
          unawaited(
            c.skipToCue(
              nextCue,
              revealReader: true,
              jumpSource: JumpSource.cue,
            ),
          );
        }
      }
      final bool allowScroll = shouldAutoScrollOnPeek(
        settings: settings,
        isSameChapter: isSameChapter,
      );
      // Never change chapters mid-drag: cross-chapter cues always use mini-strip.
      if (!isLyricsMode && !isSameChapter) {
        await host._clearSwipeLookupJs();
        await _activateSentence(
          host._swipeLookupCueDisplayText(nextCue),
          inline: false,
          enterFromEnd: tr.enterFromEnd,
          gen: gen,
        );
        return;
      }
      final Map<String, dynamic>? prep = await _evalPrepareAudioCue(
        nextCue,
        autoScroll: allowScroll,
      );
      if (_disposed || gen != _sessionGen || !host.mounted) return;
      final bool inline = prep != null && prep['status'] == 'inline';
      final String text =
          inline && (prep['sentence'] as String?)?.trim().isNotEmpty == true
          ? (prep['sentence'] as String)
          : host._swipeLookupCueDisplayText(nextCue);
      await _activateSentence(
        text,
        inline: inline,
        enterFromEnd: tr.enterFromEnd,
        gen: gen,
      );
      return;
    }

    // Non-audiobook visible sentence stepping across paragraphs.
    final bool allowScroll = shouldAutoScrollOnPeek(
      settings: settings,
      isSameChapter: true,
    );
    try {
      final Object? raw = await surface.evaluateJavascript(
        source: ReaderSwipeLookupScripts.stepVisibleSentenceInvocation(
          dir,
          allowScroll,
        ),
      );
      if (_disposed || gen != _sessionGen || !host.mounted) return;
      final Map<String, dynamic>? res = _decodeJsObject(raw);
      final String? text = res?['sentence'] as String?;
      if (res == null ||
          res['status'] == 'empty' ||
          text == null ||
          text.isEmpty) {
        return;
      }
      _peekOffset += dir < 0 ? -1 : 1;
      final bool inline = res['status'] == 'inline';
      await _activateSentence(
        text,
        inline: inline,
        enterFromEnd: dir < 0,
        gen: gen,
      );
    } catch (e, stack) {
      ErrorLogService.instance.log('ReaderFushi.swipeLookup.step', e, stack);
    }
  }

  void _emitHighlightOrOverlay({required bool forceJs}) {
    if (forceJs && !_usingMiniStrip) {
      _scheduleJsHighlight(_wordIndex);
    }
    _pushOverlayState(pinnedForPopup: false);
  }

  void _scheduleJsHighlight(int tokenIndex) {
    if (_highlightInFlight) {
      // Coalesce rapid 120 Hz events: keep only the latest token index.
      _pendingHighlightToken = tokenIndex;
      return;
    }
    _highlightInFlight = true;
    _highlightInFlightToken = tokenIndex;
    _pendingHighlightToken = null;
    final String colorCss = switch (settings.highlightStyle) {
      SwipeLookupHighlightStyle.pill => _cssHexColor(_accentColor, alpha: 0.36),
      SwipeLookupHighlightStyle.underline => _cssHexColor(
        _accentColor,
        alpha: 0.96,
      ),
      SwipeLookupHighlightStyle.outline => _cssHexColor(
        _accentColor,
        alpha: 0.95,
      ),
      SwipeLookupHighlightStyle.textColor => _cssHexColor(
        _accentColor,
        alpha: 0.96,
      ),
    };
    final String textColorCss = _cssHexColor(_accentColor);
    unawaited(
      surface
          .evaluateJavascript(
            source: ReaderSwipeLookupScripts.highlightTokenInvocation(
              index: tokenIndex,
              styleWire: settings.highlightStyle.wire,
              colorCss: colorCss,
              textColorCss: textColorCss,
            ),
          )
          .then((Object? raw) {
            if (_disposed || !host.mounted) return;
            final Map<String, dynamic>? res = _decodeJsObject(raw);
            if (res != null && res['offPage'] == true && !_usingMiniStrip) {
              _usingMiniStrip = true;
              _pushOverlayState(pinnedForPopup: false);
            }
          })
          .catchError((Object e, StackTrace stack) {
            ErrorLogService.instance.log(
              'ReaderFushi.swipeLookup.highlight',
              e,
              stack,
            );
          })
          .whenComplete(() {
            _highlightInFlight = false;
            final int? pending = _pendingHighlightToken;
            if (!_disposed &&
                pending != null &&
                pending != _highlightInFlightToken &&
                !_usingMiniStrip) {
              _scheduleJsHighlight(pending);
            }
          }),
    );
  }

  void _pushOverlayState({required bool pinnedForPopup}) {
    if (!host.mounted || _tokens.isEmpty) return;
    final SwipeLookupToken tok =
        _tokens[_wordIndex.clamp(0, _tokens.length - 1)];
    final AudioCue? cue = _activeCue;
    final ReaderSwipeLookupOverlayState next = ReaderSwipeLookupOverlayState(
      sentence: _sentence,
      graphemeStart: tok.graphemeStart,
      graphemeEnd: tok.graphemeEnd,
      tokenIndex: _wordIndex,
      tokenCount: _tokens.length,
      showMiniStrip: _usingMiniStrip,
      pinnedForPopup: pinnedForPopup,
      stripPosition: settings.floatingStripPosition,
      style: settings.highlightStyle,
      color: settings.highlightColor,
      customColorArgb: settings.highlightCustomColorArgb,
      isCancelling: !pinnedForPopup && _isCancelling,
      cancelProgress: pinnedForPopup ? 0.0 : _cancelProgress,
      edgeDirection: pinnedForPopup ? 0 : _edgeDirection,
      edgeTension: pinnedForPopup ? 0.0 : _edgeTension,
      peekCueOffset: pinnedForPopup ? 0 : _peekOffset,
      showPeekOffsetBadge: settings.showPeekOffsetBadge,
      showEdgeIndicator: settings.showEdgeIndicator,
      showCancelPill: settings.showCancelPill,
      chapterLabel: cue == null
          ? null
          : host._swipeLookupChapterLabelForCue(cue),
    );
    host._readerSwipeLookupOverlay.value = next.needsStaticLayer ? next : null;
    host._syncGestureOsdStaticLayer();
  }

  @override
  void onEnd(TouchContinuousEnd event) {
    if (_disposed) return;
    if (!_ready || _tokens.isEmpty || _isCancelling) {
      onCancel();
      return;
    }
    _disposed = true;
    ++_sessionGen;
    final int commitIndex = _wordIndex.clamp(0, _tokens.length - 1);
    final SwipeLookupToken tok = _tokens[commitIndex];
    final AudioCue? cue = _activeCue;

    // Transfer pause ownership to the lookup popup lifecycle.
    if (_autoPaused) {
      _autoPaused = false;
      host._pausedForLookup = true;
      host._lookupRestartCue = cue ?? ctrl?.currentCue;
    }

    if (_usingMiniStrip) {
      unawaited(_commitFromMiniStrip(tok, cue));
    } else {
      unawaited(_commitInline(commitIndex, tok, cue));
    }
  }

  Future<void> _commitInline(
    int commitIndex,
    SwipeLookupToken tok,
    AudioCue? cue,
  ) async {
    host._clearReaderSwipeLookupOverlay(clearJs: false);
    try {
      final Object? raw = await surface.evaluateJavascript(
        source: ReaderSwipeLookupScripts.commitSelectionInvocation(commitIndex),
      );
      if (!host.mounted) return;
      final Map<String, dynamic>? payload = _decodeJsObject(raw);
      if (payload == null) {
        await _commitFromMiniStrip(tok, cue);
        return;
      }
      final ReaderSelectionData data = ReaderSelectionData.fromJson(payload);
      await host._handleTextSelected(
        data,
        overrideCue: cue,
        forceCueContext: cue != null,
      );
    } catch (e, stack) {
      ErrorLogService.instance.log('ReaderFushi.swipeLookup.commit', e, stack);
      await _commitFromMiniStrip(tok, cue);
    }
  }

  Future<void> _commitFromMiniStrip(SwipeLookupToken tok, AudioCue? cue) async {
    // Pin the floating mini-strip as an IgnorePointer visual anchor until popup closes.
    _usingMiniStrip = true;
    _isCancelling = false;
    _edgeDirection = 0;
    _edgeTension = 0.0;
    _pushOverlayState(pinnedForPopup: true);
    await host._clearSwipeLookupJs();
    if (!host.mounted) return;

    // Wait one microtask/frame so auto-framed word rect is reported when transitioning.
    Rect? wordRect = host._readerSwipeLookupWordRect;
    if (wordRect == null) {
      final Completer<void> frame = Completer<void>();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!frame.isCompleted) frame.complete();
      });
      await frame.future;
      if (!host.mounted) return;
      wordRect = host._readerSwipeLookupWordRect;
    }

    final Size screen = MediaQuery.sizeOf(host.context);
    final Rect anchorRect =
        wordRect ??
        Rect.fromCenter(
          center: Offset(screen.width * 0.5, screen.height * 0.25),
          width: 48,
          height: 24,
        );

    host._removeSelectionActionBar();
    host._miningDraft.clear();
    host._resetSelectionImages();
    host._lookupCue = cue;
    host._lookupFromCueContext = cue != null;
    host._popupForceHorizontalAnchor = true;
    host._cachedSentenceOffset = tok.graphemeStart;
    host.appModel.currentMediaSource?.setCurrentSentence(
      selection: FushiTextSelection(
        text: ReaderSelectionScripts.resolveCurrentSentenceText(
          _sentence,
          tok.text,
        ),
      ),
    );
    if (cue != null) {
      host._cacheAudioFragmentRanges(cue, tok.text);
      if (host._pausedForLookup) host._lookupRestartCue = cue;
    } else {
      host._cachedSelectionRange = null;
      host._cachedSentenceRange = null;
      host._cachedSelectionSectionIndex = null;
      host._cachedMatchableSelectionRange = null;
      host._cachedMatchableSentenceRange = null;
    }
    host._syncCueSentence();
    await host._runLookupAndHighlight(
      tok.text,
      anchorRect,
      skipWebViewHighlight: true,
    );
    host._checkFavoriteStatus();
  }

  void _abortSilent() {
    _disposed = true;
    ++_sessionGen;
    host._clearReaderSwipeLookupOverlay(clearJs: true);
    _resumeIfAutoPaused();
  }

  void _resumeIfAutoPaused() {
    if (!_autoPaused) return;
    _autoPaused = false;
    final AudiobookPlayerController? c = ctrl;
    if (c != null && host.mounted && identical(host._audiobookController, c)) {
      unawaited(c.play());
    }
  }

  @override
  void onCancel() {
    if (_disposed) return;
    _disposed = true;
    ++_sessionGen;
    host._clearReaderSwipeLookupOverlay(clearJs: true);
    _resumeIfAutoPaused();
  }
}

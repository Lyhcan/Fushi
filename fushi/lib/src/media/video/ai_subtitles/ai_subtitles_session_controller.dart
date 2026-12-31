/// App-layer session orchestrator for AI STT subtitles.
///
/// Connects:
/// - [AiAudioChunkExtractor] + [AiVideoSourceAdapter] (`AiVideoAudioSource`)
/// - [AiSubtitleRouteRouter] (multi-key pool + ordered fallback chain)
/// - [AiSubtitleCacheStore] (atomic, multi-island, resumable, `.regen.json`)
/// - [AiChunkWindowScheduler] (`playbackWindow`, `progressive`, `complete`)
/// - [AiSubtitleKeepAliveBridge] (Android `dataSync` foreground service)
/// - [DeferredSubtitleUpdater] (defers visual swaps while lookup overlay open)
/// - [AiSubtitlePlayerSink] (`VideoPlayerController` zero-flicker updates)
///
/// Ready to be consumed directly by Stage 4.5 UI without changing any existing
/// player screens or menus.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:fushi/src/media/video/ai_subtitles/ai_subtitle_keep_alive_bridge.dart';
import 'package:fushi/src/media/video/ai_subtitles/ai_video_source_adapter.dart';
import 'package:fushi/src/media/video/video_player_controller.dart';
import 'package:fushi_audio/fushi_audio.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles.dart';

/// Lifecycle state exposed to Stage 4.5 UI.
enum AiSubtitleSessionPhase {
  idle,
  preparing,
  running,
  waitingRateLimit,
  suspendedIdle,
  completed,
  cancelled,
  error,
}

/// Player abstraction enabling deterministic headless unit tests alongside
/// production [VideoPlayerController] wiring.
abstract interface class AiSubtitlePlayerSink {
  int? get positionMs;
  bool get isPlaying;
  int get delayMs;
  int get effectiveSecondaryDelayMs;
  bool get hasActivePrimarySubtitle;

  void applyPrimaryCues(List<AudioCue> cues, {required bool isProgressive});
  void applySecondaryCues(List<AudioCue> cues, {required bool isProgressive});
  void clearPrimaryCues();
  void clearSecondaryCues();
}

/// Production [AiSubtitlePlayerSink] backed by [VideoPlayerController].
final class VideoPlayerAiSubtitleSink implements AiSubtitlePlayerSink {
  VideoPlayerAiSubtitleSink(this._controller);

  final VideoPlayerController _controller;

  @override
  int? get positionMs => _controller.positionMs;

  @override
  bool get isPlaying => _controller.isPlaying;

  @override
  int get delayMs => _controller.delayMs;

  @override
  int get effectiveSecondaryDelayMs => _controller.effectiveSecondaryDelayMs;

  @override
  bool get hasActivePrimarySubtitle => _controller.currentCue != null;

  @override
  void applyPrimaryCues(List<AudioCue> cues, {required bool isProgressive}) {
    if (isProgressive) {
      _controller.updateProgressivePrimaryCues(cues);
    } else {
      _controller.setCues(cues);
    }
  }

  @override
  void applySecondaryCues(List<AudioCue> cues, {required bool isProgressive}) {
    if (isProgressive) {
      _controller.updateProgressiveSecondaryCues(cues);
    } else {
      _controller.setSecondaryCues(cues);
    }
  }

  @override
  void clearPrimaryCues() {
    _controller.setCues(const <AudioCue>[]);
  }

  @override
  void clearSecondaryCues() {
    _controller.clearSecondaryCues();
  }
}

/// Converts pure-engine [AiFormattedCue] objects into player [AudioCue] rows.
List<AudioCue> formattedCuesToAudioCues(
  List<AiFormattedCue> formatted, {
  required String bookKey,
  String chapterHref = 'ai_subtitles',
}) => <AudioCue>[
  for (int i = 0; i < formatted.length; i++)
    AudioCue()
      ..bookKey = bookKey
      ..chapterHref = chapterHref
      ..sentenceIndex = i
      ..textFragmentId = ''
      ..text = formatted[i].text
      ..startMs = formatted[i].startMs
      ..endMs = math.max(formatted[i].startMs + 1, formatted[i].endMs)
      ..audioFileIndex = 0,
];

/// Builds an [AiSubtitleCacheMediaIdentity] from an [AiVideoAudioSource].
AiSubtitleCacheMediaIdentity buildCacheMediaIdentityFromSource(
  AiVideoAudioSource source, {
  String? episodeKey,
  String? alternateEpisodeKey,
  String? audioTrackLabel,
  String? audioTrackLang,
  int? audioOrdinal,
  bool? hasMultipleAudioTracks,
  String? mediaTitle,
  int? season,
  int? episode,
}) {
  final String canonical = source.identity.canonicalId;
  return AiSubtitleCacheMediaIdentity(
    episodeKey: (episodeKey != null && episodeKey.trim().isNotEmpty)
        ? episodeKey.trim()
        : canonical,
    alternateEpisodeKey:
        (alternateEpisodeKey != null && alternateEpisodeKey.trim().isNotEmpty)
        ? alternateEpisodeKey.trim()
        : null,
    releaseFingerprint: canonical,
    audioTrackKey: source.identity.audioTrackKey,
    audioTrackLabel:
        audioTrackLabel ??
        (source.audioStreamIndex != null
            ? 'Audio ${source.audioStreamIndex! + 1}'
            : 'Default audio'),
    audioTrackLang: audioTrackLang,
    audioOrdinal: audioOrdinal ?? (source.audioStreamIndex ?? 0),
    hasMultipleAudioTracks:
        hasMultipleAudioTracks ?? ((source.audioStreamCount ?? 1) > 1),
    mediaTitle: (mediaTitle != null && mediaTitle.trim().isNotEmpty)
        ? mediaTitle.trim()
        : (source.identity.displayLabel ?? 'Untitled'),
    season: season,
    episode: episode,
  );
}

/// Factory signature for constructing [AiSubtitleRouteRouter] instances.
typedef AiSubtitleRouterFactory =
    AiSubtitleRouteRouter Function({
      required AiSubtitlesConfig config,
      required Map<AiSubtitleProvider, List<AiProviderKeyEntry>> keyPools,
      String? customBaseUrl,
      void Function(AiRouteEvent event)? onRouteEvent,
    });

@immutable
class _PendingSubtitlePush {
  const _PendingSubtitlePush({
    required this.cues,
    required this.isProgressive,
    required this.isFinal,
    required this.coveredRanges,
    required this.cacheKey,
    this.isPartialApply = false,
  });

  final List<AiFormattedCue> cues;
  final bool isProgressive;
  final bool isFinal;
  final List<AiSubtitleTimeRange> coveredRanges;
  final String cacheKey;
  final bool isPartialApply;
}

/// Coordinates extraction, multi-key/fallback transcription, atomic multi-island
/// caching, live config/window updates, Android keep-alive, and zero-flicker
/// player cue delivery.
class AiSubtitlesSessionController extends ChangeNotifier {
  AiSubtitlesSessionController({
    required this.playerSink,
    required this.cacheStore,
    required this.extractor,
    required this.keepAlive,
    AiSubtitleRouterFactory? routerFactory,
    ValueListenable<bool>? lookupOverlayActive,
    Directory Function()? tempDirFactory,
    DateTime Function()? clock,
    AiSchedulerTimerFactory? timerFactory,
    this.seekDebounce = kAiDefaultSeekDebounce,
    this.pauseSuspendDelay = kAiDefaultPauseSuspendDelay,
  }) : _routerFactory = routerFactory ?? _defaultRouterFactory,
       _lookupOverlayActive = lookupOverlayActive,
       _tempDirFactory = tempDirFactory,
       _clock = clock ?? DateTime.now,
       _timerFactory = timerFactory {
    _deferredUpdater = DeferredSubtitleUpdater<_PendingSubtitlePush>(
      isBlocked: () => _lookupOverlayActive?.value ?? false,
      apply: _applyPendingPush,
    );
    _lookupOverlayActive?.addListener(_onLookupOverlayChanged);
  }

  static AiSubtitleRouteRouter _defaultRouterFactory({
    required AiSubtitlesConfig config,
    required Map<AiSubtitleProvider, List<AiProviderKeyEntry>> keyPools,
    String? customBaseUrl,
    void Function(AiRouteEvent event)? onRouteEvent,
  }) => AiSubtitleRouteRouter(
    config: config,
    keyPools: keyPools,
    customBaseUrl: customBaseUrl,
    onRouteEvent: onRouteEvent,
  );

  final AiSubtitlePlayerSink playerSink;
  final AiSubtitleCacheStore cacheStore;
  final AiAudioChunkExtractor extractor;
  final AiSubtitleKeepAliveBridge keepAlive;
  final AiSubtitleRouterFactory _routerFactory;
  final ValueListenable<bool>? _lookupOverlayActive;
  final Directory Function()? _tempDirFactory;
  final DateTime Function() _clock;
  final AiSchedulerTimerFactory? _timerFactory;
  final Duration seekDebounce;
  final Duration pauseSuspendDelay;

  late final DeferredSubtitleUpdater<_PendingSubtitlePush> _deferredUpdater;

  // Attached media & credentials.
  AiVideoAudioSource? _source;
  AiSubtitleCacheMediaIdentity? _identity;
  AiSubtitlesConfig _config = AiSubtitlesConfig.defaults;
  Map<AiSubtitleProvider, List<AiProviderKeyEntry>> _keyPools =
      const <AiSubtitleProvider, List<AiProviderKeyEntry>>{};
  String? _customBaseUrl;
  List<String> _allSecrets = const <String>[];

  // Runtime job state.
  AiSubtitleSessionPhase _phase = AiSubtitleSessionPhase.idle;
  String? _activeCacheKey;
  AiSubtitleTrackSlot? _trackSlot;
  bool _subsHidden = false;
  bool _hasExistingAiTrack = false;
  bool _isRegenRun = false;
  bool _hadCompleteBeforeRegen = false;
  bool _partialAppliedDuringRegen = false;
  int _jobGeneration = 0;

  AiCancellationToken? _jobCancelToken;
  AiChunkWindowScheduler? _scheduler;
  AiSubtitleRouteRouter? _router;
  AiPartialCacheRecord? _activePartialRecord;
  final Set<Completer<void>> _wakeSignals = <Completer<void>>{};
  Future<void>? _activeJobFuture;

  // Progress & reload coalescing.
  int _completedChunks = 0;
  int _totalChunks = 0;
  List<AiSubtitleTimeRange> _coveredRanges = const <AiSubtitleTimeRange>[];
  List<AiSubtitleTimeRange> _loadedRanges = const <AiSubtitleTimeRange>[];
  DateTime? _lastPushAt;
  DateTime? _pendingQueuedAt;
  AiSchedulerTimerCancel? _reloadTimerCancel;
  _PendingSubtitlePush? _queuedReloadPush;

  // Cached/loaded content.
  AiMergedTranscript? _activeMergedTranscript;
  List<AiFormattedCue> _activeFormattedCues = const <AiFormattedCue>[];
  List<AiCachedTrackSummary> _cachedTracks = const <AiCachedTrackSummary>[];
  AiCachedTrackSummary? _preferredCachedTrack;

  // Redacted telemetry for Stage 4.5a status indicators.
  List<AiProviderKeyHealth> _keyHealthSnapshot = const <AiProviderKeyHealth>[];
  AiRouteEvent? _lastRouteEvent;
  AiSubtitleProvider? _activeProvider;
  String? _activeModel;
  String? _activeKeyLabel;
  int? _rateLimitWaitSeconds;
  String? _errorMessage;
  List<String> _warnings = const <String>[];
  bool _disposed = false;

  // --- Public read-only state (ready for Stage 4.5 UI) ---
  AiSubtitleSessionPhase get phase => _phase;
  AiSubtitlesConfig get config => _config;
  String? get activeCacheKey => _activeCacheKey;
  AiSubtitleTrackSlot get activeTrackSlot =>
      _trackSlot ?? AiSubtitleTrackSlot.none;
  bool get hasExistingAiTrack => _hasExistingAiTrack;
  int get completedChunks => _completedChunks;
  int get totalChunks => _totalChunks;
  int get percent {
    if (_phase == AiSubtitleSessionPhase.completed && _totalChunks > 0) {
      return 100;
    }
    if (_totalChunks <= 0 || _completedChunks <= 0) return 0;
    if (_completedChunks >= _totalChunks) return 99;
    return ((_completedChunks / _totalChunks) * 100.0).floor().clamp(1, 99);
  }

  List<AiSubtitleTimeRange> get coveredRanges => _coveredRanges;
  AiMergedTranscript? get activeMergedTranscript => _activeMergedTranscript;
  List<AiFormattedCue> get activeFormattedCues => _activeFormattedCues;
  List<AiCachedTrackSummary> get cachedTracks => _cachedTracks;
  AiCachedTrackSummary? get preferredCachedTrack => _preferredCachedTrack;
  List<AiProviderKeyHealth> get keyHealthSnapshot => _keyHealthSnapshot;
  AiRouteEvent? get lastRouteEvent => _lastRouteEvent;
  AiSubtitleProvider? get activeProvider => _activeProvider;
  String? get activeModel => _activeModel;
  String? get activeKeyLabel => _activeKeyLabel;
  int? get rateLimitWaitSeconds => _rateLimitWaitSeconds;
  String? get errorMessage => _errorMessage;
  List<String> get warnings => _warnings;
  bool get isRunning =>
      _phase == AiSubtitleSessionPhase.preparing ||
      _phase == AiSubtitleSessionPhase.running ||
      _phase == AiSubtitleSessionPhase.waitingRateLimit ||
      _phase == AiSubtitleSessionPhase.suspendedIdle;
  bool get isSuspendedByPause => _phase == AiSubtitleSessionPhase.suspendedIdle;
  bool get hasDeferredVisualUpdate => _deferredUpdater.hasPending;

  /// Test-visible handle to await completion of the current background run.
  @visibleForTesting
  Future<void>? get activeJobFutureForTesting => _activeJobFuture;

  static List<String> _collectSecrets(
    Map<AiSubtitleProvider, List<AiProviderKeyEntry>> pools,
  ) {
    final Set<String> out = <String>{};
    for (final List<AiProviderKeyEntry> entries in pools.values) {
      for (final AiProviderKeyEntry entry in entries) {
        final String key = entry.apiKey.trim();
        if (key.isNotEmpty) out.add(key);
      }
    }
    return List<String>.unmodifiable(out);
  }

  String _redact(String message) =>
      redactAiSubtitleSecrets(message, _allSecrets);

  void _notifySafe() {
    if (!_disposed) notifyListeners();
  }

  void _onLookupOverlayChanged() {
    if (_disposed) return;
    if (!(_lookupOverlayActive?.value ?? false)) {
      if (_deferredUpdater.hasPending) {
        unawaited(_deferredUpdater.flush());
      }
      if (_queuedReloadPush != null) {
        final _PendingSubtitlePush queued = _queuedReloadPush!;
        _queuedReloadPush = null;
        _cancelReloadTimer();
        unawaited(_deliverOrDeferPush(queued));
      }
    }
  }

  /// Attaches a media item, lists cached tracks, and auto-loads a complete,
  /// exact-release, matching-audio cached subtitle when available.
  Future<void> attachMedia({
    required AiVideoAudioSource source,
    required AiSubtitleCacheMediaIdentity identity,
    required AiSubtitlesConfig config,
    required Map<AiSubtitleProvider, List<AiProviderKeyEntry>> keyPools,
    String? customBaseUrl,
  }) async {
    _cancelActiveJobInternal(resetTrackState: true);
    _source = source;
    _identity = identity;
    _config = config.clamped();
    _keyPools = Map<AiSubtitleProvider, List<AiProviderKeyEntry>>.unmodifiable(
      <AiSubtitleProvider, List<AiProviderKeyEntry>>{
        for (final MapEntry<AiSubtitleProvider, List<AiProviderKeyEntry>> e
            in keyPools.entries)
          e.key: List<AiProviderKeyEntry>.unmodifiable(e.value),
      },
    );
    _customBaseUrl = customBaseUrl;
    _allSecrets = _collectSecrets(_keyPools);
    _activeCacheKey = _computeCurrentCacheKey();
    _errorMessage = null;
    _warnings = const <String>[];
    _lastRouteEvent = null;
    _rateLimitWaitSeconds = null;
    _activeProvider = _config.provider;
    _activeModel = _config.modelFor(_config.provider);
    _activeKeyLabel = null;
    _refreshCachedTrackList();

    final AiCachedTrackSummary? preferred = _preferredCachedTrack;
    if (preferred != null) {
      await _loadAndApplyCached(preferred.key, isPartial: false);
    } else {
      _phase = AiSubtitleSessionPhase.idle;
      _notifySafe();
    }
  }

  String? _computeCurrentCacheKey() {
    final AiSubtitleCacheMediaIdentity? id = _identity;
    if (id == null) return null;
    return AiSubtitleCacheDescriptor.fromConfig(
      config: _config,
      identity: id,
      customBaseUrl: _customBaseUrl,
    ).computeCacheKey();
  }

  void _refreshCachedTrackList() {
    final AiSubtitleCacheMediaIdentity? id = _identity;
    if (id == null) {
      _cachedTracks = const <AiCachedTrackSummary>[];
      _preferredCachedTrack = null;
      return;
    }
    _cachedTracks = List<AiCachedTrackSummary>.unmodifiable(
      cacheStore.listForMedia(identity: id, activeCacheKey: _activeCacheKey),
    );
    _preferredCachedTrack = selectPreferredCachedTrack(
      _cachedTracks,
      preferCachedOnLoad: _config.preferCachedOnLoad,
    );
  }

  /// Updates session configuration live:
  /// - Formatting-only changes (`cueBreakMode`, `wordsPerLine`,
  ///   `maxLineLength`) re-format the in-memory [AiMergedTranscript]
  ///   immediately with zero API/FFmpeg cost and without interrupting active work.
  /// - Delivery/window changes (`deliveryMode`, `windowBackSeconds`,
  ///   `windowAheadSeconds`, `prioritizeCurrentPosition`) update the active
  ///   [AiChunkWindowScheduler] live, preserving 100% of completed cells.
  void updateConfig(AiSubtitlesConfig nextConfig) {
    final AiSubtitlesConfig clamped = nextConfig.clamped();
    final AiSubtitlesConfig prev = _config;
    _config = clamped;

    final bool formatChanged =
        clamped.cueBreakMode != prev.cueBreakMode ||
        clamped.wordsPerLine != prev.wordsPerLine ||
        clamped.maxLineLength != prev.maxLineLength;

    final bool schedulerChanged =
        clamped.deliveryMode != prev.deliveryMode ||
        clamped.windowBackSeconds != prev.windowBackSeconds ||
        clamped.windowAheadSeconds != prev.windowAheadSeconds ||
        clamped.prioritizeCurrentPosition != prev.prioritizeCurrentPosition;

    if (formatChanged && _activeMergedTranscript != null) {
      reformatFree(
        cueBreakMode: clamped.cueBreakMode,
        wordsPerLine: clamped.wordsPerLine,
        maxLineLength: clamped.maxLineLength,
      );
    }

    final AiChunkWindowScheduler? scheduler = _scheduler;
    if (schedulerChanged && scheduler != null) {
      final AiSubtitleDeliveryMode prevMode = scheduler.deliveryMode;
      scheduler.updateModeAndWindow(
        deliveryMode: clamped.deliveryMode,
        windowBackSeconds: clamped.windowBackSeconds,
        windowAheadSeconds: clamped.windowAheadSeconds,
        prioritizeCurrentPosition: clamped.prioritizeCurrentPosition,
      );
      _wakeWorkers();
      // Switching out of `complete` mode mid-job releases already-completed cues immediately.
      if (prevMode == AiSubtitleDeliveryMode.complete &&
          clamped.deliveryMode != AiSubtitleDeliveryMode.complete &&
          _activePartialRecord != null &&
          _activePartialRecord!.completedParts.isNotEmpty) {
        _emitPartialSnapshot(_activePartialRecord!, forceImmediate: true);
      }
    }

    _notifySafe();
  }

  /// Starts or resumes AI subtitle generation for the currently attached media.
  Future<void> generate({bool resumeIfPartial = true}) {
    final AiVideoAudioSource? source = _source;
    final AiSubtitleCacheMediaIdentity? identity = _identity;
    if (source == null || identity == null) {
      _phase = AiSubtitleSessionPhase.error;
      _errorMessage = 'No video source is attached.';
      _notifySafe();
      return Future<void>.value();
    }
    final String cacheKey = _computeCurrentCacheKey()!;
    return _startJob(
      source: source,
      identity: identity,
      cacheKey: cacheKey,
      resumeIfPartial: resumeIfPartial,
      isRegen: false,
    );
  }

  /// Resumes a specific partial cache entry by [cacheKey].
  Future<void> resumePartial(String cacheKey) {
    final AiVideoAudioSource? source = _source;
    final AiSubtitleCacheMediaIdentity? identity = _identity;
    if (source == null || identity == null) {
      return Future<void>.value();
    }
    return _startJob(
      source: source,
      identity: identity,
      cacheKey: cacheKey,
      resumeIfPartial: true,
      isRegen: false,
    );
  }

  /// Starts an isolated regeneration writing progress to `.regen.json` so
  /// cancelling mid-way preserves any previous complete cached track intact.
  Future<void> regenerate() {
    final AiVideoAudioSource? source = _source;
    final AiSubtitleCacheMediaIdentity? identity = _identity;
    if (source == null || identity == null) {
      return Future<void>.value();
    }
    final String cacheKey = _computeCurrentCacheKey()!;
    return _startJob(
      source: source,
      identity: identity,
      cacheKey: cacheKey,
      resumeIfPartial: false,
      isRegen: true,
    );
  }

  /// Cancels any active generation immediately, releases Android keep-alive,
  /// and restores the previous complete track when cancelling a `Regenerate`.
  void cancel() {
    final bool hadActive =
        _jobCancelToken != null && !_jobCancelToken!.isCancelled;
    final bool restoreComplete =
        shouldRestoreCompleteTrackAfterRegenerateCancel(
          ignoreCache: _isRegenRun,
          hadCompleteBefore: _hadCompleteBeforeRegen,
          partialApplied: _partialAppliedDuringRegen,
        );
    final String? keyToRestore = _activeCacheKey;

    _cancelActiveJobInternal(resetTrackState: false);

    if (hadActive || _isRegenRun) {
      if (_isRegenRun && keyToRestore != null) {
        cacheStore.deleteRegenPartial(keyToRestore);
      }
      _isRegenRun = false;
      _partialAppliedDuringRegen = false;
      _phase = AiSubtitleSessionPhase.cancelled;
      _rateLimitWaitSeconds = null;
      if (restoreComplete && keyToRestore != null) {
        unawaited(_restoreCompleteAfterRegenerateCancel(keyToRestore));
      } else {
        _notifySafe();
      }
    }
  }

  Future<void> _restoreCompleteAfterRegenerateCancel(String cacheKey) async {
    try {
      await _loadAndApplyCached(cacheKey, isPartial: false);
    } catch (_) {
      _notifySafe();
    }
  }

  void _cancelActiveJobInternal({required bool resetTrackState}) {
    _jobGeneration++;
    _cancelReloadTimer();
    _queuedReloadPush = null;
    _pendingQueuedAt = null;
    _deferredUpdater.clear();

    _jobCancelToken?.cancel();
    _jobCancelToken = null;
    _scheduler?.dispose();
    _scheduler = null;
    _router?.close();
    _router = null;
    _wakeWorkers();

    unawaited(keepAlive.stop());

    if (resetTrackState) {
      _trackSlot = null;
      _hasExistingAiTrack = false;
      _activeMergedTranscript = null;
      _activeFormattedCues = const <AiFormattedCue>[];
      _completedChunks = 0;
      _totalChunks = 0;
      _coveredRanges = const <AiSubtitleTimeRange>[];
      _loadedRanges = const <AiSubtitleTimeRange>[];
      _activePartialRecord = null;
      _isRegenRun = false;
      _hadCompleteBeforeRegen = false;
      _partialAppliedDuringRegen = false;
      _lastPushAt = null;
    }
  }

  /// Re-formats the currently loaded [AiMergedTranscript] 100% locally without
  /// touching FFmpeg, network, or active jobs.
  void reformatFree({
    AiSubtitleCueBreakMode? cueBreakMode,
    int? wordsPerLine,
    int? maxLineLength,
  }) {
    final AiSubtitlesConfig nextCfg = _config
        .copyWith(
          cueBreakMode: cueBreakMode,
          wordsPerLine: wordsPerLine,
          maxLineLength: maxLineLength,
        )
        .clamped();
    _config = nextCfg;

    final AiMergedTranscript? merged = _activeMergedTranscript;
    if (merged == null) {
      _notifySafe();
      return;
    }

    final List<String> fmtWarnings = <String>[...merged.warnings];
    try {
      final List<AiFormattedCue> formatted = formatAiTranscript(
        merged,
        options: AiFormatTranscriptOptions.fromConfig(nextCfg),
        warnings: fmtWarnings,
      );
      _activeFormattedCues = List<AiFormattedCue>.unmodifiable(formatted);
      _warnings = List<String>.unmodifiable(fmtWarnings);
      unawaited(
        _deliverOrDeferPush(
          _PendingSubtitlePush(
            cues: formatted,
            isProgressive: true,
            isFinal: _phase == AiSubtitleSessionPhase.completed,
            coveredRanges: _coveredRanges,
            cacheKey: _activeCacheKey ?? '',
          ),
        ),
      );
    } on AiSubtitleFormatException catch (err) {
      _errorMessage = err.message;
    }
    _notifySafe();
  }

  /// Exports the active formatted cues as `.srt`.
  String exportSrt() => exportAiSubtitles(
    _activeFormattedCues,
    format: AiSubtitleExportFormat.srt,
  );

  /// Exports the active formatted cues as `.vtt`.
  String exportVtt() => exportAiSubtitles(
    _activeFormattedCues,
    format: AiSubtitleExportFormat.vtt,
  );

  /// Atomically writes exported subtitles to a Windows-safe path under [saveDir].
  Future<File> exportToFile({
    required Directory saveDir,
    AiSubtitleExportFormat? format,
  }) async {
    final AiSubtitleExportFormat effectiveFormat =
        format ?? _config.exportFormat;
    final AiSubtitleCacheMediaIdentity? identity = _identity;
    final String content = exportAiSubtitles(
      _activeFormattedCues,
      format: effectiveFormat,
    );
    final String targetPath = buildSafeAiSubtitleExportPath(
      saveFolder: saveDir.path,
      mediaTitle: identity?.mediaTitle ?? 'Untitled',
      season: identity?.season,
      episode: identity?.episode,
      language: _activeMergedTranscript?.language ?? _config.language,
      model: _activeModel ?? _config.modelFor(_config.provider),
      audioOrdinal: identity?.audioOrdinal ?? 0,
      format: effectiveFormat,
    );
    final File dest = File(targetPath);
    await atomicWriteBytes(dest, utf8.encode(content));
    return dest;
  }

  /// Loads and selects a cached track (complete or partial).
  Future<void> selectCachedTrack(
    String key, {
    required bool isPartial,
    AiSubtitleTrackSlot targetSlot = AiSubtitleTrackSlot.primary,
  }) async {
    _trackSlot = targetSlot;
    await _loadAndApplyCached(key, isPartial: isPartial);
  }

  /// Records that the user manually turned the AI subtitle off, selected it as
  /// primary, or moved it to secondary — preventing future chunks from stealing
  /// focus.
  void onUserTrackSlotChanged(
    AiSubtitleTrackSlot newSlot, {
    bool subsHidden = false,
  }) {
    _trackSlot = newSlot;
    _subsHidden = subsHidden;
    if (newSlot == AiSubtitleTrackSlot.none) {
      _hasExistingAiTrack = false;
    } else {
      _hasExistingAiTrack = true;
    }
    _notifySafe();
  }

  /// Feeds playback position ticks to the active scheduler and reload policy.
  void onPositionUpdate(Duration position, {bool isSeek = false}) {
    final double posSec = math.max(0.0, position.inMilliseconds / 1000.0);
    _scheduler?.onPositionUpdate(posSec, isSeek: isSeek);
    if (_queuedReloadPush != null) {
      _evaluateAndScheduleReload(_queuedReloadPush!);
    }
  }

  /// Feeds play/pause transitions to the active scheduler (triggers ~15 s idle
  /// suspension in `playbackWindow` mode).
  void onPlaybackStateChanged({required bool isPlaying}) {
    _scheduler?.onPlaybackStateChanged(isPlaying: isPlaying);
  }

  /// Cancels any active run, preserves completed chunks in the previous track's
  /// partial cache, and re-attaches the new audio track.
  Future<void> onAudioTrackChanged({
    required AiVideoAudioSource nextSource,
    required AiSubtitleCacheMediaIdentity nextIdentity,
  }) => attachMedia(
    source: nextSource,
    identity: nextIdentity,
    config: _config,
    keyPools: _keyPools,
    customBaseUrl: _customBaseUrl,
  );

  Future<void> _loadAndApplyCached(
    String key, {
    required bool isPartial,
  }) async {
    final AiLoadedCachedTranscript loaded = cacheStore.loadCachedTranscript(
      key,
      isPartial: isPartial,
      identity: _identity,
      activeCacheKey: key,
    );
    _activeCacheKey = key;
    _activeMergedTranscript = loaded.transcript;
    _completedChunks = loaded.summary.completedChunks;
    _totalChunks = loaded.summary.totalChunks;
    _coveredRanges = loaded.summary.coveredRanges;
    _activeModel = loaded.summary.model;
    _activeProvider = AiSubtitleProvider.fromWire(loaded.summary.provider);

    final List<String> fmtWarnings = <String>[...loaded.transcript.warnings];
    final List<AiFormattedCue> formatted = formatAiTranscript(
      loaded.transcript,
      options: AiFormatTranscriptOptions.fromConfig(_config),
      warnings: fmtWarnings,
    );
    _activeFormattedCues = List<AiFormattedCue>.unmodifiable(formatted);
    _warnings = List<String>.unmodifiable(fmtWarnings);
    _phase = isPartial
        ? AiSubtitleSessionPhase.idle
        : AiSubtitleSessionPhase.completed;
    _errorMessage = null;

    await _deliverOrDeferPush(
      _PendingSubtitlePush(
        cues: formatted,
        isProgressive: _hasExistingAiTrack,
        isFinal: !isPartial,
        coveredRanges: _coveredRanges,
        cacheKey: key,
      ),
    );
    _notifySafe();
  }

  Future<void> _startJob({
    required AiVideoAudioSource source,
    required AiSubtitleCacheMediaIdentity identity,
    required String cacheKey,
    required bool resumeIfPartial,
    required bool isRegen,
  }) async {
    // 1. Complete cache hit (when not regenerating).
    if (!isRegen) {
      final AiCompleteCacheRecord? existingComplete = cacheStore.readComplete(
        cacheKey,
      );
      if (existingComplete != null) {
        await _loadAndApplyCached(cacheKey, isPartial: false);
        return;
      }
    }

    try {
      validateAiAudioSourceDuration(
        isLive: source.isLive,
        durationSec: source.durationSec,
      );
    } on AiAudioExtractionException catch (err) {
      _phase = AiSubtitleSessionPhase.error;
      _errorMessage = _redact(err.message);
      _notifySafe();
      return;
    }

    _cancelActiveJobInternal(resetTrackState: false);
    final int gen = ++_jobGeneration;
    _activeCacheKey = cacheKey;
    _isRegenRun = isRegen;
    _hadCompleteBeforeRegen =
        isRegen && cacheStore.readComplete(cacheKey) != null;
    _partialAppliedDuringRegen = false;
    _errorMessage = null;
    _warnings = const <String>[];
    _rateLimitWaitSeconds = null;
    _phase = AiSubtitleSessionPhase.preparing;

    final double durationSec = source.durationSec!;
    final AiSubtitleEffectiveAudioFormat effectiveFormat =
        resolveEffectiveAudioFormatForRoute(_config, _config.provider);
    final bool useWholeAudio =
        _config.audioUploadMode == AiSubtitleAudioUploadMode.wholeAudio &&
        _config.deliveryMode == AiSubtitleDeliveryMode.complete &&
        AiChunkGrid.canUseWholeAudio(
          durationSec: durationSec,
          format: effectiveFormat,
          maxUploadMb: _config.maxUploadMb,
        );

    final AiChunkGrid grid = AiChunkGrid.build(
      durationSec: durationSec,
      chunkSeconds: _config.chunkSeconds,
      wholeAudio: useWholeAudio,
    );

    final AiSubtitleAudioUploadMode effectiveUploadMode = useWholeAudio
        ? AiSubtitleAudioUploadMode.wholeAudio
        : AiSubtitleAudioUploadMode.chunks;

    // 2. Resume compatible partial cache (works across Playback Window -> Progressive -> Complete).
    AiPartialCacheRecord? partialRecord;
    if (resumeIfPartial && !isRegen) {
      final AiPartialCacheRecord? existing = cacheStore.readPartial(
        cacheKey,
        regen: false,
      );
      if (existing != null &&
          arePartialPlansCompatible(
            existing,
            audioUploadMode: effectiveUploadMode,
            durationSec: durationSec,
            chunkSeconds: grid.chunkSeconds,
            overlapSec: grid.overlapSec,
            expectedPlan: grid.specs,
          )) {
        partialRecord = existing;
      }
    }

    if (partialRecord == null) {
      final int nowMs = _clock().millisecondsSinceEpoch;
      final AiCacheEntryMeta meta = AiCacheEntryMeta.fromIdentity(
        identity: identity,
        sourceLanguage: _config.language,
        provider: _config.provider.wireName,
        model: _config.modelFor(_config.provider),
        updatedAtMs: nowMs,
      );
      partialRecord = AiPartialCacheRecord(
        key: cacheKey,
        meta: meta,
        audioUploadMode: effectiveUploadMode,
        durationSec: durationSec,
        chunkSeconds: grid.chunkSeconds,
        overlapSec: grid.overlapSec,
        plan: grid.specs,
        completedParts: const <int, AiPartialChunkEntry>{},
        updatedAtMs: nowMs,
      );
    }
    _activePartialRecord = partialRecord;
    _completedChunks = partialRecord.completedParts.length;
    _totalChunks = grid.length;
    _coveredRanges = partialRecord.coveredRanges;

    final AiCancellationToken masterToken = AiCancellationToken();
    _jobCancelToken = masterToken;
    keepAlive.attachCancellationToken(masterToken);

    final AiSubtitleRouteRouter router = _routerFactory(
      config: _config,
      keyPools: _keyPools,
      customBaseUrl: _customBaseUrl,
      onRouteEvent: (AiRouteEvent event) => _handleRouteEvent(gen, event),
    );
    _router = router;
    _keyHealthSnapshot = router.snapshotKeyHealth();

    final double initialPosSec = math.max(
      0.0,
      (playerSink.positionMs ?? 0) / 1000.0,
    );
    final AiChunkWindowScheduler scheduler = AiChunkWindowScheduler(
      grid: grid,
      deliveryMode: _config.deliveryMode,
      windowBackSeconds: _config.windowBackSeconds,
      windowAheadSeconds: _config.windowAheadSeconds,
      prioritizeCurrentPosition: _config.prioritizeCurrentPosition,
      initialPositionSec: initialPosSec,
      initialIsPlaying: playerSink.isPlaying,
      initialCompletedIndices: partialRecord.completedParts.keys,
      seekDebounce: seekDebounce,
      pauseSuspendDelay: pauseSuspendDelay,
      timerFactory: _timerFactory,
      onWakeWorkers: _wakeWorkers,
      onSuspendStateChanged: (bool suspended) =>
          _handleSchedulerSuspended(gen, suspended),
    );
    _scheduler = scheduler;

    // Emit already-cached partial islands immediately in progressive modes.
    if (partialRecord.completedParts.isNotEmpty &&
        scheduler.shouldDeliverProgressiveCues) {
      _emitPartialSnapshot(partialRecord, forceImmediate: true);
    }

    _phase = AiSubtitleSessionPhase.running;
    _notifySafe();
    unawaited(
      keepAlive.startOrUpdate(
        title: identity.mediaTitle,
        text: 'Transcribing $_completedChunks/$_totalChunks',
        percent: percent,
      ),
    );

    final Future<void> runFuture = _runWorkers(
      gen: gen,
      source: source,
      cacheKey: cacheKey,
      isRegen: isRegen,
      masterToken: masterToken,
      router: router,
      scheduler: scheduler,
    );
    _activeJobFuture = runFuture;
    await runFuture;
  }

  void _handleRouteEvent(int gen, AiRouteEvent event) {
    if (_disposed || gen != _jobGeneration) return;
    _lastRouteEvent = AiRouteEvent(
      provider: event.provider,
      keyId: event.keyId,
      keyLabel: event.keyLabel,
      kind: event.kind,
      message: _redact(event.message),
      waitSeconds: event.waitSeconds,
    );
    _keyHealthSnapshot = _router?.snapshotKeyHealth() ?? _keyHealthSnapshot;
    if (event.kind == AiRouteEventKind.waitingForCooldown) {
      _phase = AiSubtitleSessionPhase.waitingRateLimit;
      _rateLimitWaitSeconds = event.waitSeconds;
    } else if (event.kind == AiRouteEventKind.switchedCandidate) {
      _activeProvider = event.provider;
      _activeKeyLabel = event.keyLabel;
      _activeModel = _config.modelFor(event.provider);
    }
    _notifySafe();
  }

  void _handleSchedulerSuspended(int gen, bool suspended) {
    if (_disposed || gen != _jobGeneration) return;
    if (suspended) {
      _phase = AiSubtitleSessionPhase.suspendedIdle;
      // Release Android foreground service when paused long-term.
      unawaited(keepAlive.stop());
      _notifySafe();
    } else {
      if (_phase == AiSubtitleSessionPhase.suspendedIdle) {
        _phase = AiSubtitleSessionPhase.running;
        unawaited(
          keepAlive.startOrUpdate(
            title: _identity?.mediaTitle ?? 'AI Subtitles',
            text: 'Transcribing $_completedChunks/$_totalChunks',
            percent: percent,
          ),
        );
        _notifySafe();
      }
      _wakeWorkers();
    }
  }

  void _wakeWorkers() {
    if (_wakeSignals.isEmpty) return;
    final List<Completer<void>> pending = _wakeSignals.toList();
    _wakeSignals.clear();
    for (final Completer<void> wake in pending) {
      if (!wake.isCompleted) wake.complete();
    }
  }

  Future<void> _waitForWake(AiCancellationToken masterToken) async {
    final Completer<void> wake = Completer<void>();
    _wakeSignals.add(wake);
    final void Function() unlink = masterToken.onCancel(() {
      if (!wake.isCompleted) wake.complete();
    });
    try {
      await wake.future;
    } finally {
      unlink();
      _wakeSignals.remove(wake);
    }
  }

  Future<void> _runWorkers({
    required int gen,
    required AiVideoAudioSource source,
    required String cacheKey,
    required bool isRegen,
    required AiCancellationToken masterToken,
    required AiSubtitleRouteRouter router,
    required AiChunkWindowScheduler scheduler,
  }) async {
    final List<Object?> errors = <Object?>[];
    AiVideoAudioSource activeSource = source;
    final int workerCount = _config.parallelRequests.clamp(1, 3);
    final Directory tempRoot =
        _tempDirFactory?.call() ??
        Directory.systemTemp.createTempSync('fushi_ai_subs_');
    final bool ownsTempRoot = _tempDirFactory == null;

    Future<void> workerLoop() async {
      while (!masterToken.isCancelled &&
          gen == _jobGeneration &&
          !scheduler.isAllCompleted) {
        final AiClaimedChunk? claimed = scheduler.claimNextChunk();
        if (claimed == null) {
          if (scheduler.isAllCompleted) break;
          await _waitForWake(masterToken);
          continue;
        }

        // Link per-chunk token to master token so EITHER seek cancellation OR
        // master job cancel aborts FFmpeg + HTTP immediately.
        final AiCancellationToken linkedToken = AiCancellationToken();
        final void Function() unlinkMaster = masterToken.onCancel(
          linkedToken.cancel,
        );
        final void Function() unlinkChunk = claimed.token.onCancel(
          linkedToken.cancel,
        );
        final List<ExtractedAiAudioChunk> extractedFiles =
            <ExtractedAiAudioChunk>[];

        try {
          final AiChunkPlanSpec spec = claimed.spec;
          List<ExtractedAiAudioChunk> chunks;
          try {
            chunks = await extractor.extractChunkForRoute(
              config: _config,
              provider: _config.provider,
              outputDirectory: tempRoot.path,
              startSec: spec.offsetSec,
              durationSec: spec.durationSec,
              isLive: activeSource.isLive,
              sourceDurationSec: activeSource.durationSec,
              inputLease: activeSource.inputLease,
              cancelToken: linkedToken,
            );
          } on AiAudioExtractionException catch (err) {
            final AiVideoAudioSource? refreshed = await activeSource
                .refreshOnStreamError(
                  sabrOrForbidden:
                      err.message.contains('403') ||
                      err.message.contains('410') ||
                      err.message.toLowerCase().contains('sabr'),
                  cancelToken: linkedToken,
                  tempDir: tempRoot,
                );
            if (refreshed == null) rethrow;
            activeSource = refreshed;
            chunks = await extractor.extractChunkForRoute(
              config: _config,
              provider: _config.provider,
              outputDirectory: tempRoot.path,
              startSec: spec.offsetSec,
              durationSec: spec.durationSec,
              isLive: activeSource.isLive,
              sourceDurationSec: activeSource.durationSec,
              inputLease: activeSource.inputLease,
              cancelToken: linkedToken,
            );
          }
          extractedFiles.addAll(chunks);

          AiRawTranscript chunkTranscript;
          AiRoutedTranscriptionResult? lastRouted;

          if (chunks.length == 1) {
            final ExtractedAiAudioChunk part = chunks.first;
            final List<int> bytes = await File(part.filePath).readAsBytes();
            final AiRoutedTranscriptionResult routed = await router
                .transcribeAudioBytes(
                  audioBytes: bytes,
                  ext: part.format.ext,
                  mimeType: part.format.mimeType,
                  cancelToken: linkedToken,
                  onWaitTick: (Duration remaining) {
                    if (gen != _jobGeneration || _disposed) return;
                    final int secs = math.max(
                      1,
                      (remaining.inMilliseconds / 1000.0).ceil(),
                    );
                    _rateLimitWaitSeconds = secs;
                    _phase = AiSubtitleSessionPhase.waitingRateLimit;
                    unawaited(
                      keepAlive.startOrUpdate(
                        title: _identity?.mediaTitle ?? 'AI Subtitles',
                        text: 'Waiting for rate limit (${secs}s)',
                        percent: percent,
                      ),
                    );
                    _notifySafe();
                  },
                );
            chunkTranscript = routed.transcript;
            lastRouted = routed;
          } else {
            // Reintegrate binary-split FLAC/WAV sub-parts without double offset.
            final List<AiSubPartTranscript> subParts = <AiSubPartTranscript>[];
            for (int i = 0; i < chunks.length; i++) {
              final ExtractedAiAudioChunk part = chunks[i];
              final List<int> bytes = await File(part.filePath).readAsBytes();
              final AiRoutedTranscriptionResult routed = await router
                  .transcribeAudioBytes(
                    audioBytes: bytes,
                    ext: part.format.ext,
                    mimeType: part.format.mimeType,
                    cancelToken: linkedToken,
                    onWaitTick: (Duration remaining) {
                      if (gen != _jobGeneration || _disposed) return;
                      final int secs = math.max(
                        1,
                        (remaining.inMilliseconds / 1000.0).ceil(),
                      );
                      _rateLimitWaitSeconds = secs;
                      _phase = AiSubtitleSessionPhase.waitingRateLimit;
                      _notifySafe();
                    },
                  );
              lastRouted = routed;
              subParts.add(
                AiSubPartTranscript(
                  subIndex: i,
                  part: AiChunkTranscriptPart(
                    offsetSec: part.startSec,
                    durationSec: part.durationSec,
                    transcript: routed.transcript,
                  ),
                ),
              );
            }
            chunkTranscript = mergeSubPartsRelative(spec.offsetSec, subParts);
          }

          if (lastRouted != null && gen == _jobGeneration) {
            _activeProvider = lastRouted.usedProvider;
            _activeModel = lastRouted.usedModel;
            _activeKeyLabel = lastRouted.usedKeyLabel;
            _keyHealthSnapshot = router.snapshotKeyHealth();
            _rateLimitWaitSeconds = null;
            if (_phase == AiSubtitleSessionPhase.waitingRateLimit) {
              _phase = AiSubtitleSessionPhase.running;
            }
          }

          if (masterToken.isCancelled || gen != _jobGeneration) {
            scheduler.markFailedOrCancelled(spec.index);
            break;
          }

          // Persist completed chunk immediately into the SAME PartialCacheRecord
          // even if key pool or fallback provider switched mid-video.
          final int nowMs = _clock().millisecondsSinceEpoch;
          final AiPartialCacheRecord currentPartial = _activePartialRecord!;
          final Map<int, AiPartialChunkEntry> updatedParts =
              Map<int, AiPartialChunkEntry>.from(currentPartial.completedParts);
          updatedParts[spec.index] = AiPartialChunkEntry(
            index: spec.index,
            offsetSec: spec.offsetSec,
            durationSec: spec.durationSec,
            transcript: chunkTranscript,
            completedAtMs: nowMs,
          );
          final AiPartialCacheRecord updatedRecord = currentPartial.copyWith(
            meta: currentPartial.meta.copyWith(
              detectedLanguage:
                  chunkTranscript.language ??
                  currentPartial.meta.detectedLanguage,
              updatedAtMs: nowMs,
            ),
            completedParts: updatedParts,
            updatedAtMs: nowMs,
          );
          _activePartialRecord = updatedRecord;
          cacheStore.writePartial(updatedRecord, regen: isRegen);

          scheduler.markCompleted(spec.index);
          _completedChunks = updatedRecord.completedParts.length;
          _coveredRanges = updatedRecord.coveredRanges;

          if (!scheduler.isSuspended) {
            unawaited(
              keepAlive.startOrUpdate(
                title: _identity?.mediaTitle ?? 'AI Subtitles',
                text: 'Transcribing $_completedChunks/$_totalChunks',
                percent: percent,
              ),
            );
          }

          if (scheduler.isAllCompleted) {
            final AiCompleteCacheRecord complete = cacheStore
                .promotePartialToComplete(updatedRecord);
            _activePartialRecord = null;
            _isRegenRun = false;
            _partialAppliedDuringRegen = false;
            _activeMergedTranscript = complete.transcript;
            _coveredRanges = <AiSubtitleTimeRange>[
              AiSubtitleTimeRange(0.0, complete.durationSec),
            ];
            _phase = AiSubtitleSessionPhase.completed;
            _rateLimitWaitSeconds = null;
            _refreshCachedTrackList();
            final List<String> fmtWarnings = <String>[
              ...complete.transcript.warnings,
            ];
            final List<AiFormattedCue> formatted = formatAiTranscript(
              complete.transcript,
              options: AiFormatTranscriptOptions.fromConfig(_config),
              warnings: fmtWarnings,
            );
            _activeFormattedCues = List<AiFormattedCue>.unmodifiable(formatted);
            _warnings = List<String>.unmodifiable(fmtWarnings);
            await _deliverOrDeferPush(
              _PendingSubtitlePush(
                cues: formatted,
                isProgressive: _hasExistingAiTrack,
                isFinal: true,
                coveredRanges: _coveredRanges,
                cacheKey: cacheKey,
              ),
            );
            unawaited(keepAlive.stop());
            _notifySafe();
            _wakeWorkers();
            break;
          } else if (scheduler.shouldDeliverProgressiveCues) {
            _emitPartialSnapshot(updatedRecord, forceImmediate: false);
          }
          _notifySafe();
        } on AiCancelledException catch (err) {
          scheduler.markFailedOrCancelled(claimed.spec.index);
          if (masterToken.isCancelled) {
            errors.add(err);
            break;
          }
          // Out-of-window seek cancellation: keep job alive and pick next chunk.
          continue;
        } catch (err) {
          scheduler.markFailedOrCancelled(claimed.spec.index);
          errors.add(err);
          // Trigger cascade stop so a fatal error stops sibling workers promptly.
          masterToken.cancel();
          _wakeWorkers();
          break;
        } finally {
          unlinkMaster();
          unlinkChunk();
          for (final ExtractedAiAudioChunk part in extractedFiles) {
            try {
              final File f = File(part.filePath);
              if (f.existsSync()) f.deleteSync();
            } catch (_) {}
          }
        }
      }
    }

    try {
      await Future.wait<void>(<Future<void>>[
        for (int i = 0; i < workerCount; i++) workerLoop(),
      ]);

      if (gen != _jobGeneration) return;

      if (masterToken.isCancelled && errors.isEmpty) {
        errors.add(const AiCancelledException('Cancelled'));
      }

      final AiJobFailureSelection? failure = selectJobFailure(errors);
      if (failure != null) {
        unawaited(keepAlive.stop());
        if (failure.isCancelled) {
          if (_phase != AiSubtitleSessionPhase.cancelled) {
            _phase = AiSubtitleSessionPhase.cancelled;
          }
          if (isRegen) {
            cacheStore.deleteRegenPartial(cacheKey);
            if (shouldRestoreCompleteTrackAfterRegenerateCancel(
              ignoreCache: isRegen,
              hadCompleteBefore: _hadCompleteBeforeRegen,
              partialApplied: _partialAppliedDuringRegen,
            )) {
              await _restoreCompleteAfterRegenerateCancel(cacheKey);
            }
          }
        } else {
          _phase = AiSubtitleSessionPhase.error;
          _errorMessage = _redact(failure.message);
        }
        _refreshCachedTrackList();
        _notifySafe();
      }
    } finally {
      if (ownsTempRoot) {
        try {
          if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
        } catch (_) {}
      }
      if (gen == _jobGeneration) {
        _activeJobFuture = null;
      }
    }
  }

  void _emitPartialSnapshot(
    AiPartialCacheRecord record, {
    required bool forceImmediate,
  }) {
    if (record.completedParts.isEmpty) return;
    final List<AiChunkTranscriptPart> parts = <AiChunkTranscriptPart>[
      for (final AiPartialChunkEntry entry in record.completedParts.values)
        AiChunkTranscriptPart(
          offsetSec: entry.offsetSec,
          durationSec: entry.durationSec,
          transcript: entry.transcript,
        ),
    ];
    final AiMergedTranscript merged = mergeTranscriptChunks(parts);
    final List<String> fmtWarnings = <String>[...merged.warnings];
    List<AiFormattedCue> formatted;
    try {
      formatted = formatAiTranscript(
        merged,
        options: AiFormatTranscriptOptions.fromConfig(_config),
        warnings: fmtWarnings,
      );
    } on AiSubtitleFormatException {
      return;
    }

    _activeMergedTranscript = merged;
    _activeFormattedCues = List<AiFormattedCue>.unmodifiable(formatted);
    _warnings = List<String>.unmodifiable(fmtWarnings);
    _coveredRanges = record.coveredRanges;

    final _PendingSubtitlePush push = _PendingSubtitlePush(
      cues: formatted,
      isProgressive: _hasExistingAiTrack,
      isFinal: false,
      coveredRanges: _coveredRanges,
      cacheKey: record.key,
      isPartialApply: true,
    );

    if (forceImmediate) {
      _cancelReloadTimer();
      _queuedReloadPush = null;
      unawaited(_deliverOrDeferPush(push));
      return;
    }
    _evaluateAndScheduleReload(push);
  }

  void _evaluateAndScheduleReload(_PendingSubtitlePush push) {
    final DateTime now = _clock();
    _pendingQueuedAt ??= now;
    final int elapsedSinceQueuedMs = now
        .difference(_pendingQueuedAt!)
        .inMilliseconds;
    final int elapsedSinceLastPushMs = _lastPushAt == null
        ? kAiProgressiveCoalesceMs
        : now.difference(_lastPushAt!).inMilliseconds;
    final double posSec = math.max(0.0, (playerSink.positionMs ?? 0) / 1000.0);
    final double subDelaySec = playerSink.delayMs / 1000.0;

    final AiProgressiveReloadDecision decision =
        evaluateProgressiveReloadPolicy(
          lookupEngaged: _lookupOverlayActive?.value ?? false,
          hasExistingAiTrack: _hasExistingAiTrack,
          aiTrackVisible: _trackSlot != AiSubtitleTrackSlot.none,
          isPlaying: playerSink.isPlaying,
          hasActiveSubtitleText: playerSink.hasActivePrimarySubtitle,
          positionSec: posSec,
          subDelaySec: subDelaySec,
          loadedRanges: _loadedRanges,
          pendingRanges: push.coveredRanges,
          isFinal: push.isFinal,
          elapsedSinceQueuedMs: elapsedSinceQueuedMs,
          elapsedSinceLastPushMs: elapsedSinceLastPushMs,
        );

    switch (decision.action) {
      case AiProgressiveReloadAction.blockedLookup:
        _queuedReloadPush = push;
        unawaited(_deferredUpdater.push(push));
        break;
      case AiProgressiveReloadAction.applyNow:
        _cancelReloadTimer();
        _queuedReloadPush = null;
        _pendingQueuedAt = null;
        unawaited(_deliverOrDeferPush(push));
        break;
      case AiProgressiveReloadAction.wait:
        _queuedReloadPush = push;
        _cancelReloadTimer();
        final int? waitMs = decision.waitMs;
        if (waitMs != null) {
          final AiSchedulerTimerFactory factory =
              _timerFactory ??
              (Duration delay, void Function() cb) {
                final Timer t = Timer(delay, cb);
                return t.cancel;
              };
          _reloadTimerCancel = factory(Duration(milliseconds: waitMs), () {
            _reloadTimerCancel = null;
            if (_disposed) return;
            final _PendingSubtitlePush? pending = _queuedReloadPush;
            if (pending != null) {
              _evaluateAndScheduleReload(pending);
            }
          });
        }
        break;
    }
  }

  Future<void> _deliverOrDeferPush(_PendingSubtitlePush push) async {
    await _deferredUpdater.push(push);
    _notifySafe();
  }

  void _applyPendingPush(_PendingSubtitlePush push) {
    if (_disposed) return;
    final AiProgressiveTrackPlan plan = resolveProgressiveTrackState(
      existingSlot: _trackSlot,
      autoActivateTrack: _config.autoActivateTrack,
      subsHidden: _subsHidden,
    );

    final List<AudioCue> audioCues = formattedCuesToAudioCues(
      push.cues,
      bookKey: 'ai_subtitles:${push.cacheKey}',
    );

    if (plan.selectPrimary) {
      _trackSlot = AiSubtitleTrackSlot.primary;
      playerSink.applyPrimaryCues(
        audioCues,
        isProgressive: push.isProgressive && _hasExistingAiTrack,
      );
      _hasExistingAiTrack = true;
    } else if (plan.selectSecondary) {
      _trackSlot = AiSubtitleTrackSlot.secondary;
      playerSink.applySecondaryCues(
        audioCues,
        isProgressive: push.isProgressive && _hasExistingAiTrack,
      );
      _hasExistingAiTrack = true;
    } else {
      // User turned AI subtitle off; keep track slot as none and never steal focus.
      _trackSlot = AiSubtitleTrackSlot.none;
    }

    _loadedRanges = push.coveredRanges;
    _lastPushAt = _clock();
    if (push.isPartialApply && _isRegenRun) {
      _partialAppliedDuringRegen = true;
    }
  }

  void _cancelReloadTimer() {
    _reloadTimerCancel?.call();
    _reloadTimerCancel = null;
  }

  /// Synchronous, non-blocking teardown guaranteed safe during video exit.
  ///
  /// Each completed chunk is already atomically flushed to `partial/<key>.json`
  /// on completion, so `dispose()` never awaits disk or network I/O.
  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _lookupOverlayActive?.removeListener(_onLookupOverlayChanged);
    _cancelReloadTimer();
    _queuedReloadPush = null;
    _deferredUpdater.clear();
    _jobCancelToken?.cancel();
    _scheduler?.dispose();
    _router?.close();
    _wakeWorkers();
    unawaited(keepAlive.stop());
    keepAlive.dispose();
    super.dispose();
  }
}

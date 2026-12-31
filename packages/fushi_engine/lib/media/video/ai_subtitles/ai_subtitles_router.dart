/// Smart multi-key pool and ordered fallback-provider router with per-key
/// cooldown, `priority` / `roundRobin` intra-provider selection, and strict
/// cross-provider priority.
library;

import 'dart:math' as math;

import 'package:meta/meta.dart';

import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_config.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_providers.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_rate_limit.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_transcript.dart';

const int kAiRouterHardAttemptCap = 64;

/// Non-secret health snapshot for a single key entry in the router.
@immutable
class AiProviderKeyHealth {
  const AiProviderKeyHealth({
    required this.provider,
    required this.keyId,
    required this.label,
    this.cooldownUntil,
    this.sessionDisabledReason,
  });

  final AiSubtitleProvider provider;
  final String keyId;
  final String label;
  final DateTime? cooldownUntil;
  final String? sessionDisabledReason;

  bool isHealthyAt(DateTime now) {
    if (sessionDisabledReason != null) return false;
    final DateTime? until = cooldownUntil;
    return until == null || !until.isAfter(now);
  }
}

/// Successful routed transcription result. Never contains raw API keys.
@immutable
class AiRoutedTranscriptionResult {
  const AiRoutedTranscriptionResult({
    required this.transcript,
    required this.usedProvider,
    required this.usedModel,
    required this.usedKeyId,
    required this.usedKeyLabel,
    required this.routeLabel,
  });

  final AiRawTranscript transcript;
  final AiSubtitleProvider usedProvider;
  final String usedModel;
  final String usedKeyId;
  final String usedKeyLabel;
  final String routeLabel;
}

/// Diagnostic event kinds emitted by [AiSubtitleRouteRouter].
enum AiRouteEventKind {
  keyRateLimited,
  keyDisabled,
  waitingForCooldown,
  switchedCandidate,
}

/// Redacted routing event suitable for UI status/telemetry.
@immutable
class AiRouteEvent {
  const AiRouteEvent({
    required this.provider,
    required this.keyId,
    required this.keyLabel,
    required this.kind,
    required this.message,
    this.waitSeconds,
  });

  final AiSubtitleProvider provider;
  final String keyId;
  final String keyLabel;
  final AiRouteEventKind kind;
  final String message;
  final int? waitSeconds;
}

class _RouteCandidate {
  const _RouteCandidate({
    required this.provider,
    required this.entry,
    required this.isSyntheticLocal,
  });

  final AiSubtitleProvider provider;
  final AiProviderKeyEntry entry;
  final bool isSyntheticLocal;

  String get routeKey => '${provider.wireName}:${entry.id}';
}

/// Routes transcription requests across each provider's ordered key pool and
/// optional fallback provider chain.
///
/// Selection guarantees:
/// - **Across providers**: ALWAYS strict priority (`config.provider` before
///   each entry of `config.fallbackProviders`).
/// - **Within healthy keys of the SAME provider**:
///   - [AiKeyPoolStrategy.priority]: always picks the first healthy key.
///   - [AiKeyPoolStrategy.roundRobin]: rotates across healthy keys on each
///     request (`#1 -> #2 -> #3 -> #1`), skipping keys in cooldown or disabled.
class AiSubtitleRouteRouter {
  AiSubtitleRouteRouter({
    required AiSubtitlesConfig config,
    required Map<AiSubtitleProvider, List<AiProviderKeyEntry>> keyPools,
    this.customBaseUrl,
    AiSubtitleProviderClient? client,
    AiRateLimitGate? rateLimitGate,
    DateTime Function()? clock,
    this.onRouteEvent,
  }) : _config = config.clamped(),
       _keyPools =
           Map<AiSubtitleProvider, List<AiProviderKeyEntry>>.unmodifiable(<
             AiSubtitleProvider,
             List<AiProviderKeyEntry>
           >{
             for (final MapEntry<AiSubtitleProvider, List<AiProviderKeyEntry>> e
                 in keyPools.entries)
               e.key: List<AiProviderKeyEntry>.unmodifiable(e.value),
           }),
       _client = client ?? AiSubtitleProviderClient(clock: clock),
       _ownsClient = client == null,
       _rateLimitGate = rateLimitGate ?? AiRateLimitGate(clock: clock),
       _clock = clock ?? DateTime.now,
       _allSecrets = _collectSecrets(keyPools);

  final AiSubtitlesConfig _config;
  final Map<AiSubtitleProvider, List<AiProviderKeyEntry>> _keyPools;
  final String? customBaseUrl;
  final AiSubtitleProviderClient _client;
  final bool _ownsClient;
  final AiRateLimitGate _rateLimitGate;
  final DateTime Function() _clock;
  final void Function(AiRouteEvent event)? onRouteEvent;
  final List<String> _allSecrets;

  final Map<String, DateTime> _cooldownUntil = <String, DateTime>{};
  final Map<String, String> _sessionDisabledReason = <String, String>{};
  final Map<AiSubtitleProvider, int> _roundRobinCursor =
      <AiSubtitleProvider, int>{};

  static List<String> _collectSecrets(
    Map<AiSubtitleProvider, List<AiProviderKeyEntry>> pools,
  ) {
    final Set<String> secrets = <String>{};
    for (final List<AiProviderKeyEntry> entries in pools.values) {
      for (final AiProviderKeyEntry entry in entries) {
        final String key = entry.apiKey.trim();
        if (key.isNotEmpty) secrets.add(key);
      }
    }
    return List<String>.unmodifiable(secrets);
  }

  /// Releases the owned HTTP client (if created internally).
  void close() {
    if (_ownsClient) _client.close();
  }

  List<_RouteCandidate> _candidatesForProvider(AiSubtitleProvider provider) {
    final List<AiProviderKeyEntry> pool =
        _keyPools[provider] ?? const <AiProviderKeyEntry>[];
    final List<_RouteCandidate> active = <_RouteCandidate>[
      for (final AiProviderKeyEntry entry in pool)
        if (entry.enabled)
          _RouteCandidate(
            provider: provider,
            entry: entry,
            isSyntheticLocal: false,
          ),
    ];
    if (active.isNotEmpty) return active;

    // Keyless loopback HTTP is valid for the Custom provider.
    if (provider == AiSubtitleProvider.custom && customBaseUrl != null) {
      final Uri? uri = Uri.tryParse(customBaseUrl!.trim());
      if (uri != null && isLoopbackHttpUri(uri)) {
        return const <_RouteCandidate>[
          _RouteCandidate(
            provider: AiSubtitleProvider.custom,
            entry: AiProviderKeyEntry(
              id: 'local-loopback',
              label: 'Local loopback',
              apiKey: '',
            ),
            isSyntheticLocal: true,
          ),
        ];
      }
    }
    return const <_RouteCandidate>[];
  }

  List<_RouteCandidate> _allCandidates() {
    final List<_RouteCandidate> out = <_RouteCandidate>[];
    for (final AiSubtitleProvider provider in _config.orderedProviderChain) {
      out.addAll(_candidatesForProvider(provider));
    }
    return out;
  }

  bool _isHealthy(_RouteCandidate candidate, DateTime now) {
    if (_sessionDisabledReason.containsKey(candidate.routeKey)) return false;
    final DateTime? until = _cooldownUntil[candidate.routeKey];
    return until == null || !until.isAfter(now);
  }

  _RouteCandidate? _selectNextHealthyCandidate(DateTime now) {
    for (final AiSubtitleProvider provider in _config.orderedProviderChain) {
      final List<_RouteCandidate> candidates = _candidatesForProvider(provider);
      if (candidates.isEmpty) continue;

      if (_config.keyPoolStrategy == AiKeyPoolStrategy.priority) {
        for (final _RouteCandidate candidate in candidates) {
          if (_isHealthy(candidate, now)) return candidate;
        }
      } else {
        final int len = candidates.length;
        final int start = (_roundRobinCursor[provider] ?? 0) % len;
        for (int offset = 0; offset < len; offset++) {
          final int idx = (start + offset) % len;
          final _RouteCandidate candidate = candidates[idx];
          if (_isHealthy(candidate, now)) {
            _roundRobinCursor[provider] = (idx + 1) % len;
            return candidate;
          }
        }
      }
    }
    return null;
  }

  /// Returns redacted health snapshots for every enabled candidate in priority order.
  List<AiProviderKeyHealth> snapshotKeyHealth() => <AiProviderKeyHealth>[
    for (final _RouteCandidate c in _allCandidates())
      AiProviderKeyHealth(
        provider: c.provider,
        keyId: c.entry.id,
        label: c.entry.label,
        cooldownUntil: _cooldownUntil[c.routeKey],
        sessionDisabledReason: _sessionDisabledReason[c.routeKey],
      ),
  ];

  void _emitEvent(AiRouteEvent event) {
    onRouteEvent?.call(event);
  }

  /// Transcribes [audioBytes] using the key pool + fallback chain with strict
  /// `HTTP 429` cooldown routing and zero blind retries on fatal errors.
  Future<AiRoutedTranscriptionResult> transcribeAudioBytes({
    required List<int> audioBytes,
    required String ext,
    required String mimeType,
    AiCancellationToken? cancelToken,
    void Function(Duration remaining)? onWaitTick,
    Map<AiSubtitleProvider, String>? modelOverrides,
  }) async {
    final List<_RouteCandidate> all = _allCandidates();
    if (all.isEmpty) {
      throw AiTranscriptionException(
        kind: AiTranscriptionFailureKind.fatal,
        provider: _config.provider,
        message: redactAiSubtitleSecrets(
          'No enabled API keys are configured for '
          '${_config.provider.displayName} or its fallback providers.',
          _allSecrets,
        ),
      );
    }

    final int maxTotalAttempts = math.min(
      kAiRouterHardAttemptCap,
      math.max(1, all.length * (_config.maxRateLimitRetries + 1) + 2),
    );
    int attempts = 0;
    int waitCyclesUsed = 0;
    String? lastErrorMessage;

    while (attempts < maxTotalAttempts) {
      cancelToken?.throwIfCancelled();
      final DateTime now = _clock();
      final _RouteCandidate? candidate = _selectNextHealthyCandidate(now);

      if (candidate == null) {
        // Every candidate is either session-disabled or currently in cooldown.
        DateTime? earliest;
        _RouteCandidate? earliestCandidate;
        for (final _RouteCandidate c in all) {
          if (_sessionDisabledReason.containsKey(c.routeKey)) continue;
          final DateTime? until = _cooldownUntil[c.routeKey];
          if (until == null || !until.isAfter(now)) continue;
          if (earliest == null || until.isBefore(earliest)) {
            earliest = until;
            earliestCandidate = c;
          }
        }

        if (earliest == null || earliestCandidate == null) {
          throw AiTranscriptionException(
            kind: AiTranscriptionFailureKind.fatal,
            provider: _config.provider,
            message: redactAiSubtitleSecrets(
              lastErrorMessage ??
                  'All configured API keys are disabled for this session.',
              _allSecrets,
            ),
          );
        }

        final int waitMs = earliest.difference(now).inMilliseconds;
        final int minWaitSec = math.max(1, (waitMs / 1000.0).ceil());

        if (!_config.rateLimitAutoRetry) {
          throw AiTranscriptionException(
            kind: AiTranscriptionFailureKind.rateLimited,
            statusCode: 429,
            retryAfterSeconds: minWaitSec,
            provider: earliestCandidate.provider,
            message: redactAiSubtitleSecrets(
              'All configured API keys are rate-limited. Next key unlocks in '
              '${minWaitSec}s.',
              _allSecrets,
            ),
          );
        }
        if (minWaitSec > _config.maxRateLimitWaitSeconds) {
          throw AiTranscriptionException(
            kind: AiTranscriptionFailureKind.rateLimited,
            statusCode: 429,
            retryAfterSeconds: minWaitSec,
            provider: earliestCandidate.provider,
            message: redactAiSubtitleSecrets(
              'All configured API keys are in cooldown for at least '
              '${minWaitSec}s (over the ${_config.maxRateLimitWaitSeconds}s '
              'limit). Stopped immediately.',
              _allSecrets,
            ),
          );
        }
        if (waitCyclesUsed >= _config.maxRateLimitRetries) {
          throw AiTranscriptionException(
            kind: AiTranscriptionFailureKind.rateLimited,
            statusCode: 429,
            retryAfterSeconds: minWaitSec,
            provider: earliestCandidate.provider,
            message: redactAiSubtitleSecrets(
              'Rate limit (HTTP 429) persisted after '
              '${_config.maxRateLimitRetries} cooldown wait cycles. Next key '
              'unlocks in ${minWaitSec}s.',
              _allSecrets,
            ),
          );
        }

        waitCyclesUsed++;
        _emitEvent(
          AiRouteEvent(
            provider: earliestCandidate.provider,
            keyId: earliestCandidate.entry.id,
            keyLabel: earliestCandidate.entry.label,
            kind: AiRouteEventKind.waitingForCooldown,
            waitSeconds: minWaitSec,
            message:
                'All keys in cooldown; waiting ${minWaitSec}s for next '
                'available key.',
          ),
        );
        _rateLimitGate.extendPause(Duration(seconds: minWaitSec));
        await _rateLimitGate.waitUntilClear(
          cancelToken: cancelToken,
          onWaitTick: onWaitTick,
        );
        continue;
      }

      attempts++;
      final AiValidatedTranscriptionRequest validated;
      try {
        validated = validateTranscriptionRequest(
          config: _config,
          provider: candidate.provider,
          apiKey: candidate.isSyntheticLocal ? null : candidate.entry.apiKey,
          accountId: candidate.entry.accountId,
          customBaseUrl: customBaseUrl,
          modelOverride: modelOverrides?[candidate.provider],
        );
      } on AiSubtitleValidationException catch (error) {
        final String redacted = redactAiSubtitleSecrets(
          error.message,
          _allSecrets,
        );
        _sessionDisabledReason[candidate.routeKey] = redacted;
        lastErrorMessage = redacted;
        _emitEvent(
          AiRouteEvent(
            provider: candidate.provider,
            keyId: candidate.entry.id,
            keyLabel: candidate.entry.label,
            kind: AiRouteEventKind.keyDisabled,
            message: redacted,
          ),
        );
        continue;
      }

      try {
        final AiRawTranscript transcript = await _client.transcribeAudioBytes(
          request: validated,
          audioBytes: audioBytes,
          ext: ext,
          mimeType: mimeType,
          secretsToRedact: _allSecrets,
          cancelToken: cancelToken,
        );
        return AiRoutedTranscriptionResult(
          transcript: transcript,
          usedProvider: candidate.provider,
          usedModel: validated.model,
          usedKeyId: candidate.entry.id,
          usedKeyLabel: candidate.entry.label,
          routeLabel: validated.routeLabel,
        );
      } on AiCancelledException {
        rethrow;
      } on AiTranscriptionException catch (error) {
        final String safeMessage = redactAiSubtitleSecrets(
          error.message,
          _allSecrets,
        );
        switch (error.kind) {
          case AiTranscriptionFailureKind.cancelled:
            throw AiTranscriptionException(
              kind: AiTranscriptionFailureKind.cancelled,
              message: 'Cancelled',
              provider: candidate.provider,
            );
          case AiTranscriptionFailureKind.rateLimited:
            final int waitSec = math.max(
              1,
              error.retryAfterSeconds ?? _config.rateLimitFallbackWaitSeconds,
            );
            _cooldownUntil[candidate.routeKey] = _clock().add(
              Duration(seconds: waitSec),
            );
            lastErrorMessage = safeMessage;
            _emitEvent(
              AiRouteEvent(
                provider: candidate.provider,
                keyId: candidate.entry.id,
                keyLabel: candidate.entry.label,
                kind: AiRouteEventKind.keyRateLimited,
                waitSeconds: waitSec,
                message: safeMessage,
              ),
            );
            continue;
          case AiTranscriptionFailureKind.authOrQuotaDisabled:
            _sessionDisabledReason[candidate.routeKey] = safeMessage;
            lastErrorMessage = safeMessage;
            _emitEvent(
              AiRouteEvent(
                provider: candidate.provider,
                keyId: candidate.entry.id,
                keyLabel: candidate.entry.label,
                kind: AiRouteEventKind.keyDisabled,
                message: safeMessage,
              ),
            );
            continue;
          case AiTranscriptionFailureKind.fatal:
            throw AiTranscriptionException(
              kind: AiTranscriptionFailureKind.fatal,
              statusCode: error.statusCode,
              provider: candidate.provider,
              message: safeMessage,
            );
        }
      }
    }

    throw AiTranscriptionException(
      kind: AiTranscriptionFailureKind.fatal,
      provider: _config.provider,
      message: redactAiSubtitleSecrets(
        lastErrorMessage ??
            'Stopped after reaching the safety limit of $maxTotalAttempts '
                'routing attempts.',
        _allSecrets,
      ),
    );
  }
}

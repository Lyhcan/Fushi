/// Pure Dart configuration, pre-HTTP validation, and secret redaction for
/// AI speech-to-text (STT) subtitle generation.
///
/// This module intentionally covers audio transcription only (no LLM subtitle
/// translation) and contains zero Flutter, UI, plugin, or `package:fushi`
/// imports. API keys and local custom base URLs are never stored inside
/// [AiSubtitlesConfig] so that the serialized JSON `v1` remains safe for
/// cross-device portable settings sync.
library;

import 'dart:convert';

import 'package:meta/meta.dart';

const String kGroqAiSubtitlesBaseUrl = 'https://api.groq.com/openai/v1';
const String kCloudflareAiSubtitlesBaseUrl =
    'https://api.cloudflare.com/client/v4';
const String kDeepgramAiSubtitlesBaseUrl = 'https://api.deepgram.com/v1';
const String kDeepInfraAiSubtitlesBaseUrl =
    'https://api.deepinfra.com/v1/inference';
const String kOpenRouterAiSubtitlesBaseUrl = 'https://openrouter.ai/api/v1';

const int kAiSubtitlesMaxPromptChars = 896;
const int kAiSubtitlesMaxHeaderValueChars = 1024;
const int kAiSubtitlesMaxApiKeyChars = 4096;
const int kAiSubtitlesMaxModelChars = 200;
const int kAiSubtitlesMaxLanguageChars = 20;

const Set<String> _kForbiddenExtraHeaders = <String>{
  'authorization',
  'host',
  'cookie',
};

const Set<String> _kOpenRouterModelVariants = <String>{
  'free',
  'extended',
  'thinking',
  'online',
  'nitro',
  'floor',
  'exacto',
};

final RegExp _kProviderSlugPattern = RegExp(
  r'^[a-z0-9][a-z0-9._-]*(?:/[a-z0-9][a-z0-9._-]*)*$',
);
final RegExp _kGroqModelPattern = RegExp(r'^[A-Za-z0-9_.-]+$');
final RegExp _kDeepgramModelPattern = RegExp(r'^[A-Za-z0-9_.-]+$');
final RegExp _kDeepInfraModelPattern = RegExp(
  r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$',
);
final RegExp _kCloudflareAccountIdPattern = RegExp(r'^[A-Za-z0-9_-]{8,64}$');
final RegExp _kCloudflareModelPattern = RegExp(
  r'^@?[A-Za-z0-9_.-]+(?:/[A-Za-z0-9_.-]+){1,3}$',
);
final RegExp _kLanguagePattern = RegExp(
  r'^[a-zA-Z]{2,3}(?:[-_][A-Za-z0-9]+)?$',
);
final RegExp _kExtraHeaderPattern = RegExp(
  r'^x-[a-z0-9-]+$',
  caseSensitive: false,
);
final RegExp _kWhisperModelPattern = RegExp(
  r'^(?:openai/)?whisper(?:-|$)',
  caseSensitive: false,
);

final RegExp _kAuthHeaderSecretPattern = RegExp(
  r'\b(authorization|x-api-key)\s*:\s*[^\r\n]*',
  caseSensitive: false,
  multiLine: true,
);
final RegExp _kBearerSecretPattern = RegExp(
  r'''\bBearer\s+[^\s"'`<>]+''',
  caseSensitive: false,
);
final RegExp _kTokenSecretPattern = RegExp(
  r'''\bToken\s+[^\s"'`<>]+''',
  caseSensitive: false,
);
final RegExp _kApiTokenSecretPattern = RegExp(
  r'\b(?:sk-or-v1-|sk-or-|gsk_|dg_|sk-)[A-Za-z0-9._-]{6,}',
);

/// Supported STT providers for AI subtitle transcription.
enum AiSubtitleProvider {
  groq('groq', 'Groq', 'whisper-large-v3-turbo'),
  cloudflare(
    'cloudflare',
    'Cloudflare Workers AI',
    '@cf/openai/whisper-large-v3-turbo',
  ),
  deepgram('deepgram', 'Deepgram', 'nova-3'),
  deepinfra('deepinfra', 'DeepInfra', 'openai/whisper-large-v3-turbo'),
  openrouter('openrouter', 'OpenRouter', 'openai/whisper-large-v3'),
  custom('custom', 'Custom API', 'whisper-1');

  const AiSubtitleProvider(this.wireName, this.displayName, this.defaultModel);

  final String wireName;
  final String displayName;
  final String defaultModel;

  static AiSubtitleProvider? fromWire(Object? raw) {
    if (raw is! String) return null;
    final String normalized = raw.trim().toLowerCase();
    for (final AiSubtitleProvider value in values) {
      if (value.wireName == normalized) return value;
    }
    return null;
  }
}

/// Request route mode for providers supporting both Audio Transcriptions and
/// audio-capable Chat Completions.
enum AiSubtitleRouteMode {
  transcriptions('transcriptions'),
  chat('chat');

  const AiSubtitleRouteMode(this.wireName);

  final String wireName;

  static AiSubtitleRouteMode fromWire(
    Object? raw, {
    AiSubtitleRouteMode fallback = AiSubtitleRouteMode.transcriptions,
  }) {
    if (raw is! String) return fallback;
    final String normalized = raw.trim().toLowerCase();
    for (final AiSubtitleRouteMode value in values) {
      if (value.wireName == normalized) return value;
    }
    return fallback;
  }
}

/// User-selectable compressed/lossless audio format for non-chat STT routes.
///
/// Defaults to [m4a] (AAC 64 kbps 16 kHz mono) so mobile builds do not depend
/// on `libmp3lame`.
enum AiSubtitleAudioFormat {
  m4a('m4a', 'm4a', 'audio/mp4'),
  flac('flac', 'flac', 'audio/flac');

  const AiSubtitleAudioFormat(this.wireName, this.ext, this.mimeType);

  final String wireName;
  final String ext;
  final String mimeType;

  static AiSubtitleAudioFormat? fromWire(Object? raw) {
    if (raw is! String) return null;
    final String normalized = raw.trim().toLowerCase();
    for (final AiSubtitleAudioFormat value in values) {
      if (value.wireName == normalized) return value;
    }
    return null;
  }
}

/// Effective wire audio format required by a provider route (including [wav]
/// for `chat` `input_audio` payloads where mobile lacks `libmp3lame`).
enum AiSubtitleEffectiveAudioFormat {
  m4a('m4a', 'audio/mp4'),
  flac('flac', 'audio/flac'),
  wav('wav', 'audio/wav');

  const AiSubtitleEffectiveAudioFormat(this.ext, this.mimeType);

  final String ext;
  final String mimeType;
}

/// Whether audio is uploaded as chunks or as a single whole-file request.
enum AiSubtitleAudioUploadMode {
  chunks('chunks'),
  wholeAudio('whole_audio');

  const AiSubtitleAudioUploadMode(this.wireName);

  final String wireName;

  static AiSubtitleAudioUploadMode fromWire(
    Object? raw, {
    AiSubtitleAudioUploadMode fallback = AiSubtitleAudioUploadMode.chunks,
  }) {
    if (raw is! String) return fallback;
    final String normalized = raw.trim().toLowerCase();
    for (final AiSubtitleAudioUploadMode value in values) {
      if (value.wireName == normalized) return value;
    }
    return fallback;
  }
}

/// How generated subtitles are scheduled and delivered during playback.
enum AiSubtitleDeliveryMode {
  playbackWindow('playback_window'),
  progressive('progressive'),
  complete('complete');

  const AiSubtitleDeliveryMode(this.wireName);

  final String wireName;

  static AiSubtitleDeliveryMode fromWire(
    Object? raw, {
    AiSubtitleDeliveryMode fallback = AiSubtitleDeliveryMode.playbackWindow,
  }) {
    if (raw is! String) return fallback;
    final String normalized = raw.trim().toLowerCase();
    for (final AiSubtitleDeliveryMode value in values) {
      if (value.wireName == normalized) return value;
    }
    return fallback;
  }
}

/// Cue segmentation strategy preference.
enum AiSubtitleCueBreakMode {
  provider('provider'),
  speech('speech'),
  words('words');

  const AiSubtitleCueBreakMode(this.wireName);

  final String wireName;

  static AiSubtitleCueBreakMode fromWire(
    Object? raw, {
    AiSubtitleCueBreakMode fallback = AiSubtitleCueBreakMode.provider,
  }) {
    if (raw is! String) return fallback;
    final String normalized = raw.trim().toLowerCase();
    for (final AiSubtitleCueBreakMode value in values) {
      if (value.wireName == normalized) return value;
    }
    return fallback;
  }
}

/// Subtitle export container format.
enum AiSubtitleExportFormat {
  srt('srt'),
  vtt('vtt');

  const AiSubtitleExportFormat(this.wireName);

  final String wireName;

  static AiSubtitleExportFormat fromWire(
    Object? raw, {
    AiSubtitleExportFormat fallback = AiSubtitleExportFormat.srt,
  }) {
    if (raw is! String) return fallback;
    final String normalized = raw.trim().toLowerCase();
    for (final AiSubtitleExportFormat value in values) {
      if (value.wireName == normalized) return value;
    }
    return fallback;
  }
}

/// 3-level automatic AI subtitle generation policy.
enum AiSubtitleAutomationMode {
  off('off'),
  missing('missing'),
  always('always');

  const AiSubtitleAutomationMode(this.wireName);

  final String wireName;

  static AiSubtitleAutomationMode fromWire(
    Object? raw, {
    AiSubtitleAutomationMode fallback = AiSubtitleAutomationMode.off,
  }) {
    if (raw is! String) return fallback;
    final String normalized = raw.trim().toLowerCase();
    for (final AiSubtitleAutomationMode value in values) {
      if (value.wireName == normalized) return value;
    }
    return fallback;
  }
}

/// Key selection strategy within healthy keys of the SAME provider.
///
/// Across different providers (`config.provider` -> `config.fallbackProviders`)
/// routing ALWAYS uses strict priority regardless of this setting.
enum AiKeyPoolStrategy {
  priority('priority'),
  roundRobin('round_robin');

  const AiKeyPoolStrategy(this.wireName);

  final String wireName;

  static AiKeyPoolStrategy fromWire(
    Object? raw, {
    AiKeyPoolStrategy fallback = AiKeyPoolStrategy.priority,
  }) {
    if (raw is! String) return fallback;
    final String normalized = raw.trim().toLowerCase();
    for (final AiKeyPoolStrategy value in values) {
      if (value.wireName == normalized) return value;
    }
    return fallback;
  }
}

/// Request body encoding used by Cloudflare Workers AI models.
enum CloudflareAudioPayloadMode { base64Json, rawAudioMime, rawOctetStream }

/// Single named API key entry stored in a provider's secure key pool.
@immutable
class AiProviderKeyEntry {
  const AiProviderKeyEntry({
    required this.id,
    required this.label,
    required this.apiKey,
    this.accountId,
    this.enabled = true,
  });

  final String id;
  final String label;
  final String apiKey;
  final String? accountId;
  final bool enabled;

  AiProviderKeyEntry copyWith({
    String? id,
    String? label,
    String? apiKey,
    String? accountId,
    bool clearAccountId = false,
    bool? enabled,
  }) => AiProviderKeyEntry(
    id: id ?? this.id,
    label: label ?? this.label,
    apiKey: apiKey ?? this.apiKey,
    accountId: clearAccountId ? null : (accountId ?? this.accountId),
    enabled: enabled ?? this.enabled,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'label': label,
    'apiKey': apiKey,
    if (accountId != null && accountId!.trim().isNotEmpty)
      'accountId': accountId!.trim(),
    'enabled': enabled,
  };

  static AiProviderKeyEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final Object? rawId = raw['id'];
    final Object? rawKey = raw['apiKey'];
    if (rawId is! String || rawId.trim().isEmpty) return null;
    if (rawKey is! String) return null;
    final Object? rawLabel = raw['label'];
    final Object? rawAccountId = raw['accountId'];
    final Object? rawEnabled = raw['enabled'];
    final String? trimmedAccountId =
        rawAccountId is String && rawAccountId.trim().isNotEmpty
        ? rawAccountId.trim()
        : null;
    return AiProviderKeyEntry(
      id: rawId.trim(),
      label: rawLabel is String && rawLabel.trim().isNotEmpty
          ? rawLabel.trim()
          : rawId.trim(),
      apiKey: rawKey.trim(),
      accountId: trimmedAccountId,
      enabled: rawEnabled is bool ? rawEnabled : true,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AiProviderKeyEntry &&
          other.id == id &&
          other.label == label &&
          other.apiKey == apiKey &&
          other.accountId == accountId &&
          other.enabled == enabled;

  @override
  int get hashCode => Object.hash(id, label, apiKey, accountId, enabled);

  /// Never prints [apiKey] so secrets cannot leak through logs or stack traces.
  @override
  String toString() =>
      'AiProviderKeyEntry(id: $id, label: $label, '
      'hasKey: ${apiKey.trim().isNotEmpty}, '
      'hasAccountId: ${accountId != null && accountId!.trim().isNotEmpty}, '
      'enabled: $enabled)';
}

/// Stable route key used for [AiSubtitlesConfig.audioFormatByRoute].
///
/// Intentionally excludes local custom base URLs so portable settings never
/// leak device-local endpoints across synced devices.
String aiSubtitleAudioRouteKey(
  AiSubtitleProvider provider,
  AiSubtitleRouteMode routeMode,
  String model,
) => '${provider.wireName}:${routeMode.wireName}:${model.trim()}';

/// Portable, non-secret configuration for AI STT subtitles (`v1` JSON codec).
///
/// Defaults are calibrated for Groq's real-world Whisper limits. Local custom
/// base URLs (`ai_subtitles_custom_base_url`) and API keys (secure vault) are
/// intentionally kept out of this object.
@immutable
class AiSubtitlesConfig {
  const AiSubtitlesConfig({
    this.provider = AiSubtitleProvider.groq,
    this.fallbackProviders = const <AiSubtitleProvider>[],
    this.keyPoolStrategy = AiKeyPoolStrategy.priority,
    this.modelsByProvider = const <AiSubtitleProvider, String>{},
    this.openRouterRouteMode = AiSubtitleRouteMode.transcriptions,
    this.customRouteMode = AiSubtitleRouteMode.transcriptions,
    this.openRouterProviderPin = '',
    this.openRouterNoFallback = false,
    this.customProviderPin = '',
    this.audioFormatByRoute = const <String, AiSubtitleAudioFormat>{},
    this.audioUploadMode = AiSubtitleAudioUploadMode.chunks,
    this.deliveryMode = AiSubtitleDeliveryMode.playbackWindow,
    this.windowBackSeconds = 60,
    this.windowAheadSeconds = 120,
    this.cueBreakMode = AiSubtitleCueBreakMode.provider,
    this.wordsPerLine = 12,
    this.maxLineLength = 8,
    this.prioritizeCurrentPosition = true,
    this.preferCachedOnLoad = true,
    this.autoActivateTrack = true,
    this.exportFormat = AiSubtitleExportFormat.srt,
    this.autoSaveFile = false,
    this.wordTimestamps = true,
    this.language = '',
    this.vocabularyPrompt = '',
    this.extraHeaders = const <String, String>{},
    this.chunkSeconds = 120,
    this.parallelRequests = 1,
    this.maxUploadMb = 24,
    this.requestTimeoutSeconds = 150,
    this.rateLimitAutoRetry = true,
    this.maxRateLimitRetries = 3,
    this.maxRateLimitWaitSeconds = 300,
    this.rateLimitFallbackWaitSeconds = 20,
    this.automationMode = AiSubtitleAutomationMode.off,
    this.autoDelaySeconds = 5,
    this.autoMaxDurationMinutes = 90,
  });

  static const int schemaVersion = 1;
  static const AiSubtitlesConfig defaults = AiSubtitlesConfig();

  final AiSubtitleProvider provider;
  final List<AiSubtitleProvider> fallbackProviders;
  final AiKeyPoolStrategy keyPoolStrategy;
  final Map<AiSubtitleProvider, String> modelsByProvider;
  final AiSubtitleRouteMode openRouterRouteMode;
  final AiSubtitleRouteMode customRouteMode;
  final String openRouterProviderPin;
  final bool openRouterNoFallback;
  final String customProviderPin;
  final Map<String, AiSubtitleAudioFormat> audioFormatByRoute;
  final AiSubtitleAudioUploadMode audioUploadMode;
  final AiSubtitleDeliveryMode deliveryMode;
  final int windowBackSeconds;
  final int windowAheadSeconds;
  final AiSubtitleCueBreakMode cueBreakMode;
  final int wordsPerLine;
  final int maxLineLength;
  final bool prioritizeCurrentPosition;
  final bool preferCachedOnLoad;
  final bool autoActivateTrack;
  final AiSubtitleExportFormat exportFormat;
  final bool autoSaveFile;
  final bool wordTimestamps;
  final String language;
  final String vocabularyPrompt;
  final Map<String, String> extraHeaders;
  final int chunkSeconds;
  final int parallelRequests;
  final int maxUploadMb;
  final int requestTimeoutSeconds;
  final bool rateLimitAutoRetry;
  final int maxRateLimitRetries;
  final int maxRateLimitWaitSeconds;
  final int rateLimitFallbackWaitSeconds;
  final AiSubtitleAutomationMode automationMode;
  final int autoDelaySeconds;
  final int autoMaxDurationMinutes;

  /// Effective model ID for [target], falling back to its default model.
  String modelFor(AiSubtitleProvider target) {
    final String? override = modelsByProvider[target];
    if (override != null && override.trim().isNotEmpty) {
      return override.trim();
    }
    return target.defaultModel;
  }

  /// Effective route mode for [target]. Only OpenRouter and Custom support chat.
  AiSubtitleRouteMode routeModeFor(AiSubtitleProvider target) =>
      switch (target) {
        AiSubtitleProvider.openrouter => openRouterRouteMode,
        AiSubtitleProvider.custom => customRouteMode,
        AiSubtitleProvider.groq ||
        AiSubtitleProvider.cloudflare ||
        AiSubtitleProvider.deepgram ||
        AiSubtitleProvider.deepinfra => AiSubtitleRouteMode.transcriptions,
      };

  /// Configured audio format for [target] (defaults to [AiSubtitleAudioFormat.m4a]).
  AiSubtitleAudioFormat audioFormatFor(
    AiSubtitleProvider target, {
    String? modelOverride,
  }) {
    final String model =
        (modelOverride != null && modelOverride.trim().isNotEmpty)
        ? modelOverride.trim()
        : modelFor(target);
    final String key = aiSubtitleAudioRouteKey(
      target,
      routeModeFor(target),
      model,
    );
    return audioFormatByRoute[key] ?? AiSubtitleAudioFormat.m4a;
  }

  /// Ordered, deduplicated provider chain starting with [provider].
  List<AiSubtitleProvider> get orderedProviderChain {
    final List<AiSubtitleProvider> out = <AiSubtitleProvider>[provider];
    for (final AiSubtitleProvider candidate in fallbackProviders) {
      if (!out.contains(candidate)) out.add(candidate);
    }
    return List<AiSubtitleProvider>.unmodifiable(out);
  }

  /// Returns a copy with all numeric limits clamped to safe bounds.
  AiSubtitlesConfig clamped() => copyWith(
    windowBackSeconds: windowBackSeconds.clamp(0, 600),
    windowAheadSeconds: windowAheadSeconds.clamp(30, 600),
    wordsPerLine: wordsPerLine.clamp(1, 40),
    maxLineLength: maxLineLength.clamp(0, 40),
    chunkSeconds: chunkSeconds.clamp(15, 1200),
    parallelRequests: parallelRequests.clamp(1, 3),
    maxUploadMb: maxUploadMb.clamp(1, 100),
    requestTimeoutSeconds: requestTimeoutSeconds.clamp(10, 600),
    maxRateLimitRetries: maxRateLimitRetries.clamp(0, 10),
    maxRateLimitWaitSeconds: maxRateLimitWaitSeconds.clamp(10, 600),
    rateLimitFallbackWaitSeconds: rateLimitFallbackWaitSeconds.clamp(1, 300),
    autoDelaySeconds: autoDelaySeconds.clamp(0, 120),
    autoMaxDurationMinutes: autoMaxDurationMinutes.clamp(5, 600),
  );

  AiSubtitlesConfig copyWith({
    AiSubtitleProvider? provider,
    List<AiSubtitleProvider>? fallbackProviders,
    AiKeyPoolStrategy? keyPoolStrategy,
    Map<AiSubtitleProvider, String>? modelsByProvider,
    AiSubtitleRouteMode? openRouterRouteMode,
    AiSubtitleRouteMode? customRouteMode,
    String? openRouterProviderPin,
    bool? openRouterNoFallback,
    String? customProviderPin,
    Map<String, AiSubtitleAudioFormat>? audioFormatByRoute,
    AiSubtitleAudioUploadMode? audioUploadMode,
    AiSubtitleDeliveryMode? deliveryMode,
    int? windowBackSeconds,
    int? windowAheadSeconds,
    AiSubtitleCueBreakMode? cueBreakMode,
    int? wordsPerLine,
    int? maxLineLength,
    bool? prioritizeCurrentPosition,
    bool? preferCachedOnLoad,
    bool? autoActivateTrack,
    AiSubtitleExportFormat? exportFormat,
    bool? autoSaveFile,
    bool? wordTimestamps,
    String? language,
    String? vocabularyPrompt,
    Map<String, String>? extraHeaders,
    int? chunkSeconds,
    int? parallelRequests,
    int? maxUploadMb,
    int? requestTimeoutSeconds,
    bool? rateLimitAutoRetry,
    int? maxRateLimitRetries,
    int? maxRateLimitWaitSeconds,
    int? rateLimitFallbackWaitSeconds,
    AiSubtitleAutomationMode? automationMode,
    int? autoDelaySeconds,
    int? autoMaxDurationMinutes,
  }) => AiSubtitlesConfig(
    provider: provider ?? this.provider,
    fallbackProviders: fallbackProviders == null
        ? this.fallbackProviders
        : List<AiSubtitleProvider>.unmodifiable(fallbackProviders),
    keyPoolStrategy: keyPoolStrategy ?? this.keyPoolStrategy,
    modelsByProvider: modelsByProvider == null
        ? this.modelsByProvider
        : Map<AiSubtitleProvider, String>.unmodifiable(modelsByProvider),
    openRouterRouteMode: openRouterRouteMode ?? this.openRouterRouteMode,
    customRouteMode: customRouteMode ?? this.customRouteMode,
    openRouterProviderPin: openRouterProviderPin ?? this.openRouterProviderPin,
    openRouterNoFallback: openRouterNoFallback ?? this.openRouterNoFallback,
    customProviderPin: customProviderPin ?? this.customProviderPin,
    audioFormatByRoute: audioFormatByRoute == null
        ? this.audioFormatByRoute
        : Map<String, AiSubtitleAudioFormat>.unmodifiable(audioFormatByRoute),
    audioUploadMode: audioUploadMode ?? this.audioUploadMode,
    deliveryMode: deliveryMode ?? this.deliveryMode,
    windowBackSeconds: windowBackSeconds ?? this.windowBackSeconds,
    windowAheadSeconds: windowAheadSeconds ?? this.windowAheadSeconds,
    cueBreakMode: cueBreakMode ?? this.cueBreakMode,
    wordsPerLine: wordsPerLine ?? this.wordsPerLine,
    maxLineLength: maxLineLength ?? this.maxLineLength,
    prioritizeCurrentPosition:
        prioritizeCurrentPosition ?? this.prioritizeCurrentPosition,
    preferCachedOnLoad: preferCachedOnLoad ?? this.preferCachedOnLoad,
    autoActivateTrack: autoActivateTrack ?? this.autoActivateTrack,
    exportFormat: exportFormat ?? this.exportFormat,
    autoSaveFile: autoSaveFile ?? this.autoSaveFile,
    wordTimestamps: wordTimestamps ?? this.wordTimestamps,
    language: language ?? this.language,
    vocabularyPrompt: vocabularyPrompt ?? this.vocabularyPrompt,
    extraHeaders: extraHeaders == null
        ? this.extraHeaders
        : Map<String, String>.unmodifiable(extraHeaders),
    chunkSeconds: chunkSeconds ?? this.chunkSeconds,
    parallelRequests: parallelRequests ?? this.parallelRequests,
    maxUploadMb: maxUploadMb ?? this.maxUploadMb,
    requestTimeoutSeconds: requestTimeoutSeconds ?? this.requestTimeoutSeconds,
    rateLimitAutoRetry: rateLimitAutoRetry ?? this.rateLimitAutoRetry,
    maxRateLimitRetries: maxRateLimitRetries ?? this.maxRateLimitRetries,
    maxRateLimitWaitSeconds:
        maxRateLimitWaitSeconds ?? this.maxRateLimitWaitSeconds,
    rateLimitFallbackWaitSeconds:
        rateLimitFallbackWaitSeconds ?? this.rateLimitFallbackWaitSeconds,
    automationMode: automationMode ?? this.automationMode,
    autoDelaySeconds: autoDelaySeconds ?? this.autoDelaySeconds,
    autoMaxDurationMinutes:
        autoMaxDurationMinutes ?? this.autoMaxDurationMinutes,
  );

  Map<String, Object?> toJson() {
    final AiSubtitlesConfig safe = clamped();
    final List<String> sortedFormatKeys = safe.audioFormatByRoute.keys.toList()
      ..sort();
    final List<String> sortedHeaderKeys = safe.extraHeaders.keys.toList()
      ..sort();
    final List<AiSubtitleProvider> modelProviders =
        safe.modelsByProvider.keys.toList()..sort(
          (AiSubtitleProvider a, AiSubtitleProvider b) =>
              a.wireName.compareTo(b.wireName),
        );
    return <String, Object?>{
      'version': schemaVersion,
      'provider': safe.provider.wireName,
      'fallbackProviders': <String>[
        for (final AiSubtitleProvider p in safe.fallbackProviders)
          if (p != safe.provider) p.wireName,
      ],
      'keyPoolStrategy': safe.keyPoolStrategy.wireName,
      'modelsByProvider': <String, String>{
        for (final AiSubtitleProvider p in modelProviders)
          if (safe.modelsByProvider[p]!.trim().isNotEmpty)
            p.wireName: safe.modelsByProvider[p]!.trim(),
      },
      'openRouterRouteMode': safe.openRouterRouteMode.wireName,
      'customRouteMode': safe.customRouteMode.wireName,
      'openRouterProviderPin': safe.openRouterProviderPin.trim(),
      'openRouterNoFallback': safe.openRouterNoFallback,
      'customProviderPin': safe.customProviderPin.trim(),
      'audioFormatByRoute': <String, String>{
        for (final String k in sortedFormatKeys)
          k: safe.audioFormatByRoute[k]!.wireName,
      },
      'audioUploadMode': safe.audioUploadMode.wireName,
      'deliveryMode': safe.deliveryMode.wireName,
      'windowBackSeconds': safe.windowBackSeconds,
      'windowAheadSeconds': safe.windowAheadSeconds,
      'cueBreakMode': safe.cueBreakMode.wireName,
      'wordsPerLine': safe.wordsPerLine,
      'maxLineLength': safe.maxLineLength,
      'prioritizeCurrentPosition': safe.prioritizeCurrentPosition,
      'preferCachedOnLoad': safe.preferCachedOnLoad,
      'autoActivateTrack': safe.autoActivateTrack,
      'exportFormat': safe.exportFormat.wireName,
      'autoSaveFile': safe.autoSaveFile,
      'wordTimestamps': safe.wordTimestamps,
      'language': safe.language.trim(),
      'vocabularyPrompt': safe.vocabularyPrompt.trim(),
      'extraHeaders': <String, String>{
        for (final String k in sortedHeaderKeys) k: safe.extraHeaders[k]!,
      },
      'chunkSeconds': safe.chunkSeconds,
      'parallelRequests': safe.parallelRequests,
      'maxUploadMb': safe.maxUploadMb,
      'requestTimeoutSeconds': safe.requestTimeoutSeconds,
      'rateLimitAutoRetry': safe.rateLimitAutoRetry,
      'maxRateLimitRetries': safe.maxRateLimitRetries,
      'maxRateLimitWaitSeconds': safe.maxRateLimitWaitSeconds,
      'rateLimitFallbackWaitSeconds': safe.rateLimitFallbackWaitSeconds,
      'automationMode': safe.automationMode.wireName,
      'autoDelaySeconds': safe.autoDelaySeconds,
      'autoMaxDurationMinutes': safe.autoMaxDurationMinutes,
    };
  }

  String encode() => jsonEncode(toJson());

  static AiSubtitlesConfig fromJson(Map<String, Object?> json) {
    final AiSubtitleProvider primary =
        AiSubtitleProvider.fromWire(json['provider']) ??
        AiSubtitleProvider.groq;

    final List<AiSubtitleProvider> fallbacks = <AiSubtitleProvider>[];
    final Object? rawFallbacks = json['fallbackProviders'];
    if (rawFallbacks is List) {
      for (final Object? item in rawFallbacks) {
        final AiSubtitleProvider? p = AiSubtitleProvider.fromWire(item);
        if (p != null && p != primary && !fallbacks.contains(p)) {
          fallbacks.add(p);
        }
      }
    }

    final Map<AiSubtitleProvider, String> models =
        <AiSubtitleProvider, String>{};
    final Object? rawModels = json['modelsByProvider'];
    if (rawModels is Map) {
      rawModels.forEach((Object? k, Object? v) {
        final AiSubtitleProvider? p = AiSubtitleProvider.fromWire(k);
        if (p != null && v is String && v.trim().isNotEmpty) {
          models[p] = v.trim();
        }
      });
    }

    final Map<String, AiSubtitleAudioFormat> formats =
        <String, AiSubtitleAudioFormat>{};
    final Object? rawFormats = json['audioFormatByRoute'];
    if (rawFormats is Map) {
      rawFormats.forEach((Object? k, Object? v) {
        final AiSubtitleAudioFormat? f = AiSubtitleAudioFormat.fromWire(v);
        if (k is String && k.trim().isNotEmpty && f != null) {
          formats[k.trim()] = f;
        }
      });
    }

    final Map<String, String> headers = <String, String>{};
    final Object? rawHeaders = json['extraHeaders'];
    if (rawHeaders is Map) {
      rawHeaders.forEach((Object? k, Object? v) {
        if (k is String && k.trim().isNotEmpty && v is String) {
          headers[k.trim()] = v;
        }
      });
    }

    int readInt(String key, int fallback) {
      final Object? raw = json[key];
      if (raw is int) return raw;
      if (raw is double && raw.isFinite) return raw.round();
      return fallback;
    }

    bool readBool(String key, bool fallback) {
      final Object? raw = json[key];
      return raw is bool ? raw : fallback;
    }

    String readString(String key) {
      final Object? raw = json[key];
      return raw is String ? raw.trim() : '';
    }

    return AiSubtitlesConfig(
      provider: primary,
      fallbackProviders: List<AiSubtitleProvider>.unmodifiable(fallbacks),
      keyPoolStrategy: AiKeyPoolStrategy.fromWire(json['keyPoolStrategy']),
      modelsByProvider: Map<AiSubtitleProvider, String>.unmodifiable(models),
      openRouterRouteMode: AiSubtitleRouteMode.fromWire(
        json['openRouterRouteMode'],
      ),
      customRouteMode: AiSubtitleRouteMode.fromWire(json['customRouteMode']),
      openRouterProviderPin: readString('openRouterProviderPin'),
      openRouterNoFallback: readBool('openRouterNoFallback', false),
      customProviderPin: readString('customProviderPin'),
      audioFormatByRoute: Map<String, AiSubtitleAudioFormat>.unmodifiable(
        formats,
      ),
      audioUploadMode: AiSubtitleAudioUploadMode.fromWire(
        json['audioUploadMode'],
      ),
      deliveryMode: AiSubtitleDeliveryMode.fromWire(json['deliveryMode']),
      windowBackSeconds: readInt('windowBackSeconds', 60),
      windowAheadSeconds: readInt('windowAheadSeconds', 120),
      cueBreakMode: AiSubtitleCueBreakMode.fromWire(json['cueBreakMode']),
      wordsPerLine: readInt('wordsPerLine', 12),
      maxLineLength: readInt('maxLineLength', 8),
      prioritizeCurrentPosition: readBool('prioritizeCurrentPosition', true),
      preferCachedOnLoad: readBool('preferCachedOnLoad', true),
      autoActivateTrack: readBool('autoActivateTrack', true),
      exportFormat: AiSubtitleExportFormat.fromWire(json['exportFormat']),
      autoSaveFile: readBool('autoSaveFile', false),
      wordTimestamps: readBool('wordTimestamps', true),
      language: readString('language'),
      vocabularyPrompt: readString('vocabularyPrompt'),
      extraHeaders: Map<String, String>.unmodifiable(headers),
      chunkSeconds: readInt('chunkSeconds', 120),
      parallelRequests: readInt('parallelRequests', 1),
      maxUploadMb: readInt('maxUploadMb', 24),
      requestTimeoutSeconds: readInt('requestTimeoutSeconds', 150),
      rateLimitAutoRetry: readBool('rateLimitAutoRetry', true),
      maxRateLimitRetries: readInt('maxRateLimitRetries', 3),
      maxRateLimitWaitSeconds: readInt('maxRateLimitWaitSeconds', 300),
      rateLimitFallbackWaitSeconds: readInt('rateLimitFallbackWaitSeconds', 20),
      automationMode: AiSubtitleAutomationMode.fromWire(json['automationMode']),
      autoDelaySeconds: readInt('autoDelaySeconds', 5),
      autoMaxDurationMinutes: readInt('autoMaxDurationMinutes', 90),
    ).clamped();
  }

  /// Tolerant decoder for persisted JSON; returns [defaults] on empty/corrupt data.
  static AiSubtitlesConfig decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return defaults;
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is Map<String, Object?>) {
        return fromJson(decoded);
      }
      if (decoded is Map) {
        return fromJson(
          decoded.map(
            (Object? k, Object? v) => MapEntry<String, Object?>('$k', v),
          ),
        );
      }
    } catch (_) {
      return defaults;
    }
    return defaults;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! AiSubtitlesConfig) return false;
    return other.provider == provider &&
        _listEquals(other.fallbackProviders, fallbackProviders) &&
        other.keyPoolStrategy == keyPoolStrategy &&
        _mapEquals(other.modelsByProvider, modelsByProvider) &&
        other.openRouterRouteMode == openRouterRouteMode &&
        other.customRouteMode == customRouteMode &&
        other.openRouterProviderPin == openRouterProviderPin &&
        other.openRouterNoFallback == openRouterNoFallback &&
        other.customProviderPin == customProviderPin &&
        _mapEquals(other.audioFormatByRoute, audioFormatByRoute) &&
        other.audioUploadMode == audioUploadMode &&
        other.deliveryMode == deliveryMode &&
        other.windowBackSeconds == windowBackSeconds &&
        other.windowAheadSeconds == windowAheadSeconds &&
        other.cueBreakMode == cueBreakMode &&
        other.wordsPerLine == wordsPerLine &&
        other.maxLineLength == maxLineLength &&
        other.prioritizeCurrentPosition == prioritizeCurrentPosition &&
        other.preferCachedOnLoad == preferCachedOnLoad &&
        other.autoActivateTrack == autoActivateTrack &&
        other.exportFormat == exportFormat &&
        other.autoSaveFile == autoSaveFile &&
        other.wordTimestamps == wordTimestamps &&
        other.language == language &&
        other.vocabularyPrompt == vocabularyPrompt &&
        _mapEquals(other.extraHeaders, extraHeaders) &&
        other.chunkSeconds == chunkSeconds &&
        other.parallelRequests == parallelRequests &&
        other.maxUploadMb == maxUploadMb &&
        other.requestTimeoutSeconds == requestTimeoutSeconds &&
        other.rateLimitAutoRetry == rateLimitAutoRetry &&
        other.maxRateLimitRetries == maxRateLimitRetries &&
        other.maxRateLimitWaitSeconds == maxRateLimitWaitSeconds &&
        other.rateLimitFallbackWaitSeconds == rateLimitFallbackWaitSeconds &&
        other.automationMode == automationMode &&
        other.autoDelaySeconds == autoDelaySeconds &&
        other.autoMaxDurationMinutes == autoMaxDurationMinutes;
  }

  @override
  int get hashCode => Object.hashAll(<Object?>[
    provider,
    Object.hashAll(fallbackProviders),
    keyPoolStrategy,
    _mapHash(modelsByProvider),
    openRouterRouteMode,
    customRouteMode,
    openRouterProviderPin,
    openRouterNoFallback,
    customProviderPin,
    _mapHash(audioFormatByRoute),
    audioUploadMode,
    deliveryMode,
    windowBackSeconds,
    windowAheadSeconds,
    cueBreakMode,
    wordsPerLine,
    maxLineLength,
    prioritizeCurrentPosition,
    preferCachedOnLoad,
    autoActivateTrack,
    exportFormat,
    autoSaveFile,
    wordTimestamps,
    language,
    vocabularyPrompt,
    _mapHash(extraHeaders),
    chunkSeconds,
    parallelRequests,
    maxUploadMb,
    requestTimeoutSeconds,
    rateLimitAutoRetry,
    maxRateLimitRetries,
    maxRateLimitWaitSeconds,
    rateLimitFallbackWaitSeconds,
    automationMode,
    autoDelaySeconds,
    autoMaxDurationMinutes,
  ]);
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _mapEquals<K, V>(Map<K, V> a, Map<K, V> b) {
  if (a.length != b.length) return false;
  for (final MapEntry<K, V> entry in a.entries) {
    if (!b.containsKey(entry.key) || b[entry.key] != entry.value) return false;
  }
  return true;
}

int _mapHash<K, V>(Map<K, V> map) {
  int hash = 0;
  for (final MapEntry<K, V> entry in map.entries) {
    hash ^= Object.hash(entry.key, entry.value);
  }
  return hash;
}

/// Resolves the effective audio container format for audio extraction in 4.3b.
///
/// Chat routes always require [AiSubtitleEffectiveAudioFormat.wav] because
/// `input_audio` payloads use base64 WAV (mobile builds lack `libmp3lame`).
/// Non-chat routes return the configured [AiSubtitleAudioFormat] (`m4a`/`flac`).
AiSubtitleEffectiveAudioFormat resolveEffectiveAudioFormatForRoute(
  AiSubtitlesConfig config,
  AiSubtitleProvider provider, {
  String? modelOverride,
}) {
  if (config.routeModeFor(provider) == AiSubtitleRouteMode.chat) {
    return AiSubtitleEffectiveAudioFormat.wav;
  }
  return switch (config.audioFormatFor(
    provider,
    modelOverride: modelOverride,
  )) {
    AiSubtitleAudioFormat.m4a => AiSubtitleEffectiveAudioFormat.m4a,
    AiSubtitleAudioFormat.flac => AiSubtitleEffectiveAudioFormat.flac,
  };
}

/// Resolves the wire payload encoding for a Cloudflare Workers AI model.
CloudflareAudioPayloadMode resolveCloudflarePayloadMode(String model) {
  final String normalized = model.trim().toLowerCase();
  if (normalized.contains('whisper-large-v3-turbo')) {
    return CloudflareAudioPayloadMode.base64Json;
  }
  if (normalized.startsWith('@cf/deepgram/') ||
      normalized.contains('deepgram/nova')) {
    return CloudflareAudioPayloadMode.rawAudioMime;
  }
  return CloudflareAudioPayloadMode.rawOctetStream;
}

/// Thrown when pre-HTTP validation rejects a request before opening any socket.
class AiSubtitleValidationException implements Exception {
  const AiSubtitleValidationException(this.message);

  final String message;

  @override
  String toString() => 'AiSubtitleValidationException: $message';
}

/// Validated transcription request ready to be dispatched by the HTTP client.
@immutable
class AiValidatedTranscriptionRequest {
  const AiValidatedTranscriptionRequest({
    required this.provider,
    required this.endpointUri,
    required this.routeLabel,
    required this.routeMode,
    required this.model,
    required this.isOpenRouterTarget,
    required this.cloudflarePayloadMode,
    required this.providerPin,
    required this.strictNoFallback,
    required this.wordTimestamps,
    required this.language,
    required this.prompt,
    required this.extraHeaders,
    required this.timeout,
    required this.apiKey,
  });

  final AiSubtitleProvider provider;
  final Uri endpointUri;
  final String routeLabel;
  final AiSubtitleRouteMode routeMode;
  final String model;
  final bool isOpenRouterTarget;
  final CloudflareAudioPayloadMode? cloudflarePayloadMode;
  final String? providerPin;
  final bool strictNoFallback;
  final bool wordTimestamps;
  final String? language;
  final String? prompt;
  final Map<String, String> extraHeaders;
  final Duration timeout;
  final String? apiKey;
}

/// Validated model-discovery request.
@immutable
class AiValidatedDiscoveryRequest {
  const AiValidatedDiscoveryRequest({
    required this.provider,
    required this.baseUrl,
    required this.routeMode,
    required this.isOpenRouterTarget,
    required this.extraHeaders,
    required this.apiKey,
    this.accountId,
  });

  final AiSubtitleProvider provider;
  final String baseUrl;
  final AiSubtitleRouteMode routeMode;
  final bool isOpenRouterTarget;
  final Map<String, String> extraHeaders;
  final String? apiKey;
  final String? accountId;
}

/// Returns true only for plain HTTP targeting loopback (`localhost`,
/// `127.0.0.1`, or `::1` / `[::1]`).
bool isLoopbackHttpUri(Uri uri) {
  if (uri.scheme.toLowerCase() != 'http') return false;
  final String host = _stripIpv6Brackets(uri.host).toLowerCase();
  return host == 'localhost' || host == '127.0.0.1' || host == '::1';
}

String _stripIpv6Brackets(String host) {
  if (host.startsWith('[') && host.endsWith(']') && host.length >= 2) {
    return host.substring(1, host.length - 1);
  }
  return host;
}

/// Validates and normalizes a Custom OpenAI-compatible base URL.
///
/// Requires `https://`, except loopback HTTP (`localhost`, `127.0.0.1`, `[::1]`).
/// Rejects embedded userinfo, query parameters, and fragments.
String validateCustomBaseUrl(String raw) {
  final String trimmed = raw.trim();
  if (trimmed.isEmpty) {
    throw const AiSubtitleValidationException(
      'Custom API address is required.',
    );
  }
  final Uri? parsed = Uri.tryParse(trimmed);
  if (parsed == null || !parsed.hasScheme || parsed.host.isEmpty) {
    throw const AiSubtitleValidationException(
      'Custom API address is invalid. Enter a full URL such as '
      'https://your-provider.example/v1.',
    );
  }
  if (parsed.userInfo.isNotEmpty || parsed.hasQuery || parsed.hasFragment) {
    throw const AiSubtitleValidationException(
      'Custom API address must not contain credentials, query parameters, or '
      'fragments.',
    );
  }
  final String scheme = parsed.scheme.toLowerCase();
  if (scheme != 'https' && !isLoopbackHttpUri(parsed)) {
    throw const AiSubtitleValidationException(
      'Use HTTPS, or HTTP on localhost, 127.0.0.1, or [::1] for a local API.',
    );
  }

  // Preserve bracketed IPv6 literal (`http://[::1]:8000/v1`) when stripping
  // trailing slashes.
  final String normalizedHost =
      parsed.host.contains(':') && !parsed.host.startsWith('[')
      ? '[${parsed.host}]'
      : parsed.host;
  final String portPart = parsed.hasPort ? ':${parsed.port}' : '';
  String pathPart = parsed.path;
  while (pathPart.endsWith('/')) {
    pathPart = pathPart.substring(0, pathPart.length - 1);
  }
  return '$scheme://$normalizedHost$portPart$pathPart';
}

/// Validates custom extra headers: only single-line `X-*` headers are allowed;
/// `authorization`, `host`, and `cookie` are explicitly rejected.
Map<String, String> validateExtraHeaders(Map<String, String> headers) {
  final Map<String, String> out = <String, String>{};
  for (final MapEntry<String, String> entry in headers.entries) {
    final String name = entry.key.trim();
    final String lower = name.toLowerCase();
    if (_kForbiddenExtraHeaders.contains(lower)) {
      throw AiSubtitleValidationException(
        'Header "$name" is blocked. Only custom X-* headers are allowed.',
      );
    }
    if (!_kExtraHeaderPattern.hasMatch(name)) {
      throw AiSubtitleValidationException(
        'Additional header "$name" is invalid. Only X-* header names are '
        'allowed.',
      );
    }
    final String value = entry.value;
    if (value.contains('\r') ||
        value.contains('\n') ||
        value.length > kAiSubtitlesMaxHeaderValueChars) {
      throw AiSubtitleValidationException(
        'Additional header "$name" must be single-line and at most '
        '$kAiSubtitlesMaxHeaderValueChars characters.',
      );
    }
    out[name] = value;
  }
  return Map<String, String>.unmodifiable(out);
}

/// Validates and normalizes an optional language hint for [provider].
///
/// Providers that accept Whisper base ISO codes only (`groq`, `deepinfra`,
/// `cloudflare`) normalize regional tags such as `pt-BR` to `pt`.
String? normalizeLanguageForProvider(
  AiSubtitleProvider provider,
  String rawLanguage,
) {
  final String trimmed = rawLanguage.trim();
  if (trimmed.isEmpty) return null;
  if (trimmed.length > kAiSubtitlesMaxLanguageChars ||
      !_kLanguagePattern.hasMatch(trimmed)) {
    throw const AiSubtitleValidationException(
      'Use a valid ISO language code such as en, ja, or pt (or leave empty '
      'for auto-detect).',
    );
  }
  final String normalizedTag = trimmed.replaceAll('_', '-');
  return switch (provider) {
    AiSubtitleProvider.groq ||
    AiSubtitleProvider.deepinfra ||
    AiSubtitleProvider.cloudflare =>
      normalizedTag.split('-').first.toLowerCase(),
    AiSubtitleProvider.deepgram ||
    AiSubtitleProvider.openrouter ||
    AiSubtitleProvider.custom => normalizedTag,
  };
}

String? _validateOptionalApiKey(String? rawKey) {
  if (rawKey == null) return null;
  final String trimmed = rawKey.trim();
  if (trimmed.isEmpty) return null;
  if (trimmed.length > kAiSubtitlesMaxApiKeyChars) {
    throw const AiSubtitleValidationException('API key is too long.');
  }
  if (trimmed.contains('\r') || trimmed.contains('\n')) {
    throw const AiSubtitleValidationException(
      'API key contains invalid header characters.',
    );
  }
  return trimmed;
}

bool _isOpenRouterTarget(AiSubtitleProvider provider, String baseUrl) {
  if (provider == AiSubtitleProvider.openrouter) return true;
  if (provider != AiSubtitleProvider.custom) return false;
  final Uri? uri = Uri.tryParse(baseUrl);
  return uri != null && uri.host.toLowerCase() == 'openrouter.ai';
}

({String model, String? pin, bool strict}) _resolveProviderRouting({
  required AiSubtitlesConfig config,
  required AiSubtitleProvider provider,
  required bool isOpenRouterTarget,
  String? modelOverride,
}) {
  final bool strict = isOpenRouterTarget && config.openRouterNoFallback;
  String model = (modelOverride != null && modelOverride.trim().isNotEmpty)
      ? modelOverride.trim()
      : config.modelFor(provider);

  final String rawPin = switch (provider) {
    AiSubtitleProvider.openrouter =>
      config.openRouterProviderPin.trim().toLowerCase(),
    AiSubtitleProvider.custom => config.customProviderPin.trim().toLowerCase(),
    _ => '',
  };
  if (rawPin.isNotEmpty &&
      (rawPin.length > 100 || !_kProviderSlugPattern.hasMatch(rawPin))) {
    throw const AiSubtitleValidationException(
      'Enter a valid provider slug, such as groq or deepinfra.',
    );
  }
  String? pin = rawPin.isEmpty ? null : rawPin;

  if (strict) {
    final int colon = model.lastIndexOf(':');
    if (colon > 0 && colon < model.length - 1) {
      final String base = model.substring(0, colon);
      final String candidate = model.substring(colon + 1).toLowerCase();
      if (base.isNotEmpty &&
          !_kOpenRouterModelVariants.contains(candidate) &&
          _kProviderSlugPattern.hasMatch(candidate)) {
        if (candidate.length > 100) {
          throw const AiSubtitleValidationException(
            'Provider slug is too long.',
          );
        }
        if (pin != null && pin != candidate) {
          throw const AiSubtitleValidationException(
            'The model provider suffix conflicts with Pin provider. Choose the '
            'same provider in both fields.',
          );
        }
        model = base;
        pin = candidate;
      }
    }
  }

  return (model: model, pin: pin, strict: strict);
}

String _validateCloudflareAccountId(String? rawAccountId) {
  final String trimmed = rawAccountId?.trim() ?? '';
  if (trimmed.isEmpty) {
    throw const AiSubtitleValidationException(
      'Cloudflare Account ID is required for Cloudflare Workers AI.',
    );
  }
  if (!_kCloudflareAccountIdPattern.hasMatch(trimmed)) {
    throw const AiSubtitleValidationException(
      'Cloudflare Account ID format is invalid.',
    );
  }
  return trimmed;
}

/// Validates every provider rule before opening any network connection.
AiValidatedTranscriptionRequest validateTranscriptionRequest({
  required AiSubtitlesConfig config,
  required AiSubtitleProvider provider,
  String? apiKey,
  String? accountId,
  String? customBaseUrl,
  String? modelOverride,
}) {
  final AiSubtitlesConfig safe = config.clamped();
  final String baseUrl = switch (provider) {
    AiSubtitleProvider.groq => kGroqAiSubtitlesBaseUrl,
    AiSubtitleProvider.cloudflare => kCloudflareAiSubtitlesBaseUrl,
    AiSubtitleProvider.deepgram => kDeepgramAiSubtitlesBaseUrl,
    AiSubtitleProvider.deepinfra => kDeepInfraAiSubtitlesBaseUrl,
    AiSubtitleProvider.openrouter => kOpenRouterAiSubtitlesBaseUrl,
    AiSubtitleProvider.custom => validateCustomBaseUrl(customBaseUrl ?? ''),
  };

  final AiSubtitleRouteMode routeMode = safe.routeModeFor(provider);
  final bool isChat = routeMode == AiSubtitleRouteMode.chat;
  final bool isOpenRouterTarget = _isOpenRouterTarget(provider, baseUrl);
  final Map<String, String> extraHeaders =
      (provider == AiSubtitleProvider.openrouter ||
          provider == AiSubtitleProvider.custom)
      ? validateExtraHeaders(safe.extraHeaders)
      : const <String, String>{};

  final ({String model, String? pin, bool strict}) routing =
      _resolveProviderRouting(
        config: safe,
        provider: provider,
        isOpenRouterTarget: isOpenRouterTarget,
        modelOverride: modelOverride,
      );
  final String model = routing.model;
  final String? pin = routing.pin;
  final bool strict = routing.strict;

  if (model.isEmpty || model.length > kAiSubtitlesMaxModelChars) {
    throw const AiSubtitleValidationException(
      'Enter a valid model ID before running transcription.',
    );
  }

  if (isOpenRouterTarget && !isChat && (strict || pin != null)) {
    throw const AiSubtitleValidationException(
      'Strict provider routing is unavailable on OpenRouter Audio '
      'Transcriptions. Use Chat Completions with a compatible audio model, or '
      'a direct provider API; no audio was sent.',
    );
  }
  if (strict && pin == null) {
    throw const AiSubtitleValidationException(
      'Strict no-fallback mode requires a pinned provider or a '
      'model:provider shorthand; no audio was sent.',
    );
  }
  if (isChat && _kWhisperModelPattern.hasMatch(model)) {
    throw const AiSubtitleValidationException(
      'Whisper models cannot use Chat Completions. Use Audio Transcriptions '
      'or choose an audio-capable chat model; no audio was sent.',
    );
  }

  final String? language = normalizeLanguageForProvider(
    provider,
    safe.language,
  );

  if (safe.vocabularyPrompt.length > kAiSubtitlesMaxPromptChars) {
    throw const AiSubtitleValidationException(
      'Vocabulary prompt must be at most $kAiSubtitlesMaxPromptChars '
      'characters.',
    );
  }
  final String trimmedPrompt = safe.vocabularyPrompt.trim();
  final String? prompt = trimmedPrompt.isEmpty ? null : trimmedPrompt;

  final String? cleanedKey = _validateOptionalApiKey(apiKey);
  final bool allowKeyless =
      provider == AiSubtitleProvider.custom &&
      isLoopbackHttpUri(Uri.parse(baseUrl));
  if (cleanedKey == null && !allowKeyless) {
    throw AiSubtitleValidationException(
      'Set your ${provider.displayName} API key first before running '
      'transcription.',
    );
  }

  CloudflareAudioPayloadMode? cloudflarePayloadMode;
  final Uri endpointUri;
  final String routeLabel;

  switch (provider) {
    case AiSubtitleProvider.groq:
      if (!_kGroqModelPattern.hasMatch(model) ||
          model.toLowerCase().startsWith('openai/')) {
        throw const AiSubtitleValidationException(
          'Use a Groq model ID such as whisper-large-v3-turbo without the '
          'openai/ prefix; no audio was sent.',
        );
      }
      endpointUri = Uri.parse('$baseUrl/audio/transcriptions');
      routeLabel = 'groq/audio/transcriptions';
    case AiSubtitleProvider.cloudflare:
      final String validAccountId = _validateCloudflareAccountId(accountId);
      if (!_kCloudflareModelPattern.hasMatch(model) || model.contains('..')) {
        throw const AiSubtitleValidationException(
          'Use a valid Cloudflare Workers AI model ID such as '
          '@cf/openai/whisper-large-v3-turbo; no audio was sent.',
        );
      }
      cloudflarePayloadMode = resolveCloudflarePayloadMode(model);
      endpointUri = Uri.parse(
        '$baseUrl/accounts/${Uri.encodeComponent(validAccountId)}/ai/run/$model',
      );
      routeLabel = 'cloudflare/ai/run';
    case AiSubtitleProvider.deepgram:
      if (!_kDeepgramModelPattern.hasMatch(model)) {
        throw const AiSubtitleValidationException(
          'Use a valid Deepgram model ID such as nova-3; no audio was sent.',
        );
      }
      final Map<String, String> query = <String, String>{
        'model': model,
        'smart_format': 'true',
        'utterances': 'true',
        'punctuate': 'true',
        if (language != null)
          'language': language
        else
          'detect_language': 'true',
      };
      endpointUri = Uri.parse(
        '$baseUrl/listen',
      ).replace(queryParameters: query);
      routeLabel = 'deepgram/listen';
    case AiSubtitleProvider.deepinfra:
      if (!_kDeepInfraModelPattern.hasMatch(model)) {
        throw const AiSubtitleValidationException(
          'Use a DeepInfra model ID in org/model format such as '
          'openai/whisper-large-v3-turbo; no audio was sent.',
        );
      }
      final String encodedModel = model
          .split('/')
          .map(Uri.encodeComponent)
          .join('/');
      endpointUri = Uri.parse('$baseUrl/$encodedModel');
      routeLabel = 'deepinfra/inference';
    case AiSubtitleProvider.openrouter:
      if (isChat) {
        endpointUri = Uri.parse('$baseUrl/chat/completions');
        routeLabel = 'openrouter/chat/completions';
      } else {
        endpointUri = Uri.parse('$baseUrl/audio/transcriptions');
        routeLabel = 'openrouter/audio/transcriptions';
      }
    case AiSubtitleProvider.custom:
      if (isChat) {
        endpointUri = Uri.parse('$baseUrl/chat/completions');
        routeLabel = 'custom/chat/completions';
      } else {
        endpointUri = Uri.parse('$baseUrl/audio/transcriptions');
        routeLabel = 'custom/audio/transcriptions';
      }
  }

  return AiValidatedTranscriptionRequest(
    provider: provider,
    endpointUri: endpointUri,
    routeLabel: routeLabel,
    routeMode: routeMode,
    model: model,
    isOpenRouterTarget: isOpenRouterTarget,
    cloudflarePayloadMode: cloudflarePayloadMode,
    providerPin: pin,
    strictNoFallback: strict,
    wordTimestamps: safe.wordTimestamps,
    language: language,
    prompt: prompt,
    extraHeaders: extraHeaders,
    timeout: Duration(seconds: safe.requestTimeoutSeconds),
    apiKey: cleanedKey,
  );
}

/// Validates a model-discovery request before sending any HTTP call.
AiValidatedDiscoveryRequest validateDiscoveryRequest({
  required AiSubtitlesConfig config,
  required AiSubtitleProvider provider,
  String? apiKey,
  String? accountId,
  String? customBaseUrl,
}) {
  final String baseUrl = switch (provider) {
    AiSubtitleProvider.groq => kGroqAiSubtitlesBaseUrl,
    AiSubtitleProvider.cloudflare => kCloudflareAiSubtitlesBaseUrl,
    AiSubtitleProvider.deepgram => kDeepgramAiSubtitlesBaseUrl,
    AiSubtitleProvider.deepinfra => kDeepInfraAiSubtitlesBaseUrl,
    AiSubtitleProvider.openrouter => kOpenRouterAiSubtitlesBaseUrl,
    AiSubtitleProvider.custom => validateCustomBaseUrl(customBaseUrl ?? ''),
  };
  final Map<String, String> extraHeaders =
      (provider == AiSubtitleProvider.openrouter ||
          provider == AiSubtitleProvider.custom)
      ? validateExtraHeaders(config.extraHeaders)
      : const <String, String>{};
  final String? cleanedKey = _validateOptionalApiKey(apiKey);
  final String? cleanedAccountId =
      accountId != null && accountId.trim().isNotEmpty
      ? _validateCloudflareAccountId(accountId)
      : null;

  if (provider == AiSubtitleProvider.groq && cleanedKey == null) {
    throw const AiSubtitleValidationException(
      'Set your Groq API key first before fetching Groq models.',
    );
  }

  return AiValidatedDiscoveryRequest(
    provider: provider,
    baseUrl: baseUrl,
    routeMode: config.routeModeFor(provider),
    isOpenRouterTarget: _isOpenRouterTarget(provider, baseUrl),
    extraHeaders: extraHeaders,
    apiKey: cleanedKey,
    accountId: cleanedAccountId,
  );
}

/// Sanitizes error/diagnostic messages against ALL known pool secrets plus
/// defensive header/token patterns.
String redactAiSubtitleSecrets(String message, Iterable<String> secrets) {
  String text = message.isEmpty ? 'Unknown error' : message;

  final Set<String> uniqueSecrets = <String>{};
  for (final String secret in secrets) {
    if (secret.trim().isEmpty) continue;
    uniqueSecrets.add(secret);
    final String trimmed = secret.trim();
    uniqueSecrets.add(trimmed);
    final String encoded = Uri.encodeComponent(trimmed);
    if (encoded != trimmed) uniqueSecrets.add(encoded);
  }

  final List<String> ordered = uniqueSecrets.toList()
    ..sort((String a, String b) => b.length.compareTo(a.length));
  for (final String secret in ordered) {
    text = text.replaceAll(secret, '[redacted]');
  }

  text = text.replaceAllMapped(
    _kAuthHeaderSecretPattern,
    (Match m) => '${m.group(1)}: [redacted]',
  );
  text = text.replaceAll(_kBearerSecretPattern, 'Bearer [redacted]');
  text = text.replaceAll(_kTokenSecretPattern, 'Token [redacted]');
  text = text.replaceAll(_kApiTokenSecretPattern, '[redacted]');

  if (text.length > 1000) {
    return text.substring(0, 1000);
  }
  return text;
}

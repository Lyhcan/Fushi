import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:fushi/src/media/video/external/youtube_video_ref.dart';

/// Kind of externally launched video.
enum ExternalVideoKind { youtube, directStream, localFile }

/// Entry point that initiated the external playback request.
enum ExternalVideoOrigin {
  androidShare,
  androidView,
  flowTube,
  desktopOpen,
  inApp,
}

/// Typed failure raised when a direct or temporary external stream expires
/// (typically HTTP `403 Forbidden` or `410 Gone`).
class ExternalVideoExpiredException implements Exception {
  const ExternalVideoExpiredException({
    required this.url,
    this.statusCode,
    this.message,
  });

  final String url;
  final int? statusCode;
  final String? message;

  @override
  String toString() {
    final String code = statusCode == null ? '' : ' HTTP $statusCode';
    final String extra = message == null || message!.isEmpty
        ? ''
        : ' ($message)';
    return 'ExternalVideoExpiredException:$code $url$extra';
  }
}

const Set<String> _kSensitiveHeaderNames = <String>{
  'authorization',
  'proxy-authorization',
  'cookie',
  'set-cookie',
  'x-api-key',
  'x-auth-token',
  'x-access-token',
  'token',
};

/// Returns `true` only when [raw] has a safe external scheme.
///
/// Always rejects `javascript:`, `data:`, and `file://` from untrusted intents.
bool isSafeExternalUrl(String? raw, {required bool allowContentScheme}) {
  if (raw == null) return false;
  final String trimmed = raw.trim();
  if (trimmed.isEmpty) return false;
  final int colon = trimmed.indexOf(':');
  if (colon <= 0) return false;
  final String scheme = trimmed.substring(0, colon).toLowerCase();
  if (scheme == 'http' || scheme == 'https') {
    final Uri? uri = Uri.tryParse(trimmed);
    return uri != null && uri.host.isNotEmpty;
  }
  if (allowContentScheme && scheme == 'content') {
    return trimmed.length > 'content://'.length &&
        trimmed.toLowerCase().startsWith('content://');
  }
  return false;
}

/// Strips empty/control-character headers and, when [forPersistence] is true,
/// removes sensitive credential headers so they are never written to disk.
Map<String, String> sanitizeExternalHttpHeaders(
  Map<String, String> raw, {
  required bool forPersistence,
}) {
  if (raw.isEmpty) return const <String, String>{};
  final Map<String, String> out = <String, String>{};
  raw.forEach((String k, String v) {
    final String key = k.trim();
    final String value = v.trim();
    if (key.isEmpty || value.isEmpty) return;
    if (_hasControlChars(key) || _hasControlChars(value)) return;
    if (forPersistence && _kSensitiveHeaderNames.contains(key.toLowerCase())) {
      return;
    }
    out[key] = value;
  });
  return Map<String, String>.unmodifiable(out);
}

bool _hasControlChars(String value) {
  for (int i = 0; i < value.length; i++) {
    final int unit = value.codeUnitAt(i);
    if (unit == 0x0A || unit == 0x0D || unit == 0x00) return true;
  }
  return false;
}

String _shortSha1(String input) =>
    sha1.convert(utf8.encode(input.trim())).toString().substring(0, 12);

/// Canonical history/dedup identifier for an external video.
String externalVideoRequestId({
  required ExternalVideoKind kind,
  required String canonicalUrl,
  String? youtubeVideoId,
}) {
  if (kind == ExternalVideoKind.youtube &&
      youtubeVideoId != null &&
      youtubeVideoId.isNotEmpty) {
    return 'yt:$youtubeVideoId';
  }
  if (kind == ExternalVideoKind.localFile) {
    return 'uri:${_shortSha1(canonicalUrl)}';
  }
  return 'url:${_shortSha1(canonicalUrl)}';
}

/// Decoupled description of an external video launch request.
///
/// Designed for Android Intents today (`ACTION_SEND`, `ACTION_VIEW`, Flow Tube
/// rich extras) and ready for future 3.2 (YouTube comments/chat/SponsorBlock)
/// and native Flow Tube modules without coupling to `video_books`.
@immutable
class ExternalVideoRequest {
  const ExternalVideoRequest({
    required this.id,
    required this.kind,
    required this.origin,
    required this.canonicalUrl,
    required this.playbackUrl,
    this.audioStreamUrl,
    this.youtubeRef,
    this.title,
    this.channelName,
    this.thumbnailUrl,
    this.mimeType,
    this.initialPositionMs,
    this.httpHeaders = const <String, String>{},
    this.isTemporaryStream = false,
    this.originApp,
    this.returnToCallerOnExit = false,
    this.syncSessionId,
    this.hasProgressSync = false,
  });

  final String id;
  final ExternalVideoKind kind;
  final ExternalVideoOrigin origin;
  final String canonicalUrl;
  final String playbackUrl;
  final String? audioStreamUrl;
  final YouTubeVideoRef? youtubeRef;
  final String? title;
  final String? channelName;
  final String? thumbnailUrl;
  final String? mimeType;
  final int? initialPositionMs;
  final Map<String, String> httpHeaders;
  final bool isTemporaryStream;
  final String? originApp;
  final bool returnToCallerOnExit;

  /// Ephemeral in-memory sync session ID (never persisted in history).
  final String? syncSessionId;

  /// True only when Android registered an active in-memory `PendingIntent` for
  /// [syncSessionId] and [youtubeVideoId]. Never persisted in history.
  final bool hasProgressSync;

  String? get youtubeVideoId => youtubeRef?.videoId;

  bool get hasExplicitDirectStream =>
      kind == ExternalVideoKind.youtube &&
      playbackUrl != canonicalUrl &&
      isSafeExternalUrl(playbackUrl, allowContentScheme: false);

  String get displayTitle {
    final String? t = title?.trim();
    if (t != null && t.isNotEmpty) return t;
    if (youtubeRef != null) return 'YouTube (${youtubeRef!.videoId})';
    final Uri? uri = Uri.tryParse(canonicalUrl);
    if (uri != null && uri.pathSegments.isNotEmpty) {
      final String last = uri.pathSegments.last.trim();
      if (last.isNotEmpty) return last;
    }
    return canonicalUrl;
  }

  /// Builds an [ExternalVideoRequest] from the native `ExternalVideoChannel`
  /// payload map, or returns `null` when the payload has no safe playable target.
  static ExternalVideoRequest? fromAndroidPayload(
    Map<Object?, Object?> payload, {
    bool returnToCallerOnExit = true,
  }) {
    if (payload['invalidPayload'] == true) return null;

    final String? action = _asString(payload['action']);
    final String? alias = _asString(payload['alias']);
    final String? originApp = _asString(payload['originApp']);
    final String? mimeType = _asString(payload['mimeType']);
    final String? title = _asString(payload['title']);
    final String? channelName = _asString(payload['channelName']);
    final int? explicitPositionMs = _asNonNegativeInt(payload['positionMs']);
    final bool hasPersistablePermission =
        payload['hasPersistablePermission'] == true;

    final Map<String, String> headers = _readHeaders(payload['headers']);

    final String? rawUrl = _safeOrNull(
      _asString(payload['rawUrl']),
      allowContentScheme: true,
    );
    final String? streamUrl = _safeOrNull(
      _asString(payload['streamUrl']),
      allowContentScheme: true,
    );
    final String? canonicalExtra = _safeOrNull(
      _asString(payload['canonicalUrl']),
      allowContentScheme: false,
    );
    final String? audioUrl = _safeOrNull(
      _asString(payload['audioUrl']),
      allowContentScheme: false,
    );
    final String? thumbnailExtra = _safeOrNull(
      _asString(payload['thumbnailUrl']),
      allowContentScheme: false,
    );
    final String? sharedText = _asString(payload['sharedText']);
    final String? explicitVideoId = _asString(payload['youtubeVideoId']);
    final String? syncSessionId = _asString(payload['syncSessionId']);
    final bool hasProgressSync =
        payload['hasProgressSync'] == true && syncSessionId != null;

    final ExternalVideoOrigin origin = _resolveOrigin(
      action: action,
      alias: alias,
      originApp: originApp,
    );

    // 1. Resolve YouTube reference if present anywhere in explicit extras, URL, or shared text.
    YouTubeVideoRef? ytRef = YouTubeVideoRef.fromVideoId(
      explicitVideoId,
      startMs: explicitPositionMs,
    );
    if (ytRef == null && canonicalExtra != null) {
      ytRef = YouTubeVideoRef.tryParse(canonicalExtra);
    }
    if (ytRef == null && rawUrl != null && !rawUrl.startsWith('content://')) {
      ytRef = YouTubeVideoRef.tryParse(rawUrl);
    }
    if (ytRef == null && sharedText != null) {
      ytRef = YouTubeVideoRef.tryParse(sharedText);
    }

    if (ytRef != null) {
      final String canonical = ytRef.canonicalUrl;
      final String playback = streamUrl ?? canonical;
      final String id = externalVideoRequestId(
        kind: ExternalVideoKind.youtube,
        canonicalUrl: canonical,
        youtubeVideoId: ytRef.videoId,
      );
      return ExternalVideoRequest(
        id: id,
        kind: ExternalVideoKind.youtube,
        origin: origin,
        canonicalUrl: canonical,
        playbackUrl: playback,
        audioStreamUrl: audioUrl,
        youtubeRef: ytRef,
        title: title,
        channelName: channelName,
        thumbnailUrl: thumbnailExtra ?? ytRef.thumbnailUrl,
        mimeType: mimeType,
        initialPositionMs: explicitPositionMs ?? ytRef.startMs,
        httpHeaders: headers,
        isTemporaryStream: false,
        originApp: originApp,
        returnToCallerOnExit: returnToCallerOnExit,
        syncSessionId: hasProgressSync ? syncSessionId : null,
        hasProgressSync: hasProgressSync,
      );
    }

    // 2. Non-YouTube target: prefer explicit stream_url / canonical_url / rawUrl / HTTP URL in shared text.
    final String? sharedHttpUrl = sharedText == null
        ? null
        : _safeOrNull(
            extractFirstHttpUrl(sharedText),
            allowContentScheme: false,
          );
    final String? targetUrl =
        streamUrl ?? rawUrl ?? canonicalExtra ?? sharedHttpUrl;
    if (targetUrl == null) return null;

    final bool isContent = targetUrl.toLowerCase().startsWith('content://');
    final ExternalVideoKind kind = isContent
        ? ExternalVideoKind.localFile
        : ExternalVideoKind.directStream;
    final String canonical = canonicalExtra ?? targetUrl;
    final bool isTemp = isContent ? !hasPersistablePermission : true;
    final String id = externalVideoRequestId(
      kind: kind,
      canonicalUrl: canonical,
    );

    return ExternalVideoRequest(
      id: id,
      kind: kind,
      origin: origin,
      canonicalUrl: canonical,
      playbackUrl: targetUrl,
      audioStreamUrl: audioUrl,
      title: title,
      channelName: channelName,
      thumbnailUrl: thumbnailExtra,
      mimeType: mimeType,
      initialPositionMs: explicitPositionMs,
      httpHeaders: headers,
      isTemporaryStream: isTemp,
      originApp: originApp,
      returnToCallerOnExit: returnToCallerOnExit,
    );
  }

  static ExternalVideoOrigin _resolveOrigin({
    required String? action,
    required String? alias,
    required String? originApp,
  }) {
    final String lowerApp = originApp?.toLowerCase() ?? '';
    if (lowerApp.contains('flowtube') || lowerApp.contains('flow_tube')) {
      return ExternalVideoOrigin.flowTube;
    }
    if (alias != null && alias.contains('WatchInFushiShareAlias')) {
      return ExternalVideoOrigin.androidShare;
    }
    if (action == 'android.intent.action.SEND') {
      return ExternalVideoOrigin.androidShare;
    }
    return ExternalVideoOrigin.androidView;
  }

  static String? _safeOrNull(String? raw, {required bool allowContentScheme}) {
    if (raw == null) return null;
    return isSafeExternalUrl(raw, allowContentScheme: allowContentScheme)
        ? raw.trim()
        : null;
  }

  static String? _asString(Object? raw) {
    if (raw is! String) return null;
    final String s = raw.trim();
    return s.isEmpty ? null : s;
  }

  static int? _asNonNegativeInt(Object? raw) {
    if (raw is int) return raw >= 0 ? raw : null;
    if (raw is num) {
      final int v = raw.toInt();
      return v >= 0 ? v : null;
    }
    if (raw is String) {
      final int? v = int.tryParse(raw.trim());
      return v != null && v >= 0 ? v : null;
    }
    return null;
  }

  static Map<String, String> _readHeaders(Object? raw) {
    if (raw is! Map) return const <String, String>{};
    final Map<String, String> parsed = <String, String>{};
    raw.forEach((Object? k, Object? v) {
      if (k is String && v is String) parsed[k] = v;
    });
    return sanitizeExternalHttpHeaders(parsed, forPersistence: false);
  }
}

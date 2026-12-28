import 'package:flutter/foundation.dart';
import 'package:fushi/src/media/video/external/external_video_request.dart';
import 'package:fushi/src/media/video/external/youtube_video_ref.dart';

/// Persisted record in `<supportRoot>/external_video_history.json`.
///
/// Kept deliberately outside Drift `video_books` so external videos never
/// pollute the local video library, sync stream families, or require a DB migration.
@immutable
class ExternalVideoHistoryEntry {
  const ExternalVideoHistoryEntry({
    required this.id,
    required this.kind,
    required this.canonicalUrl,
    required this.title,
    required this.lastPositionMs,
    required this.durationMs,
    required this.lastWatchedAtMs,
    required this.origin,
    required this.isTemporaryStream,
    this.youtubeVideoId,
    this.channelName,
    this.thumbnailUrl,
    this.originApp,
    this.mimeType,
    this.httpHeaders = const <String, String>{},
  });

  final String id;
  final ExternalVideoKind kind;
  final String canonicalUrl;
  final String? youtubeVideoId;
  final String title;
  final String? channelName;
  final String? thumbnailUrl;
  final int lastPositionMs;
  final int durationMs;
  final int lastWatchedAtMs;
  final ExternalVideoOrigin origin;
  final String? originApp;
  final bool isTemporaryStream;
  final String? mimeType;
  final Map<String, String> httpHeaders;

  double? get progress =>
      durationMs > 0 ? (lastPositionMs / durationMs).clamp(0.0, 1.0) : null;

  bool get isCompleted =>
      durationMs > 0 && lastPositionMs >= (durationMs * 0.9).round();

  ExternalVideoHistoryEntry copyWith({
    String? title,
    String? channelName,
    String? thumbnailUrl,
    int? lastPositionMs,
    int? durationMs,
    int? lastWatchedAtMs,
    ExternalVideoOrigin? origin,
    String? originApp,
    bool? isTemporaryStream,
    String? mimeType,
    Map<String, String>? httpHeaders,
  }) => ExternalVideoHistoryEntry(
    id: id,
    kind: kind,
    canonicalUrl: canonicalUrl,
    youtubeVideoId: youtubeVideoId,
    title: title ?? this.title,
    channelName: channelName ?? this.channelName,
    thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
    lastPositionMs: lastPositionMs ?? this.lastPositionMs,
    durationMs: durationMs ?? this.durationMs,
    lastWatchedAtMs: lastWatchedAtMs ?? this.lastWatchedAtMs,
    origin: origin ?? this.origin,
    originApp: originApp ?? this.originApp,
    isTemporaryStream: isTemporaryStream ?? this.isTemporaryStream,
    mimeType: mimeType ?? this.mimeType,
    httpHeaders: httpHeaders == null
        ? this.httpHeaders
        : sanitizeExternalHttpHeaders(httpHeaders, forPersistence: true),
  );

  ExternalVideoRequest toRequest({bool returnToCallerOnExit = false}) {
    final YouTubeVideoRef? ytRef =
        kind == ExternalVideoKind.youtube && youtubeVideoId != null
        ? YouTubeVideoRef.fromVideoId(youtubeVideoId)
        : null;
    return ExternalVideoRequest(
      id: id,
      kind: kind,
      origin: origin,
      canonicalUrl: canonicalUrl,
      playbackUrl: canonicalUrl,
      youtubeRef: ytRef,
      title: title,
      channelName: channelName,
      thumbnailUrl: thumbnailUrl,
      mimeType: mimeType,
      initialPositionMs: lastPositionMs > 0 ? lastPositionMs : null,
      httpHeaders: httpHeaders,
      isTemporaryStream: isTemporaryStream,
      originApp: originApp,
      returnToCallerOnExit: returnToCallerOnExit,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'kind': kind.name,
    'canonicalUrl': canonicalUrl,
    if (youtubeVideoId != null) 'youtubeVideoId': youtubeVideoId,
    'title': title,
    if (channelName != null) 'channelName': channelName,
    if (thumbnailUrl != null) 'thumbnailUrl': thumbnailUrl,
    'lastPositionMs': lastPositionMs,
    'durationMs': durationMs,
    'lastWatchedAtMs': lastWatchedAtMs,
    'origin': origin.name,
    if (originApp != null) 'originApp': originApp,
    'isTemporaryStream': isTemporaryStream,
    if (mimeType != null) 'mimeType': mimeType,
    if (httpHeaders.isNotEmpty)
      'httpHeaders': sanitizeExternalHttpHeaders(
        httpHeaders,
        forPersistence: true,
      ),
  };

  static ExternalVideoHistoryEntry? fromJson(Map<String, dynamic> json) {
    final Object? id = json['id'];
    final Object? canonicalUrl = json['canonicalUrl'];
    final Object? title = json['title'];
    if (id is! String || id.isEmpty) return null;
    if (canonicalUrl is! String || canonicalUrl.isEmpty) return null;
    if (title is! String || title.isEmpty) return null;

    final ExternalVideoKind kind = _parseEnum(
      ExternalVideoKind.values,
      json['kind'],
      ExternalVideoKind.directStream,
    );
    final ExternalVideoOrigin origin = _parseEnum(
      ExternalVideoOrigin.values,
      json['origin'],
      ExternalVideoOrigin.androidView,
    );
    final Map<String, String> headers = <String, String>{};
    final Object? rawHeaders = json['httpHeaders'];
    if (rawHeaders is Map) {
      rawHeaders.forEach((Object? k, Object? v) {
        if (k is String && v is String) headers[k] = v;
      });
    }
    return ExternalVideoHistoryEntry(
      id: id,
      kind: kind,
      canonicalUrl: canonicalUrl,
      youtubeVideoId: json['youtubeVideoId'] is String
          ? json['youtubeVideoId'] as String
          : null,
      title: title,
      channelName: json['channelName'] is String
          ? json['channelName'] as String
          : null,
      thumbnailUrl: json['thumbnailUrl'] is String
          ? json['thumbnailUrl'] as String
          : null,
      lastPositionMs: _asNonNegativeInt(json['lastPositionMs']),
      durationMs: _asNonNegativeInt(json['durationMs']),
      lastWatchedAtMs: _asNonNegativeInt(json['lastWatchedAtMs']),
      origin: origin,
      originApp: json['originApp'] is String
          ? json['originApp'] as String
          : null,
      isTemporaryStream: json['isTemporaryStream'] == true,
      mimeType: json['mimeType'] is String ? json['mimeType'] as String : null,
      httpHeaders: sanitizeExternalHttpHeaders(headers, forPersistence: true),
    );
  }

  static int _asNonNegativeInt(Object? raw) {
    if (raw is int) return raw >= 0 ? raw : 0;
    if (raw is num) {
      final int v = raw.toInt();
      return v >= 0 ? v : 0;
    }
    return 0;
  }

  static T _parseEnum<T extends Enum>(List<T> values, Object? raw, T fallback) {
    if (raw is String) {
      for (final T v in values) {
        if (v.name == raw) return v;
      }
    }
    return fallback;
  }
}

/// Human-readable origin label for an [ExternalVideoHistoryEntry] (channel name,
/// `YouTube`, caller app/host, or [fallbackExternalLabel]).
String externalVideoOriginLabel(
  ExternalVideoHistoryEntry entry, {
  required String fallbackExternalLabel,
}) {
  final String? channel = entry.channelName?.trim();
  if (channel != null && channel.isNotEmpty) return channel;
  if (entry.kind == ExternalVideoKind.youtube) return 'YouTube';
  final String? app = entry.originApp?.trim();
  if (app != null && app.isNotEmpty) return app;
  final Uri? uri = Uri.tryParse(entry.canonicalUrl);
  final String? host = uri?.host.trim();
  if (host != null && host.isNotEmpty) {
    return host.startsWith('www.') ? host.substring(4) : host;
  }
  return fallbackExternalLabel;
}

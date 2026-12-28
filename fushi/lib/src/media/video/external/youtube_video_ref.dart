import 'package:flutter/foundation.dart';
import 'package:fushi/src/web_browser/features/play_in_fushi/youtube_watch_page.dart'
    show
        youtubeCanonicalWatchUrl,
        youtubeWatchPlaylistIdOf,
        youtubeWatchVideoIdOf;
import 'package:fushi_engine/media/video/youtube_source_resolver.dart'
    show youtubeThumbnailUrl;

final RegExp _kHttpUrlInText = RegExp(r'https?://[^\s<>"{}|\\^`\[\]]+');
final RegExp _kTrailingPunctuation = RegExp(r'[),.;:!?]+$');
final RegExp _kYoutubeIdShape = RegExp(r'^[A-Za-z0-9_-]{11}$');
final RegExp _kCompoundDuration = RegExp(
  r'^(?:(\d+)h)?(?:(\d+)m)?(?:(\d+)s?)?$',
  caseSensitive: false,
);

/// Extracts the first `http://` or `https://` URL embedded in shared text.
String? extractFirstHttpUrl(String raw) {
  final Match? match = _kHttpUrlInText.firstMatch(raw);
  if (match == null) return null;
  final String cleaned = match.group(0)!.replaceAll(_kTrailingPunctuation, '');
  final Uri? uri = Uri.tryParse(cleaned);
  if (uri == null) return null;
  final String scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;
  if (uri.host.isEmpty) return null;
  return uri.toString();
}

/// Parses YouTube start timestamp parameters (`t=90`, `t=1m30s`, `t=1h2m3s`, `start=42`).
int? parseYoutubeTimestampMs(String? raw) {
  if (raw == null) return null;
  final String s = raw.trim();
  if (s.isEmpty) return null;
  final int? plainSeconds = int.tryParse(s);
  if (plainSeconds != null) {
    return plainSeconds > 0 ? plainSeconds * 1000 : null;
  }
  final Match? match = _kCompoundDuration.firstMatch(s);
  if (match == null) return null;
  final int hours = int.tryParse(match.group(1) ?? '') ?? 0;
  final int minutes = int.tryParse(match.group(2) ?? '') ?? 0;
  final int seconds = int.tryParse(match.group(3) ?? '') ?? 0;
  final int totalSeconds = hours * 3600 + minutes * 60 + seconds;
  return totalSeconds > 0 ? totalSeconds * 1000 : null;
}

/// Canonical reference to a YouTube video parsed from any supported URL shape
/// (`watch?v=`, `youtu.be/`, `/shorts/`, `/live/`, `/embed/`, `m.youtube.com`,
/// `music.youtube.com`, `youtube-nocookie.com/embed/`) or shared text containing
/// such a URL.
@immutable
class YouTubeVideoRef {
  const YouTubeVideoRef({required this.videoId, this.startMs, this.playlistId});

  final String videoId;
  final int? startMs;
  final String? playlistId;

  String get canonicalUrl => youtubeCanonicalWatchUrl(videoId);

  String get thumbnailUrl => youtubeThumbnailUrl(videoId);

  /// Validates a bare 11-character YouTube video ID.
  static YouTubeVideoRef? fromVideoId(
    String? rawId, {
    int? startMs,
    String? playlistId,
  }) {
    if (rawId == null) return null;
    final String id = rawId.trim();
    if (!_kYoutubeIdShape.hasMatch(id)) return null;
    return YouTubeVideoRef(
      videoId: id,
      startMs: startMs != null && startMs > 0 ? startMs : null,
      playlistId: playlistId,
    );
  }

  /// Parses [raw] (a URL or shared text snippet containing a URL).
  /// Returns `null` when no valid HTTP(S) YouTube video URL is present.
  static YouTubeVideoRef? tryParse(String raw) {
    final String trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    Uri? uri = Uri.tryParse(trimmed);
    if (uri == null ||
        (uri.scheme.toLowerCase() != 'http' &&
            uri.scheme.toLowerCase() != 'https') ||
        uri.host.isEmpty) {
      final String? extracted = extractFirstHttpUrl(trimmed);
      if (extracted == null) return null;
      uri = Uri.tryParse(extracted);
      if (uri == null) return null;
    }
    final String? videoId = youtubeWatchVideoIdOf(uri);
    if (videoId == null) return null;
    final int? startMs =
        parseYoutubeTimestampMs(uri.queryParameters['t']) ??
        parseYoutubeTimestampMs(uri.queryParameters['start']) ??
        _parseFragmentTimestampMs(uri.fragment);
    return YouTubeVideoRef(
      videoId: videoId,
      startMs: startMs,
      playlistId: youtubeWatchPlaylistIdOf(uri),
    );
  }

  static int? _parseFragmentTimestampMs(String fragment) {
    if (fragment.isEmpty) return null;
    final String trimmed = fragment.trim();
    if (trimmed.startsWith('t=')) {
      return parseYoutubeTimestampMs(trimmed.substring(2));
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is YouTubeVideoRef &&
      other.videoId == videoId &&
      other.startMs == startMs &&
      other.playlistId == playlistId;

  @override
  int get hashCode => Object.hash(videoId, startMs, playlistId);
}

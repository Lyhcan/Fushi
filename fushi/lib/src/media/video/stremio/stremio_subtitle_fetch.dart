/// Bounded, redirect-validated download of an addon-supplied subtitle file.
///
/// A subtitle URL is untrusted input like a stream URL, and unlike a stream the
/// app (not libmpv) performs the request, so it can enforce what the player
/// cannot:
///
/// * every hop (the first URL and every redirect target) passes
///   [assessStremioSubtitleUrl], so a public URL cannot bounce the request to
///   loopback or link-local;
/// * redirects are followed manually, at most [maxRedirects];
/// * the body is read incrementally and the transfer is aborted past
///   [maxBytes], never buffered whole first;
/// * one deadline covers connect, redirects and body.
///
/// Pure Dart + `package:http`, no app imports.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fushi/src/media/video/stremio/stremio_stream_safety.dart';
import 'package:fushi_engine/media/video/video_subtitle_source.dart'
    show SubtitleFormat;
import 'package:http/http.dart' as http;

/// Largest subtitle accepted (text subtitle files are tens of KiB; this leaves
/// room for large ASS files with embedded fonts' metadata).
const int kStremioSubtitleMaxBytes = 4 * 1024 * 1024;

/// Total budget for one subtitle download.
const Duration kStremioSubtitleTimeout = Duration(seconds: 20);

/// A subtitle download that was refused or failed. [code] is a stable short
/// code and never contains a URL.
final class StremioSubtitleException implements Exception {
  const StremioSubtitleException(this.code);

  /// `blocked` | `redirects` | `status` | `too_large` | `timeout` | `malformed`.
  final String code;

  @override
  String toString() => 'StremioSubtitleException($code)';
}

/// True when [bytes] starts with the gzip magic header (`0x1F 0x8B`).
bool isGzipBytes(Uint8List bytes) =>
    bytes.length >= 2 && bytes[0] == 0x1F && bytes[1] == 0x8B;

/// Decompresses raw gzipped subtitle [raw] bytes incrementally with a strict
/// output ceiling ([maxBytes]) to defeat gzip bombs. Non-gzip bytes are
/// returned unchanged.
Uint8List decodeStremioSubtitleBytes(
  Uint8List raw, {
  int maxBytes = kStremioSubtitleMaxBytes,
}) {
  if (!isGzipBytes(raw)) return raw;
  final BytesBuilder out = BytesBuilder(copy: false);
  final ByteConversionSink inputSink;
  try {
    inputSink = gzip.decoder.startChunkedConversion(
      _BoundedByteSink(out, maxBytes),
    );
    const int chunkSize = 8192;
    for (int offset = 0; offset < raw.length; offset += chunkSize) {
      final int end = offset + chunkSize < raw.length
          ? offset + chunkSize
          : raw.length;
      inputSink.add(Uint8List.sublistView(raw, offset, end));
    }
    inputSink.close();
  } on StremioSubtitleException {
    rethrow;
  } on Object {
    throw const StremioSubtitleException('malformed');
  }
  return out.takeBytes();
}

final class _BoundedByteSink implements Sink<List<int>> {
  _BoundedByteSink(this._out, this._maxBytes);

  final BytesBuilder _out;
  final int _maxBytes;

  @override
  void add(List<int> data) {
    if (_out.length + data.length > _maxBytes) {
      throw const StremioSubtitleException('too_large');
    }
    _out.add(data);
  }

  @override
  void close() {}
}

/// Strips leading UTF-8 BOM (`\uFEFF`) and leading whitespace/newlines.
String stripSubtitleLeadingBomAndWhitespace(String content) =>
    content.replaceFirst(RegExp(r'^[\s\uFEFF]+'), '');

/// Detects the real [SubtitleFormat] from subtitle text content regardless of
/// the URL or filename extension (`WEBVTT` -> VTT, `[Script Info]` /
/// `[V4+ Styles]` -> ASS, fallback SRT).
SubtitleFormat detectSubtitleFormatFromContent(String content) {
  final String normalized = stripSubtitleLeadingBomAndWhitespace(content);
  if (RegExp(r'^WEBVTT(\s|$)', caseSensitive: false).hasMatch(normalized)) {
    return SubtitleFormat.vtt;
  }
  if (RegExp(
    r'\[(Script Info|V4\+? Styles)\]',
    caseSensitive: false,
  ).hasMatch(normalized)) {
    return SubtitleFormat.ass;
  }
  return SubtitleFormat.srt;
}

/// Downloads [uri] with bounded size, manual redirect validation (every hop
/// passes [assessStremioSubtitleUrl]) and a single deadline. Shared by addon
/// subtitle files and episode thumbnails.
Future<Uint8List> fetchStremioBytes({
  required http.Client client,
  required Uri uri,
  required Map<String, String> Function(Uri hop) headersFor,
  int maxBytes = kStremioSubtitleMaxBytes,
  Duration timeout = kStremioSubtitleTimeout,
  int maxRedirects = 3,
}) async {
  final DateTime deadline = DateTime.now().add(timeout);
  Duration remaining() {
    final Duration left = deadline.difference(DateTime.now());
    if (left <= Duration.zero) throw const StremioSubtitleException('timeout');
    return left;
  }

  Uri current = uri;
  for (int hop = 0; hop <= maxRedirects; hop++) {
    if (!assessStremioSubtitleUrl(current.toString()).accepted) {
      throw const StremioSubtitleException('blocked');
    }
    final Completer<void> abort = Completer<void>();
    void abortTransfer() {
      if (!abort.isCompleted) abort.complete();
    }

    final http.AbortableRequest request =
        http.AbortableRequest('GET', current, abortTrigger: abort.future)
          ..followRedirects = false
          ..headers.addAll(headersFor(current));
    try {
      final http.StreamedResponse response = await client
          .send(request)
          .timeout(remaining());
      final int status = response.statusCode;
      if (status == 301 ||
          status == 302 ||
          status == 303 ||
          status == 307 ||
          status == 308) {
        final String? location = response.headers['location'];
        abortTransfer();
        if (location == null || location.isEmpty) {
          throw const StremioSubtitleException('status');
        }
        current = current.resolve(location);
        continue;
      }
      if (status < 200 || status >= 300) {
        throw const StremioSubtitleException('status');
      }
      final int? declared = response.contentLength;
      if (declared != null && declared > maxBytes) {
        throw const StremioSubtitleException('too_large');
      }
      final BytesBuilder body = BytesBuilder(copy: false);
      await response.stream
          .forEach((List<int> chunk) {
            if (body.length + chunk.length > maxBytes) {
              throw const StremioSubtitleException('too_large');
            }
            body.add(chunk);
          })
          .timeout(remaining());
      return body.takeBytes();
    } on TimeoutException {
      throw const StremioSubtitleException('timeout');
    } finally {
      abortTransfer();
    }
  }
  throw const StremioSubtitleException('redirects');
}

/// Downloads [uri] into [dest]. [headersFor] is asked once per hop with that
/// hop's URL, so same-site and cross-site hops get different headers.
Future<void> fetchStremioSubtitle({
  required http.Client client,
  required Uri uri,
  required File dest,
  required Map<String, String> Function(Uri hop) headersFor,
  int maxBytes = kStremioSubtitleMaxBytes,
  Duration timeout = kStremioSubtitleTimeout,
  int maxRedirects = 3,
}) async {
  final Uint8List rawBytes = await fetchStremioBytes(
    client: client,
    uri: uri,
    headersFor: headersFor,
    maxBytes: maxBytes,
    timeout: timeout,
    maxRedirects: maxRedirects,
  );
  final Uint8List decoded = decodeStremioSubtitleBytes(
    rawBytes,
    maxBytes: maxBytes,
  );
  await dest.parent.create(recursive: true);
  await dest.writeAsBytes(decoded);
}

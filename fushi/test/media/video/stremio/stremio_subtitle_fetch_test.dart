import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/stremio/stremio_subtitle_fetch.dart';
import 'package:fushi_engine/media/video/video_subtitle_source.dart'
    show SubtitleFormat;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Directory dir;
  late File dest;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('stremio-subtitle-');
    dest = File('${dir.path}/out/sub.srt');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  http.StreamedResponse reply(
    int status, {
    List<int> body = const <int>[],
    Map<String, String> headers = const <String, String>{},
    int? contentLength,
  }) => http.StreamedResponse(
    Stream<List<int>>.value(body),
    status,
    contentLength: contentLength ?? body.length,
    headers: headers,
  );

  Future<void> fetch(
    MockClient client, {
    String url = 'https://subs.example/a.srt',
    Map<String, String> Function(Uri hop)? headersFor,
    int maxBytes = 1024,
    Duration timeout = const Duration(seconds: 5),
  }) => fetchStremioSubtitle(
    client: client,
    uri: Uri.parse(url),
    dest: dest,
    headersFor: headersFor ?? (Uri _) => const <String, String>{},
    maxBytes: maxBytes,
    timeout: timeout,
  );

  Matcher failsWith(String code) => throwsA(
    isA<StremioSubtitleException>().having(
      (StremioSubtitleException e) => e.code,
      'code',
      code,
    ),
  );

  test('writes the body and creates missing parent directories', () async {
    final MockClient client = MockClient.streaming(
      (http.BaseRequest request, http.ByteStream body) async => reply(
        200,
        body: utf8.encode('1\n00:00:01,000 --> 00:00:02,000\nhi\n'),
      ),
    );
    await fetch(client);
    expect(await dest.readAsString(), contains('hi'));
  });

  test('sends the headers chosen for each hop', () async {
    final List<Map<String, String>> seen = <Map<String, String>>[];
    final MockClient client = MockClient.streaming((
      http.BaseRequest request,
      http.ByteStream body,
    ) async {
      seen.add(Map<String, String>.of(request.headers));
      if (request.url.host == 'subs.example') {
        return reply(
          302,
          headers: <String, String>{'location': 'https://mirror.example/b.srt'},
        );
      }
      return reply(200, body: utf8.encode('ok'));
    });
    await fetch(
      client,
      headersFor: (Uri hop) => hop.host == 'subs.example'
          ? <String, String>{'Referer': 'https://site.example/'}
          : <String, String>{'User-Agent': 'UA'},
    );
    expect(seen, hasLength(2));
    expect(seen[0]['Referer'], 'https://site.example/');
    expect(seen[1].containsKey('Referer'), isFalse);
    expect(seen[1]['User-Agent'], 'UA');
  });

  test('a redirect to loopback or link-local is refused', () async {
    for (final String target in <String>[
      'http://127.0.0.1/a.srt',
      'http://localhost/a.srt',
      'http://169.254.169.254/latest',
      'file:///etc/passwd',
    ]) {
      int requests = 0;
      final MockClient client = MockClient.streaming((
        http.BaseRequest request,
        http.ByteStream body,
      ) async {
        requests++;
        return reply(302, headers: <String, String>{'location': target});
      });
      await expectLater(fetch(client), failsWith('blocked'), reason: target);
      expect(requests, 1, reason: 'the hidden target must never be requested');
    }
  });

  test('a first URL that is blocked is never requested', () async {
    int requests = 0;
    final MockClient client = MockClient.streaming((
      http.BaseRequest request,
      http.ByteStream body,
    ) async {
      requests++;
      return reply(200);
    });
    await expectLater(
      fetch(client, url: 'http://127.0.0.1/a.srt'),
      failsWith('blocked'),
    );
    expect(requests, 0);
  });

  test('redirect loops stop after three hops', () async {
    int requests = 0;
    final MockClient client = MockClient.streaming((
      http.BaseRequest request,
      http.ByteStream body,
    ) async {
      requests++;
      return reply(302, headers: <String, String>{'location': '/again.srt'});
    });
    await expectLater(fetch(client), failsWith('redirects'));
    expect(requests, 4);
  });

  test('error statuses and empty redirects fail with a short code', () async {
    final MockClient notFound = MockClient.streaming(
      (http.BaseRequest r, http.ByteStream b) async => reply(404),
    );
    await expectLater(fetch(notFound), failsWith('status'));
    final MockClient noLocation = MockClient.streaming(
      (http.BaseRequest r, http.ByteStream b) async => reply(302),
    );
    await expectLater(fetch(noLocation), failsWith('status'));
    expect(await dest.exists(), isFalse);
  });

  test('a declared oversize body is refused before reading it', () async {
    final MockClient client = MockClient.streaming(
      (http.BaseRequest r, http.ByteStream b) async =>
          reply(200, body: const <int>[1], contentLength: 5000),
    );
    await expectLater(fetch(client), failsWith('too_large'));
    expect(await dest.exists(), isFalse);
  });

  test('an undeclared oversize body is cut off while streaming', () async {
    final MockClient client = MockClient.streaming((
      http.BaseRequest r,
      http.ByteStream b,
    ) async {
      return http.StreamedResponse(
        Stream<List<int>>.fromIterable(<List<int>>[
          List<int>.filled(600, 65),
          List<int>.filled(600, 66),
        ]),
        200,
      );
    });
    await expectLater(fetch(client), failsWith('too_large'));
    expect(await dest.exists(), isFalse);
  });

  test('a server that never answers times out', () async {
    final MockClient client = MockClient.streaming(
      (http.BaseRequest r, http.ByteStream b) =>
          Completer<http.StreamedResponse>().future,
    );
    await expectLater(
      fetch(client, timeout: const Duration(milliseconds: 50)),
      failsWith('timeout'),
    );
  });

  test('decompresses raw gzipped subtitles and blocks gzip bombs', () async {
    final String srt = '1\n00:00:01,000 --> 00:00:02,000\nhello gzip\n';
    final List<int> gzBytes = gzip.encode(utf8.encode(srt));
    final MockClient client = MockClient.streaming(
      (http.BaseRequest r, http.ByteStream b) async =>
          reply(200, body: gzBytes),
    );
    await fetch(client, url: 'https://subs.example/download/123');
    expect(await dest.readAsString(), srt);

    // Gzip bomb guard: compressed body small, decompressed exceeds maxBytes
    final Uint8List bomb = Uint8List.fromList(
      gzip.encode(List<int>.filled(4096, 65)),
    );
    expect(bomb.length, lessThan(200));
    expect(
      () => decodeStremioSubtitleBytes(bomb, maxBytes: 512),
      throwsA(
        isA<StremioSubtitleException>().having(
          (StremioSubtitleException e) => e.code,
          'code',
          'too_large',
        ),
      ),
    );
  });

  test(
    'detects real subtitle format from content with BOM and leading whitespace',
    () {
      expect(
        stripSubtitleLeadingBomAndWhitespace('\uFEFF \n\r\n  WEBVTT\nbody'),
        'WEBVTT\nbody',
      );
      expect(
        detectSubtitleFormatFromContent(
          '\uFEFFWEBVTT\n\n00:01.000 --> 00:02.000\nhi',
        ),
        SubtitleFormat.vtt,
      );
      expect(
        detectSubtitleFormatFromContent(
          '  \n\uFEFF\nWEBVTT\n\n00:01.000 --> 00:02.000\nhi',
        ),
        SubtitleFormat.vtt,
      );
      expect(
        detectSubtitleFormatFromContent(
          '\uFEFF\r\n[Script Info]\nTitle: Demo\n',
        ),
        SubtitleFormat.ass,
      );
      expect(
        detectSubtitleFormatFromContent('  \n\uFEFF[V4+ Styles]\nFormat: Name'),
        SubtitleFormat.ass,
      );
      expect(
        detectSubtitleFormatFromContent(
          '\uFEFF\n1\n00:00:01,000 --> 00:00:02,000\nhi',
        ),
        SubtitleFormat.srt,
      );
    },
  );
}

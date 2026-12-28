import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/stremio/stremio_gate.dart';
import 'package:fushi/src/media/video/stremio/stremio_stream_safety.dart';

void main() {
  group('assessStremioStream URL policy', () {
    test('accepts https and http media URLs', () {
      expect(
        assessStremioStream(url: 'https://cdn.example/video.mp4').accepted,
        isTrue,
      );
      expect(
        assessStremioStream(url: 'http://cdn.example/a.m3u8').accepted,
        isTrue,
      );
    });

    test('rejects other schemes, relative and malformed URLs', () {
      for (final String url in <String>[
        'ftp://cdn.example/a.mp4',
        'file:///etc/passwd',
        'magnet:?xt=urn:btih:abc',
        'javascript:alert(1)',
        '/relative/path.mp4',
        '',
        '   ',
        'https://',
      ]) {
        expect(
          assessStremioStream(url: url).rejection,
          StremioRejection.badUrl,
          reason: url,
        );
      }
    });

    test('rejects credentials embedded in the URL', () {
      expect(
        assessStremioStream(url: 'https://user:pw@cdn.example/a.mp4').rejection,
        StremioRejection.badUrl,
      );
    });

    test('rejects control characters and oversized URLs', () {
      expect(
        assessStremioStream(url: 'https://cdn.example/a\r\nb').rejection,
        StremioRejection.badUrl,
      );
      expect(
        assessStremioStream(
          url: 'https://cdn.example/${'a' * kStremioMaxUrlLength}',
        ).rejection,
        StremioRejection.badUrl,
      );
    });

    test('blocks loopback, link-local and unspecified targets', () {
      for (final String url in <String>[
        'http://localhost/a.mp4',
        'http://app.localhost/a.mp4',
        'http://127.0.0.1:11470/a.mp4',
        'http://127.1.2.3/a.mp4',
        'http://0.0.0.0/a.mp4',
        'http://169.254.169.254/latest/meta-data',
        'http://[::1]/a.mp4',
        'http://[::]/a.mp4',
        'http://[fe80::1]/a.mp4',
        'http://[::ffff:127.0.0.1]/a.mp4',
        'http://2130706433/a.mp4',
        'http://0x7f000001/a.mp4',
        'http://0x7f.1/a.mp4',
        'http://localhost./a.mp4',
      ]) {
        expect(
          assessStremioStream(url: url).rejection,
          StremioRejection.blockedHost,
          reason: url,
        );
      }
    });

    test('keeps ordinary hosts and private LAN servers reachable', () {
      for (final String url in <String>[
        'https://cdn.example/a.mp4',
        'http://192.168.1.20:8096/Videos/1/stream',
        'http://10.0.0.5/a.mp4',
        'https://[2606:4700:4700::1111]/a.mp4',
        'https://1.1.1.1/a.mp4',
      ]) {
        expect(assessStremioStream(url: url).accepted, isTrue, reason: url);
      }
    });
  });

  group('assessStremioStream headers', () {
    const String url = 'https://cdn.example/a.mp4';

    test('forwards only the safe set, with canonical names', () {
      final StremioAssessment result = assessStremioStream(
        url: url,
        headers: <String, String>{
          'referer': 'https://site.example/',
          'user-agent': 'Fushi-Test',
          'ORIGIN': 'https://site.example',
          'Accept-Language': 'ja',
        },
      );
      expect(result.headers, <String, String>{
        'Referer': 'https://site.example/',
        'User-Agent': 'Fushi-Test',
        'Origin': 'https://site.example',
        'Accept-Language': 'ja',
      });
    });

    test('silently drops hop-by-hop and transport headers', () {
      final StremioAssessment result = assessStremioStream(
        url: url,
        headers: <String, String>{
          'Host': 'evil.example',
          'Range': 'bytes=0-',
          'Connection': 'close',
          'Content-Length': '1',
          'X-Forwarded-For': '1.2.3.4',
          'User-Agent': 'ok',
        },
      );
      expect(result.accepted, isTrue);
      expect(result.headers, <String, String>{'User-Agent': 'ok'});
    });

    test('refuses the whole stream when a secret header is requested', () {
      for (final String name in <String>[
        'Cookie',
        'cookie',
        'Authorization',
        'Proxy-Authorization',
        'X-Auth-Token',
        'X-Session-Id',
        'X-Api-Key',
        'x-api_key',
        'X-Signature',
        'Set-Cookie',
      ]) {
        final StremioAssessment result = assessStremioStream(
          url: url,
          headers: <String, String>{'User-Agent': 'ok', name: 'secret'},
        );
        expect(
          result.rejection,
          StremioRejection.sensitiveHeaders,
          reason: name,
        );
        expect(result.headers, isEmpty);
      }
    });

    test('refuses malformed names and values (header injection)', () {
      for (final Map<String, String> headers in <Map<String, String>>{
        <String, String>{'Bad Name': 'x'},
        <String, String>{'': 'x'},
        <String, String>{'User-Agent': 'a\r\nCookie: x=1'},
        <String, String>{'User-Agent': 'a\u0000b'},
        <String, String>{
          'User-Agent': 'x' * (kStremioMaxHeaderValueLength + 1),
        },
        <String, String>{'Referer': 'not a url'},
        <String, String>{'Origin': 'javascript:alert(1)'},
      }) {
        expect(
          assessStremioStream(url: url, headers: headers).rejection,
          StremioRejection.malformedHeaders,
          reason: '$headers',
        );
      }
    });

    test('rejection values never echo the offending input', () {
      final StremioAssessment result = assessStremioStream(
        url: url,
        headers: <String, String>{'Authorization': 'Bearer top-secret'},
      );
      expect(result.rejection.toString(), isNot(contains('top-secret')));
      expect(result.uri, isNull);
    });
  });

  group('subtitle URLs and request headers', () {
    test('subtitle URLs follow the same URL policy', () {
      expect(
        assessStremioSubtitleUrl('https://subs.example/a.srt').accepted,
        isTrue,
      );
      expect(
        assessStremioSubtitleUrl('http://127.0.0.1/a.srt').rejection,
        StremioRejection.blockedHost,
      );
      expect(
        assessStremioSubtitleUrl('file:///a.srt').rejection,
        StremioRejection.badUrl,
      );
    });

    test('same-site subtitles get the stream headers, others only neutral '
        'ones', () {
      final Uri stream = Uri.parse('https://cdn.example/a.mp4');
      const Map<String, String> headers = <String, String>{
        'Referer': 'https://site.example/',
        'User-Agent': 'UA',
        'Accept-Language': 'ja',
        'Origin': 'https://site.example',
      };
      expect(
        stremioSubtitleRequestHeaders(
          streamUri: stream,
          subtitleUri: Uri.parse('https://CDN.example/a.srt'),
          streamHeaders: headers,
        ),
        headers,
      );
      expect(
        stremioSubtitleRequestHeaders(
          streamUri: stream,
          subtitleUri: Uri.parse('https://subs.example/a.srt'),
          streamHeaders: headers,
        ),
        <String, String>{'User-Agent': 'UA', 'Accept-Language': 'ja'},
      );
      expect(
        stremioSubtitleRequestHeaders(
          streamUri: stream,
          subtitleUri: Uri.parse('http://cdn.example/a.srt'),
          streamHeaders: headers,
        ).containsKey('Referer'),
        isFalse,
        reason: 'a scheme downgrade is a different site',
      );
      expect(
        stremioSubtitleRequestHeaders(
          streamUri: stream,
          subtitleUri: Uri.parse('https://subs.example/a.srt'),
          streamHeaders: const <String, String>{
            'Referer': 'https://secret.example/',
            'Origin': 'https://secret.example',
          },
        ),
        <String, String>{'User-Agent': kStremioThirdPartySubtitleUserAgent},
      );
    });
  });

  group('gate', () {
    test('both the build flag and the compliance gate are required', () {
      expect(
        stremioAvailableOn(
          buildEnabled: true,
          onlineVideoSourceAvailable: true,
        ),
        isTrue,
      );
      expect(
        stremioAvailableOn(
          buildEnabled: true,
          onlineVideoSourceAvailable: false,
        ),
        isFalse,
      );
      expect(
        stremioAvailableOn(
          buildEnabled: false,
          onlineVideoSourceAvailable: true,
        ),
        isFalse,
      );
    });

    test('the default test build has the flag off', () {
      expect(kStremioBuildEnabled, isFalse);
      expect(isStremioSourcesAvailable, isFalse);
    });
  });
}

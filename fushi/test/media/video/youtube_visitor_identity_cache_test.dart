import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fushi_core/fushi_core.dart'
    show FushiDebugPrint, fushiDebugPrint;
import 'package:fushi_engine/media/video/youtube_source_resolver.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yt;

const String _videoId = 'YADdWK2MFK8';

String _swJsData(String visitor) =>
    ")]}'${jsonEncode(<Object?>[
      <Object?>[
        null,
        null,
        <Object?>[
          <Object?>[
            <Object?>[for (int i = 0; i < 13; i++) null, visitor],
          ],
        ],
      ],
    ])}";

String _streamUrlFor(
  String clientName,
  String visitorOrTag, {
  int itag = 315,
}) =>
    'https://rr1---sn-test.googlevideo.com/videoplayback'
    '?itag=$itag&c=$clientName&vd=$visitorOrTag';

String _playerOk(String streamUrl, {int itag = 315}) =>
    jsonEncode(<String, Object?>{
      'playabilityStatus': <String, Object?>{'status': 'OK'},
      'videoDetails': <String, Object?>{'videoId': _videoId},
      'streamingData': <String, Object?>{
        'adaptiveFormats': <Object?>[
          <String, Object?>{
            'itag': itag,
            'url': streamUrl,
            'mimeType': 'video/webm; codecs="vp9"',
            'bitrate': 1400000,
            'averageBitrate': 1300000,
            'contentLength': '3433755',
            'width': 3840,
            'height': 2160,
            'fps': 60,
            'qualityLabel': '2160p60',
          },
        ],
      },
    });

String _playerUnplayable(String reason, {String status = 'LOGIN_REQUIRED'}) =>
    jsonEncode(<String, Object?>{
      'playabilityStatus': <String, Object?>{
        'status': status,
        'reason': reason,
      },
    });

Map<String, dynamic> _playerClient(http.Request req) =>
    ((jsonDecode(req.body) as Map<String, dynamic>)['context']
            as Map<String, dynamic>)['client']
        as Map<String, dynamic>;

http.Response _utf8Json(String body, {int statusCode = 200}) =>
    http.Response.bytes(
      utf8.encode(body),
      statusCode,
      headers: const <String, String>{
        'content-type': 'application/json; charset=utf-8',
      },
    );

MockClient _withRequest(Future<http.Response> Function(http.Request) handler) =>
    MockClient((http.Request req) async {
      final http.Response r = await handler(req);
      return http.Response.bytes(
        r.bodyBytes,
        r.statusCode,
        headers: r.headers,
        request: req,
      );
    });

void main() {
  test('kYoutubeVisitorIdentityMaxAttempts is 4 and TTL is 3 hours', () {
    expect(kYoutubeVisitorIdentityMaxAttempts, 4);
    expect(kYoutubeVisitorIdentityTtl, const Duration(hours: 3));
  });

  group('YoutubeVisitorIdentityCache', () {
    test(
      'stores validated value, expires at TTL, and invalidates by match',
      () {
        DateTime now = DateTime.utc(2026, 12, 28, 1, 0, 0);
        final YoutubeVisitorIdentityCache cache = YoutubeVisitorIdentityCache(
          ttl: const Duration(hours: 3),
          now: () => now,
        );

        expect(cache.getValid(), isNull);
        cache.storeValidated('vd-1');
        expect(cache.getValid(), 'vd-1');

        now = now.add(const Duration(hours: 2, minutes: 59, seconds: 59));
        expect(cache.getValid(), 'vd-1');

        expect(cache.invalidateIfMatches('vd-other'), isFalse);
        expect(cache.getValid(), 'vd-1');

        expect(cache.invalidateIfMatches('vd-1'), isTrue);
        expect(cache.getValid(), isNull);

        cache.storeValidated('vd-2');
        now = now.add(const Duration(hours: 3));
        expect(cache.getValid(), isNull);
      },
    );

    test('empty visitorData is ignored', () {
      final YoutubeVisitorIdentityCache cache = YoutubeVisitorIdentityCache();
      cache.storeValidated('');
      expect(cache.getValid(), isNull);
    });
  });

  group('visitorData reuse, rotation, and fast 403 exit', () {
    test(
      'reuses validated visitorData across resolves (1 sw.js_data)',
      () async {
        int swCalls = 0;
        int playerCalls = 0;
        final YoutubeVisitorIdentityCache cache = YoutubeVisitorIdentityCache();
        MockClient makeClient() => _withRequest((http.Request req) async {
          if (req.url.path == '/sw.js_data') {
            swCalls++;
            return http.Response(_swJsData('vd-good'), 200);
          }
          if (req.url.path == '/youtubei/v1/player') {
            playerCalls++;
            final Map<String, dynamic> c = _playerClient(req);
            expect(c['visitorData'], 'vd-good');
            expect(req.headers['X-Goog-Visitor-Id'], 'vd-good');
            return http.Response(
              _playerOk(_streamUrlFor('VISIONOS', 'vd-good')),
              200,
            );
          }
          if (req.url.host.endsWith('googlevideo.com')) {
            return http.Response('', 200);
          }
          return http.Response('unexpected ${req.url}', 404);
        });

        final yt.StreamManifest first =
            await getYoutubeManifestWithClientFallback(
              yt.YoutubeHttpClient(makeClient()),
              _videoId,
              kYoutubeManifestClientFallback,
              visitorIdentityCache: cache,
            );
        final yt.StreamManifest second =
            await getYoutubeManifestWithClientFallback(
              yt.YoutubeHttpClient(makeClient()),
              _videoId,
              kYoutubeManifestClientFallback,
              visitorIdentityCache: cache,
            );

        expect(first.streams, isNotEmpty);
        expect(second.streams, isNotEmpty);
        expect(swCalls, 1);
        expect(playerCalls, 2);
        expect(cache.getValid(), 'vd-good');
      },
    );

    test(
      'cold HEAD 403 fails fast (1 HEAD per identity), rotates up to 4, and caches only validated identity',
      () async {
        final FushiDebugPrint originalPrint = fushiDebugPrint;
        final List<String> logs = <String>[];
        fushiDebugPrint = (String? message, {int? wrapWidth}) {
          if (message != null) logs.add(message);
        };
        addTearDown(() => fushiDebugPrint = originalPrint);

        int swCalls = 0;
        final Map<String, int> headCallsByVd = <String, int>{};
        final YoutubeVisitorIdentityCache cache = YoutubeVisitorIdentityCache();
        final MockClient mock = _withRequest((http.Request req) async {
          if (req.url.path == '/sw.js_data') {
            swCalls++;
            return http.Response(_swJsData('vd-$swCalls'), 200);
          }
          if (req.url.path == '/youtubei/v1/player') {
            final Map<String, dynamic> c = _playerClient(req);
            final String vd = c['visitorData'] as String;
            return http.Response(_playerOk(_streamUrlFor('VISIONOS', vd)), 200);
          }
          if (req.method == 'HEAD' &&
              req.url.host.endsWith('googlevideo.com')) {
            final String vd = req.url.queryParameters['vd']!;
            headCallsByVd[vd] = (headCallsByVd[vd] ?? 0) + 1;
            return http.Response('', vd == 'vd-4' ? 200 : 403);
          }
          return http.Response('unexpected ${req.url}', 404);
        });

        final yt.StreamManifest manifest =
            await getYoutubeManifestWithClientFallback(
              yt.YoutubeHttpClient(mock),
              _videoId,
              kYoutubeManifestClientFallback,
              visitorIdentityCache: cache,
            );

        expect(manifest.streams, isNotEmpty);
        expect(swCalls, 4);
        expect(headCallsByVd, <String, int>{
          'vd-1': 1,
          'vd-2': 1,
          'vd-3': 1,
          'vd-4': 1,
        });
        expect(cache.getValid(), 'vd-4');
        expect(
          logs.where((String l) => l.contains('rotating visitorData')),
          hasLength(3),
        );
      },
    );

    test(
      'exhausting 4 VISIONOS identities falls through and ANDROID/IOS fail HEAD 403 in 1 attempt each',
      () async {
        int swCalls = 0;
        final Map<String, int> headCallsByClient = <String, int>{};
        final YoutubeVisitorIdentityCache cache = YoutubeVisitorIdentityCache();
        final MockClient mock = _withRequest((http.Request req) async {
          if (req.url.path == '/sw.js_data') {
            swCalls++;
            return http.Response(_swJsData('vd-$swCalls'), 200);
          }
          if (req.url.path == '/youtubei/v1/player') {
            final String name = _playerClient(req)['clientName'] as String;
            if (name == 'ANDROID_VR' || name == 'TVHTML5') {
              return _utf8Json(
                _playerUnplayable('Sign in to confirm you’re not a bot'),
              );
            }
            return http.Response(
              _playerOk(_streamUrlFor(name, 'attempt-$swCalls')),
              200,
            );
          }
          if (req.method == 'HEAD' &&
              req.url.host.endsWith('googlevideo.com')) {
            final String clientName = req.url.queryParameters['c']!;
            headCallsByClient[clientName] =
                (headCallsByClient[clientName] ?? 0) + 1;
            return http.Response('', 403);
          }
          return http.Response('unexpected ${req.url}', 404);
        });

        late YoutubeManifestException error;
        try {
          await getYoutubeManifestWithClientFallback(
            yt.YoutubeHttpClient(mock),
            _videoId,
            kYoutubeManifestClientFallback,
            visitorIdentityCache: cache,
          );
          fail('expected YoutubeManifestException');
        } on YoutubeManifestException catch (e) {
          error = e;
        }

        expect(error.isTransportFailure, isFalse);
        expect(
          error.failures,
          hasLength(kYoutubeManifestClientFallback.length),
        );
        expect(
          error.failures.first.error,
          isA<yt.YoutubeExplodeException>().having(
            (yt.YoutubeExplodeException e) => e.message,
            'message',
            contains('returned 403 (stream: 315)'),
          ),
        );
        expect(headCallsByClient, <String, int>{
          'VISIONOS': 4,
          'ANDROID': 1,
          'IOS': 1,
        });
        expect(cache.getValid(), isNull);
      },
    );

    test(
      'cached visitorData turning 403 or bot-block mid-session is invalidated and rotated',
      () async {
        final YoutubeVisitorIdentityCache cache = YoutubeVisitorIdentityCache()
          ..storeValidated('vd-stale');
        int swCalls = 0;
        final List<String> playerVisitors = <String>[];
        final MockClient mock = _withRequest((http.Request req) async {
          if (req.url.path == '/sw.js_data') {
            swCalls++;
            return http.Response(_swJsData('vd-fresh-$swCalls'), 200);
          }
          if (req.url.path == '/youtubei/v1/player') {
            final String vd = _playerClient(req)['visitorData'] as String;
            playerVisitors.add(vd);
            if (vd == 'vd-fresh-1') {
              return _utf8Json(
                _playerUnplayable('Sign in to confirm you’re not a bot'),
              );
            }
            return http.Response(_playerOk(_streamUrlFor('VISIONOS', vd)), 200);
          }
          if (req.method == 'HEAD' &&
              req.url.host.endsWith('googlevideo.com')) {
            final String vd = req.url.queryParameters['vd']!;
            return http.Response('', vd == 'vd-stale' ? 403 : 200);
          }
          return http.Response('unexpected ${req.url}', 404);
        });

        final yt.StreamManifest manifest =
            await getYoutubeManifestWithClientFallback(
              yt.YoutubeHttpClient(mock),
              _videoId,
              kYoutubeManifestClientFallback,
              visitorIdentityCache: cache,
            );

        expect(manifest.streams, isNotEmpty);
        expect(playerVisitors, <String>[
          'vd-stale',
          'vd-fresh-1',
          'vd-fresh-2',
        ]);
        expect(swCalls, 2);
        expect(cache.getValid(), 'vd-fresh-2');
      },
    );

    test('TTL expiry re-fetches a fresh visitorData', () async {
      DateTime now = DateTime.utc(2026, 12, 28, 2, 0, 0);
      final YoutubeVisitorIdentityCache cache = YoutubeVisitorIdentityCache(
        ttl: const Duration(hours: 3),
        now: () => now,
      );
      int swCalls = 0;
      MockClient makeClient() => _withRequest((http.Request req) async {
        if (req.url.path == '/sw.js_data') {
          swCalls++;
          return http.Response(_swJsData('vd-$swCalls'), 200);
        }
        if (req.url.path == '/youtubei/v1/player') {
          final String vd = _playerClient(req)['visitorData'] as String;
          return http.Response(_playerOk(_streamUrlFor('VISIONOS', vd)), 200);
        }
        if (req.url.host.endsWith('googlevideo.com')) {
          return http.Response('', 200);
        }
        return http.Response('unexpected ${req.url}', 404);
      });

      await getYoutubeManifestWithClientFallback(
        yt.YoutubeHttpClient(makeClient()),
        _videoId,
        kYoutubeManifestClientFallback,
        visitorIdentityCache: cache,
      );
      now = now.add(const Duration(hours: 2));
      await getYoutubeManifestWithClientFallback(
        yt.YoutubeHttpClient(makeClient()),
        _videoId,
        kYoutubeManifestClientFallback,
        visitorIdentityCache: cache,
      );
      expect(swCalls, 1);

      now = now.add(const Duration(hours: 1));
      await getYoutubeManifestWithClientFallback(
        yt.YoutubeHttpClient(makeClient()),
        _videoId,
        kYoutubeManifestClientFallback,
        visitorIdentityCache: cache,
      );
      expect(swCalls, 2);
      expect(cache.getValid(), 'vd-2');
    });

    test(
      'parallel resolves: warm cache shares identity and stale failure does not wipe newer validated value',
      () async {
        // Part A: warm cache shares identity with 0 sw.js_data calls.
        int warmSwCalls = 0;
        final YoutubeVisitorIdentityCache warmCache =
            YoutubeVisitorIdentityCache()..storeValidated('vd-warm');
        MockClient warmClient() => _withRequest((http.Request req) async {
          if (req.url.path == '/sw.js_data') {
            warmSwCalls++;
            return http.Response(_swJsData('unexpected'), 200);
          }
          if (req.url.path == '/youtubei/v1/player') {
            final String vd = _playerClient(req)['visitorData'] as String;
            return http.Response(_playerOk(_streamUrlFor('VISIONOS', vd)), 200);
          }
          return http.Response('', 200);
        });
        await Future.wait(<Future<yt.StreamManifest>>[
          getYoutubeManifestWithClientFallback(
            yt.YoutubeHttpClient(warmClient()),
            _videoId,
            kYoutubeManifestClientFallback,
            visitorIdentityCache: warmCache,
          ),
          getYoutubeManifestWithClientFallback(
            yt.YoutubeHttpClient(warmClient()),
            _videoId,
            kYoutubeManifestClientFallback,
            visitorIdentityCache: warmCache,
          ),
        ]);
        expect(warmSwCalls, 0);

        // Part B: B starts with vd-stale while A validates & stores vd-new;
        // B's delayed 403 must not invalidate vd-new.
        final YoutubeVisitorIdentityCache raceCache =
            YoutubeVisitorIdentityCache()..storeValidated('vd-stale');
        final Completer<void> bStartedWithStale = Completer<void>();
        final Completer<void> aValidatedNew = Completer<void>();
        int raceSwCalls = 0;

        final MockClient clientA = _withRequest((http.Request req) async {
          if (req.url.path == '/sw.js_data') {
            raceSwCalls++;
            return http.Response(_swJsData('vd-new'), 200);
          }
          if (req.url.path == '/youtubei/v1/player') {
            final String vd = _playerClient(req)['visitorData'] as String;
            return http.Response(_playerOk(_streamUrlFor('VISIONOS', vd)), 200);
          }
          if (req.method == 'HEAD') {
            final String vd = req.url.queryParameters['vd']!;
            return http.Response('', vd == 'vd-stale' ? 403 : 200);
          }
          return http.Response('unexpected', 404);
        });
        final MockClient clientB = _withRequest((http.Request req) async {
          if (req.url.path == '/sw.js_data') {
            // B just ran invalidateIfMatches('vd-stale'); A's 'vd-new' must
            // remain intact in the cache.
            expect(raceCache.getValid(), 'vd-new');
            return http.Response('stop-b', 500);
          }
          if (req.url.path == '/youtubei/v1/player') {
            final String vd = _playerClient(req)['visitorData'] as String;
            if (vd == 'vd-stale' && !bStartedWithStale.isCompleted) {
              bStartedWithStale.complete();
            }
            return http.Response(_playerOk(_streamUrlFor('VISIONOS', vd)), 200);
          }
          if (req.method == 'HEAD') {
            final String vd = req.url.queryParameters['vd']!;
            if (vd == 'vd-stale') {
              await aValidatedNew.future;
              return http.Response('', 403);
            }
            return http.Response('', 200);
          }
          return http.Response('unexpected', 404);
        });

        final Future<yt.StreamManifest> futureB =
            getYoutubeManifestWithClientFallback(
              yt.YoutubeHttpClient(clientB),
              _videoId,
              <yt.YoutubeApiClient>[kYoutubeVisionOsClient],
              visitorIdentityCache: raceCache,
            );
        await bStartedWithStale.future;
        final yt.StreamManifest manifestA =
            await getYoutubeManifestWithClientFallback(
              yt.YoutubeHttpClient(clientA),
              _videoId,
              <yt.YoutubeApiClient>[kYoutubeVisionOsClient],
              visitorIdentityCache: raceCache,
            );
        expect(manifestA.streams, isNotEmpty);
        expect(raceCache.getValid(), 'vd-new');
        aValidatedNew.complete();

        await expectLater(futureB, throwsA(isA<YoutubeManifestException>()));
        expect(raceSwCalls, 1);
        expect(raceCache.getValid(), 'vd-new');
      },
    );

    test(
      'private / unavailable / purchase-required video does not rotate or invalidate cached visitorData',
      () async {
        for (final String reason in <String>[
          'This video is private.',
          'This video requires payment to watch.',
          'Video unavailable',
        ]) {
          int visionPlayerCalls = 0;
          bool enteredPostVisionClient = false;
          final YoutubeVisitorIdentityCache cache =
              YoutubeVisitorIdentityCache()..storeValidated('vd-healthy');
          final MockClient mock = _withRequest((http.Request req) async {
            if (req.url.path == '/sw.js_data') {
              // youtube_explode's IOS client fetches sw.js_data internally;
              // VISIONOS must not fetch it here because it must not rotate.
              if (!enteredPostVisionClient) {
                fail(
                  'VISIONOS should not rotate/fetch sw.js_data for "$reason"',
                );
              }
              return _utf8Json(_swJsData('vd-ios-internal'));
            }
            if (req.url.path == '/youtubei/v1/player') {
              final String name = _playerClient(req)['clientName'] as String;
              if (name == 'VISIONOS') {
                visionPlayerCalls++;
              } else {
                enteredPostVisionClient = true;
              }
              return _utf8Json(_playerUnplayable(reason, status: 'UNPLAYABLE'));
            }
            return http.Response('unexpected', 404);
          });

          await expectLater(
            getYoutubeManifestWithClientFallback(
              yt.YoutubeHttpClient(mock),
              _videoId,
              kYoutubeManifestClientFallback,
              visitorIdentityCache: cache,
            ),
            throwsA(isA<YoutubeManifestException>()),
          );
          expect(visionPlayerCalls, 1, reason: reason);
          expect(cache.getValid(), 'vd-healthy', reason: reason);
        }
      },
    );

    test(
      'network failure does not rotate visitorData and preserves isTransportFailure and early stop',
      () async {
        final Set<String> playerClients = <String>{};
        final YoutubeVisitorIdentityCache cache = YoutubeVisitorIdentityCache()
          ..storeValidated('vd-healthy');
        final MockClient mock = _withRequest((http.Request req) async {
          if (req.url.path == '/sw.js_data') {
            fail('should not fetch sw.js_data on SocketException');
          }
          if (req.url.path == '/youtubei/v1/player') {
            playerClients.add(_playerClient(req)['clientName'] as String);
          }
          throw const SocketException('Network is unreachable');
        });

        late YoutubeManifestException error;
        try {
          await getYoutubeManifestWithClientFallback(
            yt.YoutubeHttpClient(mock),
            _videoId,
            kYoutubeManifestClientFallback,
            visitorIdentityCache: cache,
          );
          fail('expected YoutubeManifestException');
        } on YoutubeManifestException catch (e) {
          error = e;
        }

        expect(error.isTransportFailure, isTrue);
        expect(error.failures, hasLength(kYoutubeEgressFailureStreakLimit));
        expect(playerClients, <String>{'VISIONOS', 'ANDROID_VR'});
        expect(cache.getValid(), 'vd-healthy');
      },
    );

    test(
      'finally resets fastFailStreamProbe403 and only HEAD stream probes are fast-failed',
      () async {
        // Part 1: POST /youtubei/v1/player returning 403 is never treated as a
        // stream probe signal, and after failure the flag is reset.
        final YoutubeProbingHttpClient probingFailure =
            YoutubeProbingHttpClient(
              _withRequest((http.Request req) async {
                if (req.url.path == '/sw.js_data') {
                  return http.Response(_swJsData('vd-1'), 200);
                }
                if (req.url.path == '/youtubei/v1/player') {
                  return http.Response('forbidden', 403);
                }
                if (req.method == 'HEAD' &&
                    req.url.host.endsWith('googlevideo.com')) {
                  return http.Response('', 403);
                }
                return http.Response('not found', 404);
              }),
            );

        await expectLater(
          getYoutubeManifestWithClientFallback(
            probingFailure,
            _videoId,
            <yt.YoutubeApiClient>[kYoutubeVisionOsClient],
            visitorIdentityCache: YoutubeVisitorIdentityCache(),
          ),
          throwsA(isA<YoutubeManifestException>()),
        );
        expect(probingFailure.fastFailStreamProbe403, isFalse);

        // Part 2: after success, fastFailStreamProbe403 must also be reset.
        final YoutubeProbingHttpClient probingSuccess =
            YoutubeProbingHttpClient(
              _withRequest((http.Request req) async {
                if (req.url.path == '/sw.js_data') {
                  return http.Response(_swJsData('vd-ok'), 200);
                }
                if (req.url.path == '/youtubei/v1/player') {
                  return http.Response(
                    _playerOk(_streamUrlFor('VISIONOS', 'vd-ok')),
                    200,
                  );
                }
                if (req.method == 'HEAD' &&
                    req.url.host.endsWith('googlevideo.com')) {
                  return http.Response('', 200);
                }
                return http.Response('not found', 404);
              }),
            );

        final yt.StreamManifest okManifest =
            await getYoutubeManifestWithClientFallback(
              probingSuccess,
              _videoId,
              <yt.YoutubeApiClient>[kYoutubeVisionOsClient],
              visitorIdentityCache: YoutubeVisitorIdentityCache(),
            );
        expect(okManifest.streams, isNotEmpty);
        expect(probingSuccess.fastFailStreamProbe403, isFalse);

        // Part 3: non-HEAD requests and non-stream hosts returning 403 are not
        // intercepted even while fastFailStreamProbe403 is active, and after
        // endEgressWindow() HEAD stream probe 403 returns normally too.
        final YoutubeProbingHttpClient probingScope = YoutubeProbingHttpClient(
          _withRequest((http.Request req) async => http.Response('403', 403)),
        );
        addTearDown(probingScope.close);
        probingScope.beginEgressWindow(fastFailStreamProbe403: true);
        expect(
          (await probingScope.post(
            Uri.parse('https://www.youtube.com/youtubei/v1/player'),
          )).statusCode,
          403,
        );
        expect(
          (await probingScope.get(
            Uri.parse('https://www.youtube.com/sw.js_data'),
          )).statusCode,
          403,
        );
        expect(
          (await probingScope.head(
            Uri.parse('https://www.youtube.com/api/timedtext?lang=ja'),
          )).statusCode,
          403,
        );
        expect(
          (await probingScope.get(
            Uri.parse(_streamUrlFor('VISIONOS', 'vd-ok')),
          )).statusCode,
          403,
        );
        probingScope.endEgressWindow();
        expect(probingScope.fastFailStreamProbe403, isFalse);
        expect(
          (await probingScope.head(
            Uri.parse(_streamUrlFor('VISIONOS', 'vd-ok')),
          )).statusCode,
          403,
        );
      },
    );
  });
}

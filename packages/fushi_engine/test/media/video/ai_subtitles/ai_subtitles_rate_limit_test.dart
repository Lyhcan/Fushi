import 'dart:async';
import 'dart:io' show HttpDate;

import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_rate_limit.dart';
import 'package:test/test.dart';

void main() {
  group('parseRateLimitWaitSeconds', () {
    test('parses numeric Retry-After header (int and decimal)', () {
      expect(
        parseRateLimitWaitSeconds(<String, String>{'Retry-After': '12'}, ''),
        12,
      );
      expect(
        parseRateLimitWaitSeconds(<String, String>{'retry-after': '12.1'}, ''),
        13,
      );
      expect(
        parseRateLimitWaitSeconds(<String, String>{'RETRY-AFTER': '0'}, ''),
        1,
      );
    });

    test('parses RFC 7231 HTTP-date Retry-After header deterministically', () {
      final DateTime now = DateTime.utc(2026, 12, 30, 12, 0, 0);
      final String target = HttpDate.format(
        now.add(const Duration(seconds: 47)),
      );
      expect(
        parseRateLimitWaitSeconds(
          <String, String>{'Retry-After': target},
          '',
          now: now,
        ),
        47,
      );
    });

    test('parses Groq-style wait durations from response body', () {
      expect(
        parseRateLimitWaitSeconds(
          const <String, String>{},
          'Rate limit reached. Please try again in 1m12.5s.',
        ),
        73,
      );
      expect(
        parseRateLimitWaitSeconds(
          const <String, String>{},
          'Please try again in 45s.',
        ),
        45,
      );
      expect(
        parseRateLimitWaitSeconds(
          const <String, String>{},
          'Rate limit hit, try again in 500ms',
        ),
        1,
      );
      expect(
        parseRateLimitWaitSeconds(
          const <String, String>{},
          'Try again in 2h3m.',
        ),
        7380,
      );
      expect(
        parseRateLimitWaitSeconds(const <String, String>{}, 'generic error'),
        isNull,
      );
    });
  });

  group('AiRateLimitGate', () {
    test('extends pause monotonically and ticks deterministically', () async {
      DateTime now = DateTime.utc(2026, 12, 30, 12, 0, 0);
      final List<Duration> ticks = <Duration>[];
      final AiRateLimitGate gate = AiRateLimitGate(
        clock: () => now,
        sleeper: (Duration d) async {
          now = now.add(d);
        },
      );

      final DateTime first = gate.extendPause(const Duration(seconds: 5));
      final DateTime shorter = gate.extendPause(const Duration(seconds: 2));
      expect(shorter, first);

      final DateTime longer = gate.extendPause(const Duration(seconds: 3));
      expect(longer, first);

      await gate.waitUntilClear(onWaitTick: ticks.add);
      expect(ticks.length, 5);
      expect(gate.remaining(), Duration.zero);
    });

    test('cancels wait immediately via AiCancellationToken', () async {
      final AiCancellationToken token = AiCancellationToken();
      final AiRateLimitGate gate = AiRateLimitGate();
      gate.extendPause(const Duration(seconds: 60));

      final Stopwatch sw = Stopwatch()..start();
      final Future<void> waitFuture = gate.waitUntilClear(cancelToken: token);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      token.cancel();

      await expectLater(waitFuture, throwsA(isA<AiCancelledException>()));
      sw.stop();
      expect(sw.elapsedMilliseconds, lessThan(2000));
    });
  });
}

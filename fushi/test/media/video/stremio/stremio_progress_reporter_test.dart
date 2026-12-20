import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/stremio/stremio_progress_reporter.dart';

class _Sent {
  _Sent(this.sample, this.flush);
  final StremioProgressSample sample;
  final bool flush;
}

void main() {
  late DateTime clock;
  late List<_Sent> sent;
  late List<Object> errors;
  late Completer<void>? gate;

  StremioProgressReporter make({Future<void> Function()? onSend}) =>
      StremioProgressReporter(
        interval: const Duration(seconds: 15),
        now: () => clock,
        onError: (Object e, StackTrace _) => errors.add(e),
        send: (StremioProgressSample sample, {required bool flush}) async {
          sent.add(_Sent(sample, flush));
          await onSend?.call();
        },
      );

  setUp(() {
    clock = DateTime(2026, 12, 12, 12);
    sent = <_Sent>[];
    errors = <Object>[];
    gate = null;
  });

  test(
    'first tick is sent at once, later ticks wait for the interval',
    () async {
      final StremioProgressReporter r = make();
      r.noteDuration('v', 100000);
      r.note('v', 6000);
      await Future<void>.delayed(Duration.zero);
      expect(sent.map((s) => s.sample.positionMs), <int>[6000]);

      for (int i = 1; i < 15; i++) {
        clock = clock.add(const Duration(seconds: 1));
        r.note('v', 6000 + i * 1000);
      }
      await Future<void>.delayed(Duration.zero);
      expect(sent, hasLength(1), reason: 'throttled inside the interval');

      clock = clock.add(const Duration(seconds: 1));
      r.note('v', 22000);
      await Future<void>.delayed(Duration.zero);
      expect(sent.map((s) => s.sample.positionMs), <int>[6000, 22000]);
      expect(sent.every((s) => !s.flush), isTrue);
    },
  );

  test('nothing is sent before a positive duration is known', () async {
    final StremioProgressReporter r = make();
    r.note('v', 9000);
    r.noteDuration('v', 0);
    r.note('v', 10000);
    await Future<void>.delayed(Duration.zero);
    expect(sent, isEmpty);
    await r.flush('v', positionMs: 10000);
    expect(sent, isEmpty, reason: 'flush also needs a duration');

    r.noteDuration('v', 50000);
    await r.flush('v');
    expect(sent.single.sample.positionMs, 10000);
    expect(sent.single.sample.durationMs, 50000);
  });

  test(
    'flush writes the final position even inside the throttle window',
    () async {
      final StremioProgressReporter r = make();
      r.noteDuration('v', 100000);
      r.note('v', 8000);
      await Future<void>.delayed(Duration.zero);
      clock = clock.add(const Duration(seconds: 2));
      await r.flush('v', positionMs: 12345);
      expect(sent, hasLength(2));
      expect(sent.last.flush, isTrue);
      expect(sent.last.sample.positionMs, 12345);
    },
  );

  test('position is clamped into [0, duration]', () async {
    final StremioProgressReporter r = make();
    r.noteDuration('v', 60000);
    await r.flush('v', positionMs: 90000);
    expect(sent.single.sample.positionMs, 60000);
    await r.flush('v', positionMs: -5);
    expect(sent.last.sample.positionMs, 0);
  });

  test(
    'a tick during an in-flight send is dropped, flush waits for it',
    () async {
      final Completer<void> release = Completer<void>();
      gate = release;
      final StremioProgressReporter r = make(onSend: () => gate!.future);
      r.noteDuration('v', 100000);
      r.note('v', 7000);
      await Future<void>.delayed(Duration.zero);
      expect(sent, hasLength(1));

      clock = clock.add(const Duration(seconds: 20));
      r.note('v', 27000);
      await Future<void>.delayed(Duration.zero);
      expect(sent, hasLength(1), reason: 'no overlapping sends');

      final Future<void> flushed = r.flush('v', positionMs: 30000);
      await Future<void>.delayed(Duration.zero);
      expect(sent, hasLength(1), reason: 'flush waits for the running send');
      release.complete();
      await flushed;
      expect(sent, hasLength(2));
      expect(sent.last.flush, isTrue);
      expect(sent.last.sample.positionMs, 30000);
    },
  );

  test('transport errors are reported, never thrown', () async {
    final StremioProgressReporter r = StremioProgressReporter(
      now: () => clock,
      onError: (Object e, StackTrace _) => errors.add(e),
      send: (StremioProgressSample s, {required bool flush}) async {
        throw StateError('offline');
      },
    );
    r.noteDuration('v', 1000);
    await r.flush('v', positionMs: 500);
    expect(errors, hasLength(1));
    // The next sample still goes out (a failure does not wedge the reporter).
    await r.flush('v', positionMs: 600);
    expect(errors, hasLength(2));
  });

  test('reset gives a new playback session a clean throttle', () async {
    final StremioProgressReporter r = make();
    r.noteDuration('v', 100000);
    r.note('v', 6000);
    await Future<void>.delayed(Duration.zero);
    r.reset('v');
    r.noteDuration('v', 100000);
    r.note('v', 7000);
    await Future<void>.delayed(Duration.zero);
    expect(sent, hasLength(2));
  });

  test('items are independent and flushAll drains them', () async {
    final StremioProgressReporter r = make();
    r.noteDuration('a', 1000);
    r.noteDuration('b', 2000);
    r.note('a', 100);
    r.note('b', 200);
    await Future<void>.delayed(Duration.zero);
    sent.clear();
    await r.flushAll();
    expect(
      sent.map((s) => (s.sample.id, s.sample.positionMs, s.flush)).toSet(),
      <(String, int, bool)>{('a', 100, true), ('b', 200, true)},
    );
  });

  test(
    'crossing 90% flushes immediately once and re-arms after rewind',
    () async {
      final StremioProgressReporter r = make();
      r.noteDuration('v', 100000);
      r.note('v', 50000);
      await Future<void>.delayed(Duration.zero);
      expect(sent, hasLength(1));
      expect(sent.last.flush, isFalse);

      // Inside throttle window: crossing 90% must flush immediately.
      clock = clock.add(const Duration(seconds: 2));
      r.note('v', 91000);
      await Future<void>.delayed(Duration.zero);
      expect(sent, hasLength(2));
      expect(sent.last.flush, isTrue);
      expect(sent.last.sample.positionMs, 91000);

      // Further credits ticks stay throttled (no duplicate immediate flush).
      clock = clock.add(const Duration(seconds: 2));
      r.note('v', 94000);
      await Future<void>.delayed(Duration.zero);
      expect(sent, hasLength(2));

      // Rewinding below 90% re-arms immediate flush on a subsequent crossing.
      clock = clock.add(const Duration(seconds: 20));
      r.note('v', 40000);
      await Future<void>.delayed(Duration.zero);
      expect(sent, hasLength(3));
      r.note('v', 92000);
      await Future<void>.delayed(Duration.zero);
      expect(sent, hasLength(4));
      expect(sent.last.flush, isTrue);
    },
  );
}

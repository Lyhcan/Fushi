import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/external/external_playback_progress_reporter.dart';
import 'package:fushi/src/media/video/external/external_video_history_entry.dart';
import 'package:fushi/src/media/video/external/external_video_request.dart';
import 'package:fushi/src/media/video/video_control_customization.dart';
import 'package:fushi/src/media/video/video_control_item_presentation.dart';
import 'package:fushi/src/settings/settings_destination.dart';
import 'package:fushi/src/settings/settings_schema_video.dart';
import 'package:fushi/src/utils/fushi_icons.dart';

class _FakeSink implements ExternalPlaybackSyncSink {
  final List<ExternalPlaybackSyncPayload> emitted =
      <ExternalPlaybackSyncPayload>[];
  final List<String> disposedSessions = <String>[];

  @override
  void emit(ExternalPlaybackSyncPayload payload) => emitted.add(payload);

  @override
  void disposeSession(String sessionId) => disposedSessions.add(sessionId);
}

class _FakeTimer implements Timer {
  _FakeTimer(this.duration, this.callback);

  final Duration duration;
  final void Function() callback;
  bool cancelled = false;
  bool fired = false;

  @override
  int get tick => fired ? 1 : 0;

  @override
  bool get isActive => !cancelled && !fired;

  @override
  void cancel() => cancelled = true;

  void fire() {
    if (!isActive) return;
    fired = true;
    callback();
  }
}

class _FakeClock {
  _FakeClock(this.current);

  DateTime current;

  DateTime now() => current;

  void advance(Duration delta) {
    current = current.add(delta);
  }
}

void main() {
  group('ExternalPlaybackProgressReporter', () {
    late _FakeSink sink;
    late _FakeClock clock;
    late List<_FakeTimer> timers;
    late ExternalPlaybackProgressReporter reporter;

    setUp(() {
      sink = _FakeSink();
      clock = _FakeClock(DateTime.utc(2026, 12, 29, 12, 0, 0));
      timers = <_FakeTimer>[];
      reporter = ExternalPlaybackProgressReporter(
        sessionId: 'sess-123',
        videoId: 'dQw4w9WgXcQ',
        sink: sink,
        canonicalUrl: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        title: 'Test Video',
        channel: 'Test Channel',
        thumbnailUrl: 'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg',
        now: clock.now,
        createTimer: (Duration d, void Function() cb) {
          final _FakeTimer timer = _FakeTimer(d, cb);
          timers.add(timer);
          return timer;
        },
      );
    });

    tearDown(() {
      reporter.dispose();
    });

    test(
      'watchedMs accumulates only while playing; seeks do not inflate it',
      () {
        reporter.onPlaybackUpdate(
          isPlaying: true,
          positionMs: 2000,
          durationMs: 600000,
        );
        clock.advance(const Duration(seconds: 5));
        // User jumps forward 10 minutes while playing.
        reporter.onPlaybackUpdate(
          isPlaying: true,
          positionMs: 600000 - 200000,
          durationMs: 600000,
        );
        expect(reporter.watchedMs, 5000);

        // Pause freezes watchedMs.
        reporter.onPlaybackUpdate(
          isPlaying: false,
          positionMs: 400000,
          durationMs: 600000,
        );
        expect(sink.emitted, hasLength(1));
        expect(sink.emitted.single.event, ExternalPlaybackSyncEvent.pause);
        expect(sink.emitted.single.watchedMs, 5000);
        expect(sink.emitted.single.positionMs, 400000);
        expect(sink.emitted.single.isFinal, isFalse);

        clock.advance(const Duration(seconds: 40));
        expect(reporter.watchedMs, 5000);
      },
    );

    test('30s checkpoint timer pauses and resumes remaining duration', () {
      reporter.onPlaybackUpdate(
        isPlaying: true,
        positionMs: 0,
        durationMs: 300000,
      );
      expect(timers.last.duration, const Duration(seconds: 30));

      clock.advance(const Duration(seconds: 12));
      reporter.onPlaybackUpdate(
        isPlaying: false,
        positionMs: 12000,
        durationMs: 300000,
      );
      expect(timers.last.cancelled, isTrue);

      clock.advance(const Duration(seconds: 60));
      reporter.onPlaybackUpdate(
        isPlaying: true,
        positionMs: 12000,
        durationMs: 300000,
      );
      expect(timers.last.duration, const Duration(seconds: 18));

      clock.advance(const Duration(seconds: 18));
      timers.last.fire();
      expect(sink.emitted.last.event, ExternalPlaybackSyncEvent.checkpoint);
      expect(sink.emitted.last.isFinal, isFalse);
      expect(sink.emitted.last.watchedMs, 30000);
      // Schedules next full 30s interval.
      expect(timers.last.duration, const Duration(seconds: 30));
    });

    test('background stop honors PiP and background audio continuation', () {
      reporter.onPlaybackUpdate(
        isPlaying: true,
        positionMs: 10000,
        durationMs: 120000,
      );
      clock.advance(const Duration(seconds: 4));

      // Entering PiP / background audio must NOT emit pause or stop timer.
      reporter.onBackgroundStop(
        positionMs: 14000,
        durationMs: 120000,
        continuingInPipOrBackgroundAudio: true,
      );
      expect(sink.emitted, isEmpty);
      expect(timers.last.isActive, isTrue);

      // True background stop emits pause once.
      reporter.onBackgroundStop(
        positionMs: 14000,
        durationMs: 120000,
        continuingInPipOrBackgroundAudio: false,
      );
      reporter.onBackgroundStop(
        positionMs: 14000,
        durationMs: 120000,
        continuingInPipOrBackgroundAudio: false,
      );
      expect(sink.emitted, hasLength(1));
      expect(sink.emitted.single.event, ExternalPlaybackSyncEvent.pause);
    });

    test('completed fires once at >= 90% or EOF without duplicating', () {
      reporter.onPlaybackUpdate(
        isPlaying: true,
        positionMs: 90000,
        durationMs: 100000,
      );
      expect(sink.emitted, hasLength(1));
      expect(sink.emitted.single.event, ExternalPlaybackSyncEvent.completed);
      expect(sink.emitted.single.completed, isTrue);
      expect(sink.emitted.single.isFinal, isTrue);

      // EOF afterwards must not emit a duplicate completed event.
      reporter.onCompleted(positionMs: 100000, durationMs: 100000);
      expect(sink.emitted, hasLength(1));
    });

    test(
      'exit allows resume later per Contract v1 §3.2; switch terminates',
      () {
        reporter.onPlaybackUpdate(
          isPlaying: true,
          positionMs: 10000,
          durationMs: 120000,
        );
        clock.advance(const Duration(seconds: 3));
        reporter.emitExit(positionMs: 13000, durationMs: 120000);
        expect(sink.emitted, hasLength(1));
        expect(sink.emitted.single.event, ExternalPlaybackSyncEvent.exit);
        expect(sink.emitted.single.isFinal, isTrue);
        expect(sink.emitted.single.watchedMs, 3000);

        // Resuming after exit keeps the session active.
        reporter.onPlaybackUpdate(
          isPlaying: true,
          positionMs: 13000,
          durationMs: 120000,
        );
        clock.advance(const Duration(seconds: 2));
        reporter.emitSwitch(positionMs: 15000, durationMs: 120000);
        expect(sink.emitted, hasLength(2));
        expect(sink.emitted.last.event, ExternalPlaybackSyncEvent.switchVideo);
        expect(sink.emitted.last.isFinal, isTrue);

        // After switch, no further events may be emitted.
        reporter.emitExit(positionMs: 20000, durationMs: 120000);
        reporter.onPlaybackUpdate(
          isPlaying: false,
          positionMs: 20000,
          durationMs: 120000,
        );
        expect(sink.emitted, hasLength(2));
      },
    );

    test(
      'discard before any emission disposes silently without waking client',
      () {
        final List<bool> states = <bool>[];
        reporter.discardedListenable.addListener(
          () => states.add(reporter.discardedListenable.value),
        );

        expect(reporter.discard(positionMs: 2000, durationMs: 120000), isTrue);
        expect(sink.emitted, isEmpty);
        expect(sink.disposedSessions, <String>['sess-123']);
        expect(states, <bool>[true]);

        // Idempotent and blocks future events.
        expect(reporter.discard(positionMs: 3000, durationMs: 120000), isFalse);
        reporter.emitExit(positionMs: 5000, durationMs: 120000);
        expect(sink.emitted, isEmpty);
      },
    );

    test(
      'discard after prior event emits discard once and blocks future events',
      () {
        reporter.onPlaybackUpdate(
          isPlaying: true,
          positionMs: 0,
          durationMs: 120000,
        );
        clock.advance(const Duration(seconds: 30));
        timers.last.fire();
        expect(sink.emitted, hasLength(1));

        expect(reporter.discard(positionMs: 30000, durationMs: 120000), isTrue);
        expect(sink.emitted, hasLength(2));
        expect(sink.emitted.last.event, ExternalPlaybackSyncEvent.discard);
        expect(sink.emitted.last.isFinal, isTrue);

        expect(
          reporter.discard(positionMs: 35000, durationMs: 120000),
          isFalse,
        );
        reporter.emitExit(positionMs: 40000, durationMs: 120000);
        expect(sink.emitted, hasLength(2));
      },
    );

    test(
      'new video at 00:00 ignores initial buffering and <3s flicker without emitting pause',
      () {
        // Initial buffering while isPlaying is true must not accumulate watchedMs.
        reporter.onPlaybackUpdate(
          isPlaying: true,
          isBuffering: true,
          positionMs: 0,
          durationMs: 600000,
        );
        clock.advance(const Duration(seconds: 2));
        expect(reporter.watchedMs, 0);

        // Transient drop to false during initial load/buffering.
        reporter.onPlaybackUpdate(
          isPlaying: false,
          isBuffering: true,
          positionMs: 0,
          durationMs: 600000,
        );
        expect(sink.emitted, isEmpty);
        expect(reporter.emittedAnyEvent, isFalse);

        // Even brief non-buffering playback < 3s followed by false must not emit pause.
        reporter.onPlaybackUpdate(
          isPlaying: true,
          isBuffering: false,
          positionMs: 0,
          durationMs: 600000,
        );
        clock.advance(const Duration(milliseconds: 2000));
        reporter.onPlaybackUpdate(
          isPlaying: false,
          isBuffering: false,
          positionMs: 2000,
          durationMs: 600000,
        );
        expect(reporter.watchedMs, 2000);
        expect(sink.emitted, isEmpty);
        expect(reporter.emittedAnyEvent, isFalse);
      },
    );

    test(
      'resumed video at 10:00 ignores initial buffering and <3s flicker despite positionMs',
      () {
        reporter.onPlaybackUpdate(
          isPlaying: true,
          isBuffering: true,
          positionMs: 600000,
          durationMs: 1200000,
        );
        clock.advance(const Duration(seconds: 2));
        reporter.onPlaybackUpdate(
          isPlaying: false,
          isBuffering: false,
          positionMs: 600000,
          durationMs: 1200000,
        );
        expect(reporter.watchedMs, 0);
        expect(sink.emitted, isEmpty);
        expect(reporter.emittedAnyEvent, isFalse);

        reporter.onPlaybackUpdate(
          isPlaying: true,
          isBuffering: false,
          positionMs: 600000,
          durationMs: 1200000,
        );
        clock.advance(const Duration(milliseconds: 2500));
        reporter.onPlaybackUpdate(
          isPlaying: false,
          isBuffering: false,
          positionMs: 602500,
          durationMs: 1200000,
        );
        expect(reporter.watchedMs, 2500);
        expect(sink.emitted, isEmpty);
        expect(reporter.emittedAnyEvent, isFalse);
      },
    );

    test(
      'mid-playback rebuffer freezes watchedMs and resumes checkpoint timer without pause',
      () {
        reporter.onPlaybackUpdate(
          isPlaying: true,
          isBuffering: false,
          positionMs: 0,
          durationMs: 600000,
        );
        clock.advance(const Duration(seconds: 10));
        expect(timers.last.duration, const Duration(seconds: 30));

        // Rebuffer for 5s: must cancel active timer, freeze watchedMs, emit no pause.
        reporter.onPlaybackUpdate(
          isPlaying: true,
          isBuffering: true,
          positionMs: 10000,
          durationMs: 600000,
        );
        expect(timers.last.cancelled, isTrue);
        expect(sink.emitted, isEmpty);
        expect(reporter.emittedAnyEvent, isFalse);

        clock.advance(const Duration(seconds: 5));
        expect(reporter.watchedMs, 10000);

        // Resume active playback: checkpoint timer resumes remaining 20s.
        reporter.onPlaybackUpdate(
          isPlaying: true,
          isBuffering: false,
          positionMs: 10000,
          durationMs: 600000,
        );
        expect(timers.last.duration, const Duration(seconds: 20));
        expect(sink.emitted, isEmpty);

        clock.advance(const Duration(seconds: 20));
        timers.last.fire();
        expect(sink.emitted, hasLength(1));
        expect(sink.emitted.single.event, ExternalPlaybackSyncEvent.checkpoint);
        expect(sink.emitted.single.watchedMs, 30000);
      },
    );

    test(
      'real pause after >=3s emits pause once, including pause pressed during rebuffer',
      () {
        reporter.onPlaybackUpdate(
          isPlaying: true,
          isBuffering: false,
          positionMs: 10000,
          durationMs: 600000,
        );
        clock.advance(const Duration(seconds: 4));

        // Pause pressed while rebuffering waits until buffering ends.
        reporter.onPlaybackUpdate(
          isPlaying: true,
          isBuffering: true,
          positionMs: 14000,
          durationMs: 600000,
        );
        reporter.onPlaybackUpdate(
          isPlaying: false,
          isBuffering: true,
          positionMs: 14000,
          durationMs: 600000,
        );
        expect(sink.emitted, isEmpty);

        // Once buffering clears while paused, emits pause exactly once.
        reporter.onPlaybackUpdate(
          isPlaying: false,
          isBuffering: false,
          positionMs: 14000,
          durationMs: 600000,
        );
        reporter.onPlaybackUpdate(
          isPlaying: false,
          isBuffering: false,
          positionMs: 14000,
          durationMs: 600000,
        );
        expect(sink.emitted, hasLength(1));
        expect(sink.emitted.single.event, ExternalPlaybackSyncEvent.pause);
        expect(sink.emitted.single.watchedMs, 4000);
      },
    );

    test(
      'discard at 2s after initial buffering/flicker stays completely silent',
      () {
        reporter.onPlaybackUpdate(
          isPlaying: true,
          isBuffering: true,
          positionMs: 0,
          durationMs: 600000,
        );
        clock.advance(const Duration(seconds: 1));
        reporter.onPlaybackUpdate(
          isPlaying: true,
          isBuffering: false,
          positionMs: 0,
          durationMs: 600000,
        );
        clock.advance(const Duration(seconds: 1));
        reporter.onPlaybackUpdate(
          isPlaying: false,
          isBuffering: false,
          positionMs: 1000,
          durationMs: 600000,
        );
        expect(reporter.emittedAnyEvent, isFalse);

        expect(reporter.discard(positionMs: 1000, durationMs: 600000), isTrue);
        expect(sink.emitted, isEmpty);
        expect(sink.disposedSessions, <String>['sess-123']);
      },
    );

    test(
      'discard at 35s after 30s checkpoint emits single final discard event',
      () {
        reporter.onPlaybackUpdate(
          isPlaying: true,
          isBuffering: false,
          positionMs: 0,
          durationMs: 600000,
        );
        clock.advance(const Duration(seconds: 30));
        timers.last.fire();
        expect(sink.emitted, hasLength(1));
        expect(sink.emitted.single.event, ExternalPlaybackSyncEvent.checkpoint);

        clock.advance(const Duration(seconds: 5));
        expect(reporter.discard(positionMs: 35000, durationMs: 600000), isTrue);
        expect(sink.emitted, hasLength(2));
        expect(sink.emitted.last.event, ExternalPlaybackSyncEvent.discard);
        expect(sink.emitted.last.isFinal, isTrue);
        expect(sink.emitted.last.watchedMs, 35000);

        reporter.emitExit(positionMs: 36000, durationMs: 600000);
        expect(sink.emitted, hasLength(2));
      },
    );

    test(
      'quick exit under 3s emits only exit without a preceding spurious pause',
      () {
        reporter.onPlaybackUpdate(
          isPlaying: true,
          isBuffering: false,
          positionMs: 0,
          durationMs: 600000,
        );
        clock.advance(const Duration(seconds: 2));
        reporter.onPlaybackUpdate(
          isPlaying: false,
          isBuffering: false,
          positionMs: 2000,
          durationMs: 600000,
        );
        expect(sink.emitted, isEmpty);

        reporter.emitExit(positionMs: 2000, durationMs: 600000);
        expect(sink.emitted, hasLength(1));
        expect(sink.emitted.single.event, ExternalPlaybackSyncEvent.exit);
        expect(sink.emitted.single.isFinal, isTrue);
        expect(sink.emitted.single.watchedMs, 2000);
      },
    );

    test('background stop under 3s does not emit a spurious pause', () {
      reporter.onPlaybackUpdate(
        isPlaying: true,
        isBuffering: false,
        positionMs: 600000,
        durationMs: 1200000,
      );
      clock.advance(const Duration(milliseconds: 2000));
      reporter.onBackgroundStop(
        positionMs: 602000,
        durationMs: 1200000,
        continuingInPipOrBackgroundAudio: false,
      );
      expect(sink.emitted, isEmpty);
      expect(reporter.emittedAnyEvent, isFalse);
    });

    test(
      'dispose cancels timers, clears native session, and disposes ValueNotifier',
      () {
        reporter.onPlaybackUpdate(
          isPlaying: true,
          positionMs: 0,
          durationMs: 120000,
        );
        final _FakeTimer activeTimer = timers.last;
        final ValueListenable<bool> listenable = reporter.discardedListenable;

        reporter.dispose();
        expect(activeTimer.cancelled, isTrue);
        expect(sink.disposedSessions, <String>['sess-123']);
        expect(() => listenable.addListener(() {}), throwsStateError);

        // Second dispose is a safe no-op.
        reporter.dispose();
        expect(sink.disposedSessions, <String>['sess-123']);
      },
    );
  });

  group('Request & History isolation', () {
    test('fromAndroidPayload reads sync metadata while history drops it', () {
      final ExternalVideoRequest? req =
          ExternalVideoRequest.fromAndroidPayload(<Object?, Object?>{
            'action': 'android.intent.action.VIEW',
            'alias': 'app.fushi.reader.ExternalVideoViewAlias',
            'canonicalUrl': 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
            'youtubeVideoId': 'dQw4w9WgXcQ',
            'title': 'Sample',
            'syncSessionId': 'uuid-1234',
            'hasProgressSync': true,
          });
      expect(req, isNotNull);
      expect(req!.syncSessionId, 'uuid-1234');
      expect(req.hasProgressSync, isTrue);

      final ExternalVideoHistoryEntry entry = ExternalVideoHistoryEntry(
        id: req.id,
        kind: req.kind,
        canonicalUrl: req.canonicalUrl,
        youtubeVideoId: req.youtubeVideoId,
        title: req.displayTitle,
        lastPositionMs: 12000,
        durationMs: 120000,
        lastWatchedAtMs: 123456789,
        origin: req.origin,
        isTemporaryStream: false,
      );
      final ExternalVideoRequest reopened = entry.toRequest();
      expect(reopened.syncSessionId, isNull);
      expect(reopened.hasProgressSync, isFalse);
      expect(entry.toJson().containsKey('syncSessionId'), isFalse);
      expect(entry.toJson().containsKey('hasProgressSync'), isFalse);
    });
  });

  group('VideoControlItem.skipExternalSync & Playback schema', () {
    test(
      'is hidden by default, uses FushiIcons.cloudOff, and stays out of overflow menu',
      () {
        expect(
          VideoControlItem.skipExternalSync.storageValue,
          'skipExternalSync',
        );
        expect(
          VideoControlItem.fromStorage('skipExternalSync'),
          VideoControlItem.skipExternalSync,
        );
        expect(
          videoControlItemIcon(VideoControlItem.skipExternalSync),
          FushiIcons.cloudOff,
        );
        expect(
          VideoControlLayout.defaults.isOnPlayer(
            VideoControlItem.skipExternalSync,
          ),
          isFalse,
        );
        expect(
          VideoControlLayout.currentChrome.isOnPlayer(
            VideoControlItem.skipExternalSync,
          ),
          isFalse,
        );
        final VideoControlLayout decodedV3 = VideoControlLayout.decode(
          jsonEncode(<String, Object>{
            'version': 3,
            'slots': <String, List<String>>{
              'bottomCenter': <String>['playPause'],
            },
          }),
        );
        expect(
          decodedV3.isOnPlayer(VideoControlItem.skipExternalSync),
          isFalse,
        );

        final String page = File(
          'lib/src/pages/implementations/video_fushi_page.dart',
        ).readAsStringSync();
        expect(page, contains('item != VideoControlItem.skipExternalSync'));
      },
    );

    test(
      'settings schema item is host-gated and has no global searchTitle',
      () {
        final SettingsItem item = buildVideoDestination().sections
            .expand((SettingsSection s) => s.items)
            .singleWhere(
              (SettingsItem i) => i.id == 'video.player.skip_external_sync',
            );
        expect(item.visible, isNotNull);
        expect(item.video?.group, VideoGroup.playback);
        expect((item as SettingsCustomItem).searchTitle, isNull);
      },
    );
  });
}

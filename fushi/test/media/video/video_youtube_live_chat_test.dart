import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/video_live_chat_controller.dart';
import 'package:fushi/src/media/video/video_youtube_live_chat.dart';
import 'package:fushi_engine/media/video/youtube_live_chat_live.dart';

class _FakeTimer implements Timer {
  _FakeTimer(this.delay, this.callback);

  final Duration delay;
  final void Function() callback;
  bool cancelled = false;

  void fire() {
    if (cancelled) return;
    cancelled = true;
    callback();
  }

  @override
  void cancel() => cancelled = true;

  @override
  bool get isActive => !cancelled;

  @override
  int get tick => 0;
}

void main() {
  group('VideoYoutubeLiveChat', () {
    test(
      'implements VideoLiveChatController and RichLiveChatEntry UTF-16 invariant',
      () async {
        final ValueNotifier<int?> position = ValueNotifier<int?>(1234);
        final List<_FakeTimer> timers = <_FakeTimer>[];
        int poll = 0;

        final VideoYoutubeLiveChat controller = VideoYoutubeLiveChat(
          videoId: 'live1',
          entryContinuation: 'START',
          position: position,
          fetch: (String _) async {
            poll++;
            if (poll == 1) {
              return const YoutubeLiveChatPage(
                actions: <YoutubeLiveChatAction>[
                  YoutubeLiveChatAddItem(
                    YoutubeLiveChatMessageData(
                      id: 'm1',
                      author: '@owner',
                      authorChannelId: 'UCown',
                      text: 'こんにちは :_wave:',
                      runs: <YoutubeLiveChatRun>[
                        (text: 'こんにちは ', emphasized: false),
                        (text: ':_wave:', emphasized: true),
                      ],
                      isOwner: true,
                      badges: <String>['Owner'],
                    ),
                  ),
                ],
                nextContinuation: 'P2',
                timeoutMs: 2000,
              );
            }
            return const YoutubeLiveChatPage(
              actions: <YoutubeLiveChatAction>[
                YoutubeLiveChatAddItem(
                  YoutubeLiveChatMessageData(
                    id: 'm2',
                    author: '@viewer',
                    authorChannelId: 'UCv',
                    text: 'buffered',
                    runs: <YoutubeLiveChatRun>[
                      (
                        text: 'wrong',
                        emphasized: false,
                      ), // mismatch fallback check
                    ],
                  ),
                ),
              ],
              nextContinuation: 'P3',
              timeoutMs: 2000,
            );
          },
          scheduleTimer: (Duration d, void Function() cb) {
            final _FakeTimer t = _FakeTimer(d, cb);
            timers.add(t);
            return t;
          },
        );

        expect(controller, isA<VideoLiveChatController>());
        expect(controller.realtime, isTrue);
        expect(controller.canSend, isFalse);
        expect(poll, 0); // lazy until viewer attaches

        controller.attachViewer();
        controller.attachViewer();
        expect(poll, 1); // refcounted: only starts once
        await Future<void>.delayed(Duration.zero);

        expect(controller.messages, hasLength(1));
        final RichLiveChatEntry entry =
            controller.messages.single as RichLiveChatEntry;
        expect(entry.prefix, '[Owner] ');
        expect(entry.authorArgb, isNotNull);
        expect(entry.runs.map((r) => r.text).join(), entry.text);

        // Multiple freeze owners: must remain frozen until BOTH release.
        final Object ownerA = Object();
        final Object ownerB = Object();
        controller.freeze(ownerA, true);
        controller.freeze(ownerB, true);
        timers[0].fire();
        await Future<void>.delayed(Duration.zero);
        expect(controller.messages, hasLength(1));

        controller.freeze(ownerA, false);
        await Future<void>.delayed(Duration.zero);
        expect(controller.messages, hasLength(1));

        controller.freeze(ownerB, false);
        await Future<void>.delayed(Duration.zero);
        expect(controller.messages, hasLength(2));
        final RichLiveChatEntry fallbackEntry =
            controller.messages.last as RichLiveChatEntry;
        expect(fallbackEntry.runs.single.text, 'buffered');
        expect(fallbackEntry.runs.single.emphasized, isFalse);

        controller.detachViewer();
        expect(controller.active, isTrue);
        controller.detachViewer();
        expect(controller.active, isFalse);
        expect(timers.last.cancelled, isTrue);

        controller.dispose();
      },
    );

    test('dispose mid-flight does not throw or notify listeners', () async {
      final Completer<YoutubeLiveChatPage> pending =
          Completer<YoutubeLiveChatPage>();
      final VideoYoutubeLiveChat controller = VideoYoutubeLiveChat(
        videoId: 'live2',
        entryContinuation: 'START',
        position: ValueNotifier<int?>(0),
        fetch: (String _) => pending.future,
      );
      int notifies = 0;
      controller.addListener(() => notifies++);
      controller.attachViewer();
      final int before = notifies;
      controller.dispose();
      pending.complete(
        const YoutubeLiveChatPage(
          actions: <YoutubeLiveChatAction>[],
          nextContinuation: 'NEXT',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(notifies, before);
    });
  });
}

import 'dart:async';

import 'package:fushi_engine/media/video/youtube_live_chat_live.dart';
import 'package:test/test.dart';

class _FakeTimer implements Timer {
  _FakeTimer(this.delay, this.callback);

  final Duration delay;
  final void Function() callback;
  bool cancelled = false;
  int _tick = 0;

  void fire() {
    if (cancelled) return;
    _tick++;
    cancelled = true;
    callback();
  }

  @override
  void cancel() {
    cancelled = true;
  }

  @override
  bool get isActive => !cancelled;

  @override
  int get tick => _tick;
}

YoutubeLiveChatMessageData _msg(
  String id,
  String text, {
  String authorChannelId = 'UC1',
}) => YoutubeLiveChatMessageData(
  id: id,
  author: 'User',
  authorChannelId: authorChannelId,
  text: text,
  runs: <YoutubeLiveChatRun>[(text: text, emphasized: false)],
);

void main() {
  group('parseYoutubeLiveChatPage', () {
    test(
      'parses text, emojis, badges, Super Chat, and deletion actions preserving UTF-16',
      () {
        final YoutubeLiveChatPage page = parseYoutubeLiveChatPage(
          <String, Object?>{
            'responseContext': <String, Object?>{'visitorData': 'vd-chat'},
            'continuationContents': <String, Object?>{
              'liveChatContinuation': <String, Object?>{
                'continuations': <Object?>[
                  <String, Object?>{
                    'invalidationContinuationData': <String, Object?>{
                      'continuation': 'NEXT_POLL',
                      'timeoutMs': 800,
                    },
                  },
                ],
                'actions': <Object?>[
                  <String, Object?>{
                    'addChatItemAction': <String, Object?>{
                      'item': <String, Object?>{
                        'liveChatTextMessageRenderer': <String, Object?>{
                          'id': 'm1',
                          'authorName': <String, Object?>{'simpleText': '@mod'},
                          'authorExternalChannelId': 'UCmod',
                          'timestampUsec': '1700000000000000',
                          'authorBadges': <Object?>[
                            <String, Object?>{
                              'liveChatAuthorBadgeRenderer': <String, Object?>{
                                'icon': <String, Object?>{
                                  'iconType': 'MODERATOR',
                                },
                              },
                            },
                            <String, Object?>{
                              'liveChatAuthorBadgeRenderer': <String, Object?>{
                                'icon': <String, Object?>{'iconType': 'OWNER'},
                              },
                            },
                          ],
                          'message': <String, Object?>{
                            'runs': <Object?>[
                              <String, Object?>{'text': '草 '},
                              <String, Object?>{
                                'emoji': <String, Object?>{
                                  'isCustomEmoji': false,
                                  'emojiId': '🔥',
                                },
                              },
                              <String, Object?>{'text': ' '},
                              <String, Object?>{
                                'emoji': <String, Object?>{
                                  'isCustomEmoji': true,
                                  'shortcuts': <Object?>[':_hype:'],
                                },
                              },
                            ],
                          },
                        },
                      },
                    },
                  },
                  <String, Object?>{
                    'addChatItemAction': <String, Object?>{
                      'item': <String, Object?>{
                        'liveChatPaidMessageRenderer': <String, Object?>{
                          'id': 'sc1',
                          'authorName': <String, Object?>{
                            'simpleText': '@donor',
                          },
                          'authorExternalChannelId': 'UCdonor',
                          'purchaseAmountText': <String, Object?>{
                            'simpleText': '¥5,000',
                          },
                          'message': <String, Object?>{'runs': <Object?>[]},
                        },
                      },
                    },
                  },
                  <String, Object?>{
                    'markChatItemAsDeletedAction': <String, Object?>{
                      'targetItemId': 'm1',
                    },
                  },
                  <String, Object?>{
                    'markChatItemsByAuthorAsDeletedAction': <String, Object?>{
                      'externalChannelId': 'UCspam',
                    },
                  },
                ],
              },
            },
          },
        );

        expect(page.visitorData, 'vd-chat');
        expect(page.nextContinuation, 'NEXT_POLL');
        expect(page.timeoutMs, 800);
        expect(page.actions, hasLength(4));

        final YoutubeLiveChatMessageData m1 =
            (page.actions[0] as YoutubeLiveChatAddItem).message;
        expect(m1.id, 'm1');
        expect(m1.text, '草 🔥 :_hype:');
        expect(m1.runs.map((r) => r.text).join(), m1.text);
        expect(m1.isModerator, isTrue);
        expect(m1.isOwner, isTrue);
        expect(m1.badges, containsAll(<String>['Mod', 'Owner']));
        expect(m1.timestampMs, 1700000000000);

        final YoutubeLiveChatMessageData sc =
            (page.actions[1] as YoutubeLiveChatAddItem).message;
        expect(sc.paidAmount, '¥5,000');

        expect(
          (page.actions[2] as YoutubeLiveChatDeleteItem).targetItemId,
          'm1',
        );
        expect(
          (page.actions[3] as YoutubeLiveChatDeleteByAuthor).externalChannelId,
          'UCspam',
        );
      },
    );
  });

  group('YoutubeLiveChatSession', () {
    test(
      'enforces anti-flood floor, handles stream ending, and cancels on dispose',
      () async {
        final List<_FakeTimer> timers = <_FakeTimer>[];
        final List<Completer<YoutubeLiveChatPage>> queue =
            <Completer<YoutubeLiveChatPage>>[];
        int notifyCount = 0;

        final YoutubeLiveChatSession session = YoutubeLiveChatSession(
          entryContinuation: 'START',
          fetch: (String _) {
            final Completer<YoutubeLiveChatPage> c =
                Completer<YoutubeLiveChatPage>();
            queue.add(c);
            return c.future;
          },
          scheduleTimer: (Duration d, void Function() cb) {
            final _FakeTimer t = _FakeTimer(d, cb);
            timers.add(t);
            return t;
          },
          onChanged: () => notifyCount++,
        );

        session.start();
        expect(session.status, LiveChatStatus.loading);
        queue[0].complete(
          YoutubeLiveChatPage(
            actions: <YoutubeLiveChatAction>[
              YoutubeLiveChatAddItem(_msg('1', 'hi')),
            ],
            nextContinuation: 'P2',
            timeoutMs: 200, // below minPollIntervalMs=1500
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(session.status, LiveChatStatus.ready);
        expect(session.messages.map((m) => m.id).toList(), <String>['1']);
        expect(
          timers.single.delay.inMilliseconds,
          kYoutubeLiveChatMinPollIntervalMs,
        );

        timers.single.fire();
        await Future<void>.delayed(Duration.zero);
        queue[1].complete(
          const YoutubeLiveChatPage(
            actions: <YoutubeLiveChatAction>[],
            nextContinuation: null,
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(session.status, LiveChatStatus.ended);
        final int notifiedAtEnd = notifyCount;
        session.dispose();
        expect(notifyCount, notifiedAtEnd);
      },
    );

    test(
      'retries with exponential backoff, fails after max errors, and recovers on retry()',
      () async {
        final List<_FakeTimer> timers = <_FakeTimer>[];
        int call = 0;

        final YoutubeLiveChatSession session = YoutubeLiveChatSession(
          entryContinuation: 'START',
          maxConsecutiveErrors: 3,
          initialBackoffMs: 2000,
          fetch: (String _) async {
            call++;
            if (call <= 3) throw StateError('network down');
            return YoutubeLiveChatPage(
              actions: <YoutubeLiveChatAction>[
                YoutubeLiveChatAddItem(_msg('ok', 'back')),
              ],
              nextContinuation: 'P2',
              timeoutMs: 5000,
            );
          },
          scheduleTimer: (Duration d, void Function() cb) {
            final _FakeTimer t = _FakeTimer(d, cb);
            timers.add(t);
            return t;
          },
        );

        session.start();
        await Future<void>.delayed(Duration.zero);
        expect(timers[0].delay.inMilliseconds, 2000);
        expect(session.status, LiveChatStatus.loading);

        timers[0].fire();
        await Future<void>.delayed(Duration.zero);
        expect(timers[1].delay.inMilliseconds, 4000);

        timers[1].fire();
        await Future<void>.delayed(Duration.zero);
        expect(session.status, LiveChatStatus.failed);
        expect(timers, hasLength(2));

        session.retry();
        await Future<void>.delayed(Duration.zero);
        expect(session.status, LiveChatStatus.ready);
        expect(session.messages.single.id, 'ok');
        expect(timers.last.delay.inMilliseconds, 5000);
        session.dispose();
      },
    );

    test(
      'freeze buffers pending items, sets gap on overflow, and applies moderation to both buffers',
      () async {
        final List<_FakeTimer> timers = <_FakeTimer>[];
        int poll = 0;

        final YoutubeLiveChatSession session = YoutubeLiveChatSession(
          entryContinuation: 'START',
          maxMessages: 2,
          fetch: (String _) async {
            poll++;
            if (poll == 1) {
              return YoutubeLiveChatPage(
                actions: <YoutubeLiveChatAction>[
                  YoutubeLiveChatAddItem(
                    _msg('v1', 'one', authorChannelId: 'UCa'),
                  ),
                ],
                nextContinuation: 'P2',
                timeoutMs: 1500,
              );
            }
            if (poll == 2) {
              return YoutubeLiveChatPage(
                actions: <YoutubeLiveChatAction>[
                  YoutubeLiveChatAddItem(
                    _msg('p1', 'two', authorChannelId: 'UCb'),
                  ),
                  YoutubeLiveChatAddItem(
                    _msg('p2', 'three', authorChannelId: 'UCc'),
                  ),
                  YoutubeLiveChatAddItem(
                    _msg('p3', 'four', authorChannelId: 'UCc'),
                  ),
                ],
                nextContinuation: 'P3',
                timeoutMs: 1500,
              );
            }
            return const YoutubeLiveChatPage(
              actions: <YoutubeLiveChatAction>[
                YoutubeLiveChatDeleteItem('v1'),
                YoutubeLiveChatDeleteByAuthor('UCc'),
              ],
              nextContinuation: 'P4',
              timeoutMs: 1500,
            );
          },
          scheduleTimer: (Duration d, void Function() cb) {
            final _FakeTimer t = _FakeTimer(d, cb);
            timers.add(t);
            return t;
          },
        );

        session.start();
        await Future<void>.delayed(Duration.zero);
        expect(session.messages.map((m) => m.id).toList(), <String>['v1']);

        session.setFrozen(true);
        timers[0].fire();
        await Future<void>.delayed(Duration.zero);
        // Visible stayed frozen; p1 dropped due to maxMessages=2 => gap=true.
        expect(session.messages.map((m) => m.id).toList(), <String>['v1']);
        expect(session.pendingCount, 2);
        expect(session.gap, isTrue);

        // Moderation deletes v1 (visible) and p2/p3 (pending, by author UCc).
        timers[1].fire();
        await Future<void>.delayed(Duration.zero);
        expect(session.messages, isEmpty);
        expect(session.pendingCount, 0);

        session.setFrozen(false);
        expect(session.messages, isEmpty);
        session.dispose();
      },
    );

    test(
      'dispose mid-request ignores late response without notifying',
      () async {
        final Completer<YoutubeLiveChatPage> pending =
            Completer<YoutubeLiveChatPage>();
        int notifies = 0;
        final YoutubeLiveChatSession session = YoutubeLiveChatSession(
          entryContinuation: 'START',
          fetch: (String _) => pending.future,
          onChanged: () => notifies++,
        );
        session.start();
        final int beforeDispose = notifies;
        session.dispose();
        pending.complete(
          YoutubeLiveChatPage(
            actions: <YoutubeLiveChatAction>[
              YoutubeLiveChatAddItem(_msg('late', 'x')),
            ],
            nextContinuation: 'NEXT',
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(notifies, beforeDispose);
        expect(session.messages, isEmpty);
      },
    );
  });
}

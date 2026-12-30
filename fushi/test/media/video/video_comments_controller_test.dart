import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/video_comments_controller.dart';
import 'package:fushi_engine/media/video/youtube_comments.dart';
import 'package:fushi_engine/media/video/youtube_watch_next_probe.dart';

YoutubeComment _comment(
  String id, {
  String text = 'hello',
  String? repliesToken,
  int? timedAtMs,
  List<YoutubeCommentTimestamp> timestamps = const <YoutubeCommentTimestamp>[],
}) => YoutubeComment(
  id: id,
  author: '@$id',
  authorChannelId: 'UC$id',
  avatarUrl: '',
  text: text,
  publishedTimeText: '1d ago',
  likeCountText: '1',
  likeCount: 1,
  replyCount: repliesToken == null ? 0 : 2,
  isPinned: false,
  isAuthorChannelOwner: false,
  isHearted: false,
  repliesContinuationToken: repliesToken,
  timedAtMs: timedAtMs,
  timestamps: timestamps,
);

void main() {
  group('VideoCommentsController', () {
    test(
      'is 100% lazy and handles disabled and empty states cleanly',
      () async {
        int probeCalls = 0;
        int pageCalls = 0;

        final VideoCommentsController disabledCtrl = VideoCommentsController(
          probe: (String _) async {
            probeCalls++;
            return const YoutubeWatchNextResolved(
              comments: YoutubeCommentsDisabled(message: 'Turned off'),
              liveChat: YoutubeLiveChatAbsent(),
            );
          },
          fetchPage:
              (String _, {String? ownVideoId, int? maxDurationMs}) async {
                pageCalls++;
                return const YoutubeCommentPage(
                  comments: <YoutubeComment>[],
                  nextContinuation: null,
                );
              },
        );

        disabledCtrl.setVideo('v-disabled');
        await Future<void>.delayed(Duration.zero);
        expect(probeCalls, 0);
        expect(pageCalls, 0);

        disabledCtrl.attachViewer();
        await Future<void>.delayed(Duration.zero);
        expect(probeCalls, 1);
        expect(pageCalls, 0);
        expect(disabledCtrl.status, VideoCommentsStatus.disabled);
        expect(disabledCtrl.disabledMessage, 'Turned off');
        disabledCtrl.dispose();

        final VideoCommentsController emptyCtrl = VideoCommentsController(
          probe: (String _) async => const YoutubeWatchNextResolved(
            comments: YoutubeCommentsAvailable(continuation: 'TOK'),
            liveChat: YoutubeLiveChatAbsent(),
          ),
          fetchPage:
              (String _, {String? ownVideoId, int? maxDurationMs}) async =>
                  const YoutubeCommentPage(
                    comments: <YoutubeComment>[],
                    nextContinuation: null,
                  ),
        );
        emptyCtrl.setVideo('v-empty');
        emptyCtrl.attachViewer();
        await Future<void>.delayed(Duration.zero);
        expect(emptyCtrl.status, VideoCommentsStatus.ready);
        expect(emptyCtrl.comments, isEmpty);
        expect(emptyCtrl.hasMore, isFalse);
        emptyCtrl.dispose();
      },
    );

    test(
      'preserves full session memory on same video and resets on video switch',
      () async {
        int probeCalls = 0;
        final VideoCommentsController controller = VideoCommentsController(
          probe: (String vid) async {
            probeCalls++;
            return YoutubeWatchNextResolved(
              comments: YoutubeCommentsAvailable(
                continuation: 'TOP_$vid',
                totalCountText: '123',
                sortTokens: <YoutubeCommentSort, String>{
                  YoutubeCommentSort.top: 'TOP_$vid',
                  YoutubeCommentSort.newest: 'NEW_$vid',
                },
              ),
              liveChat: const YoutubeLiveChatAbsent(),
            );
          },
          fetchPage:
              (String tok, {String? ownVideoId, int? maxDurationMs}) async {
                if (tok.startsWith('TOP_')) {
                  return YoutubeCommentPage(
                    comments: <YoutubeComment>[
                      _comment('${tok}_c1', repliesToken: 'REP_1'),
                    ],
                    nextContinuation: null,
                    totalCountText: '125',
                  );
                }
                return YoutubeCommentPage(
                  comments: <YoutubeComment>[_comment('${tok}_n1')],
                  nextContinuation: null,
                );
              },
          fetchReplies:
              (String tok, {String? ownVideoId, int? maxDurationMs}) async {
                if (tok == 'REP_1') {
                  return YoutubeCommentPage(
                    comments: <YoutubeComment>[_comment('r1')],
                    nextContinuation: 'REP_2',
                  );
                }
                return YoutubeCommentPage(
                  comments: <YoutubeComment>[_comment('r2')],
                  nextContinuation: null,
                );
              },
          fetchTimedNative:
              (String _, {String? ownVideoId, int? maxDurationMs}) async =>
                  <YoutubeComment>[_comment('timed1', timedAtMs: 30000)],
        );

        controller.setVideo('vidA', videoDurationMs: 120000);
        controller.attachViewer();
        await Future<void>.delayed(Duration.zero);
        expect(controller.totalCountText, '125');

        await controller.toggleReplies('TOP_vidA_c1');
        await controller.loadMoreReplies('TOP_vidA_c1');
        expect(controller.expandedReplyIds, contains('TOP_vidA_c1'));
        expect(
          controller
              .repliesStateFor('TOP_vidA_c1')
              .replies
              .map((r) => r.id)
              .toList(),
          <String>['r1', 'r2'],
        );

        controller.saveScrollState(
          YoutubeCommentSort.top,
          offset: 420.5,
          anchorCommentId: 'TOP_vidA_c1',
        );
        await controller.setSort(YoutubeCommentSort.timed);
        controller.setFollowVideo(false);
        expect(controller.timedOrigin, YoutubeTimedCommentsOrigin.native);
        expect(controller.followVideo, isFalse);

        // Detach and reattach on same video: everything stays intact, no re-probe.
        controller.detachViewer();
        controller.setVideo('vidA');
        controller.attachViewer();
        await Future<void>.delayed(Duration.zero);
        expect(probeCalls, 1);
        expect(controller.activeSort, YoutubeCommentSort.timed);
        expect(controller.timedOrigin, YoutubeTimedCommentsOrigin.native);
        expect(controller.followVideo, isFalse);
        expect(controller.totalCountText, '125');
        expect(controller.expandedReplyIds, contains('TOP_vidA_c1'));
        expect(controller.scrollStateFor(YoutubeCommentSort.top).offset, 420.5);
        expect(
          controller.scrollStateFor(YoutubeCommentSort.top).anchorCommentId,
          'TOP_vidA_c1',
        );

        // Switch to Video B: complete clean reset.
        controller.setVideo('vidB', videoDurationMs: 60000);
        await Future<void>.delayed(Duration.zero);
        expect(probeCalls, 2);
        expect(controller.activeSort, YoutubeCommentSort.top);
        expect(controller.timedOrigin, isNull);
        expect(controller.followVideo, isTrue);
        expect(controller.expandedReplyIds, isEmpty);
        expect(controller.scrollStateFor(YoutubeCommentSort.top).offset, 0.0);
        expect(controller.comments.single.id, 'TOP_vidB_c1');
        controller.dispose();
      },
    );

    test(
      'rapid sort switching discards stale responses via generation counter',
      () async {
        final Completer<YoutubeCommentPage> topCompleter =
            Completer<YoutubeCommentPage>();
        final Completer<YoutubeCommentPage> newestCompleter =
            Completer<YoutubeCommentPage>();

        final VideoCommentsController controller = VideoCommentsController(
          probe: (String _) async => const YoutubeWatchNextResolved(
            comments: YoutubeCommentsAvailable(
              continuation: 'TOP',
              sortTokens: <YoutubeCommentSort, String>{
                YoutubeCommentSort.top: 'TOP',
                YoutubeCommentSort.newest: 'NEWEST',
              },
            ),
            liveChat: YoutubeLiveChatAbsent(),
          ),
          fetchPage: (String tok, {String? ownVideoId, int? maxDurationMs}) {
            return tok == 'TOP' ? topCompleter.future : newestCompleter.future;
          },
        );

        controller.setVideo('vidRace');
        controller.attachViewer();
        await Future<void>.delayed(Duration.zero);

        unawaited(controller.setSort(YoutubeCommentSort.newest));
        newestCompleter.complete(
          YoutubeCommentPage(
            comments: <YoutubeComment>[_comment('fresh-newest')],
            nextContinuation: null,
          ),
        );
        await Future<void>.delayed(Duration.zero);

        // Stale Top finishes late; must NOT overwrite Newest.
        topCompleter.complete(
          YoutubeCommentPage(
            comments: <YoutubeComment>[_comment('stale-top')],
            nextContinuation: null,
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(controller.activeSort, YoutubeCommentSort.newest);
        expect(controller.comments.single.id, 'fresh-newest');
        controller.dispose();
      },
    );

    test(
      'Timed fallback is strictly bounded and never loops infinitely',
      () async {
        int extraPageFetches = 0;
        final VideoCommentsController controller = VideoCommentsController(
          maxTimedFallbackExtraPages: 2,
          probe: (String _) async => const YoutubeWatchNextResolved(
            comments: YoutubeCommentsAvailable(continuation: 'P1'),
            liveChat: YoutubeLiveChatAbsent(),
          ),
          fetchPage:
              (String tok, {String? ownVideoId, int? maxDurationMs}) async {
                if (tok == 'P1') {
                  return YoutubeCommentPage(
                    comments: <YoutubeComment>[
                      _comment(
                        'c1',
                        timestamps: const <YoutubeCommentTimestamp>[
                          YoutubeCommentTimestamp(
                            start: 0,
                            end: 4,
                            offsetMs: 45000,
                            label: '0:45',
                          ),
                        ],
                      ),
                    ],
                    nextContinuation: 'EXTRA_1',
                  );
                }
                extraPageFetches++;
                return YoutubeCommentPage(
                  comments: <YoutubeComment>[
                    _comment('no-ts-$extraPageFetches'),
                  ],
                  nextContinuation: 'EXTRA_${extraPageFetches + 1}',
                );
              },
          fetchTimedNative:
              (String _, {String? ownVideoId, int? maxDurationMs}) async =>
                  const <YoutubeComment>[],
        );

        controller.setVideo('vidFallback');
        controller.attachViewer();
        await Future<void>.delayed(Duration.zero);

        await controller.setSort(YoutubeCommentSort.timed);
        expect(controller.timedOrigin, YoutubeTimedCommentsOrigin.fallback);
        expect(extraPageFetches, 2);
        expect(controller.timedFallbackExhausted, isTrue);
        expect(controller.comments.map((c) => c.id).toList(), <String>['c1']);
        controller.dispose();
      },
    );

    test(
      'rapid Video A -> Video B switch and dispose mid-flight never leak state',
      () async {
        final Completer<YoutubeCommentPage> pageA =
            Completer<YoutubeCommentPage>();
        final VideoCommentsController controller = VideoCommentsController(
          probe: (String vid) async => YoutubeWatchNextResolved(
            comments: YoutubeCommentsAvailable(continuation: 'TOK_$vid'),
            liveChat: const YoutubeLiveChatAbsent(),
          ),
          fetchPage: (String tok, {String? ownVideoId, int? maxDurationMs}) {
            if (tok == 'TOK_A') return pageA.future;
            return Future<YoutubeCommentPage>.value(
              YoutubeCommentPage(
                comments: <YoutubeComment>[_comment('from-B')],
                nextContinuation: null,
              ),
            );
          },
        );

        controller.setVideo('A');
        controller.attachViewer();
        await Future<void>.delayed(Duration.zero);

        controller.setVideo('B');
        await Future<void>.delayed(Duration.zero);
        expect(controller.videoId, 'B');
        expect(controller.comments.single.id, 'from-B');

        pageA.complete(
          YoutubeCommentPage(
            comments: <YoutubeComment>[_comment('stale-from-A')],
            nextContinuation: null,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(controller.comments.single.id, 'from-B');

        int notifies = 0;
        controller.addListener(() => notifies++);
        controller.dispose();
        await controller.setSort(YoutubeCommentSort.newest);
        expect(notifies, 0);
      },
    );

    test(
      'passing only probe keeps default YoutubeCommentsClient fetch delegates live',
      () async {
        final VideoCommentsController controller = VideoCommentsController(
          probe: (String _) async => const YoutubeWatchNextResolved(
            comments: YoutubeCommentsAvailable(
              continuation: 'TOK_TOP',
              totalCountText: '171',
            ),
            liveChat: YoutubeLiveChatAbsent(),
          ),
        );
        addTearDown(controller.dispose);

        // Must NOT immediately flip to unavailable due to null `_fetchPage`.
        // Note: without an HTTP mock in unit tests the real socket call may fail
        // with VideoCommentsStatus.failed (never VideoCommentsStatus.unavailable).
        controller.setVideo('vid_probe_only');
        await controller.ensureLoaded();
        expect(controller.totalCountText, '171');
        expect(controller.status, isNot(VideoCommentsStatus.unavailable));
      },
    );

    test(
      'missing sort token on Newest does not lock global status to unavailable',
      () async {
        final VideoCommentsController controller = VideoCommentsController(
          probe: (String _) async => const YoutubeWatchNextResolved(
            comments: YoutubeCommentsAvailable(
              continuation: 'TOP_ONLY',
              sortTokens: <YoutubeCommentSort, String>{
                YoutubeCommentSort.top: 'TOP_ONLY',
              },
            ),
            liveChat: YoutubeLiveChatAbsent(),
          ),
          fetchPage:
              (String tok, {String? ownVideoId, int? maxDurationMs}) async =>
                  YoutubeCommentPage(
                    comments: <YoutubeComment>[_comment('c-$tok')],
                    nextContinuation: null,
                  ),
        );
        addTearDown(controller.dispose);

        controller.setVideo('vid_no_newest');
        controller.attachViewer();
        await Future<void>.delayed(Duration.zero);
        expect(controller.status, VideoCommentsStatus.ready);
        expect(controller.comments.single.id, 'c-TOP_ONLY');

        await controller.setSort(YoutubeCommentSort.newest);
        expect(controller.status, VideoCommentsStatus.ready);
        expect(controller.comments, isEmpty);

        await controller.setSort(YoutubeCommentSort.top);
        expect(controller.status, VideoCommentsStatus.ready);
        expect(controller.comments.single.id, 'c-TOP_ONLY');
      },
    );
  });
}

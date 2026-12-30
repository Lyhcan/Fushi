import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/video/video_comments_controller.dart';
import 'package:fushi/src/media/video/video_comments_panel.dart';
import 'package:fushi/src/media/video/video_sidebar_gamepad_host.dart';
import 'package:fushi_engine/media/video/youtube_comments.dart';
import 'package:material_ui/material_ui.dart';

YoutubeComment _comment({
  required String id,
  String author = '@user',
  String text = 'Great video!',
  String published = '2 days ago',
  String likes = '42',
  int likeCount = 42,
  int replyCount = 0,
  bool isPinned = false,
  bool isOwner = false,
  bool isHearted = false,
  String? heartAvatarUrl,
  String? repliesToken,
  List<YoutubeCommentTimestamp> timestamps = const <YoutubeCommentTimestamp>[],
  int? timedAtMs,
}) => YoutubeComment(
  id: id,
  author: author,
  authorChannelId: 'ch_$id',
  avatarUrl: '',
  text: text,
  publishedTimeText: published,
  likeCountText: likes,
  likeCount: likeCount,
  replyCount: replyCount,
  isPinned: isPinned,
  isAuthorChannelOwner: isOwner,
  isHearted: isHearted,
  heartCreatorAvatarUrl: heartAvatarUrl,
  repliesContinuationToken: repliesToken,
  timestamps: timestamps,
  timedAtMs: timedAtMs,
);

Future<void> _pumpPanel(
  WidgetTester tester, {
  required VideoCommentsController controller,
  required ValueNotifier<int?> position,
  ValueChanged<int>? onSeek,
  void Function(YoutubeComment, int, Rect)? onLookup,
  VideoCommentsHitTester? hitTester,
  VideoSidebarGamepadController? gamepadController,
  VoidCallback? onClose,
  double width = 344,
  ColorScheme? colorScheme,
}) async {
  tester.view.physicalSize = Size(width, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (BuildContext context) {
            final ColorScheme cs = colorScheme ?? Theme.of(context).colorScheme;
            return VideoCommentsPanel(
              controller: controller,
              position: position,
              onSeek: onSeek ?? (_) {},
              onLookup: onLookup ?? (_, __, ___) {},
              colorScheme: cs,
              width: width,
              onClose: onClose,
              hitTester: hitTester,
              gamepadController: gamepadController,
            );
          },
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'embedded mode omits redundant header, hides Oldest chip, shows inline count and owner/heart/thumb',
    (WidgetTester tester) async {
      final ValueNotifier<int?> pos = ValueNotifier<int?>(0);
      addTearDown(pos.dispose);

      final VideoCommentsController controller = VideoCommentsController(
        fetchPage:
            (String token, {String? ownVideoId, int? maxDurationMs}) async {
              return YoutubeCommentPage(
                comments: <YoutubeComment>[
                  _comment(
                    id: 'c1',
                    author: '@creator',
                    text: 'Pinned welcome note',
                    isOwner: true,
                    isPinned: true,
                    isHearted: true,
                    likes: '1.2K',
                    replyCount: 1,
                    repliesToken: 'R1',
                  ),
                ],
                nextContinuation: null,
                totalCountText: '171',
              );
            },
      );
      addTearDown(controller.dispose);
      controller.setVideo(
        'vid1',
        initialProbe: const YoutubeCommentsAvailable(
          continuation: 'TOP',
          totalCountText: '171',
        ),
      );

      await _pumpPanel(tester, controller: controller, position: pos);

      expect(
        find.byKey(const ValueKey<String>('video-comments-close')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('video-comments-sort-top')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('video-comments-sort-newest')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('video-comments-sort-timed')),
        findsOneWidget,
      );
      expect(find.text('Oldest'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('video-comments-count')),
        findsOneWidget,
      );
      expect(find.text('171'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('video-comment-owner-pill-c1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('video-comment-thumb-c1')),
        findsOneWidget,
      );
      expect(find.text('1.2K'), findsOneWidget);
      expect(find.text(t.video_comments_view_replies_one), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'timestamp tap seeks directly without opening lookup; word tap opens lookup; hitTestTimestamp works for barrier',
    (WidgetTester tester) async {
      final ValueNotifier<int?> pos = ValueNotifier<int?>(0);
      addTearDown(pos.dispose);
      final List<int> seeks = <int>[];
      final List<(String, int)> lookups = <(String, int)>[];
      final VideoCommentsHitTester hitTester = VideoCommentsHitTester();

      const String body = 'Check 9:59 please';
      final YoutubeComment c = _comment(
        id: 'ts1',
        text: body,
        timestamps: const <YoutubeCommentTimestamp>[
          YoutubeCommentTimestamp(
            start: 6,
            end: 10,
            offsetMs: 599000,
            label: '9:59',
          ),
        ],
      );
      final VideoCommentsController controller = VideoCommentsController(
        fetchPage:
            (String token, {String? ownVideoId, int? maxDurationMs}) async =>
                YoutubeCommentPage(
                  comments: <YoutubeComment>[c],
                  nextContinuation: null,
                ),
      );
      addTearDown(controller.dispose);
      controller.setVideo(
        'vid_ts',
        initialProbe: const YoutubeCommentsAvailable(continuation: 'TOP'),
      );

      await _pumpPanel(
        tester,
        controller: controller,
        position: pos,
        onSeek: seeks.add,
        onLookup: (YoutubeComment comment, int idx, Rect _) =>
            lookups.add((comment.id, idx)),
        hitTester: hitTester,
      );

      final RenderParagraph para = tester
          .renderObjectList<RenderParagraph>(find.byType(RichText))
          .firstWhere((RenderParagraph p) => p.text.toPlainText() == body);

      final Offset tsLocal = para
          .getBoxesForSelection(
            const TextSelection(baseOffset: 6, extentOffset: 10),
          )
          .first
          .toRect()
          .center;
      final Offset tsGlobal = para.localToGlobal(tsLocal);
      expect(hitTester.hitTestTimestamp(tsGlobal), 599000);
      expect(hitTester.hitTest(tsGlobal, exactOnly: true), isNull);

      await tester.tapAt(tsGlobal);
      await tester.pump();
      expect(seeks, <int>[599000]);
      expect(lookups, isEmpty);

      final Offset wordLocal = para
          .getBoxesForSelection(
            const TextSelection(baseOffset: 0, extentOffset: 1),
          )
          .first
          .toRect()
          .center;
      await tester.tapAt(para.localToGlobal(wordLocal));
      await tester.pump();
      expect(lookups.single.$1, 'ts1');
      expect(seeks, <int>[599000]);
    },
  );

  testWidgets(
    'Timed mode with Follow the video shows clickable waiting card and fallback Load more button',
    (WidgetTester tester) async {
      final ValueNotifier<int?> pos = ValueNotifier<int?>(0);
      addTearDown(pos.dispose);
      final List<int> seeks = <int>[];
      int pageCalls = 0;

      final VideoCommentsController controller = VideoCommentsController(
        fetchTimedNative:
            (String token, {String? ownVideoId, int? maxDurationMs}) async =>
                const <YoutubeComment>[],
        fetchPage:
            (String token, {String? ownVideoId, int? maxDurationMs}) async {
              pageCalls++;
              return YoutubeCommentPage(
                comments: <YoutubeComment>[
                  _comment(
                    id: 'tm_$pageCalls',
                    text: 'Moment #$pageCalls at 9:59 is gold',
                    timestamps: const <YoutubeCommentTimestamp>[
                      YoutubeCommentTimestamp(
                        start: 13,
                        end: 17,
                        offsetMs: 599000,
                        label: '9:59',
                      ),
                    ],
                  ),
                ],
                nextContinuation: 'NEXT_$pageCalls',
              );
            },
        maxTimedFallbackExtraPages: 1,
      );
      addTearDown(controller.dispose);
      controller.setVideo(
        'vid_timed',
        initialProbe: const YoutubeCommentsAvailable(continuation: 'TOP'),
      );

      await _pumpPanel(
        tester,
        controller: controller,
        position: pos,
        onSeek: seeks.add,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('video-comments-sort-timed')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('video-comments-follow-switch')),
        findsOneWidget,
      );
      final Finder waitingCard = find.byKey(
        const ValueKey<String>('video-comments-timed-waiting-card'),
      );
      expect(waitingCard, findsOneWidget);
      await tester.tap(waitingCard);
      await tester.pump();
      expect(seeks, <int>[599000]);

      // Advance video past 9:59: reached comments appear plus Load more button.
      pos.value = 600000;
      await tester.pumpAndSettle();
      expect(
        find.text('Moment #1 at 9:59 is gold', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('video-comments-timed-load-more')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'replies expand with connector, paginate Load more replies, and retry on error',
    (WidgetTester tester) async {
      final ValueNotifier<int?> pos = ValueNotifier<int?>(0);
      addTearDown(pos.dispose);
      bool failFirstReply = true;

      final VideoCommentsController controller = VideoCommentsController(
        fetchPage:
            (String token, {String? ownVideoId, int? maxDurationMs}) async =>
                YoutubeCommentPage(
                  comments: <YoutubeComment>[
                    _comment(
                      id: 'p1',
                      text: 'Parent comment',
                      replyCount: 2,
                      repliesToken: 'REP_1',
                    ),
                  ],
                  nextContinuation: null,
                ),
        fetchReplies:
            (String token, {String? ownVideoId, int? maxDurationMs}) async {
              if (token == 'REP_1' && failFirstReply) {
                failFirstReply = false;
                throw StateError('network');
              }
              if (token == 'REP_1') {
                return YoutubeCommentPage(
                  comments: <YoutubeComment>[
                    _comment(id: 'r1', author: '@alice', text: 'First reply'),
                  ],
                  nextContinuation: 'REP_2',
                );
              }
              return YoutubeCommentPage(
                comments: <YoutubeComment>[
                  _comment(id: 'r2', author: '@bob', text: 'Second reply'),
                ],
                nextContinuation: null,
              );
            },
      );
      addTearDown(controller.dispose);
      controller.setVideo(
        'vid_rep',
        initialProbe: const YoutubeCommentsAvailable(continuation: 'TOP'),
      );

      await _pumpPanel(tester, controller: controller, position: pos);
      await tester.tap(
        find.byKey(const ValueKey<String>('video-comments-toggle-replies-p1')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('video-comments-reply-retry-p1')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('video-comments-reply-retry-p1')),
      );
      await tester.pumpAndSettle();
      expect(find.text('First reply', findRichText: true), findsOneWidget);

      await tester.tap(
        find.byKey(
          const ValueKey<String>('video-comments-load-more-replies-p1'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Second reply', findRichText: true), findsOneWidget);
      expect(find.text(t.video_comments_hide_replies), findsOneWidget);
    },
  );

  testWidgets('disabled, empty, and error+retry states render cleanly', (
    WidgetTester tester,
  ) async {
    final ValueNotifier<int?> pos = ValueNotifier<int?>(0);
    addTearDown(pos.dispose);

    final VideoCommentsController disabled = VideoCommentsController();
    addTearDown(disabled.dispose);
    disabled.setVideo(
      'v_dis',
      initialProbe: const YoutubeCommentsDisabled(
        message: 'Turned off by author',
      ),
    );
    await _pumpPanel(tester, controller: disabled, position: pos);
    expect(find.text('Turned off by author'), findsOneWidget);

    bool shouldFail = true;
    final VideoCommentsController flaky = VideoCommentsController(
      fetchPage:
          (String token, {String? ownVideoId, int? maxDurationMs}) async {
            if (shouldFail) {
              shouldFail = false;
              throw StateError('boom');
            }
            return const YoutubeCommentPage(
              comments: <YoutubeComment>[],
              nextContinuation: null,
            );
          },
    );
    addTearDown(flaky.dispose);
    flaky.setVideo(
      'v_err',
      initialProbe: const YoutubeCommentsAvailable(continuation: 'TOP'),
    );
    await _pumpPanel(tester, controller: flaky, position: pos);
    expect(
      find.byKey(const ValueKey<String>('video-comments-retry')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('video-comments-retry')),
    );
    await tester.pumpAndSettle();
    expect(find.text(t.video_comments_empty), findsOneWidget);
  });

  testWidgets(
    'long 2,000+ char comment handles tap lookup fast and D-pad gamepad works',
    (WidgetTester tester) async {
      final ValueNotifier<int?> pos = ValueNotifier<int?>(0);
      addTearDown(pos.dispose);
      final VideoSidebarGamepadController gamepad =
          VideoSidebarGamepadController();
      addTearDown(gamepad.dispose);
      final List<String> lookups = <String>[];

      final String longText = List<String>.filled(100, '日本語のテスト文章です。').join();
      expect(longText.length, greaterThanOrEqualTo(1200));
      final String veryLongText = longText + longText;
      expect(veryLongText.length, greaterThan(2000));

      final VideoCommentsController controller = VideoCommentsController(
        fetchPage:
            (String token, {String? ownVideoId, int? maxDurationMs}) async =>
                YoutubeCommentPage(
                  comments: <YoutubeComment>[
                    _comment(
                      id: 'long1',
                      text: veryLongText,
                      replyCount: 1,
                      repliesToken: 'R_LONG',
                    ),
                  ],
                  nextContinuation: null,
                ),
      );
      addTearDown(controller.dispose);
      controller.setVideo(
        'vid_long',
        initialProbe: const YoutubeCommentsAvailable(continuation: 'TOP'),
      );

      await _pumpPanel(
        tester,
        controller: controller,
        position: pos,
        gamepadController: gamepad,
        onLookup: (YoutubeComment c, int _, Rect __) => lookups.add(c.id),
      );

      expect(gamepad.isAttached, isTrue);
      expect(gamepad.openSelectionAction(), isTrue);
      expect(lookups, <String>['long1']);

      final RenderParagraph para = tester
          .renderObjectList<RenderParagraph>(find.byType(RichText))
          .firstWhere(
            (RenderParagraph p) => p.text.toPlainText() == veryLongText,
          );
      final Offset sample = para
          .getBoxesForSelection(
            const TextSelection(baseOffset: 0, extentOffset: 1),
          )
          .first
          .toRect()
          .center;
      final Stopwatch sw = Stopwatch()..start();
      await tester.tapAt(para.localToGlobal(sample));
      await tester.pump();
      sw.stop();
      expect(lookups.length, 2);
      expect(sw.elapsedMilliseconds, lessThan(200));
    },
  );

  testWidgets(
    'showInlineCount false hides duplicate count and fits Top/Newest/Timed at 240 dp',
    (WidgetTester tester) async {
      final ValueNotifier<int?> pos = ValueNotifier<int?>(0);
      addTearDown(pos.dispose);
      final VideoCommentsController controller = VideoCommentsController(
        fetchPage:
            (String token, {String? ownVideoId, int? maxDurationMs}) async =>
                YoutubeCommentPage(
                  comments: <YoutubeComment>[
                    _comment(
                      id: 't1',
                      text: 'Timed with unfetchable replies',
                      replyCount: 79,
                      repliesToken: null,
                    ),
                  ],
                  nextContinuation: null,
                ),
      );
      addTearDown(controller.dispose);
      controller.setVideo(
        'vid_240',
        initialProbe: const YoutubeCommentsAvailable(
          continuation: 'TOP',
          totalCountText: '171',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => VideoCommentsPanel(
                controller: controller,
                position: pos,
                onSeek: (_) {},
                onLookup: (_, __, ___) {},
                colorScheme: Theme.of(context).colorScheme,
                width: 240,
                showInlineCount: false,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey<String>('video-comments-count')),
        findsNothing,
      );
      expect(find.text(t.video_comments_sort_top), findsOneWidget);
      expect(find.text(t.video_comments_sort_newest), findsOneWidget);
      expect(find.text(t.video_comments_sort_timed), findsOneWidget);
      // Native Timed comment without continuation token hides dead replies UI.
      expect(
        find.byKey(const ValueKey<String>('video-comments-toggle-replies-t1')),
        findsNothing,
      );
      expect(find.textContaining('79'), findsNothing);
    },
  );
}

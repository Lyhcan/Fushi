import 'dart:convert';

import 'package:fushi_engine/media/video/youtube_source_resolver.dart'
    show YoutubeVisitorIdentityCache;
import 'package:fushi_engine/media/video/youtube_watch_next_probe.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' show MockClient;
import 'package:test/test.dart';

Map<String, Object?> _watchNext({
  String? commentsToken,
  String? disabledText,
  String? panelTotalCount,
  List<Map<String, Object?>>? sortItems,
  String? chatToken,
  bool? isReplay,
  String? visitorData,
  bool commentsInPanelOnly = false,
}) {
  final List<Object?> sectionContents = <Object?>[
    if (commentsToken != null)
      <String, Object?>{
        'continuationItemRenderer': <String, Object?>{
          'continuationEndpoint': <String, Object?>{
            'continuationCommand': <String, Object?>{'token': commentsToken},
          },
        },
      },
    if (disabledText != null)
      <String, Object?>{
        'messageRenderer': <String, Object?>{
          'text': <String, Object?>{'simpleText': disabledText},
        },
      },
  ];
  final Map<String, Object?> commentSection = <String, Object?>{
    'itemSectionRenderer': <String, Object?>{
      'sectionIdentifier': 'comment-item-section',
      'contents': sectionContents,
    },
  };
  return <String, Object?>{
    if (visitorData != null)
      'responseContext': <String, Object?>{'visitorData': visitorData},
    'contents': <String, Object?>{
      'twoColumnWatchNextResults': <String, Object?>{
        'results': <String, Object?>{
          'results': <String, Object?>{
            'contents': <Object?>[
              if (!commentsInPanelOnly && sectionContents.isNotEmpty)
                commentSection,
            ],
          },
        },
        if (chatToken != null)
          'conversationBar': <String, Object?>{
            'liveChatRenderer': <String, Object?>{
              'isReplay': ?isReplay,
              'continuations': <Object?>[
                <String, Object?>{
                  'reloadContinuationData': <String, Object?>{
                    'continuation': chatToken,
                  },
                },
              ],
            },
          },
      },
    },
    if (panelTotalCount != null || sortItems != null || commentsInPanelOnly)
      'engagementPanels': <Object?>[
        <String, Object?>{
          'engagementPanelSectionListRenderer': <String, Object?>{
            'panelIdentifier': 'engagement-panel-comments-section',
            'header': <String, Object?>{
              'engagementPanelTitleHeaderRenderer': <String, Object?>{
                if (panelTotalCount != null)
                  'contextualInfo': <String, Object?>{
                    'runs': <Object?>[
                      <String, Object?>{'text': panelTotalCount},
                    ],
                  },
                if (sortItems != null)
                  'menu': <String, Object?>{
                    'sortFilterSubMenuRenderer': <String, Object?>{
                      'subMenuItems': sortItems,
                    },
                  },
              },
            },
            if (commentsInPanelOnly)
              'content': <String, Object?>{
                'sectionListRenderer': <String, Object?>{
                  'contents': <Object?>[commentSection],
                },
              },
          },
        },
      ],
  };
}

void main() {
  group('probeYoutubeWatchNext', () {
    test(
      'single /next call discovers comments + realtime live chat and reuses visitorData',
      () async {
        final YoutubeVisitorIdentityCache cache = YoutubeVisitorIdentityCache()
          ..storeValidated('vd-cached-123');
        int calls = 0;
        Map<String, Object?>? sentBody;
        Map<String, String>? sentHeaders;

        final MockClient transport = MockClient((http.Request req) async {
          calls++;
          sentHeaders = req.headers;
          sentBody = jsonDecode(req.body) as Map<String, Object?>;
          return http.Response(
            jsonEncode(
              _watchNext(
                commentsToken: 'COMMENTS_TOK',
                panelTotalCount: '1.2K',
                sortItems: <Map<String, Object?>>[
                  <String, Object?>{
                    'title': 'Top comments',
                    'selected': true,
                    'serviceEndpoint': <String, Object?>{
                      'continuationCommand': <String, Object?>{
                        'token': 'TOP_TOK',
                      },
                    },
                  },
                  <String, Object?>{
                    'title': 'Newest first',
                    'selected': false,
                    'serviceEndpoint': <String, Object?>{
                      'continuationCommand': <String, Object?>{
                        'token': 'NEWEST_TOK',
                      },
                    },
                  },
                ],
                chatToken: 'LIVE_TOK',
                isReplay: false,
                visitorData: 'vd-server-456',
              ),
            ),
            200,
            request: req,
            headers: const <String, String>{'content-type': 'application/json'},
          );
        });

        final YoutubeWatchNextProbe probe = await probeYoutubeWatchNext(
          'vid123',
          visitorIdentityCache: cache,
          transport: transport,
        );

        expect(calls, 1);
        expect(
          sentHeaders?['x-goog-visitor-id'] ??
              sentHeaders?['X-Goog-Visitor-Id'],
          'vd-cached-123',
        );
        final Map<String, Object?> clientCtx =
            ((sentBody?['context'] as Map<String, Object?>)['client'])
                as Map<String, Object?>;
        expect(clientCtx['visitorData'], 'vd-cached-123');

        expect(probe, isA<YoutubeWatchNextResolved>());
        final YoutubeWatchNextResolved resolved =
            probe as YoutubeWatchNextResolved;
        expect(resolved.visitorData, 'vd-server-456');
        // Read-only reuse: stream cache must NOT be overwritten by unvalidated /next data.
        expect(cache.getValid(), 'vd-cached-123');

        expect(resolved.comments, isA<YoutubeCommentsAvailable>());
        final YoutubeCommentsAvailable comments =
            resolved.comments as YoutubeCommentsAvailable;
        expect(comments.continuation, 'COMMENTS_TOK');
        expect(comments.totalCountText, '1.2K');
        expect(comments.sortTokens[YoutubeCommentSort.top], 'TOP_TOK');
        expect(comments.sortTokens[YoutubeCommentSort.newest], 'NEWEST_TOK');

        expect(resolved.liveChat, isA<YoutubeLiveChatLiveAvailable>());
        expect(
          (resolved.liveChat as YoutubeLiveChatLiveAvailable).entryContinuation,
          'LIVE_TOK',
        );
      },
    );

    test(
      'detects replay live chat when isReplay == true and panel-only comments',
      () async {
        final MockClient transport = MockClient((http.Request req) async {
          return http.Response(
            jsonEncode(
              _watchNext(
                commentsToken: 'PANEL_COMMENTS_TOK',
                commentsInPanelOnly: true,
                chatToken: 'REPLAY_TOK',
                isReplay: true,
              ),
            ),
            200,
            request: req,
            headers: const <String, String>{'content-type': 'application/json'},
          );
        });

        final YoutubeWatchNextResolved resolved =
            (await probeYoutubeWatchNext('vidReplay', transport: transport))
                as YoutubeWatchNextResolved;

        expect(resolved.comments, isA<YoutubeCommentsAvailable>());
        expect(
          (resolved.comments as YoutubeCommentsAvailable).continuation,
          'PANEL_COMMENTS_TOK',
        );
        expect(resolved.liveChat, isA<YoutubeLiveChatReplayAvailable>());
        expect(
          (resolved.liveChat as YoutubeLiveChatReplayAvailable)
              .entryContinuation,
          'REPLAY_TOK',
        );
      },
    );

    test(
      'distinguishes disabled comments from unavailable and failed responses',
      () {
        final YoutubeWatchNextResolved disabled = parseYoutubeWatchNextProbe(
          _watchNext(disabledText: 'Comments are turned off.'),
        );
        expect(disabled.comments, isA<YoutubeCommentsDisabled>());
        expect(
          (disabled.comments as YoutubeCommentsDisabled).message,
          'Comments are turned off.',
        );
        expect(disabled.liveChat, isA<YoutubeLiveChatAbsent>());

        final YoutubeWatchNextResolved unavailable = parseYoutubeWatchNextProbe(
          _watchNext(),
        );
        expect(unavailable.comments, isA<YoutubeCommentsUnavailable>());

        expect(
          () => decodeYoutubeWatchNextProbe(
            jsonEncode(<String, Object?>{
              'error': <String, Object?>{'message': 'blocked'},
            }),
          ),
          throwsA(isA<FormatException>()),
        );
      },
    );

    test(
      'probeYoutubeWatchNext returns YoutubeWatchNextFailed on HTTP error',
      () async {
        final MockClient transport = MockClient(
          (http.Request req) async => http.Response('err', 503, request: req),
        );
        final YoutubeWatchNextProbe probe = await probeYoutubeWatchNext(
          'vidErr',
          transport: transport,
        );
        expect(probe, isA<YoutubeWatchNextFailed>());
      },
    );

    test('classifies Japanese and Portuguese sort labels', () {
      expect(classifyYoutubeCommentSortTitle('評価順'), YoutubeCommentSort.top);
      expect(
        classifyYoutubeCommentSortTitle('新しい順'),
        YoutubeCommentSort.newest,
      );
      expect(
        classifyYoutubeCommentSortTitle('タイムスタンプ順'),
        YoutubeCommentSort.timed,
      );
      expect(
        classifyYoutubeCommentSortTitle('Principais comentários'),
        YoutubeCommentSort.top,
      );
      expect(
        classifyYoutubeCommentSortTitle('Mais recentes'),
        YoutubeCommentSort.newest,
      );
      expect(
        classifyYoutubeCommentSortTitle('Por tempo'),
        YoutubeCommentSort.timed,
      );
    });
  });
}

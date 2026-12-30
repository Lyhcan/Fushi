import 'dart:convert';

import 'package:fushi_engine/media/video/youtube_comments.dart';
import 'package:fushi_engine/media/video/youtube_innertube.dart'
    show kYoutubeInnertubeIosUserAgent;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' show MockClient;
import 'package:test/test.dart';

Map<String, Object?> _modernCommentsFixture({
  required String commentText,
  String heartState = 'TOOLBAR_HEART_STATE_HEARTED',
  bool pinned = true,
  bool isCreator = true,
  bool useButtonReplyToken = false,
}) => <String, Object?>{
  'responseContext': <String, Object?>{'visitorData': 'vd-page-1'},
  'onResponseReceivedEndpoints': <Object?>[
    <String, Object?>{
      'reloadContinuationItemsCommand': <String, Object?>{
        'continuationItems': <Object?>[
          <String, Object?>{
            'commentsHeaderRenderer': <String, Object?>{
              'commentsCount': <String, Object?>{'simpleText': '342'},
              'sortMenu': <String, Object?>{
                'sortFilterSubMenuRenderer': <String, Object?>{
                  'subMenuItems': <Object?>[
                    <String, Object?>{
                      'title': 'Top',
                      'selected': true,
                      'serviceEndpoint': <String, Object?>{
                        'continuationCommand': <String, Object?>{
                          'token': 'SORT_TOP',
                        },
                      },
                    },
                    <String, Object?>{
                      'title': 'Newest',
                      'selected': false,
                      'serviceEndpoint': <String, Object?>{
                        'continuationCommand': <String, Object?>{
                          'token': 'SORT_NEWEST',
                        },
                      },
                    },
                  ],
                },
              },
            },
          },
          <String, Object?>{
            'commentThreadRenderer': <String, Object?>{
              if (pinned)
                'renderingPriority': 'RENDERING_PRIORITY_PINNED_COMMENT',
              'commentViewModel': <String, Object?>{
                'commentViewModel': <String, Object?>{
                  'commentKey': 'ck1',
                  'commentSurfaceKey': 'cs1',
                },
              },
              'replies': <String, Object?>{
                'commentRepliesRenderer': <String, Object?>{
                  'contents': <Object?>[
                    <String, Object?>{
                      'continuationItemRenderer': useButtonReplyToken
                          ? <String, Object?>{
                              'button': <String, Object?>{
                                'buttonRenderer': <String, Object?>{
                                  'command': <String, Object?>{
                                    'continuationCommand': <String, Object?>{
                                      'token': 'REPLIES_BTN_TOK',
                                    },
                                  },
                                },
                              },
                            }
                          : <String, Object?>{
                              'continuationEndpoint': <String, Object?>{
                                'continuationCommand': <String, Object?>{
                                  'token': 'REPLIES_TOK',
                                },
                              },
                            },
                    },
                  ],
                },
              },
            },
          },
          <String, Object?>{
            'continuationItemRenderer': <String, Object?>{
              'continuationEndpoint': <String, Object?>{
                'continuationCommand': <String, Object?>{'token': 'NEXT_PAGE'},
              },
            },
          },
        ],
      },
    },
  ],
  'frameworkUpdates': <String, Object?>{
    'entityBatchUpdate': <String, Object?>{
      'mutations': <Object?>[
        <String, Object?>{
          'entityKey': 'ck1',
          'payload': <String, Object?>{
            'commentEntityPayload': <String, Object?>{
              'properties': <String, Object?>{
                'commentId': 'c-modern-1',
                'publishedTime': '2 days ago',
                'toolbarStateKey': 'ts1',
                'content': <String, Object?>{
                  'content': commentText,
                  'commandRuns': <Object?>[
                    if (commentText.contains('0:45'))
                      <String, Object?>{
                        'startIndex': commentText.indexOf('0:45'),
                        'length': 4,
                        'onTap': <String, Object?>{
                          'innertubeCommand': <String, Object?>{
                            'watchEndpoint': <String, Object?>{
                              'videoId': 'vidOwn',
                              'startTimeSeconds': 45,
                            },
                          },
                        },
                      },
                  ],
                },
              },
              'author': <String, Object?>{
                'displayName': '@creator',
                'channelId': 'UC123',
                'avatarThumbnailUrl': '//yt3.ggpht.com/avatar=s88',
                'isCreator': isCreator,
              },
              'toolbar': <String, Object?>{
                'likeCountNotliked': '1.2K',
                'replyCount': '4',
                'creatorThumbnailUrl': '//yt3.ggpht.com/heart=s48',
              },
            },
          },
        },
        <String, Object?>{
          'entityKey': 'ts1',
          'payload': <String, Object?>{
            'engagementToolbarStateEntityPayload': <String, Object?>{
              'heartState': heartState,
            },
          },
        },
        <String, Object?>{
          'entityKey': 'cs1',
          'payload': <String, Object?>{
            'commentSurfaceEntityPayload': <String, Object?>{},
          },
        },
      ],
    },
  },
};

void main() {
  group('extractYoutubeCommentTimestamps', () {
    test('accepts valid formats including CJK surroundings and ranges', () {
      const String text =
          'Start 0:45 and (12:34), range 0:10-1:20, sentence 2:05. ここの1:05:20が最高!';
      final List<YoutubeCommentTimestamp> spans =
          extractYoutubeCommentTimestamps(text);
      expect(spans.map((s) => s.label).toList(), <String>[
        '0:45',
        '12:34',
        '0:10',
        '1:20',
        '2:05',
        '1:05:20',
      ]);
      expect(spans.map((s) => s.offsetMs).toList(), <int>[
        45000,
        754000,
        10000,
        80000,
        125000,
        3920000,
      ]);
      for (final YoutubeCommentTimestamp s in spans) {
        expect(text.substring(s.start, s.end), s.label);
      }
    });

    test(
      'rejects invalid timestamps, partial matches, versions, and out-of-duration times',
      () {
        const String text =
            'bad 1:60, 1:05:99, 65:00, 1:2:3, 1:02:03:04, 12:30pm, v1:20, 1.2:30, 1:23.45, http://12:34, good 0:30, late 9:00';
        final List<YoutubeCommentTimestamp> spans =
            extractYoutubeCommentTimestamps(text, maxDurationMs: 120000);
        expect(spans.map((s) => s.label).toList(), <String>['0:30']);
        expect(spans.single.offsetMs, 30000);
      },
    );
  });

  group('Comments dual parser', () {
    test(
      'parses modern commentViewModel + frameworkUpdates including editable heart and 2000+ chars',
      () {
        final String longBody = '0:45 intro ${'あいうえお' * 450} 1:05:20 ending';
        expect(longBody.length, greaterThan(2000));
        final YoutubeCommentPage page = parseYoutubeCommentsPage(
          _modernCommentsFixture(
            commentText: longBody,
            heartState: 'TOOLBAR_HEART_STATE_HEARTED_EDITABLE',
          ),
          ownVideoId: 'vidOwn',
        );
        expect(page.totalCountText, '342');
        expect(page.nextContinuation, 'NEXT_PAGE');
        expect(page.visitorData, 'vd-page-1');
        expect(page.sortTokens[YoutubeCommentSort.top], 'SORT_TOP');
        expect(page.sortTokens[YoutubeCommentSort.newest], 'SORT_NEWEST');

        expect(page.comments, hasLength(1));
        final YoutubeComment c = page.comments.single;
        expect(c.id, 'c-modern-1');
        expect(c.author, '@creator');
        expect(c.authorChannelId, 'UC123');
        expect(c.avatarUrl, 'https://yt3.ggpht.com/avatar=s88');
        expect(c.text, longBody);
        expect(c.publishedTimeText, '2 days ago');
        expect(c.likeCountText, '1.2K');
        expect(c.likeCount, 1200);
        expect(c.replyCount, 4);
        expect(c.isPinned, isTrue);
        expect(c.isAuthorChannelOwner, isTrue);
        expect(c.isHearted, isTrue);
        expect(c.heartCreatorAvatarUrl, 'https://yt3.ggpht.com/heart=s48');
        expect(c.repliesContinuationToken, 'REPLIES_TOK');
        expect(c.timestamps.map((t) => t.label).toList(), <String>[
          '0:45',
          '1:05:20',
        ]);
        for (final YoutubeCommentTimestamp t in c.timestamps) {
          expect(c.text.substring(t.start, t.end), t.label);
        }
      },
    );

    test(
      'parses legacy commentRenderer fallback and button continuation tokens',
      () {
        final Map<String, Object?> legacy = <String, Object?>{
          'onResponseReceivedEndpoints': <Object?>[
            <String, Object?>{
              'appendContinuationItemsAction': <String, Object?>{
                'continuationItems': <Object?>[
                  <String, Object?>{
                    'commentThreadRenderer': <String, Object?>{
                      'comment': <String, Object?>{
                        'commentRenderer': <String, Object?>{
                          'commentId': 'c-legacy-1',
                          'authorText': <String, Object?>{'simpleText': '@old'},
                          'authorEndpoint': <String, Object?>{
                            'browseEndpoint': <String, Object?>{
                              'browseId': 'UCold',
                            },
                          },
                          'authorThumbnail': <String, Object?>{
                            'thumbnails': <Object?>[
                              <String, Object?>{
                                'url': '//img/s32.jpg',
                                'width': 32,
                                'height': 32,
                              },
                              <String, Object?>{
                                'url': '//img/s88.jpg',
                                'width': 88,
                                'height': 88,
                              },
                            ],
                          },
                          'contentText': <String, Object?>{
                            'runs': <Object?>[
                              <String, Object?>{'text': 'Love '},
                              <String, Object?>{'text': '1:23'},
                            ],
                          },
                          'publishedTimeText': <String, Object?>{
                            'simpleText': '1 year ago',
                          },
                          'voteCount': <String, Object?>{'simpleText': '58'},
                          'replyCount': 2,
                          'pinnedCommentBadge': <String, Object?>{},
                          'authorIsChannelOwner': true,
                          'actionButtons': <String, Object?>{
                            'commentActionButtonsRenderer': <String, Object?>{
                              'creatorHeart': <String, Object?>{
                                'creatorHeartRenderer': <String, Object?>{
                                  'isHearted': true,
                                  'creatorThumbnail': <String, Object?>{
                                    'thumbnails': <Object?>[
                                      <String, Object?>{
                                        'url': '//img/ch.jpg',
                                        'width': 48,
                                        'height': 48,
                                      },
                                    ],
                                  },
                                },
                              },
                            },
                          },
                        },
                      },
                      'replies': <String, Object?>{
                        'commentRepliesRenderer': <String, Object?>{
                          'contents': <Object?>[
                            <String, Object?>{
                              'continuationItemRenderer': <String, Object?>{
                                'button': <String, Object?>{
                                  'buttonRenderer': <String, Object?>{
                                    'command': <String, Object?>{
                                      'continuationCommand': <String, Object?>{
                                        'token': 'LEGACY_REPLY_TOK',
                                      },
                                    },
                                  },
                                },
                              },
                            },
                          ],
                        },
                      },
                    },
                  },
                ],
              },
            },
          ],
        };

        final YoutubeCommentPage page = parseYoutubeCommentsPage(legacy);
        final YoutubeComment c = page.comments.single;
        expect(c.id, 'c-legacy-1');
        expect(c.author, '@old');
        expect(c.authorChannelId, 'UCold');
        expect(c.avatarUrl, 'https://img/s88.jpg');
        expect(c.text, 'Love 1:23');
        expect(c.likeCount, 58);
        expect(c.replyCount, 2);
        expect(c.isPinned, isTrue);
        expect(c.isAuthorChannelOwner, isTrue);
        expect(c.isHearted, isTrue);
        expect(c.heartCreatorAvatarUrl, 'https://img/ch.jpg');
        expect(c.repliesContinuationToken, 'LEGACY_REPLY_TOK');
        expect(c.timestamps.single.offsetMs, 83000);
      },
    );

    test(
      'parses paginated replies with bare commentViewModel and button token',
      () {
        final Map<String, Object?> repliesJson = <String, Object?>{
          'onResponseReceivedEndpoints': <Object?>[
            <String, Object?>{
              'appendContinuationItemsAction': <String, Object?>{
                'continuationItems': <Object?>[
                  <String, Object?>{
                    'commentViewModel': <String, Object?>{'commentKey': 'rk1'},
                  },
                  <String, Object?>{
                    'continuationItemRenderer': <String, Object?>{
                      'button': <String, Object?>{
                        'buttonRenderer': <String, Object?>{
                          'command': <String, Object?>{
                            'continuationCommand': <String, Object?>{
                              'token': 'REPLIES_PAGE_2',
                            },
                          },
                        },
                      },
                    },
                  },
                ],
              },
            },
          ],
          'frameworkUpdates': <String, Object?>{
            'entityBatchUpdate': <String, Object?>{
              'mutations': <Object?>[
                <String, Object?>{
                  'entityKey': 'rk1',
                  'payload': <String, Object?>{
                    'commentEntityPayload': <String, Object?>{
                      'properties': <String, Object?>{
                        'commentId': 'reply-1',
                        'publishedTime': '1h ago',
                        'content': <String, Object?>{
                          'content': 'Nice catch at 0:15',
                        },
                      },
                      'author': <String, Object?>{'displayName': '@replier'},
                      'toolbar': <String, Object?>{'likeCountNotliked': '3'},
                    },
                  },
                },
              ],
            },
          },
        };

        final YoutubeCommentPage page = parseYoutubeCommentRepliesPage(
          repliesJson,
        );
        expect(page.comments.single.id, 'reply-1');
        expect(page.comments.single.timestamps.single.offsetMs, 15000);
        expect(page.nextContinuation, 'REPLIES_PAGE_2');
      },
    );

    test(
      'parses native IOS SORT_BY_TIMED response skipping welcome sync item',
      () async {
        Map<String, Object?>? sentBody;
        Map<String, String>? sentHeaders;
        final MockClient transport = MockClient((http.Request req) async {
          sentHeaders = req.headers;
          sentBody = jsonDecode(req.body) as Map<String, Object?>;
          return http.Response(
            jsonEncode(<String, Object?>{
              'frameworkUpdates': <String, Object?>{
                'entityBatchUpdate': <String, Object?>{
                  'mutations': <Object?>[
                    <String, Object?>{
                      'entityKey': 'ek1',
                      'payload': <String, Object?>{
                        'commentEntityPayload': <String, Object?>{
                          'properties': <String, Object?>{
                            'commentId': 't1',
                            'content': <String, Object?>{
                              'content': 'Peak scene',
                            },
                          },
                          'author': <String, Object?>{'displayName': '@fan'},
                          'toolbar': <String, Object?>{
                            'likeCountNotliked': '40',
                          },
                        },
                      },
                    },
                    <String, Object?>{
                      'entityKey': 'sync',
                      'payload': <String, Object?>{
                        'timedMarkersListSyncEntity': <String, Object?>{
                          'timedListData': <String, Object?>{
                            'sections': <Object?>[
                              <String, Object?>{
                                'timedSyncDataList': <Object?>[
                                  <String, Object?>{
                                    'syncItemId':
                                        'timed_comments_welcome_sync_id',
                                    'videoTimeMs': '0',
                                  },
                                  <String, Object?>{
                                    'syncItemId': 't1',
                                    'videoTimeMs': '95000',
                                  },
                                ],
                              },
                            ],
                          },
                        },
                      },
                    },
                  ],
                },
              },
            }),
            200,
            request: req,
            headers: const <String, String>{'content-type': 'application/json'},
          );
        });

        final YoutubeCommentsClient client = YoutubeCommentsClient(
          transport: transport,
        );
        addTearDown(client.close);
        final List<YoutubeComment> timed = await client.fetchTimedNative(
          'SEC_TOK',
        );

        final Map<String, Object?> clientCtx =
            ((sentBody?['context'] as Map<String, Object?>)['client'])
                as Map<String, Object?>;
        expect(clientCtx['clientName'], 'IOS');
        expect(
          ((sentBody?['formData']
                  as Map<String, Object?>)['commentsFilterFormData']
              as Map<String, Object?>)['commentsFilter'],
          <String, Object?>{'sortBy': 'SORT_BY_TIMED'},
        );
        expect(
          sentHeaders?['x-goog-fieldmask'] ?? sentHeaders?['X-Goog-FieldMask'],
          'frameworkUpdates.entityBatchUpdate.mutations',
        );
        expect(sentHeaders?['user-agent'], kYoutubeInnertubeIosUserAgent);
        expect(
          sentHeaders?.keys
              .where((String k) => k.toLowerCase() == 'user-agent')
              .toList(),
          <String>['user-agent'],
        );
        expect(timed, hasLength(1));
        expect(timed.single.id, 't1');
        expect(timed.single.timedAtMs, 95000);
        expect(timed.single.effectiveTimedOffsetMs, 95000);
      },
    );

    test(
      'filters timed_comments_end_sync_id and reads commentPinnedStateEntityPayload',
      () {
        final String pinnedCommentId = 'UgwPinnedTimedComment123';
        final String pinnedKey = Uri.encodeComponent(
          base64.encode(<int>[
            0x12,
            pinnedCommentId.length,
            ...utf8.encode(pinnedCommentId),
            0x20,
            0x4D,
            0x28,
            0x01,
          ]),
        );
        final List<YoutubeComment> timed = parseYoutubeTimedCommentsPage(
          <String, Object?>{
            'frameworkUpdates': <String, Object?>{
              'entityBatchUpdate': <String, Object?>{
                'mutations': <Object?>[
                  <String, Object?>{
                    'entityKey': 'SYNC',
                    'payload': <String, Object?>{
                      'timedMarkersListSyncEntity': <String, Object?>{
                        'timedListData': <String, Object?>{
                          'sections': <Object?>[
                            <String, Object?>{
                              'timedSyncDataList': <Object?>[
                                <String, Object?>{
                                  'syncItemId':
                                      'timed_comments_welcome_sync_id',
                                  'videoTimeMs': '0',
                                },
                                <String, Object?>{
                                  'syncItemId': pinnedCommentId,
                                  'videoTimeMs': '12000',
                                },
                                <String, Object?>{
                                  'syncItemId': 'timed_comments_end_sync_id',
                                  'videoTimeMs': '120000',
                                },
                              ],
                            },
                          ],
                        },
                      },
                    },
                  },
                  <String, Object?>{
                    'entityKey': 'K_PINNED',
                    'payload': <String, Object?>{
                      'commentEntityPayload': <String, Object?>{
                        'properties': <String, Object?>{
                          'commentId': pinnedCommentId,
                          'content': <String, Object?>{
                            'content': 'Pinned timed comment',
                          },
                          'publishedTime': '1d ago',
                        },
                        'author': <String, Object?>{
                          'displayName': '@creator',
                          'channelId': 'UC_CREATOR',
                          'isCreator': true,
                        },
                        'toolbar': <String, Object?>{
                          'likeCountNotliked': '4',
                          'replyCount': '79',
                        },
                      },
                    },
                  },
                  <String, Object?>{
                    'entityKey': pinnedKey,
                    'payload': <String, Object?>{
                      'commentPinnedStateEntityPayload': <String, Object?>{
                        'key': pinnedKey,
                        'isPinned': true,
                      },
                    },
                  },
                ],
              },
            },
          },
        );

        expect(timed, hasLength(1));
        expect(timed.single.id, pinnedCommentId);
        expect(timed.single.isPinned, isTrue);
        expect(timed.single.isAuthorChannelOwner, isTrue);
        expect(timed.single.timedAtMs, 12000);
        expect(timed.single.repliesContinuationToken, isNull);
      },
    );

    test(
      'setVisitorData propagates visitorData to subsequent requests',
      () async {
        String? sentVisitorHeader;
        Map<String, Object?>? sentBody;
        final MockClient transport = MockClient((http.Request req) async {
          sentVisitorHeader =
              req.headers['x-goog-visitor-id'] ??
              req.headers['X-Goog-Visitor-Id'];
          sentBody = jsonDecode(req.body) as Map<String, Object?>;
          return http.Response(
            jsonEncode(<String, Object?>{
              'onResponseReceivedEndpoints': const <Object?>[],
            }),
            200,
            request: req,
            headers: const <String, String>{'content-type': 'application/json'},
          );
        });

        final YoutubeCommentsClient client = YoutubeCommentsClient(
          transport: transport,
        );
        addTearDown(client.close);
        client.setVisitorData('VISITOR_ABC');
        await client.fetchPage('TOK_1');

        expect(sentVisitorHeader, 'VISITOR_ABC');
        final Map<String, Object?> clientCtx =
            ((sentBody?['context'] as Map<String, Object?>)['client'])
                as Map<String, Object?>;
        expect(clientCtx['visitorData'], 'VISITOR_ABC');
      },
    );
  });

  group('computeYoutubeTimedFollowState', () {
    YoutubeComment make(String id, int? timedMs, {int likes = 0}) =>
        YoutubeComment(
          id: id,
          author: '@u',
          authorChannelId: 'UC',
          avatarUrl: '',
          text: id,
          publishedTimeText: '',
          likeCountText: '$likes',
          likeCount: likes,
          replyCount: 0,
          isPinned: false,
          isAuthorChannelOwner: false,
          isHearted: false,
          timedAtMs: timedMs,
        );

    test(
      'handles before-first, mid-video, forward/backward seek, exact hit, and end',
      () {
        final List<YoutubeComment> list = <YoutubeComment>[
          make('a', 30000, likes: 5),
          make('b', 90000, likes: 10),
          make('c', 90000, likes: 50),
          make('d', 300000, likes: 1), // past durationMs=180000
        ];

        final YoutubeTimedFollowState before = computeYoutubeTimedFollowState(
          list,
          10000,
          durationMs: 180000,
        );
        expect(before.waitingForFirst, isTrue);
        expect(before.reached, isEmpty);
        expect(before.totalTimedCount, 3);
        expect(before.nextTimedOffsetMs, 30000);
        expect(before.anchorCommentId, isNull);

        final YoutubeTimedFollowState mid = computeYoutubeTimedFollowState(
          list,
          30000,
          durationMs: 180000,
        );
        expect(mid.waitingForFirst, isFalse);
        expect(mid.reached.map((c) => c.id).toList(), <String>['a']);
        expect(mid.nextTimedOffsetMs, 90000);
        expect(mid.anchorCommentId, 'a');

        final YoutubeTimedFollowState end = computeYoutubeTimedFollowState(
          list,
          120000,
          durationMs: 180000,
        );
        expect(end.reached.map((c) => c.id).toList(), <String>['c', 'b', 'a']);
        expect(end.nextTimedOffsetMs, isNull);
        expect(end.anchorCommentId, 'c');

        // Backward seek reflects earlier position cleanly.
        final YoutubeTimedFollowState back = computeYoutubeTimedFollowState(
          list,
          45000,
          durationMs: 180000,
        );
        expect(back.reached.map((c) => c.id).toList(), <String>['a']);
        expect(back.nextTimedOffsetMs, 90000);
      },
    );
  });
}

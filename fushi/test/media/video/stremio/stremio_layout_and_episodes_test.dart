import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/stremio/stremio_episode_helpers.dart';
import 'package:fushi/src/media/video/stremio/stremio_media_detail_page.dart';
import 'package:fushi/src/media/video/stremio/stremio_prefs.dart';
import 'package:fushi/src/media/video/stremio/stremio_strings.dart';
import 'package:fushi/src/utils/adaptive/adaptive_platform.dart';
import 'package:fushi/src/utils/components/fushi_icon_button.dart';
import 'package:fushi_stremio/fushi_stremio.dart';
import 'package:material_ui/material_ui.dart';

class _MemStorage {
  final Map<String, String> data = <String, String>{};
  Future<String?> read(String key) async => data[key];
  Future<void> write(String key, String value) async => data[key] = value;
}

const MediaItem _seriesItem = MediaItem(
  id: 'tt999',
  type: 'series',
  name: 'Test Series',
);

List<StremioVideo> _sampleEpisodes() => const <StremioVideo>[
  StremioVideo(
    id: 'tt999:3:1',
    title: 'Watched Episode',
    season: 3,
    episode: 1,
    released: '2026-12-01T12:00:00Z',
    runtime: '51',
    overview: 'A detailed overview that wraps cleanly without overflowing.',
  ),
  StremioVideo(
    id: 'tt999:3:2',
    title: 'Active Resume Episode',
    season: 3,
    episode: 2,
    released: '2026-12-10T12:00:00Z',
    runtime: '44 min',
    overview: 'Currently watching this episode halfway through the season.',
  ),
  StremioVideo(
    id: 'tt999:3:3',
    title: 'Airing Today',
    season: 3,
    episode: 3,
    released: '2026-12-20T22:00:00Z',
    runtime: '48',
    overview: 'Releases later today.',
  ),
  StremioVideo(
    id: 'tt999:3:4',
    title: 'Airing Tomorrow',
    season: 3,
    episode: 4,
    released: '2026-12-21T15:00:00Z',
    runtime: '49',
    overview: 'Releases tomorrow afternoon.',
  ),
  StremioVideo(
    id: 'tt999:3:5',
    title: 'Far Future Episode',
    season: 3,
    episode: 5,
    released: '2027-01-13T15:00:00Z',
    runtime: '52',
    overview: 'A long countdown episode that must never truncate to In...',
  ),
];

Widget _wrapViewport({
  required Widget child,
  required Size size,
  ThemeData? theme,
  double textScale = 1.0,
}) => MediaQuery(
  data: MediaQueryData(size: size, textScaler: TextScaler.linear(textScale)),
  child: MaterialApp(
    theme: theme ?? ThemeData.light(useMaterial3: true),
    home: Scaffold(body: child),
  ),
);

void _expectTextNotTruncated(WidgetTester tester, String text) {
  final Finder finder = find.text(text);
  expect(finder, findsOneWidget, reason: 'Expected text "$text" to render');
  final RenderParagraph paragraph = tester.renderObject<RenderParagraph>(
    finder,
  );
  expect(
    paragraph.didExceedMaxLines,
    isFalse,
    reason: 'Text "$text" must not exceed maxLines / truncate',
  );
  expect(
    paragraph.text.toPlainText(),
    text,
    reason: 'Text "$text" must render completely',
  );
}

void _expectMinTouchTarget(WidgetTester tester, Finder finder, String label) {
  final Size size = tester.getSize(finder);
  expect(
    size.width,
    greaterThanOrEqualTo(48.0),
    reason: '$label width must be >= 48 dp',
  );
  expect(
    size.height,
    greaterThanOrEqualTo(48.0),
    reason: '$label height must be >= 48 dp',
  );
}

void main() {
  group('stremioUpcomingCountdown', () {
    test(
      'returns Today for later the same local calendar day (never In 0 days)',
      () {
        final DateTime now = DateTime(2026, 12, 20, 10, 0);
        final DateTime laterToday = DateTime(2026, 12, 20, 23, 59);
        expect(
          stremioUpcomingCountdown(laterToday, now: now),
          StremioText.today,
        );
        expect(
          stremioUpcomingCountdown(laterToday, now: now),
          isNot(contains('0 days')),
        );
      },
    );

    test('returns Tomorrow for the next local calendar day even <24h away', () {
      final DateTime now = DateTime(2026, 12, 20, 23, 30);
      final DateTime tomorrow = DateTime(2026, 12, 21, 0, 30);
      expect(
        stremioUpcomingCountdown(tomorrow, now: now),
        StremioText.tomorrow,
      );
    });

    test('returns In X days for multi-day future dates', () {
      final DateTime now = DateTime(2026, 12, 20, 12, 0);
      final DateTime inThreeDays = DateTime(2026, 12, 23, 8, 0);
      expect(stremioUpcomingCountdown(inThreeDays, now: now), 'In 3 days');
    });

    test('isUpcoming detects strictly future timestamps in UTC', () {
      final DateTime now = DateTime.utc(2026, 12, 20, 12, 0);
      expect(
        isStremioEpisodeUpcoming(DateTime.utc(2026, 12, 20, 12, 1), now: now),
        isTrue,
      );
      expect(
        isStremioEpisodeUpcoming(DateTime.utc(2026, 12, 20, 12, 0), now: now),
        isFalse,
      );
      expect(isStremioEpisodeUpcoming(null, now: now), isFalse);
    });
  });

  group('stremioFormatRuntime', () {
    test('formats numeric, min/mins, and custom runtimes cleanly', () {
      expect(stremioFormatRuntime('51'), '51m');
      expect(stremioFormatRuntime('51 min'), '51m');
      expect(stremioFormatRuntime('42 mins'), '42m');
      expect(stremioFormatRuntime('1h 12m'), '1h 12m');
      expect(stremioFormatRuntime('  '), isNull);
      expect(stremioFormatRuntime(null), isNull);
    });
  });

  group('stremioBatchTargets', () {
    final DateTime now = DateTime.utc(2026, 6, 1, 12, 0);
    final List<StremioVideo> ordered = <StremioVideo>[
      const StremioVideo(
        id: 's:1:1',
        title: 'S1E1',
        season: 1,
        episode: 1,
        released: '2025-01-01T00:00:00Z',
      ),
      const StremioVideo(
        id: 's:1:2',
        title: 'S1E2',
        season: 1,
        episode: 2,
        released: '2025-01-08T00:00:00Z',
      ),
      const StremioVideo(
        id: 's:1:3',
        title: 'S1E3',
        season: 1,
        episode: 3,
        released: '2099-01-01T00:00:00Z',
      ),
      const StremioVideo(
        id: 's:2:1',
        title: 'S2E1',
        season: 2,
        episode: 1,
        released: '2025-06-01T00:00:00Z',
      ),
      const StremioVideo(
        id: 's:0:1',
        title: 'Special 1',
        season: 0,
        episode: 1,
        released: '2025-01-01T00:00:00Z',
      ),
    ];

    test(
      'scope mark watched skips unreleased episodes and already watched',
      () {
        final StremioBatchTargets targets = stremioBatchTargetsForScope(
          ordered,
          season: 1,
          watched: true,
          currentlyWatched: const <String>{'s:1:1'},
          now: now,
        );
        expect(targets.videoIds, <String>['s:1:2']);
        expect(targets.skippedUpcoming, 1);
      },
    );

    test('scope unmark targets only watched episodes in the chosen season', () {
      final StremioBatchTargets targets = stremioBatchTargetsForScope(
        ordered,
        season: 1,
        watched: false,
        currentlyWatched: const <String>{'s:1:1', 's:1:2', 's:2:1'},
        now: now,
      );
      expect(targets.videoIds, <String>['s:1:1', 's:1:2']);
      expect(targets.skippedUpcoming, 0);
    });

    test('up to here on regular season excludes Specials and futures', () {
      final List<StremioVideo> specialsFirst = <StremioVideo>[
        ordered.last,
        ...ordered.take(4),
      ];
      final StremioBatchTargets targets = stremioBatchTargetsUpTo(
        specialsFirst,
        ordered[3],
        currentlyWatched: const <String>{},
        now: now,
      );
      expect(targets.videoIds, <String>['s:1:1', 's:1:2', 's:2:1']);
      expect(targets.skippedUpcoming, 1);
    });

    test('up to here on Specials stays inside Specials', () {
      final StremioBatchTargets targets = stremioBatchTargetsUpTo(
        ordered,
        ordered.last,
        currentlyWatched: const <String>{},
        now: now,
      );
      expect(targets.videoIds, <String>['s:0:1']);
      expect(targets.skippedUpcoming, 0);
    });
  });

  group('episode layout helpers', () {
    test(
      'isStremioEpisodeWideLayout splits portrait and landscape at 600 dp',
      () {
        expect(isStremioEpisodeWideLayout(390), isFalse);
        expect(isStremioEpisodeWideLayout(599.9), isFalse);
        expect(isStremioEpisodeWideLayout(600), isTrue);
        expect(isStremioEpisodeWideLayout(850), isTrue);
        expect(isStremioEpisodeWideLayout(915), isTrue);
      },
    );

    test(
      'stremioEpisodeGridColumns matches portrait, phone landscape, tablet, desktop',
      () {
        expect(stremioEpisodeGridColumns(328), 2);
        expect(stremioEpisodeGridColumns(358), 2);
        expect(stremioEpisodeGridColumns(639), 2);
        expect(stremioEpisodeGridColumns(640), 3);
        expect(stremioEpisodeGridColumns(818), 3);
        expect(stremioEpisodeGridColumns(960), 3);
        expect(stremioEpisodeGridColumns(1019), 3);
        expect(stremioEpisodeGridColumns(1020), 4);
        expect(stremioEpisodeGridColumns(1359), 4);
        expect(stremioEpisodeGridColumns(1360), 5);
      },
    );

    test(
      'stremioEpisodeGridMainAxisExtent scales with textScale and compact',
      () {
        final double compactBase = stremioEpisodeGridMainAxisExtent(
          tileWidth: 260,
          textScale: 1.0,
          compact: true,
        );
        final double compactScaled = stremioEpisodeGridMainAxisExtent(
          tileWidth: 260,
          textScale: 1.3,
          compact: true,
        );
        final double regularBase = stremioEpisodeGridMainAxisExtent(
          tileWidth: 260,
          textScale: 1.0,
          compact: false,
        );
        expect(compactScaled, greaterThan(compactBase));
        expect(regularBase, greaterThan(compactBase));
        // Without the removed 48 dp bottom action row, compact 260 dp tile
        // stays well under thumbHeight + 120 dp at textScale 1.0.
        expect(compactBase, closeTo(260 * 9 / 16 + 18.0 + 74.0, 0.01));
        expect(regularBase, closeTo(260 * 9 / 16 + 18.0 + 94.0, 0.01));
        expect(
          stremioEpisodeGridMainAxisExtent(
            tileWidth: 260,
            textScale: 2.5,
            compact: true,
          ),
          stremioEpisodeGridMainAxisExtent(
            tileWidth: 260,
            textScale: 1.6,
            compact: true,
          ),
        );
      },
    );
  });

  group('StremioEpisodesLayoutView widget tests', () {
    final DateTime now = DateTime(2026, 12, 20, 12, 0);

    Future<StremioPrefsStore> createPrefs() async {
      final _MemStorage storage = _MemStorage();
      final StremioPrefsStore store = StremioPrefsStore(
        read: storage.read,
        write: storage.write,
      );
      await store.load();
      return store;
    }

    testWidgets(
      'portrait defaults to list (112 dp thumb), toggles to 2-col grid, persists independently',
      (WidgetTester tester) async {
        const Size portrait = Size(390, 844);
        tester.view.physicalSize = portrait;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final StremioPrefsStore prefs = await createPrefs();
        await tester.pumpWidget(
          _wrapViewport(
            size: portrait,
            child: StremioEpisodesLayoutView(
              item: _seriesItem,
              videos: _sampleEpisodes(),
              now: now,
              prefs: prefs,
              watchedVideoIds: const <String>{'tt999:3:1'},
              activeResumeVideoId: 'tt999:3:2',
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(StremioEpisodeListCard), findsWidgets);
        expect(find.byType(StremioEpisodeGridCard), findsNothing);
        expect(find.byTooltip(StremioText.switchToGridView), findsOneWidget);

        final StremioEpisodeListCard firstListCard = tester.widget(
          find.byType(StremioEpisodeListCard).first,
        );
        expect(firstListCard.wide, isFalse);
        final Size thumbSize = tester.getSize(
          find.byType(StremioEpisodeThumbnail).first,
        );
        expect(thumbSize.width, 112);

        // Toggle to grid in portrait.
        await tester.tap(find.byTooltip(StremioText.switchToGridView));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(prefs.episodeLayoutPortrait, StremioEpisodeLayoutMode.grid);
        expect(prefs.episodeLayoutLandscape, StremioEpisodeLayoutMode.grid);
        expect(find.byType(StremioEpisodeGridCard), findsWidgets);
        expect(find.byTooltip(StremioText.switchToListView), findsOneWidget);

        final SliverGrid grid = tester.widget<SliverGrid>(
          find.byType(SliverGrid),
        );
        final SliverGridDelegateWithFixedCrossAxisCount delegate =
            grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
        expect(delegate.crossAxisCount, 2);
      },
    );

    testWidgets(
      'landscape phone (850x390 and 915x412) defaults to 3-col grid and toggles to wide list (152 dp thumb)',
      (WidgetTester tester) async {
        for (final Size landscape in const <Size>[
          Size(850, 390),
          Size(915, 412),
        ]) {
          tester.view.physicalSize = landscape;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final StremioPrefsStore prefs = await createPrefs();
          await tester.pumpWidget(
            _wrapViewport(
              size: landscape,
              child: StremioEpisodesLayoutView(
                item: _seriesItem,
                videos: _sampleEpisodes(),
                now: now,
                prefs: prefs,
                watchedVideoIds: const <String>{'tt999:3:1'},
                activeResumeVideoId: 'tt999:3:2',
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.byType(StremioEpisodeGridCard), findsWidgets);
          final SliverGrid grid = tester.widget<SliverGrid>(
            find.byType(SliverGrid),
          );
          final SliverGridDelegateWithFixedCrossAxisCount delegate =
              grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
          expect(delegate.crossAxisCount, 3);

          // Phone landscape 3-col tiles are wide enough (>= 210 dp) to use
          // regular density with up to 2 lines of overview and no empty footer.
          final StremioEpisodeGridCard firstGridCard = tester.widget(
            find.byType(StremioEpisodeGridCard).first,
          );
          expect(firstGridCard.compact, isFalse);

          // Card height fits within phone landscape viewport cleanly.
          expect(delegate.mainAxisExtent, lessThan(landscape.height));
          final Rect firstCardRect = tester.getRect(
            find.byType(StremioEpisodeGridCard).first,
          );
          expect(firstCardRect.bottom, lessThanOrEqualTo(landscape.height));

          // Switch landscape to list without touching portrait preference.
          await tester.tap(find.byTooltip(StremioText.switchToListView));
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(prefs.episodeLayoutLandscape, StremioEpisodeLayoutMode.list);
          expect(prefs.episodeLayoutPortrait, StremioEpisodeLayoutMode.list);
          expect(find.byType(StremioEpisodeListCard), findsWidgets);
          final StremioEpisodeListCard card = tester.widget(
            find.byType(StremioEpisodeListCard).first,
          );
          expect(card.wide, isTrue);
          final Size wideThumb = tester.getSize(
            find.byType(StremioEpisodeThumbnail).first,
          );
          expect(wideThumb.width, 152);
        }
      },
    );

    testWidgets(
      'Watched, Today, Tomorrow, and In 24 days never truncate across modes and text scales',
      (WidgetTester tester) async {
        final List<({Size size, StremioEpisodeLayoutMode mode, double scale})>
        cases = <({Size size, StremioEpisodeLayoutMode mode, double scale})>[
          (
            size: const Size(390, 844),
            mode: StremioEpisodeLayoutMode.list,
            scale: 1.0,
          ),
          (
            size: const Size(390, 844),
            mode: StremioEpisodeLayoutMode.list,
            scale: 1.3,
          ),
          (
            size: const Size(360, 800),
            mode: StremioEpisodeLayoutMode.grid,
            scale: 1.0,
          ),
          (
            size: const Size(360, 800),
            mode: StremioEpisodeLayoutMode.grid,
            scale: 1.3,
          ),
          (
            size: const Size(850, 390),
            mode: StremioEpisodeLayoutMode.grid,
            scale: 1.0,
          ),
          (
            size: const Size(850, 390),
            mode: StremioEpisodeLayoutMode.grid,
            scale: 1.3,
          ),
          (
            size: const Size(850, 390),
            mode: StremioEpisodeLayoutMode.list,
            scale: 1.0,
          ),
          (
            size: const Size(850, 390),
            mode: StremioEpisodeLayoutMode.list,
            scale: 1.3,
          ),
        ];

        for (final ({Size size, StremioEpisodeLayoutMode mode, double scale}) c
            in cases) {
          tester.view.physicalSize = c.size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final StremioPrefsStore prefs = await createPrefs();
          final bool isLandscape = isStremioEpisodeWideLayout(c.size.width);
          await prefs.setEpisodeLayout(isLandscape: isLandscape, mode: c.mode);

          await tester.pumpWidget(
            _wrapViewport(
              size: c.size,
              textScale: c.scale,
              child: StremioEpisodesLayoutView(
                key: ValueKey<String>('${c.size}_${c.mode}_${c.scale}'),
                item: _seriesItem,
                videos: _sampleEpisodes(),
                now: now,
                prefs: prefs,
                watchedVideoIds: const <String>{'tt999:3:1'},
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(
            tester.takeException(),
            isNull,
            reason: 'Overflow in ${c.size} ${c.mode} scale=${c.scale}',
          );

          // Scroll slowly through the sliver to verify every status label builds cleanly.
          for (final String label in const <String>[
            'Watched',
            'Today',
            'Tomorrow',
            'In 24 days',
          ]) {
            await tester.scrollUntilVisible(
              find.text(label),
              120,
              scrollable: find.byType(Scrollable).first,
            );
            await tester.pumpAndSettle();
            expect(
              tester.takeException(),
              isNull,
              reason: 'Overflow reaching "$label" in ${c.size} ${c.mode}',
            );
            _expectTextNotTruncated(tester, label);
          }
        }
      },
    );

    testWidgets('movie (single video) hides season bar and layout toggle', (
      WidgetTester tester,
    ) async {
      const Size portrait = Size(390, 844);
      tester.view.physicalSize = portrait;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapViewport(
          size: portrait,
          child: StremioEpisodesLayoutView(
            item: const MediaItem(id: 'tt1', type: 'movie', name: 'A Movie'),
            videos: const <StremioVideo>[
              StremioVideo(id: 'tt1', title: 'A Movie'),
            ],
            now: now,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(StremioSeasonSummaryBar), findsNothing);
      expect(find.byTooltip(StremioText.switchToGridView), findsNothing);
      expect(find.byTooltip(StremioText.switchToListView), findsNothing);
    });

    testWidgets(
      'season bar touch targets are >= 48x48 dp and episode cards have no icon buttons',
      (WidgetTester tester) async {
        const Size portrait = Size(390, 844);
        tester.view.physicalSize = portrait;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final StremioPrefsStore prefs = await createPrefs();
        await tester.pumpWidget(
          _wrapViewport(
            size: portrait,
            child: StremioEpisodesLayoutView(
              item: _seriesItem,
              videos: _sampleEpisodes().take(2).toList(),
              now: now,
              prefs: prefs,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final Finder toggleFinder = find.ancestor(
          of: find.byTooltip(StremioText.switchToGridView),
          matching: find.byType(SizedBox),
        );
        _expectMinTouchTarget(tester, toggleFinder.first, 'layout toggle');

        final Finder seasonMoreFinder = find.descendant(
          of: find.byType(StremioSeasonSummaryBar),
          matching: find.byTooltip(StremioText.moreActions),
        );
        _expectMinTouchTarget(
          tester,
          find
              .ancestor(of: seasonMoreFinder, matching: find.byType(SizedBox))
              .first,
          'season menu button',
        );

        // No ○/✓ or ⋯ buttons inside list episode cards.
        expect(
          find.descendant(
            of: find.byType(StremioEpisodeListCard),
            matching: find.byType(FushiIconButton),
          ),
          findsNothing,
        );

        // Toggle to grid and confirm no ○/✓ or ⋯ buttons inside grid cards.
        await tester.tap(find.byTooltip(StremioText.switchToGridView));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(StremioEpisodeGridCard),
            matching: find.byType(FushiIconButton),
          ),
          findsNothing,
        );
      },
    );

    testWidgets(
      'StremioWatchedBadge renders only on watched episodes in both list and grid',
      (WidgetTester tester) async {
        final List<({Size size, StremioEpisodeLayoutMode mode})> modes =
            <({Size size, StremioEpisodeLayoutMode mode})>[
              (size: const Size(390, 844), mode: StremioEpisodeLayoutMode.list),
              (size: const Size(850, 390), mode: StremioEpisodeLayoutMode.grid),
            ];
        for (final ({Size size, StremioEpisodeLayoutMode mode}) entry
            in modes) {
          tester.view.physicalSize = entry.size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final StremioPrefsStore prefs = await createPrefs();
          await prefs.setEpisodeLayout(
            isLandscape: isStremioEpisodeWideLayout(entry.size.width),
            mode: entry.mode,
          );
          await tester.pumpWidget(
            _wrapViewport(
              size: entry.size,
              child: StremioEpisodesLayoutView(
                key: ValueKey<String>('badge_${entry.mode}'),
                item: _seriesItem,
                videos: _sampleEpisodes().take(4).toList(),
                now: now,
                prefs: prefs,
                watchedVideoIds: const <String>{'tt999:3:1'},
                activeResumeVideoId: 'tt999:3:2',
                progressFractionFor: (String id) =>
                    id == 'tt999:3:2' ? 0.45 : null,
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Exactly one watched badge (for ep 1); none on resume, unwatched, or upcoming.
          expect(find.byType(StremioWatchedBadge), findsOneWidget);
          final Finder watchedCard = entry.mode == StremioEpisodeLayoutMode.grid
              ? find.byType(StremioEpisodeGridCard).first
              : find.byType(StremioEpisodeListCard).first;
          expect(
            find.descendant(
              of: watchedCard,
              matching: find.byType(StremioWatchedBadge),
            ),
            findsOneWidget,
          );
          for (final String otherTitle in const <String>[
            'Active Resume Episode',
            'Airing Today',
          ]) {
            final Finder otherCard = find.ancestor(
              of: find.text(otherTitle),
              matching: find.byType(
                entry.mode == StremioEpisodeLayoutMode.grid
                    ? StremioEpisodeGridCard
                    : StremioEpisodeListCard,
              ),
            );
            if (otherCard.evaluate().isNotEmpty) {
              expect(
                find.descendant(
                  of: otherCard,
                  matching: find.byType(StremioWatchedBadge),
                ),
                findsNothing,
                reason: '$otherTitle must not display a watched badge',
              );
            }
          }
        }
      },
    );

    testWidgets(
      'long press and right-click open episode menu for watched, normal, and upcoming cards',
      (WidgetTester tester) async {
        final List<StremioVideo> episodes = <StremioVideo>[
          _sampleEpisodes()[0], // watched
          _sampleEpisodes()[1], // normal / resume
          _sampleEpisodes()[2], // upcoming (Today)
        ];
        final List<({Size size, StremioEpisodeLayoutMode mode})> modes =
            <({Size size, StremioEpisodeLayoutMode mode})>[
              (size: const Size(390, 844), mode: StremioEpisodeLayoutMode.list),
              (size: const Size(850, 390), mode: StremioEpisodeLayoutMode.grid),
            ];

        for (final ({Size size, StremioEpisodeLayoutMode mode}) entry
            in modes) {
          tester.view.physicalSize = entry.size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final StremioPrefsStore prefs = await createPrefs();
          await prefs.setEpisodeLayout(
            isLandscape: isStremioEpisodeWideLayout(entry.size.width),
            mode: entry.mode,
          );
          final List<({String id, Offset? pos})> calls =
              <({String id, Offset? pos})>[];

          await tester.pumpWidget(
            _wrapViewport(
              size: entry.size,
              child: StremioEpisodesLayoutView(
                key: ValueKey<String>('menu_${entry.mode}'),
                item: _seriesItem,
                videos: episodes,
                now: now,
                prefs: prefs,
                watchedVideoIds: const <String>{'tt999:3:1'},
                activeResumeVideoId: 'tt999:3:2',
                onOpenEpisodeMenu:
                    (
                      BuildContext cardContext,
                      StremioVideo video, {
                      Offset? globalPosition,
                    }) => calls.add((id: video.id, pos: globalPosition)),
              ),
            ),
          );
          await tester.pumpAndSettle();

          for (final StremioVideo ep in episodes) {
            calls.clear();
            final Finder target = find.text(ep.title);
            await tester.ensureVisible(target);
            await tester.pumpAndSettle();

            await tester.longPress(target);
            await tester.pumpAndSettle();
            expect(
              calls,
              hasLength(1),
              reason: 'longPress failed for ${ep.id} in ${entry.mode}',
            );
            expect(calls.single.id, ep.id);
            expect(calls.single.pos, isNull);

            calls.clear();
            await tester.tap(target, buttons: kSecondaryMouseButton);
            await tester.pumpAndSettle();
            expect(
              calls,
              hasLength(1),
              reason: 'right-click failed for ${ep.id} in ${entry.mode}',
            );
            expect(calls.single.id, ep.id);
            expect(calls.single.pos, isNotNull);
          }
        }
      },
    );

    testWidgets(
      'renders cleanly across Material/M3E, Cupertino/Glass, and Pure Black OLED themes',
      (WidgetTester tester) async {
        final List<({String name, ThemeData theme})>
        themes = <({String name, ThemeData theme})>[
          (name: 'Material/M3E', theme: ThemeData.light(useMaterial3: true)),
          (
            name: 'Cupertino/Glass',
            theme: ThemeData.dark(useMaterial3: true).copyWith(
              extensions: const <ThemeExtension<dynamic>>[
                FushiDesignSystemTheme(FushiDesignSystem.cupertino),
                FushiGlassTheme(FushiGlassMaterial.minimal, glassDesign: true),
              ],
            ),
          ),
          (
            name: 'Pure Black OLED',
            theme: ThemeData.from(
              useMaterial3: true,
              colorScheme: const ColorScheme.dark(
                surface: Colors.black,
                surfaceContainerHigh: Color(0xFF141414),
              ),
            ),
          ),
        ];

        final List<({Size size, StremioEpisodeLayoutMode mode})> modes =
            <({Size size, StremioEpisodeLayoutMode mode})>[
              (size: const Size(850, 390), mode: StremioEpisodeLayoutMode.grid),
              (size: const Size(390, 844), mode: StremioEpisodeLayoutMode.list),
            ];

        for (final ({String name, ThemeData theme}) entry in themes) {
          for (final ({Size size, StremioEpisodeLayoutMode mode}) m in modes) {
            tester.view.physicalSize = m.size;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.reset);

            final StremioPrefsStore prefs = await createPrefs();
            await prefs.setEpisodeLayout(
              isLandscape: isStremioEpisodeWideLayout(m.size.width),
              mode: m.mode,
            );
            await tester.pumpWidget(
              _wrapViewport(
                size: m.size,
                theme: entry.theme,
                child: StremioEpisodesLayoutView(
                  key: ValueKey<String>('${entry.name}_${m.mode}'),
                  item: _seriesItem,
                  videos: _sampleEpisodes().take(3).toList(),
                  now: now,
                  prefs: prefs,
                  watchedVideoIds: const <String>{'tt999:3:1'},
                  activeResumeVideoId: 'tt999:3:2',
                  progressFractionFor: (String id) =>
                      id == 'tt999:3:2' ? 0.45 : null,
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(
              tester.takeException(),
              isNull,
              reason: 'Theme ${entry.name} ${m.mode} threw an exception',
            );
            expect(
              find.byType(
                m.mode == StremioEpisodeLayoutMode.grid
                    ? StremioEpisodeGridCard
                    : StremioEpisodeListCard,
              ),
              findsNWidgets(3),
            );
            expect(find.byType(StremioWatchedBadge), findsOneWidget);
          }
        }
      },
    );
  });
}

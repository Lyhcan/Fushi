import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/anki/source_review_navigation.dart';
import 'package:fushi/src/media/collections/book_continue.dart'
    show mergeMangaChapterReadRecency;
import 'package:fushi/src/media/media_item.dart';
import 'package:fushi/src/media/privacy/media_visibility.dart';
import 'package:fushi/src/media/sources/manga_fushi_source.dart';
import 'package:fushi/src/media/sources/reader_fushi_source.dart';
import 'package:fushi/src/models/home_tab.dart';
import 'package:fushi/src/models/module_id.dart';
import 'package:fushi/src/models/subtab_domain.dart';
import 'package:fushi/src/pages/implementations/browse_page.dart'
    show BrowseTab;
import 'package:fushi/src/platform/app_deep_link.dart';
import 'package:fushi/src/platform/app_deep_link_actions.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xml/xml.dart';

void main() {
  const ModuleVisibility allModules = ModuleVisibility(<ModuleId>{
    ModuleId.home,
    ModuleId.books,
    ModuleId.manga,
    ModuleId.video,
    ModuleId.music,
    ModuleId.browse,
    ModuleId.web,
    ModuleId.lookup,
    ModuleId.srs,
  });

  group('AppDeepLink.tryParse allowlist', () {
    test('parses all supported routes for both fushi and fushi-bench', () {
      final Map<String, AppDeepLink> cases = <String, AppDeepLink>{
        'home': const AppDeepLinkTab(HomeTab.home, module: ModuleId.home),
        'stremio': const AppDeepLinkTab(
          HomeTab.video,
          module: ModuleId.video,
          subtabDomain: SubtabDomain.video,
          subtabToken: kSubtabGroupStremio,
        ),
        'videos': const AppDeepLinkTab(HomeTab.video, module: ModuleId.video),
        'video': const AppDeepLinkTab(HomeTab.video, module: ModuleId.video),
        'video/library': const AppDeepLinkTab(
          HomeTab.video,
          module: ModuleId.video,
          subtabDomain: SubtabDomain.video,
          subtabToken: kSubtabGroupLibrary,
        ),
        'video/stremio': const AppDeepLinkTab(
          HomeTab.video,
          module: ModuleId.video,
          subtabDomain: SubtabDomain.video,
          subtabToken: kSubtabGroupStremio,
        ),
        'video/online': const AppDeepLinkTab(
          HomeTab.video,
          module: ModuleId.video,
          subtabDomain: SubtabDomain.video,
          subtabToken: kSubtabGroupOnline,
        ),
        'video/last': const AppDeepLinkResume(AppDeepLinkResumeKind.video),
        'videos/last': const AppDeepLinkResume(AppDeepLinkResumeKind.video),
        'books': const AppDeepLinkTab(HomeTab.books, module: ModuleId.books),
        'books/library': const AppDeepLinkTab(
          HomeTab.books,
          module: ModuleId.books,
          subtabDomain: SubtabDomain.books,
          subtabToken: kSubtabGroupLibrary,
        ),
        'books/online': const AppDeepLinkTab(
          HomeTab.books,
          module: ModuleId.books,
          subtabDomain: SubtabDomain.books,
          subtabToken: kSubtabGroupOnline,
        ),
        'books/last': const AppDeepLinkResume(AppDeepLinkResumeKind.book),
        'reader/last': const AppDeepLinkResume(AppDeepLinkResumeKind.book),
        'manga': const AppDeepLinkTab(HomeTab.manga, module: ModuleId.manga),
        'manga/library': const AppDeepLinkTab(
          HomeTab.manga,
          module: ModuleId.manga,
          subtabDomain: SubtabDomain.manga,
          subtabToken: kSubtabGroupLibrary,
        ),
        'manga/online': const AppDeepLinkTab(
          HomeTab.manga,
          module: ModuleId.manga,
          subtabDomain: SubtabDomain.manga,
          subtabToken: kSubtabGroupOnline,
        ),
        'manga/last': const AppDeepLinkResume(AppDeepLinkResumeKind.manga),
        'music': const AppDeepLinkTab(HomeTab.music, module: ModuleId.music),
        'music/library': const AppDeepLinkTab(
          HomeTab.music,
          module: ModuleId.music,
          subtabDomain: SubtabDomain.music,
          subtabToken: kSubtabGroupLibrary,
        ),
        'music/online': const AppDeepLinkTab(
          HomeTab.music,
          module: ModuleId.music,
          subtabDomain: SubtabDomain.music,
          subtabToken: kSubtabGroupOnline,
        ),
        'browse': const AppDeepLinkTab(HomeTab.browse, module: ModuleId.browse),
        'browse/discover': const AppDeepLinkTab(
          HomeTab.browse,
          module: ModuleId.browse,
          browseTab: BrowseTab.discover,
        ),
        'browse/sources': const AppDeepLinkTab(
          HomeTab.browse,
          module: ModuleId.browse,
          browseTab: BrowseTab.sources,
        ),
        'browse/downloads': const AppDeepLinkTab(
          HomeTab.browse,
          module: ModuleId.browse,
          browseTab: BrowseTab.downloads,
        ),
        'browser': const AppDeepLinkTab(
          HomeTab.web,
          module: ModuleId.web,
          subtabDomain: SubtabDomain.web,
          subtabToken: kSubtabWebBrowse,
        ),
        'web': const AppDeepLinkTab(
          HomeTab.web,
          module: ModuleId.web,
          subtabDomain: SubtabDomain.web,
          subtabToken: kSubtabWebBrowse,
        ),
        'dictionaries': const AppDeepLinkTab(
          HomeTab.dictionaries,
          module: ModuleId.lookup,
          focusLookupSearch: true,
        ),
        'dict': const AppDeepLinkTab(
          HomeTab.dictionaries,
          module: ModuleId.lookup,
          focusLookupSearch: true,
        ),
        'review': const AppDeepLinkTab(HomeTab.srs, module: ModuleId.srs),
        'srs': const AppDeepLinkTab(HomeTab.srs, module: ModuleId.srs),
        'settings': const AppDeepLinkTab(HomeTab.settings),
      };

      for (final String scheme in <String>['fushi', 'fushi-bench']) {
        cases.forEach((String route, AppDeepLink expected) {
          expect(
            AppDeepLink.tryParse('$scheme://$route'),
            expected,
            reason: '$scheme://$route',
          );
        });
      }
      expect(AppDeepLink.tryParse('FUSHI-BENCH://STREMIO/'), cases['stremio']);
    });

    test('rejects invalid, reserved, and malformed URIs without throwing', () {
      for (final String? bad in <String?>[
        null,
        '',
        '   ',
        'https://stremio',
        'fushi://lookup?word=cat',
        'fushi://youtube',
        'fushi://unknown',
        'fushi://books/%ZZ',
        'fushi://books/a/b',
        'fushi://reader',
        'fushi://hack/../../etc/passwd',
        'fushi://settings/extra',
        'fushi://home/extra',
      ]) {
        expect(
          AppDeepLink.tryParse(bad),
          isNull,
          reason: 'should reject: $bad',
        );
      }
    });
  });

  group('pickLastVideoCandidate', () {
    test('picks whichever source has the strictly newer timestamp', () {
      expect(
        pickLastVideoCandidate(localRecentMs: null, stremioUpdatedMs: null),
        LastVideoWinner.none,
      );
      expect(
        pickLastVideoCandidate(localRecentMs: 100, stremioUpdatedMs: null),
        LastVideoWinner.local,
      );
      expect(
        pickLastVideoCandidate(localRecentMs: null, stremioUpdatedMs: 100),
        LastVideoWinner.stremio,
      );
      expect(
        pickLastVideoCandidate(localRecentMs: 100, stremioUpdatedMs: 250),
        LastVideoWinner.stremio,
      );
      expect(
        pickLastVideoCandidate(localRecentMs: 300, stremioUpdatedMs: 250),
        LastVideoWinner.local,
      );
      expect(
        pickLastVideoCandidate(localRecentMs: 200, stremioUpdatedMs: 200),
        LastVideoWinner.local,
      );
    });
  });

  group('AppDeepLinkQueue & runAppDeepLink', () {
    testWidgets('cold start queues and coalesces to the latest link', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: Text('home'))),
      );
      final List<AppDeepLink> ran = <AppDeepLink>[];
      final AppDeepLinkQueue queue = AppDeepLinkQueue(
        isActive: () => true,
        run: (AppDeepLink link) async => ran.add(link),
      );
      const AppDeepLink first = AppDeepLinkTab(HomeTab.books);
      const AppDeepLink second = AppDeepLinkTab(HomeTab.video);

      queue.enqueue(first, ready: false);
      queue.enqueue(second, ready: false);
      await tester.pump();
      expect(ran, isEmpty);

      queue.schedule();
      queue.schedule();
      await tester.pump();
      expect(ran, <AppDeepLink>[second]);
      expect(queue.pending, isNull);
    });

    testWidgets('stremio falls back to Video library when gated off', (
      WidgetTester tester,
    ) async {
      final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          home: const Scaffold(body: Text('home')),
        ),
      );
      final List<(SubtabDomain, String)> subtabs = <(SubtabDomain, String)>[];
      final List<HomeTab> tabs = <HomeTab>[];

      await runAppDeepLink(
        const AppDeepLinkTab(
          HomeTab.video,
          module: ModuleId.video,
          subtabDomain: SubtabDomain.video,
          subtabToken: kSubtabGroupStremio,
        ),
        visibility: allModules,
        onboardingCompleted: true,
        stremioAvailable: false,
        navigator: navKey.currentState,
        selectHomeTab: tabs.add,
        selectSubtab: (SubtabDomain d, String t) => subtabs.add((d, t)),
        selectBrowseTab: (_) {},
        focusDictionarySearch: () {},
        resolveResume: (_) async => null,
        media: ExternalMediaNavigation.forTesting(),
      );
      await tester.pumpAndSettle();

      expect(subtabs, <(SubtabDomain, String)>[
        (SubtabDomain.video, kSubtabGroupLibrary),
      ]);
      expect(tabs, <HomeTab>[HomeTab.video]);
    });

    testWidgets('disabled module is a no-op and does not unwind active media', (
      WidgetTester tester,
    ) async {
      final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          home: const Scaffold(body: Text('home')),
        ),
      );
      navKey.currentState!.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('reader')),
        ),
      );
      await tester.pumpAndSettle();

      final List<HomeTab> tabs = <HomeTab>[];
      await runAppDeepLink(
        const AppDeepLinkTab(HomeTab.manga, module: ModuleId.manga),
        visibility: const ModuleVisibility(<ModuleId>{ModuleId.books}),
        onboardingCompleted: true,
        stremioAvailable: true,
        navigator: navKey.currentState,
        selectHomeTab: tabs.add,
        selectSubtab: (_, __) {},
        selectBrowseTab: (_) {},
        focusDictionarySearch: () {},
        resolveResume: (_) async => null,
        media: ExternalMediaNavigation.forTesting(),
      );
      await tester.pumpAndSettle();

      expect(tabs, isEmpty);
      expect(find.text('reader'), findsOneWidget);
    });

    testWidgets('resume link is idempotent when exact target is already open', (
      WidgetTester tester,
    ) async {
      final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          home: const Scaffold(body: Text('home')),
        ),
      );
      navKey.currentState!.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('player')),
        ),
      );
      await tester.pumpAndSettle();

      int opens = 0;
      final List<HomeTab> tabs = <HomeTab>[];
      await runAppDeepLink(
        const AppDeepLinkResume(AppDeepLinkResumeKind.video),
        visibility: allModules,
        onboardingCompleted: true,
        stremioAvailable: true,
        navigator: navKey.currentState,
        selectHomeTab: tabs.add,
        selectSubtab: (_, __) {},
        selectBrowseTab: (_) {},
        focusDictionarySearch: () {},
        resolveResume: (_) async => ResolvedResumeTarget(
          isAlreadyOpen: true,
          open: () async => opens++,
        ),
        media: ExternalMediaNavigation.forTesting(),
      );
      await tester.pumpAndSettle();

      expect(opens, 0);
      expect(tabs, isEmpty);
      expect(find.text('player'), findsOneWidget);
    });

    testWidgets('resume link falls back cleanly to library when empty', (
      WidgetTester tester,
    ) async {
      final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          home: const Scaffold(body: Text('home')),
        ),
      );
      final List<(SubtabDomain, String)> subtabs = <(SubtabDomain, String)>[];
      final List<HomeTab> tabs = <HomeTab>[];

      await runAppDeepLink(
        const AppDeepLinkResume(AppDeepLinkResumeKind.book),
        visibility: allModules,
        onboardingCompleted: true,
        stremioAvailable: true,
        navigator: navKey.currentState,
        selectHomeTab: tabs.add,
        selectSubtab: (SubtabDomain d, String t) => subtabs.add((d, t)),
        selectBrowseTab: (_) {},
        focusDictionarySearch: () {},
        resolveResume: (_) async => null,
        media: ExternalMediaNavigation.forTesting(),
      );
      await tester.pumpAndSettle();

      expect(subtabs, <(SubtabDomain, String)>[
        (SubtabDomain.books, kSubtabGroupLibrary),
      ]);
      expect(tabs, <HomeTab>[HomeTab.books]);
    });

    testWidgets('resume link unwinds active reader before opening new video', (
      WidgetTester tester,
    ) async {
      final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();
      final ExternalMediaNavigation media =
          ExternalMediaNavigation.forTesting();
      final List<String> events = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          home: const Scaffold(body: Text('home')),
        ),
      );
      final Route<void> readerRoute = MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('reader')),
      );
      navKey.currentState!.push<void>(readerRoute);
      await tester.pumpAndSettle();

      final Object owner = Object();
      media.register(owner, () async {
        events.add('close-reader');
        navKey.currentState!.pop();
        return true;
      }, ownsRoute: (Route<dynamic> route) => identical(route, readerRoute));

      await runAppDeepLink(
        const AppDeepLinkResume(AppDeepLinkResumeKind.video),
        visibility: allModules,
        onboardingCompleted: true,
        stremioAvailable: true,
        navigator: navKey.currentState,
        selectHomeTab: (HomeTab t) => events.add('tab:${t.name}'),
        selectSubtab: (SubtabDomain d, String s) =>
            events.add('subtab:${d.name}/$s'),
        selectBrowseTab: (_) {},
        focusDictionarySearch: () {},
        resolveResume: (_) async => ResolvedResumeTarget(
          isAlreadyOpen: false,
          fallbackSubtabToken: kSubtabGroupStremio,
          open: () async => events.add('open-video'),
        ),
        media: media,
      );
      await tester.pumpAndSettle();

      expect(events, <String>[
        'subtab:video/stremio',
        'tab:video',
        'close-reader',
        'open-video',
      ]);
      expect(find.text('reader'), findsNothing);
    });

    testWidgets(
      'prepareForeground runs before tab switch and always releases on finish, error, or failed unwind',
      (WidgetTester tester) async {
        final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();
        final ExternalMediaNavigation media =
            ExternalMediaNavigation.forTesting();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: Text('home')),
          ),
        );

        // 1) Normal open: acquired before subtab/tab, held until open completes.
        final List<String> trace = <String>[];
        final Completer<void> openGate = Completer<void>();
        int releases = 0;
        final Future<void> runNormal = runAppDeepLink(
          const AppDeepLinkResume(AppDeepLinkResumeKind.video),
          visibility: allModules,
          onboardingCompleted: true,
          stremioAvailable: true,
          navigator: navKey.currentState,
          selectHomeTab: (HomeTab t) => trace.add('tab:${t.name}'),
          selectSubtab: (SubtabDomain d, String s) =>
              trace.add('subtab:${d.name}/$s'),
          selectBrowseTab: (_) {},
          focusDictionarySearch: () {},
          resolveResume: (_) async => ResolvedResumeTarget(
            isAlreadyOpen: false,
            fallbackSubtabToken: kSubtabGroupStremio,
            prepareForeground: () {
              trace.add('fg:begin');
              return () {
                releases++;
                trace.add('fg:end');
              };
            },
            open: () async {
              trace.add('open:start');
              await openGate.future;
              trace.add('open:end');
            },
          ),
          media: media,
        );
        await tester.pump();
        expect(trace, <String>[
          'fg:begin',
          'subtab:video/stremio',
          'tab:video',
          'open:start',
        ]);
        expect(releases, 0);
        openGate.complete();
        await runNormal;
        expect(releases, 1);
        expect(trace.last, 'fg:end');

        // 2) open() throws: guard still releases cleanly.
        int errReleases = 0;
        await expectLater(
          runAppDeepLink(
            const AppDeepLinkResume(AppDeepLinkResumeKind.video),
            visibility: allModules,
            onboardingCompleted: true,
            stremioAvailable: true,
            navigator: navKey.currentState,
            selectHomeTab: (_) {},
            selectSubtab: (_, __) {},
            selectBrowseTab: (_) {},
            focusDictionarySearch: () {},
            resolveResume: (_) async => ResolvedResumeTarget(
              isAlreadyOpen: false,
              fallbackSubtabToken: kSubtabGroupStremio,
              prepareForeground: () =>
                  () => errReleases++,
              open: () async => throw StateError('open failed'),
            ),
            media: media,
          ),
          throwsStateError,
        );
        expect(errReleases, 1);

        // 3) Unwind aborted: open() skipped and guard still releases.
        final Route<void> blockingRoute = MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('blocking')),
        );
        navKey.currentState!.push<void>(blockingRoute);
        await tester.pumpAndSettle();
        final Object owner = Object();
        media.register(
          owner,
          () async => false,
          ownsRoute: (Route<dynamic> r) => identical(r, blockingRoute),
        );
        int abortReleases = 0;
        int abortOpens = 0;
        await runAppDeepLink(
          const AppDeepLinkResume(AppDeepLinkResumeKind.video),
          visibility: allModules,
          onboardingCompleted: true,
          stremioAvailable: true,
          navigator: navKey.currentState,
          selectHomeTab: (_) {},
          selectSubtab: (_, __) {},
          selectBrowseTab: (_) {},
          focusDictionarySearch: () {},
          resolveResume: (_) async => ResolvedResumeTarget(
            isAlreadyOpen: false,
            fallbackSubtabToken: kSubtabGroupStremio,
            prepareForeground: () =>
                () => abortReleases++,
            open: () async => abortOpens++,
          ),
          media: media,
        );
        await tester.pumpAndSettle();
        expect(abortOpens, 0);
        expect(abortReleases, 1);
      },
    );

    testWidgets(
      'rapid double video/last trigger opens once and does not block subsequent tab links',
      (WidgetTester tester) async {
        final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();
        final ExternalMediaNavigation media =
            ExternalMediaNavigation.forTesting();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: Text('home')),
          ),
        );

        bool detailOpen = false;
        int opens = 0;
        final Completer<void> closeDetail = Completer<void>();
        final List<HomeTab> tabs = <HomeTab>[];

        Future<ResolvedResumeTarget?> resolve(AppDeepLinkResumeKind _) async {
          return ResolvedResumeTarget(
            isAlreadyOpen: detailOpen,
            fallbackSubtabToken: kSubtabGroupStremio,
            open: () async {
              detailOpen = true;
              opens++;
              try {
                await closeDetail.future;
              } finally {
                detailOpen = false;
              }
            },
          );
        }

        final Future<void> first = runAppDeepLink(
          const AppDeepLinkResume(AppDeepLinkResumeKind.video),
          visibility: allModules,
          onboardingCompleted: true,
          stremioAvailable: true,
          navigator: navKey.currentState,
          selectHomeTab: tabs.add,
          selectSubtab: (_, __) {},
          selectBrowseTab: (_) {},
          focusDictionarySearch: () {},
          resolveResume: resolve,
          media: media,
        );
        final Future<void> second = runAppDeepLink(
          const AppDeepLinkResume(AppDeepLinkResumeKind.video),
          visibility: allModules,
          onboardingCompleted: true,
          stremioAvailable: true,
          navigator: navKey.currentState,
          selectHomeTab: tabs.add,
          selectSubtab: (_, __) {},
          selectBrowseTab: (_) {},
          focusDictionarySearch: () {},
          resolveResume: resolve,
          media: media,
        );
        await tester.pump();
        await second;
        expect(opens, 1);

        // Unrelated tab deep link must not hang while the first open() Future
        // awaits route pop.
        await runAppDeepLink(
          const AppDeepLinkTab(HomeTab.settings),
          visibility: allModules,
          onboardingCompleted: true,
          stremioAvailable: true,
          navigator: navKey.currentState,
          selectHomeTab: tabs.add,
          selectSubtab: (_, __) {},
          selectBrowseTab: (_) {},
          focusDictionarySearch: () {},
          resolveResume: resolve,
          media: media,
        );
        expect(tabs, <HomeTab>[HomeTab.video, HomeTab.settings]);

        closeDetail.complete();
        await first;
      },
    );
  });

  group('Direct-DB cold-start reader/last & manga/last selection', () {
    MediaItem makeItem({
      required String id,
      required String source,
      int position = 0,
      int duration = 100,
    }) => MediaItem(
      mediaIdentifier: id,
      title: id,
      mediaTypeIdentifier: 'book',
      mediaSourceIdentifier: source,
      position: position,
      duration: duration,
      canDelete: true,
      canEdit: true,
    );

    test(
      'separates books vs manga, uses manga chapter readAt recency, skips completed and locked items',
      () {
        final String oldBookId = ReaderFushiSource.mediaIdentifierFor(
          'book_old',
        );
        final String newBookId = ReaderFushiSource.mediaIdentifierFor(
          'book_new',
        );
        final String doneBookId = ReaderFushiSource.mediaIdentifierFor(
          'book_done',
        );
        final String mangaPosId = ReaderFushiSource.mediaIdentifierFor(
          'manga_pos',
        );
        final String mangaChapId = ReaderFushiSource.mediaIdentifierFor(
          'manga_chap',
        );

        final List<MediaItem> items = <MediaItem>[
          makeItem(
            id: oldBookId,
            source: kReaderSourcePersistedKey,
            position: 10,
          ),
          makeItem(
            id: newBookId,
            source: kReaderSourcePersistedKey,
            position: 20,
          ),
          makeItem(
            id: doneBookId,
            source: kReaderSourcePersistedKey,
            position: 100,
          ),
          makeItem(
            id: mangaPosId,
            source: MangaFushiSource.kUniqueKey,
            position: 30,
          ),
          makeItem(
            id: mangaChapId,
            source: MangaFushiSource.kUniqueKey,
            position: 0,
          ),
        ];

        final Map<String, String> uidByKey = <String, String>{
          'book_old': 'uid_old',
          'book_new': 'uid_new',
          'book_done': 'uid_done',
          'manga_pos': 'uid_m_pos',
          'manga_chap': 'uid_m_chap',
        };

        final Map<String, int> lastRead = mergeMangaChapterReadRecency(
          readerPositionUpdatedAt: const <String, int>{
            'uid_old': 100,
            'uid_new': 200,
            'uid_done': 0,
            'uid_m_pos': 300,
          },
          chapterStates: const <({String bookUid, int? readAt})>[
            (bookUid: 'uid_m_chap', readAt: 500),
          ],
        );

        final MediaItem? book = pickLastBookOrMangaItem(
          books: items,
          lastReadByUid: lastRead,
          uidByKey: uidByKey,
          completed: const <String>{'book_done'},
          lockVisibility: MediaVisibility.nothingLocked,
          mangaOnly: false,
        );
        expect(book?.mediaIdentifier, newBookId);

        final MediaItem? manga = pickLastBookOrMangaItem(
          books: items,
          lastReadByUid: lastRead,
          uidByKey: uidByKey,
          completed: const <String>{'book_done'},
          lockVisibility: MediaVisibility.nothingLocked,
          mangaOnly: true,
        );
        expect(manga?.mediaIdentifier, mangaChapId);

        // When lock visibility is pending (fail-closed), nothing is returned.
        expect(
          pickLastBookOrMangaItem(
            books: items,
            lastReadByUid: lastRead,
            uidByKey: uidByKey,
            completed: const <String>{'book_done'},
            lockVisibility: MediaVisibility.pending,
            mangaOnly: false,
          ),
          isNull,
        );
      },
    );

    test(
      'app_deep_link_actions does not await StreamProvider-backed book providers (BUG-5332)',
      () {
        final String source = File(
          'lib/src/platform/app_deep_link_actions.dart',
        ).readAsStringSync();
        expect(source, isNot(contains('fushiBooksProvider')));
        expect(source, isNot(contains('bookLastReadAtProvider')));
        expect(source, isNot(contains('epubBookUidByKeyProvider')));
        expect(source, isNot(contains('completedEpubBookKeysProvider')));
      },
    );
  });

  group('Android manifest deep link & shortcut contract', () {
    test(
      'registers placeholder scheme, excludes lookup, keeps :popup intact',
      () {
        final XmlDocument manifest = XmlDocument.parse(
          File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
        );
        final XmlElement main = manifest
            .findAllElements('activity')
            .singleWhere(
              (XmlElement n) =>
                  n.getAttribute('android:name') == '.MainActivity',
            );
        final Set<String> mainNavHosts = <String>{
          for (final XmlElement filter in main.findElements('intent-filter'))
            for (final XmlElement data in filter.findElements('data'))
              if (data.getAttribute('android:scheme') ==
                  r'${fushiDeepLinkScheme}')
                data.getAttribute('android:host')!,
        };
        expect(
          mainNavHosts,
          containsAll(<String>[
            'home',
            'stremio',
            'videos',
            'video',
            'books',
            'reader',
            'manga',
            'music',
            'browse',
            'browser',
            'web',
            'dictionaries',
            'dict',
            'review',
            'srs',
            'settings',
          ]),
        );
        expect(mainNavHosts, isNot(contains('lookup')));
        expect(mainNavHosts, isNot(contains('youtube')));

        final XmlElement popup = manifest
            .findAllElements('activity')
            .singleWhere(
              (XmlElement n) =>
                  n.getAttribute('android:name') == '.PopupDictFlutterActivity',
            );
        expect(popup.getAttribute('android:process'), ':popup');
        final bool popupHandlesLookup = popup
            .findElements('intent-filter')
            .any(
              (XmlElement filter) => filter
                  .findElements('data')
                  .any(
                    (XmlElement data) =>
                        data.getAttribute('android:scheme') == 'fushi' &&
                        data.getAttribute('android:host') == 'lookup',
                  ),
            );
        expect(popupHandlesLookup, isTrue);

        final XmlElement picker = manifest
            .findAllElements('activity')
            .singleWhere(
              (XmlElement n) =>
                  n.getAttribute('android:name') ==
                  '.FushiShortcutPickerActivity',
            );
        expect(picker.getAttribute('android:exported'), 'true');
        final bool handlesCreateShortcut = picker
            .findElements('intent-filter')
            .any(
              (XmlElement filter) => filter
                  .findElements('action')
                  .any(
                    (XmlElement a) =>
                        a.getAttribute('android:name') ==
                        'android.intent.action.CREATE_SHORTCUT',
                  ),
            );
        expect(handlesCreateShortcut, isTrue);
      },
    );
  });
}

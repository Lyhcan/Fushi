import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/video_sidebar_host.dart';
import 'package:fushi/src/media/video/video_sidebar_policy.dart';
import 'package:fushi/src/media/video/video_sidebar_style.dart';
import 'package:fushi/src/media/video/video_sidebar_style_theme.dart';
import 'package:fushi/src/utils/adaptive/adaptive_platform.dart';
import 'package:material_ui/material_ui.dart';

bool _robotoLoaded = false;

Future<void> _loadRobotoTestFont() async {
  if (_robotoLoaded) return;
  final String? flutterRoot = _findFlutterRoot();
  if (flutterRoot == null) return;
  final FontLoader loader = FontLoader('RobotoTest');
  bool loadedAny = false;
  for (final String weight in <String>['Regular', 'Medium', 'Bold']) {
    final List<String> candidates = <String>[
      '$flutterRoot/bin/cache/artifacts/material_fonts/Roboto-$weight.ttf',
      '$flutterRoot/bin/cache/artifacts/material_fonts/roboto-${weight.toLowerCase()}.ttf',
    ];
    for (final String path in candidates) {
      final File file = File(path);
      if (file.existsSync()) {
        loader.addFont(
          Future<ByteData>.value(ByteData.sublistView(file.readAsBytesSync())),
        );
        loadedAny = true;
        break;
      }
    }
  }
  if (loadedAny) {
    await loader.load();
    _robotoLoaded = true;
  }
}

String? _findFlutterRoot() {
  final String? env = Platform.environment['FLUTTER_ROOT'];
  if (env != null && Directory(env).existsSync()) return env;
  Directory dir = File(Platform.resolvedExecutable).parent;
  for (int i = 0; i < 6; i++) {
    final bool hasPosix = File('${dir.path}/bin/flutter').existsSync();
    final bool hasWin = File('${dir.path}/bin/flutter.bat').existsSync();
    if (hasPosix || hasWin) return dir.path;
    dir = dir.parent;
  }
  return null;
}

void main() {
  setUpAll(_loadRobotoTestFont);

  testWidgets(
    'single subtitles tab renders child directly with zero extra tab strip',
    (WidgetTester tester) async {
      bool closed = false;
      VoidCallback? receivedOnClose;
      EdgeInsets? receivedInsets;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(fontFamily: 'RobotoTest'),
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => VideoSidebarHost(
                activeTab: VideoSidebarTab.subtitles,
                availableTabs: const <VideoSidebarTab>[
                  VideoSidebarTab.subtitles,
                ],
                onSelectTab: (_) {},
                onClose: () => closed = true,
                width: 300,
                safeAreaInsets: const EdgeInsets.only(
                  top: 10,
                  right: 8,
                  bottom: 12,
                ),
                colorScheme: Theme.of(context).colorScheme,
                bodyBuilder:
                    (
                      BuildContext _,
                      VideoSidebarTab tab,
                      EdgeInsets bodyInsets,
                      VoidCallback? panelOnClose,
                    ) {
                      receivedInsets = bodyInsets;
                      receivedOnClose = panelOnClose;
                      return Text(
                        'body-${tab.name}',
                        key: const ValueKey<String>('solo-body'),
                      );
                    },
              ),
            ),
          ),
        ),
      );

      expect(
        find.byKey(const ValueKey<String>('video-sidebar-host')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('video-sidebar-tab-subtitles')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey<String>('solo-body')), findsOneWidget);
      expect(
        receivedInsets,
        const EdgeInsets.only(top: 10, right: 8, bottom: 12),
      );
      expect(receivedOnClose, isNotNull);
      receivedOnClose!.call();
      expect(closed, isTrue);
    },
  );

  testWidgets(
    'multiple tabs render compact strip with single close button and no overflow at 240 dp',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(344, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      VideoSidebarTab active = VideoSidebarTab.subtitles;
      bool closed = false;
      VoidCallback? childOnClose = () {};

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(fontFamily: 'RobotoTest'),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (BuildContext context, StateSetter setState) =>
                  VideoSidebarHost(
                    activeTab: active,
                    availableTabs: const <VideoSidebarTab>[
                      VideoSidebarTab.subtitles,
                      VideoSidebarTab.comments,
                      VideoSidebarTab.chat,
                    ],
                    onSelectTab: (VideoSidebarTab next) =>
                        setState(() => active = next),
                    onClose: () => closed = true,
                    width: 240,
                    colorScheme: Theme.of(context).colorScheme,
                    isLiveChatRealtime: true,
                    commentsCountText: '171',
                    bodyBuilder:
                        (
                          BuildContext _,
                          VideoSidebarTab tab,
                          EdgeInsets bodyInsets,
                          VoidCallback? panelOnClose,
                        ) {
                          childOnClose = panelOnClose;
                          return Text('tab-${tab.name}');
                        },
                  ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey<String>('video-sidebar-host')),
        findsOneWidget,
      );
      expect(find.text('171'), findsOneWidget);
      expect(childOnClose, isNull);

      final Finder commentsTab = find.byKey(
        const ValueKey<String>('video-sidebar-tab-comments'),
      );
      await tester.ensureVisible(commentsTab);
      await tester.pumpAndSettle();
      await tester.tap(commentsTab);
      await tester.pumpAndSettle();
      expect(active, VideoSidebarTab.comments);
      expect(find.text('tab-comments'), findsOneWidget);

      final Finder closeFinder = find.byKey(
        const ValueKey<String>('video-sidebar-close'),
      );
      final Size closeSize = tester.getSize(closeFinder);
      expect(closeSize.width, greaterThanOrEqualTo(44));
      expect(closeSize.height, greaterThanOrEqualTo(44));
      await tester.tap(closeFinder);
      await tester.pump();
      expect(closed, isTrue);
    },
  );

  testWidgets(
    'Subtitles + Comments 4.3K fit without scroll or fade at 240 dp (Material)',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(344, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(fontFamily: 'RobotoTest'),
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => VideoSidebarHost(
                activeTab: VideoSidebarTab.comments,
                availableTabs: const <VideoSidebarTab>[
                  VideoSidebarTab.subtitles,
                  VideoSidebarTab.comments,
                ],
                onSelectTab: (_) {},
                onClose: () {},
                width: 240,
                colorScheme: Theme.of(context).colorScheme,
                commentsCountText: '4.3K',
                bodyBuilder: (_, VideoSidebarTab tab, _, _) =>
                    Text('tab-${tab.name}'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final Finder host = find.byKey(
        const ValueKey<String>('video-sidebar-host'),
      );
      final ScrollableState scrollable = tester.state<ScrollableState>(
        find.descendant(of: host, matching: find.byType(Scrollable)),
      );
      expect(scrollable.position.maxScrollExtent, 0.0);
      expect(
        find.descendant(of: host, matching: find.byType(ShaderMask)),
        findsNothing,
      );

      final Size closeSize = tester.getSize(
        find.byKey(const ValueKey<String>('video-sidebar-close')),
      );
      expect(closeSize.width, greaterThanOrEqualTo(48));
      expect(closeSize.height, greaterThanOrEqualTo(48));
    },
  );

  testWidgets(
    'Subtitles + Comments 4.3K fit without scroll or fade at 240 dp (Cupertino/Glass)',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(344, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            fontFamily: 'RobotoTest',
            extensions: const <ThemeExtension<dynamic>>[
              FushiDesignSystemTheme(FushiDesignSystem.cupertino),
            ],
          ),
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => VideoSidebarHost(
                activeTab: VideoSidebarTab.comments,
                availableTabs: const <VideoSidebarTab>[
                  VideoSidebarTab.subtitles,
                  VideoSidebarTab.comments,
                ],
                onSelectTab: (_) {},
                onClose: () {},
                width: 240,
                colorScheme: Theme.of(context).colorScheme,
                commentsCountText: '4.3K',
                bodyBuilder: (_, VideoSidebarTab tab, _, _) =>
                    Text('tab-${tab.name}'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final Finder host = find.byKey(
        const ValueKey<String>('video-sidebar-host'),
      );
      final ScrollableState scrollable = tester.state<ScrollableState>(
        find.descendant(of: host, matching: find.byType(Scrollable)),
      );
      expect(scrollable.position.maxScrollExtent, 0.0);
      expect(
        find.descendant(of: host, matching: find.byType(ShaderMask)),
        findsNothing,
      );

      final Size closeSize = tester.getSize(
        find.byKey(const ValueKey<String>('video-sidebar-close')),
      );
      expect(closeSize.width, greaterThanOrEqualTo(48));
      expect(closeSize.height, greaterThanOrEqualTo(44));
    },
  );

  testWidgets(
    'directional edge fade appears only while tabs overflow horizontally',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(480, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      double sidebarWidth = 240;
      late StateSetter updateWidth;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(fontFamily: 'RobotoTest'),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (BuildContext context, StateSetter setState) {
                updateWidth = setState;
                return VideoSidebarHost(
                  activeTab: VideoSidebarTab.comments,
                  availableTabs: const <VideoSidebarTab>[
                    VideoSidebarTab.subtitles,
                    VideoSidebarTab.comments,
                    VideoSidebarTab.chat,
                  ],
                  onSelectTab: (_) {},
                  onClose: () {},
                  width: sidebarWidth,
                  colorScheme: Theme.of(context).colorScheme,
                  isLiveChatRealtime: true,
                  commentsCountText: '4.3K',
                  bodyBuilder: (_, VideoSidebarTab tab, _, _) =>
                      Text('tab-${tab.name}'),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final Finder host = find.byKey(
        const ValueKey<String>('video-sidebar-host'),
      );
      final Finder scrollableFinder = find.descendant(
        of: host,
        matching: find.byType(Scrollable),
      );
      final ScrollableState scrollable = tester.state<ScrollableState>(
        scrollableFinder,
      );
      expect(scrollable.position.maxScrollExtent, greaterThan(0));
      expect(
        find.descendant(of: host, matching: find.byType(ShaderMask)),
        findsOneWidget,
      );

      scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pump();
      expect(
        find.descendant(of: host, matching: find.byType(ShaderMask)),
        findsOneWidget,
      );

      updateWidth(() => sidebarWidth = 400);
      await tester.pumpAndSettle();
      expect(
        tester
            .state<ScrollableState>(scrollableFinder)
            .position
            .maxScrollExtent,
        0.0,
      );
      expect(
        find.descendant(of: host, matching: find.byType(ShaderMask)),
        findsNothing,
      );
    },
  );

  testWidgets(
    'left side mirrors close button to left outer edge at 240dp with 48x48 target and left safe inset',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(fontFamily: 'RobotoTest'),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: Builder(
                builder: (BuildContext context) => VideoSidebarHost(
                  activeTab: VideoSidebarTab.subtitles,
                  availableTabs: const <VideoSidebarTab>[
                    VideoSidebarTab.subtitles,
                    VideoSidebarTab.comments,
                    VideoSidebarTab.chat,
                  ],
                  onSelectTab: (_) {},
                  onClose: () {},
                  width: 240,
                  side: VideoSidebarSide.left,
                  safeAreaInsets: const EdgeInsets.only(left: 24, top: 8),
                  colorScheme: Theme.of(context).colorScheme,
                  bodyBuilder: (_, VideoSidebarTab tab, _, _) =>
                      Text('tab-${tab.name}'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final Rect hostRect = tester.getRect(
        find.byKey(const ValueKey<String>('video-sidebar-host')),
      );
      expect(hostRect.width, 264);

      final Rect closeRect = tester.getRect(
        find.byKey(const ValueKey<String>('video-sidebar-close')),
      );
      final Rect subtitlesTabRect = tester.getRect(
        find.byKey(const ValueKey<String>('video-sidebar-tab-subtitles')),
      );
      expect(closeRect.left, greaterThanOrEqualTo(24));
      expect(closeRect.right, lessThan(subtitlesTabRect.left));
      expect(closeRect.width, greaterThanOrEqualTo(48));
      expect(closeRect.height, greaterThanOrEqualTo(48));
    },
  );

  testWidgets(
    'long-press on tab strip invokes onCustomizeSidebar and custom palette overrides host surface',
    (WidgetTester tester) async {
      bool customized = false;
      final VideoSidebarStyleConfig oled = VideoSidebarStyleConfig.defaults
          .applyPreset(VideoSidebarStylePreset.pureOled);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(fontFamily: 'RobotoTest'),
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) {
                final ResolvedVideoSidebarPalette palette =
                    resolveVideoSidebarPalette(
                      context,
                      oled,
                      isLandscape: true,
                    );
                return VideoSidebarHost(
                  activeTab: VideoSidebarTab.subtitles,
                  availableTabs: const <VideoSidebarTab>[
                    VideoSidebarTab.subtitles,
                    VideoSidebarTab.comments,
                  ],
                  onSelectTab: (_) {},
                  onClose: () {},
                  width: 300,
                  colorScheme: Theme.of(context).colorScheme,
                  resolvedPalette: palette,
                  onCustomizeSidebar: () => customized = true,
                  bodyBuilder: (_, VideoSidebarTab tab, _, _) =>
                      Text('tab-${tab.name}'),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final Container hostContainer = tester.widget<Container>(
        find.byKey(const ValueKey<String>('video-sidebar-host')),
      );
      final BoxDecoration? dec = hostContainer.decoration as BoxDecoration?;
      expect(dec?.color, const Color(0xFF000000));

      await tester.longPress(
        find.byKey(const ValueKey<String>('video-sidebar-tab-strip')),
      );
      await tester.pumpAndSettle();
      expect(customized, isTrue);
    },
  );
}

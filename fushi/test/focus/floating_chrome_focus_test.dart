import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/focus/fushi_focus_controller.dart';
import 'package:fushi/src/focus/fushi_focus_pane.dart';
import 'package:fushi/src/focus/fushi_focus_scroll.dart';
import 'package:fushi/src/shortcuts/gamepad_service.dart';
import 'package:fushi/src/utils/adaptive/adaptive_platform.dart'
    show FushiGlassMaterial, FushiGlassTheme;
import 'package:fushi/src/utils/components/fushi_floating_chrome.dart';
import 'package:fushi/src/utils/components/fushi_focus_ring.dart';
import 'package:fushi/src/utils/components/fushi_material_components.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_scope.dart';
import 'package:material_ui/material_ui.dart';

class _ShelfTestItem {
  const _ShelfTestItem(this.shelf, this.index);
  final int shelf;
  final int index;
}

class _FloatingShelfHarness extends StatefulWidget {
  const _FloatingShelfHarness({
    required this.outerController,
    required this.innerController,
    required this.verticalScrollController,
    this.glass = false,
  });

  final FushiFloatingChromeController outerController;
  final FushiFloatingChromeController innerController;
  final ScrollController verticalScrollController;
  final bool glass;

  @override
  State<_FloatingShelfHarness> createState() => _FloatingShelfHarnessState();
}

class _FloatingShelfHarnessState extends State<_FloatingShelfHarness> {
  final List<ScrollController> _shelfControllers =
      List<ScrollController>.generate(4, (_) => ScrollController());

  @override
  void dispose() {
    for (final ScrollController c in _shelfControllers) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _buildShelf(int shelfIndex, {int count = 20}) {
    final ScrollController sc = _shelfControllers[shelfIndex];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Row(
            children: <Widget>[
              Expanded(child: Text('Shelf $shelfIndex')),
              TextButton(
                key: ValueKey<String>('see-all-$shelfIndex'),
                onPressed: () {},
                child: const Text('See all'),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 180,
          child: FushiHorizontalFocusShelf(
            controller: sc,
            itemCount: count,
            itemExtent: 136,
            allowLeftExitToNavRail: true,
            child: ListView.builder(
              controller: sc,
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemExtent: 136,
              itemCount: count,
              itemBuilder: (BuildContext context, int i) {
                final _ShelfTestItem id = _ShelfTestItem(shelfIndex, i);
                return FushiHorizontalFocusShelfItem(
                  index: i,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: OutlinedButton(
                      key: ValueKey<String>('poster-${id.shelf}-${id.index}'),
                      onPressed: () {},
                      child: Text('P${id.shelf}-$i'),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final Widget innerOverlay = FushiFloatingChromeScope(
      controller: widget.innerController,
      child: FushiFloatingChromeOverlay(
        chrome: SizedBox(
          height: 48,
          child: Row(
            children: <Widget>[
              for (final String label in <String>[
                'Home',
                'Movies',
                'Anime',
                'Library',
              ])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: TextButton(
                    key: ValueKey<String>('cat-$label'),
                    onPressed: () {},
                    child: Text(label),
                  ),
                ),
            ],
          ),
        ),
        child: NotificationListener<ScrollNotification>(
          onNotification: (ScrollNotification n) {
            widget.outerController.handleScrollNotification(n);
            widget.innerController.handleScrollNotification(n);
            return false;
          },
          child: CustomScrollView(
            controller: widget.verticalScrollController,
            slivers: <Widget>[
              const SliverToBoxAdapter(child: FushiFloatingChromeInsetSpacer()),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: SizedBox(
                    height: 150,
                    child: FilledButton(
                      key: const ValueKey<String>('hero-btn'),
                      onPressed: () {},
                      child: const Text('Hero Resume'),
                    ),
                  ),
                ),
              ),
              for (int s = 0; s < 4; s++)
                SliverToBoxAdapter(child: _buildShelf(s)),
              const SliverToBoxAdapter(child: SizedBox(height: 120)),
            ],
          ),
        ),
      ),
    );

    final Widget content = FushiFocusPane(
      role: FushiFocusPaneRole.content,
      child: FushiFloatingChromeScope(
        controller: widget.outerController,
        child: FushiFloatingChromeOverlay(
          chrome: SizedBox(
            height: 48,
            child: Row(
              children: <Widget>[
                for (final String label in <String>[
                  'TabLib',
                  'TabStremio',
                  'TabOnline',
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: TextButton(
                      key: ValueKey<String>('top-$label'),
                      onPressed: () {},
                      child: Text(label),
                    ),
                  ),
              ],
            ),
          ),
          child: innerOverlay,
        ),
      ),
    );

    Widget app = Scaffold(
      body: FushiFocusRing(
        child: Row(
          children: <Widget>[
            FushiFocusPane(
              role: FushiFocusPaneRole.navRail,
              child: SizedBox(
                width: 72,
                child: Column(
                  children: <Widget>[
                    TextButton(
                      key: const ValueKey<String>('rail-0'),
                      onPressed: () {},
                      child: const Text('R0'),
                    ),
                    TextButton(
                      key: const ValueKey<String>('rail-1'),
                      onPressed: () {},
                      child: const Text('R1'),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(child: content),
          ],
        ),
      ),
    );

    return MaterialApp(
      theme: ThemeData(
        useMaterial3: true,
        platform: TargetPlatform.android,
        extensions: <ThemeExtension<dynamic>>[
          if (widget.glass)
            const FushiGlassTheme(
              FushiGlassMaterial.standard,
              glassDesign: true,
            ),
        ],
      ),
      home: widget.glass ? FushiGlassScope(child: app) : app,
    );
  }
}

Finder _ringClipperFinder() => find.descendant(
  of: find.byType(FushiFocusRing),
  matching: find.byWidgetPredicate(
    (Widget w) => w is ClipRect && w.clipper != null,
  ),
);

FocusNode _focusNodeInside(WidgetTester tester, Finder finder) {
  final Element textEl = tester.element(
    find.descendant(of: finder, matching: find.byType(Text)).first,
  );
  return Focus.of(textEl);
}

void main() {
  tearDown(() {
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic;
  });

  testWidgets(
    'MD3 2-layer floating chrome: full cycle topChrome -> hide & descend '
    'shelves -> lazy horizontal shelf lock -> climb up & reveal topChrome',
    (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(850, 390));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;

      final FushiFloatingChromeController outer =
          FushiFloatingChromeController();
      final FushiFloatingChromeController inner =
          FushiFloatingChromeController();
      final ScrollController vertical = ScrollController();
      addTearDown(() {
        outer.dispose();
        inner.dispose();
        vertical.dispose();
      });

      await tester.pumpWidget(
        _FloatingShelfHarness(
          outerController: outer,
          innerController: inner,
          verticalScrollController: vertical,
        ),
      );
      await tester.pumpAndSettle();

      // Start on topChrome inner row (cat-Home).
      final FocusNode catHomeNode = _focusNodeInside(
        tester,
        find.byKey(const ValueKey<String>('cat-Home')),
      );
      catHomeNode.requestFocus();
      await tester.pumpAndSettle();

      // Down -> Hero.
      expect(
        moveNativeDirectionalFocus(
          FocusManager.instance.primaryFocus!.context!,
          TraversalDirection.down,
          allowBootstrap: false,
          allowReadingOrderFallback: false,
        ),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(
        find.ancestor(
          of: find.byElementPredicate(
            (Element e) =>
                identical(e, FocusManager.instance.primaryFocus?.context),
          ),
          matching: find.byKey(const ValueKey<String>('hero-btn')),
        ),
        findsOneWidget,
      );

      // Down -> Shelf 0 "See all" row (immediately-next row above posters).
      expect(
        moveNativeDirectionalFocus(
          FocusManager.instance.primaryFocus!.context!,
          TraversalDirection.down,
          allowBootstrap: false,
          allowReadingOrderFallback: false,
        ),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(
        find.ancestor(
          of: find.byElementPredicate(
            (Element e) =>
                identical(e, FocusManager.instance.primaryFocus?.context),
          ),
          matching: find.byKey(const ValueKey<String>('see-all-0')),
        ),
        findsOneWidget,
      );

      // Down from right-aligned "See all" lands directly on a poster in Shelf 0
      // (then step Left back to index 0 before testing the full 0 -> 19 run).
      expect(
        moveNativeDirectionalFocus(
          FocusManager.instance.primaryFocus!.context!,
          TraversalDirection.down,
          allowBootstrap: false,
          allowReadingOrderFallback: false,
        ),
        isTrue,
      );
      await tester.pumpAndSettle();
      final BuildContext landedShelfCtx =
          FocusManager.instance.primaryFocus!.context!;
      final int? landedIdx = FushiHorizontalFocusShelfItem.indexOf(
        landedShelfCtx,
      );
      expect(
        landedIdx,
        isNotNull,
        reason: 'Down from See all must land inside Shelf 0',
      );
      for (int i = landedIdx!; i > 0; i--) {
        expect(
          moveNativeDirectionalFocus(
            FocusManager.instance.primaryFocus!.context!,
            TraversalDirection.left,
            allowBootstrap: false,
            allowReadingOrderFallback: false,
          ),
          isTrue,
        );
        await tester.pumpAndSettle();
      }
      expect(
        find.ancestor(
          of: find.byElementPredicate(
            (Element e) =>
                identical(e, FocusManager.instance.primaryFocus?.context),
          ),
          matching: find.byKey(const ValueKey<String>('poster-0-0')),
        ),
        findsOneWidget,
      );

      // While chrome is visible, focused poster must not sit behind it.
      final double? occ0 = FushiChromeOcclusionScope.topOcclusionGlobalYOf(
        FocusManager.instance.primaryFocus!.context!,
      );
      if (occ0 != null) {
        final double posterTop = tester
            .getTopLeft(find.byKey(const ValueKey<String>('poster-0-0')))
            .dy;
        expect(posterTop, greaterThanOrEqualTo(occ0 - 1.0));
      }

      // Horizontal lock + lazy pre-scroll across 19 steps (0 -> 19).
      for (int step = 1; step < 20; step++) {
        expect(
          moveNativeDirectionalFocus(
            FocusManager.instance.primaryFocus!.context!,
            TraversalDirection.right,
            allowBootstrap: false,
            allowReadingOrderFallback: false,
          ),
          isTrue,
          reason: 'Right step $step inside lazy shelf must succeed',
        );
        await tester.pumpAndSettle();
        expect(
          FushiFocusPane.roleOf(FocusManager.instance.primaryFocus!.context!),
          FushiFocusPaneRole.content,
          reason: 'Right inside shelf must never jump to topChrome/navRail',
        );
      }
      expect(find.byKey(const ValueKey<String>('poster-0-19')), findsOneWidget);

      // At rightmost index (19), pressing Right stops cleanly.
      expect(
        moveNativeDirectionalFocus(
          FocusManager.instance.primaryFocus!.context!,
          TraversalDirection.right,
          allowBootstrap: false,
          allowReadingOrderFallback: false,
        ),
        isFalse,
      );

      // Walk all the way back Left to index 0, then Left exits to navRail.
      for (int step = 18; step >= 0; step--) {
        expect(
          moveNativeDirectionalFocus(
            FocusManager.instance.primaryFocus!.context!,
            TraversalDirection.left,
            allowBootstrap: false,
            allowReadingOrderFallback: false,
          ),
          isTrue,
        );
        await tester.pumpAndSettle();
      }
      expect(find.byKey(const ValueKey<String>('poster-0-0')), findsOneWidget);
      expect(
        moveNativeDirectionalFocus(
          FocusManager.instance.primaryFocus!.context!,
          TraversalDirection.left,
          allowBootstrap: false,
          allowReadingOrderFallback: false,
        ),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(
        FushiFocusPane.roleOf(FocusManager.instance.primaryFocus!.context!),
        FushiFocusPaneRole.navRail,
      );

      // Right returns from navRail to content.
      expect(
        moveNativeDirectionalFocus(
          FocusManager.instance.primaryFocus!.context!,
          TraversalDirection.right,
          allowBootstrap: false,
          allowReadingOrderFallback: false,
        ),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(
        FushiFocusPane.roleOf(FocusManager.instance.primaryFocus!.context!),
        FushiFocusPaneRole.content,
      );

      // Scroll deep down so MD3 chrome hides, then simulate climbing back Up
      // to Hero and pressing Up into hidden topChrome (Micro-blindagem #1).
      vertical.jumpTo(220);
      await tester.pumpAndSettle();
      outer.hide();
      inner.hide();
      await tester.pumpAndSettle();
      expect(outer.visible, isFalse);
      expect(inner.visible, isFalse);

      // Jump back to Hero and press Up while bars are still hidden.
      vertical.jumpTo(0);
      await tester.pump();
      outer.hide();
      inner.hide();
      await tester.pumpAndSettle();
      final FocusNode heroNode = _focusNodeInside(
        tester,
        find.byKey(const ValueKey<String>('hero-btn')),
      );
      heroNode.requestFocus();
      await tester.pumpAndSettle();

      expect(
        gamepadMoveFocusInDirection(
          FocusManager.instance.primaryFocus!.context!,
          TraversalDirection.up,
        ),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(
        outer.visible,
        isTrue,
        reason: 'Up into hidden topChrome must reveal outer bar',
      );
      expect(
        inner.visible,
        isTrue,
        reason: 'Up into hidden topChrome must reveal inner bar',
      );
      expect(
        FushiFocusPane.roleOf(FocusManager.instance.primaryFocus!.context!),
        FushiFocusPaneRole.topChrome,
      );
    },
  );

  testWidgets(
    'Apple/pinned floating chrome keeps focused poster below bar and clips '
    'FushiFocusRing strictly below bar bottom',
    (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(850, 390));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;

      final FushiFloatingChromeController outer =
          FushiFloatingChromeController();
      final FushiFloatingChromeController inner =
          FushiFloatingChromeController();
      final ScrollController vertical = ScrollController();
      addTearDown(() {
        outer.dispose();
        inner.dispose();
        vertical.dispose();
      });

      await tester.pumpWidget(
        _FloatingShelfHarness(
          outerController: outer,
          innerController: inner,
          verticalScrollController: vertical,
          glass: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(outer.pinned, isTrue);
      expect(inner.pinned, isTrue);

      // Manually scroll poster 0 partially under the pinned bar.
      final Finder poster = find.byKey(const ValueKey<String>('poster-0-0'));
      vertical.jumpTo(200);
      await tester.pumpAndSettle();

      final FocusNode posterNode = _focusNodeInside(tester, poster);
      posterNode.requestFocus();
      await tester.pumpAndSettle();

      final BuildContext ctx = FocusManager.instance.primaryFocus!.context!;
      final double? topOcc = FushiChromeOcclusionScope.topOcclusionGlobalYOf(
        ctx,
      );
      expect(topOcc, isNotNull);

      // Ensure focus-ring clipper clamps strictly below topOcc.
      final Finder clipperFinder = _ringClipperFinder();
      expect(
        clipperFinder,
        findsOneWidget,
        reason:
            'FushiFocusRing must wrap ring in ClipRect when topOcclusionGlobalY is active',
      );
      final ClipRect clipperWidget = tester.widget<ClipRect>(clipperFinder);
      final Rect clip = clipperWidget.clipper!.getClip(const Size(850, 390));
      expect(clip.top, greaterThanOrEqualTo(topOcc! - 0.5));

      // Trigger focus scroll and verify poster settles below the pinned bar.
      await FushiFocusScroll.ensureVisible(ctx, duration: Duration.zero);
      await tester.pumpAndSettle();
      final double settledTop = tester.getTopLeft(poster).dy;
      expect(settledTop, greaterThanOrEqualTo(topOcc - 0.5));
    },
  );

  testWidgets(
    'FushiPageScaffold extendBodyBehindHeader exposes topChrome pane and '
    'clips FushiFocusRing below header',
    (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(850, 390));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;

      final ScrollController sc = ScrollController();
      addTearDown(sc.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            useMaterial3: true,
            platform: TargetPlatform.android,
          ),
          home: FushiFocusRing(
            child: FushiPageScaffold(
              title: 'Detail',
              masthead: false,
              extendBodyBehindHeader: true,
              body: Builder(
                builder: (BuildContext context) => ListView(
                  controller: sc,
                  padding: EdgeInsets.only(
                    top: MediaQuery.paddingOf(context).top + 8,
                    bottom: 80,
                  ),
                  children: <Widget>[
                    for (int i = 0; i < 12; i++)
                      SizedBox(
                        height: 60,
                        child: TextButton(
                          key: ValueKey<String>('detail-item-$i'),
                          onPressed: () {},
                          child: Text('Item $i'),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final Finder item0 = find.byKey(const ValueKey<String>('detail-item-0'));
      final FocusNode node0 = _focusNodeInside(tester, item0);
      node0.requestFocus();
      await tester.pump();
      await tester.pump();

      final double? occ = FushiChromeOcclusionScope.topOcclusionGlobalYOf(
        tester.element(item0),
      );
      expect(occ, isNotNull);
      expect(tester.getTopLeft(item0).dy, greaterThanOrEqualTo(occ! - 0.5));
    },
  );

  testWidgets(
    'Touch mode 120 Hz zero-cost: FushiFocusRing draws no ClipRect ring while '
    'scrolling in touch highlight mode',
    (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(850, 390));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTouch;

      final FushiFloatingChromeController outer =
          FushiFloatingChromeController();
      final FushiFloatingChromeController inner =
          FushiFloatingChromeController();
      final ScrollController vertical = ScrollController();
      addTearDown(() {
        outer.dispose();
        inner.dispose();
        vertical.dispose();
      });

      await tester.pumpWidget(
        _FloatingShelfHarness(
          outerController: outer,
          innerController: inner,
          verticalScrollController: vertical,
        ),
      );
      await tester.pumpAndSettle();

      final FocusNode posterNode = _focusNodeInside(
        tester,
        find.byKey(const ValueKey<String>('poster-0-0')),
      );
      posterNode.requestFocus();
      await tester.pump();

      for (int i = 0; i < 5; i++) {
        vertical.jumpTo(i * 40.0);
        await tester.pump();
        expect(_ringClipperFinder(), findsNothing);
      }
    },
  );
}

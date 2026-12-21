import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/focus/fushi_focus_controller.dart';
import 'package:fushi/src/focus/fushi_focus_pane.dart';
import 'package:fushi/src/focus/panel_focus_scope.dart';
import 'package:fushi/src/pages/shared/library_section_tabs.dart';
import 'package:fushi/src/shortcuts/gamepad_service.dart';
import 'package:fushi/src/shortcuts/input_binding.dart';
import 'package:fushi/src/utils/adaptive/adaptive_navigation.dart';
import 'package:fushi/src/utils/adaptive/adaptive_platform.dart';
import 'package:fushi/src/utils/adaptive/adaptive_widgets.dart';
import 'package:fushi/src/utils/components/fushi_material_components.dart';
import 'package:fushi/src/utils/components/library_section_tab.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_overlays.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_scope.dart';
import 'package:material_ui/material_ui.dart';

enum _TopSection { library, stremio, online }

/// Mirrors the real landscape `HomePage` + `VideoLibraryShell` + `StremioDevPage`
/// hierarchy at 850x390:
///   - Left `FushiFocusPane.navRail` with `adaptiveNavRail` (vertical targets
///     sitting right next to the top tabs and filters).
///   - Right `FushiFocusPane.content` with:
///       * `LibrarySectionTabs` (`Library / Stremio / Online`)
///       * Nested `FocusTraversalGroup` category bar (`Home / Movies / Series /
///         Anime / Library`) inside a vertically-bounded `SingleChildScrollView`
///       * Horizontally-overlapping `CustomScrollView` containing Hero (`Resume`)
///         and the `Continue watching` shelf.
Widget _buildLandscapeStremioShell({
  required GlobalKey rootKey,
  required bool focusNavEnabled,
  required _TopSection topSection,
  required ValueChanged<_TopSection> onTopSectionChanged,
  required String activeCategory,
  required ValueChanged<String> onCategoryChanged,
}) {
  const List<AdaptiveNavItem> railItems = <AdaptiveNavItem>[
    AdaptiveNavItem(icon: Icons.home_outlined, label: 'Home'),
    AdaptiveNavItem(icon: Icons.video_library_outlined, label: 'Video'),
    AdaptiveNavItem(icon: Icons.menu_book_outlined, label: 'Books'),
    AdaptiveNavItem(icon: Icons.settings_outlined, label: 'Settings'),
  ];
  const List<String> categories = <String>[
    'Home',
    'Movies',
    'Series',
    'Anime',
    'Library',
  ];

  return MaterialApp(
    theme: ThemeData(useMaterial3: true, platform: TargetPlatform.android),
    home: Scaffold(
      body: FushiFocusRoot(
        enabled: focusNavEnabled,
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: (FocusNode node, KeyEvent event) {
            if (event is! KeyDownEvent) return KeyEventResult.ignored;
            final TraversalDirection? dir = arrowTraversalDirection(
              event.logicalKey,
            );
            if (dir != null) {
              return gamepadMoveFocusInDirection(
                    node.context ?? contextFor(node),
                    dir,
                  )
                  ? KeyEventResult.handled
                  : KeyEventResult.ignored;
            }
            return KeyEventResult.ignored;
          },
          child: Row(
            key: rootKey,
            children: <Widget>[
              FushiFocusPane(
                role: FushiFocusPaneRole.navRail,
                child: FocusTraversalGroup(
                  child: Builder(
                    builder: (BuildContext context) => adaptiveNavRail(
                      context: context,
                      currentIndex: 1,
                      onTap: (_) {},
                      items: railItems,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: FushiFocusPane(
                  role: FushiFocusPaneRole.content,
                  child: FocusTraversalGroup(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        // Top section tabs: Library / Stremio / Online
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                          child: LibrarySectionTabs<_TopSection>(
                            tabs: const <LibrarySectionTab<_TopSection>>[
                              LibrarySectionTab<_TopSection>(
                                value: _TopSection.library,
                                label: 'Library',
                              ),
                              LibrarySectionTab<_TopSection>(
                                value: _TopSection.stremio,
                                label: 'Stremio',
                              ),
                              LibrarySectionTab<_TopSection>(
                                value: _TopSection.online,
                                label: 'Online',
                              ),
                            ],
                            selected: topSection,
                            onChanged: onTopSectionChanged,
                            focusIdPrefix: 'video-library-tab',
                            fill: false,
                          ),
                        ),
                        // Stremio headerChrome: separate vertical SingleChildScrollView
                        // + nested FocusTraversalGroup around category chips!
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 60),
                          child: SingleChildScrollView(
                            primary: false,
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: FocusTraversalGroup(
                              policy: ReadingOrderTraversalPolicy(),
                              child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: <Widget>[
                                    for (final String cat in categories)
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          right: 8,
                                        ),
                                        child: Builder(
                                          builder: (BuildContext chipContext) {
                                            final bool alreadyActive =
                                                cat == activeCategory;
                                            return FushiSelectableChip(
                                              key: ValueKey<String>('cat-$cat'),
                                              label: cat,
                                              selected: alreadyActive,
                                              allowLabelOverflow: true,
                                              onSelected: (bool _) {
                                                if (!alreadyActive) {
                                                  onCategoryChanged(cat);
                                                  return;
                                                }
                                                if (FocusManager
                                                        .instance
                                                        .highlightMode ==
                                                    FocusHighlightMode
                                                        .traditional) {
                                                  gamepadMoveFocusInDirection(
                                                    FocusManager
                                                            .instance
                                                            .primaryFocus
                                                            ?.context ??
                                                        chipContext,
                                                    TraversalDirection.down,
                                                  );
                                                }
                                              },
                                            );
                                          },
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        // Content CustomScrollView: Hero + Continue watching shelf
                        Expanded(
                          child: CustomScrollView(
                            slivers: <Widget>[
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    12,
                                    16,
                                    12,
                                  ),
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: FilledButton(
                                      key: const ValueKey<String>(
                                        'hero-resume',
                                      ),
                                      onPressed: () {},
                                      child: const Text('Resume'),
                                    ),
                                  ),
                                ),
                              ),
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      const Text('Continue watching'),
                                      const SizedBox(height: 8),
                                      SizedBox(
                                        height: 110,
                                        child: ListView(
                                          scrollDirection: Axis.horizontal,
                                          children: <Widget>[
                                            SizedBox(
                                              width: 124,
                                              child: OutlinedButton(
                                                key: const ValueKey<String>(
                                                  'shelf-item-0',
                                                ),
                                                onPressed: () {},
                                                child: const Text('Show 1'),
                                              ),
                                            ),
                                            const SizedBox(width: 12),
                                            SizedBox(
                                              width: 124,
                                              child: OutlinedButton(
                                                key: const ValueKey<String>(
                                                  'shelf-item-1',
                                                ),
                                                onPressed: () {},
                                                child: const Text('Show 2'),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

BuildContext contextFor(FocusNode node) => node.context!;

bool _isDescendantOf(BuildContext? nodeContext, BuildContext ancestor) {
  if (nodeContext == null) return false;
  if (identical(nodeContext, ancestor)) return true;
  bool found = false;
  nodeContext.visitAncestorElements((Element e) {
    if (identical(e, ancestor)) {
      found = true;
      return false;
    }
    return true;
  });
  return found;
}

void main() {
  tearDown(() {
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic;
  });

  for (final bool focusNavEnabled in <bool>[false, true]) {
    testWidgets('850x390 landscape Stremio chain keeps D-pad ↓ out of navRail and steps '
        'top tabs -> categories -> Hero -> Continue watching '
        '(focusNavEnabled=$focusNavEnabled)', (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(850, 390));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;

      final GlobalKey rootKey = GlobalKey();
      _TopSection top = _TopSection.stremio;
      String activeCategory = 'Home';

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (BuildContext context, StateSetter setState) =>
              _buildLandscapeStremioShell(
                rootKey: rootKey,
                focusNavEnabled: focusNavEnabled,
                topSection: top,
                onTopSectionChanged: (_TopSection next) =>
                    setState(() => top = next),
                activeCategory: activeCategory,
                onCategoryChanged: (String next) =>
                    setState(() => activeCategory = next),
              ),
        ),
      );
      await tester.pumpAndSettle();

      final Element topTabsEl = tester.element(
        find.byType(LibrarySectionTabs<_TopSection>),
      );
      final Element homeChipEl = tester.element(
        find.byKey(const ValueKey<String>('cat-Home')),
      );
      final Element moviesChipEl = tester.element(
        find.byKey(const ValueKey<String>('cat-Movies')),
      );
      final Element heroEl = tester.element(
        find.byKey(const ValueKey<String>('hero-resume')),
      );
      final Element shelfEl = tester.element(
        find.byKey(const ValueKey<String>('shelf-item-0')),
      );

      // Land focus on top tabs (Library / Stremio / Online) via the outer
      // LibrarySectionTabs Focus node (outside ExcludeFocus).
      final FocusNode topTabNode = tester
          .widget<Focus>(
            find
                .descendant(
                  of: find.byType(LibrarySectionTabs<_TopSection>),
                  matching: find.byWidgetPredicate(
                    (Widget w) => w is Focus && w.focusNode != null,
                  ),
                )
                .first,
          )
          .focusNode!;
      topTabNode.requestFocus();
      await tester.pump();
      expect(
        _isDescendantOf(FocusManager.instance.primaryFocus?.context, topTabsEl),
        isTrue,
      );

      // Press A on active top tab -> drops focus to category bar (NOT navRail!).
      Actions.maybeInvoke<GamepadButtonIntent>(
        FocusManager.instance.primaryFocus!.context!,
        const GamepadButtonIntent(GamepadButton.a),
      );
      await tester.pumpAndSettle();
      expect(
        FushiFocusPane.roleOf(FocusManager.instance.primaryFocus!.context!),
        FushiFocusPaneRole.content,
      );
      final BuildContext? afterAContext =
          FocusManager.instance.primaryFocus?.context;
      final bool landedOnCategoryChip =
          _isDescendantOf(afterAContext, homeChipEl) ||
          _isDescendantOf(afterAContext, moviesChipEl) ||
          _isDescendantOf(
            afterAContext,
            tester.element(find.byKey(const ValueKey<String>('cat-Series'))),
          ) ||
          _isDescendantOf(
            afterAContext,
            tester.element(find.byKey(const ValueKey<String>('cat-Anime'))),
          ) ||
          _isDescendantOf(
            afterAContext,
            tester.element(find.byKey(const ValueKey<String>('cat-Library'))),
          );
      expect(
        landedOnCategoryChip,
        isTrue,
        reason:
            'A on active top tab must land on category chips, not Hero or navRail',
      );

      // Reset to top tabs and verify full ↓ chain:
      // Top tabs -> Category chips -> Hero (Resume) -> Continue watching.
      topTabNode.requestFocus();
      await tester.pump();

      expect(
        gamepadMoveFocusInDirection(
          FocusManager.instance.primaryFocus!.context!,
          TraversalDirection.down,
        ),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(
        FushiFocusPane.roleOf(FocusManager.instance.primaryFocus!.context!),
        FushiFocusPaneRole.content,
        reason: '↓ from top tabs must never jump into navRail',
      );
      expect(
        _isDescendantOf(
              FocusManager.instance.primaryFocus?.context,
              homeChipEl,
            ) ||
            _isDescendantOf(
              FocusManager.instance.primaryFocus?.context,
              moviesChipEl,
            ) ||
            _isDescendantOf(
              FocusManager.instance.primaryFocus?.context,
              tester.element(find.byKey(const ValueKey<String>('cat-Series'))),
            ),
        isTrue,
        reason: '↓ from top tabs must land on category bar, not skip to Hero',
      );

      // Move ↓ again -> lands on Hero (Resume), NOT navRail.
      expect(
        gamepadMoveFocusInDirection(
          FocusManager.instance.primaryFocus!.context!,
          TraversalDirection.down,
        ),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(
        _isDescendantOf(FocusManager.instance.primaryFocus?.context, heroEl),
        isTrue,
        reason: '↓ from category bar must land on Hero Resume',
      );

      // Move ↓ again -> lands on Continue watching shelf, NOT navRail.
      expect(
        gamepadMoveFocusInDirection(
          FocusManager.instance.primaryFocus!.context!,
          TraversalDirection.down,
        ),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(
        _isDescendantOf(FocusManager.instance.primaryFocus?.context, shelfEl),
        isTrue,
        reason: '↓ from Hero must land on Continue watching shelf',
      );

      // ← from left edge enters navRail; → returns to content.
      expect(
        gamepadMoveFocusInDirection(
          FocusManager.instance.primaryFocus!.context!,
          TraversalDirection.left,
        ),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(
        FushiFocusPane.roleOf(FocusManager.instance.primaryFocus!.context!),
        FushiFocusPaneRole.navRail,
        reason: '← at content left edge must enter navRail',
      );

      expect(
        gamepadMoveFocusInDirection(
          FocusManager.instance.primaryFocus!.context!,
          TraversalDirection.right,
        ),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(
        FushiFocusPane.roleOf(FocusManager.instance.primaryFocus!.context!),
        FushiFocusPaneRole.content,
        reason: '→ from navRail must return to content',
      );

      // On top tabs: switch left to Library, then ← at leftmost edge escapes to navRail.
      topTabNode.requestFocus();
      await tester.pump();
      Actions.maybeInvoke<GamepadButtonIntent>(
        FocusManager.instance.primaryFocus!.context!,
        const GamepadButtonIntent(GamepadButton.dpadLeft),
      );
      await tester.pump();
      expect(top, _TopSection.library);
      final Object? escapedLeft = Actions.maybeInvoke<GamepadButtonIntent>(
        FocusManager.instance.primaryFocus!.context!,
        const GamepadButtonIntent(GamepadButton.dpadLeft),
      );
      await tester.pump();
      expect(
        escapedLeft,
        isNot(true),
        reason:
            '← on leftmost Library tab must release focus so it can enter navRail',
      );

      // Smart A on category chips: inactive selects & stays; active drops to Hero.
      final FocusNode moviesNode = Focus.of(
        tester.element(
          find.descendant(
            of: find.byKey(const ValueKey<String>('cat-Movies')),
            matching: find.text('Movies'),
          ),
        ),
      );
      moviesNode.requestFocus();
      await tester.pump();
      expect(
        _isDescendantOf(
          FocusManager.instance.primaryFocus?.context,
          moviesChipEl,
        ),
        isTrue,
      );
      Actions.maybeInvoke<ActivateIntent>(
        FocusManager.instance.primaryFocus!.context!,
        const ActivateIntent(),
      );
      await tester.pumpAndSettle();
      expect(activeCategory, 'Movies');
      expect(
        _isDescendantOf(FocusManager.instance.primaryFocus?.context, heroEl),
        isFalse,
        reason: 'A on inactive category chip must select it and stay on chip',
      );
      Actions.maybeInvoke<ActivateIntent>(
        FocusManager.instance.primaryFocus!.context!,
        const ActivateIntent(),
      );
      await tester.pumpAndSettle();
      expect(
        _isDescendantOf(FocusManager.instance.primaryFocus?.context, heroEl),
        isTrue,
        reason: 'A on already-active category chip must step down to Hero',
      );
    });
  }

  testWidgets(
    'portrait bottomNav isolates Left/Right and Up returns to content',
    (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 850));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FushiFocusPane(
              role: FushiFocusPaneRole.content,
              child: Center(
                child: FilledButton(
                  key: const ValueKey<String>('portrait-content'),
                  onPressed: () {},
                  child: const Text('Content'),
                ),
              ),
            ),
            bottomNavigationBar: FushiFocusPane(
              role: FushiFocusPaneRole.bottomNav,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: <Widget>[
                  TextButton(
                    key: const ValueKey<String>('bnav-0'),
                    onPressed: () {},
                    child: const Text('Tab 0'),
                  ),
                  TextButton(
                    key: const ValueKey<String>('bnav-1'),
                    onPressed: () {},
                    child: const Text('Tab 1'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final FocusNode tab1 = Focus.of(tester.element(find.text('Tab 1')));
      tab1.requestFocus();
      await tester.pump();

      // Right at edge of bottomNav must stay in bottomNav (never jump to content).
      expect(
        gamepadMoveFocusInDirection(
          FocusManager.instance.primaryFocus!.context!,
          TraversalDirection.right,
        ),
        isFalse,
      );
      expect(
        FushiFocusPane.roleOf(FocusManager.instance.primaryFocus!.context!),
        FushiFocusPaneRole.bottomNav,
      );

      // Left stays inside bottomNav.
      expect(
        gamepadMoveFocusInDirection(
          FocusManager.instance.primaryFocus!.context!,
          TraversalDirection.left,
        ),
        isTrue,
      );
      await tester.pump();
      expect(
        FushiFocusPane.roleOf(FocusManager.instance.primaryFocus!.context!),
        FushiFocusPaneRole.bottomNav,
      );

      // Up returns to content.
      expect(
        gamepadMoveFocusInDirection(
          FocusManager.instance.primaryFocus!.context!,
          TraversalDirection.up,
        ),
        isTrue,
      );
      await tester.pump();
      expect(
        FushiFocusPane.roleOf(FocusManager.instance.primaryFocus!.context!),
        FushiFocusPaneRole.content,
      );
    },
  );

  for (final bool glassDesign in <bool>[false, true]) {
    testWidgets(
      'showFushiMenu highlights 1st enabled item in traditional mode and stays '
      'hidden in touch mode (glassDesign=$glassDesign)',
      (WidgetTester tester) async {
        final HighlightResetNavigatorObserver observer =
            HighlightResetNavigatorObserver(() {
              FocusManager.instance.highlightStrategy =
                  FocusHighlightStrategy.alwaysTouch;
            });

        Widget app() => MaterialApp(
          theme: ThemeData(
            useMaterial3: true,
            extensions: <ThemeExtension<dynamic>>[
              FushiGlassTheme(FushiGlassMaterial.off, glassDesign: glassDesign),
            ],
          ),
          navigatorObservers: <NavigatorObserver>[observer],
          builder: (BuildContext context, Widget? child) =>
              FushiGlassScope(child: child!),
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => Center(
                child: FilledButton(
                  key: const ValueKey<String>('menu-trigger'),
                  onPressed: () => showFushiMenu<String>(
                    context: context,
                    position: const RelativeRect.fromLTRB(40, 40, 40, 40),
                    items: <PopupMenuEntry<String>>[
                      const PopupMenuDivider(),
                      const PopupMenuItem<String>(
                        value: 'disabled',
                        enabled: false,
                        child: Text('Disabled'),
                      ),
                      const PopupMenuItem<String>(
                        value: 'first-enabled',
                        child: Text('Mark Season 1 as watched'),
                      ),
                      const PopupMenuItem<String>(
                        value: 'second-enabled',
                        child: Text('Mark Season 1 as unwatched'),
                      ),
                    ],
                  ),
                  child: const Text('More'),
                ),
              ),
            ),
          ),
        );

        await tester.pumpWidget(app());
        await tester.pump();

        // 1) Traditional (gamepad/keyboard) mode: 1st enabled item focused + visible highlight!
        FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.alwaysTraditional;
        final FocusNode trigger = Focus.of(tester.element(find.text('More')));
        trigger.requestFocus();
        await tester.pump();
        Actions.maybeInvoke<ActivateIntent>(
          FocusManager.instance.primaryFocus!.context!,
          const ActivateIntent(),
        );
        await tester.pumpAndSettle();

        expect(
          FocusManager.instance.highlightMode,
          FocusHighlightMode.traditional,
          reason:
              'HighlightResetNavigatorObserver.didPush must not leave menu without highlight',
        );
        expect(
          _isDescendantOf(
            tester.element(find.text('Mark Season 1 as watched')),
            FocusManager.instance.primaryFocus!.context!,
          ),
          isTrue,
          reason:
              'Divider and disabled item must be skipped to focus 1st enabled item',
        );

        // Dismiss via Escape: trigger regains focus AND traditional highlight.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(trigger.hasFocus, isTrue);
        expect(
          FocusManager.instance.highlightMode,
          FocusHighlightMode.traditional,
        );

        // 2) Touch mode: menu opens with NO highlight.
        FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.alwaysTouch;
        await tester.tap(find.byKey(const ValueKey<String>('menu-trigger')));
        await tester.pumpAndSettle();
        expect(FocusManager.instance.highlightMode, FocusHighlightMode.touch);
      },
    );
  }

  testWidgets(
    'adaptiveModalSheet (Choose a source) preserves traditional highlight on '
    'open and hides highlight in touch mode',
    (WidgetTester tester) async {
      final HighlightResetNavigatorObserver observer =
          HighlightResetNavigatorObserver(() {
            FocusManager.instance.highlightStrategy =
                FocusHighlightStrategy.alwaysTouch;
          });

      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: <NavigatorObserver>[observer],
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => Center(
                child: FilledButton(
                  key: const ValueKey<String>('sheet-trigger'),
                  onPressed: () => adaptiveModalSheet<String>(
                    context: context,
                    builder: (BuildContext sheetContext) => PanelFocusScope(
                      visible: true,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            FilledButton(
                              key: const ValueKey<String>('source-1'),
                              onPressed: () =>
                                  Navigator.of(sheetContext).pop('s1'),
                              child: const Text('Source 1'),
                            ),
                            FilledButton(
                              onPressed: () =>
                                  Navigator.of(sheetContext).pop('s2'),
                              child: const Text('Source 2'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  child: const Text('Sources'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // Traditional mode.
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      final FocusNode trigger = Focus.of(tester.element(find.text('Sources')));
      trigger.requestFocus();
      await tester.pump();
      Actions.maybeInvoke<ActivateIntent>(
        FocusManager.instance.primaryFocus!.context!,
        const ActivateIntent(),
      );
      await tester.pumpAndSettle();

      expect(
        FocusManager.instance.highlightMode,
        FocusHighlightMode.traditional,
      );
      expect(
        _isDescendantOf(
          FocusManager.instance.primaryFocus?.context,
          tester.element(find.byKey(const ValueKey<String>('source-1'))),
        ),
        isTrue,
      );

      // Dismiss via Escape -> returns to trigger with traditional highlight.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(trigger.hasFocus, isTrue);
      expect(
        FocusManager.instance.highlightMode,
        FocusHighlightMode.traditional,
      );

      // Touch mode -> stays touch.
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTouch;
      await tester.tap(find.byKey(const ValueKey<String>('sheet-trigger')));
      await tester.pumpAndSettle();
      expect(FocusManager.instance.highlightMode, FocusHighlightMode.touch);
    },
  );
}

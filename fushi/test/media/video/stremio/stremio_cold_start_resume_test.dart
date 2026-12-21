import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/stremio/stremio_session_hub.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('StremioSessionHub foreground route & detail tracking', () {
    test(
      'begin/endForegroundRoute is balanced, idempotent on underflow, and notifies only at edges',
      () {
        final StremioSessionHub hub = StremioSessionHub.forTesting(
          gate: () => true,
        );
        addTearDown(hub.disposeForTesting);

        int notifications = 0;
        hub.addListener(() => notifications++);

        expect(hub.hasForegroundRoute, isFalse);

        // Underflow is ignored without notifying.
        hub.endForegroundRoute();
        expect(hub.hasForegroundRoute, isFalse);
        expect(notifications, 0);

        // Nested 0 -> 1 -> 2 -> 1 -> 0 only notifies at 0->1 and 1->0.
        hub.beginForegroundRoute();
        expect(hub.hasForegroundRoute, isTrue);
        expect(notifications, 1);

        hub.beginForegroundRoute();
        expect(hub.hasForegroundRoute, isTrue);
        expect(notifications, 1);

        hub.endForegroundRoute();
        expect(hub.hasForegroundRoute, isTrue);
        expect(notifications, 1);

        hub.endForegroundRoute();
        expect(hub.hasForegroundRoute, isFalse);
        expect(notifications, 2);

        hub.endForegroundRoute();
        expect(hub.hasForegroundRoute, isFalse);
        expect(notifications, 2);
      },
    );

    test('runForegroundRoute always releases even when body throws', () async {
      final StremioSessionHub hub = StremioSessionHub.forTesting(
        gate: () => true,
      );
      addTearDown(hub.disposeForTesting);

      await expectLater(
        hub.runForegroundRoute<void>(() async {
          expect(hub.hasForegroundRoute, isTrue);
          throw StateError('boom');
        }),
        throwsStateError,
      );

      expect(hub.hasForegroundRoute, isFalse);
    });

    test(
      'registerActiveDetailVideo tracks nested ids and disposer is idempotent',
      () {
        final StremioSessionHub hub = StremioSessionHub.forTesting(
          gate: () => true,
        );
        addTearDown(hub.disposeForTesting);

        const String ep1 = 'stremio:series:tt123:1:1';
        const String ep2 = 'stremio:series:tt123:1:2';
        final VoidCallback clearA = hub.registerActiveDetailVideo(ep1);
        final VoidCallback clearB = hub.registerActiveDetailVideo(ep1);
        final VoidCallback clearC = hub.registerActiveDetailVideo(ep2);

        expect(hub.isDetailOpenFor(ep1), isTrue);
        expect(hub.isDetailOpenFor(ep2), isTrue);

        // Removing once leaves the second registration for ep1 intact.
        clearA();
        clearA();
        expect(hub.isDetailOpenFor(ep1), isTrue);

        clearB();
        expect(hub.isDetailOpenFor(ep1), isFalse);
        expect(hub.isDetailOpenFor(ep2), isTrue);

        clearC();
        expect(hub.isDetailOpenFor(ep2), isFalse);
      },
    );

    test('resetForTesting clears foreground counter and active detail ids', () {
      final StremioSessionHub hub = StremioSessionHub.forTesting(
        gate: () => true,
      );
      addTearDown(hub.disposeForTesting);

      hub.beginForegroundRoute();
      hub.registerActiveDetailVideo('stremio:movie:tt999');
      expect(hub.hasForegroundRoute, isTrue);
      expect(hub.isDetailOpenFor('stremio:movie:tt999'), isTrue);

      hub.resetForTesting();
      expect(hub.hasForegroundRoute, isFalse);
      expect(hub.isDetailOpenFor('stremio:movie:tt999'), isFalse);
    });

    testWidgets(
      'cold-start video/last flow suppresses shelves while detail is pushed and resumes on pop',
      (WidgetTester tester) async {
        final StremioSessionHub hub = StremioSessionHub.forTesting(
          gate: () => true,
        );
        addTearDown(hub.disposeForTesting);

        int shelfStarts = 0;
        int shelfCancels = 0;
        bool shelfRunning = false;

        // Cold-start deep link acquires foreground guard before switching to
        // / mounting the Stremio tab and pushing the detail page.
        hub.beginForegroundRoute();

        final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: _SimulatedBrowseTab(
              hub: hub,
              onStartShelves: () {
                if (shelfRunning) return;
                shelfRunning = true;
                shelfStarts++;
              },
              onStopShelves: () {
                if (!shelfRunning) return;
                shelfRunning = false;
                shelfCancels++;
              },
            ),
          ),
        );
        await tester.pump();
        expect(shelfStarts, 0);
        expect(shelfCancels, 0);

        final Completer<void> detailDone = Completer<void>();
        final VoidCallback clearDetail = hub.registerActiveDetailVideo(
          'stremio:series:tt1:3:2',
        );
        navKey.currentState!
            .push<void>(
              MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Text('detail-sheet')),
              ),
            )
            .whenComplete(() {
              clearDetail();
              hub.endForegroundRoute();
              detailDone.complete();
            });
        // Transition flips TickerMode on underlying browse route true -> false.
        await tester.pumpAndSettle();
        expect(find.text('detail-sheet'), findsOneWidget);
        expect(shelfStarts, 0);
        expect(shelfCancels, 0);
        expect(hub.isDetailOpenFor('stremio:series:tt1:3:2'), isTrue);

        // Pop detail route: guard releases, TickerMode flips false -> true,
        // and shelves start cleanly without getting stuck blank.
        navKey.currentState!.pop();
        await tester.pumpAndSettle();
        await detailDone.future;

        expect(hub.hasForegroundRoute, isFalse);
        expect(hub.isDetailOpenFor('stremio:series:tt1:3:2'), isFalse);
        expect(shelfStarts, 1);
        expect(shelfCancels, 0);
      },
    );
  });
}

class _SimulatedBrowseTab extends StatefulWidget {
  const _SimulatedBrowseTab({
    required this.hub,
    required this.onStartShelves,
    required this.onStopShelves,
  });

  final StremioSessionHub hub;
  final VoidCallback onStartShelves;
  final VoidCallback onStopShelves;

  @override
  State<_SimulatedBrowseTab> createState() => _SimulatedBrowseTabState();
}

class _SimulatedBrowseTabState extends State<_SimulatedBrowseTab> {
  bool _visible = true;

  @override
  void initState() {
    super.initState();
    widget.hub.addListener(_onHubChanged);
    _pumpShelves();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bool visible = TickerMode.of(context);
    if (visible == _visible) return;
    _visible = visible;
    if (!visible) {
      widget.onStopShelves();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_visible) return;
      _pumpShelves();
    });
  }

  void _onHubChanged() {
    if (!mounted) return;
    if (widget.hub.hasForegroundRoute) {
      widget.onStopShelves();
    }
    _pumpShelves();
  }

  void _pumpShelves() {
    if (!mounted || !_visible || widget.hub.hasForegroundRoute) return;
    widget.onStartShelves();
  }

  @override
  void dispose() {
    widget.hub.removeListener(_onHubChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: Text('browse'));
}

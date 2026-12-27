import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/touch_gestures/touch_gesture_types.dart';
import 'package:fushi/src/media/touch_gestures_ui/swipe_lookup_overlay_widgets.dart';
import 'package:fushi/src/pages/implementations/reader_fushi_page.dart'
    show readerPopupVerticalWriting;
import 'package:fushi/src/reader/touch_gestures_ui/reader_swipe_lookup_overlay.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Widget harness({
    required ValueNotifier<ReaderSwipeLookupOverlayState?> notifier,
    required Size size,
    EdgeInsets viewPadding = EdgeInsets.zero,
    double topChromeInset = 0,
    double bottomReserve = 0,
    ThemeData? theme,
    ValueChanged<Rect?>? onWordRect,
    VoidCallback? onUnderlyingTap,
  }) {
    return MaterialApp(
      theme: theme ?? ThemeData.light(useMaterial3: true),
      home: MediaQuery(
        data: MediaQueryData(size: size, viewPadding: viewPadding),
        child: Scaffold(
          body: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onUnderlyingTap,
                child: const SizedBox.expand(
                  key: ValueKey<String>('underlying-target'),
                ),
              ),
              ReaderSwipeLookupOverlay(
                stateListenable: notifier,
                topChromeInset: topChromeInset,
                bottomReserve: bottomReserve,
                onActiveWordRectChanged: onWordRect ?? (_) {},
              ),
            ],
          ),
        ),
      ),
    );
  }

  group('computeReaderSwipeLookupLayout symmetry', () {
    test('landscape left cutout and right cutout remain 100% symmetric', () {
      final ReaderSwipeLookupLayout leftCutout = computeReaderSwipeLookupLayout(
        screenSize: const Size(844, 390),
        viewPaddingLeft: 44,
        viewPaddingRight: 0,
        viewPaddingTop: 0,
        viewPaddingBottom: 21,
        topChromeInset: 0,
        bottomReserve: 48,
        position: SwipeLookupFloatingStripPosition.upperThird,
        estimatedStripHeight: 120,
      );
      final ReaderSwipeLookupLayout rightCutout =
          computeReaderSwipeLookupLayout(
            screenSize: const Size(844, 390),
            viewPaddingLeft: 0,
            viewPaddingRight: 44,
            viewPaddingTop: 0,
            viewPaddingBottom: 21,
            topChromeInset: 0,
            bottomReserve: 48,
            position: SwipeLookupFloatingStripPosition.upperThird,
            estimatedStripHeight: 120,
          );

      expect(leftCutout.stripRect, rightCutout.stripRect);
      expect(leftCutout.stripRect.left, 844 - leftCutout.stripRect.right);
      expect(leftCutout.horizontalMargin, 56);
      expect(leftCutout.isCompactHeight, isTrue);
      expect(leftCutout.maxLines, 3);
      expect(
        leftCutout.stripRect.bottom,
        lessThanOrEqualTo(leftCutout.safeBottom),
      );
    });

    test('all 3 positions stay strictly inside safeTop..safeBottom', () {
      for (final SwipeLookupFloatingStripPosition pos
          in SwipeLookupFloatingStripPosition.values) {
        final ReaderSwipeLookupLayout layout = computeReaderSwipeLookupLayout(
          screenSize: const Size(412, 915),
          viewPaddingLeft: 0,
          viewPaddingRight: 0,
          viewPaddingTop: 32,
          viewPaddingBottom: 24,
          topChromeInset: 48,
          bottomReserve: 72,
          position: pos,
          estimatedStripHeight: 140,
        );
        expect(layout.stripRect.top, greaterThanOrEqualTo(layout.safeTop));
        expect(layout.stripRect.bottom, lessThanOrEqualTo(layout.safeBottom));
        expect(
          layout.cancelAboveStrip,
          pos == SwipeLookupFloatingStripPosition.bottom,
        );
      }
    });
  });

  group('ReaderSwipeLookupOverlay widget behavior', () {
    testWidgets('inline mode with all indicators disabled paints nothing', (
      WidgetTester tester,
    ) async {
      final ValueNotifier<ReaderSwipeLookupOverlayState?> notifier =
          ValueNotifier<ReaderSwipeLookupOverlayState?>(
            const ReaderSwipeLookupOverlayState(
              sentence: 'Hello world',
              graphemeStart: 0,
              graphemeEnd: 5,
              tokenIndex: 0,
              tokenCount: 2,
              showMiniStrip: false,
              style: SwipeLookupHighlightStyle.pill,
              color: SwipeLookupHighlightColor.amber,
              showPeekOffsetBadge: false,
              showEdgeIndicator: false,
              showCancelPill: false,
              peekCueOffset: -1,
              edgeDirection: 1,
              edgeTension: 0.8,
              isCancelling: true,
            ),
          );
      addTearDown(notifier.dispose);

      await tester.pumpWidget(
        harness(notifier: notifier, size: const Size(412, 915)),
      );
      expect(
        find.byKey(const ValueKey<String>('reader-swipe-lookup-mini-strip')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('reader-swipe-lookup-peek-badge')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('reader-swipe-lookup-cancel-pill')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('reader-swipe-lookup-edge-next')),
        findsNothing,
      );
    });

    testWidgets(
      'pinned mini-strip uses IgnorePointer and renders OLED theme cleanly',
      (WidgetTester tester) async {
        int taps = 0;
        Rect? reportedRect;
        final ValueNotifier<ReaderSwipeLookupOverlayState?>
        notifier = ValueNotifier<ReaderSwipeLookupOverlayState?>(
          const ReaderSwipeLookupOverlayState(
            sentence:
                'This is a deliberately long sentence meant to span multiple lines inside the compact landscape floating strip so auto framing keeps the active word visible.',
            graphemeStart: 120,
            graphemeEnd: 126,
            tokenIndex: 18,
            tokenCount: 25,
            showMiniStrip: true,
            pinnedForPopup: true,
            style: SwipeLookupHighlightStyle.pill,
            color: SwipeLookupHighlightColor.amber,
            chapterLabel: 'Chapter 2',
          ),
        );
        addTearDown(notifier.dispose);

        await tester.pumpWidget(
          harness(
            notifier: notifier,
            size: const Size(844, 390),
            viewPadding: const EdgeInsets.only(left: 44, bottom: 21),
            bottomReserve: 48,
            theme: ThemeData.dark(
              useMaterial3: true,
            ).copyWith(scaffoldBackgroundColor: Colors.black),
            onWordRect: (Rect? r) => reportedRect = r,
            onUnderlyingTap: () => taps++,
          ),
        );
        await tester.pump();

        final Finder strip = find.byKey(
          const ValueKey<String>('reader-swipe-lookup-mini-strip'),
        );
        expect(strip, findsOneWidget);
        expect(find.text('Chapter 2'), findsOneWidget);
        // Active word rect reported strictly inside strip bounds.
        expect(reportedRect, isNotNull);
        final Rect stripBounds = tester.getRect(strip);
        expect(reportedRect!.top, greaterThanOrEqualTo(stripBounds.top - 1));
        expect(reportedRect!.bottom, lessThanOrEqualTo(stripBounds.bottom + 1));

        // Tap directly on the pinned strip passes straight through.
        await tester.tapAt(stripBounds.center);
        expect(taps, 1);

        // Shared widgets remain accessible.
        expect(
          SwipeLookupPaintLayer.values,
          containsAll(<SwipeLookupPaintLayer>[
            SwipeLookupPaintLayer.backdrop,
            SwipeLookupPaintLayer.foreground,
          ]),
        );
      },
    );

    testWidgets('shows peek, edge, and cancel badges when active', (
      WidgetTester tester,
    ) async {
      final ValueNotifier<ReaderSwipeLookupOverlayState?> notifier =
          ValueNotifier<ReaderSwipeLookupOverlayState?>(
            const ReaderSwipeLookupOverlayState(
              sentence: 'Short test sentence.',
              graphemeStart: 0,
              graphemeEnd: 5,
              tokenIndex: 0,
              tokenCount: 3,
              showMiniStrip: true,
              style: SwipeLookupHighlightStyle.underline,
              color: SwipeLookupHighlightColor.cyan,
              peekCueOffset: -2,
              edgeDirection: 1,
              edgeTension: 0.7,
              isCancelling: true,
            ),
          );
      addTearDown(notifier.dispose);

      await tester.pumpWidget(
        harness(
          notifier: notifier,
          size: const Size(412, 915),
          viewPadding: const EdgeInsets.only(top: 28, bottom: 20),
          bottomReserve: 64,
        ),
      );
      await tester.pump();

      expect(
        find.byKey(const ValueKey<String>('reader-swipe-lookup-peek-badge')),
        findsOneWidget,
      );
      expect(find.text('-2'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('reader-swipe-lookup-edge-next')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('reader-swipe-lookup-cancel-pill')),
        findsOneWidget,
      );
    });

    testWidgets(
      'bottom position with glass theme separates Peek and Cancel badges without overlap',
      (WidgetTester tester) async {
        final ValueNotifier<ReaderSwipeLookupOverlayState?> notifier =
            ValueNotifier<ReaderSwipeLookupOverlayState?>(
              const ReaderSwipeLookupOverlayState(
                sentence: 'Bottom anchored glass strip test.',
                graphemeStart: 0,
                graphemeEnd: 6,
                tokenIndex: 0,
                tokenCount: 5,
                showMiniStrip: true,
                stripPosition: SwipeLookupFloatingStripPosition.bottom,
                style: SwipeLookupHighlightStyle.outline,
                color: SwipeLookupHighlightColor.lime,
                peekCueOffset: 1,
                isCancelling: true,
              ),
            );
        addTearDown(notifier.dispose);

        await tester.pumpWidget(
          harness(
            notifier: notifier,
            size: const Size(412, 915),
            viewPadding: const EdgeInsets.only(top: 28, bottom: 20),
            bottomReserve: 64,
            theme: ThemeData.dark(
              useMaterial3: true,
            ).copyWith(platform: TargetPlatform.iOS),
          ),
        );
        await tester.pump();

        final Finder peekFinder = find.byKey(
          const ValueKey<String>('reader-swipe-lookup-peek-badge'),
        );
        final Finder cancelFinder = find.byKey(
          const ValueKey<String>('reader-swipe-lookup-cancel-pill'),
        );
        expect(peekFinder, findsOneWidget);
        expect(cancelFinder, findsOneWidget);
        final Rect peekRect = tester.getRect(peekFinder);
        final Rect cancelRect = tester.getRect(cancelFinder);
        expect(peekRect.bottom, lessThanOrEqualTo(cancelRect.top + 1.0));
      },
    );
  });

  group('readerPopupVerticalWriting forceHorizontalAnchor', () {
    test(
      'forces horizontal anchoring for vertical EPUB and vertical Lyrics',
      () {
        expect(
          readerPopupVerticalWriting(
            lyricsMode: false,
            lyricsVerticalWriting: false,
            writingMode: 'vertical-rl',
            forceHorizontalAnchor: false,
          ),
          isTrue,
        );
        expect(
          readerPopupVerticalWriting(
            lyricsMode: false,
            lyricsVerticalWriting: false,
            writingMode: 'vertical-rl',
            forceHorizontalAnchor: true,
          ),
          isFalse,
        );
        expect(
          readerPopupVerticalWriting(
            lyricsMode: true,
            lyricsVerticalWriting: true,
            writingMode: 'horizontal-tb',
            forceHorizontalAnchor: false,
          ),
          isTrue,
        );
        expect(
          readerPopupVerticalWriting(
            lyricsMode: true,
            lyricsVerticalWriting: true,
            writingMode: 'horizontal-tb',
            forceHorizontalAnchor: true,
          ),
          isFalse,
        );
      },
    );
  });
}

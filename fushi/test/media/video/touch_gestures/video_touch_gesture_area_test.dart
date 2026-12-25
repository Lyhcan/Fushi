import 'package:fushi/src/media/video/touch_gestures/video_touch_gesture_area.dart';
import 'package:test/test.dart';

void main() {
  group('NormalizedRect clamping and bounds', () {
    test(
      'clamps coordinates to [0, 1] and enforces minimum 0.08x0.08 span',
      () {
        final NormalizedRect tiny = NormalizedRect.clamped(
          left: 0.2,
          top: 0.3,
          right: 0.21,
          bottom: 0.32,
        );
        expect(tiny.left, closeTo(0.2, 1e-9));
        expect(tiny.top, closeTo(0.3, 1e-9));
        expect(tiny.width, closeTo(kVideoTouchMinFreeRectSpan, 1e-9));
        expect(tiny.height, closeTo(kVideoTouchMinFreeRectSpan, 1e-9));

        // Near the far edge (1.0): shifts left/top inward to preserve min span.
        final NormalizedRect nearEdge = NormalizedRect.clamped(
          left: 0.97,
          top: 0.99,
          right: 1.5,
          bottom: 2.0,
        );
        expect(nearEdge.right, 1.0);
        expect(nearEdge.bottom, 1.0);
        expect(nearEdge.left, closeTo(0.92, 1e-9));
        expect(nearEdge.top, closeTo(0.92, 1e-9));

        // Inverted coordinates normalize cleanly.
        final NormalizedRect inverted = NormalizedRect.clamped(
          left: 0.8,
          top: 0.7,
          right: 0.2,
          bottom: 0.1,
        );
        expect(inverted.left, closeTo(0.2, 1e-9));
        expect(inverted.right, closeTo(0.8, 1e-9));
        expect(inverted.top, closeTo(0.1, 1e-9));
        expect(inverted.bottom, closeTo(0.7, 1e-9));

        // Non-finite values sanitize safely.
        final NormalizedRect nonFinite = NormalizedRect.clamped(
          left: double.nan,
          top: double.negativeInfinity,
          right: double.infinity,
          bottom: double.nan,
        );
        expect(nonFinite, NormalizedRect.fullScreen);
      },
    );
  });

  group('Grid presets, L-shape, U-shape, and discontinuous cells', () {
    test('supports all standard presets (2, 3, 4, 6, 8, 12 cells)', () {
      expect(
        kVideoTouchGridPresets.map((VideoTouchGridPreset p) => p.cellCount),
        <int>[2, 3, 4, 6, 8, 12],
      );
      for (final VideoTouchGridPreset preset in kVideoTouchGridPresets) {
        final VideoTouchGestureArea full = VideoTouchGestureArea.grid(
          rows: preset.rows,
          cols: preset.cols,
          cells: <VideoTouchGridCell>[
            for (int r = 0; r < preset.rows; r++)
              for (int c = 0; c < preset.cols; c++) VideoTouchGridCell(r, c),
          ],
        );
        expect(full.toRects(), <NormalizedRect>[NormalizedRect.fullScreen]);
        expect(full.containsPoint(0.0, 0.0), isTrue);
        expect(full.containsPoint(1.0, 1.0), isTrue);
      }
    });

    test('L-shape decomposes into exactly 2 exact rects (ignores notch)', () {
      final VideoTouchGestureArea lShape = VideoTouchGestureArea.grid(
        rows: 2,
        cols: 2,
        cells: const <VideoTouchGridCell>[
          VideoTouchGridCell(0, 0),
          VideoTouchGridCell(1, 0),
          VideoTouchGridCell(1, 1),
        ],
      );
      expect(lShape.toRects().length, 2);
      // Selected cells hit.
      expect(lShape.containsPoint(0.25, 0.25), isTrue);
      expect(lShape.containsPoint(0.25, 0.75), isTrue);
      expect(lShape.containsPoint(0.75, 0.75), isTrue);
      // Empty notch (0, 1) misses.
      expect(lShape.containsPoint(0.75, 0.25), isFalse);
      // Out of bounds / NaN miss.
      expect(lShape.containsPoint(-0.01, 0.5), isFalse);
      expect(lShape.containsPoint(1.01, 0.5), isFalse);
      expect(lShape.containsPoint(double.nan, 0.5), isFalse);
    });

    test('U-shape decomposes into 3 rects and misses center top cutout', () {
      final VideoTouchGestureArea uShape = VideoTouchGestureArea.grid(
        rows: 2,
        cols: 3,
        cells: const <VideoTouchGridCell>[
          VideoTouchGridCell(0, 0),
          VideoTouchGridCell(0, 2),
          VideoTouchGridCell(1, 0),
          VideoTouchGridCell(1, 1),
          VideoTouchGridCell(1, 2),
        ],
      );
      expect(uShape.toRects().length, 3);
      expect(uShape.containsPoint(0.5, 0.25), isFalse);
      expect(uShape.containsPoint(0.5, 0.75), isTrue);
    });

    test('non-contiguous checkerboard keeps cells separate', () {
      final VideoTouchGestureArea checker = VideoTouchGestureArea.grid(
        rows: 2,
        cols: 2,
        cells: const <VideoTouchGridCell>[
          VideoTouchGridCell(0, 0),
          VideoTouchGridCell(1, 1),
        ],
      );
      expect(checker.toRects().length, 2);
      expect(checker.containsPoint(0.25, 0.25), isTrue);
      expect(checker.containsPoint(0.75, 0.25), isFalse);
      expect(checker.containsPoint(0.25, 0.75), isFalse);
      expect(checker.containsPoint(0.75, 0.75), isTrue);
    });

    test('rejects empty cell selection in direct factory', () {
      expect(
        () => VideoTouchGestureArea.grid(
          rows: 2,
          cols: 2,
          cells: const <VideoTouchGridCell>[],
        ),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  group('Boundary hit-testing and exact intersections', () {
    test('touching halves never double-hit at x = 0.5 and never intersect', () {
      final VideoTouchGestureArea left = VideoTouchGestureArea.grid(
        rows: 1,
        cols: 2,
        cells: const <VideoTouchGridCell>[VideoTouchGridCell(0, 0)],
      );
      final VideoTouchGestureArea right = VideoTouchGestureArea.grid(
        rows: 1,
        cols: 2,
        cells: const <VideoTouchGridCell>[VideoTouchGridCell(0, 1)],
      );

      expect(left.containsPoint(0.0, 0.5), isTrue);
      expect(left.containsPoint(0.5, 0.5), isFalse);
      expect(right.containsPoint(0.5, 0.5), isTrue);
      expect(right.containsPoint(1.0, 0.5), isTrue);
      expect(left.intersectionsWith(right), isEmpty);
      expect(left.overlaps(right), isFalse);
    });

    test('FreeRect x FreeRect exact intersection and touching edge', () {
      final VideoTouchGestureArea a = VideoTouchGestureArea.freeRect(
        NormalizedRect.clamped(left: 0.1, top: 0.2, right: 0.6, bottom: 0.8),
      );
      final VideoTouchGestureArea b = VideoTouchGestureArea.freeRect(
        NormalizedRect.clamped(left: 0.4, top: 0.5, right: 0.9, bottom: 0.9),
      );
      expect(a.intersectionsWith(b), <NormalizedRect>[
        NormalizedRect.rawClamped(left: 0.4, top: 0.5, right: 0.6, bottom: 0.8),
      ]);

      final VideoTouchGestureArea touching = VideoTouchGestureArea.freeRect(
        NormalizedRect.clamped(left: 0.6, top: 0.2, right: 0.9, bottom: 0.8),
      );
      expect(a.intersectionsWith(touching), isEmpty);
    });

    test('L-Grid x FreeRect returns exact overlap excluding empty notch', () {
      final VideoTouchGestureArea lShape = VideoTouchGestureArea.grid(
        rows: 2,
        cols: 2,
        cells: const <VideoTouchGridCell>[
          VideoTouchGridCell(0, 0),
          VideoTouchGridCell(1, 0),
          VideoTouchGridCell(1, 1),
        ],
      );
      // Free rect strictly inside the empty notch (0, 1).
      final VideoTouchGestureArea notchOnly = VideoTouchGestureArea.freeRect(
        NormalizedRect.clamped(left: 0.6, top: 0.1, right: 0.9, bottom: 0.4),
      );
      expect(lShape.intersectionsWith(notchOnly), isEmpty);

      // Free rect spanning across both bottom cells and the empty notch.
      final VideoTouchGestureArea cross = VideoTouchGestureArea.freeRect(
        NormalizedRect.clamped(left: 0.6, top: 0.25, right: 0.9, bottom: 0.75),
      );
      expect(lShape.intersectionsWith(cross), <NormalizedRect>[
        NormalizedRect.rawClamped(
          left: 0.6,
          top: 0.5,
          right: 0.9,
          bottom: 0.75,
        ),
      ]);
    });

    test('Grid x Grid across different dimensions (2x3 x 3x4)', () {
      final VideoTouchGestureArea g2x3 = VideoTouchGestureArea.grid(
        rows: 2,
        cols: 3,
        cells: const <VideoTouchGridCell>[VideoTouchGridCell(0, 1)],
      );
      final VideoTouchGestureArea g3x4 = VideoTouchGestureArea.grid(
        rows: 3,
        cols: 4,
        cells: const <VideoTouchGridCell>[
          VideoTouchGridCell(0, 1),
          VideoTouchGridCell(0, 2),
        ],
      );
      // g2x3 cell (0,1) is [1/3..2/3, 0..1/2]
      // g3x4 cells (0,1..2) are [1/4..3/4, 0..1/3]
      final List<NormalizedRect> hits = g2x3.intersectionsWith(g3x4);
      expect(hits.length, 1);
      expect(hits.single.left, closeTo(1 / 3, 1e-9));
      expect(hits.single.right, closeTo(2 / 3, 1e-9));
      expect(hits.single.top, closeTo(0.0, 1e-9));
      expect(hits.single.bottom, closeTo(1 / 3, 1e-9));
    });
  });

  group('Horizontal mirroring and JSON round-trip', () {
    test(
      'mirrors FreeRect and L-Grid horizontally; double mirror is identity',
      () {
        final VideoTouchGestureArea rect = VideoTouchGestureArea.freeRect(
          NormalizedRect.clamped(left: 0.1, top: 0.2, right: 0.35, bottom: 0.7),
        );
        final VideoTouchGestureArea mirroredRect = rect.mirrorHorizontally();
        expect(mirroredRect.freeRect!.left, closeTo(0.65, 1e-9));
        expect(mirroredRect.freeRect!.right, closeTo(0.9, 1e-9));
        expect(mirroredRect.freeRect!.top, closeTo(0.2, 1e-9));
        expect(mirroredRect.freeRect!.bottom, closeTo(0.7, 1e-9));
        expect(mirroredRect.mirrorHorizontally(), rect);

        final VideoTouchGestureArea lShape = VideoTouchGestureArea.grid(
          rows: 2,
          cols: 3,
          cells: const <VideoTouchGridCell>[
            VideoTouchGridCell(0, 0),
            VideoTouchGridCell(1, 0),
            VideoTouchGridCell(1, 1),
          ],
        );
        final VideoTouchGestureArea mirroredL = lShape.mirrorHorizontally();
        expect(mirroredL.cells, <VideoTouchGridCell>[
          const VideoTouchGridCell(0, 2),
          const VideoTouchGridCell(1, 1),
          const VideoTouchGridCell(1, 2),
        ]);
        expect(mirroredL.mirrorHorizontally(), lShape);
      },
    );

    test('preserves unknown JSON fields and tolerates corrupt input', () {
      final VideoTouchGestureArea parsed = VideoTouchGestureArea.fromJson(
        <String, Object?>{
          'mode': 'grid',
          'rows': 2,
          'cols': 2,
          'cells': <Map<String, int>>[
            <String, int>{'r': 0, 'c': 1},
          ],
          'futureShapeHint': 'rounded',
        },
      );
      expect(parsed.unknownFields['futureShapeHint'], 'rounded');
      expect(parsed.toJson()['futureShapeHint'], 'rounded');
      expect(
        VideoTouchGestureArea.fromJson('not-a-map'),
        VideoTouchGestureArea.fullScreen,
      );
      expect(
        VideoTouchGestureArea.fromJson(<String, Object?>{
          'mode': 'grid',
          'rows': 2,
          'cols': 2,
          'cells': const <Object?>[],
        }),
        VideoTouchGestureArea.fullScreen,
      );
    });
  });
}

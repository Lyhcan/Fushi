import 'dart:math' as math;

import 'package:meta/meta.dart';

/// Minimum normalized width and height for free-rectangle touch areas.
const double kVideoTouchMinFreeRectSpan = 0.08;

/// Minimum supported grid rows/columns.
const int kVideoTouchGridMinDim = 1;

/// Maximum supported grid rows/columns (6×6 = 36 cells, fits safely in bitmask).
const int kVideoTouchGridMaxDim = 6;

const double _kGeometryEpsilon = 1e-9;

double _snapBoundaryNoise(double value) {
  if (value.abs() <= 1e-12) return 0.0;
  if ((value - 1.0).abs() <= 1e-12) return 1.0;
  return value;
}

/// Supported quick-pick grid presets for the visual editor.
@immutable
class VideoTouchGridPreset {
  const VideoTouchGridPreset({required this.rows, required this.cols});

  final int rows;
  final int cols;

  int get cellCount => rows * cols;

  @override
  bool operator ==(Object other) =>
      other is VideoTouchGridPreset && other.rows == rows && other.cols == cols;

  @override
  int get hashCode => Object.hash(rows, cols);

  @override
  String toString() => '${rows}x$cols';
}

/// Standard grid presets (2, 3, 4, 6, 8, and 12 cells).
const List<VideoTouchGridPreset> kVideoTouchGridPresets =
    <VideoTouchGridPreset>[
      VideoTouchGridPreset(rows: 1, cols: 2),
      VideoTouchGridPreset(rows: 1, cols: 3),
      VideoTouchGridPreset(rows: 2, cols: 2),
      VideoTouchGridPreset(rows: 2, cols: 3),
      VideoTouchGridPreset(rows: 2, cols: 4),
      VideoTouchGridPreset(rows: 3, cols: 4),
    ];

/// Editor `-` / `+` grid presets (2, 4, 6, 8, and 12 cells).
const List<VideoTouchGridPreset> kVideoTouchEditorGridPresets =
    <VideoTouchGridPreset>[
      VideoTouchGridPreset(rows: 1, cols: 2),
      VideoTouchGridPreset(rows: 2, cols: 2),
      VideoTouchGridPreset(rows: 2, cols: 3),
      VideoTouchGridPreset(rows: 2, cols: 4),
      VideoTouchGridPreset(rows: 3, cols: 4),
    ];

/// Pure-Dart 2D point (replaces `dart:ui`'s `Offset` in domain layer).
@immutable
class NormalizedPoint {
  const NormalizedPoint(this.x, this.y);

  final double x;
  final double y;

  @override
  bool operator ==(Object other) =>
      other is NormalizedPoint && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);

  @override
  String toString() => 'NormalizedPoint($x, $y)';
}

/// Normalized rectangle in `[0.0, 1.0]` screen coordinates.
@immutable
class NormalizedRect {
  const NormalizedRect._(this.left, this.top, this.right, this.bottom);

  /// Full video surface (`0.0..1.0` on both axes).
  static const NormalizedRect fullScreen = NormalizedRect._(0.0, 0.0, 1.0, 1.0);

  /// Constructs a clamped rectangle enforcing `[0.0, 1.0]` bounds and
  /// [minSpan] minimum width/height (defaulting to [kVideoTouchMinFreeRectSpan]).
  factory NormalizedRect.clamped({
    required double left,
    required double top,
    required double right,
    required double bottom,
    double minSpan = kVideoTouchMinFreeRectSpan,
  }) {
    final double safeMinSpan = minSpan.isFinite
        ? minSpan.clamp(0.0, 1.0)
        : kVideoTouchMinFreeRectSpan;
    final (double l, double r) = _clampAxis(left, right, minSpan: safeMinSpan);
    final (double t, double b) = _clampAxis(top, bottom, minSpan: safeMinSpan);
    return NormalizedRect._(l, t, r, b);
  }

  /// Constructs a clamped rectangle without enforcing a minimum span (used for
  /// exact grid cells and geometric intersection results).
  factory NormalizedRect.rawClamped({
    required double left,
    required double top,
    required double right,
    required double bottom,
  }) => NormalizedRect.clamped(
    left: left,
    top: top,
    right: right,
    bottom: bottom,
    minSpan: 0.0,
  );

  static (double, double) _clampAxis(
    double rawStart,
    double rawEnd, {
    required double minSpan,
  }) {
    double start = rawStart.isFinite ? rawStart : 0.0;
    double end = rawEnd.isFinite ? rawEnd : 1.0;
    if (start > end) {
      final double tmp = start;
      start = end;
      end = tmp;
    }
    start = start.clamp(0.0, 1.0);
    end = end.clamp(0.0, 1.0);
    if (end - start < minSpan) {
      end = (start + minSpan).clamp(0.0, 1.0);
      if (end - start < minSpan) {
        start = (end - minSpan).clamp(0.0, 1.0);
      }
    }
    return (_snapBoundaryNoise(start), _snapBoundaryNoise(end));
  }

  final double left;
  final double top;
  final double right;
  final double bottom;

  double get width => right - left;
  double get height => bottom - top;
  double get area => width * height;

  /// Hit-test using half-open upper edges except at `1.0` so touching borders
  /// (e.g. `0.0..0.5` and `0.5..1.0`) never double-match a single point.
  bool containsPoint(double nx, double ny) {
    if (!nx.isFinite || !ny.isFinite) return false;
    if (nx < 0.0 || nx > 1.0 || ny < 0.0 || ny > 1.0) return false;
    final bool inX =
        nx >= left - _kGeometryEpsilon &&
        (nx < right - _kGeometryEpsilon ||
            (right >= 1.0 - _kGeometryEpsilon && nx <= 1.0) ||
            (right < 1.0 - _kGeometryEpsilon && nx < right));
    final bool inY =
        ny >= top - _kGeometryEpsilon &&
        (ny < bottom - _kGeometryEpsilon ||
            (bottom >= 1.0 - _kGeometryEpsilon && ny <= 1.0) ||
            (bottom < 1.0 - _kGeometryEpsilon && ny < bottom));
    return inX && inY;
  }

  /// Exact intersection rectangle, or `null` when disjoint or touching only
  /// along an edge/corner (area must be strictly positive beyond epsilon).
  NormalizedRect? intersectionWith(NormalizedRect other) {
    final double l = math.max(left, other.left);
    final double t = math.max(top, other.top);
    final double r = math.min(right, other.right);
    final double b = math.min(bottom, other.bottom);
    if ((r - l) <= _kGeometryEpsilon || (b - t) <= _kGeometryEpsilon) {
      return null;
    }
    return NormalizedRect.rawClamped(left: l, top: t, right: r, bottom: b);
  }

  /// Mirrors the rectangle horizontally (`left ↔ 1 - right`).
  NormalizedRect mirrorHorizontally() => NormalizedRect.rawClamped(
    left: 1.0 - right,
    top: top,
    right: 1.0 - left,
    bottom: bottom,
  );

  /// Approximate geometric equality within epsilon.
  bool closeTo(NormalizedRect other, {double tolerance = _kGeometryEpsilon}) =>
      (left - other.left).abs() <= tolerance &&
      (top - other.top).abs() <= tolerance &&
      (right - other.right).abs() <= tolerance &&
      (bottom - other.bottom).abs() <= tolerance;

  Map<String, Object?> toJson() => <String, Object?>{
    'left': left,
    'top': top,
    'right': right,
    'bottom': bottom,
  };

  static NormalizedRect? tryFromJson(
    Object? raw, {
    double minSpan = kVideoTouchMinFreeRectSpan,
  }) {
    if (raw is! Map) return null;
    final Object? l = raw['left'];
    final Object? t = raw['top'];
    final Object? r = raw['right'];
    final Object? b = raw['bottom'];
    if (l is! num || t is! num || r is! num || b is! num) return null;
    return NormalizedRect.clamped(
      left: l.toDouble(),
      top: t.toDouble(),
      right: r.toDouble(),
      bottom: b.toDouble(),
      minSpan: minSpan,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is NormalizedRect &&
      (left - other.left).abs() <= _kGeometryEpsilon &&
      (top - other.top).abs() <= _kGeometryEpsilon &&
      (right - other.right).abs() <= _kGeometryEpsilon &&
      (bottom - other.bottom).abs() <= _kGeometryEpsilon;

  @override
  int get hashCode => Object.hash(
    (left * 1e6).round(),
    (top * 1e6).round(),
    (right * 1e6).round(),
    (bottom * 1e6).round(),
  );

  @override
  String toString() => 'NormalizedRect($left, $top, $right, $bottom)';
}

/// Zero-based `(row, col)` cell coordinate in a touch gesture grid.
@immutable
class VideoTouchGridCell implements Comparable<VideoTouchGridCell> {
  const VideoTouchGridCell(this.row, this.col);

  final int row;
  final int col;

  @override
  int compareTo(VideoTouchGridCell other) {
    final int byRow = row.compareTo(other.row);
    if (byRow != 0) return byRow;
    return col.compareTo(other.col);
  }

  Map<String, int> toJson() => <String, int>{'r': row, 'c': col};

  static VideoTouchGridCell? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final Object? r = raw['r'];
    final Object? c = raw['c'];
    if (r is! num || c is! num) return null;
    final int ri = r.toInt();
    final int ci = c.toInt();
    if (ri < 0 || ci < 0) return null;
    return VideoTouchGridCell(ri, ci);
  }

  @override
  bool operator ==(Object other) =>
      other is VideoTouchGridCell && other.row == row && other.col == col;

  @override
  int get hashCode => Object.hash(row, col);

  @override
  String toString() => '($row,$col)';
}

/// Storage representation mode for a [VideoTouchGestureArea].
enum VideoTouchAreaMode {
  grid('grid'),
  freeRect('free_rect');

  const VideoTouchAreaMode(this.wire);

  final String wire;

  static VideoTouchAreaMode? fromWire(String? wire) {
    if (wire == null) return null;
    for (final VideoTouchAreaMode mode in VideoTouchAreaMode.values) {
      if (mode.wire == wire) return mode;
    }
    return null;
  }
}

/// Normalized screen region assigned to a video touch gesture.
///
/// Supports:
/// - **Grid mode (`grid`)**: `rows × cols` (`1..6`) with any non-empty subset
///   of cells, naturally representing L-shapes, U-shapes, and non-contiguous
///   regions.
/// - **Free rectangle mode (`freeRect`)**: normalized rectangle clamped to
///   `[0.0, 1.0]` with minimum span [kVideoTouchMinFreeRectSpan].
@immutable
class VideoTouchGestureArea {
  const VideoTouchGestureArea._freeRect(
    NormalizedRect rect, {
    this.unknownFields = const <String, Object?>{},
  }) : mode = VideoTouchAreaMode.freeRect,
       rows = 0,
       cols = 0,
       cells = const <VideoTouchGridCell>[],
       _cellBitmask = 0,
       _freeRect = rect,
       _gridRects = null;

  const VideoTouchGestureArea._grid({
    required this.rows,
    required this.cols,
    required this.cells,
    required int cellBitmask,
    required List<NormalizedRect> gridRects,
    this.unknownFields = const <String, Object?>{},
  }) : mode = VideoTouchAreaMode.grid,
       _cellBitmask = cellBitmask,
       _freeRect = null,
       _gridRects = gridRects;

  /// Full video surface area (`0.0..1.0` on both axes).
  static const VideoTouchGestureArea fullScreen =
      VideoTouchGestureArea._freeRect(NormalizedRect.fullScreen);

  /// Creates a clamped free-rectangle area enforcing [kVideoTouchMinFreeRectSpan].
  factory VideoTouchGestureArea.freeRect(
    NormalizedRect rect, {
    Map<String, Object?> unknownFields = const <String, Object?>{},
  }) {
    final NormalizedRect clamped = NormalizedRect.clamped(
      left: rect.left,
      top: rect.top,
      right: rect.right,
      bottom: rect.bottom,
      minSpan: kVideoTouchMinFreeRectSpan,
    );
    return VideoTouchGestureArea._freeRect(
      clamped,
      unknownFields: Map<String, Object?>.unmodifiable(
        Map<String, Object?>.of(unknownFields),
      ),
    );
  }

  /// Creates a grid-based area. Deduplicates, filters out-of-range cells, and
  /// throws [ArgumentError] if no valid cell remains.
  factory VideoTouchGestureArea.grid({
    required int rows,
    required int cols,
    required Iterable<VideoTouchGridCell> cells,
    Map<String, Object?> unknownFields = const <String, Object?>{},
  }) {
    final int safeRows = rows.clamp(
      kVideoTouchGridMinDim,
      kVideoTouchGridMaxDim,
    );
    final int safeCols = cols.clamp(
      kVideoTouchGridMinDim,
      kVideoTouchGridMaxDim,
    );
    final Set<VideoTouchGridCell> unique = <VideoTouchGridCell>{};
    for (final VideoTouchGridCell cell in cells) {
      if (cell.row >= 0 &&
          cell.row < safeRows &&
          cell.col >= 0 &&
          cell.col < safeCols) {
        unique.add(cell);
      }
    }
    if (unique.isEmpty) {
      throw ArgumentError.value(
        cells,
        'cells',
        'Grid area must contain at least one valid cell within ${safeRows}x$safeCols',
      );
    }
    final List<VideoTouchGridCell> sorted = unique.toList()..sort();
    int mask = 0;
    for (final VideoTouchGridCell cell in sorted) {
      mask |= 1 << (cell.row * safeCols + cell.col);
    }
    final List<NormalizedRect> decomposed = _decomposeGridRects(
      safeRows,
      safeCols,
      mask,
    );
    return VideoTouchGestureArea._grid(
      rows: safeRows,
      cols: safeCols,
      cells: List<VideoTouchGridCell>.unmodifiable(sorted),
      cellBitmask: mask,
      gridRects: List<NormalizedRect>.unmodifiable(decomposed),
      unknownFields: Map<String, Object?>.unmodifiable(
        Map<String, Object?>.of(unknownFields),
      ),
    );
  }

  final VideoTouchAreaMode mode;
  final int rows;
  final int cols;
  final List<VideoTouchGridCell> cells;
  final int _cellBitmask;
  final NormalizedRect? _freeRect;
  final List<NormalizedRect>? _gridRects;

  /// Unknown JSON properties preserved across decode → encode round-trips.
  final Map<String, Object?> unknownFields;

  /// Non-null only in [VideoTouchAreaMode.freeRect] mode.
  NormalizedRect? get freeRect => _freeRect;

  /// Whether `(row, col)` is selected in grid mode (always `false` in freeRect mode).
  bool containsCell(int row, int col) {
    if (mode != VideoTouchAreaMode.grid) return false;
    if (row < 0 || row >= rows || col < 0 || col >= cols) return false;
    return (_cellBitmask & (1 << (row * cols + col))) != 0;
  }

  /// Zero-allocation hit-test for normalized coordinates `(nx, ny)` in `[0, 1]`.
  bool containsPoint(double nx, double ny) {
    if (!nx.isFinite || !ny.isFinite) return false;
    if (nx < 0.0 || nx > 1.0 || ny < 0.0 || ny > 1.0) return false;
    if (mode == VideoTouchAreaMode.freeRect) {
      return _freeRect!.containsPoint(nx, ny);
    }
    final int col = nx >= 1.0
        ? cols - 1
        : (nx * cols).floor().clamp(0, cols - 1);
    final int row = ny >= 1.0
        ? rows - 1
        : (ny * rows).floor().clamp(0, rows - 1);
    return (_cellBitmask & (1 << (row * cols + col))) != 0;
  }

  /// Exact non-overlapping rectangular decomposition of this area.
  ///
  /// For grid areas, merges horizontally contiguous runs per row and then
  /// merges vertically adjacent runs with matching column spans — so an L-shape
  /// yields 2 rects, a U-shape yields 3 rects, and a full grid yields 1 rect.
  List<NormalizedRect> toRects() {
    if (mode == VideoTouchAreaMode.freeRect) {
      return <NormalizedRect>[_freeRect!];
    }
    return _gridRects!;
  }

  /// Exact intersection rectangles between this area and [other].
  ///
  /// Works across Grid×Grid (including different dimensions), L-Grid×FreeRect,
  /// and FreeRect×FreeRect. Touching borders produce an empty list.
  List<NormalizedRect> intersectionsWith(VideoTouchGestureArea other) {
    final List<NormalizedRect> mine = toRects();
    final List<NormalizedRect> theirs = other.toRects();
    final List<NormalizedRect> out = <NormalizedRect>[];
    for (final NormalizedRect a in mine) {
      for (final NormalizedRect b in theirs) {
        final NormalizedRect? hit = a.intersectionWith(b);
        if (hit != null) out.add(hit);
      }
    }
    return out;
  }

  /// Whether this area has positive-area overlap with [other].
  bool overlaps(VideoTouchGestureArea other) {
    final List<NormalizedRect> mine = toRects();
    final List<NormalizedRect> theirs = other.toRects();
    for (final NormalizedRect a in mine) {
      for (final NormalizedRect b in theirs) {
        if (a.intersectionWith(b) != null) return true;
      }
    }
    return false;
  }

  /// Converts this area into a clamped [VideoTouchAreaMode.freeRect] using the
  /// bounding box of its active rectangles (enforcing [kVideoTouchMinFreeRectSpan]).
  VideoTouchGestureArea toFreeRectArea() {
    if (mode == VideoTouchAreaMode.freeRect) return this;
    final List<NormalizedRect> rects = toRects();
    double left = 1.0;
    double top = 1.0;
    double right = 0.0;
    double bottom = 0.0;
    for (final NormalizedRect r in rects) {
      if (r.left < left) left = r.left;
      if (r.top < top) top = r.top;
      if (r.right > right) right = r.right;
      if (r.bottom > bottom) bottom = r.bottom;
    }
    return VideoTouchGestureArea.freeRect(
      NormalizedRect.clamped(
        left: left,
        top: top,
        right: right,
        bottom: bottom,
        minSpan: kVideoTouchMinFreeRectSpan,
      ),
      unknownFields: unknownFields,
    );
  }

  /// Resamples this area onto a [rows] × [cols] grid, preserving its visual
  /// shape and guaranteeing at least one selected cell.
  VideoTouchGestureArea resampleToGrid({required int rows, required int cols}) {
    final int safeRows = rows.clamp(
      kVideoTouchGridMinDim,
      kVideoTouchGridMaxDim,
    );
    final int safeCols = cols.clamp(
      kVideoTouchGridMinDim,
      kVideoTouchGridMaxDim,
    );
    if (mode == VideoTouchAreaMode.grid &&
        this.rows == safeRows &&
        this.cols == safeCols) {
      return this;
    }
    final List<VideoTouchGridCell> selected = <VideoTouchGridCell>[];
    for (int r = 0; r < safeRows; r++) {
      final double cy = (r + 0.5) / safeRows;
      for (int c = 0; c < safeCols; c++) {
        final double cx = (c + 0.5) / safeCols;
        if (containsPoint(cx, cy)) {
          selected.add(VideoTouchGridCell(r, c));
        }
      }
    }
    if (selected.isEmpty) {
      // Fallback: pick the cell containing the area-weighted centroid.
      final List<NormalizedRect> rects = toRects();
      double totalArea = 0.0;
      double sumX = 0.0;
      double sumY = 0.0;
      for (final NormalizedRect rect in rects) {
        final double a = rect.area;
        totalArea += a;
        sumX += ((rect.left + rect.right) * 0.5) * a;
        sumY += ((rect.top + rect.bottom) * 0.5) * a;
      }
      final double cx = totalArea > 0.0 ? sumX / totalArea : 0.5;
      final double cy = totalArea > 0.0 ? sumY / totalArea : 0.5;
      final int col = cx >= 1.0
          ? safeCols - 1
          : (cx * safeCols).floor().clamp(0, safeCols - 1);
      final int row = cy >= 1.0
          ? safeRows - 1
          : (cy * safeRows).floor().clamp(0, safeRows - 1);
      selected.add(VideoTouchGridCell(row, col));
    }
    return VideoTouchGestureArea.grid(
      rows: safeRows,
      cols: safeCols,
      cells: selected,
      unknownFields: unknownFields,
    );
  }

  /// Returns a horizontally mirrored copy of this area.
  ///
  /// - FreeRect: `left ↔ 1 - right`.
  /// - Grid: `col ↔ cols - 1 - col` (preserves L/U/discontinuous shapes).
  VideoTouchGestureArea mirrorHorizontally() {
    if (mode == VideoTouchAreaMode.freeRect) {
      return VideoTouchGestureArea.freeRect(
        _freeRect!.mirrorHorizontally(),
        unknownFields: unknownFields,
      );
    }
    return VideoTouchGestureArea.grid(
      rows: rows,
      cols: cols,
      cells: <VideoTouchGridCell>[
        for (final VideoTouchGridCell cell in cells)
          VideoTouchGridCell(cell.row, cols - 1 - cell.col),
      ],
      unknownFields: unknownFields,
    );
  }

  Map<String, Object?> toJson() {
    if (mode == VideoTouchAreaMode.grid) {
      return <String, Object?>{
        ...unknownFields,
        'mode': mode.wire,
        'rows': rows,
        'cols': cols,
        'cells': <Map<String, int>>[
          for (final VideoTouchGridCell cell in cells) cell.toJson(),
        ],
      };
    }
    return <String, Object?>{
      ...unknownFields,
      'mode': mode.wire,
      ..._freeRect!.toJson(),
    };
  }

  /// Tolerant JSON parser; falls back to [fullScreen] on malformed input.
  static VideoTouchGestureArea fromJson(Object? raw) {
    if (raw is! Map) return fullScreen;
    final Object? modeRaw = raw['mode'];
    final VideoTouchAreaMode? mode = modeRaw is String
        ? VideoTouchAreaMode.fromWire(modeRaw)
        : null;

    if (mode == VideoTouchAreaMode.grid) {
      final Object? rowsRaw = raw['rows'];
      final Object? colsRaw = raw['cols'];
      final Object? cellsRaw = raw['cells'];
      if (rowsRaw is! num || colsRaw is! num || cellsRaw is! List) {
        return fullScreen;
      }
      final int r = rowsRaw.round().clamp(
        kVideoTouchGridMinDim,
        kVideoTouchGridMaxDim,
      );
      final int c = colsRaw.round().clamp(
        kVideoTouchGridMinDim,
        kVideoTouchGridMaxDim,
      );
      final List<VideoTouchGridCell> parsedCells = <VideoTouchGridCell>[];
      for (final Object? entry in cellsRaw) {
        final VideoTouchGridCell? cell = VideoTouchGridCell.tryFromJson(entry);
        if (cell != null && cell.row < r && cell.col < c) {
          parsedCells.add(cell);
        }
      }
      if (parsedCells.isEmpty) return fullScreen;
      final Map<String, Object?> unknown = _extractUnknown(raw, const <String>{
        'mode',
        'rows',
        'cols',
        'cells',
      });
      return VideoTouchGestureArea.grid(
        rows: r,
        cols: c,
        cells: parsedCells,
        unknownFields: unknown,
      );
    }

    if (mode == VideoTouchAreaMode.freeRect ||
        (raw.containsKey('left') &&
            raw.containsKey('top') &&
            raw.containsKey('right') &&
            raw.containsKey('bottom'))) {
      final NormalizedRect? rect = NormalizedRect.tryFromJson(raw);
      if (rect == null) return fullScreen;
      final Map<String, Object?> unknown = _extractUnknown(raw, const <String>{
        'mode',
        'left',
        'top',
        'right',
        'bottom',
      });
      return VideoTouchGestureArea.freeRect(rect, unknownFields: unknown);
    }

    return fullScreen;
  }

  static Map<String, Object?> _extractUnknown(
    Map<dynamic, dynamic> raw,
    Set<String> knownKeys,
  ) {
    final Map<String, Object?> out = <String, Object?>{};
    raw.forEach((Object? key, Object? value) {
      if (key is String && !knownKeys.contains(key)) {
        out[key] = value;
      }
    });
    return out;
  }

  static List<NormalizedRect> _decomposeGridRects(
    int rows,
    int cols,
    int mask,
  ) {
    // Active horizontal column-span runs from the previous row, indexed by
    // `(startCol, endColExclusive)` -> startRow.
    final Map<(int, int), int> active = <(int, int), int>{};
    final List<({int r0, int r1, int c0, int c1})> merged =
        <({int r0, int r1, int c0, int c1})>[];

    for (int r = 0; r < rows; r++) {
      final Set<(int, int)> currentRowRuns = <(int, int)>{};
      int c = 0;
      while (c < cols) {
        final bool selected = (mask & (1 << (r * cols + c))) != 0;
        if (!selected) {
          c++;
          continue;
        }
        final int start = c;
        while (c < cols && (mask & (1 << (r * cols + c))) != 0) {
          c++;
        }
        currentRowRuns.add((start, c));
      }

      // Close runs that do not continue into this row.
      final List<(int, int)> toClose = <(int, int)>[];
      active.forEach(((int, int) span, int startRow) {
        if (!currentRowRuns.contains(span)) {
          merged.add((r0: startRow, r1: r, c0: span.$1, c1: span.$2));
          toClose.add(span);
        }
      });
      for (final (int, int) span in toClose) {
        active.remove(span);
      }

      // Start new runs for spans not already active.
      for (final (int, int) span in currentRowRuns) {
        active.putIfAbsent(span, () => r);
      }
    }

    // Flush remaining active runs.
    active.forEach(((int, int) span, int startRow) {
      merged.add((r0: startRow, r1: rows, c0: span.$1, c1: span.$2));
    });

    // Deterministic reading order (top-to-bottom, left-to-right).
    merged.sort((
      ({int r0, int r1, int c0, int c1}) a,
      ({int r0, int r1, int c0, int c1}) b,
    ) {
      final int byTop = a.r0.compareTo(b.r0);
      if (byTop != 0) return byTop;
      final int byLeft = a.c0.compareTo(b.c0);
      if (byLeft != 0) return byLeft;
      final int byBottom = a.r1.compareTo(b.r1);
      if (byBottom != 0) return byBottom;
      return a.c1.compareTo(b.c1);
    });

    return <NormalizedRect>[
      for (final ({int r0, int r1, int c0, int c1}) run in merged)
        NormalizedRect.rawClamped(
          left: run.c0 / cols,
          top: run.r0 / rows,
          right: run.c1 / cols,
          bottom: run.r1 / rows,
        ),
    ];
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! VideoTouchGestureArea) return false;
    if (mode != other.mode) return false;
    if (!_mapsEqual(unknownFields, other.unknownFields)) return false;
    if (mode == VideoTouchAreaMode.freeRect) {
      return _freeRect == other._freeRect;
    }
    return rows == other.rows &&
        cols == other.cols &&
        _cellBitmask == other._cellBitmask;
  }

  @override
  int get hashCode => mode == VideoTouchAreaMode.freeRect
      ? Object.hash(mode, _freeRect, _mapHash(unknownFields))
      : Object.hash(mode, rows, cols, _cellBitmask, _mapHash(unknownFields));

  @override
  String toString() {
    if (mode == VideoTouchAreaMode.freeRect) {
      return 'VideoTouchGestureArea.freeRect($_freeRect)';
    }
    return 'VideoTouchGestureArea.grid(${rows}x$cols, cells: $cells)';
  }
}

bool _mapsEqual(Map<String, Object?> a, Map<String, Object?> b) {
  if (a.length != b.length) return false;
  for (final MapEntry<String, Object?> entry in a.entries) {
    if (!b.containsKey(entry.key)) return false;
    if (entry.value != b[entry.key]) return false;
  }
  return true;
}

int _mapHash(Map<String, Object?> map) => Object.hashAllUnordered(
  map.entries.map((MapEntry<String, Object?> e) => Object.hash(e.key, e.value)),
);

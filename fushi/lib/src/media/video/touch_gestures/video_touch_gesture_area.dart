export 'package:fushi/src/media/touch_gestures/touch_gesture_area.dart'
    show
        NormalizedPoint,
        NormalizedRect,
        TouchAreaMode,
        TouchGestureArea,
        TouchGridCell,
        TouchGridPreset;

import 'package:fushi/src/media/touch_gestures/touch_gesture_area.dart';

/// Minimum normalized width and height for Video free-rectangle touch areas.
const double kVideoTouchMinFreeRectSpan = kTouchMinFreeRectSpan;

/// Minimum supported grid rows/columns.
const int kVideoTouchGridMinDim = kTouchGridMinDim;

/// Maximum supported grid rows/columns (6×6 = 36 cells, fits safely in bitmask).
const int kVideoTouchGridMaxDim = kTouchGridMaxDim;

/// Backwards-compatible aliases pointing to the neutral shared core.
typedef VideoTouchGridPreset = TouchGridPreset;
typedef VideoTouchGridCell = TouchGridCell;
typedef VideoTouchAreaMode = TouchAreaMode;
typedef VideoTouchGestureArea = TouchGestureArea;

/// Standard grid presets (2, 3, 4, 6, 8, and 12 cells).
const List<VideoTouchGridPreset> kVideoTouchGridPresets = kTouchGridPresets;

/// Editor `-` / `+` grid presets (2, 4, 6, 8, and 12 cells).
const List<VideoTouchGridPreset> kVideoTouchEditorGridPresets =
    kTouchEditorGridPresets;

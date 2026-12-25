import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/touch_gestures/video_touch_gestures.dart';
import 'package:fushi/src/media/video/video_horizontal_seek_gesture.dart';

void main() {
  group('VideoTouchGestureArea G3 conversions', () {
    test('toFreeRectArea uses bounding box of selected grid cells', () {
      final VideoTouchGestureArea lShape = VideoTouchGestureArea.grid(
        rows: 2,
        cols: 3,
        cells: const <VideoTouchGridCell>[
          VideoTouchGridCell(0, 0),
          VideoTouchGridCell(1, 0),
          VideoTouchGridCell(1, 1),
        ],
      );
      final VideoTouchGestureArea free = lShape.toFreeRectArea();
      expect(free.mode, VideoTouchAreaMode.freeRect);
      expect(free.freeRect!.left, closeTo(0.0, 1e-6));
      expect(free.freeRect!.top, closeTo(0.0, 1e-6));
      expect(free.freeRect!.right, closeTo(2 / 3, 1e-6));
      expect(free.freeRect!.bottom, closeTo(1.0, 1e-6));
    });

    test(
      'resampleToGrid preserves shape and steps across all editor presets',
      () {
        expect(
          kVideoTouchEditorGridPresets.map(
            (VideoTouchGridPreset p) => p.cellCount,
          ),
          <int>[2, 4, 6, 8, 12],
        );
        final VideoTouchGestureArea leftHalf = VideoTouchGestureArea.grid(
          rows: 1,
          cols: 2,
          cells: const <VideoTouchGridCell>[VideoTouchGridCell(0, 0)],
        );
        for (final VideoTouchGridPreset preset
            in kVideoTouchEditorGridPresets) {
          final VideoTouchGestureArea resampled = leftHalf.resampleToGrid(
            rows: preset.rows,
            cols: preset.cols,
          );
          expect(resampled.rows, preset.rows);
          expect(resampled.cols, preset.cols);
          expect(resampled.cells, isNotEmpty);
          // Every cell whose center lies strictly inside the left half [0, 0.5)
          // must stay selected; cells on or right of the boundary stay unselected.
          for (int r = 0; r < preset.rows; r++) {
            for (int c = 0; c < preset.cols; c++) {
              final double centerX = (c + 0.5) / preset.cols;
              expect(
                resampled.containsCell(r, c),
                centerX < 0.5,
                reason: 'preset $preset cell ($r,$c)',
              );
            }
          }
        }
      },
    );

    test('resampleToGrid guarantees >=1 cell even for tiny free rect', () {
      final VideoTouchGestureArea tiny = VideoTouchGestureArea.freeRect(
        NormalizedRect.clamped(
          left: 0.48,
          top: 0.48,
          right: 0.52,
          bottom: 0.52,
        ),
      );
      final VideoTouchGestureArea resampled = tiny.resampleToGrid(
        rows: 1,
        cols: 2,
      );
      expect(resampled.cells, isNotEmpty);
    });
  });

  group('G3 parameter helpers & custom scrub seek', () {
    test(
      'invertDirectionParam and scrubSeekCustomSecondsParam decode safely',
      () {
        final VideoTouchGesture g = VideoTouchGesture(
          id: 'g1',
          trigger: VideoTouchTrigger.dragVertical,
          action: VideoTouchAction.adjustVolume,
          area: VideoTouchGestureArea.fullScreen,
          params: const <String, Object?>{
            VideoTouchParamKeys.invertDirection: true,
            VideoTouchParamKeys.seconds: 120,
            VideoTouchParamKeys.sensitivity: 1.0,
          },
        );
        expect(g.invertDirectionParam, isTrue);
        expect(g.scrubSeekCustomSecondsParam, 120);
        expect(videoTouchSensitivityToDp(1.0), 320.0);
        expect(videoTouchDpToSensitivity(160.0), closeTo(2.0, 1e-6));
        expect(videoTouchDpToSensitivity(640.0), closeTo(0.5, 1e-6));
      },
    );

    test('VideoHorizontalSeekGesture honors fullWidthSpanOverride', () {
      final Duration defaultDelta = VideoHorizontalSeekGesture.resolveDelta(
        dragDx: 400,
        surfaceWidth: 400,
        duration: const Duration(minutes: 30),
        position: const Duration(minutes: 10),
        sensitivity: VideoSeekSensitivity.medium,
      );
      final Duration customDelta = VideoHorizontalSeekGesture.resolveDelta(
        dragDx: 400,
        surfaceWidth: 400,
        duration: const Duration(minutes: 30),
        position: const Duration(minutes: 10),
        sensitivity: VideoSeekSensitivity.medium,
        fullWidthSpanOverride: const Duration(seconds: 240),
      );
      expect(defaultDelta, const Duration(seconds: 90));
      expect(customDelta, const Duration(seconds: 240));
    });
  });
}

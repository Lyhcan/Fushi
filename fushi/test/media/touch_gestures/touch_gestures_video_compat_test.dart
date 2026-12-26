import 'dart:convert';

import 'package:fushi/src/media/video/touch_gestures/video_touch_gestures.dart';
import 'package:fushi/src/reader/touch_gestures/reader_touch_gestures.dart';
import 'package:test/test.dart';

void main() {
  group('Shared core Video v1 JSON compatibility & minSpan isolation', () {
    test('Video v1 JSON (G1-G4 + free color picker + L-grid + globalGestures + '
        'unknownFields) round-trips losslessly and enforces 0.08 minSpan', () {
      final Map<String, Object?> raw = <String, Object?>{
        'v': 1,
        'futureRoot': 'keep',
        'activeProfileId': 'default',
        'settings': <String, Object?>{
          'longPressDurationMs': 450,
          'multiTapWindowMs': 300,
          'singleTapHidesControlsWhenOpen': true,
          'minSwipeDistanceDp': 48.0,
          'minDragDistanceDp': 12.0,
          'hapticFeedbackEnabled': true,
          'osdFeedbackEnabled': true,
        },
        'globalGestures': <String, Object?>{
          'landscape': <Object?>[
            <String, Object?>{
              'id': 'g_controls',
              'enabled': true,
              'trigger': 'single_tap',
              'action': 'toggle_controls',
              'area': <String, Object?>{
                'mode': 'free_rect',
                'left': 0.0,
                'top': 0.0,
                'right': 1.0,
                'bottom': 1.0,
              },
            },
          ],
          'portrait': <Object?>[],
        },
        'profiles': <Object?>[
          <String, Object?>{
            'id': 'default',
            'name': 'Default',
            'landscape': <Object?>[
              <String, Object?>{
                'id': 'swipe_lookup',
                'enabled': true,
                'trigger': 'drag_horizontal',
                'action': 'swipe_to_lookup',
                'area': <String, Object?>{
                  'mode': 'grid',
                  'rows': 2,
                  'cols': 2,
                  'cells': <Map<String, int>>[
                    <String, int>{'r': 0, 'c': 0},
                    <String, int>{'r': 1, 'c': 0},
                    <String, int>{'r': 1, 'c': 1},
                  ],
                },
                'params': <String, Object?>{
                  'highlightColor': '#12ABEF',
                  'highlightStyle': 'pill',
                  'edgeNavigationMode': 'peek',
                },
                'futureGestureField': 'ok',
              },
              <String, Object?>{
                'id': 'thin_strip',
                'enabled': true,
                'trigger': 'drag_horizontal',
                'action': 'scrub_seek',
                'area': <String, Object?>{
                  'mode': 'free_rect',
                  'left': 0.0,
                  'top': 0.93,
                  'right': 1.0,
                  'bottom': 1.0,
                },
              },
            ],
            'portrait': <Object?>[],
          },
        ],
      };

      final VideoTouchGestureConfig decoded = VideoTouchGestureConfig.decode(
        jsonEncode(raw),
      );
      expect(decoded.globalGestures.landscape.length, 1);

      final VideoTouchGesture lookup = decoded.activeProfile.landscape.first;
      expect(lookup.swipeLookupHighlightColorSpecParam.isCustom, isTrue);
      expect(lookup.swipeLookupHighlightColorSpecParam.customArgb, 0xFF12ABEF);
      expect(
        lookup.swipeLookupEdgeNavigationModeParam,
        SwipeLookupEdgeNavigationMode.peek,
      );
      expect(lookup.area.toRects().length, 2); // L-shape = 2 rects

      // Video MUST keep enforcing kVideoTouchMinFreeRectSpan = 0.08.
      final VideoTouchGesture thin = decoded.activeProfile.landscape.last;
      expect(kVideoTouchMinFreeRectSpan, 0.08);
      expect(thin.area.freeRect!.height, closeTo(0.08, 1e-9));

      final Map<String, Object?> reencoded =
          jsonDecode(decoded.encode()) as Map<String, Object?>;
      expect(reencoded['v'], 1);
      expect(reencoded['futureRoot'], 'keep');
      final Map<String, Object?> reencodedProfile =
          (reencoded['profiles'] as List<Object?>).first
              as Map<String, Object?>;
      final Map<String, Object?> reencodedLookup =
          (reencodedProfile['landscape'] as List<Object?>).first
              as Map<String, Object?>;
      expect(reencodedLookup['futureGestureField'], 'ok');
      expect(
        (reencodedLookup['params'] as Map<String, Object?>)['highlightColor'],
        '#12ABEF',
      );
      expect(
        (reencodedLookup['params']
            as Map<String, Object?>)['edgeNavigationMode'],
        'peek',
      );

      // Reader MUST preserve compact 0.07 strip via kReaderTouchMinFreeRectSpan = 0.06.
      expect(kReaderTouchMinFreeRectSpan, 0.06);
      final ReaderTouchGestureConfig reader = ReaderTouchGestureConfig.decode(
        ReaderTouchGesturePresets.fushiDefault().encode(),
      );
      final ReaderTouchGesture trackpad = reader.activeProfile.portrait
          .singleWhere(
            (ReaderTouchGesture g) =>
                g.action == ReaderTouchAction.audiobookScrubSeek,
          );
      expect(trackpad.area.freeRect!.top, closeTo(0.93, 1e-9));
      expect(trackpad.area.freeRect!.height, closeTo(0.07, 1e-9));
    });
  });
}

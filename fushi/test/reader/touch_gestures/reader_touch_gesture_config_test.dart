import 'dart:convert';

import 'package:fushi/src/reader/touch_gestures/reader_touch_gestures.dart';
import 'package:test/test.dart';

void main() {
  group('ReaderTouchGestureConfig', () {
    test('default profile uses stable id "default" and name "Default"', () {
      final ReaderTouchGestureConfig config =
          ReaderTouchGesturePresets.fushiDefault();
      expect(config.activeProfileId, 'default');
      expect(config.activeProfile.id, 'default');
      expect(config.activeProfile.name, 'Default');
      expect(config.canDeleteProfile, isFalse);
      expect(config.toJson()['v'], 1);
    });

    test('profile CRUD, globalGestures precedence, and delete protection', () {
      ReaderTouchGestureConfig config = ReaderTouchGesturePresets.empty();
      expect(config.deleteProfile('default').profiles.length, 1);

      config = config.createProfile(
        id: 'left',
        name: 'Left Hand',
        activate: true,
      );
      expect(config.activeProfileId, 'left');
      expect(config.canDeleteProfile, isTrue);

      config = config
          .addGlobalGesture(
            orientation: TouchOrientation.portrait,
            gesture: ReaderTouchGesture(
              id: 'g_controls',
              trigger: TouchTrigger.singleTap,
              action: ReaderTouchAction.toggleControls,
              area: TouchGestureArea.fullScreen,
            ),
          )
          .addGesture(
            profileId: 'left',
            orientation: TouchOrientation.portrait,
            gesture: ReaderTouchGesture(
              id: 'p_play',
              trigger: TouchTrigger.singleTap,
              action: ReaderTouchAction.togglePlayPause,
              area: TouchGestureArea.fullScreen,
            ),
          );

      final ReaderTouchScopedGesture? first = config.hitTestFirst(
        0.5,
        0.5,
        orientation: TouchOrientation.portrait,
        trigger: TouchTrigger.singleTap,
      );
      expect(first?.scope, TouchGestureScope.global);
      expect(first?.gesture.id, 'g_controls');

      final ReaderTouchGestureConfig afterDelete = config.deleteProfile('left');
      expect(afterDelete.activeProfileId, 'default');
      expect(afterDelete.profiles.length, 1);
    });

    test(
      'duplicateProfileMirroredHorizontally mirrors areas without altering '
      'globalGestures, semantic actions, or compact 0.07 trackpad height',
      () {
        final ReaderTouchGesture globalSwipe = ReaderTouchGesture(
          id: 'g_swipe_left',
          trigger: TouchTrigger.swipeLeft,
          action: ReaderTouchAction.nextChapter,
          area: TouchGestureArea.freeRect(
            NormalizedRect.clamped(
              left: 0.0,
              top: 0.0,
              right: 0.25,
              bottom: 0.5,
              minSpan: kReaderTouchMinFreeRectSpan,
            ),
            minSpan: kReaderTouchMinFreeRectSpan,
          ),
        );

        final ReaderTouchGestureConfig base =
            ReaderTouchGesturePresets.fushiDefault()
                .addGlobalGesture(
                  orientation: TouchOrientation.portrait,
                  gesture: globalSwipe,
                )
                .addGesture(
                  profileId: 'default',
                  orientation: TouchOrientation.portrait,
                  gesture: ReaderTouchGesture(
                    id: 'swipe_left_next_page',
                    trigger: TouchTrigger.swipeLeft,
                    action: ReaderTouchAction.nextPage,
                    area: TouchGestureArea.freeRect(
                      NormalizedRect.clamped(
                        left: 0.0,
                        top: 0.0,
                        right: 0.2,
                        bottom: 0.5,
                        minSpan: kReaderTouchMinFreeRectSpan,
                      ),
                      minSpan: kReaderTouchMinFreeRectSpan,
                    ),
                  ),
                );

        final ReaderTouchGestureConfig mirrored = base
            .duplicateProfileMirroredHorizontally(
              'default',
              newId: 'left_hand',
              newName: 'Left Hand',
              flipHorizontalSwipeDirections: true,
              activate: true,
            );

        // Global gestures untouched.
        expect(mirrored.globalGestures, base.globalGestures);

        final List<ReaderTouchGesture> port = mirrored.activeProfile.portrait;
        final ReaderTouchGesture brightness = port.singleWhere(
          (ReaderTouchGesture g) =>
              g.action == ReaderTouchAction.adjustBrightness,
        );
        expect(brightness.area.freeRect!.left, closeTo(0.85, 1e-9));
        expect(brightness.area.freeRect!.right, closeTo(1.0, 1e-9));

        final ReaderTouchGesture prevSent = port.singleWhere(
          (ReaderTouchGesture g) =>
              g.action == ReaderTouchAction.previousSentence,
        );
        expect(prevSent.area.freeRect!.left, closeTo(0.67, 1e-9));
        expect(prevSent.area.freeRect!.right, closeTo(1.0, 1e-9));
        // Compact 0.07 trackpad strip MUST NOT expand to 0.08 during mirroring.
        expect(prevSent.area.freeRect!.top, closeTo(0.93, 1e-9));
        expect(prevSent.area.freeRect!.bottom, closeTo(1.0, 1e-9));
        expect(prevSent.area.freeRect!.height, closeTo(0.07, 1e-9));

        final ReaderTouchGesture flippedSwipe = port.singleWhere(
          (ReaderTouchGesture g) => g.id == 'left_hand_swipe_left_next_page',
        );
        expect(flippedSwipe.trigger, TouchTrigger.swipeRight);
        // Semantic action is NEVER inverted.
        expect(flippedSwipe.action, ReaderTouchAction.nextPage);
        expect(flippedSwipe.area.freeRect!.left, closeTo(0.8, 1e-9));
        expect(flippedSwipe.area.freeRect!.right, closeTo(1.0, 1e-9));
      },
    );

    test(
      'preserves unknown future fields and unknown future gesture actions',
      () {
        final Map<String, Object?> raw = <String, Object?>{
          'v': 1,
          'futureRootFlag': true,
          'activeProfileId': 'default',
          'settings': <String, Object?>{
            'longPressDurationMs': 450,
            'futureSetting': 'beta',
          },
          'globalGestures': <String, Object?>{
            'landscape': <Object?>[],
            'portrait': <Object?>[
              <String, Object?>{
                'id': 'future_global',
                'enabled': true,
                'trigger': 'single_tap',
                'action': 'future_reader_action_v9',
                'area': <String, Object?>{
                  'mode': 'free_rect',
                  'left': 0.0,
                  'top': 0.0,
                  'right': 1.0,
                  'bottom': 1.0,
                },
              },
            ],
          },
          'profiles': <Object?>[
            <String, Object?>{
              'id': 'default',
              'name': 'Default',
              'futureProfileTag': 'test',
              'landscape': <Object?>[],
              'portrait': <Object?>[
                <String, Object?>{
                  'id': 'known_controls',
                  'enabled': true,
                  'trigger': 'single_tap',
                  'action': 'toggle_controls',
                  'futureGestureMeta': 42,
                  'area': <String, Object?>{
                    'mode': 'free_rect',
                    'left': 0.0,
                    'top': 0.0,
                    'right': 1.0,
                    'bottom': 0.93,
                  },
                },
                <String, Object?>{
                  'id': 'future_local',
                  'enabled': true,
                  'trigger': 'double_tap',
                  'action': 'future_teleport_action',
                  'area': <String, Object?>{
                    'mode': 'free_rect',
                    'left': 0.0,
                    'top': 0.93,
                    'right': 1.0,
                    'bottom': 1.0,
                  },
                },
              ],
            },
          ],
        };

        final ReaderTouchGestureConfig decoded =
            ReaderTouchGestureConfig.decode(jsonEncode(raw));
        // Unknown gestures ignored in hitTest.
        expect(
          decoded
              .hitTestAll(
                0.5,
                0.5,
                orientation: TouchOrientation.portrait,
                trigger: TouchTrigger.singleTap,
              )
              .map((ReaderTouchScopedGesture g) => g.gesture.id)
              .toList(),
          <String>['known_controls'],
        );

        final Map<String, Object?> reencoded =
            jsonDecode(decoded.encode()) as Map<String, Object?>;
        expect(reencoded['futureRootFlag'], isTrue);
        expect(
          (reencoded['settings'] as Map<String, Object?>)['futureSetting'],
          'beta',
        );
        expect(
          ((reencoded['globalGestures'] as Map<String, Object?>)['portrait']
                  as List<Object?>)
              .length,
          1,
        );
        final Map<String, Object?> profileJson =
            (reencoded['profiles'] as List<Object?>).first
                as Map<String, Object?>;
        expect(profileJson['futureProfileTag'], 'test');
        final List<Object?> portList = profileJson['portrait'] as List<Object?>;
        expect(portList.length, 2);
        expect(
          (portList.first as Map<String, Object?>)['futureGestureMeta'],
          42,
        );
        expect(
          (portList.last as Map<String, Object?>)['action'],
          'future_teleport_action',
        );
      },
    );

    test(
      'typed params clamp hold speed, parse free hex color and fallback',
      () {
        final ReaderTouchGesture g = ReaderTouchGesture(
          id: 'lookup',
          trigger: TouchTrigger.dragHorizontal,
          action: ReaderTouchAction.swipeToLookup,
          area: TouchGestureArea.fullScreen,
          params: const <String, Object?>{
            ReaderTouchParamKeys.highlightColor: '#33AAFF',
            ReaderTouchParamKeys.speed: 4.5,
            ReaderTouchParamKeys.seconds: 12,
            ReaderTouchParamKeys.fallbackToVisibleSentence: false,
          },
        );
        expect(g.holdSpeedParam, kReaderHoldSpeedMax);
        expect(g.seekSecondsParam, 12);
        expect(g.scrubSeekCustomSecondsParam, 15);
        final SwipeLookupSettings sw = g.swipeLookupSettingsParam;
        expect(sw.highlightCustomColorArgb, 0xFF33AAFF);
        expect(sw.fallbackToVisibleSentence, isFalse);

        final ReaderTouchGesture defaults = ReaderTouchGesture(
          id: 'lookup_default',
          trigger: TouchTrigger.dragHorizontal,
          action: ReaderTouchAction.swipeToLookup,
          area: TouchGestureArea.fullScreen,
        );
        expect(
          defaults.swipeLookupSettingsParam.fallbackToVisibleSentence,
          isTrue,
        );
        expect(defaults.holdSpeedParam, 2.0);
      },
    );
  });
}

import 'dart:convert';

import 'package:fushi/src/media/video/touch_gestures/video_touch_gestures.dart';
import 'package:test/test.dart';

class _RecordingContinuousSession implements VideoTouchContinuousSession {
  VideoTouchContinuousStart? started;
  final List<VideoTouchContinuousUpdate> updates =
      <VideoTouchContinuousUpdate>[];
  VideoTouchContinuousEnd? ended;
  bool cancelled = false;

  @override
  void onStart(VideoTouchContinuousStart event) {
    started = event;
  }

  @override
  void onUpdate(VideoTouchContinuousUpdate event) {
    updates.add(event);
  }

  @override
  void onEnd(VideoTouchContinuousEnd event) {
    ended = event;
  }

  @override
  void onCancel() {
    cancelled = true;
  }
}

void main() {
  group('JSON v1 codec, clamping, and forward compatibility', () {
    test(
      'round-trips full v1 config with global gestures, profiles, and params',
      () {
        final VideoTouchGestureConfig original = VideoTouchGestureConfig(
          activeProfileId: 'study',
          settings: VideoTouchGestureGlobalSettings(
            longPressDurationMs: 520,
            multiTapWindowMs: 260,
            singleTapHidesControlsWhenOpen: false,
            minSwipeDistanceDp: 60.0,
            minDragDistanceDp: 16.0,
            hapticFeedbackEnabled: false,
            osdFeedbackEnabled: true,
          ),
          globalGestures: VideoTouchGestureOrientationSet(
            landscape: <VideoTouchGesture>[
              VideoTouchGesture(
                id: 'global_switch',
                trigger: VideoTouchTrigger.tripleTap,
                action: VideoTouchAction.switchGestureProfile,
                area: VideoTouchGestureArea.grid(
                  rows: 2,
                  cols: 3,
                  cells: const <VideoTouchGridCell>[VideoTouchGridCell(0, 2)],
                ),
                params: const <String, Object?>{
                  VideoTouchParamKeys.mode: 'cycle',
                },
              ),
            ],
          ),
          profiles: <VideoTouchGestureProfile>[
            VideoTouchGestureProfile(
              id: 'default',
              name: 'Default',
              landscape: <VideoTouchGesture>[
                VideoTouchGesture(
                  id: 'def_controls',
                  trigger: VideoTouchTrigger.singleTap,
                  action: VideoTouchAction.toggleControls,
                  area: VideoTouchGestureArea.fullScreen,
                ),
              ],
            ),
            VideoTouchGestureProfile(
              id: 'study',
              name: 'Study',
              landscape: <VideoTouchGesture>[
                VideoTouchGesture(
                  id: 'study_lookup',
                  trigger: VideoTouchTrigger.dragHorizontal,
                  action: VideoTouchAction.swipeToLookup,
                  area: VideoTouchGestureArea.freeRect(
                    NormalizedRect.clamped(
                      left: 0.0,
                      top: 0.7,
                      right: 1.0,
                      bottom: 1.0,
                    ),
                  ),
                  params: const <String, Object?>{
                    VideoTouchParamKeys.autoPauseOnStart: true,
                    VideoTouchParamKeys.resumeOnRelease: true,
                    VideoTouchParamKeys.dismissOnRelease: false,
                    VideoTouchParamKeys.wordStepPixels: 28,
                  },
                ),
              ],
              portrait: <VideoTouchGesture>[
                VideoTouchGesture(
                  id: 'study_hold',
                  trigger: VideoTouchTrigger.holdAndRelease,
                  action: VideoTouchAction.temporarySpeed,
                  area: VideoTouchGestureArea.fullScreen,
                  params: const <String, Object?>{
                    VideoTouchParamKeys.speed: 2.5,
                    VideoTouchParamKeys.dragModulatesSpeed: true,
                  },
                ),
              ],
            ),
          ],
        );

        final String encoded = original.encode();
        final Map<String, dynamic> decodedMap =
            jsonDecode(encoded) as Map<String, dynamic>;
        expect(decodedMap['v'], 1);
        final VideoTouchGestureConfig roundTripped =
            VideoTouchGestureConfig.decode(encoded);
        expect(roundTripped, original);
        expect(roundTripped.activeProfile.id, 'study');
        expect(
          roundTripped.profileById('study')!.portrait.single.holdSpeedParam,
          2.5,
        );
        expect(
          roundTripped
              .profileById('study')!
              .portrait
              .single
              .dragModulatesSpeedParam,
          isTrue,
        );
      },
    );

    test('clamps global settings bounds safely', () {
      final VideoTouchGestureGlobalSettings clampedLow =
          VideoTouchGestureGlobalSettings(
            longPressDurationMs: 10,
            multiTapWindowMs: 50,
            minSwipeDistanceDp: 1.0,
            minDragDistanceDp: 0.0,
          );
      expect(clampedLow.longPressDurationMs, 300);
      expect(clampedLow.multiTapWindowMs, 200);
      expect(clampedLow.minSwipeDistanceDp, 20.0);
      expect(clampedLow.minDragDistanceDp, 4.0);

      final VideoTouchGestureGlobalSettings clampedHigh =
          VideoTouchGestureGlobalSettings(
            longPressDurationMs: 9999,
            multiTapWindowMs: 9999,
            minSwipeDistanceDp: 999.0,
            minDragDistanceDp: 999.0,
          );
      expect(clampedHigh.longPressDurationMs, 700);
      expect(clampedHigh.multiTapWindowMs, 450);
      expect(clampedHigh.minSwipeDistanceDp, 120.0);
      expect(clampedHigh.minDragDistanceDp, 48.0);
    });

    test('preserves unknown fields and future unknown actions/triggers', () {
      final String futureJson = jsonEncode(<String, Object?>{
        'v': 99,
        'futureRootFlag': true,
        'activeProfileId': 'p1',
        'settings': <String, Object?>{
          'longPressDurationMs': 400,
          'futureSetting': 'keep_me',
        },
        'globalGestures': <String, Object?>{
          'landscape': <Object?>[
            <String, Object?>{
              'id': 'future_global',
              'enabled': true,
              'trigger': 'pinch_rotate_future',
              'action': 'hologram_mode',
              'area': <String, Object?>{
                'mode': 'free_rect',
                'left': 0.0,
                'top': 0.0,
                'right': 1.0,
                'bottom': 1.0,
              },
            },
          ],
          'portrait': const <Object?>[],
          'futureOrientationField': 42,
        },
        'profiles': <Object?>[
          <String, Object?>{
            'id': 'p1',
            'name': 'Future Profile',
            'futureProfileMeta': 'ok',
            'landscape': <Object?>[
              <String, Object?>{
                'id': 'known_1',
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
                'futureGestureMeta': 'preserve',
              },
              <String, Object?>{
                'id': 'future_action_1',
                'enabled': true,
                'trigger': 'double_tap',
                'action': 'future_super_action',
                'area': <String, Object?>{
                  'mode': 'free_rect',
                  'left': 0.0,
                  'top': 0.0,
                  'right': 1.0,
                  'bottom': 1.0,
                },
              },
            ],
            'portrait': const <Object?>[],
          },
        ],
      });

      final VideoTouchGestureConfig decoded = VideoTouchGestureConfig.decode(
        futureJson,
      );
      // Runtime list exposes only known gestures.
      expect(decoded.activeProfile.landscape.length, 1);
      expect(decoded.activeProfile.landscape.single.id, 'known_1');
      expect(decoded.globalGestures.landscape, isEmpty);

      // Modify an unrelated setting and re-encode; everything unknown survives!
      final VideoTouchGestureConfig updated = decoded.copyWith(
        settings: decoded.settings.copyWith(osdFeedbackEnabled: false),
      );
      final Map<String, dynamic> reencoded =
          jsonDecode(updated.encode()) as Map<String, dynamic>;
      expect(reencoded['futureRootFlag'], isTrue);
      expect(
        (reencoded['settings'] as Map<String, dynamic>)['futureSetting'],
        'keep_me',
      );
      final Map<String, dynamic> globals =
          reencoded['globalGestures'] as Map<String, dynamic>;
      expect(globals['futureOrientationField'], 42);
      expect((globals['landscape'] as List<dynamic>).length, 1);
      expect(
        ((globals['landscape'] as List<dynamic>).single
            as Map<String, dynamic>)['action'],
        'hologram_mode',
      );
      final Map<String, dynamic> p1 =
          (reencoded['profiles'] as List<dynamic>).single
              as Map<String, dynamic>;
      expect(p1['futureProfileMeta'], 'ok');
      final List<dynamic> landList = p1['landscape'] as List<dynamic>;
      expect(landList.length, 2);
      expect(
        (landList[0] as Map<String, dynamic>)['futureGestureMeta'],
        'preserve',
      );
      expect(
        (landList[1] as Map<String, dynamic>)['action'],
        'future_super_action',
      );
    });

    test(
      'tolerates corrupt JSON, empty profiles, and orphaned activeProfileId',
      () {
        final VideoTouchGestureConfig fallback =
            VideoTouchGesturePresets.empty();
        expect(
          VideoTouchGestureConfig.decode('{broken', fallback: fallback),
          fallback,
        );
        expect(
          VideoTouchGestureConfig.decode('[]', fallback: fallback),
          fallback,
        );

        final VideoTouchGestureConfig repaired = VideoTouchGestureConfig.decode(
          jsonEncode(<String, Object?>{
            'v': 1,
            'activeProfileId': 'ghost_id',
            'profiles': const <Object?>[],
          }),
        );
        expect(repaired.profiles.length, 1);
        expect(repaired.activeProfileId, repaired.profiles.first.id);
        expect(repaired.activeProfile.name, 'Default');
      },
    );
  });

  group('Profile and orientation operations', () {
    test(
      'create, rename, duplicate, copy layout, cycle, delete, and guard last profile',
      () {
        VideoTouchGestureConfig config = VideoTouchGesturePresets.empty();
        expect(config.canDeleteProfile, isFalse);
        // Deleting the last profile is a safe no-op.
        expect(config.deleteProfile(config.activeProfileId), config);

        config = config.createProfile(
          id: 'right_hand',
          name: 'Right Hand',
          landscape: <VideoTouchGesture>[
            VideoTouchGesture(
              id: 'rh_swipe_left',
              trigger: VideoTouchTrigger.swipeLeft,
              action: VideoTouchAction.seekForward,
              area: VideoTouchGestureArea.freeRect(
                NormalizedRect.clamped(
                  left: 0.6,
                  top: 0.1,
                  right: 0.95,
                  bottom: 0.9,
                ),
              ),
            ),
          ],
          activate: true,
        );
        expect(config.profiles.length, 2);
        expect(config.activeProfileId, 'right_hand');
        expect(config.canDeleteProfile, isTrue);

        // Rename ignores blank strings.
        expect(config.renameProfile('right_hand', '   '), config);
        config = config.renameProfile('right_hand', 'One-Hand Right');
        expect(config.activeProfile.name, 'One-Hand Right');

        // Copy landscape -> portrait.
        config = config.copyOrientationLayout(
          profileId: 'right_hand',
          from: VideoTouchOrientation.landscape,
          to: VideoTouchOrientation.portrait,
        );
        expect(config.activeProfile.portrait.length, 1);
        expect(
          config.activeProfile.portrait.single.action,
          VideoTouchAction.seekForward,
        );

        // Duplicate without mirroring.
        config = config.duplicateProfile('right_hand', newName: 'Copy');
        expect(config.profiles.length, 3);

        // Cycle wraps around.
        config = config.selectProfile(config.profiles.first.id);
        config = config.cycleActiveProfile();
        expect(config.activeProfileId, 'right_hand');

        // Deleting the active profile promotes an adjacent remaining profile.
        config = config.deleteProfile('right_hand');
        expect(config.profiles.length, 2);
        expect(config.profileById('right_hand'), isNull);
        expect(config.profileById(config.activeProfileId), isNotNull);
      },
    );

    test(
      'duplicateProfileMirroredHorizontally mirrors geometry, optionally flips swipe, never flips semantic action, and never modifies globalGestures',
      () {
        final VideoTouchGesture globalGesture = VideoTouchGesture(
          id: 'g_left_corner',
          trigger: VideoTouchTrigger.swipeLeft,
          action: VideoTouchAction.toggleControls,
          area: VideoTouchGestureArea.grid(
            rows: 2,
            cols: 2,
            cells: const <VideoTouchGridCell>[VideoTouchGridCell(0, 0)],
          ),
        );
        final VideoTouchGestureConfig base = VideoTouchGestureConfig(
          activeProfileId: 'rh',
          globalGestures: VideoTouchGestureOrientationSet(
            landscape: <VideoTouchGesture>[globalGesture],
          ),
          profiles: <VideoTouchGestureProfile>[
            VideoTouchGestureProfile(
              id: 'rh',
              name: 'Right Hand',
              landscape: <VideoTouchGesture>[
                VideoTouchGesture(
                  id: 'swipe_seek',
                  trigger: VideoTouchTrigger.swipeLeft,
                  action: VideoTouchAction.seekForward,
                  area: VideoTouchGestureArea.grid(
                    rows: 2,
                    cols: 3,
                    cells: const <VideoTouchGridCell>[
                      VideoTouchGridCell(0, 0),
                      VideoTouchGridCell(1, 0),
                      VideoTouchGridCell(1, 1),
                    ],
                  ),
                ),
                VideoTouchGesture(
                  id: 'double_sub',
                  trigger: VideoTouchTrigger.doubleTap,
                  action: VideoTouchAction.nextSubtitle,
                  area: VideoTouchGestureArea.freeRect(
                    NormalizedRect.clamped(
                      left: 0.7,
                      top: 0.2,
                      right: 0.95,
                      bottom: 0.8,
                    ),
                  ),
                ),
              ],
            ),
          ],
        );

        final VideoTouchGestureConfig flipped = base
            .duplicateProfileMirroredHorizontally(
              'rh',
              newId: 'lh_flip',
              newName: 'Left Hand (Flipped)',
              flipHorizontalSwipeDirections: true,
            );
        final VideoTouchGestureProfile lhFlip = flipped.profileById('lh_flip')!;
        // Swipe trigger flipped Left -> Right, semantic action UNCHANGED (seekForward)!
        expect(lhFlip.landscape[0].trigger, VideoTouchTrigger.swipeRight);
        expect(lhFlip.landscape[0].action, VideoTouchAction.seekForward);
        // L-shape cells mirrored horizontally.
        expect(lhFlip.landscape[0].area.cells, <VideoTouchGridCell>[
          const VideoTouchGridCell(0, 2),
          const VideoTouchGridCell(1, 1),
          const VideoTouchGridCell(1, 2),
        ]);
        // FreeRect mirrored horizontally; nextSubtitle NOT flipped!
        expect(lhFlip.landscape[1].action, VideoTouchAction.nextSubtitle);
        expect(lhFlip.landscape[1].area.freeRect!.left, closeTo(0.05, 1e-9));
        expect(lhFlip.landscape[1].area.freeRect!.right, closeTo(0.3, 1e-9));
        // Global gestures NEVER altered by profile mirroring!
        expect(flipped.globalGestures, base.globalGestures);
        expect(
          flipped.globalGestures.landscape.single.trigger,
          VideoTouchTrigger.swipeLeft,
        );
        expect(
          flipped.globalGestures.landscape.single.area.cells,
          <VideoTouchGridCell>[const VideoTouchGridCell(0, 0)],
        );

        // With flipHorizontalSwipeDirections: false, swipe stays swipeLeft while area mirrors.
        final VideoTouchGestureConfig noFlip = base
            .duplicateProfileMirroredHorizontally(
              'rh',
              newId: 'lh_keep',
              newName: 'Left Hand (Keep Swipe)',
              flipHorizontalSwipeDirections: false,
            );
        final VideoTouchGestureProfile lhKeep = noFlip.profileById('lh_keep')!;
        expect(lhKeep.landscape[0].trigger, VideoTouchTrigger.swipeLeft);
        expect(lhKeep.landscape[0].action, VideoTouchAction.seekForward);
        expect(lhKeep.landscape[0].area.cells, <VideoTouchGridCell>[
          const VideoTouchGridCell(0, 2),
          const VideoTouchGridCell(1, 1),
          const VideoTouchGridCell(1, 2),
        ]);
        expect(noFlip.globalGestures, base.globalGestures);
      },
    );

    test(
      'switchGestureProfile degrades safely to no-op when target profile was deleted',
      () {
        VideoTouchGestureConfig config = VideoTouchGesturePresets.empty()
            .createProfile(id: 'cinema', name: 'Cinema');
        final VideoTouchGesture switchToCinema = VideoTouchGesture(
          id: 'go_cinema',
          trigger: VideoTouchTrigger.tripleTap,
          action: VideoTouchAction.switchGestureProfile,
          area: VideoTouchGestureArea.fullScreen,
          params: const <String, Object?>{
            VideoTouchParamKeys.mode: 'specific',
            VideoTouchParamKeys.targetProfileId: 'cinema',
          },
        );
        config = config.addGlobalGesture(
          orientation: VideoTouchOrientation.landscape,
          gesture: switchToCinema,
        );

        final VideoTouchSwitchProfileResult ok = config
            .resolveSwitchProfileAction(switchToCinema);
        expect(ok.didSwitch, isTrue);
        expect(ok.switchedTo?.id, 'cinema');
        expect(ok.missingTargetProfileId, isNull);

        // Delete target profile; gesture remains safely and resolves as no-op.
        final VideoTouchGestureConfig deleted = ok.config.deleteProfile(
          'cinema',
        );
        final VideoTouchSwitchProfileResult missing = deleted
            .resolveSwitchProfileAction(switchToCinema);
        expect(missing.didSwitch, isFalse);
        expect(missing.switchedTo, isNull);
        expect(missing.missingTargetProfileId, 'cinema');
        expect(missing.config.activeProfileId, deleted.activeProfileId);
      },
    );
  });

  group('Catalog integrity and continuous 2-axis session contract', () {
    test(
      'all action and trigger wire names are unique and extended actions exist',
      () {
        final Set<String> actionWires = <String>{
          for (final VideoTouchAction a in VideoTouchAction.values) a.wire,
        };
        expect(actionWires.length, VideoTouchAction.values.length);

        final Set<String> triggerWires = <String>{
          for (final VideoTouchTrigger t in VideoTouchTrigger.values) t.wire,
        };
        expect(triggerWires.length, VideoTouchTrigger.values.length);

        expect(
          VideoTouchAction.toggleOrientation.kind,
          VideoTouchActionKind.discrete,
        );
        expect(
          VideoTouchAction.toggleLiveChat.kind,
          VideoTouchActionKind.discrete,
        );
        expect(
          VideoTouchAction.openMineQueue.kind,
          VideoTouchActionKind.discrete,
        );
        expect(VideoTouchAction.swipeToLookup.isReservedFutureAction, isFalse);
        expect(
          isVideoTouchActionAvailableOn(
            VideoTouchAction.toggleOrientation,
            VideoTouchPlatform.windows,
          ),
          isFalse,
        );
        expect(
          isVideoTouchActionAvailableOn(
            VideoTouchAction.toggleOrientation,
            VideoTouchPlatform.android,
          ),
          isTrue,
        );
      },
    );

    test(
      'VideoTouchContinuousSession supports 2-axis + velocity lifecycle',
      () {
        final _RecordingContinuousSession session =
            _RecordingContinuousSession();
        session.onStart(
          VideoTouchContinuousStart(
            gestureId: 'lookup_1',
            action: VideoTouchAction.swipeToLookup,
            trigger: VideoTouchTrigger.dragHorizontal,
            axis: VideoTouchAxis.horizontal,
            params: const <String, Object?>{
              VideoTouchParamKeys.autoPauseOnStart: true,
            },
            localPos: const VideoTouchPoint(100, 300),
            globalPos: const VideoTouchPoint(100, 300),
            surfaceSize: const VideoTouchSize(800, 400),
            timestamp: const Duration(milliseconds: 10),
          ),
        );
        session.onUpdate(
          const VideoTouchContinuousUpdate(
            deltaPrimary: 18.0,
            cumulativePrimary: 18.0,
            velocityPrimary: 420.0,
            deltaPerpendicular: -6.0,
            cumulativePerpendicular: -6.0,
            velocityPerpendicular: -95.0,
            localPos: VideoTouchPoint(118, 294),
            globalPos: VideoTouchPoint(118, 294),
            surfaceSize: VideoTouchSize(800, 400),
            timestamp: Duration(milliseconds: 18),
          ),
        );
        session.onEnd(
          const VideoTouchContinuousEnd(
            cumulativePrimary: 18.0,
            cumulativePerpendicular: -6.0,
            velocityPrimary: 300.0,
            velocityPerpendicular: -50.0,
            localPos: VideoTouchPoint(118, 294),
            globalPos: VideoTouchPoint(118, 294),
            timestamp: Duration(milliseconds: 26),
          ),
        );
        session.onCancel();

        expect(session.started?.action, VideoTouchAction.swipeToLookup);
        expect(session.updates.single.velocityPrimary, 420.0);
        expect(session.updates.single.cumulativePerpendicular, -6.0);
        expect(session.ended?.cumulativePrimary, 18.0);
        expect(session.cancelled, isTrue);
      },
    );

    test(
      'round-trips edgeNavigationMode and visual indicator flags with legacy defaults',
      () {
        final VideoTouchGesture legacy = VideoTouchGesture(
          id: 'legacy_swipe',
          trigger: VideoTouchTrigger.dragHorizontal,
          action: VideoTouchAction.swipeToLookup,
          area: VideoTouchGestureArea.fullScreen,
        );
        expect(
          legacy.swipeLookupEdgeNavigationModeParam,
          VideoSwipeLookupEdgeNavigationMode.peek,
        );
        expect(legacy.swipeLookupShowPeekOffsetBadgeParam, isTrue);
        expect(legacy.swipeLookupShowEdgeIndicatorParam, isTrue);
        expect(legacy.swipeLookupShowCancelPillParam, isTrue);

        final VideoTouchGestureConfig config = VideoTouchGestureConfig(
          activeProfileId: 'study',
          profiles: <VideoTouchGestureProfile>[
            VideoTouchGestureProfile(
              id: 'study',
              name: 'Study',
              landscape: <VideoTouchGesture>[
                VideoTouchGesture(
                  id: 'swipe_clean',
                  trigger: VideoTouchTrigger.dragHorizontal,
                  action: VideoTouchAction.swipeToLookup,
                  area: VideoTouchGestureArea.fullScreen,
                  params: const <String, Object?>{
                    VideoTouchParamKeys.edgeNavigationMode: 'seek',
                    VideoTouchParamKeys.showPeekOffsetBadge: false,
                    VideoTouchParamKeys.showEdgeIndicator: false,
                    VideoTouchParamKeys.showCancelPill: false,
                  },
                ),
              ],
            ),
          ],
        );

        final VideoTouchGesture decoded = VideoTouchGestureConfig.decode(
          config.encode(),
        ).profiles.single.landscape.single;
        expect(
          decoded.swipeLookupEdgeNavigationModeParam,
          VideoSwipeLookupEdgeNavigationMode.seek,
        );
        expect(decoded.swipeLookupShowPeekOffsetBadgeParam, isFalse);
        expect(decoded.swipeLookupShowEdgeIndicatorParam, isFalse);
        expect(decoded.swipeLookupShowCancelPillParam, isFalse);
      },
    );

    test(
      'Swipe-to-Lookup custom #RRGGBB highlightColor survives JSON round-trip, mirroring, and rejects invalid values',
      () {
        expect(
          VideoSwipeLookupHighlightColorSpec.fromWire('cyan'),
          const VideoSwipeLookupHighlightColorSpec.preset(
            VideoSwipeLookupHighlightColor.cyan,
          ),
        );
        final VideoSwipeLookupHighlightColorSpec custom =
            VideoSwipeLookupHighlightColorSpec.fromWire('  #ff6b00  ');
        expect(custom.isCustom, isTrue);
        expect(custom.preset, isNull);
        expect(custom.customArgb, 0xFFFF6B00);
        expect(custom.wire, '#FF6B00');
        expect(
          VideoSwipeLookupHighlightColorSpec.fromWire('#12'),
          VideoSwipeLookupHighlightColorSpec.defaultSpec,
        );
        expect(
          VideoSwipeLookupHighlightColorSpec.fromWire('unknown'),
          VideoSwipeLookupHighlightColorSpec.defaultSpec,
        );

        final VideoTouchGestureConfig config = VideoTouchGestureConfig(
          activeProfileId: 'p1',
          profiles: <VideoTouchGestureProfile>[
            VideoTouchGestureProfile(
              id: 'p1',
              name: 'P1',
              landscape: <VideoTouchGesture>[
                VideoTouchGesture(
                  id: 'swipe_custom_hex',
                  trigger: VideoTouchTrigger.swipeRight,
                  action: VideoTouchAction.swipeToLookup,
                  area: VideoTouchGestureArea.freeRect(
                    NormalizedRect.clamped(
                      left: 0.1,
                      top: 0.6,
                      right: 0.9,
                      bottom: 0.95,
                    ),
                  ),
                  params: const <String, Object?>{
                    VideoTouchParamKeys.highlightColor: '#FF6B00',
                  },
                ),
              ],
            ),
          ],
        );

        final VideoTouchGesture decoded = VideoTouchGestureConfig.decode(
          config.encode(),
        ).profiles.single.landscape.single;
        expect(decoded.swipeLookupHighlightColorSpecParam, custom);
        expect(decoded.swipeLookupHighlightColorSpecParam.wire, '#FF6B00');

        final VideoTouchGesture mirrored = config
            .duplicateProfileMirroredHorizontally(
              'p1',
              newId: 'p1_mirror',
              newName: 'P1 Mirror',
            )
            .profileById('p1_mirror')!
            .landscape
            .single;
        expect(mirrored.swipeLookupHighlightColorSpecParam.wire, '#FF6B00');
      },
    );
  });
}

import 'package:fushi/src/media/video/touch_gestures/video_touch_gestures.dart';
import 'package:test/test.dart';

void main() {
  group('Red error conflicts', () {
    test(
      'detects same-trigger overlap with exact intersection rects (including L-shape)',
      () {
        final VideoTouchGestureConfig config = VideoTouchGestureConfig(
          activeProfileId: 'p1',
          profiles: <VideoTouchGestureProfile>[
            VideoTouchGestureProfile(
              id: 'p1',
              name: 'Default',
              landscape: <VideoTouchGesture>[
                VideoTouchGesture(
                  id: 'a',
                  trigger: VideoTouchTrigger.doubleTap,
                  action: VideoTouchAction.seekBackward,
                  area: VideoTouchGestureArea.grid(
                    rows: 2,
                    cols: 2,
                    cells: const <VideoTouchGridCell>[
                      VideoTouchGridCell(0, 0),
                      VideoTouchGridCell(1, 0),
                      VideoTouchGridCell(1, 1),
                    ],
                  ),
                ),
                VideoTouchGesture(
                  id: 'b',
                  trigger: VideoTouchTrigger.doubleTap,
                  action: VideoTouchAction.togglePlayPause,
                  area: VideoTouchGestureArea.freeRect(
                    NormalizedRect.clamped(
                      left: 0.6,
                      top: 0.25,
                      right: 0.9,
                      bottom: 0.75,
                    ),
                  ),
                ),
              ],
            ),
          ],
        );

        final List<VideoTouchGestureDiagnostic> diags =
            VideoTouchGestureDiagnostics.analyzeOrientation(
              config: config,
              orientation: VideoTouchOrientation.landscape,
              platform: VideoTouchPlatform.android,
            );
        expect(diags.length, 1);
        expect(diags.single.severity, VideoTouchDiagnosticSeverity.error);
        expect(diags.single.kind, VideoTouchDiagnosticKind.sameTriggerOverlap);
        expect(diags.single.intersections, <NormalizedRect>[
          NormalizedRect.rawClamped(
            left: 0.6,
            top: 0.5,
            right: 0.9,
            bottom: 0.75,
          ),
        ]);
      },
    );

    test(
      'detects continuous drag vs discrete swipe conflict on same axis only',
      () {
        final VideoTouchGestureConfig config = VideoTouchGestureConfig(
          activeProfileId: 'p1',
          profiles: <VideoTouchGestureProfile>[
            VideoTouchGestureProfile(
              id: 'p1',
              name: 'Default',
              landscape: <VideoTouchGesture>[
                VideoTouchGesture(
                  id: 'drag_h',
                  trigger: VideoTouchTrigger.dragHorizontal,
                  action: VideoTouchAction.scrubSeek,
                  area: VideoTouchGestureArea.fullScreen,
                ),
                VideoTouchGesture(
                  id: 'swipe_l',
                  trigger: VideoTouchTrigger.swipeLeft,
                  action: VideoTouchAction.nextSubtitle,
                  area: VideoTouchGestureArea.grid(
                    rows: 1,
                    cols: 2,
                    cells: const <VideoTouchGridCell>[VideoTouchGridCell(0, 0)],
                  ),
                ),
                VideoTouchGesture(
                  id: 'swipe_u',
                  trigger: VideoTouchTrigger.swipeUp,
                  action: VideoTouchAction.volumeUp,
                  area: VideoTouchGestureArea.grid(
                    rows: 1,
                    cols: 2,
                    cells: const <VideoTouchGridCell>[VideoTouchGridCell(0, 1)],
                  ),
                ),
              ],
            ),
          ],
        );

        final List<VideoTouchGestureDiagnostic> errors =
            VideoTouchGestureDiagnostics.analyzeOrientation(
              config: config,
              orientation: VideoTouchOrientation.landscape,
              platform: VideoTouchPlatform.android,
            ).where((VideoTouchGestureDiagnostic d) => d.isError).toList();

        expect(errors.length, 1);
        expect(
          errors.single.kind,
          VideoTouchDiagnosticKind.continuousVsSwipeSameAxisOverlap,
        );
        expect(errors.single.primaryGestureId, 'drag_h');
        expect(errors.single.secondaryGestureId, 'swipe_l');
        expect(errors.single.intersections, <NormalizedRect>[
          NormalizedRect.rawClamped(
            left: 0.0,
            top: 0.0,
            right: 0.5,
            bottom: 1.0,
          ),
        ]);
      },
    );

    test(
      'detects longPress vs holdAndRelease overlap as Red error (profile & global)',
      () {
        final VideoTouchGestureConfig config = VideoTouchGestureConfig(
          activeProfileId: 'p1',
          globalGestures: VideoTouchGestureOrientationSet(
            landscape: <VideoTouchGesture>[
              VideoTouchGesture(
                id: 'global_long_press',
                trigger: VideoTouchTrigger.longPress,
                action: VideoTouchAction.toggleMute,
                area: VideoTouchGestureArea.grid(
                  rows: 1,
                  cols: 2,
                  cells: const <VideoTouchGridCell>[VideoTouchGridCell(0, 0)],
                ),
              ),
            ],
          ),
          profiles: <VideoTouchGestureProfile>[
            VideoTouchGestureProfile(
              id: 'p1',
              name: 'Default',
              landscape: <VideoTouchGesture>[
                VideoTouchGesture(
                  id: 'local_hold',
                  trigger: VideoTouchTrigger.holdAndRelease,
                  action: VideoTouchAction.temporarySpeed,
                  area: VideoTouchGestureArea.fullScreen,
                ),
              ],
              portrait: <VideoTouchGesture>[
                VideoTouchGesture(
                  id: 'p_long',
                  trigger: VideoTouchTrigger.longPress,
                  action: VideoTouchAction.toggleMute,
                  area: VideoTouchGestureArea.fullScreen,
                ),
                VideoTouchGesture(
                  id: 'p_hold',
                  trigger: VideoTouchTrigger.holdAndRelease,
                  action: VideoTouchAction.temporaryPause,
                  area: VideoTouchGestureArea.fullScreen,
                ),
              ],
            ),
          ],
        );

        final List<VideoTouchGestureDiagnostic> landErrors =
            VideoTouchGestureDiagnostics.analyzeOrientation(
              config: config,
              orientation: VideoTouchOrientation.landscape,
              platform: VideoTouchPlatform.android,
            ).where((VideoTouchGestureDiagnostic d) => d.isError).toList();
        expect(landErrors.length, 1);
        expect(
          landErrors.single.kind,
          VideoTouchDiagnosticKind.longPressVsHoldAndReleaseOverlap,
        );
        expect(landErrors.single.primaryScope, VideoTouchGestureScope.global);
        expect(
          landErrors.single.secondaryScope,
          VideoTouchGestureScope.profile,
        );

        final List<VideoTouchGestureDiagnostic> portErrors =
            VideoTouchGestureDiagnostics.analyzeOrientation(
              config: config,
              orientation: VideoTouchOrientation.portrait,
              platform: VideoTouchPlatform.android,
            ).where((VideoTouchGestureDiagnostic d) => d.isError).toList();
        expect(portErrors.length, 1);
        expect(
          portErrors.single.kind,
          VideoTouchDiagnosticKind.longPressVsHoldAndReleaseOverlap,
        );
      },
    );

    test(
      'opposite discrete swipes, touching edges, and disabled gestures do NOT conflict',
      () {
        final VideoTouchGestureConfig config = VideoTouchGestureConfig(
          activeProfileId: 'p1',
          profiles: <VideoTouchGestureProfile>[
            VideoTouchGestureProfile(
              id: 'p1',
              name: 'Default',
              landscape: <VideoTouchGesture>[
                VideoTouchGesture(
                  id: 'swipe_left',
                  trigger: VideoTouchTrigger.swipeLeft,
                  action: VideoTouchAction.seekForward,
                  area: VideoTouchGestureArea.fullScreen,
                ),
                VideoTouchGesture(
                  id: 'swipe_right',
                  trigger: VideoTouchTrigger.swipeRight,
                  action: VideoTouchAction.seekBackward,
                  area: VideoTouchGestureArea.fullScreen,
                ),
                VideoTouchGesture(
                  id: 'swipe_up',
                  trigger: VideoTouchTrigger.swipeUp,
                  action: VideoTouchAction.volumeUp,
                  area: VideoTouchGestureArea.fullScreen,
                ),
                VideoTouchGesture(
                  id: 'swipe_down',
                  trigger: VideoTouchTrigger.swipeDown,
                  action: VideoTouchAction.volumeDown,
                  area: VideoTouchGestureArea.fullScreen,
                ),
                VideoTouchGesture(
                  id: 'disabled_dup',
                  enabled: false,
                  trigger: VideoTouchTrigger.swipeLeft,
                  action: VideoTouchAction.nextSubtitle,
                  area: VideoTouchGestureArea.fullScreen,
                ),
              ],
            ),
          ],
        );

        expect(
          VideoTouchGestureDiagnostics.analyzeOrientation(
            config: config,
            orientation: VideoTouchOrientation.landscape,
            platform: VideoTouchPlatform.android,
          ),
          isEmpty,
        );
      },
    );

    test('detects incompatible trigger/action kind mismatch', () {
      final VideoTouchGestureConfig config = VideoTouchGestureConfig(
        activeProfileId: 'p1',
        profiles: <VideoTouchGestureProfile>[
          VideoTouchGestureProfile(
            id: 'p1',
            name: 'Default',
            landscape: <VideoTouchGesture>[
              VideoTouchGesture(
                id: 'bad_kind',
                trigger: VideoTouchTrigger.dragHorizontal,
                action: VideoTouchAction.toggleMute,
                area: VideoTouchGestureArea.fullScreen,
              ),
            ],
          ),
        ],
      );
      final List<VideoTouchGestureDiagnostic> diags =
          VideoTouchGestureDiagnostics.analyzeOrientation(
            config: config,
            orientation: VideoTouchOrientation.landscape,
            platform: VideoTouchPlatform.android,
          );
      expect(
        diags.any(
          (VideoTouchGestureDiagnostic d) =>
              d.isError &&
              d.kind == VideoTouchDiagnosticKind.incompatibleTriggerAction,
        ),
        isTrue,
      );
    });
  });

  group(
    'Amber warnings: latency, global cross-profile, platform, and dangling target',
    () {
      test('reports multi-tap latency warning carrying multiTapWindowMs', () {
        final VideoTouchGestureConfig config = VideoTouchGestureConfig(
          activeProfileId: 'p1',
          settings: VideoTouchGestureGlobalSettings(multiTapWindowMs: 280),
          profiles: <VideoTouchGestureProfile>[
            VideoTouchGestureProfile(
              id: 'p1',
              name: 'Default',
              landscape: <VideoTouchGesture>[
                VideoTouchGesture(
                  id: 't1',
                  trigger: VideoTouchTrigger.singleTap,
                  action: VideoTouchAction.toggleControls,
                  area: VideoTouchGestureArea.fullScreen,
                ),
                VideoTouchGesture(
                  id: 't2',
                  trigger: VideoTouchTrigger.doubleTap,
                  action: VideoTouchAction.togglePlayPause,
                  area: VideoTouchGestureArea.fullScreen,
                ),
                VideoTouchGesture(
                  id: 't3',
                  trigger: VideoTouchTrigger.tripleTap,
                  action: VideoTouchAction.toggleMute,
                  area: VideoTouchGestureArea.grid(
                    rows: 1,
                    cols: 2,
                    cells: const <VideoTouchGridCell>[VideoTouchGridCell(0, 1)],
                  ),
                ),
              ],
            ),
          ],
        );

        final List<VideoTouchGestureDiagnostic> diags =
            VideoTouchGestureDiagnostics.analyzeOrientation(
              config: config,
              orientation: VideoTouchOrientation.landscape,
              platform: VideoTouchPlatform.android,
            );
        expect(
          diags.every((VideoTouchGestureDiagnostic d) => d.isWarning),
          isTrue,
        );
        expect(diags.length, 3);
        expect(
          diags.every(
            (VideoTouchGestureDiagnostic d) =>
                d.kind == VideoTouchDiagnosticKind.multiTapLatency &&
                d.latencyWindowMs == 280,
          ),
          isTrue,
        );
      });

      test('detects global gesture conflicting with an INACTIVE profile', () {
        final VideoTouchGestureConfig config = VideoTouchGestureConfig(
          activeProfileId: 'active',
          globalGestures: VideoTouchGestureOrientationSet(
            landscape: <VideoTouchGesture>[
              VideoTouchGesture(
                id: 'global_double',
                trigger: VideoTouchTrigger.doubleTap,
                action: VideoTouchAction.switchGestureProfile,
                area: VideoTouchGestureArea.fullScreen,
              ),
            ],
          ),
          profiles: <VideoTouchGestureProfile>[
            VideoTouchGestureProfile(id: 'active', name: 'Active'),
            VideoTouchGestureProfile(
              id: 'inactive',
              name: 'Inactive',
              landscape: <VideoTouchGesture>[
                VideoTouchGesture(
                  id: 'inactive_double',
                  trigger: VideoTouchTrigger.doubleTap,
                  action: VideoTouchAction.togglePlayPause,
                  area: VideoTouchGestureArea.fullScreen,
                ),
              ],
            ),
          ],
        );

        final List<VideoTouchGestureDiagnostic> globalDiags =
            VideoTouchGestureDiagnostics.analyzeGlobalGestureAcrossAllProfiles(
              config: config,
              orientation: VideoTouchOrientation.landscape,
              platform: VideoTouchPlatform.android,
              focusGlobalGestureId: 'global_double',
            );
        expect(globalDiags.length, 1);
        expect(globalDiags.single.profileId, 'inactive');
        expect(
          globalDiags.single.kind,
          VideoTouchDiagnosticKind.sameTriggerOverlap,
        );
      });

      test(
        'warns on platform-unavailable actions (brightness/orientation on desktop, PiP on iOS, frame-step on mobile)',
        () {
          final VideoTouchGestureConfig config = VideoTouchGestureConfig(
            activeProfileId: 'p1',
            profiles: <VideoTouchGestureProfile>[
              VideoTouchGestureProfile(
                id: 'p1',
                name: 'Default',
                landscape: <VideoTouchGesture>[
                  VideoTouchGesture(
                    id: 'bright',
                    trigger: VideoTouchTrigger.dragVertical,
                    action: VideoTouchAction.adjustBrightness,
                    area: VideoTouchGestureArea.fullScreen,
                  ),
                  VideoTouchGesture(
                    id: 'orient',
                    trigger: VideoTouchTrigger.singleTap,
                    action: VideoTouchAction.toggleOrientation,
                    area: VideoTouchGestureArea.fullScreen,
                  ),
                  VideoTouchGesture(
                    id: 'pip',
                    trigger: VideoTouchTrigger.doubleTap,
                    action: VideoTouchAction.toggleMiniWindow,
                    area: VideoTouchGestureArea.fullScreen,
                  ),
                  VideoTouchGesture(
                    id: 'frame_next',
                    trigger: VideoTouchTrigger.tripleTap,
                    action: VideoTouchAction.nextFrame,
                    area: VideoTouchGestureArea.fullScreen,
                  ),
                ],
              ),
            ],
          );

          final List<VideoTouchGestureDiagnostic> desktopDiags =
              VideoTouchGestureDiagnostics.analyzeOrientation(
                config: config,
                orientation: VideoTouchOrientation.landscape,
                platform: VideoTouchPlatform.windows,
              );
          expect(
            desktopDiags.map(
              (VideoTouchGestureDiagnostic d) => d.unavailableReason,
            ),
            containsAll(<VideoTouchPlatformUnavailableReason>[
              VideoTouchPlatformUnavailableReason.desktopNoBrightness,
              VideoTouchPlatformUnavailableReason.desktopNoOrientationToggle,
            ]),
          );

          final List<VideoTouchGestureDiagnostic> iosDiags =
              VideoTouchGestureDiagnostics.analyzeOrientation(
                config: config,
                orientation: VideoTouchOrientation.landscape,
                platform: VideoTouchPlatform.ios,
              );
          expect(
            iosDiags.map(
              (VideoTouchGestureDiagnostic d) => d.unavailableReason,
            ),
            containsAll(<VideoTouchPlatformUnavailableReason>[
              VideoTouchPlatformUnavailableReason.iosNoPictureInPicture,
              VideoTouchPlatformUnavailableReason.mobileNoFrameStep,
            ]),
          );
        },
      );

      test(
        'warns on dangling targetProfileId after target profile is deleted',
        () {
          VideoTouchGestureConfig config = VideoTouchGesturePresets.empty()
              .createProfile(id: 'alt', name: 'Alt')
              .addGlobalGesture(
                orientation: VideoTouchOrientation.landscape,
                gesture: VideoTouchGesture(
                  id: 'switch_alt',
                  trigger: VideoTouchTrigger.tripleTap,
                  action: VideoTouchAction.switchGestureProfile,
                  area: VideoTouchGestureArea.fullScreen,
                  params: const <String, Object?>{
                    VideoTouchParamKeys.mode: 'specific',
                    VideoTouchParamKeys.targetProfileId: 'alt',
                  },
                ),
              )
              .deleteProfile('alt');

          final List<VideoTouchGestureDiagnostic> diags =
              VideoTouchGestureDiagnostics.analyzeOrientation(
                config: config,
                orientation: VideoTouchOrientation.landscape,
                platform: VideoTouchPlatform.android,
              );
          expect(diags.length, 1);
          expect(diags.single.severity, VideoTouchDiagnosticSeverity.warning);
          expect(
            diags.single.kind,
            VideoTouchDiagnosticKind.danglingProfileTarget,
          );
          expect(diags.single.missingTargetProfileId, 'alt');
        },
      );
    },
  );

  group('Anti-lockout guard', () {
    test('checks enabled effective gestures (global + profile)', () {
      final VideoTouchGestureConfig empty = VideoTouchGesturePresets.empty();
      expect(
        hasControlsToggleGesture(
          empty,
          orientation: VideoTouchOrientation.landscape,
        ),
        isFalse,
      );
      expect(
        needsEmergencyControlsFallback(
          empty,
          orientation: VideoTouchOrientation.landscape,
        ),
        isTrue,
      );

      final VideoTouchGestureConfig withGlobal = empty.addGlobalGesture(
        orientation: VideoTouchOrientation.landscape,
        gesture: VideoTouchGesture(
          id: 'g_controls',
          trigger: VideoTouchTrigger.singleTap,
          action: VideoTouchAction.toggleControls,
          area: VideoTouchGestureArea.fullScreen,
        ),
      );
      expect(
        hasControlsToggleGesture(
          withGlobal,
          orientation: VideoTouchOrientation.landscape,
        ),
        isTrue,
      );
      expect(
        needsEmergencyControlsFallback(
          withGlobal,
          orientation: VideoTouchOrientation.portrait,
        ),
        isTrue,
      );

      final VideoTouchGestureConfig disabled = withGlobal
          .setGlobalGestureEnabled(
            orientation: VideoTouchOrientation.landscape,
            gestureId: 'g_controls',
            enabled: false,
          );
      expect(
        needsEmergencyControlsFallback(
          disabled,
          orientation: VideoTouchOrientation.landscape,
        ),
        isTrue,
      );
    });
  });
}

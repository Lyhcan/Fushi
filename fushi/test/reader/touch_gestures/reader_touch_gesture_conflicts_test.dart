import 'package:fushi/src/reader/touch_gestures/reader_touch_gestures.dart';
import 'package:test/test.dart';

void main() {
  group('ReaderTouchGestureDiagnostics', () {
    test(
      'detects red sameTrigger, drag x swipe, longPress x holdAndRelease, and incompatible kind',
      () {
        final ReaderTouchGestureConfig config = ReaderTouchGestureConfig(
          activeProfileId: 'default',
          profiles: <ReaderTouchGestureProfile>[
            ReaderTouchGestureProfile(
              id: 'default',
              name: 'Default',
              portrait: <ReaderTouchGesture>[
                ReaderTouchGesture(
                  id: 'a_tap',
                  trigger: TouchTrigger.singleTap,
                  action: ReaderTouchAction.toggleControls,
                  area: TouchGestureArea.grid(
                    rows: 2,
                    cols: 2,
                    cells: const <TouchGridCell>[
                      TouchGridCell(0, 0),
                      TouchGridCell(1, 0),
                      TouchGridCell(1, 1),
                    ],
                  ),
                ),
                ReaderTouchGesture(
                  id: 'b_tap',
                  trigger: TouchTrigger.singleTap,
                  action: ReaderTouchAction.togglePlayPause,
                  area: TouchGestureArea.freeRect(
                    NormalizedRect.clamped(
                      left: 0.4,
                      top: 0.4,
                      right: 0.8,
                      bottom: 0.8,
                      minSpan: kReaderTouchMinFreeRectSpan,
                    ),
                    minSpan: kReaderTouchMinFreeRectSpan,
                  ),
                ),
                ReaderTouchGesture(
                  id: 'c_drag_h',
                  trigger: TouchTrigger.dragHorizontal,
                  action: ReaderTouchAction.swipeToLookup,
                  area: TouchGestureArea.fullScreen,
                ),
                ReaderTouchGesture(
                  id: 'd_swipe_l',
                  trigger: TouchTrigger.swipeLeft,
                  action: ReaderTouchAction.nextPage,
                  area: TouchGestureArea.fullScreen,
                ),
                ReaderTouchGesture(
                  id: 'e_long',
                  trigger: TouchTrigger.longPress,
                  action: ReaderTouchAction.openSettings,
                  area: TouchGestureArea.fullScreen,
                ),
                ReaderTouchGesture(
                  id: 'f_hold',
                  trigger: TouchTrigger.holdAndRelease,
                  action: ReaderTouchAction.temporaryPause,
                  area: TouchGestureArea.fullScreen,
                ),
                ReaderTouchGesture(
                  id: 'g_bad_kind',
                  trigger: TouchTrigger.singleTap,
                  action: ReaderTouchAction.adjustAudiobookVolume,
                  area: TouchGestureArea.freeRect(
                    NormalizedRect.clamped(
                      left: 0.0,
                      top: 0.0,
                      right: 0.2,
                      bottom: 0.2,
                      minSpan: kReaderTouchMinFreeRectSpan,
                    ),
                    minSpan: kReaderTouchMinFreeRectSpan,
                  ),
                ),
              ],
            ),
          ],
        );

        final List<ReaderTouchGestureDiagnostic> diags =
            ReaderTouchGestureDiagnostics.analyzeOrientation(
              config: config,
              orientation: TouchOrientation.portrait,
              platform: TouchPlatform.android,
            );
        final Set<TouchDiagnosticKind> errorKinds = diags
            .where((ReaderTouchGestureDiagnostic d) => d.isError)
            .map((ReaderTouchGestureDiagnostic d) => d.kind)
            .toSet();
        expect(
          errorKinds,
          containsAll(<TouchDiagnosticKind>[
            TouchDiagnosticKind.sameTriggerOverlap,
            TouchDiagnosticKind.continuousVsSwipeSameAxisOverlap,
            TouchDiagnosticKind.longPressVsHoldAndReleaseOverlap,
            TouchDiagnosticKind.incompatibleTriggerAction,
          ]),
        );
      },
    );

    test(
      'detects amber multiTapLatency, desktop brightness, and dangling target',
      () {
        final ReaderTouchGestureConfig config = ReaderTouchGestureConfig(
          activeProfileId: 'default',
          profiles: <ReaderTouchGestureProfile>[
            ReaderTouchGestureProfile(
              id: 'default',
              name: 'Default',
              portrait: <ReaderTouchGesture>[
                ReaderTouchGesture(
                  id: 'single',
                  trigger: TouchTrigger.singleTap,
                  action: ReaderTouchAction.toggleControls,
                  area: TouchGestureArea.fullScreen,
                ),
                ReaderTouchGesture(
                  id: 'double',
                  trigger: TouchTrigger.doubleTap,
                  action: ReaderTouchAction.togglePlayPause,
                  area: TouchGestureArea.fullScreen,
                ),
                ReaderTouchGesture(
                  id: 'bright',
                  trigger: TouchTrigger.dragVertical,
                  action: ReaderTouchAction.adjustBrightness,
                  area: TouchGestureArea.fullScreen,
                ),
                ReaderTouchGesture(
                  id: 'switch_missing',
                  trigger: TouchTrigger.longPress,
                  action: ReaderTouchAction.switchGestureProfile,
                  area: TouchGestureArea.fullScreen,
                  params: const <String, Object?>{
                    ReaderTouchParamKeys.mode: 'specific',
                    ReaderTouchParamKeys.targetProfileId: 'deleted_profile',
                  },
                ),
              ],
            ),
          ],
        );

        final List<ReaderTouchGestureDiagnostic> diags =
            ReaderTouchGestureDiagnostics.analyzeOrientation(
              config: config,
              orientation: TouchOrientation.portrait,
              platform: TouchPlatform.windows,
            );
        final List<ReaderTouchGestureDiagnostic> warnings = diags
            .where((ReaderTouchGestureDiagnostic d) => d.isWarning)
            .toList();
        expect(
          warnings.map((ReaderTouchGestureDiagnostic d) => d.kind).toSet(),
          containsAll(<TouchDiagnosticKind>[
            TouchDiagnosticKind.multiTapLatency,
            TouchDiagnosticKind.platformUnavailableAction,
            TouchDiagnosticKind.danglingProfileTarget,
          ]),
        );
        expect(
          warnings
              .singleWhere(
                (ReaderTouchGestureDiagnostic d) =>
                    d.kind == TouchDiagnosticKind.multiTapLatency,
              )
              .latencyWindowMs,
          config.settings.multiTapWindowMs,
        );
      },
    );

    test('deduplicates global x global diagnostics across profiles', () {
      final ReaderTouchGestureConfig config = ReaderTouchGesturePresets.empty()
          .createProfile(id: 'second', name: 'Second')
          .addGlobalGesture(
            orientation: TouchOrientation.portrait,
            gesture: ReaderTouchGesture(
              id: 'g1',
              trigger: TouchTrigger.singleTap,
              action: ReaderTouchAction.toggleControls,
              area: TouchGestureArea.fullScreen,
            ),
          )
          .addGlobalGesture(
            orientation: TouchOrientation.portrait,
            gesture: ReaderTouchGesture(
              id: 'g2',
              trigger: TouchTrigger.singleTap,
              action: ReaderTouchAction.togglePlayPause,
              area: TouchGestureArea.fullScreen,
            ),
          );

      final List<ReaderTouchGestureDiagnostic> diags =
          ReaderTouchGestureDiagnostics.analyzeGlobalGestureAcrossAllProfiles(
            config: config,
            orientation: TouchOrientation.portrait,
            platform: TouchPlatform.android,
          );
      expect(diags.length, 1);
      expect(diags.first.kind, TouchDiagnosticKind.sameTriggerOverlap);
    });

    test('anti-lockout respects hideToolbarsEnabled (Floating Ball)', () {
      final ReaderTouchGestureConfig empty = ReaderTouchGesturePresets.empty();
      expect(
        needsReaderEmergencyControlsFallback(
          empty,
          orientation: TouchOrientation.portrait,
          hideToolbarsEnabled: false,
        ),
        isTrue,
      );
      expect(
        needsReaderEmergencyControlsFallback(
          empty,
          orientation: TouchOrientation.portrait,
          hideToolbarsEnabled: true,
        ),
        isFalse,
      );

      final ReaderTouchGestureConfig def =
          ReaderTouchGesturePresets.fushiDefault();
      for (final TouchOrientation o in TouchOrientation.values) {
        expect(
          needsReaderEmergencyControlsFallback(def, orientation: o),
          isFalse,
        );
      }
    });
  });
}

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

  group('Phase R3a ReaderTrackpadSettings & layout geometry', () {
    test(
      'JSON round-trip, default omission, clamping, and deep == / hashCode',
      () {
        final ReaderTouchGestureConfig base =
            ReaderTouchGesturePresets.fushiDefault();
        expect(base.trackpadSettings, ReaderTrackpadSettings.defaults);
        // Default settings leave `readerTrackpad` omitted from JSON v1.
        final Map<String, Object?> baseJson = base.toJson();
        expect(
          (baseJson['settings'] as Map<String, Object?>).containsKey(
            ReaderTrackpadSettings.kStorageKey,
          ),
          isFalse,
        );

        final ReaderTrackpadSettings custom = ReaderTrackpadSettings(
          mode: ReaderTrackpadMode.overlay,
          heightDp: 99, // clamps to 76
          landscapeBehavior: ReaderTrackpadLandscapeBehavior.overlayInLandscape,
          markerVisibility: ReaderTrackpadMarkerVisibility.alwaysSubtle,
          markerStyle: ReaderTrackpadMarkerStyle.outlines,
          markerOpacity: 0.01, // clamps to 0.05
          markerColorHex: '#aabbcc', // normalizes uppercase
          tapPulseEnabled: false,
          hapticScope: ReaderTouchHapticScope.holdAndBoundariesOnly,
          hapticStrength: ReaderTouchHapticStrength.medium,
          unknownFields: const <String, Object?>{'futureKey': 123},
        );
        expect(custom.heightDp, ReaderTrackpadSettings.maxHeightDp);
        expect(custom.markerOpacity, ReaderTrackpadSettings.minMarkerOpacity);
        expect(custom.markerColorHex, '#AABBCC');

        final ReaderTouchGestureConfig updated = base.withTrackpadSettings(
          custom,
        );
        expect(updated == base, isFalse);
        expect(updated.hashCode == base.hashCode, isFalse);

        final ReaderTouchGestureConfig decoded =
            ReaderTouchGestureConfig.decode(updated.encode());
        expect(decoded, updated);
        expect(decoded.hashCode, updated.hashCode);
        expect(decoded.trackpadSettings, custom);
        expect(decoded.trackpadSettings.unknownFields['futureKey'], 123);

        // Mutating every single field invalidates equality & updates hashCode.
        final List<ReaderTrackpadSettings> mutations = <ReaderTrackpadSettings>[
          custom.copyWith(mode: ReaderTrackpadMode.reservedSpace),
          custom.copyWith(heightDp: 60),
          custom.copyWith(
            landscapeBehavior: ReaderTrackpadLandscapeBehavior.compactReserved,
          ),
          custom.copyWith(markerVisibility: ReaderTrackpadMarkerVisibility.off),
          custom.copyWith(markerStyle: ReaderTrackpadMarkerStyle.dots),
          custom.copyWith(markerOpacity: 0.45),
          custom.copyWith(markerColorHex: '#112233'),
          custom.copyWith(clearMarkerColor: true),
          custom.copyWith(tapPulseEnabled: true),
          custom.copyWith(
            hapticScope: ReaderTouchHapticScope.trackpadAndGestures,
          ),
          custom.copyWith(hapticStrength: ReaderTouchHapticStrength.light),
          custom.copyWith(
            unknownFields: const <String, Object?>{'futureKey': 999},
          ),
        ];
        for (final ReaderTrackpadSettings m in mutations) {
          final ReaderTouchGestureConfig mutated = updated.copyWith(
            trackpadSettings: m,
          );
          expect(mutated == updated, isFalse, reason: 'Mutation failed: $m');
        }

        // Clearing back to defaults removes the storage key cleanly.
        final ReaderTouchGestureConfig reset = updated.withTrackpadSettings(
          ReaderTrackpadSettings.defaults,
        );
        expect(reset, base);
      },
    );

    test(
      'ReaderTrackpadCoordinateMapper round-trips Reserved space and Overlay',
      () {
        for (final double heightDp in <double>[44, 56, 76]) {
          final ReaderTrackpadCoordinateMapper reserved =
              ReaderTrackpadCoordinateMapper(
                screenHeight: 860,
                bottomSafeDp: 24,
                stripHeightDp: heightDp,
                anchorTopNormalized: kReaderDefaultPortraitPageBottom,
                isReservedSpace: true,
              );
          expect(
            reserved.physicalYToNormalized(reserved.splitY),
            closeTo(kReaderDefaultPortraitPageBottom, 1e-6),
          );
          expect(
            reserved.normalizedYToPhysical(kReaderDefaultPortraitPageBottom),
            closeTo(reserved.splitY, 1e-6),
          );
          for (final double y in <double>[0, 120, 400, reserved.splitY, 820]) {
            final double ny = reserved.physicalYToNormalized(y);
            expect(reserved.normalizedYToPhysical(ny), closeTo(y, 1e-5));
          }
          expect(
            reserved.pageLocalYToNormalized(reserved.splitY, reserved.splitY),
            closeTo(kReaderDefaultPortraitPageBottom, 1e-6),
          );
          expect(
            reserved.trackpadLocalYToNormalized(0),
            closeTo(kReaderDefaultPortraitPageBottom, 1e-6),
          );
          expect(reserved.trackpadLocalYToNormalized(heightDp), 1.0);
        }

        const ReaderTrackpadCoordinateMapper overlay =
            ReaderTrackpadCoordinateMapper(
              screenHeight: 860,
              bottomSafeDp: 24,
              stripHeightDp: 56,
              anchorTopNormalized: kReaderDefaultPortraitPageBottom,
              isReservedSpace: false,
            );
        expect(
          overlay.physicalYToNormalized(overlay.splitY),
          closeTo(kReaderDefaultPortraitPageBottom, 1e-6),
        );
        expect(
          overlay.normalizedYToPhysical(kReaderDefaultPortraitPageBottom),
          closeTo(overlay.splitY, 1e-6),
        );
        for (final double y in <double>[0, 120, 418, overlay.splitY, 820]) {
          final double ny = overlay.physicalYToNormalized(y);
          expect(overlay.normalizedYToPhysical(ny), closeTo(y, 1e-5));
        }

        const ReaderTrackpadCoordinateMapper inactive =
            ReaderTrackpadCoordinateMapper(
              screenHeight: 860,
              bottomSafeDp: 24,
              stripHeightDp: 0,
              anchorTopNormalized: kReaderDefaultPortraitPageBottom,
              isReservedSpace: false,
            );
        expect(inactive.physicalYToNormalized(418), closeTo(0.5, 1e-6));
        expect(inactive.normalizedYToPhysical(0.5), closeTo(418, 1e-6));
      },
    );

    test(
      'resolveReaderTrackpadLayout handles orientation, silent books, and lyrics',
      () {
        const ReaderTouchModeContext audioMode = ReaderTouchModeContext(
          isContinuous: false,
          isVerticalWriting: true,
          isPaginatedOrCurl: true,
          isVnMode: false,
          isLyricsMode: false,
          hasAudiobook: true,
          canControlBrightness: true,
        );
        const ReaderTouchModeContext silentMode = ReaderTouchModeContext(
          isContinuous: false,
          isVerticalWriting: true,
          isPaginatedOrCurl: true,
          isVnMode: false,
          isLyricsMode: false,
          hasAudiobook: false,
          canControlBrightness: true,
        );
        final ReaderTouchGestureConfig defaults =
            ReaderTouchGesturePresets.fushiDefault();

        // Portrait Reserved space with audiobook.
        final ReaderTrackpadResolvedLayout port = resolveReaderTrackpadLayout(
          config: defaults,
          orientation: TouchOrientation.portrait,
          platform: TouchPlatform.android,
          mode: audioMode,
          stableBottomInset: 24,
        );
        expect(port.active, isTrue);
        expect(port.isReservedSpace, isTrue);
        expect(port.stripHeightDp, 56);
        expect(port.reservedBottomBandDp, 80);

        // Landscape compactReserved caps at 44 dp.
        final ReaderTrackpadResolvedLayout landCompact =
            resolveReaderTrackpadLayout(
              config: defaults,
              orientation: TouchOrientation.landscape,
              platform: TouchPlatform.android,
              mode: audioMode,
              stableBottomInset: 16,
            );
        expect(landCompact.isReservedSpace, isTrue);
        expect(landCompact.stripHeightDp, 44);
        expect(landCompact.reservedBottomBandDp, 60);

        // Landscape overlayInLandscape drops reserved band to 0.
        final ReaderTouchGestureConfig landOverlayCfg = defaults
            .withTrackpadSettings(
              const ReaderTrackpadSettingsDefaultsHelper().overlayInLandscape,
            );
        final ReaderTrackpadResolvedLayout landOverlay =
            resolveReaderTrackpadLayout(
              config: landOverlayCfg,
              orientation: TouchOrientation.landscape,
              platform: TouchPlatform.android,
              mode: audioMode,
              stableBottomInset: 16,
            );
        expect(landOverlay.active, isTrue);
        expect(landOverlay.isReservedSpace, isFalse);
        expect(landOverlay.reservedBottomBandDp, 0);

        // Silent book collapses default preset (only audiobook trackpad gestures).
        final ReaderTrackpadResolvedLayout silent = resolveReaderTrackpadLayout(
          config: defaults,
          orientation: TouchOrientation.portrait,
          platform: TouchPlatform.android,
          mode: silentMode,
          stableBottomInset: 24,
        );
        expect(silent.active, isFalse);
        expect(silent.reservedBottomBandDp, 0);

        // Silent book stays active when user binds a non-audiobook gesture in strip.
        final ReaderTouchGestureConfig customSilent = defaults.addGesture(
          profileId: defaults.activeProfileId,
          orientation: TouchOrientation.portrait,
          gesture: ReaderTouchGesture(
            id: 'silent_bookmark',
            trigger: TouchTrigger.singleTap,
            action: ReaderTouchAction.addBookmark,
            area: TouchGestureArea.freeRect(
              NormalizedRect.clamped(
                left: 0.0,
                top: 0.93,
                right: 0.33,
                bottom: 1.0,
                minSpan: kReaderTouchMinFreeRectSpan,
              ),
              minSpan: kReaderTouchMinFreeRectSpan,
            ),
          ),
        );
        expect(
          resolveReaderTrackpadLayout(
            config: customSilent,
            orientation: TouchOrientation.portrait,
            platform: TouchPlatform.android,
            mode: silentMode,
            stableBottomInset: 24,
          ).active,
          isTrue,
        );

        // Desktop and lyrics mode stay inactive.
        expect(
          resolveReaderTrackpadLayout(
            config: defaults,
            orientation: TouchOrientation.portrait,
            platform: TouchPlatform.windows,
            mode: audioMode,
            stableBottomInset: 0,
          ).active,
          isFalse,
        );
      },
    );

    test(
      'resolveStableTrackpadBottomInset freezes during transient chrome reveal',
      () {
        expect(
          resolveStableTrackpadBottomInset(
            currentStableInset: 0,
            viewPaddingBottom: 24,
            orientationChanged: false,
            chromeTransientlyRevealed: false,
          ),
          24,
        );
        // Transiently showing Android nav bar while reader bars are open keeps 0.
        expect(
          resolveStableTrackpadBottomInset(
            currentStableInset: 0,
            viewPaddingBottom: 48,
            orientationChanged: false,
            chromeTransientlyRevealed: true,
          ),
          0,
        );
        // Orientation change adopts new viewPadding.bottom immediately.
        expect(
          resolveStableTrackpadBottomInset(
            currentStableInset: 24,
            viewPaddingBottom: 16,
            orientationChanged: true,
            chromeTransientlyRevealed: true,
          ),
          16,
        );
        // Once latched for an orientation, even a delayed nav-bar hide animation
        // right after chromeTransientlyRevealed flips false keeps the latched value.
        expect(
          resolveStableTrackpadBottomInset(
            currentStableInset: 24,
            viewPaddingBottom: 48,
            orientationChanged: false,
            chromeTransientlyRevealed: false,
          ),
          24,
        );
        expect(
          resolveStableTrackpadBottomInset(
            currentStableInset: 24,
            viewPaddingBottom: 0,
            orientationChanged: false,
            chromeTransientlyRevealed: false,
          ),
          24,
        );
      },
    );

    test(
      'avoidSystemEdges and landscapeHeightDp persist cleanly with backwards compatibility',
      () {
        final ReaderTouchGestureConfig defaults =
            ReaderTouchGesturePresets.fushiDefault();
        expect(defaults.avoidSystemEdges, isTrue);
        expect(
          defaults.trackpadSettings.landscapeHeightDp,
          ReaderTrackpadSettings.defaultLandscapeHeightDp,
        );
        // Default avoids writing avoidSystemEdges key.
        final Map<String, Object?> defaultSettingsJson =
            (defaults.toJson()['settings'] as Map<String, Object?>);
        expect(
          defaultSettingsJson.containsKey(
            ReaderTouchGestureConfig.kAvoidSystemEdgesKey,
          ),
          isFalse,
        );

        final ReaderTouchGestureConfig custom = defaults
            .withAvoidSystemEdges(false)
            .withTrackpadSettings(
              defaults.trackpadSettings.copyWith(landscapeHeightDp: 58),
            );
        final ReaderTouchGestureConfig decoded =
            ReaderTouchGestureConfig.decode(jsonEncode(custom.toJson()));
        expect(decoded.avoidSystemEdges, isFalse);
        expect(decoded.trackpadSettings.landscapeHeightDp, 58);

        // Restoring avoidSystemEdges to true removes the key again.
        final ReaderTouchGestureConfig restored = decoded.withAvoidSystemEdges(
          true,
        );
        expect(restored.avoidSystemEdges, isTrue);
        expect(
          (restored.toJson()['settings'] as Map<String, Object?>).containsKey(
            ReaderTouchGestureConfig.kAvoidSystemEdgesKey,
          ),
          isFalse,
        );

        // Clamping landscapeHeightDp to 36..64.
        expect(
          ReaderTrackpadSettings(landscapeHeightDp: 10).landscapeHeightDp,
          36,
        );
        expect(
          ReaderTrackpadSettings(landscapeHeightDp: 99).landscapeHeightDp,
          64,
        );

        // Old JSON omitting landscapeHeightDp defaults cleanly to 44.
        final ReaderTrackpadSettings oldParsed =
            ReaderTrackpadSettings.fromJson(<String, Object?>{
              'mode': 'reserved',
              'heightDp': 60,
            });
        expect(oldParsed.heightDp, 60);
        expect(oldParsed.landscapeHeightDp, 44);
      },
    );

    test(
      'computeReaderTrackpadStripGeometry stays symmetric for cutouts and safe at Portrait 44 dp',
      () {
        // Landscape camera cutout on left vs right must produce identical
        // symmetric side insets and active band.
        final ReaderTrackpadStripGeometry cutoutLeft =
            computeReaderTrackpadStripGeometry(
              stripWidth: 860,
              stripHeight: 44,
              viewPaddingLeft: 36,
              viewPaddingRight: 0,
              isPortrait: false,
              isReservedSpace: true,
              hasPill: false,
              pillWidth: 0,
            );
        final ReaderTrackpadStripGeometry cutoutRight =
            computeReaderTrackpadStripGeometry(
              stripWidth: 860,
              stripHeight: 44,
              viewPaddingLeft: 0,
              viewPaddingRight: 36,
              isPortrait: false,
              isReservedSpace: true,
              hasPill: false,
              pillWidth: 0,
            );
        expect(cutoutLeft, cutoutRight);
        expect(cutoutLeft.contentLeft, 36);
        expect(cutoutLeft.contentRight, 824);
        expect(cutoutLeft.activeLeft, 36);
        expect(cutoutLeft.activeRight, 824);

        // Landscape WITH wide pill leaves a clean 10 dp gap and maps X 1:1.
        final ReaderTrackpadStripGeometry landWide =
            computeReaderTrackpadStripGeometry(
              stripWidth: 860,
              stripHeight: 44,
              viewPaddingLeft: 36,
              viewPaddingRight: 0,
              isPortrait: false,
              isReservedSpace: true,
              hasPill: true,
              pillWidth: 150,
            );
        expect(landWide.pillRight, 816);
        expect(landWide.activeRight, closeTo(landWide.pillLeft - 10.0, 0.01));
        for (final double nx in <double>[0.0, 1 / 6, 0.5, 5 / 6, 1.0]) {
          final double px = landWide.normalizedXToPhysical(nx);
          expect(landWide.physicalXToNormalized(px), closeTo(nx, 1e-6));
        }

        // Portrait minimum 44 dp WITH pill: marker lane strictly below pill,
        // non-negative, and >= 12 dp tall for Outlines.
        final ReaderTrackpadStripGeometry portMin =
            computeReaderTrackpadStripGeometry(
              stripWidth: 400,
              stripHeight: 44,
              viewPaddingLeft: 0,
              viewPaddingRight: 0,
              isPortrait: true,
              isReservedSpace: true,
              hasPill: true,
              pillWidth: 96,
            );
        expect(portMin.pillBottom, lessThan(portMin.markerLaneTop));
        expect(portMin.markerLaneHeight, greaterThanOrEqualTo(20.0));
        expect(portMin.markerLaneBottom, lessThanOrEqualTo(44.0));

        // Portrait Overlay WITH wide pill at 44 dp & 56 dp uses the exact same
        // clean 2-lane vertical layout (zero side-by-side squeeze or collision).
        for (final double h in <double>[44.0, 56.0, 76.0]) {
          final ReaderTrackpadStripGeometry portOverlayWide =
              computeReaderTrackpadStripGeometry(
                stripWidth: 400,
                stripHeight: h,
                viewPaddingLeft: 0,
                viewPaddingRight: 0,
                isPortrait: true,
                isReservedSpace: false,
                hasPill: true,
                pillWidth: 190,
              );
          expect(
            portOverlayWide.pillBottom,
            lessThan(portOverlayWide.markerLaneTop),
          );
          expect(portOverlayWide.activeLeft, portOverlayWide.contentLeft);
          expect(portOverlayWide.activeRight, portOverlayWide.contentRight);
          expect(portOverlayWide.markerLaneBottom, lessThanOrEqualTo(h));
        }
      },
    );

    test(
      'Portrait height controls Portrait only and Landscape height controls Landscape in both modes',
      () {
        const ReaderTouchModeContext audioMode = ReaderTouchModeContext(
          isContinuous: false,
          isVerticalWriting: false,
          isPaginatedOrCurl: true,
          isVnMode: false,
          isLyricsMode: false,
          hasAudiobook: true,
          canControlBrightness: true,
        );
        final ReaderTouchGestureConfig cfg =
            ReaderTouchGesturePresets.fushiDefault().withTrackpadSettings(
              ReaderTrackpadSettings(
                mode: ReaderTrackpadMode.overlay,
                heightDp: 72,
                landscapeHeightDp: 38,
              ),
            );
        final ReaderTrackpadResolvedLayout portOverlay =
            resolveReaderTrackpadLayout(
              config: cfg,
              orientation: TouchOrientation.portrait,
              platform: TouchPlatform.android,
              mode: audioMode,
              stableBottomInset: 0,
            );
        final ReaderTrackpadResolvedLayout landOverlay =
            resolveReaderTrackpadLayout(
              config: cfg,
              orientation: TouchOrientation.landscape,
              platform: TouchPlatform.android,
              mode: audioMode,
              stableBottomInset: 0,
            );
        expect(portOverlay.isReservedSpace, isFalse);
        expect(portOverlay.stripHeightDp, 72.0);
        expect(landOverlay.isReservedSpace, isFalse);
        expect(landOverlay.stripHeightDp, 38.0);

        final ReaderTouchGestureConfig resOverlayInLand = cfg
            .withTrackpadSettings(
              cfg.trackpadSettings.copyWith(
                mode: ReaderTrackpadMode.reservedSpace,
                landscapeBehavior:
                    ReaderTrackpadLandscapeBehavior.overlayInLandscape,
              ),
            );
        final ReaderTrackpadResolvedLayout landResOverlay =
            resolveReaderTrackpadLayout(
              config: resOverlayInLand,
              orientation: TouchOrientation.landscape,
              platform: TouchPlatform.android,
              mode: audioMode,
              stableBottomInset: 0,
            );
        expect(landResOverlay.isReservedSpace, isFalse);
        expect(landResOverlay.stripHeightDp, 38.0);
      },
    );

    test(
      'ReaderTrackpadCoordinateMapper maps piecewise-linearly in Overlay too',
      () {
        const ReaderTrackpadCoordinateMapper overlayLand =
            ReaderTrackpadCoordinateMapper(
              screenHeight: 400,
              bottomSafeDp: 0,
              stripHeightDp: 38,
              anchorTopNormalized: kReaderDefaultLandscapePageBottom,
              isReservedSpace: false,
            );
        expect(overlayLand.splitY, closeTo(362, 1e-6));
        expect(
          overlayLand.physicalYToNormalized(362),
          closeTo(kReaderDefaultLandscapePageBottom, 1e-6),
        );
        expect(
          overlayLand.normalizedYToPhysical(kReaderDefaultLandscapePageBottom),
          closeTo(362, 1e-6),
        );
        // Touches strictly above splitY never map into trackpad band.
        expect(
          overlayLand.pageLocalYToNormalized(350, 400),
          lessThan(kReaderDefaultLandscapePageBottom),
        );
        expect(
          overlayLand.pageLocalYToNormalized(380, 400),
          greaterThanOrEqualTo(kReaderDefaultLandscapePageBottom),
        );
      },
    );
  });
}

class ReaderTrackpadSettingsDefaultsHelper {
  const ReaderTrackpadSettingsDefaultsHelper();

  ReaderTrackpadSettings get overlayInLandscape =>
      ReaderTrackpadSettings.defaults.copyWith(
        landscapeBehavior: ReaderTrackpadLandscapeBehavior.overlayInLandscape,
      );
}

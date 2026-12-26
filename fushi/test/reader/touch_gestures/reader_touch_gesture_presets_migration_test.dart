import 'package:fushi/src/reader/touch_gestures/reader_touch_gestures.dart';
import 'package:test/test.dart';

void main() {
  group('ReaderTouchGesturePresets & tap_zone_layout migration', () {
    test(
      'fushiDefault has exact S25+ trackpad geometry, 0 errors, 0 warnings',
      () {
        final ReaderTouchGestureConfig def =
            ReaderTouchGesturePresets.fushiDefault();

        for (final TouchOrientation o in TouchOrientation.values) {
          final List<ReaderTouchGestureDiagnostic> diags =
              ReaderTouchGestureDiagnostics.analyzeOrientation(
                config: def,
                orientation: o,
                platform: TouchPlatform.android,
              );
          expect(
            diags,
            isEmpty,
            reason: 'Expected 0 red/amber diagnostics in ${o.wire}: $diags',
          );
          expect(hasReaderControlsToggleGesture(def, orientation: o), isTrue);
        }

        // Portrait compact trackpad: y 0.93..1.00 (height 0.07 ~= 58-62 dp).
        final ReaderTouchGesture portSeek = def.activeProfile.portrait
            .singleWhere(
              (ReaderTouchGesture g) =>
                  g.action == ReaderTouchAction.audiobookScrubSeek,
            );
        expect(portSeek.area.freeRect!.top, closeTo(0.93, 1e-9));
        expect(portSeek.area.freeRect!.bottom, closeTo(1.0, 1e-9));
        expect(portSeek.area.freeRect!.height, closeTo(0.07, 1e-9));

        // Portrait upper rails: y 0.10..0.58 (lower half free for scrolling).
        final ReaderTouchGesture portBright = def.activeProfile.portrait
            .singleWhere(
              (ReaderTouchGesture g) =>
                  g.action == ReaderTouchAction.adjustBrightness,
            );
        expect(portBright.area.freeRect!.left, closeTo(0.0, 1e-9));
        expect(portBright.area.freeRect!.right, closeTo(0.15, 1e-9));
        expect(portBright.area.freeRect!.top, closeTo(0.10, 1e-9));
        expect(portBright.area.freeRect!.bottom, closeTo(0.58, 1e-9));

        // Landscape compact trackpad: y 0.85..1.00 (height 0.15 ~= 58-62 dp).
        final ReaderTouchGesture landSeek = def.activeProfile.landscape
            .singleWhere(
              (ReaderTouchGesture g) =>
                  g.action == ReaderTouchAction.audiobookScrubSeek,
            );
        expect(landSeek.area.freeRect!.top, closeTo(0.85, 1e-9));
        expect(landSeek.area.freeRect!.bottom, closeTo(1.0, 1e-9));
        expect(landSeek.area.freeRect!.height, closeTo(0.15, 1e-9));

        // Center Swipe-to-Lookup defaults fallbackToVisibleSentence = true.
        final ReaderTouchGesture lookup = def.activeProfile.portrait
            .singleWhere(
              (ReaderTouchGesture g) =>
                  g.action == ReaderTouchAction.swipeToLookup,
            );
        expect(
          lookup.swipeLookupSettingsParam.fallbackToVisibleSentence,
          isTrue,
        );
      },
    );

    test(
      'encode -> decode round-trip preserves exact 0.93..1.00 (0.07) trackpad '
      'height without expanding to 0.08 and keeps 0 red conflicts',
      () {
        final ReaderTouchGestureConfig original =
            ReaderTouchGesturePresets.fushiDefault();
        final ReaderTouchGestureConfig decoded =
            ReaderTouchGestureConfig.decode(original.encode());
        final ReaderTouchGesture controls = decoded.activeProfile.portrait
            .singleWhere(
              (ReaderTouchGesture g) =>
                  g.action == ReaderTouchAction.toggleControls,
            );
        final ReaderTouchGesture trackpadSeek = decoded.activeProfile.portrait
            .singleWhere(
              (ReaderTouchGesture g) =>
                  g.action == ReaderTouchAction.audiobookScrubSeek,
            );
        expect(controls.area.freeRect!.bottom, closeTo(0.93, 1e-9));
        expect(trackpadSeek.area.freeRect!.top, closeTo(0.93, 1e-9));
        expect(trackpadSeek.area.freeRect!.bottom, closeTo(1.0, 1e-9));
        expect(trackpadSeek.area.freeRect!.height, closeTo(0.07, 1e-9));

        final List<ReaderTouchGestureDiagnostic> errors =
            ReaderTouchGestureDiagnostics.analyzeConfig(
              config: decoded,
              platform: TouchPlatform.android,
            ).where((ReaderTouchGestureDiagnostic d) => d.isError).toList();
        expect(errors, isEmpty);
      },
    );

    test('migrates all 4 legacy tap_zone_layout values with 0 diagnostics', () {
      for (final String key in <String>[
        'disabled',
        'left_right',
        'all_forward',
        'top_bottom',
      ]) {
        final ReaderTouchGestureConfig migrated =
            ReaderTouchGesturePresets.migrateFromTapZoneLayoutKey(key);
        for (final TouchOrientation o in TouchOrientation.values) {
          final List<ReaderTouchGestureDiagnostic> diags =
              ReaderTouchGestureDiagnostics.analyzeOrientation(
                config: migrated,
                orientation: o,
                platform: TouchPlatform.android,
              );
          expect(diags, isEmpty, reason: 'key=$key orientation=${o.wire}');
          expect(
            hasReaderControlsToggleGesture(migrated, orientation: o),
            isTrue,
            reason: 'key=$key orientation=${o.wire}',
          );
        }
      }

      final ReaderTouchGestureConfig leftRight =
          ReaderTouchGesturePresets.migrateFromTapZoneLayoutKey('left_right');
      final ReaderTouchGesture left = leftRight
          .hitTestFirst(
            0.1,
            0.5,
            orientation: TouchOrientation.portrait,
            trigger: TouchTrigger.singleTap,
          )!
          .gesture;
      expect(left.action, ReaderTouchAction.previousPage);
      expect(left.respectsRtlParam, isTrue);

      final ReaderTouchGestureConfig allFwd =
          ReaderTouchGesturePresets.migrateFromTapZoneLayoutKey('all_forward');
      expect(
        allFwd
            .hitTestFirst(
              0.1,
              0.5,
              orientation: TouchOrientation.portrait,
              trigger: TouchTrigger.singleTap,
            )!
            .gesture
            .action,
        ReaderTouchAction.nextPage,
      );

      final ReaderTouchGestureConfig topBottom =
          ReaderTouchGesturePresets.migrateFromTapZoneLayoutKey('top_bottom');
      expect(
        topBottom
            .hitTestFirst(
              0.5,
              0.1,
              orientation: TouchOrientation.portrait,
              trigger: TouchTrigger.singleTap,
            )!
            .gesture
            .action,
        ReaderTouchAction.previousPage,
      );
      expect(
        topBottom
            .hitTestFirst(
              0.5,
              0.8,
              orientation: TouchOrientation.portrait,
              trigger: TouchTrigger.singleTap,
            )!
            .gesture
            .action,
        ReaderTouchAction.nextPage,
      );
    });
  });
}

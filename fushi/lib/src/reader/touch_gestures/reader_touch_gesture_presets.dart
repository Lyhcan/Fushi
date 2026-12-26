import 'package:fushi/src/media/touch_gestures/touch_gesture_area.dart';
import 'package:fushi/src/media/touch_gestures/touch_gesture_config.dart';
import 'package:fushi/src/media/touch_gestures/touch_gesture_types.dart';
import 'package:fushi/src/reader/touch_gestures/reader_touch_gesture_catalog.dart';
import 'package:fushi/src/reader/touch_gestures/reader_touch_gesture_config.dart';

/// Portrait reading-area bottom / thumb-trackpad top (`7%` ≈ 58–62 dp on S25+).
const double kReaderDefaultPortraitPageBottom = 0.93;

/// Landscape reading-area bottom / thumb-trackpad top (`15%` ≈ 58–62 dp on S25+).
const double kReaderDefaultLandscapePageBottom = 0.85;

TouchGestureArea _readerRect(
  double left,
  double top,
  double right,
  double bottom,
) => TouchGestureArea.freeRect(
  NormalizedRect.clamped(
    left: left,
    top: top,
    right: right,
    bottom: bottom,
    minSpan: kReaderTouchMinFreeRectSpan,
  ),
  minSpan: kReaderTouchMinFreeRectSpan,
);

/// Built-in presets and deterministic migration from legacy `tap_zone_layout`.
///
/// Accepts wire strings (`'disabled'`, `'left_right'`, `'all_forward'`,
/// `'top_bottom'`) instead of importing `reader_tap_zones.dart` so this domain
/// stays 100% pure Dart (zero Flutter / `reader_pagination_scripts` closure).
abstract final class ReaderTouchGesturePresets {
  /// Minimal empty preset (1 empty `'Default'` profile).
  ///
  /// Triggers anti-lockout when `hideToolbarsEnabled == false`.
  static ReaderTouchGestureConfig empty({
    String defaultProfileName = kDefaultReaderTouchProfileName,
  }) => ReaderTouchGestureConfig(
    activeProfileId: kDefaultReaderTouchProfileId,
    settings: TouchGestureGlobalSettings.defaults,
    globalGestures: TouchGestureOrientationSet.emptyOf<ReaderTouchAction>(),
    profiles: <ReaderTouchGestureProfile>[
      ReaderTouchGestureProfile(
        id: kDefaultReaderTouchProfileId,
        name: defaultProfileName,
      ),
    ],
    defaultProfileName: defaultProfileName,
  );

  /// Hybrid default preset calibrated for Galaxy S25+ Portrait and Landscape:
  /// - Zero red conflicts and zero amber multi-tap latency warnings.
  /// - Compact invisible bottom thumb trackpad (`~58–62 dp` above system bar).
  /// - Upper side rails for Brightness (`Auto` below `0%`) & Audiobook Volume
  ///   (lower half left 100% clear for one-handed scrolling).
  /// - Center horizontal `Swipe-to-Lookup` (with visible-sentence fallback on
  ///   books without synchronized audio).
  static ReaderTouchGestureConfig fushiDefault({
    String defaultProfileName = kDefaultReaderTouchProfileName,
  }) => migrateFromTapZoneLayoutKey(
    'disabled',
    defaultProfileName: defaultProfileName,
  );

  /// Deterministic one-time migration from legacy `src:reader_fushi:tap_zone_layout`.
  ///
  /// Replaces only the empty-area `singleTap` zone(s) above the thumb trackpad,
  /// preserving Swipe-to-Lookup, Brightness/Volume rails, and the Trackpad with
  /// zero red conflicts and zero amber warnings.
  static ReaderTouchGestureConfig migrateFromTapZoneLayoutKey(
    String? legacyTapZoneLayoutKey, {
    String defaultProfileName = kDefaultReaderTouchProfileName,
  }) {
    final List<ReaderTouchGesture> portrait = _buildOrientationGestures(
      prefix: 'default_port',
      pageBottom: kReaderDefaultPortraitPageBottom,
      dragTop: 0.10,
      railWidth: 0.15,
      railBottom: 0.58,
      tapZoneKey: legacyTapZoneLayoutKey,
    );
    final List<ReaderTouchGesture> landscape = _buildOrientationGestures(
      prefix: 'default_land',
      pageBottom: kReaderDefaultLandscapePageBottom,
      dragTop: 0.12,
      railWidth: 0.10,
      railBottom: kReaderDefaultLandscapePageBottom,
      tapZoneKey: legacyTapZoneLayoutKey,
    );
    return ReaderTouchGestureConfig(
      activeProfileId: kDefaultReaderTouchProfileId,
      settings: TouchGestureGlobalSettings.defaults,
      globalGestures: TouchGestureOrientationSet.emptyOf<ReaderTouchAction>(),
      profiles: <ReaderTouchGestureProfile>[
        ReaderTouchGestureProfile(
          id: kDefaultReaderTouchProfileId,
          name: defaultProfileName,
          landscape: landscape,
          portrait: portrait,
        ),
      ],
      defaultProfileName: defaultProfileName,
    );
  }

  static List<ReaderTouchGesture> _buildOrientationGestures({
    required String prefix,
    required double pageBottom,
    required double dragTop,
    required double railWidth,
    required double railBottom,
    required String? tapZoneKey,
  }) {
    final List<ReaderTouchGesture> gestures = <ReaderTouchGesture>[
      ..._buildTapZones(
        prefix: prefix,
        pageBottom: pageBottom,
        tapZoneKey: tapZoneKey,
      ),
      // Center horizontal drag -> Swipe-to-Lookup (visible-sentence fallback on).
      ReaderTouchGesture(
        id: '${prefix}_drag_swipe_lookup',
        trigger: TouchTrigger.dragHorizontal,
        action: ReaderTouchAction.swipeToLookup,
        area: _readerRect(0.00, dragTop, 1.00, pageBottom),
        params: const <String, Object?>{
          ReaderTouchParamKeys.fallbackToVisibleSentence: true,
        },
      ),
      // Left rail vertical drag -> Brightness (includes Auto step below 0%).
      ReaderTouchGesture(
        id: '${prefix}_drag_brightness',
        trigger: TouchTrigger.dragVertical,
        action: ReaderTouchAction.adjustBrightness,
        area: _readerRect(0.00, dragTop, railWidth, railBottom),
      ),
      // Right rail vertical drag -> Audiobook Volume (no-op without audiobook).
      ReaderTouchGesture(
        id: '${prefix}_drag_volume',
        trigger: TouchTrigger.dragVertical,
        action: ReaderTouchAction.adjustAudiobookVolume,
        area: _readerRect(1.00 - railWidth, dragTop, 1.00, railBottom),
      ),
      // Compact invisible bottom thumb trackpad.
      ReaderTouchGesture(
        id: '${prefix}_trackpad_seek',
        trigger: TouchTrigger.dragHorizontal,
        action: ReaderTouchAction.audiobookScrubSeek,
        area: _readerRect(0.00, pageBottom, 1.00, 1.00),
      ),
      ReaderTouchGesture(
        id: '${prefix}_trackpad_prev',
        trigger: TouchTrigger.singleTap,
        action: ReaderTouchAction.previousSentence,
        area: _readerRect(0.00, pageBottom, 0.33, 1.00),
      ),
      ReaderTouchGesture(
        id: '${prefix}_trackpad_play_pause',
        trigger: TouchTrigger.singleTap,
        action: ReaderTouchAction.togglePlayPause,
        area: _readerRect(0.33, pageBottom, 0.67, 1.00),
      ),
      ReaderTouchGesture(
        id: '${prefix}_trackpad_next',
        trigger: TouchTrigger.singleTap,
        action: ReaderTouchAction.nextSentence,
        area: _readerRect(0.67, pageBottom, 1.00, 1.00),
      ),
      ReaderTouchGesture(
        id: '${prefix}_trackpad_hold_speed',
        trigger: TouchTrigger.holdAndRelease,
        action: ReaderTouchAction.temporarySpeed,
        area: _readerRect(0.00, pageBottom, 1.00, 1.00),
        params: const <String, Object?>{
          ReaderTouchParamKeys.speed: 2.0,
          ReaderTouchParamKeys.dragModulatesSpeed: true,
        },
      ),
    ];
    return gestures;
  }

  static List<ReaderTouchGesture> _buildTapZones({
    required String prefix,
    required double pageBottom,
    required String? tapZoneKey,
  }) {
    const double third = 1.0 / 3.0;
    const double twoThirds = 2.0 / 3.0;
    switch (tapZoneKey) {
      case 'left_right':
        return <ReaderTouchGesture>[
          ReaderTouchGesture(
            id: '${prefix}_tap_prev_page',
            trigger: TouchTrigger.singleTap,
            action: ReaderTouchAction.previousPage,
            area: _readerRect(0.00, 0.00, third, pageBottom),
            params: const <String, Object?>{
              ReaderTouchParamKeys.respectsRtl: true,
            },
          ),
          ReaderTouchGesture(
            id: '${prefix}_tap_controls',
            trigger: TouchTrigger.singleTap,
            action: ReaderTouchAction.toggleControls,
            area: _readerRect(third, 0.00, twoThirds, pageBottom),
          ),
          ReaderTouchGesture(
            id: '${prefix}_tap_next_page',
            trigger: TouchTrigger.singleTap,
            action: ReaderTouchAction.nextPage,
            area: _readerRect(twoThirds, 0.00, 1.00, pageBottom),
            params: const <String, Object?>{
              ReaderTouchParamKeys.respectsRtl: true,
            },
          ),
        ];
      case 'all_forward':
        return <ReaderTouchGesture>[
          ReaderTouchGesture(
            id: '${prefix}_tap_left_next_page',
            trigger: TouchTrigger.singleTap,
            action: ReaderTouchAction.nextPage,
            area: _readerRect(0.00, 0.00, third, pageBottom),
          ),
          ReaderTouchGesture(
            id: '${prefix}_tap_controls',
            trigger: TouchTrigger.singleTap,
            action: ReaderTouchAction.toggleControls,
            area: _readerRect(third, 0.00, twoThirds, pageBottom),
          ),
          ReaderTouchGesture(
            id: '${prefix}_tap_right_next_page',
            trigger: TouchTrigger.singleTap,
            action: ReaderTouchAction.nextPage,
            area: _readerRect(twoThirds, 0.00, 1.00, pageBottom),
          ),
        ];
      case 'top_bottom':
        final double b1 = pageBottom / 3.0;
        final double b2 = 2.0 * pageBottom / 3.0;
        return <ReaderTouchGesture>[
          ReaderTouchGesture(
            id: '${prefix}_tap_top_prev_page',
            trigger: TouchTrigger.singleTap,
            action: ReaderTouchAction.previousPage,
            area: _readerRect(0.00, 0.00, 1.00, b1),
          ),
          ReaderTouchGesture(
            id: '${prefix}_tap_controls',
            trigger: TouchTrigger.singleTap,
            action: ReaderTouchAction.toggleControls,
            area: _readerRect(0.00, b1, 1.00, b2),
          ),
          ReaderTouchGesture(
            id: '${prefix}_tap_bottom_next_page',
            trigger: TouchTrigger.singleTap,
            action: ReaderTouchAction.nextPage,
            area: _readerRect(0.00, b2, 1.00, pageBottom),
          ),
        ];
      default:
        return <ReaderTouchGesture>[
          ReaderTouchGesture(
            id: '${prefix}_tap_controls',
            trigger: TouchTrigger.singleTap,
            action: ReaderTouchAction.toggleControls,
            area: _readerRect(0.00, 0.00, 1.00, pageBottom),
          ),
        ];
    }
  }
}

/// Resolves persisted `reader_touch_gestures` JSON, migrating deterministically
/// from legacy `tap_zone_layout` when unset or corrupt.
ReaderTouchGestureConfig resolveReaderTouchGestureConfig({
  required String rawJson,
  String? legacyTapZoneLayoutKey,
  String defaultProfileName = kDefaultReaderTouchProfileName,
}) {
  final ReaderTouchGestureConfig? decoded = ReaderTouchGestureConfig.tryDecode(
    rawJson,
    defaultProfileName: defaultProfileName,
  );
  if (decoded != null) return decoded;
  return ReaderTouchGesturePresets.migrateFromTapZoneLayoutKey(
    legacyTapZoneLayoutKey,
    defaultProfileName: defaultProfileName,
  );
}

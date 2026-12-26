import 'package:material_ui/material_ui.dart';

import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/media/touch_gestures_ui/touch_gesture_ui_types.dart';
import 'package:fushi/src/reader/touch_gestures/reader_touch_gestures.dart';
import 'package:fushi/src/reader/touch_gestures_ui/reader_touch_gesture_advanced_sheet.dart';
import 'package:fushi/src/reader/touch_gestures_ui/reader_touch_gesture_area_editor.dart';
import 'package:fushi/src/reader/touch_gestures_ui/reader_touch_gesture_labels.dart';
import 'package:fushi/src/utils/components/fushi_inline_notice.dart';
import 'package:fushi/src/utils/fushi_icons.dart';

/// Optional builder hook letting [ReaderTouchGestureManager] inject the
/// collapsible **Trackpad & visual aim** section into [TouchGestureManager].
typedef ReaderExtraManagerSectionsBuilder =
    List<Widget> Function(
      BuildContext context,
      TouchGestureConfigCore<ReaderTouchAction> core,
      TouchOrientation orientation,
      void Function(TouchGestureConfigCore<ReaderTouchAction> next) commit,
    );

/// EPUB Reader delegate plugging Reader labels, `FushiIcons`, contextual
/// parameters, anti-lockout (`hideToolbarsEnabled`), `ReaderTouchGestureDiagnostics`,
/// `ReaderTouchAreaGuidePainter`, and `ReaderTrackpadCoordinateMapper` into the
/// shared `touch_gestures_ui/` widgets.
class ReaderTouchUiDelegate extends TouchGestureUiDelegate<ReaderTouchAction> {
  const ReaderTouchUiDelegate({
    this.hideToolbarsEnabled = false,
    this.guideGeometry = const ReaderAreaGuideGeometry(),
    this.orientation,
    this.platform,
    this.liveOverlay = false,
    this.extraSectionsBuilder,
  });

  final bool hideToolbarsEnabled;
  final ReaderAreaGuideGeometry guideGeometry;
  final TouchOrientation? orientation;
  final TouchPlatform? platform;
  final bool liveOverlay;
  final ReaderExtraManagerSectionsBuilder? extraSectionsBuilder;

  @override
  double get minFreeRectSpan => kReaderTouchMinFreeRectSpan;

  @override
  String actionLabel(ReaderTouchAction action) =>
      readerTouchActionLabel(action);

  @override
  Object actionCategoryKey(ReaderTouchAction action) => action.category;

  @override
  String actionCategoryLabel(ReaderTouchAction action) =>
      readerTouchActionCategoryLabel(action.category);

  @override
  String actionSummary(
    ReaderTouchGesture gesture,
    TouchGestureConfigCore<ReaderTouchAction> core,
  ) => readerTouchGestureActionSummary(
    gesture,
    ReaderTouchGestureConfig.fromCore(core),
  );

  @override
  String gestureDisplayTitle(
    ReaderTouchGesture gesture,
    TouchGestureConfigCore<ReaderTouchAction> core,
  ) => readerTouchGestureDisplayTitle(
    gesture,
    ReaderTouchGestureConfig.fromCore(core),
  );

  @override
  List<ReaderTouchAction> selectableActionsFor(TouchTrigger trigger) =>
      readerTouchSelectableActionsFor(trigger);

  @override
  ReaderTouchAction defaultActionFor(TouchTrigger trigger) =>
      defaultReaderTouchActionFor(trigger);

  @override
  Map<String, Object?> defaultParamsFor(ReaderTouchAction action) =>
      switch (action) {
        ReaderTouchAction.temporarySpeed => const <String, Object?>{
          ReaderTouchParamKeys.speed: 2.0,
          ReaderTouchParamKeys.dragModulatesSpeed: true,
        },
        ReaderTouchAction.audiobookScrubSeek ||
        ReaderTouchAction.adjustBrightness ||
        ReaderTouchAction.adjustAudiobookVolume ||
        ReaderTouchAction.scrubSpeed => const <String, Object?>{
          ReaderTouchParamKeys.sensitivity: 1.0,
          ReaderTouchParamKeys.invertDirection: false,
        },
        ReaderTouchAction.switchGestureProfile => <String, Object?>{
          ReaderTouchParamKeys.mode: TouchSwitchProfileMode.cycle.wire,
        },
        ReaderTouchAction.swipeToLookup => const <String, Object?>{
          ReaderTouchParamKeys.fallbackToVisibleSentence: true,
        },
        _ => const <String, Object?>{},
      };

  @override
  bool isTriggerCompatible(TouchTrigger trigger, ReaderTouchAction action) =>
      isReaderTriggerCompatibleWithAction(trigger, action);

  @override
  bool isReservedFutureAction(ReaderTouchAction action) => false;

  @override
  bool isSwitchProfileAction(ReaderTouchAction action) =>
      action == ReaderTouchAction.switchGestureProfile;

  @override
  bool isActionUnavailableOnPlatform(
    ReaderTouchAction action,
    TouchPlatform platform,
  ) => readerTouchActionUnavailableReason(action, platform) != null;

  @override
  List<TouchGestureDiagnostic<ReaderTouchPlatformUnavailableReason>>
  analyzeOrientation({
    required TouchGestureConfigCore<ReaderTouchAction> core,
    required String profileId,
    required TouchOrientation orientation,
    required TouchPlatform platform,
  }) => ReaderTouchGestureDiagnostics.analyzeOrientation(
    config: ReaderTouchGestureConfig.fromCore(core),
    profileId: profileId,
    orientation: orientation,
    platform: platform,
  );

  @override
  List<TouchGestureDiagnostic<ReaderTouchPlatformUnavailableReason>>
  analyzeGlobalGestureAcrossAllProfiles({
    required TouchGestureConfigCore<ReaderTouchAction> core,
    required TouchOrientation orientation,
    required TouchPlatform platform,
    required String focusGlobalGestureId,
  }) => ReaderTouchGestureDiagnostics.analyzeGlobalGestureAcrossAllProfiles(
    config: ReaderTouchGestureConfig.fromCore(core),
    orientation: orientation,
    platform: platform,
    focusGlobalGestureId: focusGlobalGestureId,
  );

  @override
  bool needsEmergencyControlsFallback(
    TouchGestureConfigCore<ReaderTouchAction> core, {
    required String profileId,
    required TouchOrientation orientation,
  }) => needsReaderEmergencyControlsFallback(
    ReaderTouchGestureConfig.fromCore(core),
    profileId: profileId,
    orientation: orientation,
    hideToolbarsEnabled: hideToolbarsEnabled,
  );

  @override
  TouchGestureConfigCore<ReaderTouchAction> defaultPreset({
    required String defaultProfileName,
  }) => ReaderTouchGesturePresets.fushiDefault(
    defaultProfileName: defaultProfileName,
  ).core;

  @override
  TouchGestureConfigCore<ReaderTouchAction> emptyPreset({
    required String defaultProfileName,
  }) => ReaderTouchGesturePresets.empty(
    defaultProfileName: defaultProfileName,
  ).core;

  @override
  ReaderTouchGesture createNewGestureDraft({
    required String id,
    required TouchOrientation orientation,
  }) => ReaderTouchGesture(
    id: id,
    trigger: TouchTrigger.singleTap,
    action: ReaderTouchAction.nextPage,
    area: TouchGestureArea.freeRect(
      NormalizedRect.clamped(
        left: 0.65,
        top: 0.15,
        right: 1.0,
        bottom: orientation == TouchOrientation.portrait
            ? kReaderDefaultPortraitPageBottom
            : kReaderDefaultLandscapePageBottom,
        minSpan: kReaderTouchMinFreeRectSpan,
      ),
      minSpan: kReaderTouchMinFreeRectSpan,
    ),
  );

  @override
  String diagnosticOtherLabel(
    TouchGestureDiagnostic<dynamic> diagnostic,
    TouchGestureConfigCore<ReaderTouchAction> core, {
    required String focusGestureId,
  }) => readerTouchDiagnosticOtherLabel(
    diagnostic as ReaderTouchGestureDiagnostic,
    ReaderTouchGestureConfig.fromCore(core),
    focusGestureId: focusGestureId,
  );

  @override
  String diagnosticMessage(
    TouchGestureDiagnostic<dynamic> diagnostic,
    TouchGestureConfigCore<ReaderTouchAction> core, {
    required String focusGestureId,
    bool includeProfileName = false,
  }) => readerTouchDiagnosticMessage(
    diagnostic as ReaderTouchGestureDiagnostic,
    ReaderTouchGestureConfig.fromCore(core),
    focusGestureId: focusGestureId,
    includeProfileName: includeProfileName,
  );

  @override
  Widget? buildActionNotice({
    required BuildContext context,
    required ReaderTouchAction action,
    required TouchPlatform platform,
  }) {
    if (action == ReaderTouchAction.swipeToLookup) {
      return FushiInlineNotice(
        key: const ValueKey<String>('reader-touch-swipe-lookup-coming-soon'),
        severity: FushiNoticeSeverity.info,
        icon: FushiIcons.info,
        title: t.reader_touch_coming_soon,
        message: t.reader_touch_swipe_lookup_coming_soon_body,
      );
    }
    return null;
  }

  @override
  List<Widget> buildContextualParams({
    required BuildContext context,
    required TouchGestureConfigCore<ReaderTouchAction> core,
    required ReaderTouchGesture draft,
    required bool danglingTarget,
    required void Function(String key, Object? value) updateParam,
    required void Function(Map<String, Object?> nextParams) replaceParams,
  }) => buildReaderTouchContextualParams(
    context: context,
    core: core,
    draft: draft,
    danglingTarget: danglingTarget,
    updateParam: updateParam,
    replaceParams: replaceParams,
  );

  @override
  List<Widget> buildExtraManagerSections({
    required BuildContext context,
    required TouchGestureConfigCore<ReaderTouchAction> core,
    required TouchOrientation orientation,
    required void Function(TouchGestureConfigCore<ReaderTouchAction> next)
    commit,
  }) =>
      extraSectionsBuilder?.call(context, core, orientation, commit) ??
      const <Widget>[];

  @override
  TouchAreaCoordinateTransform? coordinateTransformFor({
    required TouchGestureConfigCore<ReaderTouchAction> core,
    required TouchOrientation orientation,
    required TouchPlatform platform,
    required bool liveOverlay,
  }) => buildReaderTrackpadCoordinateTransform(
    config: ReaderTouchGestureConfig.fromCore(core),
    orientation: orientation,
    platform: platform,
    geometry: guideGeometry,
    liveOverlay: liveOverlay,
  );

  @override
  ({String pillLabel, String detailMessage})? buildSystemEdgeAdvisory({
    required TouchGestureConfigCore<ReaderTouchAction> core,
    required TouchGesture<ReaderTouchAction> gesture,
    required TouchGestureArea area,
    required Size canvasSize,
    required EdgeInsets systemEdges,
  }) {
    if (canvasSize.width <= 1.0 || canvasSize.height <= 1.0) return null;
    final ReaderTouchGestureConfig config = ReaderTouchGestureConfig.fromCore(
      core,
    );
    if (!config.avoidSystemEdges) return null;
    final TouchTrigger trigger = gesture.trigger;
    final bool checkLeft =
        trigger == TouchTrigger.swipeRight ||
        trigger == TouchTrigger.dragHorizontal;
    final bool checkRight =
        trigger == TouchTrigger.swipeLeft ||
        trigger == TouchTrigger.dragHorizontal;
    final bool checkTop =
        trigger == TouchTrigger.swipeDown ||
        trigger == TouchTrigger.dragVertical;
    final bool checkBottom =
        trigger == TouchTrigger.swipeUp || trigger == TouchTrigger.dragVertical;
    if (!checkLeft && !checkRight && !checkTop && !checkBottom) return null;

    // Transform normalized rects into real physical canvas coordinates so
    // `Reserved space` bottom bands (above bottomSafeDp) and symmetric
    // Landscape cutout insets never emit false-positive edge warnings.
    final TouchAreaCoordinateTransform? transform =
        orientation != null && platform != null
        ? buildReaderTrackpadCoordinateTransform(
            config: config,
            orientation: orientation!,
            platform: platform!,
            geometry: guideGeometry,
            liveOverlay: liveOverlay,
          )
        : null;
    final double refScaleX = liveOverlay
        ? 1.0
        : (canvasSize.width /
              (orientation == TouchOrientation.portrait ? 390.0 : 844.0));
    final double refScaleY = liveOverlay
        ? 1.0
        : (canvasSize.height /
              (orientation == TouchOrientation.portrait ? 844.0 : 390.0));
    final double edgeL = systemEdges.left * refScaleX;
    final double edgeR = systemEdges.right * refScaleX;
    final double edgeT = systemEdges.top * refScaleY;
    final double edgeB = systemEdges.bottom * refScaleY;

    final Set<ReaderSystemEdgeSide> sides = <ReaderSystemEdgeSide>{};
    for (final NormalizedRect r in area.toRects()) {
      final double physL = transform != null
          ? transform.mapNormalizedXToPhysical(
              r.left,
              canvasSize.width,
              normalizedY: r.top,
            )
          : r.left * canvasSize.width;
      final double physR = transform != null
          ? transform.mapNormalizedXToPhysical(
              r.right,
              canvasSize.width,
              normalizedY: r.top,
            )
          : r.right * canvasSize.width;
      final double physT = transform != null
          ? transform.normalizedYToPhysical(r.top, canvasSize.height)
          : r.top * canvasSize.height;
      final double physB = transform != null
          ? transform.normalizedYToPhysical(r.bottom, canvasSize.height)
          : r.bottom * canvasSize.height;

      if (checkLeft && physL < edgeL - 0.5) {
        sides.add(ReaderSystemEdgeSide.left);
      }
      if (checkRight && physR > canvasSize.width - edgeR + 0.5) {
        sides.add(ReaderSystemEdgeSide.right);
      }
      if (checkTop && physT < edgeT - 0.5) {
        sides.add(ReaderSystemEdgeSide.top);
      }
      if (checkBottom && physB > canvasSize.height - edgeB + 0.5) {
        sides.add(ReaderSystemEdgeSide.bottom);
      }
    }
    if (sides.isEmpty) return null;
    final List<String> names = <String>[
      if (sides.contains(ReaderSystemEdgeSide.left))
        t.reader_touch_editor_edge_left,
      if (sides.contains(ReaderSystemEdgeSide.right))
        t.reader_touch_editor_edge_right,
      if (sides.contains(ReaderSystemEdgeSide.top))
        t.reader_touch_editor_edge_top,
      if (sides.contains(ReaderSystemEdgeSide.bottom))
        t.reader_touch_editor_edge_bottom,
    ];
    return (
      pillLabel: t.reader_touch_editor_system_edge_warning_pill,
      detailMessage: t.reader_touch_editor_system_edge_warning_body(
        edges: names.join(', '),
      ),
    );
  }
}

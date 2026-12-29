import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/video_controls_density.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/source_guard.dart';

void main() {
  group('PiP-b layout hygiene in 240x135 dp and vertical Shorts ratios', () {
    for (final Size size in const <Size>[Size(240, 135), Size(135, 240)]) {
      testWidgets(
        'renders clean video surface with zero overflow at ${size.width.toInt()}x${size.height.toInt()}',
        (WidgetTester tester) async {
          final ValueNotifier<VideoMiniSurface> surface =
              ValueNotifier<VideoMiniSurface>(
                VideoMiniSurface.pictureInPicture,
              );
          addTearDown(surface.dispose);

          await tester.pumpWidget(
            MaterialApp(
              home: Center(
                child: SizedBox(
                  width: size.width,
                  height: size.height,
                  child: VideoControlsDensityBuilder(
                    surface: surface,
                    builder:
                        (BuildContext context, VideoControlsDensitySpec spec) {
                          final bool inPip =
                              surface.value ==
                              VideoMiniSurface.pictureInPicture;
                          return Stack(
                            fit: StackFit.expand,
                            children: <Widget>[
                              const ColoredBox(
                                key: Key('pip-video-surface'),
                                color: Colors.black,
                              ),
                              Offstage(
                                offstage: inPip,
                                child: const Text(
                                  'Primary & secondary subtitle line',
                                  key: Key('pip-subtitle-layer'),
                                ),
                              ),
                              Offstage(
                                offstage: inPip,
                                child: const Text(
                                  'Danmaku stream',
                                  key: Key('pip-danmaku-layer'),
                                ),
                              ),
                              if (!inPip) ...<Widget>[
                                const SizedBox(
                                  key: Key('pip-sidebar-layer'),
                                  width: 240,
                                ),
                                const Text(
                                  'OSD / Level HUD / Action Rail',
                                  key: Key('pip-chrome-layer'),
                                ),
                              ],
                              if (spec.showTopBar)
                                const Text('Top bar', key: Key('pip-top-bar')),
                              if (spec.showBottomButtonBar)
                                const Text(
                                  'Bottom bar',
                                  key: Key('pip-bottom-bar'),
                                ),
                              if (videoSlimProgressBarVisible(
                                spec: spec,
                                surface: surface.value,
                                preferenceEnabled: true,
                                controlsVisible: false,
                              ))
                                const SizedBox(key: Key('pip-slim-progress')),
                            ],
                          );
                        },
                  ),
                ),
              ),
            ),
          );

          expect(tester.takeException(), isNull);
          expect(find.byKey(const Key('pip-video-surface')), findsOneWidget);
          expect(find.byKey(const Key('pip-subtitle-layer')), findsNothing);
          expect(find.byKey(const Key('pip-danmaku-layer')), findsNothing);
          expect(find.byKey(const Key('pip-sidebar-layer')), findsNothing);
          expect(find.byKey(const Key('pip-chrome-layer')), findsNothing);
          expect(find.byKey(const Key('pip-top-bar')), findsNothing);
          expect(find.byKey(const Key('pip-bottom-bar')), findsNothing);
          expect(find.byKey(const Key('pip-slim-progress')), findsNothing);

          // Expanding back to normal restores hidden layers with state intact.
          surface.value = VideoMiniSurface.none;
          await tester.pump();

          expect(find.byKey(const Key('pip-subtitle-layer')), findsOneWidget);
          expect(find.byKey(const Key('pip-danmaku-layer')), findsOneWidget);
          expect(find.byKey(const Key('pip-sidebar-layer')), findsOneWidget);
          expect(find.byKey(const Key('pip-chrome-layer')), findsOneWidget);
        },
      );
    }
  });

  group('PiP-b source wiring invariants', () {
    late String page;
    late String mini;
    late String layout;
    late String sidePanel;
    late String volumeOsd;
    late String mineQueue;
    late String episode;
    late String popover;
    late String flicker;
    late String discBuffering;

    setUpAll(() {
      page = maskComments(
        File(
          'lib/src/pages/implementations/video_fushi_page.dart',
        ).readAsStringSync(),
      );
      mini = maskComments(
        File(
          'lib/src/pages/implementations/video_fushi/mini_window.part.dart',
        ).readAsStringSync(),
      );
      layout = maskComments(
        File(
          'lib/src/pages/implementations/video_fushi/layout.part.dart',
        ).readAsStringSync(),
      );
      sidePanel = maskComments(
        File(
          'lib/src/pages/implementations/video_fushi/side_panel.part.dart',
        ).readAsStringSync(),
      );
      volumeOsd = maskComments(
        File(
          'lib/src/pages/implementations/video_fushi/volume_osd.part.dart',
        ).readAsStringSync(),
      );
      mineQueue = maskComments(
        File(
          'lib/src/pages/implementations/video_fushi/mine_queue.part.dart',
        ).readAsStringSync(),
      );
      episode = maskComments(
        File(
          'lib/src/pages/implementations/video_fushi/episode.part.dart',
        ).readAsStringSync(),
      );
      popover = maskComments(
        File(
          'lib/src/pages/implementations/video_fushi/controls_popover.part.dart',
        ).readAsStringSync(),
      );
      flicker = maskComments(
        File(
          'lib/src/pages/implementations/video_fushi/flicker_notice.part.dart',
        ).readAsStringSync(),
      );
      discBuffering = maskComments(
        File(
          'lib/src/pages/implementations/video_fushi/remote_disc_buffering.part.dart',
        ).readAsStringSync(),
      );
    });

    test('entering PiP cleans popups, edit mode, popovers, and PopupRoutes', () {
      final String onChanged = methodBody(
        mini,
        'void _handlePictureInPictureChanged(PictureInPictureModeChange event)',
      );
      expect(onChanged, contains('_cleanTransientLayersForPip();'));

      final String clean = methodBody(
        mini,
        'void _cleanTransientLayersForPip()',
      );
      expect(clean, contains('if (_hasVisiblePopup)'));
      expect(clean, contains('_popNestedPopupAt(0);'));
      expect(
        clean,
        contains('_hideVideoControlEditOverlay(revealControls: false);'),
      );
      expect(clean, contains('_closeTouchGestureAreaEditor(null);'));
      expect(clean, contains('_hideControlPopover();'));
      expect(clean, contains('_subtitleDragAdjustActive = false'));
      expect(clean, contains('_exitSubtitleMaskEdit();'));
      expect(clean, contains('is! PopupRoute<dynamic>'));
    });

    test('sidebars, subtitle overlay, and danmaku are hidden in PiP', () {
      final String withPanel = methodBody(
        layout,
        'Widget _videoWithSubtitlePanel(',
      );
      expect(
        withPanel,
        contains('if (surface == VideoMiniSurface.pictureInPicture)'),
      );
      expect(
        withPanel,
        contains('return _webMode ? _wrapWebVideoSurface(video) : video;'),
      );

      expect(layout, contains('offstage: inPip,'));
      expect(
        layout.replaceAll(RegExp(r'\s+'), ''),
        contains('enabled:!inPip&&appModel.videoDanmakuEnabled,'),
      );
      expect(
        layout.replaceAll(RegExp(r'\s+'), ''),
        contains('offstage:inPip||('),
      );
      expect(
        methodBody(sidePanel, 'Widget _buildVideoSidePanelOverlay('),
        contains('surface == VideoMiniSurface.pictureInPicture'),
      );
    });

    test(
      'side action rail suppresses everything including immersive lock in PiP',
      () {
        final String rail = methodBody(
          layout,
          'Widget _buildVideoSideActionRail(VideoPlayerController controller)',
        );
        final int miniGuard = rail.indexOf(
          'if (_miniWindowSurface != VideoMiniSurface.none)',
        );
        final int lockBranch = rail.indexOf('if (_immersiveLocked.value)');
        expect(rail, contains('_miniSurface,'));
        expect(miniGuard, isNonNegative);
        expect(lockBranch, isNonNegative);
        expect(miniGuard, lessThan(lockBranch));

        expect(
          page,
          contains(
            'bool get _videoSideActionRailStronglySuppressed =>\n'
            '      _miniSurface.value != VideoMiniSurface.none ||',
          ),
        );
      },
    );

    test(
      'OSD, HUD, badges, delay bar, popover, and banners return empty in PiP',
      () {
        expect(
          methodBody(volumeOsd, 'Widget _buildOsdOverlay()'),
          contains('if (_inPictureInPicture) return const SizedBox.shrink();'),
        );
        expect(
          methodBody(volumeOsd, 'Widget _buildLevelHudOverlay()'),
          contains('if (_inPictureInPicture) return const SizedBox.shrink();'),
        );
        expect(
          methodBody(volumeOsd, 'Widget _buildLongPressSpeedBadgeOverlay()'),
          contains('if (_inPictureInPicture) return const SizedBox.shrink();'),
        );
        expect(
          methodBody(
            volumeOsd,
            'Widget _buildTouchSeekPreviewOverlay(VideoPlayerController controller)',
          ),
          contains('if (_inPictureInPicture) return const SizedBox.shrink();'),
        );
        expect(
          methodBody(
            mineQueue,
            'Widget _buildLoopCueBadgeOverlay(VideoPlayerController controller)',
          ),
          contains('if (_inPictureInPicture) return const SizedBox.shrink();'),
        );
        expect(
          methodBody(mineQueue, 'Widget _buildMineQueueBadgeOverlay()'),
          contains('if (_inPictureInPicture) return const SizedBox.shrink();'),
        );
        expect(
          methodBody(episode, 'Widget _buildAutoAdvanceOverlay()'),
          contains('if (_inPictureInPicture) return const SizedBox.shrink();'),
        );
        expect(
          methodBody(episode, 'Widget _buildRemoteSwitchOverlay()'),
          contains('if (_inPictureInPicture) return const SizedBox.shrink();'),
        );
        expect(
          methodBody(flicker, 'Widget _buildBlackFlickerNoticeOverlay()'),
          contains('if (_inPictureInPicture) return const SizedBox.shrink();'),
        );
        expect(
          methodBody(
            discBuffering,
            'Widget _buildRemoteDiscBufferingNoticeOverlay()',
          ),
          contains('if (_inPictureInPicture || widget.remoteDisc == null)'),
        );
        expect(
          methodBody(layout, 'Widget _buildSubtitleDelayBar()'),
          contains('if (_inPictureInPicture || !_subtitleDelayBarActive)'),
        );
        expect(
          methodBody(layout, 'Widget _buildSubtitleDragAdjustBanner()'),
          contains('if (_inPictureInPicture || !_subtitleDragAdjustActive)'),
        );
        expect(
          methodBody(
            popover,
            'Widget _buildVideoControlPopoverOverlay(VideoPlayerController controller)',
          ),
          contains('if (_inPictureInPicture) return const SizedBox.shrink();'),
        );
        expect(page, contains('when !_inPictureInPicture && session.isReview'));
      },
    );
  });
}

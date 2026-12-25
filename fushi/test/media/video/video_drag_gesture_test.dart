import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../helpers/source_guard.dart';
import '../../pages/video_fushi_page_source_corpus.dart';

/// TODO-057 守卫：视频画面「左半区竖滑调屏幕亮度 / 右半区竖滑调音量 + 指示条」。
///
/// 实现复用 media_kit 移动控制条内建的 volumeGesture/brightnessGesture，但 HUD
/// 由 Fushi 自己接管：右侧音量、左侧亮度，均显示 0..100%。亮度落设备背光经
/// [ScreenBrightnessController]（移动端真生效、桌面诚实门控）；音量不依赖亮度能力。
/// 没有可在宿主里跑的真手势/真亮度，故走源码扫描守卫；撤掉接线转红。
void main() {
  final String videoPage = readVideoFushiSource();
  final String brightnessCtrl = File(
    'lib/src/platform/screen_brightness_controller.dart',
  ).readAsStringSync();

  String mobileThemeBody() {
    final int start = videoPage.indexOf(
      'MaterialVideoControlsThemeData _mobileControlsTheme(',
    );
    expect(
      start,
      greaterThanOrEqualTo(0),
      reason: 'missing _mobileControlsTheme',
    );
    // TODO-590 batch11：_mobileControlsTheme 已搬到 controls_theme.part.dart，是合并语料
    // 末方法。原下界 _setDelayMs 在主壳、现排到了它之前，故改用 part 顶格 extension 闭合
    // `\n}` 作下界——它紧随末方法 _mobileControlsTheme。
    final int end = videoPage.indexOf('\n}', start);
    expect(
      end,
      greaterThan(start),
      reason: 'missing part-extension close after mobile theme',
    );
    return videoPage.substring(start, end);
  }

  group('TODO-057 video drag brightness/volume guards', () {
    test(
      'enables external unified touch gesture engine and disables legacy media_kit flags',
      () {
        final String flat = videoPage.replaceAll(RegExp(r'\s+'), '');
        expect(flat.contains('externalTouchGestures:true,'), isTrue);
        expect(
          flat.contains('controlsCommandSignal:_controlsCommandSignal,'),
          isTrue,
        );
        expect(flat.contains('volumeGesture:false,'), isTrue);
        expect(flat.contains('brightnessGesture:false,'), isTrue);
        expect(flat.contains('seekGesture:false,'), isTrue);
        expect(flat.contains('VideoTouchGestureSurface('), isTrue);
      },
    );

    test(
      'enables horizontal seek-drag gesture with absolute-time HUD (TODO-916 / G2)',
      () {
        expect(
          containsCodeLine(
            videoPage,
            'VideoHorizontalSeekGesture.resolveDelta(',
          ),
          isTrue,
          reason:
              'G2 scrub seek must reuse pure VideoHorizontalSeekGesture.resolveDelta',
        );
        expect(
          containsCodeLine(videoPage, 'horizontalGestureSensitivity:'),
          isFalse,
          reason:
              'BUG-1485: never revert to duration-proportional fork sensitivity',
        );
        expect(
          videoPage.contains('_buildTouchSeekPreviewOverlay(controller)'),
          isTrue,
        );
        expect(videoPage.contains('_buildSeekIndicator(controller,'), isTrue);
      },
    );

    test('volume callback reuses the existing 0..100 volume channel', () {
      expect(videoPage.contains('_VolumeContinuousSession('), isTrue);
      expect(videoPage.contains('_syncVolumeDisplay('), isTrue);
      expect(videoPage.contains('_applyUserVideoVolume(pct)'), isTrue);
      expect(videoPage.contains('controller.setVolume('), isTrue);
    });

    test(
      'right-side volume drag hides media_kit indicator and uses page HUD',
      () {
        final String body = mobileThemeBody();
        expect(
          body.contains('volumeIndicatorBuilder:'),
          isTrue,
          reason:
              'Right-half vertical volume drag should explicitly suppress media_kit HUD.',
        );
        expect(
          body.contains('const SizedBox.shrink()'),
          isTrue,
          reason: 'Fushi page-level HUD owns the visible volume feedback.',
        );
        expect(
          videoPage.contains('_showVolumeOsd('),
          isTrue,
          reason: 'volume drag must feed the sustained page HUD.',
        );
      },
    );

    test(
      'left-side brightness drag hides media_kit indicator and uses page HUD',
      () {
        final String body = mobileThemeBody();
        expect(
          body.contains('brightnessIndicatorBuilder:'),
          isTrue,
          reason:
              'Left-half vertical brightness drag should explicitly suppress media_kit HUD.',
        );
        expect(
          body.contains('const SizedBox.shrink()'),
          isTrue,
          reason: 'Fushi page-level HUD owns the visible brightness feedback.',
        );
        expect(
          videoPage.contains('_showBrightnessOsd('),
          isTrue,
          reason: 'brightness drag must feed the sustained page HUD.',
        );
      },
    );

    test('brightness callback goes through ScreenBrightnessController', () {
      expect(
        videoPage.contains('onBrightnessChanged: _onMediaKitBrightnessChanged'),
        isTrue,
      );
      expect(videoPage.contains('ScreenBrightnessController.instance'), isTrue);
      expect(videoPage.contains('_brightness.setBrightness('), isTrue);
      expect(videoPage.contains('_showBrightnessOsd('), isTrue);
    });

    test('brightness is restored on exit (no permanent system change)', () {
      // Restore is owned exclusively by VideoFushiPage.dispose(); cancel reverts
      // to pre-drag brightness via setBrightness().
      expect(videoPage.contains('_brightness.restore('), isTrue);
      expect(videoPage.contains('onBrightnessReset: null,'), isTrue);
      expect(videoPage.contains('_ensureEnterBrightness()'), isTrue);
    });

    test('does NOT break tap-to-pause: playAndPauseOnTap stays wired', () {
      // media_kit 的竖直 drag 与 tap 同一 arena，纯点击 drag 不启动 → 单击暂停照常。
      // 开/关现在是用户设置（默认 true，见 video_asbplayer_config_test 的 defaults
      // 用例）；这里锁的是「竖滑手势没有把这条接线摘掉」。
      expect(
        videoPage.contains('playAndPauseOnTap: _asbConfig.tapTogglesPlayback'),
        isTrue,
      );
    });
  });

  group('TODO-057 ScreenBrightnessController guards', () {
    test('control is gated to mobile only (desktop honestly cannot)', () {
      expect(
        brightnessCtrl.contains('bool get canControl => isMobilePlatform'),
        isTrue,
      );
    });

    test('exposes setBrightness / restoreBrightness over the channel', () {
      // dart format 会把长调用折成多行 `invokeMethod<double>(` + 换行参数：
      // 用 compactCode（剥注释 + 折叠空白）匹配，钉语义不钉排版。
      final String code = compactCode(brightnessCtrl);
      expect(code.contains("invokeMethod<void>('setBrightness'"), isTrue);
      expect(code.contains("invokeMethod<void>('restoreBrightness'"), isTrue);
      expect(code.contains("invokeMethod<double>('getBrightness'"), isTrue);
    });
  });
}

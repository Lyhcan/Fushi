// Android 系统画中画门面的契约测试。
//
// 盯三件事，都是真机上「点了小窗没反应 / 崩了」的直接成因：
//   1. 宽高比必须被钳进 [1/2.39, 2.39]——越界时原生抛 IllegalArgumentException；
//   2. 不支持的机器 / 非 Android 平台上**一个通道调用都不许发**（那边没注册这条
//      通道，发过去只会换来 MissingPluginException，还白花一次往返）；
//   3. 原生回程 onChanged 必须同时驱动 modeChanges 与 isActive——用户从小窗关闭
//      按钮退出时不经过 enter()，只有这条回程能让 Dart 侧知道自己出来了。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/platform/mobile/android_picture_in_picture.dart';
import 'package:fushi/src/utils/misc/channel_constants.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('clampPictureInPictureAspectRatio', () {
    test('区间内的比例原样返回', () {
      expect(clampPictureInPictureAspectRatio(16 / 9), closeTo(16 / 9, 1e-12));
      expect(clampPictureInPictureAspectRatio(9 / 16), closeTo(9 / 16, 1e-12));
      expect(clampPictureInPictureAspectRatio(1), 1);
    });

    test('超宽被钳到 2.39', () {
      expect(clampPictureInPictureAspectRatio(3), 2.39);
      expect(clampPictureInPictureAspectRatio(100), 2.39);
    });

    test('超窄被钳到 1/2.39', () {
      expect(clampPictureInPictureAspectRatio(0.2), closeTo(1 / 2.39, 1e-12));
      expect(clampPictureInPictureAspectRatio(0.001), closeTo(1 / 2.39, 1e-12));
    });

    test('端点值不被改动', () {
      expect(clampPictureInPictureAspectRatio(2.39), 2.39);
      expect(clampPictureInPictureAspectRatio(1 / 2.39), 1 / 2.39);
    });

    test('0 / 负数 / NaN / infinity 一律退回 16:9', () {
      expect(clampPictureInPictureAspectRatio(0), 16 / 9);
      expect(clampPictureInPictureAspectRatio(-1.5), 16 / 9);
      expect(clampPictureInPictureAspectRatio(double.nan), 16 / 9);
      expect(clampPictureInPictureAspectRatio(double.infinity), 16 / 9);
      expect(clampPictureInPictureAspectRatio(double.negativeInfinity), 16 / 9);
    });
  });

  group('AndroidPictureInPicture 通道契约', () {
    late List<MethodCall> calls;

    void installNative({required bool supported, bool enterSucceeds = true}) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(FushiChannels.pictureInPicture, (
            MethodCall call,
          ) async {
            calls.add(call);
            switch (call.method) {
              case 'isSupported':
                return supported;
              case 'enter':
                return enterSucceeds;
              case 'isActive':
                return false;
            }
            return null;
          });
    }

    setUp(() {
      calls = <MethodCall>[];
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      AndroidPictureInPicture.resetForTesting();
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(FushiChannels.pictureInPicture, null);
      AndroidPictureInPicture.resetForTesting();
      debugDefaultTargetPlatformOverride = null;
    });

    test('原生说不支持时 enter 直接 false，且不发 enter 调用', () async {
      installNative(supported: false);

      expect(await AndroidPictureInPicture.enter(aspectRatio: 16 / 9), isFalse);
      expect(calls.map((MethodCall c) => c.method), <String>[
        'isSupported',
      ], reason: '不支持就该止步于能力探测，不许再发 enter');
    });

    test('支持时 enter 透传钳制后的比例', () async {
      installNative(supported: true);

      expect(await AndroidPictureInPicture.enter(aspectRatio: 3), isTrue);

      final MethodCall enterCall = calls.firstWhere(
        (MethodCall c) => c.method == 'enter',
      );
      final Map<Object?, Object?> args =
          enterCall.arguments as Map<Object?, Object?>;
      // 原生收到的必须是 2.39 而不是原始的 3.0：3.0 会让
      // enterPictureInPictureMode 抛 IllegalArgumentException。
      expect(args['aspectRatio'], 2.39);
    });

    test('比例非法时 enter 送出 16:9 兜底', () async {
      installNative(supported: true);

      await AndroidPictureInPicture.enter(aspectRatio: double.nan);

      final MethodCall enterCall = calls.firstWhere(
        (MethodCall c) => c.method == 'enter',
      );
      final Map<Object?, Object?> args =
          enterCall.arguments as Map<Object?, Object?>;
      expect(args['aspectRatio'], 16 / 9);
    });

    test('能力探测结果被缓存，不会每次 enter 都问一遍', () async {
      installNative(supported: true);

      await AndroidPictureInPicture.enter(aspectRatio: 16 / 9);
      await AndroidPictureInPicture.enter(aspectRatio: 16 / 9);

      expect(
        calls.where((MethodCall c) => c.method == 'isSupported').length,
        1,
      );
    });

    test('enter 成功后 isActive 立刻为真（不等原生回程）', () async {
      installNative(supported: true);

      expect(AndroidPictureInPicture.isActive, isFalse);
      await AndroidPictureInPicture.enter(aspectRatio: 16 / 9);
      expect(AndroidPictureInPicture.isActive, isTrue);
    });

    test('enter 失败时 isActive 保持为假', () async {
      installNative(supported: true, enterSucceeds: false);

      expect(await AndroidPictureInPicture.enter(aspectRatio: 16 / 9), isFalse);
      expect(AndroidPictureInPicture.isActive, isFalse);
    });

    test('非 Android 平台恒不支持，且一个通道调用都不发', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      installNative(supported: true);

      expect(await AndroidPictureInPicture.isSupported(), isFalse);
      expect(await AndroidPictureInPicture.enter(aspectRatio: 16 / 9), isFalse);
      expect(calls, isEmpty);
    });
  });

  group('AndroidPictureInPicture 回程', () {
    setUp(AndroidPictureInPicture.resetForTesting);
    tearDown(AndroidPictureInPicture.resetForTesting);

    test('onChanged 驱动 modeChanges 与 isActive', () async {
      final List<bool> seen = <bool>[];
      final StreamSubscription<bool> sub = AndroidPictureInPicture.modeChanges
          .listen(seen.add);
      addTearDown(sub.cancel);

      AndroidPictureInPicture.debugHandleModeChanged(true);
      await pumpEventQueue();
      expect(AndroidPictureInPicture.isActive, isTrue);

      AndroidPictureInPicture.debugHandleModeChanged(false);
      await pumpEventQueue();
      expect(AndroidPictureInPicture.isActive, isFalse);

      expect(seen, <bool>[true, false]);
    });

    test('重复的同值事件被去抖，不会刷屏', () async {
      final List<bool> seen = <bool>[];
      final StreamSubscription<bool> sub = AndroidPictureInPicture.modeChanges
          .listen(seen.add);
      addTearDown(sub.cancel);

      AndroidPictureInPicture.debugHandleModeChanged(true);
      AndroidPictureInPicture.debugHandleModeChanged(true);
      AndroidPictureInPicture.debugHandleModeChanged(false);
      await pumpEventQueue();

      expect(seen, <bool>[true, false]);
    });

    test('modeChanges 支持多订阅者', () async {
      final List<bool> a = <bool>[];
      final List<bool> b = <bool>[];
      final StreamSubscription<bool> subA = AndroidPictureInPicture.modeChanges
          .listen(a.add);
      final StreamSubscription<bool> subB = AndroidPictureInPicture.modeChanges
          .listen(b.add);
      addTearDown(subA.cancel);
      addTearDown(subB.cancel);

      AndroidPictureInPicture.debugHandleModeChanged(true);
      await pumpEventQueue();

      expect(a, <bool>[true]);
      expect(b, <bool>[true]);
    });

    test(
      'onChanged Map 负载驱动 modeChanges 与 modeChangeEvents（含 dismissed / backgroundAudio）',
      () async {
        final List<bool> boolEvents = <bool>[];
        final List<PictureInPictureModeChange> detailedEvents =
            <PictureInPictureModeChange>[];
        final StreamSubscription<bool> subBool = AndroidPictureInPicture
            .modeChanges
            .listen(boolEvents.add);
        final StreamSubscription<PictureInPictureModeChange> subDetailed =
            AndroidPictureInPicture.modeChangeEvents.listen(detailedEvents.add);
        addTearDown(subBool.cancel);
        addTearDown(subDetailed.cancel);

        Future<void> sendChanged(Object payload) async {
          final ByteData message = const StandardMethodCodec().encodeMethodCall(
            MethodCall('onChanged', payload),
          );
          await TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .handlePlatformMessage(
                FushiChannels.pictureInPicture.name,
                message,
                (ByteData? _) {},
              );
        }

        await sendChanged(<String, Object>{
          'active': true,
          'dismissed': false,
          'backgroundAudio': false,
        });
        await sendChanged(<String, Object>{
          'active': false,
          'dismissed': true,
          'backgroundAudio': false,
        });
        await sendChanged(true);
        await sendChanged(<String, Object>{
          'active': false,
          'dismissed': false,
          'backgroundAudio': true,
        });
        await pumpEventQueue();

        expect(boolEvents, <bool>[true, false, true, false]);
        expect(detailedEvents, <PictureInPictureModeChange>[
          const PictureInPictureModeChange(active: true),
          const PictureInPictureModeChange(active: false, dismissed: true),
          const PictureInPictureModeChange(active: true),
          const PictureInPictureModeChange(
            active: false,
            backgroundAudio: true,
          ),
        ]);
      },
    );
  });

  group('AndroidPictureInPicture Auto-PiP & backgroundAudio', () {
    late List<MethodCall> calls;

    setUp(() {
      calls = <MethodCall>[];
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      AndroidPictureInPicture.resetForTesting();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(FushiChannels.pictureInPicture, (
            MethodCall call,
          ) async {
            calls.add(call);
            if (call.method == 'isSupported' ||
                call.method == 'enter' ||
                call.method == 'exitToBackgroundAudio') {
              return true;
            }
            return null;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(FushiChannels.pictureInPicture, null);
      AndroidPictureInPicture.resetForTesting();
      debugDefaultTargetPlatformOverride = null;
    });

    test('enter 透传 autoEnter 与合法 sourceRectHint', () async {
      await AndroidPictureInPicture.enter(
        aspectRatio: 16 / 9,
        autoEnter: true,
        sourceRectHint: const PictureInPictureRect(
          left: 0,
          top: 100,
          right: 1080,
          bottom: 708,
        ),
      );
      final Map<Object?, Object?> args =
          calls.firstWhere((MethodCall c) => c.method == 'enter').arguments
              as Map<Object?, Object?>;
      expect(args['autoEnter'], isTrue);
      expect(args['sourceRectHint'], <String, int>{
        'left': 0,
        'top': 100,
        'right': 1080,
        'bottom': 708,
      });
    });

    test('disarmAutoEnter 与 exitToBackgroundAudio 调用契约', () async {
      expect(await AndroidPictureInPicture.disarmAutoEnter(), isFalse);
      expect(calls, isEmpty, reason: '未武装且不在 PiP 时不发调用');

      expect(
        await AndroidPictureInPicture.update(
          aspectRatio: 16 / 9,
          controls: const PictureInPictureControls(
            playing: true,
            playPauseLabel: 'Play',
          ),
          autoEnter: true,
        ),
        isTrue,
      );
      expect(await AndroidPictureInPicture.disarmAutoEnter(), isTrue);
      final Map<Object?, Object?> disarmArgs =
          calls.lastWhere((MethodCall c) => c.method == 'update').arguments
              as Map<Object?, Object?>;
      expect(disarmArgs['autoEnter'], isFalse);

      expect(await AndroidPictureInPicture.exitToBackgroundAudio(), isTrue);
      expect(
        calls.any((MethodCall c) => c.method == 'exitToBackgroundAudio'),
        isTrue,
      );
    });
  });

  group('computePictureInPictureSourceRectHint', () {
    test(
      '19.5:9 landscape + 16:9 video strips black bars across contain/cover/fill',
      () {
        for (final BoxFit fit in const <BoxFit>[
          BoxFit.contain,
          BoxFit.cover,
          BoxFit.fill,
        ]) {
          final PictureInPictureRect? rect =
              computePictureInPictureSourceRectHint(
                containerOrigin: Offset.zero,
                containerSize: const Size(780, 360),
                devicePixelRatio: 3.0,
                aspectRatio: 16 / 9,
                fit: fit,
              );
          expect(rect, isNotNull, reason: 'fit=$fit');
          expect(
            rect,
            const PictureInPictureRect(
              left: 210,
              top: 0,
              right: 2130,
              bottom: 1080,
            ),
            reason: 'fit=$fit',
          );
          final double width = (rect!.right - rect.left).toDouble();
          final double height = (rect.bottom - rect.top).toDouble();
          expect(width / height, closeTo(16 / 9, 0.002), reason: 'fit=$fit');
        }
      },
    );

    test('19.5:9 landscape + 4:3 video matches 4:3 centered rect', () {
      for (final BoxFit fit in const <BoxFit>[
        BoxFit.contain,
        BoxFit.cover,
        BoxFit.fill,
      ]) {
        final PictureInPictureRect? rect =
            computePictureInPictureSourceRectHint(
              containerOrigin: Offset.zero,
              containerSize: const Size(780, 360),
              devicePixelRatio: 3.0,
              aspectRatio: 4 / 3,
              fit: fit,
            );
        expect(
          rect,
          const PictureInPictureRect(
            left: 450,
            top: 0,
            right: 1890,
            bottom: 1080,
          ),
          reason: 'fit=$fit',
        );
        final double width = (rect!.right - rect.left).toDouble();
        final double height = (rect.bottom - rect.top).toDouble();
        expect(width / height, closeTo(4 / 3, 0.002), reason: 'fit=$fit');
      }
    });

    test(
      '9:19.5 portrait + 16:9 video centers vertically with matched ratio',
      () {
        final PictureInPictureRect? rect =
            computePictureInPictureSourceRectHint(
              containerOrigin: Offset.zero,
              containerSize: const Size(360, 780),
              devicePixelRatio: 3.0,
              aspectRatio: 16 / 9,
            );
        expect(
          rect,
          const PictureInPictureRect(
            left: 0,
            top: 866,
            right: 1080,
            bottom: 1474,
          ),
        );
        final double width = (rect!.right - rect.left).toDouble();
        final double height = (rect.bottom - rect.top).toDouble();
        expect(width / height, closeTo(16 / 9, 0.002));
      },
    );

    test('non-zero containerOrigin offsets physical coordinates', () {
      final PictureInPictureRect? rect = computePictureInPictureSourceRectHint(
        containerOrigin: const Offset(0, 40),
        containerSize: const Size(360, 202.5),
        devicePixelRatio: 3.0,
        aspectRatio: 16 / 9,
      );
      expect(
        rect,
        const PictureInPictureRect(left: 0, top: 120, right: 1080, bottom: 728),
      );
    });

    test('extreme and invalid aspect ratios match clamped PiP ratio', () {
      for (final double raw in const <double>[
        3.0,
        0.2,
        0.0,
        -1.0,
        double.nan,
      ]) {
        final PictureInPictureRect? rect =
            computePictureInPictureSourceRectHint(
              containerOrigin: Offset.zero,
              containerSize: const Size(1000, 1000),
              devicePixelRatio: 1.0,
              aspectRatio: raw,
            );
        expect(rect, isNotNull, reason: 'raw=$raw');
        final double width = (rect!.right - rect.left).toDouble();
        final double height = (rect.bottom - rect.top).toDouble();
        expect(
          width / height,
          closeTo(clampPictureInPictureAspectRatio(raw), 0.005),
          reason: 'raw=$raw',
        );
      }
    });

    test('invalid container geometry or dpr returns null', () {
      expect(
        computePictureInPictureSourceRectHint(
          containerOrigin: Offset.zero,
          containerSize: Size.zero,
          devicePixelRatio: 3.0,
          aspectRatio: 16 / 9,
        ),
        isNull,
      );
      expect(
        computePictureInPictureSourceRectHint(
          containerOrigin: const Offset(double.nan, 0),
          containerSize: const Size(780, 360),
          devicePixelRatio: 3.0,
          aspectRatio: 16 / 9,
        ),
        isNull,
      );
      expect(
        computePictureInPictureSourceRectHint(
          containerOrigin: Offset.zero,
          containerSize: const Size(780, -360),
          devicePixelRatio: 3.0,
          aspectRatio: 16 / 9,
        ),
        isNull,
      );
      expect(
        computePictureInPictureSourceRectHint(
          containerOrigin: Offset.zero,
          containerSize: const Size(780, 360),
          devicePixelRatio: 0,
          aspectRatio: 16 / 9,
        ),
        isNull,
      );
      expect(
        computePictureInPictureSourceRectHint(
          containerOrigin: Offset.zero,
          containerSize: const Size(double.infinity, 360),
          devicePixelRatio: 3.0,
          aspectRatio: 16 / 9,
        ),
        isNull,
      );
    });
  });
}

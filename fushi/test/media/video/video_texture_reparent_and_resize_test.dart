import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:media_kit_video/media_kit_video_controls/media_kit_video_controls.dart'
    as controls;
import 'package:media_kit_video/src/utils/dispose_safe_notifer.dart';
import 'package:media_kit_video/src/video_controller/android_video_controller/real.dart';

class _FakePlayerStream extends Fake implements PlayerStream {
  final StreamController<int?> _width = StreamController<int?>.broadcast();
  final StreamController<int?> _height = StreamController<int?>.broadcast();
  final StreamController<bool> _playing = StreamController<bool>.broadcast();

  @override
  Stream<int?> get width => _width.stream;

  @override
  Stream<int?> get height => _height.stream;

  @override
  Stream<bool> get playing => _playing.stream;

  Future<void> close() async {
    await _width.close();
    await _height.close();
    await _playing.close();
  }
}

class _FakePlayer extends Fake implements Player {
  _FakePlayer(this.stream);

  @override
  final _FakePlayerStream stream;

  @override
  final PlayerState state = const PlayerState();

  @override
  PlatformPlayer? get platform => null;
}

class _FakeVideoController extends Fake implements VideoController {
  _FakeVideoController(this.player);

  @override
  final Player player;

  @override
  final ValueNotifier<PlatformVideoController?> notifier =
      ValueNotifier<PlatformVideoController?>(null);

  @override
  final ValueNotifier<int?> id = ValueNotifier<int?>(null);

  @override
  final ValueNotifier<Rect?> rect = ValueNotifier<Rect?>(null);

  @override
  final Completer<PlatformVideoController> platform =
      Completer<PlatformVideoController>();

  void dispose() {
    notifier.dispose();
    id.dispose();
    rect.dispose();
  }
}

void main() {
  group('resolveAndroidVideoResizeRect', () {
    test('accepts initial placeholder and first real frame', () {
      const Rect placeholder = Rect.fromLTWH(0, 0, 1, 1);
      const Rect fullHd = Rect.fromLTWH(0, 0, 1920, 1080);

      expect(resolveAndroidVideoResizeRect(null, placeholder), placeholder);
      expect(resolveAndroidVideoResizeRect(placeholder, fullHd), fullHd);
    });

    test('accepts real resolution / aspect-ratio switches', () {
      const Rect fullHd = Rect.fromLTWH(0, 0, 1920, 1080);
      const Rect scope = Rect.fromLTWH(0, 0, 1920, 800);
      const Rect hd = Rect.fromLTWH(0, 0, 1280, 720);

      expect(resolveAndroidVideoResizeRect(fullHd, scope), scope);
      expect(resolveAndroidVideoResizeRect(scope, hd), hd);
    });

    test('ignores transient degenerate <= 1 sizes after valid rect exists', () {
      const Rect valid = Rect.fromLTWH(0, 0, 1920, 1080);

      expect(
        resolveAndroidVideoResizeRect(valid, const Rect.fromLTWH(0, 0, 1, 1)),
        valid,
      );
      expect(
        resolveAndroidVideoResizeRect(valid, const Rect.fromLTWH(0, 0, 0, 0)),
        valid,
      );
      expect(
        resolveAndroidVideoResizeRect(
          valid,
          const Rect.fromLTWH(0, 0, 1, 1080),
        ),
        valid,
      );
      expect(
        resolveAndroidVideoResizeRect(
          valid,
          const Rect.fromLTWH(0, 0, 1920, 0),
        ),
        valid,
      );
    });
  });

  group('VideoState notifier lifecycle & GlobalKey reparenting', () {
    for (final BoxFit fit in <BoxFit>[BoxFit.contain, BoxFit.cover]) {
      testWidgets(
        'reparenting via GlobalKey preserves $fit and reuses owned notifier',
        (WidgetTester tester) async {
          final _FakePlayerStream stream = _FakePlayerStream();
          final _FakeVideoController controller = _FakeVideoController(
            _FakePlayer(stream),
          );
          addTearDown(() async {
            controller.dispose();
            await stream.close();
          });

          final GlobalKey<VideoState> key = GlobalKey<VideoState>();
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: SizedBox(
                width: 400,
                height: 200,
                child: Video(
                  key: key,
                  controller: controller,
                  fit: fit,
                  subtitleViewConfiguration: const SubtitleViewConfiguration(
                    visible: false,
                  ),
                  controls: controls.NoVideoControls,
                  wakelock: false,
                ),
              ),
            ),
          );

          final ValueNotifier<VideoViewParameters> initialNotifier =
              key.currentState!.videoViewParametersNotifier;
          expect(initialNotifier.value.fit, fit);

          bool disposed = false;
          initialNotifier.addListener(() {});
          // Reparent under a new ancestor tree with a different MediaQuery.
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: MediaQuery(
                data: const MediaQueryData(size: Size(800, 400)),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Video(
                        key: key,
                        controller: controller,
                        fit: fit,
                        subtitleViewConfiguration:
                            const SubtitleViewConfiguration(visible: false),
                        controls: controls.NoVideoControls,
                        wakelock: false,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );

          final ValueNotifier<VideoViewParameters> afterReparent =
              key.currentState!.videoViewParametersNotifier;
          expect(identical(afterReparent, initialNotifier), isTrue);
          expect(afterReparent.value.fit, fit);

          // Unmount should dispose the owned notifier cleanly.
          await tester.pumpWidget(const SizedBox.shrink());
          try {
            initialNotifier.addListener(() {});
          } catch (_) {
            disposed = true;
          }
          expect(disposed, isTrue, reason: 'owned notifier must be disposed');
        },
      );
    }

    testWidgets(
      'inherited shared notifier (disposeNotifiers: false) is not disposed',
      (WidgetTester tester) async {
        final _FakePlayerStream stream = _FakePlayerStream();
        final _FakeVideoController controller = _FakeVideoController(
          _FakePlayer(stream),
        );
        final ValueNotifier<VideoViewParameters> shared =
            ValueNotifier<VideoViewParameters>(
              VideoViewParameters(
                width: null,
                height: null,
                fit: BoxFit.contain,
                fill: const Color(0xFF000000),
                alignment: Alignment.center,
                aspectRatio: null,
                filterQuality: FilterQuality.low,
                controls: controls.NoVideoControls,
                subtitleViewConfiguration: const SubtitleViewConfiguration(
                  visible: false,
                ),
                focusNode: null,
              ),
            );
        addTearDown(() async {
          shared.dispose();
          controller.dispose();
          await stream.close();
        });

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: controls.VideoStateInheritedWidget(
              state: _DummyVideoState(),
              contextNotifier: DisposeSafeNotifier<BuildContext?>(null),
              videoViewParametersNotifier: shared,
              disposeNotifiers: false,
              child: Video(
                controller: controller,
                fit: BoxFit.contain,
                subtitleViewConfiguration: const SubtitleViewConfiguration(
                  visible: false,
                ),
                controls: controls.NoVideoControls,
                wakelock: false,
              ),
            ),
          ),
        );

        await tester.pumpWidget(const SizedBox.shrink());
        // If VideoState erroneously disposed `shared`, setting value throws.
        expect(
          () => shared.value = shared.value.copyWith(fit: BoxFit.cover),
          returnsNormally,
        );
      },
    );
  });
}

class _DummyVideoState extends Fake implements VideoState {
  @override
  String toString({DiagnosticLevel minLevel = DiagnosticLevel.info}) =>
      '_DummyVideoState';
}

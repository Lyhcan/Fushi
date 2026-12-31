import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/ai_subtitles/ai_subtitle_keep_alive_bridge.dart';
import 'package:fushi_engine/media/video/ai_subtitles/ai_subtitles_rate_limit.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel testChannel = MethodChannel(
    'app.fushi.reader/test_ai_subtitles_keep_alive',
  );
  final List<MethodCall> calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(testChannel, (MethodCall call) async {
          calls.add(call);
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(testChannel, null);
  });

  test('non-Android platforms return NoopAiSubtitleKeepAliveBridge and never '
      'call the channel', () async {
    final AiSubtitleKeepAliveBridge bridge = createAiSubtitleKeepAliveBridge(
      isAndroidOverride: false,
      channel: testChannel,
    );
    expect(bridge, isA<NoopAiSubtitleKeepAliveBridge>());
    await bridge.startOrUpdate(title: 'AI', text: 'Working', percent: 10);
    await bridge.stop();
    bridge.dispose();
    expect(calls, isEmpty);
  });

  test(
    'ChannelAiSubtitleKeepAliveBridge sends update/stop with throttle & dedup',
    () async {
      DateTime now = DateTime.fromMillisecondsSinceEpoch(10000);
      final ChannelAiSubtitleKeepAliveBridge bridge =
          ChannelAiSubtitleKeepAliveBridge(
            channel: testChannel,
            clock: () => now,
          );

      await bridge.startOrUpdate(
        title: 'AI subtitles',
        text: 'Chunk 1/5',
        percent: 20,
        cancelLabel: 'Cancel',
      );
      expect(calls, hasLength(1));
      expect(calls.single.method, 'update');
      expect(calls.single.arguments, <String, Object?>{
        'title': 'AI subtitles',
        'text': 'Chunk 1/5',
        'progress': 20,
        'cancelLabel': 'Cancel',
      });

      // Throttled inside 500ms window.
      now = now.add(const Duration(milliseconds: 200));
      await bridge.startOrUpdate(
        title: 'AI subtitles',
        text: 'Chunk 2/5',
        percent: 40,
      );
      expect(calls, hasLength(1));

      // Sent after interval passes.
      now = now.add(const Duration(milliseconds: 400));
      await bridge.startOrUpdate(
        title: 'AI subtitles',
        text: 'Chunk 2/5',
        percent: 40,
      );
      expect(calls, hasLength(2));

      // Duplicate skipped.
      now = now.add(const Duration(seconds: 2));
      await bridge.startOrUpdate(
        title: 'AI subtitles',
        text: 'Chunk 2/5',
        percent: 40,
      );
      expect(calls, hasLength(2));

      // Terminal 100% bypasses throttle.
      now = now.add(const Duration(milliseconds: 50));
      await bridge.startOrUpdate(
        title: 'AI subtitles',
        text: 'Done',
        percent: 100,
      );
      expect(calls, hasLength(3));

      await bridge.stop();
      expect(calls.last.method, 'stop');
      // Calling stop again while idle is a no-op.
      await bridge.stop();
      expect(calls, hasLength(4));
      bridge.dispose();
    },
  );

  test(
    'inbound onCancelRequested and onTimeout cancel attached token',
    () async {
      final ChannelAiSubtitleKeepAliveBridge bridge =
          ChannelAiSubtitleKeepAliveBridge(channel: testChannel);
      final AiCancellationToken token1 = AiCancellationToken();
      bridge.attachCancellationToken(token1);

      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            testChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('onCancelRequested'),
            ),
            (_) {},
          );
      expect(token1.isCancelled, isTrue);

      final AiCancellationToken token2 = AiCancellationToken();
      bool timedOut = false;
      bridge.attachCancellationToken(token2, onTimeout: () => timedOut = true);

      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            testChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('onTimeout'),
            ),
            (_) {},
          );
      expect(token2.isCancelled, isTrue);
      expect(timedOut, isTrue);
      bridge.dispose();
    },
  );

  test('missing plugin and platform exceptions never throw', () async {
    const MethodChannel missingChannel = MethodChannel(
      'app.fushi.reader/missing_ai_subtitles_keep_alive',
    );
    final ChannelAiSubtitleKeepAliveBridge bridge =
        ChannelAiSubtitleKeepAliveBridge(channel: missingChannel);
    await bridge.startOrUpdate(title: 'AI', text: 'Working', percent: -10);
    await bridge.stop();
    bridge.dispose();
  });
}

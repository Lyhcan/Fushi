import 'dart:io';

import 'package:test/test.dart';

import '../helpers/source_guard.dart';

void main() {
  late String service;
  late String coordinator;
  late String manifest;
  late String mainActivity;
  late String javaChannels;
  late String dartChannels;
  late String adapter;
  late String bridge;

  setUpAll(() {
    service = maskComments(
      File(
        'android/app/src/main/java/app/fushi/reader/AiSubtitleKeepAliveService.java',
      ).readAsStringSync(),
    );
    coordinator = maskComments(
      File(
        'android/app/src/main/java/app/fushi/reader/AiSubtitleKeepAliveCoordinator.java',
      ).readAsStringSync(),
    );
    manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    mainActivity = File(
      'android/app/src/main/java/app/fushi/reader/MainActivity.java',
    ).readAsStringSync();
    javaChannels = File(
      'android/app/src/main/java/app/fushi/reader/constants/ChannelNames.java',
    ).readAsStringSync();
    dartChannels = File(
      'lib/src/utils/misc/channel_constants.dart',
    ).readAsStringSync();
    adapter = maskComments(
      File(
        'lib/src/media/video/ai_subtitles/ai_video_source_adapter.dart',
      ).readAsStringSync(),
    );
    bridge = maskComments(
      File(
        'lib/src/media/video/ai_subtitles/ai_subtitle_keep_alive_bridge.dart',
      ).readAsStringSync(),
    );
  });

  test('service uses dataSync, START_NOT_STICKY, NotificationChannelNames, and '
      'never uses MediaStyle/MediaSession', () {
    expect(service, contains('FOREGROUND_SERVICE_TYPE_DATA_SYNC'));
    expect(service, contains('START_NOT_STICKY'));
    expect(service, contains('NotificationChannelNames.nameFor'));
    expect(service, contains('NotificationIds.AI_SUBTITLES'));
    expect(service, contains('NotificationIds.CHANNEL_AI_SUBTITLES'));
    expect(
      service,
      contains('public void onTimeout(int startId, int fgsType)'),
    );
    expect(service, contains('ACTION_CANCEL'));
    expect(service, contains('PendingIntent.FLAG_IMMUTABLE'));
    expect(service, isNot(contains('MediaStyle')));
    expect(service, isNot(contains('MediaSession')));
  });

  test('service catches RuntimeException on foreground starts and coordinator '
      'acquires locks only after enterForeground', () {
    expect(
      RegExp(r'catch\s*\(\s*RuntimeException\b').allMatches(service).length,
      greaterThanOrEqualTo(3),
    );
    final int fgIdx = coordinator.indexOf('mHost.enterForeground(');
    final int lockIdx = coordinator.indexOf('mHost.acquireLocks()');
    expect(fgIdx, greaterThan(0));
    expect(lockIdx, greaterThan(fgIdx));
    expect(coordinator, contains('mHost.notifyDartCancel()'));
    expect(coordinator, contains('mHost.notifyDartTimeout()'));
    expect(coordinator, contains('mHost.releaseLocks()'));
  });

  test('manifest, MainActivity, and ChannelNames stay aligned', () {
    expect(
      manifest,
      contains(
        '<service android:name=".AiSubtitleKeepAliveService"\n'
        '            android:exported="false"\n'
        '            android:foregroundServiceType="dataSync"/>',
      ),
    );
    expect(
      mainActivity,
      contains('AiSubtitleKeepAliveService.registerWith(flutterEngine'),
    );
    expect(
      javaChannels,
      contains('AI_SUBTITLES_KEEP_ALIVE = PREFIX + "/ai_subtitles_keep_alive"'),
    );
    expect(dartChannels, contains(r"'$_prefix/ai_subtitles_keep_alive'"));
  });

  test('4.3b Flutter files never reference Platform.isIOS, fushi_stremio, or '
      'StremioClient(', () {
    for (final String src in <String>[adapter, bridge]) {
      expect(src, isNot(contains('Platform.isIOS')));
      expect(src, isNot(contains('package:fushi_stremio')));
      expect(src, isNot(contains('StremioClient(')));
    }
  });
}

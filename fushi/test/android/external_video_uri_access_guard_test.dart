import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/utils/misc/channel_constants.dart';

import '../helpers/source_guard.dart';

/// Source-scan guards for Android external video intents:
/// 1) `ExternalVideoChannel.java` MUST run `OpenWithUriPolicy.decide` before
///    reading metadata or taking persistable grants on any `content://` URI.
/// 2) `AndroidManifest.xml` exposes `.WatchInFushiShareAlias` and
///    `.ExternalVideoViewAlias` using `${fushiWatchLabel}` while leaving
///    `.PopupDictFlutterActivity` (`:popup`) untouched.
/// 3) `ChannelNames.java` and `channel_constants.dart` stay aligned.
void main() {
  const String channelPath =
      'android/app/src/main/java/app/fushi/reader/ExternalVideoChannel.java';
  const String manifestPath = 'android/app/src/main/AndroidManifest.xml';

  late String channel;
  late String manifest;

  setUpAll(() {
    channel = maskComments(File(channelPath).readAsStringSync());
    manifest = File(manifestPath).readAsStringSync();
  });

  String methodBody(String src, String signature) {
    final int start = src.indexOf(signature);
    expect(start, greaterThan(0), reason: 'missing $signature');
    int depth = 0;
    for (int i = src.indexOf('{', start); i < src.length; i++) {
      if (src[i] == '{') depth++;
      if (src[i] == '}' && --depth == 0) return src.substring(start, i + 1);
    }
    fail('unbalanced braces after $signature');
  }

  test('offer checks OpenWithUriPolicy before reading content:// metadata', () {
    final String offer = methodBody(channel, 'public static boolean offer(');
    final int check = offer.indexOf('mayReadOnBehalfOfSender(app, rawUri)');
    final int enrich = offer.indexOf('enrichContentMetadata(app, rawUri');
    expect(check, greaterThan(0));
    expect(enrich, greaterThan(check));

    final int streamCheck = offer.indexOf(
      'mayReadOnBehalfOfSender(app, streamUri)',
    );
    final int streamEnrich = offer.indexOf(
      'enrichContentMetadata(app, streamUri',
    );
    expect(streamCheck, greaterThan(0));
    expect(streamEnrich, greaterThan(streamCheck));
  });

  test('access check delegates to OpenWithUriPolicy and fails closed', () {
    final String check = methodBody(
      channel,
      'private static boolean mayReadOnBehalfOfSender(',
    );
    expect(check, contains('OpenWithUriPolicy.decide('));
    expect(check, contains('OpenWithUriPolicy.Verdict.ALLOW'));
    expect(check, contains('catch (RuntimeException e)'));
    expect(
      RegExp(
        r'catch \(RuntimeException e\) \{[^}]*return false;',
      ).hasMatch(check),
      isTrue,
    );
  });

  test('provider lookup uses bareAuthority without user prefix', () {
    final String facts = methodBody(channel, 'ProviderFacts providerFacts(');
    expect(
      facts,
      contains('OpenWithUriPolicy.bareAuthority(uri.getAuthority())'),
    );
    expect(facts, contains('resolveContentProvider(bare, 0)'));
  });

  test('Manifest defines both external video aliases with fushiWatchLabel', () {
    expect(manifest, contains('android:name=".WatchInFushiShareAlias"'));
    expect(manifest, contains('android:name=".ExternalVideoViewAlias"'));
    expect(manifest, contains('android:label="\${fushiWatchLabel}"'));
    expect(manifest, contains('android:process=":popup"'));
    expect(manifest, contains('android:host="lookup"'));
  });

  test('channel name matches between Java and Dart', () {
    final String java = File(
      'android/app/src/main/java/app/fushi/reader/constants/ChannelNames.java',
    ).readAsStringSync();
    expect(java, contains('EXTERNAL_VIDEO = PREFIX + "/external_video"'));
    expect(FushiChannels.externalVideo.name, 'app.fushi.reader/external_video');
  });

  test('build.gradle defines fushiWatchLabel placeholder', () {
    final String gradle = File('android/app/build.gradle').readAsStringSync();
    expect(
      gradle,
      contains(
        'fushiWatchLabel: fushiBenchEnabled ? "Watch in Fushi Bench" : "Watch in Fushi"',
      ),
    );
  });
}

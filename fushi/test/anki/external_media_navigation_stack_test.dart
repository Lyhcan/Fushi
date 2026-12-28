import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/anki/source_review_navigation.dart';

void main() {
  test(
    'ExternalMediaNavigation preserves EPUB underneath video player',
    () async {
      final ExternalMediaNavigation nav = ExternalMediaNavigation.forTesting();
      final Object epubOwner = Object();
      final Object videoOwner = Object();

      int epubCloses = 0;
      int videoCloses = 0;

      nav.register(
        epubOwner,
        () async {
          epubCloses++;
          return true;
        },
        returnToReading: () async {},
        isVideoPlayer: false,
      );
      expect(nav.isActive(epubOwner), isTrue);
      expect(nav.isActiveVideoPlayer, isFalse);
      expect(nav.stackDepth, 1);

      nav.register(
        videoOwner,
        () async {
          videoCloses++;
          return true;
        },
        remoteVideoId: () => 'yt:dQw4w9WgXcQ',
        isVideoPlayer: true,
      );
      expect(nav.stackDepth, 2);
      expect(nav.isActive(videoOwner), isTrue);
      expect(nav.isActive(epubOwner), isFalse);
      expect(nav.isActiveVideoPlayer, isTrue);
      expect(nav.activeRemoteVideoId, 'yt:dQw4w9WgXcQ');

      await nav.closeActive();
      expect(videoCloses, 1);
      expect(epubCloses, 0);

      nav.unregister(videoOwner);
      expect(nav.stackDepth, 1);
      expect(nav.isActive(epubOwner), isTrue);
      expect(nav.isActiveVideoPlayer, isFalse);
      expect(nav.activeRemoteVideoId, isNull);
      expect(nav.returnToReading, isNotNull);

      nav.unregister(epubOwner);
      expect(nav.stackDepth, 0);
      expect(nav.returnToReading, isNull);
    },
  );
}

import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/external/youtube_video_ref.dart';

void main() {
  group('YouTubeVideoRef.tryParse', () {
    const String id = 'dQw4w9WgXcQ';
    const String canonical = 'https://www.youtube.com/watch?v=$id';

    test('normalizes standard watch, youtu.be, m., music., and embed URLs', () {
      for (final String url in <String>[
        'https://www.youtube.com/watch?v=$id',
        'https://m.youtube.com/watch?v=$id&feature=share',
        'https://music.youtube.com/watch?v=$id',
        'https://youtu.be/$id?si=abc123',
        'https://www.youtube.com/embed/$id',
        'https://www.youtube-nocookie.com/embed/$id',
      ]) {
        final YouTubeVideoRef? ref = YouTubeVideoRef.tryParse(url);
        expect(ref, isNotNull, reason: url);
        expect(ref!.videoId, id);
        expect(ref.canonicalUrl, canonical);
        expect(ref.thumbnailUrl, 'https://i.ytimg.com/vi/$id/hqdefault.jpg');
      }
    });

    test('handles /shorts/<id>?si=... and /live/<id>', () {
      final YouTubeVideoRef? shorts = YouTubeVideoRef.tryParse(
        'https://www.youtube.com/shorts/$id?si=xyz987&feature=share',
      );
      expect(shorts?.videoId, id);
      expect(shorts?.canonicalUrl, canonical);

      final YouTubeVideoRef? live = YouTubeVideoRef.tryParse(
        'https://www.youtube.com/live/$id?t=1m15s',
      );
      expect(live?.videoId, id);
      expect(live?.startMs, 75000);
    });

    test('extracts URL from shared text and parses timestamps', () {
      final YouTubeVideoRef? ref = YouTubeVideoRef.tryParse(
        'Watch this awesome clip: https://youtu.be/$id?t=1h2m3s!',
      );
      expect(ref, isNotNull);
      expect(ref!.videoId, id);
      expect(ref.startMs, 3723000);

      final YouTubeVideoRef? plainSec = YouTubeVideoRef.tryParse(
        'https://www.youtube.com/watch?v=$id&start=42',
      );
      expect(plainSec?.startMs, 42000);

      final YouTubeVideoRef? fragment = YouTubeVideoRef.tryParse(
        'https://www.youtube.com/watch?v=$id#t=2m10s',
      );
      expect(fragment?.startMs, 130000);
    });

    test('rejects non-YouTube URLs, unsafe schemes, and plain text', () {
      for (final String raw in <String>[
        'hello world',
        'https://example.com/watch?v=$id',
        'https://notyoutube.com/watch?v=$id',
        'file:///storage/emulated/0/video.mp4',
        'javascript:alert(1)',
        'https://www.youtube.com/playlist?list=PL1234567890',
      ]) {
        expect(YouTubeVideoRef.tryParse(raw), isNull, reason: raw);
      }
    });
  });
}

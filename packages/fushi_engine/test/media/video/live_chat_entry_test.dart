import 'package:fushi_engine/media/video/youtube_live_chat_replay.dart';
import 'package:test/test.dart';

void main() {
  group('LiveChatEntry contract', () {
    test('equality, hashCode, and toString include all fields', () {
      const LiveChatEntry a = LiveChatEntry(
        id: 'm1',
        offsetMs: 1200,
        author: 'Alice',
        text: 'こんにちは',
        paidAmount: '¥1,000',
      );
      const YoutubeChatMessage b = YoutubeChatMessage(
        id: 'm1',
        offsetMs: 1200,
        author: 'Alice',
        text: 'こんにちは',
        paidAmount: '¥1,000',
      );
      const LiveChatEntry c = LiveChatEntry(
        id: 'm1',
        offsetMs: 1200,
        author: 'Alice',
        text: 'こんにちは',
      );
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
      expect(a.toString(), contains('Alice'));
    });

    test('LiveChatStatus matches YoutubeChatReplayStatus typedef', () {
      expect(YoutubeChatReplayStatus.idle, LiveChatStatus.idle);
      expect(YoutubeChatReplayStatus.loading, LiveChatStatus.loading);
      expect(YoutubeChatReplayStatus.ready, LiveChatStatus.ready);
      expect(YoutubeChatReplayStatus.ended, LiveChatStatus.ended);
      expect(YoutubeChatReplayStatus.failed, LiveChatStatus.failed);
    });

    test('liveChatVisibleCount handles empty, boundaries, and duplicates', () {
      expect(liveChatVisibleCount(const <LiveChatEntry>[], 5000), 0);
      final List<LiveChatEntry> items = const <LiveChatEntry>[
        LiveChatEntry(id: '1', offsetMs: 1000, author: 'a', text: '1'),
        LiveChatEntry(id: '2', offsetMs: 2000, author: 'a', text: '2'),
        LiveChatEntry(id: '3', offsetMs: 2000, author: 'a', text: '3'),
        LiveChatEntry(id: '4', offsetMs: 5000, author: 'a', text: '4'),
      ];
      expect(liveChatVisibleCount(items, 0), 0);
      expect(liveChatVisibleCount(items, 999), 0);
      expect(liveChatVisibleCount(items, 1000), 1);
      expect(liveChatVisibleCount(items, 1999), 1);
      expect(liveChatVisibleCount(items, 2000), 3);
      expect(liveChatVisibleCount(items, 4999), 3);
      expect(liveChatVisibleCount(items, 5000), 4);
      expect(liveChatVisibleCount(items, 99999), 4);
      expect(youtubeChatVisibleCount(items, 2000), 3);
    });
  });
}

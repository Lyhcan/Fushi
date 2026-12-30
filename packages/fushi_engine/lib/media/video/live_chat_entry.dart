import 'package:meta/meta.dart';

/// A single chat message entry on a video's timeline.
///
/// [offsetMs] is its position along the video timeline (for replay,
/// `videoOffsetTimeMsec`; for realtime chat, the player position when received).
@immutable
class LiveChatEntry {
  const LiveChatEntry({
    required this.id,
    required this.offsetMs,
    required this.author,
    required this.text,
    this.paidAmount,
  });

  final String id;
  final int offsetMs;
  final String author;

  /// Message body: text runs concatenated verbatim; Unicode emoji as-is;
  /// channel custom emoji as its shortcut (e.g. `:_shukkin:`).
  final String text;

  /// Super Chat paid amount (e.g. `¥1,000`); `null` for regular messages.
  final String? paidAmount;

  @override
  bool operator ==(Object other) =>
      other is LiveChatEntry &&
      other.id == id &&
      other.offsetMs == offsetMs &&
      other.author == author &&
      other.text == text &&
      other.paidAmount == paidAmount;

  @override
  int get hashCode => Object.hash(id, offsetMs, author, text, paidAmount);

  @override
  String toString() => 'LiveChatEntry($offsetMs, $author: $text)';
}

/// Lifecycle state shared by replay and realtime chat sessions.
enum LiveChatStatus {
  /// Not fetched yet (or cleared after a seek) with no request in flight.
  idle,

  /// Request or initial connection in flight.
  loading,

  /// Active chat window available and able to continue loading/streaming.
  ready,

  /// Reached end of replay or live chat stream has ended.
  ended,

  /// Last request failed; automatic polling stops until `retry()`.
  failed,
}

/// Number of entries in [messages] (sorted ascending by `offsetMs`) with
/// `offsetMs <= positionMs`, computed via binary search.
int liveChatVisibleCount(List<LiveChatEntry> messages, int positionMs) {
  int lo = 0;
  int hi = messages.length;
  while (lo < hi) {
    final int mid = (lo + hi) >> 1;
    if (messages[mid].offsetMs <= positionMs) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo;
}

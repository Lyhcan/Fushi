import 'dart:async';
import 'dart:collection' show UnmodifiableListView;

import 'package:flutter/foundation.dart';
import 'package:fushi/src/media/video/video_live_chat_controller.dart';
import 'package:fushi_engine/media/video/youtube_live_chat_live.dart';
import 'package:fushi_engine/media/video/youtube_source_resolver.dart'
    show YoutubeVisitorIdentityCache;

/// Rich realtime YouTube live chat entry preserving exact UTF-16 body offsets.
final class YoutubeLiveChatRichEntry extends LiveChatEntry
    implements RichLiveChatEntry {
  YoutubeLiveChatRichEntry(this.original, int offsetMs)
    : super(
        id: original.id,
        offsetMs: offsetMs,
        author: original.author,
        text: original.text,
        paidAmount: original.paidAmount,
      );

  final YoutubeLiveChatMessageData original;

  @override
  int? get authorArgb {
    if (original.isOwner) return 0xFFFFD600;
    if (original.isModerator) return 0xFF5E84F1;
    return null;
  }

  @override
  String get prefix {
    if (original.badges.isEmpty) return '';
    return original.badges.map((String b) => '[$b] ').join();
  }

  @override
  String get reply => '';

  @override
  Iterable<({String text, bool emphasized})> get runs sync* {
    if (original.runs.map((YoutubeLiveChatRun r) => r.text).join() != text) {
      yield (text: text, emphasized: false);
      return;
    }
    yield* original.runs;
  }
}

/// Player-owned controller for realtime YouTube live chat (`get_live_chat`).
///
/// Mirrors `TwitchLiveChatController`'s lifecycle contract: polling runs only
/// while at least one viewer is attached, multiple owners may hold `freeze`
/// simultaneously without losing moderation deletions, and `dispose()` cancels
/// all timers and closes any owned HTTP fetcher cleanly.
class VideoYoutubeLiveChat extends VideoLiveChatController {
  VideoYoutubeLiveChat({
    required this.videoId,
    required String entryContinuation,
    required ValueListenable<int?> position,
    YoutubeLiveChatPageFetch? fetch,
    YoutubeLiveChatTimerScheduler? scheduleTimer,
    String hl = 'en',
    String? visitorData,
    YoutubeVisitorIdentityCache? visitorIdentityCache,
    int minPollIntervalMs = kYoutubeLiveChatMinPollIntervalMs,
    int defaultPollIntervalMs = kYoutubeLiveChatDefaultPollIntervalMs,
    int maxPollIntervalMs = kYoutubeLiveChatMaxPollIntervalMs,
    int initialBackoffMs = kYoutubeLiveChatInitialBackoffMs,
    int maxConsecutiveErrors = kYoutubeLiveChatMaxConsecutiveErrors,
    int maxMessages = kYoutubeLiveChatDefaultMaxMessages,
    int maxCodeUnits = kYoutubeLiveChatDefaultMaxCodeUnits,
  }) : _position = position,
       _reprobe = null {
    final YoutubeLiveChatHttpFetcher? fetcher = fetch == null
        ? YoutubeLiveChatHttpFetcher(
            hl: hl,
            visitorData: visitorData,
            visitorIdentityCache: visitorIdentityCache,
          )
        : null;
    _fetcher = fetcher;
    _session = YoutubeLiveChatSession(
      entryContinuation: entryContinuation,
      fetch: fetch ?? fetcher!.fetch,
      onChanged: _syncEntriesAndNotify,
      positionMsProvider: () => _position.value ?? 0,
      scheduleTimer: scheduleTimer,
      minPollIntervalMs: minPollIntervalMs,
      defaultPollIntervalMs: defaultPollIntervalMs,
      maxPollIntervalMs: maxPollIntervalMs,
      initialBackoffMs: initialBackoffMs,
      maxConsecutiveErrors: maxConsecutiveErrors,
      maxMessages: maxMessages,
      maxCodeUnits: maxCodeUnits,
    );
  }

  /// Placeholder created when the `/next` probe failed so the UI can show
  /// retry without hiding live chat support.
  VideoYoutubeLiveChat.probeFailed({
    required this.videoId,
    required ValueListenable<int?> position,
    required Future<void> Function() reprobe,
  }) : _position = position,
       _reprobe = reprobe,
       _session = null;

  @override
  final String videoId;

  final ValueListenable<int?> _position;
  late final YoutubeLiveChatSession? _session;
  final Future<void> Function()? _reprobe;
  YoutubeLiveChatHttpFetcher? _fetcher;

  final List<YoutubeLiveChatRichEntry> _entries = <YoutubeLiveChatRichEntry>[];
  late final List<LiveChatEntry> _entriesView =
      UnmodifiableListView<LiveChatEntry>(_entries);
  final Map<String, YoutubeLiveChatRichEntry> _entryCache =
      <String, YoutubeLiveChatRichEntry>{};
  final Set<Object> _holds = Set<Object>.identity();

  int _viewers = 0;
  bool _disposed = false;
  bool _reprobing = false;

  @override
  bool get probeFailed => _session == null;

  @override
  bool get realtime => true;

  @override
  bool get canSend => false;

  @override
  bool get gap => _session?.gap ?? false;

  @override
  List<LiveChatEntry> get messages => _entriesView;

  @override
  LiveChatStatus get status {
    final YoutubeLiveChatSession? session = _session;
    if (session != null) return session.status;
    return _reprobing ? LiveChatStatus.loading : LiveChatStatus.failed;
  }

  @override
  ValueListenable<int?> get position => _position;

  @override
  int get positionMs => _position.value ?? 0;

  bool get active => _viewers > 0;

  @override
  void attachViewer() {
    if (_disposed) return;
    _viewers++;
    if (_viewers == 1) {
      _session?.start();
    }
  }

  @override
  void detachViewer() {
    if (_disposed || _viewers == 0) return;
    _viewers--;
    if (_viewers == 0) {
      _session?.pause();
    }
  }

  @override
  void freeze(Object owner, bool frozen) {
    if (_disposed) return;
    final YoutubeLiveChatSession? session = _session;
    if (session == null) return;
    if (frozen) {
      _holds.add(owner);
      session.setFrozen(true);
    } else if (_holds.remove(owner) && _holds.isEmpty) {
      final bool hadPending = session.pendingCount > 0;
      session.setFrozen(false);
      if (hadPending && !_disposed) {
        scheduleMicrotask(() {
          if (!_disposed) _syncEntriesAndNotify();
        });
      }
    }
  }

  @override
  void retry() {
    if (_disposed) return;
    final YoutubeLiveChatSession? session = _session;
    if (session != null) {
      session.retry();
      return;
    }
    final Future<void> Function()? reprobe = _reprobe;
    if (_reprobing || reprobe == null) return;
    _reprobing = true;
    notifyListeners();
    unawaited(
      reprobe().whenComplete(() {
        if (_disposed) return;
        _reprobing = false;
        notifyListeners();
      }),
    );
  }

  void _syncEntriesAndNotify() {
    if (_disposed) return;
    final YoutubeLiveChatSession? session = _session;
    if (session == null) return;
    final List<YoutubeLiveChatMessageData> raw = session.messages;
    _entries.clear();
    final Set<String> liveIds = <String>{};
    for (final YoutubeLiveChatMessageData msg in raw) {
      liveIds.add(msg.id);
      YoutubeLiveChatRichEntry? entry = _entryCache[msg.id];
      if (entry == null || !identical(entry.original, msg)) {
        entry = YoutubeLiveChatRichEntry(msg, session.offsetForId(msg.id));
        _entryCache[msg.id] = entry;
      }
      _entries.add(entry);
    }
    _entryCache.removeWhere((String id, _) => !liveIds.contains(id));
    notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _session?.dispose();
    _fetcher?.close();
    _fetcher = null;
    _holds.clear();
    _entries.clear();
    _entryCache.clear();
    super.dispose();
  }
}

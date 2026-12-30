/// Pure-Dart YouTube realtime Live Chat engine (`/youtubei/v1/live_chat/get_live_chat`).
///
/// Features:
/// - Cooperative polling honoring `timedContinuationData.timeoutMs` /
///   `invalidationContinuationData.timeoutMs` with an anti-flood floor;
/// - Exponential backoff on transient errors before entering
///   [LiveChatStatus.failed] until `retry()`;
/// - Moderation handling (`markChatItemAsDeletedAction` and
///   `markChatItemsByAuthorAsDeletedAction`) across both visible and frozen
///   pending buffers;
/// - Bounded in-memory visible and pending buffers (`maxMessages`,
///   `maxCodeUnits`) with `gap` signaling on overflow while frozen.
library;

import 'dart:async';
import 'dart:collection' show ListQueue, UnmodifiableListView;
import 'dart:convert' show jsonDecode;

import 'package:fushi_engine/foundation/engine_log.dart' show engineLog;
import 'package:fushi_engine/media/video/live_chat_entry.dart';
import 'package:fushi_engine/media/video/youtube_innertube.dart';
import 'package:fushi_engine/media/video/youtube_source_resolver.dart'
    show YoutubeVisitorIdentityCache, cachedYoutubeVisitorData;
import 'package:http/http.dart' as http;
import 'package:meta/meta.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yt;

export 'package:fushi_engine/media/video/live_chat_entry.dart';

/// Minimum delay between consecutive poll requests (anti-flood floor).
const int kYoutubeLiveChatMinPollIntervalMs = 1500;

/// Fallback poll delay when the server omits `timeoutMs`.
const int kYoutubeLiveChatDefaultPollIntervalMs = 5000;

/// Upper bound on server-requested poll delay.
const int kYoutubeLiveChatMaxPollIntervalMs = 30000;

/// Initial exponential backoff delay after the first transient failure.
const int kYoutubeLiveChatInitialBackoffMs = 2000;

/// Consecutive failed polls before stopping and entering [LiveChatStatus.failed].
const int kYoutubeLiveChatMaxConsecutiveErrors = 4;

/// Default maximum visible (and pending) message counts.
const int kYoutubeLiveChatDefaultMaxMessages = 300;

/// Default maximum visible (and pending) UTF-16 code units.
const int kYoutubeLiveChatDefaultMaxCodeUnits = 64000;

/// A single styled run inside a live chat message; concatenating all `text`
/// fields yields the message's exact UTF-16 `text`.
typedef YoutubeLiveChatRun = ({String text, bool emphasized});

/// Rich message payload parsed from `liveChatTextMessageRenderer` or
/// `liveChatPaidMessageRenderer`.
@immutable
class YoutubeLiveChatMessageData {
  const YoutubeLiveChatMessageData({
    required this.id,
    required this.author,
    required this.authorChannelId,
    required this.text,
    required this.runs,
    this.paidAmount,
    this.timestampMs,
    this.isOwner = false,
    this.isModerator = false,
    this.isVerified = false,
    this.badges = const <String>[],
  });

  final String id;
  final String author;
  final String authorChannelId;
  final String text;
  final List<YoutubeLiveChatRun> runs;
  final String? paidAmount;
  final int? timestampMs;
  final bool isOwner;
  final bool isModerator;
  final bool isVerified;
  final List<String> badges;

  @override
  bool operator ==(Object other) =>
      other is YoutubeLiveChatMessageData &&
      other.id == id &&
      other.author == author &&
      other.authorChannelId == authorChannelId &&
      other.text == text &&
      other.paidAmount == paidAmount &&
      other.timestampMs == timestampMs &&
      other.isOwner == isOwner &&
      other.isModerator == isModerator &&
      other.isVerified == isVerified;

  @override
  int get hashCode => Object.hash(
    id,
    author,
    authorChannelId,
    text,
    paidAmount,
    timestampMs,
    isOwner,
    isModerator,
    isVerified,
  );
}

/// Actions extracted from a realtime `get_live_chat` response.
sealed class YoutubeLiveChatAction {
  const YoutubeLiveChatAction();
}

final class YoutubeLiveChatAddItem extends YoutubeLiveChatAction {
  const YoutubeLiveChatAddItem(this.message);

  final YoutubeLiveChatMessageData message;
}

final class YoutubeLiveChatDeleteItem extends YoutubeLiveChatAction {
  const YoutubeLiveChatDeleteItem(this.targetItemId);

  final String targetItemId;
}

final class YoutubeLiveChatDeleteByAuthor extends YoutubeLiveChatAction {
  const YoutubeLiveChatDeleteByAuthor(this.externalChannelId);

  final String externalChannelId;
}

/// One decoded page from `/youtubei/v1/live_chat/get_live_chat`.
@immutable
class YoutubeLiveChatPage {
  const YoutubeLiveChatPage({
    required this.actions,
    required this.nextContinuation,
    this.timeoutMs,
    this.visitorData,
  });

  final List<YoutubeLiveChatAction> actions;

  /// Next polling continuation; `null` means the live chat has ended.
  final String? nextContinuation;

  /// Server-suggested poll interval in milliseconds.
  final int? timeoutMs;

  final String? visitorData;
}

/// Parses a `get_live_chat` JSON map into actions, continuation, and timeout.
YoutubeLiveChatPage parseYoutubeLiveChatPage(Map<String, Object?> json) {
  final String? visitorData = ytResponseVisitorData(json);
  final Map<String, Object?>? cont = ytMap(
    ytMap(json['continuationContents'])?['liveChatContinuation'],
  );
  if (cont == null) {
    return YoutubeLiveChatPage(
      actions: const <YoutubeLiveChatAction>[],
      nextContinuation: null,
      visitorData: visitorData,
    );
  }
  final List<YoutubeLiveChatAction> actions = <YoutubeLiveChatAction>[];
  for (final Object? rawAction in ytList(cont['actions'])) {
    final Map<String, Object?>? action = ytMap(rawAction);
    if (action == null) continue;
    final Map<String, Object?>? add = ytMap(action['addChatItemAction']);
    if (add != null) {
      final Map<String, Object?>? item = ytMap(add['item']);
      if (item != null) {
        final YoutubeLiveChatMessageData? msg = _parseLiveChatItem(item);
        if (msg != null) actions.add(YoutubeLiveChatAddItem(msg));
      }
      continue;
    }
    final Map<String, Object?>? del = ytMap(
      action['markChatItemAsDeletedAction'],
    );
    if (del != null) {
      final String? targetId = ytStr(del['targetItemId']);
      if (targetId != null && targetId.isNotEmpty) {
        actions.add(YoutubeLiveChatDeleteItem(targetId));
      }
      continue;
    }
    final Map<String, Object?>? delAuthor = ytMap(
      action['markChatItemsByAuthorAsDeletedAction'],
    );
    if (delAuthor != null) {
      final String? channelId = ytStr(delAuthor['externalChannelId']);
      if (channelId != null && channelId.isNotEmpty) {
        actions.add(YoutubeLiveChatDeleteByAuthor(channelId));
      }
    }
  }

  String? next;
  int? timeoutMs;
  for (final Object? raw in ytList(cont['continuations'])) {
    final Map<String, Object?>? c = ytMap(raw);
    if (c == null) continue;
    final Map<String, Object?>? timed = ytMap(c['timedContinuationData']);
    if (timed != null) {
      next ??= ytStr(timed['continuation']);
      timeoutMs ??= ytInt(timed['timeoutMs']);
    }
    final Map<String, Object?>? invalidation = ytMap(
      c['invalidationContinuationData'],
    );
    if (invalidation != null) {
      next ??= ytStr(invalidation['continuation']);
      timeoutMs ??= ytInt(invalidation['timeoutMs']);
    }
    final Map<String, Object?>? reload = ytMap(c['reloadContinuationData']);
    if (reload != null) {
      next ??= ytStr(reload['continuation']);
    }
  }
  if (next != null && next.isEmpty) next = null;

  return YoutubeLiveChatPage(
    actions: actions,
    nextContinuation: next,
    timeoutMs: timeoutMs,
    visitorData: visitorData,
  );
}

YoutubeLiveChatMessageData? _parseLiveChatItem(Map<String, Object?> item) {
  final Map<String, Object?>? textRenderer = ytMap(
    item['liveChatTextMessageRenderer'],
  );
  final Map<String, Object?>? paidRenderer = ytMap(
    item['liveChatPaidMessageRenderer'],
  );
  final Map<String, Object?>? r = textRenderer ?? paidRenderer;
  if (r == null) return null;

  final String id = ytStr(r['id']) ?? '';
  if (id.isEmpty) return null;

  final List<YoutubeLiveChatRun> runs = _parseRuns(
    ytMap(r['message'])?['runs'],
  );
  final String text = runs.map((YoutubeLiveChatRun run) => run.text).join();
  final String? rawPaid = paidRenderer == null
      ? null
      : ytPlainText(paidRenderer['purchaseAmountText']).trim();
  final String? paidAmount = rawPaid == null || rawPaid.isEmpty
      ? null
      : rawPaid;
  if (text.trim().isEmpty && paidAmount == null) return null;

  bool isOwner = false;
  bool isModerator = false;
  bool isVerified = false;
  final List<String> badges = <String>[];
  for (final Object? rawBadge in ytList(r['authorBadges'])) {
    final Map<String, Object?>? badge = ytMap(
      ytMap(rawBadge)?['liveChatAuthorBadgeRenderer'],
    );
    if (badge == null) continue;
    final String? iconType = ytStr(ytMap(badge['icon'])?['iconType']);
    final String tooltip = ytStr(badge['tooltip'])?.trim() ?? '';
    switch (iconType) {
      case 'OWNER':
        isOwner = true;
        badges.add('Owner');
      case 'MODERATOR':
        isModerator = true;
        badges.add('Mod');
      case 'VERIFIED':
        isVerified = true;
        badges.add('Verified');
      default:
        if (tooltip.isNotEmpty) badges.add(tooltip);
    }
  }

  final int? timestampUsec = ytInt(r['timestampUsec']);
  final int? timestampMs = timestampUsec == null ? null : timestampUsec ~/ 1000;

  return YoutubeLiveChatMessageData(
    id: id,
    author: ytPlainText(r['authorName']).trim(),
    authorChannelId: ytStr(r['authorExternalChannelId']) ?? '',
    text: text,
    runs: runs,
    paidAmount: paidAmount,
    timestampMs: timestampMs,
    isOwner: isOwner,
    isModerator: isModerator,
    isVerified: isVerified,
    badges: badges,
  );
}

List<YoutubeLiveChatRun> _parseRuns(Object? rawRuns) {
  final List<YoutubeLiveChatRun> out = <YoutubeLiveChatRun>[];
  for (final Object? raw in ytList(rawRuns)) {
    final Map<String, Object?>? run = ytMap(raw);
    if (run == null) continue;
    final String? text = ytStr(run['text']);
    if (text != null) {
      if (text.isNotEmpty) {
        final bool emphasized = ytBool(run['bold']) || ytBool(run['italics']);
        out.add((text: text, emphasized: emphasized));
      }
      continue;
    }
    final Map<String, Object?>? emoji = ytMap(run['emoji']);
    if (emoji == null) continue;
    if (emoji['isCustomEmoji'] == true) {
      final List<Object?> shortcuts = ytList(emoji['shortcuts']);
      final String? shortcut = shortcuts.isEmpty
          ? null
          : ytStr(shortcuts.first);
      if (shortcut != null && shortcut.isNotEmpty) {
        out.add((text: shortcut, emphasized: true));
      }
    } else {
      final String? emojiId = ytStr(emoji['emojiId']);
      if (emojiId != null && emojiId.isNotEmpty) {
        out.add((text: emojiId, emphasized: false));
      }
    }
  }
  return out;
}

/// Top-level JSON decoder executed via `Isolate.run` (BUG-5411 safe).
YoutubeLiveChatPage decodeYoutubeLiveChatPage(String body) {
  final Object? decoded = jsonDecode(body);
  if (decoded is! Map) {
    throw const FormatException('live chat: not a JSON object');
  }
  return parseYoutubeLiveChatPage(decoded.cast<String, Object?>());
}

/// Fetch delegate for a realtime live chat page.
typedef YoutubeLiveChatPageFetch =
    Future<YoutubeLiveChatPage> Function(String continuation);

/// Timer factory injected in tests for deterministic polling/backoff control.
typedef YoutubeLiveChatTimerScheduler =
    Timer Function(Duration delay, void Function() callback);

/// Production HTTP fetcher for `/youtubei/v1/live_chat/get_live_chat`.
class YoutubeLiveChatHttpFetcher {
  YoutubeLiveChatHttpFetcher({
    this.hl = 'en',
    String? visitorData,
    YoutubeVisitorIdentityCache? visitorIdentityCache,
    @visibleForTesting http.Client? transport,
  }) : _visitorData =
           visitorData ?? cachedYoutubeVisitorData(cache: visitorIdentityCache),
       _http = createYoutubeInnertubeHttpClient(transport: transport);

  final String hl;
  final yt.YoutubeHttpClient _http;
  String? _visitorData;

  Future<YoutubeLiveChatPage> fetch(String continuation) async {
    final String body = await postYoutubeInnertube(
      _http,
      'live_chat/get_live_chat',
      <String, Object?>{
        'context': youtubeInnertubeWebContext(
          hl: hl,
          visitorData: _visitorData,
        ),
        'continuation': continuation,
      },
      visitorData: _visitorData,
    );
    final YoutubeLiveChatPage page = await decodeYoutubeJsonOffMainIsolate(
      body,
      decodeYoutubeLiveChatPage,
    );
    if (page.visitorData != null) {
      _visitorData = page.visitorData;
    }
    return page;
  }

  void close() => _http.close();
}

/// Stateful cooperative polling session for realtime YouTube live chat.
class YoutubeLiveChatSession {
  YoutubeLiveChatSession({
    required String entryContinuation,
    required YoutubeLiveChatPageFetch fetch,
    this.onChanged,
    int Function()? positionMsProvider,
    YoutubeLiveChatTimerScheduler? scheduleTimer,
    this.minPollIntervalMs = kYoutubeLiveChatMinPollIntervalMs,
    this.defaultPollIntervalMs = kYoutubeLiveChatDefaultPollIntervalMs,
    this.maxPollIntervalMs = kYoutubeLiveChatMaxPollIntervalMs,
    this.initialBackoffMs = kYoutubeLiveChatInitialBackoffMs,
    this.maxConsecutiveErrors = kYoutubeLiveChatMaxConsecutiveErrors,
    this.maxMessages = kYoutubeLiveChatDefaultMaxMessages,
    this.maxCodeUnits = kYoutubeLiveChatDefaultMaxCodeUnits,
  }) : _continuation = entryContinuation,
       _fetch = fetch,
       _positionMsProvider = positionMsProvider ?? (() => 0),
       _scheduleTimer = scheduleTimer ?? Timer.new,
       assert(maxMessages > 0 && maxCodeUnits > 0),
       assert(minPollIntervalMs >= 0 && maxPollIntervalMs >= minPollIntervalMs),
       assert(maxConsecutiveErrors > 0);

  final YoutubeLiveChatPageFetch _fetch;
  final void Function()? onChanged;
  final int Function() _positionMsProvider;
  final YoutubeLiveChatTimerScheduler _scheduleTimer;
  final int minPollIntervalMs;
  final int defaultPollIntervalMs;
  final int maxPollIntervalMs;
  final int initialBackoffMs;
  final int maxConsecutiveErrors;
  final int maxMessages;
  final int maxCodeUnits;

  final List<YoutubeLiveChatMessageData> _visible =
      <YoutubeLiveChatMessageData>[];
  final ListQueue<YoutubeLiveChatMessageData> _pending =
      ListQueue<YoutubeLiveChatMessageData>();
  late final List<YoutubeLiveChatMessageData> messages =
      UnmodifiableListView<YoutubeLiveChatMessageData>(_visible);

  final Map<String, int> _offsetById = <String, int>{};

  String? _continuation;
  LiveChatStatus _status = LiveChatStatus.idle;
  bool _active = false;
  bool _frozen = false;
  bool _disposed = false;
  bool _inFlight = false;
  bool _gap = false;
  int _generation = 0;
  int _consecutiveErrors = 0;
  int _visibleUnits = 0;
  int _pendingUnits = 0;
  Timer? _timer;

  LiveChatStatus get status => _status;
  bool get gap => _gap;
  bool get frozen => _frozen;
  bool get active => _active;
  int get pendingCount => _pending.length;

  /// Video timeline offset attached when message [id] was received.
  int offsetForId(String id) => _offsetById[id] ?? 0;

  /// Starts (or resumes) cooperative polling if not ended/failed/disposed.
  void start() {
    if (_disposed || _active) return;
    _active = true;
    if (_status == LiveChatStatus.ended || _status == LiveChatStatus.failed) {
      return;
    }
    if (_continuation == null) {
      _status = LiveChatStatus.ended;
      _notify();
      return;
    }
    if (_status == LiveChatStatus.idle) {
      _status = LiveChatStatus.loading;
      _notify();
    }
    if (!_inFlight) {
      unawaited(_pollOnce());
    }
  }

  /// Pauses polling and cancels any scheduled timer without discarding messages.
  void pause() {
    if (!_active && _timer == null) return;
    _active = false;
    _generation++;
    _inFlight = false;
    _timer?.cancel();
    _timer = null;
  }

  /// Freezes or unfreezes visible updates. Moderation deletions always apply
  /// to both visible and pending buffers.
  void setFrozen(bool frozen) {
    if (_disposed || _frozen == frozen) return;
    _frozen = frozen;
    if (!frozen && _pending.isNotEmpty) {
      while (_pending.isNotEmpty) {
        _appendVisible(_pending.removeFirst());
      }
      _pendingUnits = 0;
      _notify();
    }
  }

  /// Clears failure state and restarts polling immediately when active.
  void retry() {
    if (_disposed || _continuation == null) return;
    _consecutiveErrors = 0;
    _timer?.cancel();
    _timer = null;
    _generation++;
    _inFlight = false;
    _status = LiveChatStatus.loading;
    _notify();
    if (_active) {
      unawaited(_pollOnce());
    }
  }

  /// Permanently stops polling, cancels timers, and suppresses further updates.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _active = false;
    _generation++;
    _inFlight = false;
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _pollOnce() async {
    if (_disposed || !_active || _inFlight) return;
    final String? continuation = _continuation;
    if (continuation == null) {
      _status = LiveChatStatus.ended;
      _active = false;
      _notify();
      return;
    }
    final int gen = ++_generation;
    _inFlight = true;
    YoutubeLiveChatPage page;
    try {
      page = await _fetch(continuation);
    } catch (e, st) {
      if (_disposed || gen != _generation) return;
      _inFlight = false;
      engineLog.log('YoutubeLiveChat.poll', e, st);
      _consecutiveErrors++;
      if (_consecutiveErrors >= maxConsecutiveErrors) {
        _status = LiveChatStatus.failed;
        _notify();
        return;
      }
      final int delayMs = _backoffDelayMs(_consecutiveErrors);
      _scheduleNext(Duration(milliseconds: delayMs), gen);
      return;
    }
    if (_disposed || gen != _generation) return;
    _inFlight = false;
    _consecutiveErrors = 0;
    final bool changed = _applyActions(page.actions);
    _continuation = page.nextContinuation;
    final LiveChatStatus nextStatus = _continuation == null
        ? LiveChatStatus.ended
        : LiveChatStatus.ready;
    final bool statusChanged = nextStatus != _status;
    _status = nextStatus;
    if (changed || statusChanged) _notify();
    if (_continuation == null || !_active) return;
    final int rawTimeout = page.timeoutMs ?? defaultPollIntervalMs;
    final int clamped = rawTimeout.clamp(minPollIntervalMs, maxPollIntervalMs);
    _scheduleNext(Duration(milliseconds: clamped), gen);
  }

  int _backoffDelayMs(int consecutiveErrors) {
    final int exp = consecutiveErrors <= 1 ? 0 : consecutiveErrors - 1;
    final int raw = initialBackoffMs * (1 << exp.clamp(0, 6));
    return raw.clamp(minPollIntervalMs, maxPollIntervalMs);
  }

  void _scheduleNext(Duration delay, int gen) {
    _timer?.cancel();
    _timer = _scheduleTimer(delay, () {
      _timer = null;
      if (_disposed || !_active || gen != _generation) return;
      unawaited(_pollOnce());
    });
  }

  bool _applyActions(List<YoutubeLiveChatAction> actions) {
    bool changed = false;
    final int atMs = _positionMsProvider();
    for (final YoutubeLiveChatAction action in actions) {
      switch (action) {
        case YoutubeLiveChatAddItem(:final YoutubeLiveChatMessageData message):
          if (message.text.length > maxCodeUnits) {
            _gap = true;
            changed = true;
            continue;
          }
          // Deduplicate if server replays the same id in overlapping polls.
          if (_offsetById.containsKey(message.id)) continue;
          _offsetById[message.id] = atMs;
          if (_frozen) {
            _pending.addLast(message);
            _pendingUnits += message.text.length;
            while (_pending.length > maxMessages ||
                _pendingUnits > maxCodeUnits) {
              final YoutubeLiveChatMessageData dropped = _pending.removeFirst();
              _pendingUnits -= dropped.text.length;
              _offsetById.remove(dropped.id);
              _gap = true;
              changed = true;
            }
          } else {
            _appendVisible(message);
            changed = true;
          }
        case YoutubeLiveChatDeleteItem(:final String targetItemId):
          if (_removeWhere((m) => m.id == targetItemId)) {
            changed = true;
          }
        case YoutubeLiveChatDeleteByAuthor(:final String externalChannelId):
          if (_removeWhere((m) => m.authorChannelId == externalChannelId)) {
            changed = true;
          }
      }
    }
    return changed;
  }

  void _appendVisible(YoutubeLiveChatMessageData message) {
    _visible.add(message);
    _visibleUnits += message.text.length;
    while (_visible.length > maxMessages || _visibleUnits > maxCodeUnits) {
      final YoutubeLiveChatMessageData dropped = _visible.removeAt(0);
      _visibleUnits -= dropped.text.length;
      _offsetById.remove(dropped.id);
    }
  }

  bool _removeWhere(bool Function(YoutubeLiveChatMessageData) predicate) {
    final int visBefore = _visible.length;
    final int penBefore = _pending.length;
    _visible.removeWhere((m) {
      final bool remove = predicate(m);
      if (remove) _offsetById.remove(m.id);
      return remove;
    });
    _pending.removeWhere((m) {
      final bool remove = predicate(m);
      if (remove) _offsetById.remove(m.id);
      return remove;
    });
    if (_visible.length != visBefore) {
      _visibleUnits = _visible.fold(0, (int s, m) => s + m.text.length);
    }
    if (_pending.length != penBefore) {
      _pendingUnits = _pending.fold(0, (int s, m) => s + m.text.length);
    }
    return _visible.length != visBefore || _pending.length != penBefore;
  }

  void _notify() {
    if (_disposed) return;
    onChanged?.call();
  }
}

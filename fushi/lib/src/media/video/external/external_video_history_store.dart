import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:fushi/src/media/video/external/external_video_history_entry.dart';
import 'package:fushi/src/media/video/external/external_video_request.dart';
import 'package:fushi/src/storage/app_paths.dart';
import 'package:path/path.dart' as p;

/// Callback invoked when entries are removed/cleared so mirrored
/// `video_remote_position_*` preference keys are cleaned up too.
typedef ClearExternalVideoPrefs = Future<void> Function(String id);

/// JSON-backed store for externally opened videos (`external_video_history.json`).
///
/// Mirrors [YoutubeStreamCache]'s resilience pattern (schema version check,
/// per-entry safe parsing, corrupt-file fallback) with atomic `.tmp` -> rename
/// writes and zero dependency on Drift `video_books`.
class ExternalVideoHistoryStore extends ChangeNotifier {
  ExternalVideoHistoryStore({
    required File file,
    int maxEntries = defaultMaxEntries,
    DateTime Function()? now,
    this.onClearRemotePositionPrefs,
  }) : _file = file,
       _maxEntries = maxEntries < 1 ? 1 : maxEntries,
       _now = now ?? DateTime.now;

  static const int schemaVersion = 1;
  static const int defaultMaxEntries = 50;
  static const String fileName = 'external_video_history.json';

  final File _file;
  final DateTime Function() _now;
  final ClearExternalVideoPrefs? onClearRemotePositionPrefs;
  int _maxEntries;
  bool _loaded = false;
  final Map<String, ExternalVideoHistoryEntry> _entries =
      <String, ExternalVideoHistoryEntry>{};
  List<ExternalVideoHistoryEntry> _sortedCache =
      const <ExternalVideoHistoryEntry>[];

  int get maxEntries => _maxEntries;

  /// Entries ordered from most recently watched to oldest.
  UnmodifiableListView<ExternalVideoHistoryEntry> get entries =>
      UnmodifiableListView<ExternalVideoHistoryEntry>(_sortedCache);

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      if (!await _file.exists()) return;
      final String raw = await _file.readAsString();
      if (raw.trim().isEmpty) return;
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      if (decoded['version'] != schemaVersion) return;
      final Object? rawEntries = decoded['entries'];
      if (rawEntries is! List) return;
      for (final Object? item in rawEntries) {
        if (item is! Map) continue;
        try {
          final ExternalVideoHistoryEntry? parsed =
              ExternalVideoHistoryEntry.fromJson(
                Map<String, dynamic>.from(item),
              );
          if (parsed != null) {
            _entries[parsed.id] = parsed;
          }
        } catch (_) {
          // Skip malformed entry without discarding valid history.
        }
      }
      final List<String> evicted = _trimAndSort();
      for (final String id in evicted) {
        await onClearRemotePositionPrefs?.call(id);
      }
      if (evicted.isNotEmpty) {
        await _saveAtomic();
      }
    } catch (_) {
      // Corrupt or unreadable file falls back safely to empty history.
      _entries.clear();
      _sortedCache = const <ExternalVideoHistoryEntry>[];
    }
  }

  ExternalVideoHistoryEntry? getById(String id) => _entries[id];

  Future<void> recordOpen(
    ExternalVideoRequest request, {
    bool enabled = true,
  }) async {
    if (!enabled) return;
    await ensureLoaded();
    final int nowMs = _now().millisecondsSinceEpoch;
    final ExternalVideoHistoryEntry? existing = _entries[request.id];
    final Map<String, String> persistedHeaders = sanitizeExternalHttpHeaders(
      request.httpHeaders,
      forPersistence: true,
    );
    final int initialPos =
        request.initialPositionMs != null && request.initialPositionMs! > 0
        ? request.initialPositionMs!
        : (existing?.lastPositionMs ?? 0);
    final ExternalVideoHistoryEntry next = existing == null
        ? ExternalVideoHistoryEntry(
            id: request.id,
            kind: request.kind,
            canonicalUrl: request.canonicalUrl,
            youtubeVideoId: request.youtubeVideoId,
            title: request.displayTitle,
            channelName: request.channelName,
            thumbnailUrl: request.thumbnailUrl,
            lastPositionMs: initialPos,
            durationMs: 0,
            lastWatchedAtMs: nowMs,
            origin: request.origin,
            originApp: request.originApp,
            isTemporaryStream: request.isTemporaryStream,
            mimeType: request.mimeType,
            httpHeaders: persistedHeaders,
          )
        : existing.copyWith(
            title: (request.title != null && request.title!.trim().isNotEmpty)
                ? request.title!.trim()
                : existing.title,
            channelName: request.channelName ?? existing.channelName,
            thumbnailUrl: request.thumbnailUrl ?? existing.thumbnailUrl,
            lastPositionMs: initialPos,
            lastWatchedAtMs: nowMs,
            origin: request.origin,
            originApp: request.originApp ?? existing.originApp,
            isTemporaryStream: request.isTemporaryStream,
            mimeType: request.mimeType ?? existing.mimeType,
            httpHeaders: persistedHeaders.isNotEmpty
                ? persistedHeaders
                : existing.httpHeaders,
          );
    _entries[next.id] = next;
    final List<String> evicted = _trimAndSort();
    await _saveAtomic();
    for (final String id in evicted) {
      await onClearRemotePositionPrefs?.call(id);
    }
    notifyListeners();
  }

  /// Persists the exact playback position (including positions `< 5000 ms`).
  Future<void> updateProgress({
    required String id,
    required int positionMs,
    int? durationMs,
    String? title,
    String? thumbnailUrl,
    int? watchedAtMs,
    bool enabled = true,
  }) async {
    if (!enabled) return;
    await ensureLoaded();
    final ExternalVideoHistoryEntry? existing = _entries[id];
    if (existing == null) return;
    final int clampedPos = positionMs < 0 ? 0 : positionMs;
    final int nextDuration = durationMs != null && durationMs > 0
        ? durationMs
        : existing.durationMs;
    final int nextWatchedAt = watchedAtMs ?? _now().millisecondsSinceEpoch;
    _entries[id] = existing.copyWith(
      lastPositionMs: clampedPos,
      durationMs: nextDuration,
      lastWatchedAtMs: nextWatchedAt,
      title: (title != null && title.trim().isNotEmpty) ? title.trim() : null,
      thumbnailUrl: (thumbnailUrl != null && thumbnailUrl.trim().isNotEmpty)
          ? thumbnailUrl.trim()
          : null,
    );
    _trimAndSort();
    await _saveAtomic();
    notifyListeners();
  }

  Future<void> remove(String id) async {
    await ensureLoaded();
    final bool removed = _entries.remove(id) != null;
    if (removed) {
      _trimAndSort();
      await _saveAtomic();
    }
    await onClearRemotePositionPrefs?.call(id);
    if (removed) notifyListeners();
  }

  Future<void> clear() async {
    await ensureLoaded();
    final List<String> ids = _entries.keys.toList(growable: false);
    if (ids.isEmpty) return;
    _entries.clear();
    _sortedCache = const <ExternalVideoHistoryEntry>[];
    await _saveAtomic();
    for (final String id in ids) {
      await onClearRemotePositionPrefs?.call(id);
    }
    notifyListeners();
  }

  Future<void> setMaxEntries(int limit) async {
    await ensureLoaded();
    final int clamped = limit < 1 ? 1 : limit;
    if (clamped == _maxEntries) return;
    _maxEntries = clamped;
    final List<String> evicted = _trimAndSort();
    if (evicted.isNotEmpty) {
      await _saveAtomic();
      for (final String id in evicted) {
        await onClearRemotePositionPrefs?.call(id);
      }
      notifyListeners();
    }
  }

  List<String> _trimAndSort() {
    final List<ExternalVideoHistoryEntry> sorted = _entries.values.toList()
      ..sort(
        (ExternalVideoHistoryEntry a, ExternalVideoHistoryEntry b) =>
            b.lastWatchedAtMs.compareTo(a.lastWatchedAtMs),
      );
    if (sorted.length > _maxEntries) {
      final List<ExternalVideoHistoryEntry> kept = sorted
          .take(_maxEntries)
          .toList(growable: false);
      final List<String> evicted = sorted
          .skip(_maxEntries)
          .map((ExternalVideoHistoryEntry e) => e.id)
          .toList(growable: false);
      _entries
        ..clear()
        ..addEntries(
          kept.map(
            (ExternalVideoHistoryEntry e) =>
                MapEntry<String, ExternalVideoHistoryEntry>(e.id, e),
          ),
        );
      _sortedCache = kept;
      return evicted;
    } else {
      _sortedCache = sorted;
      return const <String>[];
    }
  }

  Future<void> _saveAtomic() async {
    try {
      await _file.parent.create(recursive: true);
      final Map<String, dynamic> payload = <String, dynamic>{
        'version': schemaVersion,
        'entries': <Map<String, dynamic>>[
          for (final ExternalVideoHistoryEntry e in _sortedCache) e.toJson(),
        ],
      };
      final File tmp = File('${_file.path}.tmp');
      await tmp.writeAsString(jsonEncode(payload), flush: true);
      try {
        await tmp.rename(_file.path);
      } on FileSystemException {
        if (await _file.exists()) {
          await _file.delete();
        }
        await tmp.rename(_file.path);
      }
    } catch (_) {
      // Best-effort persistence: in-memory state stays consistent.
    }
  }

  static ExternalVideoHistoryStore? _instance;

  /// Production singleton backed by `<supportRoot>/external_video_history.json`.
  static Future<ExternalVideoHistoryStore> instance({
    ClearExternalVideoPrefs? onClearRemotePositionPrefs,
    int? maxEntries,
  }) async {
    final ExternalVideoHistoryStore? existing = _instance;
    if (existing != null) {
      if (maxEntries != null) {
        await existing.setMaxEntries(maxEntries);
      }
      return existing;
    }
    final Directory dir = await AppPaths.supportRootDirectory();
    final ExternalVideoHistoryStore store = ExternalVideoHistoryStore(
      file: File(p.join(dir.path, fileName)),
      maxEntries: maxEntries ?? defaultMaxEntries,
      onClearRemotePositionPrefs: onClearRemotePositionPrefs,
    );
    _instance = store;
    return store;
  }

  @visibleForTesting
  static void resetInstanceForTesting() {
    _instance = null;
  }
}

/// Lazy Stremio client. No plugin or widget dependency.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

part 'src/models.dart';
part 'src/bridge.dart';

final class StremioClient {
  StremioClient({
    required StremioVault vault,
    String? libraryPath,
    this.acceptLanguage,
    this.cachePages = 6,
    this.cacheLifetime = const Duration(minutes: 2),
  }) : _vault = vault,
       _bridge = _Bridge(libraryPath) {
    if (cachePages < 0 || cachePages > 64)
      throw RangeError.range(cachePages, 0, 64);
  }

  final StremioVault _vault;
  final String? acceptLanguage;
  _Bridge _bridge;
  final int cachePages;
  final Duration cacheLifetime;
  final _cache = LinkedHashMap<String, (DateTime, Object)>();
  final _events = StreamController<StremioEvent>.broadcast();
  Stream<StremioEvent> get events => _events.stream;
  Stream<StremioEvent> watch(String operation) =>
      events.where((e) => e.operation == operation);
  List<StremioAddon> _addons = const [];
  List<StremioCatalog> _catalogs = const [];
  final _entries = <String, LibraryEntry>{};
  List<StremioAddon> get addons => _addons;
  List<StremioCatalog> get catalogs => _catalogs;
  List<LibraryEntry>? _sorted;
  List<LibraryEntry> get library => _sorted ??= List.unmodifiable(
    _entries.values.toList()
      ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs)),
  );
  Iterable<LibraryEntry> get favorites => library.where((e) => e.favorite);
  Iterable<LibraryEntry> get history =>
      library.where((e) => e.watched || e.positionMs > 0);
  Iterable<LibraryEntry> get continueWatching =>
      library.where((e) => e.continueWatching);

  String? _key;
  List<dynamic> _pending = const [];
  List<dynamic> _pendingOps = const [];
  bool get authenticated => _key != null;
  bool get pendingSync => _pending.isNotEmpty || _pendingOps.isNotEmpty;
  bool _ready = false, _closing = false;
  Future<void> _tail = Future.value();
  int _queued = 0;
  int _globalCancelGeneration = 0;
  Object? _activeReadOwner;
  Future<void>? _disposed;

  // Serialize mutations and credential writes, including restore vs logout.
  // Provider fan-out is limited to three requests inside the Rust command.
  Future<T> _schedule<T>(
    String op,
    Future<T> Function() body, {
    bool read = false,
    Object? cancelOwner,
    bool Function()? isCancelled,
  }) {
    if (_closing) return Future.error(const StremioException('closed'));
    if (_queued >= 24) return Future.error(const StremioException('busy'));
    _queued++;
    final globalGen = _globalCancelGeneration;
    final result = Completer<T>();
    _tail = _tail.then((_) async {
      String? error;
      _events.add(StremioEvent(op, loading: true));
      try {
        if (!_ready && op != 'initialize')
          throw const StremioException('closed');
        if (read &&
            (globalGen != _globalCancelGeneration ||
                (isCancelled?.call() ?? false)))
          throw const StremioException('cancelled');
        final runBridgeGen = _bridge._generation;
        _activeReadOwner = cancelOwner;
        final value = await body();
        if (read &&
            (globalGen != _globalCancelGeneration ||
                runBridgeGen != _bridge._generation))
          throw const StremioException('cancelled');
        result.complete(value);
      } catch (e) {
        error = e is StremioException ? e.code : 'malformed';
        if (error == 'expired') {
          try {
            await _reset();
          } catch (_) {
            error = 'storage';
          }
        }
        result.completeError(StremioException(error));
      } finally {
        if (cancelOwner != null && identical(_activeReadOwner, cancelOwner)) {
          _activeReadOwner = null;
        }
        _queued--;
        _events.add(StremioEvent(op, loading: false, error: error));
      }
    });
    return result.future;
  }

  void _apply(_Json data) {
    final addons = <StremioAddon>[];
    final catalogs = <StremioCatalog>[];
    for (final row in _rows(data['addons'])) {
      final a = StremioAddon._(row);
      addons.add(a);
      catalogs.addAll(
        _rows(row['catalogs']).map((m) => StremioCatalog._(a, m)),
      );
    }
    _addons = List.unmodifiable(addons);
    _catalogs = List.unmodifiable(catalogs);
    _cache.clear();
  }

  Future<void> _save() async {
    try {
      await _vault.write(
        _key == null
            ? null
            : jsonEncode({
                'key': _key,
                'pending': _pending,
                if (_pendingOps.isNotEmpty) 'pendingOps': _pendingOps,
              }),
      );
    } catch (_) {
      throw const StremioException('storage');
    }
  }

  Future<void> initialize() => _schedule('initialize', () async {
    if (_ready) return _sync();
    _Json record;
    try {
      final saved = await _vault.read();
      record = saved == null ? {} : jsonDecode(saved) as _Json;
      _key = record['key'] as String?;
      _pending = record['pending'] as List? ?? const [];
      _pendingOps = record['pendingOps'] as List? ?? const [];
    } catch (_) {
      throw const StremioException('storage');
    }
    try {
      await _bridge.start();
      final restored =
          await _bridge.invoke({
                'op': 'restore',
                'key': _key,
                'pending': _pending,
                if (_pendingOps.isNotEmpty) 'pendingOps': _pendingOps,
                if (acceptLanguage != null) 'acceptLanguage': acceptLanguage,
              })
              as _Json;
      _apply(restored);
      _mergeEntries(restored);
      _ready = true;
    } catch (_) {
      await _bridge.close();
      _bridge = _Bridge(_bridge.path);
      _key = null;
      _pending = const [];
      _pendingOps = const [];
      rethrow;
    }
    if (authenticated) await _sync();
  });

  Future<void> login(String email, String password) =>
      _schedule('login', () async {
        if (authenticated) throw const StremioException('authenticated');
        final response =
            await _bridge.invoke({
                  'op': 'login',
                  'email': email.trim(),
                  'password': password,
                })
                as _Json;
        _key = response['key'] as String;
        _pending = const [];
        _pendingOps = const [];
        _entries.clear();
        _sorted = null;
        _apply({});
        try {
          await _save();
        } catch (_) {
          await _reset();
          rethrow;
        }
        await _sync();
      });

  Future<void> _reset() async {
    _lastPush = null;
    _key = null;
    _pending = const [];
    _pendingOps = const [];
    _entries.clear();
    _sorted = null;
    _apply(await _bridge.invoke({'op': 'restore'}));
    await _save();
  }

  Future<void> logout() {
    cancel();
    return _schedule('logout', () async {
      try {
        await _bridge.invoke({'op': 'logout'});
      } finally {
        await _reset();
      }
    });
  }

  Future<void> sync() => _schedule('sync', _sync);
  Future<void> _sync() async {
    _apply(await _bridge.invoke({'op': 'addons'}));
    await _updateLibrary('sync');
  }

  Future<void> _updateLibrary(String op) async {
    final response = await _bridge.invoke({'op': op}) as _Json;
    _mergeEntries(response);
    final hadPending = pendingSync;
    _pending = response['pending'] as List? ?? const [];
    if (response.containsKey('pendingOps')) {
      _pendingOps = response['pendingOps'] as List? ?? const [];
    }
    if (authenticated && hadPending) await _save();
  }

  void _mergeEntries(_Json response) {
    if (response.containsKey('library')) _entries.clear();
    _sorted = null;
    for (final row in _rows(response['changes'] ?? response['library'])) {
      final entry = LibraryEntry._(row);
      _entries[entry.item.id] = entry;
    }
  }

  Future<void> install(String manifestUrl) => _schedule('install', () async {
    var normalized = manifestUrl.trim();
    if (normalized.toLowerCase().startsWith('stremio://')) {
      normalized = 'https://${normalized.substring(10)}';
    }
    final lower = normalized.toLowerCase();
    for (final suffix in const [
      '/#/configure/',
      '/#/configure',
      '/configure/',
      '/configure',
    ]) {
      if (lower.endsWith(suffix)) {
        normalized =
            '${normalized.substring(0, normalized.length - suffix.length)}/manifest.json';
        break;
      }
    }
    _apply(await _bridge.invoke({'op': 'install', 'url': normalized}));
  });
  Future<void> uninstall(StremioAddon addon) =>
      _schedule('uninstall', () async {
        _apply(await _bridge.invoke({'op': 'uninstall', ...addon._ref}));
      });
  Future<void> reorderAddons(List<int> order) {
    if (_addons.isEmpty) {
      return Future.error(const StremioException('invalid'));
    }
    final revision = _addons.first._revision;
    return _schedule('reorder', () async {
      _apply(
        await _bridge.invoke({
          'op': 'reorder',
          'revision': revision,
          'order': order,
        }),
      );
    });
  }

  Future<void> setDisabledAddons(Set<String> keys) =>
      _schedule('disabled_addons', () async {
        _apply(
          await _bridge.invoke({
            'op': 'set_disabled_addons',
            'keys': keys.toList(growable: false),
          }),
        );
      });

  Future<T> _read<T extends Object>(
    String op,
    _Json fields,
    T Function(dynamic) decode, {
    bool cache = false,
    Object? cancelOwner,
    bool Function()? isCancelled,
  }) => _schedule(
    op,
    () async {
      final key = jsonEncode([op, fields]);
      final hit = _cache.remove(key);
      if (hit != null && hit.$1.isAfter(DateTime.now())) {
        _cache[key] = hit;
        return hit.$2 as T;
      }
      final value = decode(
        await _bridge.invoke({
          'op': op,
          ...fields,
          'generation': _bridge._generation,
        }),
      );
      if (cache && cachePages > 0) {
        if (_cache.length >= cachePages) _cache.remove(_cache.keys.first);
        _cache[key] = (DateTime.now().add(cacheLifetime), value);
      }
      return value;
    },
    read: true,
    cancelOwner: cancelOwner,
    isCancelled: isCancelled,
  );

  List<MediaItem> _media(dynamic rows) =>
      List.unmodifiable(_rows(rows).map(MediaItem.fromJson));
  Future<List<MediaItem>> browse(
    StremioCatalog catalog, {
    String? search,
    String? genre,
    int skip = 0,
    Map<String, String> filters = const {},
  }) {
    if (skip < 0) {
      return Future.error(const StremioException('filter'));
    }
    return _read(
      'browse',
      {
        ...catalog._addon._ref,
        'type': catalog.type,
        'id': catalog.id,
        if (search != null) 'search': search,
        if (genre != null) 'genre': genre,
        if (skip > 0) 'skip': '$skip',
        if (filters.isNotEmpty) 'filters': filters,
      },
      _media,
      cache: true,
    );
  }

  Future<void> _abortJob(int jobId) async {
    if (_closing || !_ready) return;
    try {
      await _schedule(
        'abort_job',
        () => _bridge.invoke({'op': 'abort_job', 'job': jobId}),
      );
    } on Object {
      // Best-effort cleanup when a stream consumer cancels.
    }
  }

  void _cancelStream(Object owner, int? jobId) {
    if (identical(_activeReadOwner, owner)) {
      _bridge.cancel();
    }
    if (jobId != null && jobId > 0) unawaited(_abortJob(jobId));
  }

  Stream<StremioShelfEvent> watchShelves(
    List<({StremioCatalog catalog, String? genre})> requests,
  ) {
    if (requests.isEmpty) return const Stream<StremioShelfEvent>.empty();
    late final StreamController<StremioShelfEvent> controller;
    final owner = Object();
    var cancelled = false;
    var finished = false;
    int? activeJobId;
    controller = StreamController<StremioShelfEvent>(
      onListen: () {
        unawaited(() async {
          try {
            final revision = requests.first.catalog._addon._revision;
            final start = await _read(
              'shelves_start',
              {
                'revision': revision,
                'requests': [
                  for (var i = 0; i < requests.length; i++)
                    {
                      'slot': i,
                      ...requests[i].catalog._addon._ref,
                      'type': requests[i].catalog.type,
                      'id': requests[i].catalog.id,
                      if (requests[i].genre != null) 'genre': requests[i].genre,
                    },
                ],
              },
              (v) => v as _Json,
              cancelOwner: owner,
              isCancelled: () => cancelled,
            );
            final jobId = (start['job'] as num?)?.toInt() ?? 0;
            activeJobId = jobId;
            if (cancelled || controller.isClosed || jobId == 0) {
              if (cancelled && jobId > 0) unawaited(_abortJob(jobId));
              return;
            }
            while (!cancelled && !controller.isClosed) {
              final next = await _read(
                'shelves_next',
                {'job': jobId},
                (v) => v as _Json,
                cancelOwner: owner,
                isCancelled: () => cancelled,
              );
              if (cancelled || controller.isClosed || next['done'] == true) {
                break;
              }
              controller.add(
                StremioShelfEvent(
                  slot: (next['slot'] as num).toInt(),
                  items: _media(next['items']),
                  error: next['error']?.toString(),
                ),
              );
            }
          } catch (e, st) {
            if (!cancelled && !controller.isClosed) {
              controller.addError(e, st);
            }
          } finally {
            finished = true;
            if (!controller.isClosed) await controller.close();
          }
        }());
      },
      onCancel: () {
        cancelled = true;
        if (!finished) {
          _cancelStream(owner, activeJobId);
        }
      },
    );
    return controller.stream;
  }

  Future<List<MediaItem>> search(String query) =>
      _read('search', {'search': query.trim()}, _media, cache: true);

  Stream<StremioSearchUpdate> watchSearch(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return Stream.value(
        const StremioSearchUpdate(
          items: [],
          completed: 0,
          total: 0,
          done: true,
        ),
      );
    }
    late final StreamController<StremioSearchUpdate> controller;
    final owner = Object();
    var cancelled = false;
    var finished = false;
    int? activeJobId;
    controller = StreamController<StremioSearchUpdate>(
      onListen: () {
        unawaited(() async {
          try {
            final start = await _read(
              'search_start',
              {'search': trimmed},
              (v) => v as _Json,
              cancelOwner: owner,
              isCancelled: () => cancelled,
            );
            final jobId = (start['job'] as num?)?.toInt() ?? 0;
            final total = (start['total'] as num?)?.toInt() ?? 0;
            activeJobId = jobId;
            if (cancelled || controller.isClosed) {
              if (jobId > 0) unawaited(_abortJob(jobId));
              return;
            }
            if (jobId == 0) {
              controller.add(
                StremioSearchUpdate(
                  items: const [],
                  completed: 0,
                  total: total,
                  done: true,
                ),
              );
              return;
            }
            controller.add(
              StremioSearchUpdate(
                items: const [],
                completed: 0,
                total: total,
                done: false,
              ),
            );
            final seen = <String>{};
            final accumulated = <MediaItem>[];
            var completed = 0;
            while (!cancelled && !controller.isClosed) {
              final next = await _read(
                'search_next',
                {'job': jobId},
                (v) => v as _Json,
                cancelOwner: owner,
                isCancelled: () => cancelled,
              );
              if (cancelled || controller.isClosed) break;
              if (next['done'] == true) {
                controller.add(
                  StremioSearchUpdate(
                    items: List.unmodifiable(accumulated),
                    completed: completed,
                    total: total,
                    done: true,
                  ),
                );
                break;
              }
              completed++;
              for (final item in _media(next['items'])) {
                if (item.id.isNotEmpty && seen.add(item.id)) {
                  accumulated.add(item);
                }
              }
              controller.add(
                StremioSearchUpdate(
                  items: List.unmodifiable(accumulated),
                  completed: completed,
                  total: total,
                  done: false,
                ),
              );
            }
          } catch (e, st) {
            if (!cancelled && !controller.isClosed) {
              controller.addError(e, st);
            }
          } finally {
            finished = true;
            if (!controller.isClosed) await controller.close();
          }
        }());
      },
      onCancel: () {
        cancelled = true;
        if (!finished) {
          _cancelStream(owner, activeJobId);
        }
      },
    );
    return controller.stream;
  }

  Future<MediaItem> details(MediaItem item) => _read(
    'meta',
    {
      'type': item.type,
      'id': item.id,
      if (item.originAddonId != null) 'originAddonId': item.originAddonId,
    },
    (v) => MediaItem.fromJson(v as _Json),
    cache: true,
  );

  Stream<StremioStreamResult> watchStreams(String type, String videoId) {
    late final StreamController<StremioStreamResult> controller;
    final owner = Object();
    var cancelled = false;
    var finished = false;
    int? activeJobId;
    controller = StreamController<StremioStreamResult>(
      onListen: () {
        unawaited(() async {
          try {
            final start = await _read(
              'streams_start',
              {'type': type, 'id': videoId},
              (v) => v as _Json,
              cancelOwner: owner,
              isCancelled: () => cancelled,
            );
            final jobId = (start['job'] as num?)?.toInt() ?? 0;
            activeJobId = jobId;
            if (cancelled || controller.isClosed) {
              if (jobId > 0) unawaited(_abortJob(jobId));
              return;
            }
            final providers = List<StremioProviderStatus>.from(
              _rows(start['providers']).map(StremioProviderStatus._),
            );
            final streams = <StremioStream>[];
            if (jobId == 0) {
              controller.add(
                StremioStreamResult(
                  streams: const [],
                  providers: List.unmodifiable(providers),
                  done: true,
                ),
              );
              return;
            }
            controller.add(
              StremioStreamResult(
                streams: const [],
                providers: List.unmodifiable(providers),
                done: false,
              ),
            );
            while (!cancelled && !controller.isClosed) {
              final next = await _read(
                'streams_next',
                {'job': jobId},
                (v) => v as _Json,
                cancelOwner: owner,
                isCancelled: () => cancelled,
              );
              if (cancelled || controller.isClosed) break;
              if (next['done'] == true) {
                for (var i = 0; i < providers.length; i++) {
                  if (providers[i].status == 'loading') {
                    providers[i] = StremioProviderStatus(
                      id: providers[i].id,
                      name: providers[i].name,
                      status: 'timeout',
                      count: 0,
                      error: 'timeout',
                      index: providers[i].index,
                    );
                  }
                }
                controller.add(
                  StremioStreamResult(
                    streams: List.unmodifiable(streams),
                    providers: List.unmodifiable(providers),
                    done: true,
                  ),
                );
                break;
              }
              final provJson = next['provider'] as _Json?;
              if (provJson != null) {
                final updated = StremioProviderStatus._(provJson);
                final pos = updated.index != null
                    ? providers.indexWhere((p) => p.index == updated.index)
                    : providers.indexWhere(
                        (p) => p.id == updated.id && p.status == 'loading',
                      );
                if (pos >= 0) {
                  providers[pos] = updated;
                } else {
                  providers.add(updated);
                }
              }
              streams.addAll(
                _rows(next['streams']).map(StremioStream.fromJson),
              );
              controller.add(
                StremioStreamResult(
                  streams: List.unmodifiable(streams),
                  providers: List.unmodifiable(providers),
                  done: false,
                ),
              );
            }
          } catch (e, st) {
            if (!cancelled && !controller.isClosed) {
              controller.addError(e, st);
            }
          } finally {
            finished = true;
            if (!controller.isClosed) await controller.close();
          }
        }());
      },
      onCancel: () {
        cancelled = true;
        if (!finished) {
          _cancelStream(owner, activeJobId);
        }
      },
    );
    return controller.stream;
  }

  Future<StremioStreamResult> resolveStreams(String type, String videoId) =>
      _read('streams', {'type': type, 'id': videoId}, (v) {
        if (v is List) {
          return StremioStreamResult(
            streams: List<StremioStream>.unmodifiable(
              _rows(v).map(StremioStream.fromJson),
            ),
            providers: const [],
          );
        }
        final map = v as _Json;
        return StremioStreamResult(
          streams: List<StremioStream>.unmodifiable(
            _rows(map['streams']).map(StremioStream.fromJson),
          ),
          providers: List<StremioProviderStatus>.unmodifiable(
            _rows(map['providers']).map(StremioProviderStatus._),
          ),
        );
      });
  Future<List<StremioStream>> streams(String type, String videoId) async =>
      (await resolveStreams(type, videoId)).streams;
  _Json _subtitleFields(
    String type,
    String videoId, {
    String? imdbId,
    int? season,
    int? episode,
    String? canonicalId,
    Map<String, Object?> extra = const {},
  }) => {
    'type': type,
    'id': videoId,
    if (imdbId != null && imdbId.trim().isNotEmpty) 'imdbId': imdbId.trim(),
    if (season != null && season >= 0) 'season': season,
    if (episode != null && episode > 0) 'episode': episode,
    if (canonicalId != null && canonicalId.trim().isNotEmpty)
      'canonicalId': canonicalId.trim(),
    if (extra.isNotEmpty) 'extra': extra,
  };

  Stream<StremioSubtitleResult> watchSubtitles(
    String type,
    String videoId, {
    String? imdbId,
    int? season,
    int? episode,
    String? canonicalId,
    Map<String, Object?> extra = const {},
  }) {
    late final StreamController<StremioSubtitleResult> controller;
    final owner = Object();
    var cancelled = false;
    var finished = false;
    int? activeJobId;
    controller = StreamController<StremioSubtitleResult>(
      onListen: () {
        unawaited(() async {
          try {
            final start = await _read(
              'subtitles_start',
              _subtitleFields(
                type,
                videoId,
                imdbId: imdbId,
                season: season,
                episode: episode,
                canonicalId: canonicalId,
                extra: extra,
              ),
              (v) => v as _Json,
              cancelOwner: owner,
              isCancelled: () => cancelled,
            );
            final jobId = (start['job'] as num?)?.toInt() ?? 0;
            activeJobId = jobId;
            if (cancelled || controller.isClosed) {
              if (jobId > 0) unawaited(_abortJob(jobId));
              return;
            }
            final providers = List<StremioProviderStatus>.from(
              _rows(start['providers']).map(StremioProviderStatus._),
            );
            final subtitles = <StremioSubtitle>[];
            if (jobId == 0) {
              controller.add(
                StremioSubtitleResult(
                  subtitles: const [],
                  providers: List.unmodifiable(providers),
                  done: true,
                ),
              );
              return;
            }
            controller.add(
              StremioSubtitleResult(
                subtitles: const [],
                providers: List.unmodifiable(providers),
                done: false,
              ),
            );
            while (!cancelled && !controller.isClosed) {
              final next = await _read(
                'subtitles_next',
                {'job': jobId},
                (v) => v as _Json,
                cancelOwner: owner,
                isCancelled: () => cancelled,
              );
              if (cancelled || controller.isClosed) break;
              if (next['done'] == true) {
                for (var i = 0; i < providers.length; i++) {
                  if (providers[i].status == 'loading') {
                    providers[i] = StremioProviderStatus(
                      id: providers[i].id,
                      name: providers[i].name,
                      status: 'timeout',
                      count: 0,
                      error: 'timeout',
                      index: providers[i].index,
                    );
                  }
                }
                controller.add(
                  StremioSubtitleResult(
                    subtitles: List.unmodifiable(subtitles),
                    providers: List.unmodifiable(providers),
                    done: true,
                  ),
                );
                break;
              }
              final provJson = next['provider'] as _Json?;
              if (provJson != null) {
                final updated = StremioProviderStatus._(provJson);
                final pos = updated.index != null
                    ? providers.indexWhere((p) => p.index == updated.index)
                    : providers.indexWhere(
                        (p) => p.id == updated.id && p.status == 'loading',
                      );
                if (pos >= 0) {
                  providers[pos] = updated;
                } else {
                  providers.add(updated);
                }
              }
              subtitles.addAll(
                _rows(
                  next['subtitles'],
                ).map(StremioSubtitle._).where((sub) => sub.url.isNotEmpty),
              );
              controller.add(
                StremioSubtitleResult(
                  subtitles: List.unmodifiable(subtitles),
                  providers: List.unmodifiable(providers),
                  done: false,
                ),
              );
            }
          } catch (e, st) {
            if (!cancelled && !controller.isClosed) {
              controller.addError(e, st);
            }
          } finally {
            finished = true;
            if (!controller.isClosed) await controller.close();
          }
        }());
      },
      onCancel: () {
        cancelled = true;
        if (!finished) {
          _cancelStream(owner, activeJobId);
        }
      },
    );
    return controller.stream;
  }

  Future<StremioSubtitleResult> resolveSubtitles(
    String type,
    String videoId, {
    String? imdbId,
    int? season,
    int? episode,
    String? canonicalId,
    Map<String, Object?> extra = const {},
  }) => _read(
    'subtitles',
    _subtitleFields(
      type,
      videoId,
      imdbId: imdbId,
      season: season,
      episode: episode,
      canonicalId: canonicalId,
      extra: extra,
    ),
    (v) {
      if (v is List) {
        return StremioSubtitleResult(
          subtitles: List<StremioSubtitle>.unmodifiable(
            _rows(v).map(StremioSubtitle._).where((sub) => sub.url.isNotEmpty),
          ),
          providers: const [],
        );
      }
      final map = v as _Json;
      return StremioSubtitleResult(
        subtitles: List<StremioSubtitle>.unmodifiable(
          _rows(
            map['subtitles'],
          ).map(StremioSubtitle._).where((sub) => sub.url.isNotEmpty),
        ),
        providers: List<StremioProviderStatus>.unmodifiable(
          _rows(map['providers']).map(StremioProviderStatus._),
        ),
      );
    },
  );

  Future<List<StremioSubtitle>> subtitles(
    String type,
    String videoId, {
    String? imdbId,
    int? season,
    int? episode,
    String? canonicalId,
    Map<String, Object?> extra = const {},
  }) async => (await resolveSubtitles(
    type,
    videoId,
    imdbId: imdbId,
    season: season,
    episode: episode,
    canonicalId: canonicalId,
    extra: extra,
  )).subtitles;

  Future<Set<String>> watchedVideoIds(MediaItem item) =>
      _schedule('watched_videos', () async {
        final response =
            await _bridge.invoke({
                  'op': 'watched_videos',
                  'id': item.id,
                  'videos': [for (final v in item.videos) v._summaryJson],
                })
                as _Json;
        return Set<String>.unmodifiable(
          (response['watched'] as List? ?? const []).whereType<String>(),
        );
      }, read: true);

  Future<Set<String>> markWatched(
    MediaItem item, {
    String? videoId,
    required bool watched,
  }) => _schedule('mark_watched', () async {
    final response =
        await _bridge.invoke({
              'op': 'mark_watched',
              'item': item._preview,
              if (videoId != null && videoId.isNotEmpty) 'video': videoId,
              'watched': watched,
              if (item.videos.isNotEmpty)
                'videos': [for (final v in item.videos) v._summaryJson],
            })
            as _Json;
    _sorted = null;
    _entries[item.id] = LibraryEntry._(response['entry'] as _Json);
    _pending = response['pending'] as List? ?? const [];
    _pendingOps = response['pendingOps'] as List? ?? const [];
    final watchedSet = Set<String>.unmodifiable(
      (response['watchedVideos'] as List? ?? const []).whereType<String>(),
    );
    if (pendingSync) await _save();
    if (_pending.isNotEmpty) {
      _lastPush = DateTime.now();
      await _updateLibrary('flush');
    }
    return watchedSet;
  });

  Future<Set<String>> markWatchedBatch(
    MediaItem item, {
    required List<String> videoIds,
    required bool watched,
  }) => _schedule('mark_watched', () async {
    final response =
        await _bridge.invoke({
              'op': 'mark_watched',
              'item': item._preview,
              'videoIds': videoIds,
              'watched': watched,
              if (item.videos.isNotEmpty)
                'videos': [for (final v in item.videos) v._summaryJson],
            })
            as _Json;
    _sorted = null;
    _entries[item.id] = LibraryEntry._(response['entry'] as _Json);
    _pending = response['pending'] as List? ?? const [];
    _pendingOps = response['pendingOps'] as List? ?? const [];
    final watchedSet = Set<String>.unmodifiable(
      (response['watchedVideos'] as List? ?? const []).whereType<String>(),
    );
    if (pendingSync) await _save();
    if (_pending.isNotEmpty) {
      _lastPush = DateTime.now();
      await _updateLibrary('flush');
    }
    return watchedSet;
  });

  Future<void> favorite(MediaItem item, bool enabled) =>
      _change(item, {'favorite': enabled}, true);
  Future<void> progress(
    MediaItem item,
    String videoId,
    int positionMs,
    int durationMs, {
    bool flush = false,
  }) => _change(item, {
    'video': videoId,
    'position': positionMs,
    'duration': durationMs,
    if (item.videos.isNotEmpty)
      'videos': [for (final v in item.videos) v._summaryJson],
  }, flush);
  DateTime? _lastPush;
  Future<void> _change(MediaItem item, _Json fields, bool flush) => _schedule(
    fields.containsKey('favorite') ? 'favorite' : 'progress',
    () async {
      final isFavorite = fields.containsKey('favorite');
      final old = _entries[item.id];
      final same =
          !isFavorite &&
          old != null &&
          old.videoId == fields['video'] &&
          old.positionMs == fields['position'] &&
          old.durationMs == fields['duration'];
      if (!same) {
        final response =
            await _bridge.invoke({
                  'op': 'change',
                  'item': item._preview,
                  ...fields,
                })
                as _Json;
        _sorted = null;
        _entries[item.id] = LibraryEntry._(response['entry'] as _Json);
        _pending = response['pending'] as List? ?? const [];
        if (response.containsKey('pendingOps')) {
          _pendingOps = response['pendingOps'] as List? ?? const [];
        }
      }
      // A storage failure leaves the in-memory change dirty. A retry with the
      // same position still has to persist the record before any network write.
      if (pendingSync) await _save();
      if (_pending.isNotEmpty &&
          (flush ||
              _lastPush == null ||
              DateTime.now().difference(_lastPush!) >=
                  const Duration(seconds: 30))) {
        _lastPush = DateTime.now();
        await _updateLibrary('flush');
      }
    },
  );

  void cancel() {
    _globalCancelGeneration++;
    _bridge.cancel();
  }

  Future<void> dispose() => _disposed ??= _close();
  Future<void> _close() async {
    _closing = true;
    cancel();
    await _tail;
    await _bridge.close();
    _lastPush = null;
    _key = null;
    _pending = const [];
    _pendingOps = const [];
    _entries.clear();
    _sorted = null;
    _apply({});
    await _events.close();
  }
}

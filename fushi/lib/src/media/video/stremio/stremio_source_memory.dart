/// Remembers which addon (and roughly which stream) the user watched, so the
/// next "Watch" can keep it without a trip through the whole picker.
///
/// Inspired by Harbor's season lock and auto-candidate logic: the memory is
/// keyed per season (`<meta id>|s<season>`), per title (`<meta id>|all`) and
/// globally (the last addon used for anything). A lookup prefers the season,
/// then the title, then the global entry.
///
/// **Only non-secret metadata is stored**: the addon id and name, the stream's
/// `bingeGroup` hint and its resolution badge, and a timestamp. Never a stream
/// URL, magnet, header or token, so it is safe in the preferences table.
///
/// The memory is bounded (at most [kStremioSourceMemoryMaxEntries] title / season
/// entries, least recently recorded dropped first) and entries expire after
/// [kStremioSourceMemoryTtl]. Storage and the clock are injected for tests.
///
/// [matchRememberedStream] and [isRememberedAddonPending] are the pure
/// decisions behind the picker's auto-pick.
library;

import 'dart:collection';
import 'dart:convert';

import 'package:fushi/src/media/video/stremio/stremio_stream_resolver.dart';
import 'package:fushi/src/media/video/stremio/stremio_subtitle_tracks.dart'
    show normalizeSubtitleLanguageCode;
import 'package:fushi/src/media/video/stremio/stremio_prefs.dart'
    show StremioPrefReader, StremioPrefWriter;
import 'package:fushi_core/fushi_core.dart' show FushiDatabase;
import 'package:fushi_stremio/fushi_stremio.dart';

const String kStremioSourceMemoryKey = 'stremio.source_memory.v1';

/// Key of the "last addon used for anything" entry.
const String kStremioLastProviderKey = '__last_provider__';

const int kStremioSourceMemoryMaxEntries = 200;
const Duration kStremioSourceMemoryTtl = Duration(days: 120);

/// The resolution badges worth matching on (what `classifyStremioStream` emits).
const List<String> kStremioResolutionBadges = <String>[
  '4K',
  '1440p',
  '1080p',
  '720p',
  '480p',
];

const int _kMaxIdLength = 200;
const int _kMaxNameLength = 60;
const int _kMaxBingeGroupLength = 200;
const int _kMaxKeyLength = 400;

/// The first resolution badge of [badges] (`4K`, `1440p`, ...), or null. Quality
/// badges are followed by tags such as `DV` or `HTTPS`, so the first badge is
/// not necessarily a resolution.
String? stremioResolutionBadge(Iterable<String> badges) {
  for (final String badge in badges) {
    if (kStremioResolutionBadges.contains(badge)) return badge;
  }
  return null;
}

/// What is remembered about a source. Metadata only.
final class StremioRememberedSource {
  const StremioRememberedSource({
    required this.addonId,
    required this.addonName,
    required this.savedAtMs,
    this.bingeGroup,
    this.resolution,
  });

  /// The addon's manifest id (may be empty when the addon did not say).
  final String addonId;

  /// A display-safe addon name.
  final String addonName;

  /// The stream's `behaviorHints.bingeGroup`, when it had one.
  final String? bingeGroup;

  /// A resolution badge from [kStremioResolutionBadges], when known.
  final String? resolution;

  final int savedAtMs;

  Map<String, Object?> toJson() => <String, Object?>{
    'a': addonId,
    'n': addonName,
    if (bingeGroup != null) 'b': bingeGroup,
    if (resolution != null) 'r': resolution,
    't': savedAtMs,
  };

  /// Reads a stored entry; null for anything malformed. Every text field is
  /// re-sanitized, and anything URL-shaped is dropped.
  static StremioRememberedSource? fromJson(Object? json) {
    if (json is! Map) return null;
    final String id = _cleanText(json['a'], _kMaxIdLength) ?? '';
    final String name = _cleanText(json['n'], _kMaxNameLength) ?? '';
    final Object? savedAt = json['t'];
    if (savedAt is! int || savedAt <= 0) return null;
    if (id.isEmpty && name.isEmpty) return null;
    final Object? res = json['r'];
    return StremioRememberedSource(
      addonId: id,
      addonName: name,
      bingeGroup: _cleanText(json['b'], _kMaxBingeGroupLength),
      resolution: res is String && kStremioResolutionBadges.contains(res)
          ? res
          : null,
      savedAtMs: savedAt,
    );
  }
}

/// [value] as bounded single-line text, or null when empty or URL-shaped.
String? _cleanText(Object? value, int maxLength) {
  if (value is! String) return null;
  final String text = value
      .replaceAll(RegExp(r'[\u0000-\u001f\u007f]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (text.isEmpty || text.contains('://')) return null;
  return text.length <= maxLength ? text : text.substring(0, maxLength);
}

/// The season key of [metaId].
String stremioSeasonMemoryKey(String metaId, int season) => '$metaId|s$season';

/// The whole-title key of [metaId].
String stremioTitleMemoryKey(String metaId) => '$metaId|all';

/// The persisted bounded memory of the sources the user watched.
class StremioSourceMemory {
  StremioSourceMemory({
    required StremioPrefReader read,
    required StremioPrefWriter write,
    DateTime Function()? now,
  }) : _read = read,
       _write = write,
       _now = now ?? DateTime.now;

  /// The memory on top of the app database.
  factory StremioSourceMemory.forDatabase(FushiDatabase database) =>
      StremioSourceMemory(read: database.getPref, write: database.setPref);

  final StremioPrefReader _read;
  final StremioPrefWriter _write;
  final DateTime Function() _now;

  /// Title and season entries, least recently recorded first.
  final LinkedHashMap<String, StremioRememberedSource> _entries =
      LinkedHashMap<String, StremioRememberedSource>();

  /// Title and season remembered audio languages (`canonical -> timestamp`).
  final LinkedHashMap<String, ({String lang, int savedAtMs})> _audioLangs =
      LinkedHashMap<String, ({String lang, int savedAtMs})>();
  StremioRememberedSource? _global;
  Future<void> _tail = Future<void>.value();

  /// Number of title / season entries (not counting the global one).
  int get length => _entries.length;

  bool get isEmpty =>
      _entries.isEmpty && _audioLangs.isEmpty && _global == null;

  bool _expired(StremioRememberedSource source) =>
      _now().millisecondsSinceEpoch - source.savedAtMs >
      kStremioSourceMemoryTtl.inMilliseconds;

  bool _expiredAt(int savedAtMs) =>
      _now().millisecondsSinceEpoch - savedAtMs >
      kStremioSourceMemoryTtl.inMilliseconds;

  /// Reads the stored memory, dropping expired and malformed entries and
  /// keeping the newest [kStremioSourceMemoryMaxEntries].
  Future<void> load() async {
    String? raw;
    try {
      raw = await _read(kStremioSourceMemoryKey);
    } on Object {
      raw = null;
    }
    _entries.clear();
    _audioLangs.clear();
    _global = null;
    if (raw == null || raw.isEmpty) return;
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return;
    }
    if (decoded is! Map) return;
    final StremioRememberedSource? global = StremioRememberedSource.fromJson(
      decoded['global'],
    );
    if (global != null && !_expired(global)) _global = global;
    final Object? list = decoded['entries'];
    if (list is List) {
      for (final Object? row in list) {
        if (row is! Map) continue;
        final Object? key = row['k'];
        if (key is! String || key.isEmpty || key.length > _kMaxKeyLength) {
          continue;
        }
        if (key == kStremioLastProviderKey || key.contains('://')) continue;
        final StremioRememberedSource? source =
            StremioRememberedSource.fromJson(row);
        if (source == null || _expired(source)) continue;
        _entries.remove(key);
        _entries[key] = source;
      }
    }
    final Object? audioList = decoded['audioLangs'];
    if (audioList is Map) {
      for (final MapEntry<Object?, Object?> entry in audioList.entries) {
        final Object? key = entry.key;
        final Object? value = entry.value;
        if (key is! String || key.isEmpty || key.length > _kMaxKeyLength) {
          continue;
        }
        if (key.contains('://') || value is! Map) continue;
        final String? lang = normalizeSubtitleLanguageCode(
          value['l']?.toString(),
        );
        final Object? savedAt = value['t'];
        if (lang == null || savedAt is! int || savedAt <= 0) continue;
        if (_expiredAt(savedAt)) continue;
        _audioLangs[key] = (lang: lang, savedAtMs: savedAt);
      }
    }
    _trim();
  }

  /// What to keep for [metaId] (and [season], for a series): the season entry,
  /// else the title entry, else the last addon used for anything. Null when
  /// nothing (unexpired) is remembered.
  StremioRememberedSource? lookup(String metaId, {int? season}) {
    StremioRememberedSource? live(StremioRememberedSource? source) =>
        source == null || _expired(source) ? null : source;
    final String id = metaId.trim();
    if (id.isNotEmpty) {
      if (season != null) {
        final StremioRememberedSource? perSeason = live(
          _entries[stremioSeasonMemoryKey(id, season)],
        );
        if (perSeason != null) return perSeason;
      }
      final StremioRememberedSource? perTitle = live(
        _entries[stremioTitleMemoryKey(id)],
      );
      if (perTitle != null) return perTitle;
    }
    return live(_global);
  }

  /// Remembers [chosen] for [metaId] (and its [season]) and as the last addon
  /// used. Only a direct stream is remembered: it is the only kind that plays.
  /// A series records its season entry and its title entry, so a new season of
  /// the same show starts from the same addon.
  Future<void> record(
    String metaId,
    StremioClassifiedStream chosen, {
    int? season,
  }) {
    if (chosen.kind != StremioStreamKind.direct) return Future<void>.value();
    final String id = metaId.trim();
    final StremioStream stream = chosen.stream;
    final String addonId = _cleanText(stream.addonId, _kMaxIdLength) ?? '';
    final String? rawName = stream.addonName ?? chosen.providerLabel;
    final String addonName = rawName == null || rawName.trim().isEmpty
        ? ''
        : (_cleanText(safeStremioProviderName(rawName), _kMaxNameLength) ?? '');
    if (addonId.isEmpty && addonName.isEmpty) return Future<void>.value();
    final StremioRememberedSource source = StremioRememberedSource(
      addonId: addonId,
      addonName: addonName,
      bingeGroup: _cleanText(stream.bingeGroup, _kMaxBingeGroupLength),
      resolution: stremioResolutionBadge(chosen.badges),
      savedAtMs: _now().millisecondsSinceEpoch,
    );
    if (id.isNotEmpty &&
        id.length <= _kMaxKeyLength - 16 &&
        !id.contains('://')) {
      if (season != null) _put(stremioSeasonMemoryKey(id, season), source);
      _put(stremioTitleMemoryKey(id), source);
    }
    _global = source;
    _trim();
    return _persist();
  }

  /// Returns the remembered canonical audio language for [metaId] (season
  /// entry first, then title entry), or `null` when absent or expired.
  String? lookupAudioLanguage(String metaId, {int? season}) {
    final String id = metaId.trim();
    if (id.isEmpty) return null;
    if (season != null) {
      final ({String lang, int savedAtMs})? perSeason =
          _audioLangs[stremioSeasonMemoryKey(id, season)];
      if (perSeason != null && !_expiredAt(perSeason.savedAtMs)) {
        return perSeason.lang;
      }
    }
    final ({String lang, int savedAtMs})? perTitle =
        _audioLangs[stremioTitleMemoryKey(id)];
    if (perTitle != null && !_expiredAt(perTitle.savedAtMs)) {
      return perTitle.lang;
    }
    return null;
  }

  /// Remembers a user-chosen audio language for [metaId] (and [season]).
  /// Refuses unknown / `und` / empty values so they never poison future
  /// episodes.
  Future<void> recordAudioLanguage(
    String metaId,
    String? rawLanguage, {
    int? season,
  }) {
    final String? lang = normalizeSubtitleLanguageCode(rawLanguage);
    final String id = metaId.trim();
    if (lang == null ||
        id.isEmpty ||
        id.length > _kMaxKeyLength - 16 ||
        id.contains('://')) {
      return Future<void>.value();
    }
    final ({String lang, int savedAtMs}) record = (
      lang: lang,
      savedAtMs: _now().millisecondsSinceEpoch,
    );
    if (season != null) {
      final String seasonKey = stremioSeasonMemoryKey(id, season);
      _audioLangs.remove(seasonKey);
      _audioLangs[seasonKey] = record;
    }
    final String titleKey = stremioTitleMemoryKey(id);
    _audioLangs.remove(titleKey);
    _audioLangs[titleKey] = record;
    _trim();
    return _persist();
  }

  /// Forgets everything and stores the empty memory.
  Future<void> clear() {
    _entries.clear();
    _audioLangs.clear();
    _global = null;
    return _persist();
  }

  void _put(String key, StremioRememberedSource source) {
    _entries.remove(key);
    _entries[key] = source;
  }

  void _trim() {
    while (_entries.length > kStremioSourceMemoryMaxEntries) {
      _entries.remove(_entries.keys.first);
    }
    while (_audioLangs.length > kStremioSourceMemoryMaxEntries) {
      _audioLangs.remove(_audioLangs.keys.first);
    }
  }

  Future<void> _persist() {
    final String encoded = jsonEncode(<String, Object?>{
      'v': 1,
      'global': _global?.toJson(),
      'entries': <Object?>[
        for (final MapEntry<String, StremioRememberedSource> e
            in _entries.entries)
          <String, Object?>{'k': e.key, ...e.value.toJson()},
      ],
      if (_audioLangs.isNotEmpty)
        'audioLangs': <String, Object?>{
          for (final MapEntry<String, ({String lang, int savedAtMs})> e
              in _audioLangs.entries)
            e.key: <String, Object?>{'l': e.value.lang, 't': e.value.savedAtMs},
        },
    });
    final Future<void> write = _tail.then((_) async {
      try {
        await _write(kStremioSourceMemoryKey, encoded);
      } on Object {
        // The in-memory state stands; the next record writes it again.
      }
    });
    _tail = write;
    return write;
  }
}

bool _sameAddon(StremioRememberedSource remembered, StremioStream stream) {
  final String streamId = (stream.addonId ?? '').trim();
  if (remembered.addonId.isNotEmpty && streamId.isNotEmpty) {
    return remembered.addonId == streamId;
  }
  // No id on one side: fall back to the (sanitized) name.
  final String? streamName = stream.addonName;
  if (remembered.addonName.isEmpty ||
      streamName == null ||
      streamName.trim().isEmpty) {
    return false;
  }
  return safeStremioProviderName(streamName).toLowerCase() ==
      remembered.addonName.toLowerCase();
}

/// The stream of [classified] that best continues what [remembered] describes,
/// or null. Only direct streams are considered (they are the ones that play),
/// in this order:
///
/// 1. a stream with the same non-empty `bingeGroup` (the addon's own "same
///    release" marker, whichever addon serves it);
/// 2. a stream of the same addon with the same resolution badge;
/// 3. the first stream of the same addon.
StremioClassifiedStream? matchRememberedStream(
  List<StremioClassifiedStream> classified,
  StremioRememberedSource remembered,
) {
  final List<StremioClassifiedStream> direct = <StremioClassifiedStream>[
    for (final StremioClassifiedStream c in classified)
      if (c.kind == StremioStreamKind.direct) c,
  ];
  if (direct.isEmpty) return null;
  final String group = (remembered.bingeGroup ?? '').trim();
  if (group.isNotEmpty) {
    for (final StremioClassifiedStream c in direct) {
      if ((c.stream.bingeGroup ?? '').trim() == group) return c;
    }
  }
  final String? resolution = remembered.resolution;
  if (resolution != null) {
    for (final StremioClassifiedStream c in direct) {
      if (_sameAddon(remembered, c.stream) && c.badges.contains(resolution)) {
        return c;
      }
    }
  }
  for (final StremioClassifiedStream c in direct) {
    if (_sameAddon(remembered, c.stream)) return c;
  }
  return null;
}

/// Whether the remembered addon may still answer: the request is not [done] and
/// the provider that is the remembered addon is still `loading`. While this is
/// true the picker keeps waiting; once it is false and nothing matched, it
/// shows the full list.
bool isRememberedAddonPending(
  StremioRememberedSource remembered,
  List<StremioProviderStatus> providers,
  bool done,
) {
  if (done) return false;
  for (final StremioProviderStatus provider in providers) {
    if (provider.status != 'loading') continue;
    if (remembered.addonId.isNotEmpty) {
      if (provider.id == remembered.addonId) return true;
    } else if (remembered.addonName.isNotEmpty &&
        safeStremioProviderName(provider.name).toLowerCase() ==
            remembered.addonName.toLowerCase()) {
      return true;
    }
  }
  return false;
}

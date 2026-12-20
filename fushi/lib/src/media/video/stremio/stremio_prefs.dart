/// Local Stremio preferences: which addons are switched off, which catalogs and
/// top-bar categories are hidden, and two playback switches.
///
/// They live in the app database (`getPref` / `setPref`) as small JSON strings
/// under versioned keys. Everything stored here is a non-secret *identifier*:
/// an addon key (`<manifest id>#<hash>`, never a manifest URL), a catalog key
/// (`<addon key>|<type>|<id>`) or a section id. No stream URL, header, token or
/// manifest URL is ever written.
///
/// The codec is a set of pure functions so it can be unit-tested without a
/// database; [StremioPrefsStore] adds the in-memory state, change notification
/// and ordered persistence on top, with the storage injected.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:fushi_core/fushi_core.dart' show FushiDatabase;

/// `Set<String>` of disabled `StremioAddon.key`s.
const String kStremioDisabledAddonsKey = 'stremio.disabled_addons.v1';

/// `Set<String>` of hidden `StremioCatalog.catalogKey`s.
const String kStremioHiddenCatalogsKey = 'stremio.hidden_catalogs.v1';

/// `Set<String>` of hidden top-bar section ids.
const String kStremioHiddenSectionsKey = 'stremio.hidden_sections.v1';

/// `bool`, default [kStremioAutoPickDefault].
const String kStremioAutoPickKey = 'stremio.auto_pick_last_provider.v1';

/// `bool`, default [kStremioAutoSyncDefault].
const String kStremioAutoSyncKey = 'stremio.auto_sync.v1';

/// How episodes are arranged on a series detail page.
enum StremioEpisodeLayoutMode { list, grid }

/// `String` (`"list"` / `"grid"`), default [kStremioEpisodeLayoutPortraitDefault].
const String kStremioEpisodeLayoutPortraitKey =
    'stremio.episode_layout_portrait.v1';

/// `String` (`"list"` / `"grid"`), default [kStremioEpisodeLayoutLandscapeDefault].
const String kStremioEpisodeLayoutLandscapeKey =
    'stremio.episode_layout_landscape.v1';

const bool kStremioAutoPickDefault = true;
const bool kStremioAutoSyncDefault = true;
const StremioEpisodeLayoutMode kStremioEpisodeLayoutPortraitDefault =
    StremioEpisodeLayoutMode.list;
const StremioEpisodeLayoutMode kStremioEpisodeLayoutLandscapeDefault =
    StremioEpisodeLayoutMode.grid;

/// The Home section can never be hidden: it is the way back.
const String kStremioHomeSectionId = 'home';

/// Ids of the top-bar sections, shared by the Stremio tab and the settings.
const String kStremioMoviesSectionId = 'movies';
const String kStremioSeriesSectionId = 'series';
const String kStremioAnimeSectionId = 'anime';
const String kStremioLibrarySectionId = 'library';

/// The section of every other catalog [type] (`channel`, `tv`, `other`, ...).
String stremioTypeSectionId(String type) => 'type:$type';

/// Most identifiers kept per set; the Rust core caps the disabled addons at the
/// same number.
const int kStremioPrefSetLimit = 500;

/// Longest identifier kept (the core's limit for an addon key).
const int kStremioPrefEntryMaxLength = 256;

/// Every stored preference key, for readers and tests.
const List<String> kStremioPrefKeys = <String>[
  kStremioDisabledAddonsKey,
  kStremioHiddenCatalogsKey,
  kStremioHiddenSectionsKey,
  kStremioAutoPickKey,
  kStremioAutoSyncKey,
  kStremioEpisodeLayoutPortraitKey,
  kStremioEpisodeLayoutLandscapeKey,
];

/// A snapshot of every Stremio preference.
final class StremioPrefsData {
  const StremioPrefsData({
    this.disabledAddons = const <String>{},
    this.hiddenCatalogs = const <String>{},
    this.hiddenSections = const <String>{},
    this.autoPickLastProvider = kStremioAutoPickDefault,
    this.autoSync = kStremioAutoSyncDefault,
    this.episodeLayoutPortrait = kStremioEpisodeLayoutPortraitDefault,
    this.episodeLayoutLandscape = kStremioEpisodeLayoutLandscapeDefault,
  });

  final Set<String> disabledAddons;
  final Set<String> hiddenCatalogs;
  final Set<String> hiddenSections;
  final bool autoPickLastProvider;
  final bool autoSync;
  final StremioEpisodeLayoutMode episodeLayoutPortrait;
  final StremioEpisodeLayoutMode episodeLayoutLandscape;
}

/// Decodes a stored identifier set. Tolerant: anything that is not a JSON list
/// of non-empty strings yields what could be salvaged (an empty set at worst).
/// Entries are trimmed, bounded in length and in number, and anything that
/// looks like a URL is dropped (these sets hold identifiers only).
Set<String> decodeStremioStringSet(String? raw) {
  if (raw == null || raw.isEmpty) return const <String>{};
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException {
    return const <String>{};
  }
  if (decoded is! List) return const <String>{};
  final Set<String> out = <String>{};
  for (final Object? entry in decoded) {
    if (entry is! String) continue;
    final String value = entry.trim();
    if (value.isEmpty ||
        value.length > kStremioPrefEntryMaxLength ||
        value.contains('://')) {
      continue;
    }
    out.add(value);
    if (out.length >= kStremioPrefSetLimit) break;
  }
  return Set<String>.unmodifiable(out);
}

/// Encodes [values] as a sorted JSON list (stable output), applying the same
/// bounds as [decodeStremioStringSet].
String encodeStremioStringSet(Iterable<String> values) {
  final List<String> clean = decodeStremioStringSet(
    jsonEncode(values.toList()),
  ).toList()..sort();
  return jsonEncode(clean);
}

/// Decodes the hidden sections: like [decodeStremioStringSet], and Home is
/// removed (it is always visible).
Set<String> decodeStremioHiddenSections(String? raw) {
  final Set<String> sections = decodeStremioStringSet(raw);
  if (!sections.contains(kStremioHomeSectionId)) return sections;
  return Set<String>.unmodifiable(
    sections.where((String id) => id != kStremioHomeSectionId),
  );
}

/// Decodes a stored boolean; [fallback] for a missing or unreadable value.
bool decodeStremioBool(String? raw, {required bool fallback}) {
  if (raw == null) return fallback;
  try {
    final Object? decoded = jsonDecode(raw);
    return decoded is bool ? decoded : fallback;
  } on FormatException {
    return fallback;
  }
}

String encodeStremioBool(bool value) => jsonEncode(value);

/// Decodes a stored [StremioEpisodeLayoutMode]; [fallback] for missing or
/// unreadable values.
StremioEpisodeLayoutMode decodeStremioEpisodeLayoutMode(
  String? raw, {
  required StremioEpisodeLayoutMode fallback,
}) {
  if (raw == null || raw.isEmpty) return fallback;
  try {
    final Object? decoded = jsonDecode(raw);
    if (decoded == StremioEpisodeLayoutMode.list.name) {
      return StremioEpisodeLayoutMode.list;
    }
    if (decoded == StremioEpisodeLayoutMode.grid.name) {
      return StremioEpisodeLayoutMode.grid;
    }
    return fallback;
  } on FormatException {
    return fallback;
  }
}

String encodeStremioEpisodeLayoutMode(StremioEpisodeLayoutMode mode) =>
    jsonEncode(mode.name);

/// Decodes every preference from [raw] (key -> stored string, or null/absent).
StremioPrefsData decodeStremioPrefs(Map<String, String?> raw) =>
    StremioPrefsData(
      disabledAddons: decodeStremioStringSet(raw[kStremioDisabledAddonsKey]),
      hiddenCatalogs: decodeStremioStringSet(raw[kStremioHiddenCatalogsKey]),
      hiddenSections: decodeStremioHiddenSections(
        raw[kStremioHiddenSectionsKey],
      ),
      autoPickLastProvider: decodeStremioBool(
        raw[kStremioAutoPickKey],
        fallback: kStremioAutoPickDefault,
      ),
      autoSync: decodeStremioBool(
        raw[kStremioAutoSyncKey],
        fallback: kStremioAutoSyncDefault,
      ),
      episodeLayoutPortrait: decodeStremioEpisodeLayoutMode(
        raw[kStremioEpisodeLayoutPortraitKey],
        fallback: kStremioEpisodeLayoutPortraitDefault,
      ),
      episodeLayoutLandscape: decodeStremioEpisodeLayoutMode(
        raw[kStremioEpisodeLayoutLandscapeKey],
        fallback: kStremioEpisodeLayoutLandscapeDefault,
      ),
    );

/// Encodes [data] as key -> stored string, for every key in [kStremioPrefKeys].
Map<String, String> encodeStremioPrefs(StremioPrefsData data) =>
    <String, String>{
      kStremioDisabledAddonsKey: encodeStremioStringSet(data.disabledAddons),
      kStremioHiddenCatalogsKey: encodeStremioStringSet(data.hiddenCatalogs),
      kStremioHiddenSectionsKey: encodeStremioStringSet(
        data.hiddenSections.where((String id) => id != kStremioHomeSectionId),
      ),
      kStremioAutoPickKey: encodeStremioBool(data.autoPickLastProvider),
      kStremioAutoSyncKey: encodeStremioBool(data.autoSync),
      kStremioEpisodeLayoutPortraitKey: encodeStremioEpisodeLayoutMode(
        data.episodeLayoutPortrait,
      ),
      kStremioEpisodeLayoutLandscapeKey: encodeStremioEpisodeLayoutMode(
        data.episodeLayoutLandscape,
      ),
    };

/// Reads one stored preference (null when absent).
typedef StremioPrefReader = Future<String?> Function(String key);

/// Writes one preference.
typedef StremioPrefWriter = Future<void> Function(String key, String value);

/// The Stremio preferences in memory, with change notification.
///
/// Setters change the in-memory value at once (the UI follows immediately),
/// bump [revision], notify, and then persist; writes are serialized so the
/// stored value is always the last one set. A failing write leaves the memory
/// value in place and is otherwise quiet (it carries no data worth showing).
///
/// The set getters return the same immutable object until something changes,
/// so callers may memoize on `identical(...)` or on [revision].
class StremioPrefsStore extends ChangeNotifier {
  StremioPrefsStore({
    required StremioPrefReader read,
    required StremioPrefWriter write,
  }) : _read = read,
       _write = write;

  /// The store on top of the app database.
  factory StremioPrefsStore.forDatabase(FushiDatabase database) =>
      StremioPrefsStore(read: database.getPref, write: database.setPref);

  final StremioPrefReader _read;
  final StremioPrefWriter _write;

  StremioPrefsData _data = const StremioPrefsData();
  bool _loaded = false;
  int _revision = 0;
  Future<void> _tail = Future<void>.value();

  /// The stored values have been read (until then the defaults apply).
  bool get loaded => _loaded;

  /// Bumped by every change; a cheap memoization key.
  int get revision => _revision;

  Set<String> get disabledAddons => _data.disabledAddons;
  Set<String> get hiddenCatalogs => _data.hiddenCatalogs;
  Set<String> get hiddenSections => _data.hiddenSections;
  bool get autoPickLastProvider => _data.autoPickLastProvider;
  bool get autoSync => _data.autoSync;
  StremioEpisodeLayoutMode get episodeLayoutPortrait =>
      _data.episodeLayoutPortrait;
  StremioEpisodeLayoutMode get episodeLayoutLandscape =>
      _data.episodeLayoutLandscape;

  /// Returns the preferred episode layout for the given orientation bucket.
  StremioEpisodeLayoutMode episodeLayoutFor({required bool isLandscape}) =>
      isLandscape ? _data.episodeLayoutLandscape : _data.episodeLayoutPortrait;

  /// Reads every preference. Unreadable storage keeps the defaults.
  Future<void> load() async {
    final Map<String, String?> raw = <String, String?>{};
    await Future.wait(<Future<void>>[
      for (final String key in kStremioPrefKeys)
        () async {
          try {
            raw[key] = await _read(key);
          } on Object {
            raw[key] = null;
          }
        }(),
    ]);
    _data = decodeStremioPrefs(raw);
    _loaded = true;
    _revision++;
    notifyListeners();
  }

  Future<void> setAddonDisabled(String addonKey, bool disabled) => _setSet(
    kStremioDisabledAddonsKey,
    _data.disabledAddons,
    addonKey,
    disabled,
    (Set<String> next) {
      _data = _copy(disabledAddons: next);
    },
  );

  Future<void> setCatalogHidden(String catalogKey, bool hidden) => _setSet(
    kStremioHiddenCatalogsKey,
    _data.hiddenCatalogs,
    catalogKey,
    hidden,
    (Set<String> next) {
      _data = _copy(hiddenCatalogs: next);
    },
  );

  /// Shows every hidden catalog again.
  Future<void> showAllCatalogs() {
    if (_data.hiddenCatalogs.isEmpty) return Future<void>.value();
    _data = _copy(hiddenCatalogs: const <String>{});
    return _changed(
      kStremioHiddenCatalogsKey,
      encodeStremioStringSet(const <String>[]),
    );
  }

  /// Hides or shows a top-bar category. Home cannot be hidden.
  Future<void> setSectionHidden(String sectionId, bool hidden) {
    if (sectionId == kStremioHomeSectionId) return Future<void>.value();
    return _setSet(
      kStremioHiddenSectionsKey,
      _data.hiddenSections,
      sectionId,
      hidden,
      (Set<String> next) {
        _data = _copy(hiddenSections: next);
      },
    );
  }

  Future<void> setAutoPickLastProvider(bool value) {
    if (value == _data.autoPickLastProvider) return Future<void>.value();
    _data = _copy(autoPickLastProvider: value);
    return _changed(kStremioAutoPickKey, encodeStremioBool(value));
  }

  Future<void> setAutoSync(bool value) {
    if (value == _data.autoSync) return Future<void>.value();
    _data = _copy(autoSync: value);
    return _changed(kStremioAutoSyncKey, encodeStremioBool(value));
  }

  Future<void> setEpisodeLayoutPortrait(StremioEpisodeLayoutMode mode) {
    if (mode == _data.episodeLayoutPortrait) return Future<void>.value();
    _data = _copy(episodeLayoutPortrait: mode);
    return _changed(
      kStremioEpisodeLayoutPortraitKey,
      encodeStremioEpisodeLayoutMode(mode),
    );
  }

  Future<void> setEpisodeLayoutLandscape(StremioEpisodeLayoutMode mode) {
    if (mode == _data.episodeLayoutLandscape) return Future<void>.value();
    _data = _copy(episodeLayoutLandscape: mode);
    return _changed(
      kStremioEpisodeLayoutLandscapeKey,
      encodeStremioEpisodeLayoutMode(mode),
    );
  }

  Future<void> setEpisodeLayout({
    required bool isLandscape,
    required StremioEpisodeLayoutMode mode,
  }) => isLandscape
      ? setEpisodeLayoutLandscape(mode)
      : setEpisodeLayoutPortrait(mode);

  StremioPrefsData _copy({
    Set<String>? disabledAddons,
    Set<String>? hiddenCatalogs,
    Set<String>? hiddenSections,
    bool? autoPickLastProvider,
    bool? autoSync,
    StremioEpisodeLayoutMode? episodeLayoutPortrait,
    StremioEpisodeLayoutMode? episodeLayoutLandscape,
  }) => StremioPrefsData(
    disabledAddons: disabledAddons ?? _data.disabledAddons,
    hiddenCatalogs: hiddenCatalogs ?? _data.hiddenCatalogs,
    hiddenSections: hiddenSections ?? _data.hiddenSections,
    autoPickLastProvider: autoPickLastProvider ?? _data.autoPickLastProvider,
    autoSync: autoSync ?? _data.autoSync,
    episodeLayoutPortrait: episodeLayoutPortrait ?? _data.episodeLayoutPortrait,
    episodeLayoutLandscape:
        episodeLayoutLandscape ?? _data.episodeLayoutLandscape,
  );

  Future<void> _setSet(
    String storageKey,
    Set<String> current,
    String value,
    bool present,
    void Function(Set<String> next) assign,
  ) {
    final String id = value.trim();
    if (id.isEmpty ||
        id.length > kStremioPrefEntryMaxLength ||
        id.contains('://') ||
        current.contains(id) == present) {
      return Future<void>.value();
    }
    final Set<String> next = <String>{...current};
    present ? next.add(id) : next.remove(id);
    if (next.length > kStremioPrefSetLimit) return Future<void>.value();
    final Set<String> frozen = Set<String>.unmodifiable(next);
    assign(frozen);
    return _changed(storageKey, encodeStremioStringSet(frozen));
  }

  Future<void> _changed(String storageKey, String encoded) {
    _revision++;
    notifyListeners();
    final Future<void> write = _tail.then((_) async {
      try {
        await _write(storageKey, encoded);
      } on Object {
        // The in-memory value stands; the next change writes it again.
      }
    });
    _tail = write;
    return write;
  }
}

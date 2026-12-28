import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/stremio/stremio_prefs.dart';
import 'package:fushi/src/media/video/stremio/stremio_subtitle_tracks.dart'
    show VideoSubtitleSourcePriority;
import 'package:fushi/src/sync/settings_sync.dart' show PortableSettingsPolicy;
import 'package:fushi/src/media/video/stremio/stremio_session_hub.dart';
import 'package:fushi/src/media/video/stremio/stremio_source_memory.dart';
import 'package:fushi/src/media/video/stremio/stremio_stream_resolver.dart';
import 'package:fushi_stremio/fushi_stremio.dart';

/// An in-memory stand-in for the preferences table.
class _Storage {
  final Map<String, String> data = <String, String>{};
  final List<String> writes = <String>[];
  bool failWrites = false;

  Future<String?> read(String key) async => data[key];

  Future<void> write(String key, String value) async {
    if (failWrites) throw StateError('disk full');
    writes.add(key);
    data[key] = value;
  }
}

const String _secretUrl = 'https://cdn.example.com/secret/path/movie.mkv?t=abc';

StremioClassifiedStream _direct({
  String name = 'Movie 1080p',
  String url = _secretUrl,
  String? addonId = 'org.alpha',
  String? addonName = 'Alpha',
  String? bingeGroup,
}) => classifyStremioStream(
  StremioStream(
    name: name,
    url: url,
    addonId: addonId,
    addonName: addonName,
    bingeGroup: bingeGroup,
  ),
);

StremioClassifiedStream _magnet({
  String addonId = 'org.alpha',
  String addonName = 'Alpha',
}) => classifyStremioStream(
  StremioStream(
    name: 'Torrent 1080p',
    magnet: 'magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567',
    addonId: addonId,
    addonName: addonName,
  ),
);

void main() {
  group('preference codec', () {
    test(
      'a set decodes tolerantly: junk, wrong types and URLs are dropped',
      () {
        expect(decodeStremioStringSet(null), isEmpty);
        expect(decodeStremioStringSet(''), isEmpty);
        expect(decodeStremioStringSet('not json'), isEmpty);
        expect(decodeStremioStringSet('{"a":1}'), isEmpty);
        expect(
          decodeStremioStringSet(
            jsonEncode(<Object?>[
              ' a#1 ',
              '',
              '   ',
              7,
              null,
              'https://leak.example/manifest.json',
              'b#2',
              'a#1',
              'x' * (kStremioPrefEntryMaxLength + 1),
            ]),
          ),
          <String>{'a#1', 'b#2'},
        );
      },
    );

    test('a set is bounded in size', () {
      final String raw = jsonEncode(<String>[
        for (int i = 0; i < kStremioPrefSetLimit + 50; i++) 'addon#$i',
      ]);
      expect(decodeStremioStringSet(raw).length, kStremioPrefSetLimit);
    });

    test('a set encodes sorted and stable', () {
      expect(
        encodeStremioStringSet(<String>['b', 'a', 'c', 'a']),
        '["a","b","c"]',
      );
      expect(
        encodeStremioStringSet(<String>['c', 'b', 'a']),
        encodeStremioStringSet(<String>['a', 'b', 'c']),
      );
    });

    test('hidden sections never contain home', () {
      expect(
        decodeStremioHiddenSections('["home","movies","library"]'),
        <String>{'movies', 'library'},
      );
      expect(decodeStremioHiddenSections('["home"]'), isEmpty);
      final Map<String, String> encoded = encodeStremioPrefs(
        const StremioPrefsData(hiddenSections: <String>{'home', 'anime'}),
      );
      expect(encoded[kStremioHiddenSectionsKey], '["anime"]');
    });

    test('booleans fall back when missing or unreadable', () {
      expect(decodeStremioBool(null, fallback: true), isTrue);
      expect(decodeStremioBool(null, fallback: false), isFalse);
      expect(decodeStremioBool('garbage', fallback: true), isTrue);
      expect(decodeStremioBool('"yes"', fallback: false), isFalse);
      expect(decodeStremioBool('false', fallback: true), isFalse);
      expect(decodeStremioBool('true', fallback: false), isTrue);
    });

    test('episode layout mode decodes tolerantly with fallback', () {
      expect(
        decodeStremioEpisodeLayoutMode(
          null,
          fallback: StremioEpisodeLayoutMode.list,
        ),
        StremioEpisodeLayoutMode.list,
      );
      expect(
        decodeStremioEpisodeLayoutMode(
          '',
          fallback: StremioEpisodeLayoutMode.grid,
        ),
        StremioEpisodeLayoutMode.grid,
      );
      expect(
        decodeStremioEpisodeLayoutMode(
          'not json',
          fallback: StremioEpisodeLayoutMode.list,
        ),
        StremioEpisodeLayoutMode.list,
      );
      expect(
        decodeStremioEpisodeLayoutMode(
          '123',
          fallback: StremioEpisodeLayoutMode.grid,
        ),
        StremioEpisodeLayoutMode.grid,
      );
      expect(
        decodeStremioEpisodeLayoutMode(
          '"carousel"',
          fallback: StremioEpisodeLayoutMode.list,
        ),
        StremioEpisodeLayoutMode.list,
      );
      expect(
        decodeStremioEpisodeLayoutMode(
          '"grid"',
          fallback: StremioEpisodeLayoutMode.list,
        ),
        StremioEpisodeLayoutMode.grid,
      );
      expect(
        decodeStremioEpisodeLayoutMode(
          '"list"',
          fallback: StremioEpisodeLayoutMode.grid,
        ),
        StremioEpisodeLayoutMode.list,
      );
    });

    test(
      'the defaults are auto-pick on, auto-sync on, portrait list, landscape grid',
      () {
        final StremioPrefsData data = decodeStremioPrefs(<String, String?>{});
        expect(data.autoPickLastProvider, isTrue);
        expect(data.autoSync, isTrue);
        expect(data.disabledAddons, isEmpty);
        expect(data.hiddenCatalogs, isEmpty);
        expect(data.hiddenSections, isEmpty);
        expect(data.episodeLayoutPortrait, StremioEpisodeLayoutMode.list);
        expect(data.episodeLayoutLandscape, StremioEpisodeLayoutMode.grid);
      },
    );

    test('encode then decode round-trips every preference', () {
      const StremioPrefsData original = StremioPrefsData(
        disabledAddons: <String>{'org.a#0001'},
        hiddenCatalogs: <String>{'org.a#0001|movie|top', 'org.b#0002|tv|live'},
        hiddenSections: <String>{'anime', 'type:tv'},
        autoPickLastProvider: false,
        autoSync: false,
        episodeLayoutPortrait: StremioEpisodeLayoutMode.grid,
        episodeLayoutLandscape: StremioEpisodeLayoutMode.list,
      );
      final Map<String, String> encoded = encodeStremioPrefs(original);
      expect(encoded.keys.toSet(), kStremioPrefKeys.toSet());
      final StremioPrefsData back = decodeStremioPrefs(encoded);
      expect(back.disabledAddons, original.disabledAddons);
      expect(back.hiddenCatalogs, original.hiddenCatalogs);
      expect(back.hiddenSections, original.hiddenSections);
      expect(back.autoPickLastProvider, isFalse);
      expect(back.autoSync, isFalse);
      expect(back.episodeLayoutPortrait, StremioEpisodeLayoutMode.grid);
      expect(back.episodeLayoutLandscape, StremioEpisodeLayoutMode.list);
    });

    test('the storage keys are the versioned ones', () {
      expect(kStremioDisabledAddonsKey, 'stremio.disabled_addons.v1');
      expect(kStremioHiddenCatalogsKey, 'stremio.hidden_catalogs.v1');
      expect(kStremioHiddenSectionsKey, 'stremio.hidden_sections.v1');
      expect(kStremioAutoPickKey, 'stremio.auto_pick_last_provider.v1');
      expect(kStremioAutoSyncKey, 'stremio.auto_sync.v1');
      expect(
        kStremioEpisodeLayoutPortraitKey,
        'stremio.episode_layout_portrait.v1',
      );
      expect(
        kStremioEpisodeLayoutLandscapeKey,
        'stremio.episode_layout_landscape.v1',
      );
      expect(kStremioSourceMemoryKey, 'stremio.source_memory.v1');
      expect(kStremioLastProviderKey, '__last_provider__');
    });
  });

  group('StremioPrefsStore', () {
    late _Storage storage;
    late StremioPrefsStore store;

    setUp(() {
      storage = _Storage();
      store = StremioPrefsStore(read: storage.read, write: storage.write);
    });

    test('starts with the defaults and loads what was stored', () async {
      expect(store.loaded, isFalse);
      expect(store.autoSync, isTrue);
      storage.data[kStremioDisabledAddonsKey] = '["org.a#1"]';
      storage.data[kStremioAutoSyncKey] = 'false';
      storage.data[kStremioHiddenSectionsKey] = '["home","movies"]';
      await store.load();
      expect(store.loaded, isTrue);
      expect(store.disabledAddons, <String>{'org.a#1'});
      expect(store.autoSync, isFalse);
      expect(store.hiddenSections, <String>{'movies'});
    });

    test('a failing read keeps the defaults', () async {
      final StremioPrefsStore broken = StremioPrefsStore(
        read: (String key) async => throw StateError('locked'),
        write: storage.write,
      );
      await broken.load();
      expect(broken.loaded, isTrue);
      expect(broken.autoPickLastProvider, isTrue);
      expect(broken.disabledAddons, isEmpty);
    });

    test(
      'setters change memory, notify, bump the revision and persist',
      () async {
        await store.load();
        int notified = 0;
        store.addListener(() => notified++);
        final int before = store.revision;

        await store.setAddonDisabled('org.a#1', true);
        await store.setCatalogHidden('org.a#1|movie|top', true);
        await store.setSectionHidden('anime', true);
        await store.setAutoPickLastProvider(false);
        await store.setAutoSync(false);
        await store.setEpisodeLayout(
          isLandscape: false,
          mode: StremioEpisodeLayoutMode.grid,
        );
        expect(store.episodeLayoutPortrait, StremioEpisodeLayoutMode.grid);
        expect(store.episodeLayoutLandscape, StremioEpisodeLayoutMode.grid);

        await store.setEpisodeLayout(
          isLandscape: true,
          mode: StremioEpisodeLayoutMode.list,
        );

        expect(store.disabledAddons, <String>{'org.a#1'});
        expect(store.hiddenCatalogs, <String>{'org.a#1|movie|top'});
        expect(store.hiddenSections, <String>{'anime'});
        expect(store.autoPickLastProvider, isFalse);
        expect(store.autoSync, isFalse);
        expect(store.episodeLayoutPortrait, StremioEpisodeLayoutMode.grid);
        expect(store.episodeLayoutLandscape, StremioEpisodeLayoutMode.list);
        expect(notified, 7);
        expect(store.revision, before + 7);
        expect(storage.data[kStremioDisabledAddonsKey], '["org.a#1"]');
        expect(storage.data[kStremioHiddenSectionsKey], '["anime"]');
        expect(storage.data[kStremioAutoSyncKey], 'false');
        expect(storage.data[kStremioEpisodeLayoutPortraitKey], '"grid"');
        expect(storage.data[kStremioEpisodeLayoutLandscapeKey], '"list"');

        await store.setAddonDisabled('org.a#1', false);
        expect(store.disabledAddons, isEmpty);
        expect(storage.data[kStremioDisabledAddonsKey], '[]');
      },
    );

    test('a change that changes nothing does not notify or write', () async {
      await store.load();
      int notified = 0;
      store.addListener(() => notified++);
      await store.setAddonDisabled('org.a#1', false);
      await store.setAutoSync(true);
      await store.showAllCatalogs();
      expect(notified, 0);
      expect(storage.writes, isEmpty);
    });

    test('home can never be hidden', () async {
      await store.load();
      await store.setSectionHidden('home', true);
      expect(store.hiddenSections, isEmpty);
      expect(storage.writes, isEmpty);
    });

    test('an identifier that looks like a URL is refused', () async {
      await store.load();
      await store.setAddonDisabled('https://addon.example/manifest.json', true);
      await store.setCatalogHidden('', true);
      expect(store.disabledAddons, isEmpty);
      expect(store.hiddenCatalogs, isEmpty);
      expect(storage.writes, isEmpty);
    });

    test('show all catalogs clears the hidden set', () async {
      await store.load();
      await store.setCatalogHidden('a|movie|x', true);
      await store.setCatalogHidden('b|movie|y', true);
      expect(store.hiddenCatalogs.length, 2);
      await store.showAllCatalogs();
      expect(store.hiddenCatalogs, isEmpty);
      expect(storage.data[kStremioHiddenCatalogsKey], '[]');
    });

    test('the sets keep their identity until something changes', () async {
      await store.load();
      await store.setCatalogHidden('a|movie|x', true);
      final Set<String> first = store.hiddenCatalogs;
      expect(identical(first, store.hiddenCatalogs), isTrue);
      await store.setCatalogHidden('a|movie|x', true);
      expect(identical(first, store.hiddenCatalogs), isTrue);
      await store.setCatalogHidden('b|movie|y', true);
      expect(identical(first, store.hiddenCatalogs), isFalse);
      expect(() => first.add('z'), throwsUnsupportedError);
    });

    test('writes land in order: the last value wins', () async {
      await store.load();
      final Future<void> a = store.setAutoSync(false);
      final Future<void> b = store.setAutoSync(true);
      await Future.wait(<Future<void>>[a, b]);
      expect(storage.data[kStremioAutoSyncKey], 'true');
      expect(store.autoSync, isTrue);
    });

    test('a failing write keeps the in-memory value', () async {
      await store.load();
      storage.failWrites = true;
      await store.setAutoSync(false);
      expect(store.autoSync, isFalse);
    });

    test('a second store reads what the first one wrote', () async {
      await store.load();
      await store.setAddonDisabled('org.a#1', true);
      await store.setSectionHidden('library', true);
      final StremioPrefsStore other = StremioPrefsStore(
        read: storage.read,
        write: storage.write,
      );
      await other.load();
      expect(other.disabledAddons, <String>{'org.a#1'});
      expect(other.hiddenSections, <String>{'library'});
    });
  });

  group('StremioSourceMemory', () {
    late _Storage storage;
    late DateTime clock;
    late StremioSourceMemory memory;

    StremioSourceMemory build() => StremioSourceMemory(
      read: storage.read,
      write: storage.write,
      now: () => clock,
    );

    setUp(() {
      storage = _Storage();
      clock = DateTime.utc(2026, 6, 1);
      memory = build();
    });

    test(
      'a season entry beats the title entry beats the last provider',
      () async {
        await memory.record(
          'tt1',
          _direct(addonId: 'org.title', addonName: 'Title Addon'),
        );
        clock = clock.add(const Duration(minutes: 1));
        await memory.record(
          'tt1',
          _direct(addonId: 'org.season2', addonName: 'Season Addon'),
          season: 2,
        );
        clock = clock.add(const Duration(minutes: 1));
        await memory.record(
          'tt2',
          _direct(addonId: 'org.other', addonName: 'Other Addon'),
        );

        expect(memory.lookup('tt1', season: 2)?.addonId, 'org.season2');
        // Season 3 was never recorded: the title entry (written last for tt1 by
        // the season-2 record) answers.
        expect(memory.lookup('tt1', season: 3)?.addonId, 'org.season2');
        expect(memory.lookup('tt1')?.addonId, 'org.season2');
        // An unknown title falls back to the last addon used for anything.
        expect(memory.lookup('tt-unknown')?.addonId, 'org.other');
        expect(memory.lookup('tt-unknown', season: 1)?.addonId, 'org.other');
      },
    );

    test('a series records its season and its title', () async {
      await memory.record('tt1', _direct(), season: 1);
      expect(memory.length, 2);
      expect(memory.lookup('tt1', season: 1), isNotNull);
      expect(memory.lookup('tt1', season: 9)?.addonId, 'org.alpha');
    });

    test('a movie records the title only', () async {
      await memory.record('tt9', _direct());
      expect(memory.length, 1);
    });

    test(
      'it keeps metadata only: addon, binge group, resolution, time',
      () async {
        await memory.record(
          'tt1',
          _direct(bingeGroup: 'alpha-1080p-hevc'),
          season: 1,
        );
        final StremioRememberedSource? source = memory.lookup('tt1', season: 1);
        expect(source, isNotNull);
        expect(source!.addonId, 'org.alpha');
        expect(source.addonName, 'Alpha');
        expect(source.bingeGroup, 'alpha-1080p-hevc');
        expect(source.resolution, '1080p');
        expect(source.savedAtMs, clock.millisecondsSinceEpoch);
      },
    );

    test('nothing URL-like or secret reaches storage', () async {
      await memory.record('tt1', _direct(bingeGroup: 'group'), season: 1);
      final String stored = storage.data[kStremioSourceMemoryKey]!;
      expect(stored, isNot(contains('https')));
      expect(stored, isNot(contains('cdn.example.com')));
      expect(stored, isNot(contains('secret')));
      expect(stored, isNot(contains('movie.mkv')));
      expect(stored, isNot(contains('magnet')));
    });

    test('only a direct stream is remembered', () async {
      await memory.record('tt1', _magnet());
      await memory.record(
        'tt1',
        classifyStremioStream(
          const StremioStream(name: 'Trailer', externalUrl: 'https://x.test/'),
        ),
      );
      expect(memory.isEmpty, isTrue);
      expect(storage.writes, isEmpty);
    });

    test('a stream that names no addon is not remembered', () async {
      await memory.record('tt1', _direct(addonId: null, addonName: null));
      expect(memory.isEmpty, isTrue);
    });

    test('a hostile addon name is made safe before it is stored', () async {
      await memory.record(
        'tt1',
        _direct(addonName: 'https://evil.example/x?token=1'),
      );
      final StremioRememberedSource? source = memory.lookup('tt1');
      expect(source!.addonName, 'Addon');
      expect(storage.data[kStremioSourceMemoryKey], isNot(contains('evil')));
    });

    test('it is bounded: the least recently recorded title is dropped', () async {
      for (int i = 0; i < kStremioSourceMemoryMaxEntries + 5; i++) {
        clock = clock.add(const Duration(seconds: 1));
        await memory.record('tt$i', _direct());
      }
      expect(memory.length, kStremioSourceMemoryMaxEntries);
      final String stored = storage.data[kStremioSourceMemoryKey]!;
      final List<Object?> entries =
          (jsonDecode(stored) as Map<String, Object?>)['entries']!
              as List<Object?>;
      expect(entries.length, kStremioSourceMemoryMaxEntries);
      // The oldest titles are gone (their lookup falls back to the global one);
      // the newest are kept under their own key.
      final String newest = 'tt${kStremioSourceMemoryMaxEntries + 4}';
      expect(stored, contains('"k":"$newest|all"'));
      expect(stored, isNot(contains('"k":"tt0|all"')));
    });

    test('recording again moves a title to the most recent', () async {
      for (int i = 0; i < kStremioSourceMemoryMaxEntries; i++) {
        clock = clock.add(const Duration(seconds: 1));
        await memory.record('tt$i', _direct());
      }
      // tt0 is the oldest; touching it makes tt1 the oldest.
      clock = clock.add(const Duration(seconds: 1));
      await memory.record('tt0', _direct());
      clock = clock.add(const Duration(seconds: 1));
      await memory.record('tt-new', _direct());
      final String stored = storage.data[kStremioSourceMemoryKey]!;
      expect(stored, contains('"k":"tt0|all"'));
      expect(stored, isNot(contains('"k":"tt1|all"')));
    });

    test('an entry expires after 120 days', () async {
      await memory.record('tt1', _direct(addonId: 'org.old'), season: 1);
      clock = clock.add(kStremioSourceMemoryTtl - const Duration(days: 1));
      expect(memory.lookup('tt1', season: 1)?.addonId, 'org.old');
      clock = clock.add(const Duration(days: 2));
      expect(memory.lookup('tt1', season: 1), isNull);
      expect(memory.lookup('tt-unknown'), isNull);
    });

    test('load keeps what is fresh and drops what has expired', () async {
      await memory.record('tt-old', _direct(addonId: 'org.old'));
      clock = clock.add(const Duration(days: 100));
      await memory.record('tt-new', _direct(addonId: 'org.new'));
      clock = clock.add(const Duration(days: 30));
      final StremioSourceMemory reloaded = build();
      await reloaded.load();
      expect(reloaded.lookup('tt-new')?.addonId, 'org.new');
      // tt-old is 130 days old: gone, and so is nothing else but the global
      // entry (the last one recorded, still fresh).
      expect(reloaded.length, 1);
      expect(reloaded.lookup('tt-old')?.addonId, 'org.new');
    });

    test('a second instance reads what the first one wrote', () async {
      await memory.record(
        'tt1',
        _direct(bingeGroup: 'g', addonId: 'org.a', addonName: 'A'),
        season: 4,
      );
      final StremioSourceMemory other = build();
      await other.load();
      final StremioRememberedSource? source = other.lookup('tt1', season: 4);
      expect(source?.addonId, 'org.a');
      expect(source?.bingeGroup, 'g');
      expect(source?.resolution, '1080p');
    });

    test('load survives garbage and drops URL-shaped entries', () async {
      storage.data[kStremioSourceMemoryKey] = 'not json';
      await memory.load();
      expect(memory.isEmpty, isTrue);

      storage.data[kStremioSourceMemoryKey] = jsonEncode(<String, Object?>{
        'v': 1,
        'global': <String, Object?>{
          'a': 'https://leak.example/a',
          'n': 'Name',
          't': clock.millisecondsSinceEpoch,
        },
        'entries': <Object?>[
          'junk',
          <String, Object?>{'k': 'tt1|all', 'a': '', 'n': '', 't': 1},
          <String, Object?>{
            'k': 'tt2|all',
            'a': 'org.ok',
            'n': 'Fine',
            'b': 'https://leak.example/binge',
            'r': '9999p',
            't': clock.millisecondsSinceEpoch,
          },
        ],
      });
      await memory.load();
      final StremioRememberedSource? ok = memory.lookup('tt2');
      expect(ok?.addonId, 'org.ok');
      expect(ok?.bingeGroup, isNull);
      expect(ok?.resolution, isNull);
      // The global entry's id was URL-shaped: it is kept only by its name.
      expect(memory.lookup('tt-unknown')?.addonId, '');
      // tt1's own entry had neither an id nor a name, so it is dropped and the
      // lookup falls through to the global entry.
      expect(memory.lookup('tt1')?.addonName, 'Name');
    });

    test('clear forgets everything and stores the empty memory', () async {
      await memory.record('tt1', _direct(), season: 1);
      await memory.clear();
      expect(memory.isEmpty, isTrue);
      expect(memory.lookup('tt1', season: 1), isNull);
      final StremioSourceMemory reloaded = build();
      await reloaded.load();
      expect(reloaded.isEmpty, isTrue);
    });

    test('a failing write keeps the memory', () async {
      storage.failWrites = true;
      await memory.record('tt1', _direct());
      expect(memory.lookup('tt1'), isNotNull);
    });

    test(
      'the resolution is the first resolution badge, not the first badge',
      () {
        expect(
          stremioResolutionBadge(<String>['DV', 'HDR', '1080p', 'HTTPS']),
          '1080p',
        );
        expect(stremioResolutionBadge(<String>['HTTPS']), isNull);
        expect(stremioResolutionBadge(<String>['4K', '1080p']), '4K');
        expect(stremioResolutionBadge(const <String>[]), isNull);
      },
    );
  });

  group('matchRememberedStream', () {
    const StremioRememberedSource alpha1080 = StremioRememberedSource(
      addonId: 'org.alpha',
      addonName: 'Alpha',
      resolution: '1080p',
      savedAtMs: 1,
    );

    test('an exact binge group wins, whichever addon serves it', () {
      const StremioRememberedSource remembered = StremioRememberedSource(
        addonId: 'org.alpha',
        addonName: 'Alpha',
        bingeGroup: 'release-x',
        resolution: '1080p',
        savedAtMs: 1,
      );
      final StremioClassifiedStream sameAddon = _direct(name: 'A 1080p');
      final StremioClassifiedStream otherAddonSameGroup = _direct(
        name: 'B 720p',
        url: 'https://cdn.example.com/b.mkv',
        addonId: 'org.beta',
        addonName: 'Beta',
        bingeGroup: 'release-x',
      );
      expect(
        matchRememberedStream(<StremioClassifiedStream>[
          sameAddon,
          otherAddonSameGroup,
        ], remembered),
        same(otherAddonSameGroup),
      );
    });

    test('an empty binge group never matches', () {
      const StremioRememberedSource remembered = StremioRememberedSource(
        addonId: 'org.alpha',
        addonName: 'Alpha',
        bingeGroup: '',
        savedAtMs: 1,
      );
      final StremioClassifiedStream other = _direct(
        addonId: 'org.beta',
        addonName: 'Beta',
        bingeGroup: '',
      );
      expect(
        matchRememberedStream(<StremioClassifiedStream>[other], remembered),
        isNull,
      );
    });

    test(
      'the same addon and resolution beats the first stream of the addon',
      () {
        final StremioClassifiedStream low = _direct(
          name: 'A 720p',
          url: 'https://cdn.example.com/720.mkv',
        );
        final StremioClassifiedStream wanted = _direct(
          name: 'A 1080p',
          url: 'https://cdn.example.com/1080.mkv',
        );
        expect(
          matchRememberedStream(<StremioClassifiedStream>[
            low,
            wanted,
          ], alpha1080),
          same(wanted),
        );
      },
    );

    test(
      'without the resolution it takes the first direct stream of the addon',
      () {
        final StremioClassifiedStream first = _direct(
          name: 'A 720p',
          url: 'https://cdn.example.com/720.mkv',
        );
        final StremioClassifiedStream second = _direct(
          name: 'A 480p',
          url: 'https://cdn.example.com/480.mkv',
        );
        final StremioClassifiedStream foreign = _direct(
          name: 'B 1080p',
          url: 'https://cdn.example.com/b.mkv',
          addonId: 'org.beta',
          addonName: 'Beta',
        );
        expect(
          matchRememberedStream(<StremioClassifiedStream>[
            foreign,
            first,
            second,
          ], alpha1080),
          same(first),
        );
      },
    );

    test('torrents, external links and refused streams are never picked', () {
      final StremioClassifiedStream refused = classifyStremioStream(
        const StremioStream(
          name: 'Local 1080p',
          url: 'http://127.0.0.1/a.mkv',
          addonId: 'org.alpha',
          addonName: 'Alpha',
        ),
      );
      expect(refused.kind, StremioStreamKind.refused);
      expect(
        matchRememberedStream(<StremioClassifiedStream>[
          _magnet(),
          refused,
        ], alpha1080),
        isNull,
      );
    });

    test('another addon alone is not a match', () {
      expect(
        matchRememberedStream(<StremioClassifiedStream>[
          _direct(addonId: 'org.beta', addonName: 'Beta'),
        ], alpha1080),
        isNull,
      );
      expect(
        matchRememberedStream(const <StremioClassifiedStream>[], alpha1080),
        isNull,
      );
    });

    test('with no addon id on either side the addon name is used', () {
      const StremioRememberedSource byName = StremioRememberedSource(
        addonId: '',
        addonName: 'Alpha',
        savedAtMs: 1,
      );
      final StremioClassifiedStream named = _direct(
        addonId: null,
        addonName: 'alpha',
      );
      expect(
        matchRememberedStream(<StremioClassifiedStream>[named], byName),
        same(named),
      );
      expect(
        matchRememberedStream(<StremioClassifiedStream>[
          _direct(addonId: null, addonName: 'Beta'),
        ], byName),
        isNull,
      );
    });
  });

  group('isRememberedAddonPending', () {
    const StremioRememberedSource remembered = StremioRememberedSource(
      addonId: 'org.alpha',
      addonName: 'Alpha',
      savedAtMs: 1,
    );

    StremioProviderStatus provider(String id, String status) =>
        StremioProviderStatus(
          id: id,
          name: id,
          status: status,
          count: status == 'ok' ? 3 : 0,
        );

    test('true while the remembered addon is still loading', () {
      expect(
        isRememberedAddonPending(remembered, <StremioProviderStatus>[
          provider('org.alpha', 'loading'),
          provider('org.beta', 'ok'),
        ], false),
        isTrue,
      );
    });

    test('false once the remembered addon answered or failed', () {
      for (final String status in <String>['ok', 'empty', 'timeout', 'error']) {
        expect(
          isRememberedAddonPending(remembered, <StremioProviderStatus>[
            provider('org.alpha', status),
            provider('org.beta', 'loading'),
          ], false),
          isFalse,
          reason: status,
        );
      }
    });

    test('false when the request is done, whatever the statuses say', () {
      expect(
        isRememberedAddonPending(remembered, <StremioProviderStatus>[
          provider('org.alpha', 'loading'),
        ], true),
        isFalse,
      );
    });

    test('false when the addon is not among the providers at all', () {
      expect(
        isRememberedAddonPending(remembered, <StremioProviderStatus>[
          provider('org.beta', 'loading'),
        ], false),
        isFalse,
      );
      expect(
        isRememberedAddonPending(
          remembered,
          const <StremioProviderStatus>[],
          false,
        ),
        isFalse,
      );
    });
  });

  group('hub policy', () {
    final DateTime now = DateTime.utc(2026, 6, 1, 12);

    bool due({
      bool initialized = true,
      bool authenticated = true,
      bool autoSync = true,
      bool busy = false,
      DateTime? last,
      bool force = false,
    }) => stremioAutoSyncDue(
      initialized: initialized,
      authenticated: authenticated,
      autoSync: autoSync,
      busy: busy,
      now: now,
      lastSyncedAt: last,
      force: force,
    );

    test('auto-sync is due when nothing was synced yet', () {
      expect(due(), isTrue);
    });

    test('auto-sync waits five minutes after the last sync', () {
      expect(due(last: now.subtract(const Duration(minutes: 4))), isFalse);
      expect(due(last: now.subtract(const Duration(minutes: 5))), isTrue);
      expect(due(last: now.subtract(const Duration(hours: 2))), isTrue);
    });

    test('playback forces a sync, but never past the other conditions', () {
      final DateTime fresh = now.subtract(const Duration(seconds: 5));
      expect(due(last: fresh), isFalse);
      expect(due(last: fresh, force: true), isTrue);
      expect(due(force: true, authenticated: false), isFalse);
      expect(due(force: true, autoSync: false), isFalse);
      expect(due(force: true, busy: true), isFalse);
      expect(due(force: true, initialized: false), isFalse);
    });

    test('a guest, a disabled switch or a busy core never auto-syncs', () {
      expect(due(authenticated: false), isFalse);
      expect(due(autoSync: false), isFalse);
      expect(due(busy: true), isFalse);
      expect(due(initialized: false), isFalse);
    });

    test('moving an addon builds the order the core expects', () {
      expect(stremioMovedAddonOrder(4, 2, -1), <int>[0, 2, 1, 3]);
      expect(stremioMovedAddonOrder(4, 1, 1), <int>[0, 2, 1, 3]);
      expect(stremioMovedAddonOrder(3, 0, 1), <int>[1, 0, 2]);
      expect(stremioMovedAddonOrder(3, 2, -2), <int>[2, 0, 1]);
      expect(stremioMovedAddonOrder(3, 0, -1), isNull);
      expect(stremioMovedAddonOrder(3, 2, 1), isNull);
      expect(stremioMovedAddonOrder(3, 3, -1), isNull);
      expect(stremioMovedAddonOrder(0, 0, 1), isNull);
    });

    test('a gated-off hub does nothing', () async {
      final StremioSessionHub hub = StremioSessionHub.forTesting(
        gate: () => false,
      );
      addTearDown(hub.disposeForTesting);
      expect(hub.initialized, isFalse);
      expect(hub.client, isNull);
      await hub.syncIfAutoSyncDue(forceAfterPlayback: true);
      expect(hub.lastSyncedAt, isNull);
    });

    test('the shelf cache is bounded, expires and ignores stale epochs', () {
      DateTime clock = DateTime.utc(2026, 6, 1);
      final StremioSessionHub hub = StremioSessionHub.forTesting(
        now: () => clock,
      );
      addTearDown(hub.disposeForTesting);
      const List<MediaItem> items = <MediaItem>[
        MediaItem(id: 'tt1', type: 'movie', name: 'One'),
      ];
      final int epoch = hub.epoch;
      expect(hub.putShelf(epoch, 'a|movie|top', items), isTrue);
      expect(hub.shelf('a|movie|top'), same(items));
      expect(hub.putShelf(epoch - 1, 'b|movie|top', items), isFalse);
      expect(hub.shelf('b|movie|top'), isNull);

      clock = clock.add(kStremioShelfTtl + const Duration(seconds: 1));
      expect(hub.shelf('a|movie|top'), isNull);

      clock = DateTime.utc(2026, 6, 1);
      for (int i = 0; i < kStremioShelfCacheLimit + 5; i++) {
        hub.putShelf(epoch, 'c$i|movie|top', items);
      }
      expect(hub.shelf('c0|movie|top'), isNull);
      expect(hub.shelf('c${kStremioShelfCacheLimit + 4}|movie|top'), isNotNull);

      hub.clearShelves();
      expect(hub.shelf('c${kStremioShelfCacheLimit + 4}|movie|top'), isNull);
      expect(hub.epoch, greaterThan(epoch));
    });

    test('an error is described without any value', () {
      expect(
        describeStremioError(const StremioException('credentials')),
        contains('email'),
      );
      expect(
        describeStremioError(StateError('https://secret.example')),
        isNot(contains('secret')),
      );
    });

    test(
      'audio language memory persists valid codes and rejects und/empty',
      () async {
        final _Storage storage = _Storage();
        final StremioSourceMemory memory = StremioSourceMemory(
          read: storage.read,
          write: storage.write,
        );
        await memory.recordAudioLanguage('tt1', 'und', season: 1);
        await memory.recordAudioLanguage('tt1', '', season: 1);
        await memory.recordAudioLanguage('tt1', 'Unknown language', season: 1);
        expect(memory.lookupAudioLanguage('tt1', season: 1), isNull);

        await memory.recordAudioLanguage('tt1', 'jpn', season: 1);
        expect(memory.lookupAudioLanguage('tt1', season: 1), 'ja');

        final StremioSourceMemory reloaded = StremioSourceMemory(
          read: storage.read,
          write: storage.write,
        );
        await reloaded.load();
        expect(reloaded.lookupAudioLanguage('tt1', season: 1), 'ja');
        expect(reloaded.lookupAudioLanguage('tt1', season: 2), 'ja');
      },
    );

    test(
      'VideoSubtitleSourcePriority defaults to externalFirst and is portable',
      () {
        expect(
          VideoSubtitleSourcePriority.fromStorage(null),
          VideoSubtitleSourcePriority.externalFirst,
        );
        expect(
          VideoSubtitleSourcePriority.fromStorage('unknown_value'),
          VideoSubtitleSourcePriority.externalFirst,
        );
        expect(
          VideoSubtitleSourcePriority.fromStorage('external_first'),
          VideoSubtitleSourcePriority.externalFirst,
        );
        expect(
          VideoSubtitleSourcePriority.fromStorage('embedded_first'),
          VideoSubtitleSourcePriority.embeddedFirst,
        );
        expect(
          VideoSubtitleSourcePriority.fromStorage(
            VideoSubtitleSourcePriority.embeddedFirst.storageValue,
          ),
          VideoSubtitleSourcePriority.embeddedFirst,
        );
        expect(
          PortableSettingsPolicy.isPortable('video_subtitle_source_priority'),
          isTrue,
        );
      },
    );
  });
}

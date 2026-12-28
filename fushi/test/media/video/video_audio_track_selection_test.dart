import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/video_audio_track_selection.dart';

void main() {
  group('parseMpvTrackListJson', () {
    test('parses container audio and subtitle tracks with ordinals', () {
      final String json = jsonEncode(<Map<String, Object?>>[
        <String, Object?>{
          'id': 1,
          'type': 'video',
          'codec': 'hevc',
          'default': true,
        },
        <String, Object?>{
          'id': 1,
          'type': 'audio',
          'lang': 'eng',
          'title': 'English Commentary',
          'demux-channel-count': 2,
          'demux-channels': 'stereo',
        },
        <String, Object?>{
          'id': 2,
          'type': 'audio',
          'title': 'Japanese Original 5.1',
          'demux-channel-count': 6,
          'demux-channels': '5.1',
          'default': true,
        },
        <String, Object?>{
          'id': 1,
          'type': 'sub',
          'lang': 'eng',
          'codec': 'subrip',
          'default': true,
        },
        <String, Object?>{
          'id': 2,
          'type': 'sub',
          'lang': 'pob',
          'codec': 'hdmv_pgs_subtitle',
          'image': true,
          'external': false,
        },
        <String, Object?>{
          'id': 3,
          'type': 'sub',
          'lang': 'spa',
          'external': true,
        },
      ]);

      final List<MpvTrackInfo> parsed = parseMpvTrackListJson(json);
      final List<MpvTrackInfo> subs = extractContainerSubtitleTracksFromMpv(
        parsed,
      );
      expect(subs, hasLength(2));
      expect(subs[0].containerOrdinal, 0);
      expect(subs[0].isTextSubtitle, isTrue);
      expect(subs[1].containerOrdinal, 1);
      expect(subs[1].isGraphicSubtitle, isTrue);
    });
  });

  group('audio language cascade and validation', () {
    test('rejects und, Unknown language, and empty values', () {
      expect(isValidRememberableAudioLanguage(null), isFalse);
      expect(isValidRememberableAudioLanguage(''), isFalse);
      expect(isValidRememberableAudioLanguage('und'), isFalse);
      expect(isValidRememberableAudioLanguage('Unknown language'), isFalse);
      expect(isValidRememberableAudioLanguage('jpn'), isTrue);
      expect(isValidRememberableAudioLanguage('pt-BR'), isTrue);
    });

    test(
      'cascades remembered -> Preferred audio -> Default content language',
      () {
        expect(
          resolveEffectiveAudioPreferredLanguages(
            seriesRememberedLang: 'ja',
            audioPreferredLanguagesPref: 'pt-br, en',
            defaultContentLanguage: 'es',
          ),
          <String>['ja', 'pt-br', 'en', 'es'],
        );
        // Ignores invalid remembered language
        expect(
          resolveEffectiveAudioPreferredLanguages(
            seriesRememberedLang: 'und',
            audioPreferredLanguagesPref: '',
            defaultContentLanguage: 'ja',
          ),
          <String>['ja'],
        );
      },
    );

    test('expands mpv alang aliases and detects rawConf overrides', () {
      expect(buildMpvAlangProperty(<String>['ja', 'pt-br']), contains('jpn'));
      expect(buildMpvAlangProperty(<String>['ja', 'pt-br']), contains('pob'));

      final overrides = inspectMpvRawConfAudioOverrides('''
        # comment with aid=1
        alang=jpn,eng
        volume-max=150
      ''');
      expect(overrides.hasAid, isFalse);
      expect(overrides.hasAlang, isTrue);
    });
  });

  group('pickBestAudioTrack and formatting', () {
    test('avoids Commentary and Audio Description tracks', () {
      const List<MpvTrackInfo> tracks = <MpvTrackInfo>[
        MpvTrackInfo(
          id: '1',
          type: 'audio',
          lang: 'eng',
          title: 'Director Commentary',
          isDefault: true,
        ),
        MpvTrackInfo(
          id: '2',
          type: 'audio',
          lang: 'eng',
          title: 'English AD',
          channels: 2,
        ),
        MpvTrackInfo(
          id: '3',
          type: 'audio',
          lang: 'eng',
          title: 'Surround',
          channels: 6,
        ),
      ];
      final MpvTrackInfo? picked = pickBestAudioTrack(tracks, <String>['en']);
      expect(picked?.id, '3');
    });

    test('infers language from title when lang metadata is absent', () {
      const List<MpvTrackInfo> tracks = <MpvTrackInfo>[
        MpvTrackInfo(id: '1', type: 'audio', lang: 'eng', title: 'English'),
        MpvTrackInfo(id: '2', type: 'audio', title: 'Japanese (Original)'),
      ];
      final MpvTrackInfo? picked = pickBestAudioTrack(tracks, <String>['ja']);
      expect(picked?.id, '2');
    });

    test('formats clean readable audio labels without raw ISO codes', () {
      expect(
        formatAudioTrackLabel(
          lang: 'eng',
          channels: 6,
          channelLayout: '5.1',
          fallbackId: '1',
        ),
        'English · 5.1',
      );
      expect(
        formatAudioTrackLabel(lang: 'jpn', title: 'Original', fallbackId: '2'),
        'Japanese · Original',
      );
      expect(
        formatAudioTrackLabel(lang: 'pob', channels: 2, fallbackId: '3'),
        'Portuguese (Brazil) · Stereo',
      );
      expect(
        formatAudioTrackLabel(lang: 'und', fallbackId: '1', trackNumber: 1),
        'Audio 1',
      );
      expect(
        formatAudioTrackLabel(
          lang: '',
          title: '',
          channels: 6,
          channelLayout: '5.1',
          fallbackId: '1',
          trackNumber: 1,
        ),
        'Audio 1 · 5.1',
      );
      expect(
        formatAudioTrackLabel(
          lang: null,
          title: 'Unknown language',
          channels: 2,
          fallbackId: '2',
          trackNumber: 2,
        ),
        'Audio 2 · Stereo',
      );
    });

    test('never switches audio when video has <=1 track or no match', () {
      const MpvTrackInfo single = MpvTrackInfo(
        id: '1',
        type: 'audio',
        lang: 'jpn',
      );
      const MpvTrackInfo second = MpvTrackInfo(
        id: '2',
        type: 'audio',
        lang: 'eng',
      );
      expect(
        shouldSwitchAudioTrack(
          totalAudioTracks: 1,
          best: single,
          currentAid: '2',
        ),
        isFalse,
      );
      expect(
        shouldSwitchAudioTrack(
          totalAudioTracks: 2,
          best: null,
          currentAid: '1',
        ),
        isFalse,
      );
      expect(
        shouldSwitchAudioTrack(
          totalAudioTracks: 2,
          best: single,
          currentAid: '1',
        ),
        isFalse,
      );
      expect(
        shouldSwitchAudioTrack(
          totalAudioTracks: 2,
          best: second,
          currentAid: '1',
        ),
        isTrue,
      );
    });
  });
}

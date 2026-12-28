import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/stremio/stremio_subtitle_tracks.dart';
import 'package:fushi_stremio/fushi_stremio.dart';

void main() {
  group('language normalization and display names', () {
    test('normalizes Stremio/ISO codes and regional variants', () {
      expect(normalizeSubtitleLanguageCode('pb'), 'pt-br');
      expect(normalizeSubtitleLanguageCode('pt-BR'), 'pt-br');
      expect(normalizeSubtitleLanguageCode('pob'), 'pt-br');
      expect(normalizeSubtitleLanguageCode('bra'), 'pt-br');
      expect(normalizeSubtitleLanguageCode('por'), 'pt');
      expect(normalizeSubtitleLanguageCode('eng'), 'en');
      expect(normalizeSubtitleLanguageCode('en-US'), 'en');
      expect(normalizeSubtitleLanguageCode('jpn'), 'ja');
      expect(normalizeSubtitleLanguageCode('spa'), 'es');
      expect(normalizeSubtitleLanguageCode('es-419'), 'es-419');
      expect(normalizeSubtitleLanguageCode('chs'), 'zh-hans');
      expect(normalizeSubtitleLanguageCode('zho'), 'zh');
      expect(normalizeSubtitleLanguageCode('chi'), 'zh');
      expect(normalizeSubtitleLanguageCode('cht'), 'zh-hant');
      expect(normalizeSubtitleLanguageCode('und'), isNull);
      expect(normalizeSubtitleLanguageCode(''), isNull);
    });

    test('formats readable full names without raw ISO codes', () {
      expect(subtitleLanguageDisplayName('pob'), 'Portuguese (Brazil)');
      expect(subtitleLanguageDisplayName('eng'), 'English');
      expect(subtitleLanguageDisplayName('jpn'), 'Japanese');
      expect(subtitleLanguageDisplayName('cht'), 'Chinese (Traditional)');
      expect(subtitleLanguageDisplayName('chs'), 'Chinese (Simplified)');
      expect(subtitleLanguageDisplayName('es-419'), 'Spanish (Latin America)');
      expect(subtitleLanguageDisplayName('und'), 'Unknown language');
      expect(
        subtitleLanguageDisplayName(
          'und',
          fallbackTitle: 'Portuguese (Brazil) [SDH]',
        ),
        'Portuguese (Brazil)',
      );
    });
  });

  group('fair-share external subtitle quota', () {
    test('guarantees slots for ALL preferred languages before cap', () {
      final List<StremioSubtitle> addons = <StremioSubtitle>[
        for (int i = 0; i < 80; i++)
          StremioSubtitle(
            id: 'en-$i',
            lang: 'eng',
            url: 'https://subs.example/en/$i.srt',
            addonName: 'OpenSubtitles v3',
          ),
        for (int i = 0; i < 20; i++)
          StremioSubtitle(
            id: 'pt-$i',
            lang: 'pob',
            url: 'https://subs.example/pt/$i.srt',
            addonName: 'OpenSubtitles',
          ),
        for (int i = 0; i < 15; i++)
          StremioSubtitle(
            id: 'ja-$i',
            lang: 'jpn',
            url: 'https://subs.example/ja/$i.srt',
            addonName: 'Jimaku',
          ),
      ];

      final List<SelectedStremioExternalSubtitle> selected =
          selectStremioExternalSubtitles(
            inlineSubtitles: const <StremioSubtitle>[],
            addonSubtitles: addons,
            preferredLanguages: const <String>['en', 'pt-br', 'ja'],
            maxTracks: 64,
          );

      expect(selected.length, 64);
      final int enCount = selected
          .where(
            (SelectedStremioExternalSubtitle s) => s.canonicalLanguage == 'en',
          )
          .length;
      final int ptCount = selected
          .where(
            (SelectedStremioExternalSubtitle s) =>
                s.canonicalLanguage == 'pt-br',
          )
          .length;
      final int jaCount = selected
          .where(
            (SelectedStremioExternalSubtitle s) => s.canonicalLanguage == 'ja',
          )
          .length;
      expect(enCount, greaterThan(15));
      expect(ptCount, 20);
      expect(jaCount, 15);
    });
  });

  group('unified 2-line display rows and 4-group ordering', () {
    test('orders into 4 groups and numbers only identical duplicates', () {
      final List<StremioSubtitleCatalogTrack> container =
          <StremioSubtitleCatalogTrack>[
            const StremioSubtitleCatalogTrack(
              sourceKey: 'container:0',
              isEmbeddedContainer: true,
              isText: true,
              ordinalOrIndex: 0,
              rawLanguage: 'fra',
            ),
            const StremioSubtitleCatalogTrack(
              sourceKey: 'container:1',
              isEmbeddedContainer: true,
              isText: false,
              ordinalOrIndex: 1,
              rawLanguage: 'eng',
              codec: 'hdmv_pgs_subtitle',
            ),
            const StremioSubtitleCatalogTrack(
              sourceKey: 'container:2',
              isEmbeddedContainer: true,
              isText: true,
              ordinalOrIndex: 2,
              rawLanguage: 'eng',
              isForced: true,
            ),
            const StremioSubtitleCatalogTrack(
              sourceKey: 'container:3',
              isEmbeddedContainer: true,
              isText: true,
              ordinalOrIndex: 3,
              rawLanguage: 'eng',
              isHearingImpaired: true,
            ),
            const StremioSubtitleCatalogTrack(
              sourceKey: 'container:4',
              isEmbeddedContainer: true,
              isText: true,
              ordinalOrIndex: 4,
              rawLanguage: 'eng',
            ),
          ];

      final List<StremioSubtitleCatalogTrack> external =
          <StremioSubtitleCatalogTrack>[
            const StremioSubtitleCatalogTrack(
              sourceKey: 'embedded:0',
              isEmbeddedContainer: false,
              isText: true,
              ordinalOrIndex: 0,
              rawLanguage: 'spa',
              addonName: 'OpenSubtitles v3',
            ),
            const StremioSubtitleCatalogTrack(
              sourceKey: 'embedded:1',
              isEmbeddedContainer: false,
              isText: true,
              ordinalOrIndex: 1,
              rawLanguage: 'eng',
              addonName: 'OpenSubtitles v3',
            ),
            const StremioSubtitleCatalogTrack(
              sourceKey: 'embedded:2',
              isEmbeddedContainer: false,
              isText: true,
              ordinalOrIndex: 2,
              rawLanguage: 'eng',
              addonName: 'OpenSubtitles v3',
            ),
          ];

      final List<StremioSubtitleDisplayRow> rows =
          buildUnifiedSubtitleDisplayRows(
            containerTracks: container,
            externalTracks: external,
            preferredLanguages: const <String>['en'],
            priority: VideoSubtitleSourcePriority.embeddedFirst,
          );

      // Embedded-first group 0 (embedded preferred): Full -> SDH -> Forced -> PGS
      expect(rows[0].track.sourceKey, 'container:4');
      expect(rows[0].title, 'English');
      expect(rows[0].subtitle, 'Embedded');

      expect(rows[1].track.sourceKey, 'container:3');
      expect(rows[1].title, 'English · SDH');

      expect(rows[2].track.sourceKey, 'container:2');
      expect(rows[2].title, 'English · Forced');

      expect(rows[3].track.sourceKey, 'container:1');
      expect(rows[3].title, 'English · PGS');
      expect(rows[3].subtitle, 'Embedded · Image (pause for OCR)');

      // Group 1 (external preferred): numbered #1 / #2 ONLY for duplicates
      expect(rows[4].group, 1);
      expect(rows[4].title, 'English #1');
      expect(rows[4].subtitle, 'OpenSubtitles v3');
      expect(rows[5].title, 'English #2');

      // Group 2 (embedded other)
      expect(rows[6].group, 2);
      expect(rows[6].title, 'French');
      expect(rows[6].subtitle, 'Embedded');

      // Group 3 (external other)
      expect(rows[7].group, 3);
      expect(rows[7].title, 'Spanish');
      expect(rows[7].subtitle, 'OpenSubtitles v3');

      // Default external-first keeps both preferred groups at the top
      final List<StremioSubtitleDisplayRow> extRows =
          buildUnifiedSubtitleDisplayRows(
            containerTracks: container,
            externalTracks: external,
            preferredLanguages: const <String>['en'],
          );
      expect(extRows[0].group, 0);
      expect(extRows[0].track.isEmbeddedContainer, isFalse);
      expect(extRows[0].title, 'English #1');
      expect(extRows[1].group, 0);
      expect(extRows[1].title, 'English #2');
      expect(extRows[2].group, 1);
      expect(extRows[2].track.sourceKey, 'container:4');
      expect(extRows[6].group, 2);
      expect(extRows[6].title, 'Spanish');
      expect(extRows[7].group, 3);
      expect(extRows[7].title, 'French');
    });
  });

  group('unified auto-selection order and Forced/PGS guard', () {
    const StremioSubtitleCatalogTrack mkvFullEn = StremioSubtitleCatalogTrack(
      sourceKey: 'container:0',
      isEmbeddedContainer: true,
      isText: true,
      ordinalOrIndex: 0,
      rawLanguage: 'eng',
    );
    const StremioSubtitleCatalogTrack mkvSdhEn = StremioSubtitleCatalogTrack(
      sourceKey: 'container:1',
      isEmbeddedContainer: true,
      isText: true,
      ordinalOrIndex: 1,
      rawLanguage: 'eng',
      isHearingImpaired: true,
    );
    const StremioSubtitleCatalogTrack mkvForcedEn = StremioSubtitleCatalogTrack(
      sourceKey: 'container:2',
      isEmbeddedContainer: true,
      isText: true,
      ordinalOrIndex: 2,
      rawLanguage: 'eng',
      isForced: true,
    );
    const StremioSubtitleCatalogTrack mkvPgsEn = StremioSubtitleCatalogTrack(
      sourceKey: 'container:3',
      isEmbeddedContainer: true,
      isText: false,
      ordinalOrIndex: 3,
      rawLanguage: 'eng',
      codec: 'hdmv_pgs_subtitle',
    );
    const StremioSubtitleCatalogTrack addonFullEn = StremioSubtitleCatalogTrack(
      sourceKey: 'embedded:0',
      isEmbeddedContainer: false,
      isText: true,
      ordinalOrIndex: 0,
      rawLanguage: 'eng',
      addonName: 'OpenSubtitles v3',
    );
    const StremioSubtitleCatalogTrack addonSdhEn = StremioSubtitleCatalogTrack(
      sourceKey: 'embedded:1',
      isEmbeddedContainer: false,
      isText: true,
      ordinalOrIndex: 1,
      rawLanguage: 'eng',
      isHearingImpaired: true,
      addonName: 'OpenSubtitles v3',
    );
    const StremioSubtitleCatalogTrack addonForcedEn =
        StremioSubtitleCatalogTrack(
          sourceKey: 'embedded:2',
          isEmbeddedContainer: false,
          isText: true,
          ordinalOrIndex: 2,
          rawLanguage: 'eng',
          isForced: true,
          addonName: 'OpenSubtitles v3',
        );

    test('waits for addons when MKV only has Forced or PGS', () {
      final UnifiedAutoSubtitleDecision decision = pickUnifiedAutoSubtitleTrack(
        containerTracks: const <StremioSubtitleCatalogTrack>[
          mkvForcedEn,
          mkvPgsEn,
        ],
        externalTracks: const <StremioSubtitleCatalogTrack>[],
        preferredLanguages: const <String>['en'],
        addonsDone: false,
      );
      expect(decision.track, isNull);
      expect(decision.waitForAddons, isTrue);
    });

    test('picks addon Full over MKV Forced and PGS immediately', () {
      final UnifiedAutoSubtitleDecision decision = pickUnifiedAutoSubtitleTrack(
        containerTracks: const <StremioSubtitleCatalogTrack>[
          mkvForcedEn,
          mkvPgsEn,
        ],
        externalTracks: const <StremioSubtitleCatalogTrack>[addonFullEn],
        preferredLanguages: const <String>['en'],
        addonsDone: false,
        priority: VideoSubtitleSourcePriority.embeddedFirst,
      );
      expect(decision.track?.sourceKey, addonFullEn.sourceKey);
      expect(decision.tier, 3);
    });

    test(
      'embedded-first respects full hierarchy 1 -> 2 -> 3 -> 4 -> 5 -> 6 -> 7 -> 8',
      () {
        expect(
          pickUnifiedAutoSubtitleTrack(
            containerTracks: const <StremioSubtitleCatalogTrack>[
              mkvSdhEn,
              mkvFullEn,
            ],
            externalTracks: const <StremioSubtitleCatalogTrack>[addonFullEn],
            preferredLanguages: const <String>['en'],
            addonsDone: false,
            priority: VideoSubtitleSourcePriority.embeddedFirst,
          ).tier,
          1,
        );
        expect(
          pickUnifiedAutoSubtitleTrack(
            containerTracks: const <StremioSubtitleCatalogTrack>[mkvSdhEn],
            externalTracks: const <StremioSubtitleCatalogTrack>[addonFullEn],
            preferredLanguages: const <String>['en'],
            addonsDone: false,
            priority: VideoSubtitleSourcePriority.embeddedFirst,
          ).tier,
          2,
        );
        expect(
          pickUnifiedAutoSubtitleTrack(
            containerTracks: const <StremioSubtitleCatalogTrack>[mkvForcedEn],
            externalTracks: const <StremioSubtitleCatalogTrack>[addonSdhEn],
            preferredLanguages: const <String>['en'],
            addonsDone: true,
            priority: VideoSubtitleSourcePriority.embeddedFirst,
          ).tier,
          4,
        );
        expect(
          pickUnifiedAutoSubtitleTrack(
            containerTracks: const <StremioSubtitleCatalogTrack>[mkvForcedEn],
            externalTracks: const <StremioSubtitleCatalogTrack>[addonForcedEn],
            preferredLanguages: const <String>['en'],
            addonsDone: true,
            priority: VideoSubtitleSourcePriority.embeddedFirst,
          ).tier,
          5,
        );
        expect(
          pickUnifiedAutoSubtitleTrack(
            containerTracks: const <StremioSubtitleCatalogTrack>[mkvPgsEn],
            externalTracks: const <StremioSubtitleCatalogTrack>[addonForcedEn],
            preferredLanguages: const <String>['en'],
            addonsDone: true,
            priority: VideoSubtitleSourcePriority.embeddedFirst,
          ).tier,
          6,
        );
        expect(
          pickUnifiedAutoSubtitleTrack(
            containerTracks: const <StremioSubtitleCatalogTrack>[mkvPgsEn],
            externalTracks: const <StremioSubtitleCatalogTrack>[],
            preferredLanguages: const <String>['en'],
            addonsDone: true,
            priority: VideoSubtitleSourcePriority.embeddedFirst,
          ).tier,
          7,
        );
        // No preferred language configured -> pick default full MKV track only
        const StremioSubtitleCatalogTrack defaultFullJa =
            StremioSubtitleCatalogTrack(
              sourceKey: 'container:9',
              isEmbeddedContainer: true,
              isText: true,
              ordinalOrIndex: 9,
              rawLanguage: 'jpn',
              isDefault: true,
            );
        final UnifiedAutoSubtitleDecision noPref = pickUnifiedAutoSubtitleTrack(
          containerTracks: const <StremioSubtitleCatalogTrack>[
            mkvFullEn,
            defaultFullJa,
          ],
          externalTracks: const <StremioSubtitleCatalogTrack>[addonFullEn],
          preferredLanguages: const <String>[],
          addonsDone: true,
          priority: VideoSubtitleSourcePriority.embeddedFirst,
        );
        expect(noPref.tier, 8);
        expect(noPref.track?.sourceKey, 'container:9');
      },
    );

    test(
      'external-first waits without flicker and follows external -> embedded -> forced -> PGS',
      () {
        // Only embedded MKV & external SDH while addons still loading -> wait (no flicker)
        final UnifiedAutoSubtitleDecision waiting =
            pickUnifiedAutoSubtitleTrack(
              containerTracks: const <StremioSubtitleCatalogTrack>[mkvFullEn],
              externalTracks: const <StremioSubtitleCatalogTrack>[addonSdhEn],
              preferredLanguages: const <String>['en'],
              addonsDone: false,
            );
        expect(waiting.track, isNull);
        expect(waiting.waitForAddons, isTrue);

        // External Full arrives while addons still loading -> activates immediately!
        final UnifiedAutoSubtitleDecision extFullNow =
            pickUnifiedAutoSubtitleTrack(
              containerTracks: const <StremioSubtitleCatalogTrack>[mkvFullEn],
              externalTracks: const <StremioSubtitleCatalogTrack>[
                addonSdhEn,
                addonFullEn,
              ],
              preferredLanguages: const <String>['en'],
              addonsDone: false,
            );
        expect(extFullNow.tier, 1);
        expect(extFullNow.track?.sourceKey, addonFullEn.sourceKey);

        // After addonsDone: External SDH -> Embedded Full -> Embedded SDH -> Forced -> PGS
        expect(
          pickUnifiedAutoSubtitleTrack(
            containerTracks: const <StremioSubtitleCatalogTrack>[mkvFullEn],
            externalTracks: const <StremioSubtitleCatalogTrack>[addonSdhEn],
            preferredLanguages: const <String>['en'],
            addonsDone: true,
          ).track?.sourceKey,
          addonSdhEn.sourceKey,
        );
        expect(
          pickUnifiedAutoSubtitleTrack(
            containerTracks: const <StremioSubtitleCatalogTrack>[mkvFullEn],
            externalTracks: const <StremioSubtitleCatalogTrack>[addonForcedEn],
            preferredLanguages: const <String>['en'],
            addonsDone: true,
          ).track?.sourceKey,
          mkvFullEn.sourceKey,
        );
        expect(
          pickUnifiedAutoSubtitleTrack(
            containerTracks: const <StremioSubtitleCatalogTrack>[mkvSdhEn],
            externalTracks: const <StremioSubtitleCatalogTrack>[addonForcedEn],
            preferredLanguages: const <String>['en'],
            addonsDone: true,
          ).track?.sourceKey,
          mkvSdhEn.sourceKey,
        );
        expect(
          pickUnifiedAutoSubtitleTrack(
            containerTracks: const <StremioSubtitleCatalogTrack>[mkvPgsEn],
            externalTracks: const <StremioSubtitleCatalogTrack>[addonForcedEn],
            preferredLanguages: const <String>['en'],
            addonsDone: true,
          ).track?.sourceKey,
          addonForcedEn.sourceKey,
        );
        expect(
          pickUnifiedAutoSubtitleTrack(
            containerTracks: const <StremioSubtitleCatalogTrack>[mkvPgsEn],
            externalTracks: const <StremioSubtitleCatalogTrack>[],
            preferredLanguages: const <String>['en'],
            addonsDone: true,
          ).track?.sourceKey,
          mkvPgsEn.sourceKey,
        );
      },
    );
  });

  group('toast silencing, retry candidates, and embedded fallback', () {
    test(
      'silences remote decoded toast for Stremio and container tracks only',
      () {
        expect(
          shouldShowRemotePlayerDecodedSubtitleToast(
            isStremioClient: true,
            isContainerTrack: false,
          ),
          isFalse,
        );
        expect(
          shouldShowRemotePlayerDecodedSubtitleToast(
            isStremioClient: false,
            isContainerTrack: true,
          ),
          isFalse,
        );
        expect(
          shouldShowRemotePlayerDecodedSubtitleToast(
            isStremioClient: true,
            isContainerTrack: true,
          ),
          isFalse,
        );
        expect(
          shouldShowRemotePlayerDecodedSubtitleToast(
            isStremioClient: false,
            isContainerTrack: false,
          ),
          isTrue,
        );
      },
    );

    test(
      'ranks up to 3 external retry candidates in same preferred language and falls back to MKV',
      () {
        const StremioSubtitleCatalogTrack e1 = StremioSubtitleCatalogTrack(
          sourceKey: 'embedded:0',
          isEmbeddedContainer: false,
          isText: true,
          ordinalOrIndex: 0,
          rawLanguage: 'eng',
          addonName: 'Addon A',
        );
        const StremioSubtitleCatalogTrack e2 = StremioSubtitleCatalogTrack(
          sourceKey: 'embedded:1',
          isEmbeddedContainer: false,
          isText: true,
          ordinalOrIndex: 1,
          rawLanguage: 'eng',
          addonName: 'Addon B',
        );
        const StremioSubtitleCatalogTrack e3 = StremioSubtitleCatalogTrack(
          sourceKey: 'embedded:2',
          isEmbeddedContainer: false,
          isText: true,
          ordinalOrIndex: 2,
          rawLanguage: 'eng',
          isHearingImpaired: true,
          addonName: 'Addon C',
        );
        const StremioSubtitleCatalogTrack e4 = StremioSubtitleCatalogTrack(
          sourceKey: 'embedded:3',
          isEmbeddedContainer: false,
          isText: true,
          ordinalOrIndex: 3,
          rawLanguage: 'eng',
          addonName: 'Addon D',
        );
        const StremioSubtitleCatalogTrack otherLang =
            StremioSubtitleCatalogTrack(
              sourceKey: 'embedded:4',
              isEmbeddedContainer: false,
              isText: true,
              ordinalOrIndex: 4,
              rawLanguage: 'fra',
              addonName: 'Addon F',
            );
        const StremioSubtitleCatalogTrack mkvEn = StremioSubtitleCatalogTrack(
          sourceKey: 'container:0',
          isEmbeddedContainer: true,
          isText: true,
          ordinalOrIndex: 0,
          rawLanguage: 'eng',
        );

        final List<StremioSubtitleCatalogTrack> candidates =
            rankExternalSubtitleRetryCandidates(
              primary: e1,
              externalTracks: const <StremioSubtitleCatalogTrack>[
                e1,
                otherLang,
                e3,
                e2,
                e4,
              ],
              preferredLanguages: const <String>['en'],
            );
        expect(
          candidates
              .map((StremioSubtitleCatalogTrack c) => c.sourceKey)
              .toList(),
          <String>['embedded:0', 'embedded:1', 'embedded:3'],
        );

        final List<StremioSubtitleCatalogTrack> afterFirstFailed =
            rankExternalSubtitleRetryCandidates(
              primary: e2,
              externalTracks: const <StremioSubtitleCatalogTrack>[
                e1,
                e3,
                e2,
                e4,
              ],
              preferredLanguages: const <String>['en'],
              excludedSourceKeys: const <String>{'embedded:0'},
            );
        expect(
          afterFirstFailed
              .map((StremioSubtitleCatalogTrack c) => c.sourceKey)
              .toList(),
          <String>['embedded:1', 'embedded:3', 'embedded:2'],
        );

        final StremioSubtitleCatalogTrack? fallback =
            pickBestEmbeddedContainerFallbackTrack(
              containerTracks: const <StremioSubtitleCatalogTrack>[mkvEn],
              preferredLanguages: const <String>['en'],
              addonsDone: true,
            );
        expect(fallback?.sourceKey, 'container:0');
      },
    );
  });
}

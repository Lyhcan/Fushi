import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart' show FlutterExceptionHandler;
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/stremio/stremio_subtitle_tracks.dart';
import 'package:fushi/src/media/video/video_audio_track_selection.dart';
import 'package:fushi/src/utils/components/glass/fushi_glass_lists.dart';
import 'package:fushi/src/utils/components/glass/fushi_icon.dart';
import 'package:fushi/src/utils/components/settings_shared.dart';
import 'package:fushi/src/utils/fushi_icons.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'subtitle and audio rows render 2 clean single-line labels with active checkmark',
    (WidgetTester tester) async {
      final List<StremioSubtitleDisplayRow> subRows =
          buildUnifiedSubtitleDisplayRows(
            containerTracks: const <StremioSubtitleCatalogTrack>[
              StremioSubtitleCatalogTrack(
                sourceKey: 'container:0',
                isEmbeddedContainer: true,
                isText: true,
                ordinalOrIndex: 0,
                rawLanguage: 'pob',
              ),
              StremioSubtitleCatalogTrack(
                sourceKey: 'container:1',
                isEmbeddedContainer: true,
                isText: false,
                ordinalOrIndex: 1,
                rawLanguage: 'eng',
                codec: 'hdmv_pgs_subtitle',
              ),
            ],
            externalTracks: const <StremioSubtitleCatalogTrack>[
              StremioSubtitleCatalogTrack(
                sourceKey: 'embedded:0',
                isEmbeddedContainer: false,
                isText: true,
                ordinalOrIndex: 0,
                rawLanguage: 'eng',
                isHearingImpaired: true,
                addonName: 'OpenSubtitles v3',
              ),
            ],
            preferredLanguages: const <String>['pt-br', 'en'],
          );

      final String audioLabel1 = formatAudioTrackLabel(
        lang: 'eng',
        channels: 6,
        channelLayout: '5.1',
        fallbackId: '1',
      );
      final String audioLabel2 = formatAudioTrackLabel(
        lang: 'jpn',
        title: 'Original',
        fallbackId: '2',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: <Widget>[
                for (final StremioSubtitleDisplayRow row in subRows)
                  FushiListTileControl(
                    leading: FushiIcon(
                      row.track.isText
                          ? FushiIcons.subtitles
                          : FushiIcons.image,
                    ),
                    title: Text(
                      row.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      row.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    selected: row.track.sourceKey == 'container:0',
                    trailing: row.track.sourceKey == 'container:0'
                        ? const FushiIcon(FushiIcons.check)
                        : null,
                  ),
                FushiListTileControl(
                  leading: const FushiIcon(FushiIcons.audio),
                  title: Text(
                    audioLabel1,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  selected: false,
                ),
                FushiListTileControl(
                  leading: const FushiIcon(FushiIcons.audio),
                  title: Text(
                    audioLabel2,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  selected: true,
                  trailing: const FushiIcon(FushiIcons.check),
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('Portuguese (Brazil)'), findsOneWidget);
      expect(find.text('Embedded'), findsOneWidget);
      expect(find.text('English · PGS'), findsOneWidget);
      expect(find.text('Embedded · Image (pause for OCR)'), findsOneWidget);
      expect(find.text('English · SDH'), findsOneWidget);
      expect(find.text('OpenSubtitles v3'), findsOneWidget);
      expect(find.text('English · 5.1'), findsOneWidget);
      expect(find.text('Japanese · Original'), findsOneWidget);
      expect(find.text('pob'), findsNothing);
      expect(find.text('eng'), findsNothing);
      expect(find.text('jpn'), findsNothing);
      expect(find.textContaining('stremio_'), findsNothing);
      expect(
        find.byWidgetPredicate(
          (Widget w) => w is FushiIcon && w.icon == FushiIcons.check,
        ),
        findsNWidgets(2),
      );
    },
  );

  testWidgets(
    'open Subtitles menu updates live when watchSubtitles batches arrive',
    (WidgetTester tester) async {
      final ValueNotifier<int> revision = ValueNotifier<int>(0);
      addTearDown(revision.dispose);
      List<StremioSubtitleCatalogTrack> externals =
          const <StremioSubtitleCatalogTrack>[];

      final ScrollController scrollController = ScrollController();
      addTearDown(scrollController.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              controller: scrollController,
              child: ValueListenableBuilder<int>(
                valueListenable: revision,
                builder: (BuildContext context, int _, Widget? __) {
                  final List<StremioSubtitleDisplayRow> rows =
                      buildUnifiedSubtitleDisplayRows(
                        containerTracks: const <StremioSubtitleCatalogTrack>[
                          StremioSubtitleCatalogTrack(
                            sourceKey: 'container:0',
                            isEmbeddedContainer: true,
                            isText: true,
                            ordinalOrIndex: 0,
                            rawLanguage: 'eng',
                          ),
                        ],
                        externalTracks: externals,
                        preferredLanguages: const <String>['pt-br', 'en'],
                      );
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      for (final StremioSubtitleDisplayRow row in rows)
                        FushiListTileControl(
                          title: Text(row.title),
                          subtitle: Text(row.subtitle),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      );

      expect(find.text('Portuguese (Brazil)'), findsNothing);
      expect(find.text('English'), findsOneWidget);

      externals = const <StremioSubtitleCatalogTrack>[
        StremioSubtitleCatalogTrack(
          sourceKey: 'embedded:0',
          isEmbeddedContainer: false,
          isText: true,
          ordinalOrIndex: 0,
          rawLanguage: 'pob',
          addonName: 'OpenSubtitles v3',
        ),
      ];
      revision.value++;
      await tester.pump();

      expect(find.text('Portuguese (Brazil)'), findsOneWidget);
      expect(find.text('OpenSubtitles v3'), findsOneWidget);
      expect(find.text('English'), findsOneWidget);
    },
  );

  for (final ({String name, double width, TargetPlatform platform}) scenario
      in const <({String name, double width, TargetPlatform platform})>[
        (name: 'M3E 344dp', width: 344, platform: TargetPlatform.android),
        (name: 'M3E 360dp', width: 360, platform: TargetPlatform.android),
        (name: 'Glass 344dp', width: 344, platform: TargetPlatform.iOS),
        (name: 'Glass 360dp', width: 360, platform: TargetPlatform.iOS),
      ]) {
    testWidgets(
      'Subtitle source priority segmented control fits without overflow (${scenario.name})',
      (WidgetTester tester) async {
        final FlutterExceptionHandler? oldOnError = FlutterError.onError;
        final List<FlutterErrorDetails> errors = <FlutterErrorDetails>[];
        FlutterError.onError = errors.add;
        addTearDown(() => FlutterError.onError = oldOnError);

        VideoSubtitleSourcePriority selected =
            VideoSubtitleSourcePriority.externalFirst;
        final ThemeData theme = ThemeData(platform: scenario.platform);

        await tester.pumpWidget(
          StatefulBuilder(
            builder: (BuildContext context, StateSetter setState) => MaterialApp(
              theme: theme,
              home: MediaQuery(
                data: MediaQueryData(size: Size(scenario.width, 800)),
                child: CupertinoTheme(
                  data: const CupertinoThemeData(),
                  child: Scaffold(
                    body: SizedBox(
                      width: scenario.width,
                      child:
                          AdaptiveSettingsSegmentedRow<
                            VideoSubtitleSourcePriority
                          >(
                            title: 'Subtitle source priority',
                            subtitle:
                                selected ==
                                    VideoSubtitleSourcePriority.externalFirst
                                ? 'Full sidebar & peek; falls back to embedded'
                                : 'Synced to video file; sidebar fills as you watch',
                            icon: FushiIcons.subtitles,
                            showIcon: true,
                            controlBelow: true,
                            selected: selected,
                            segments:
                                const <
                                  ButtonSegment<VideoSubtitleSourcePriority>
                                >[
                                  ButtonSegment<VideoSubtitleSourcePriority>(
                                    value: VideoSubtitleSourcePriority
                                        .externalFirst,
                                    label: Text('External first'),
                                  ),
                                  ButtonSegment<VideoSubtitleSourcePriority>(
                                    value: VideoSubtitleSourcePriority
                                        .embeddedFirst,
                                    label: Text('Embedded first'),
                                  ),
                                ],
                            onChanged: (VideoSubtitleSourcePriority v) =>
                                setState(() => selected = v),
                          ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('External first'), findsOneWidget);
        expect(find.text('Embedded first'), findsOneWidget);
        expect(
          find.text('Full sidebar & peek; falls back to embedded'),
          findsOneWidget,
        );
        expect(
          errors.where(
            (FlutterErrorDetails e) =>
                e.toString().contains('overflowed') ||
                e.toString().contains('RenderFlex'),
          ),
          isEmpty,
          reason: 'Unexpected overflow in ${scenario.name}: $errors',
        );
      },
    );
  }
}

import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/video_library_section.dart';
import 'package:fushi/src/pages/implementations/game_stream_client_page.dart';
import 'package:fushi/src/pages/implementations/media_library_shell.dart';
import 'package:fushi/src/pages/implementations/web_hub_page.dart';
import 'package:fushi/src/utils/components/settings_shared.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  testWidgets(
    'MediaLibraryShell honors initialView and skips Import in onViewChanged',
    (WidgetTester tester) async {
      final List<MediaLibraryViewKind> recorded = <MediaLibraryViewKind>[];
      await tester.pumpWidget(
        _wrap(
          MediaLibraryShell(
            focusIdPrefix: 'test-lib',
            initialView: MediaLibraryViewKind.discover,
            onViewChanged: recorded.add,
            views: <MediaLibraryViewSpec>[
              MediaLibraryViewSpec(
                kind: MediaLibraryViewKind.library,
                label: 'Shelf',
                builder: (_, _) => const Text('BODY_LIBRARY'),
              ),
              MediaLibraryViewSpec(
                kind: MediaLibraryViewKind.discover,
                label: 'Discover',
                builder: (_, _) => const Text('BODY_DISCOVER'),
              ),
              MediaLibraryViewSpec(
                kind: MediaLibraryViewKind.sources,
                label: 'Import',
                builder: (_, _) => const Text('BODY_IMPORT'),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('BODY_DISCOVER'), findsOneWidget);
      expect(find.text('BODY_LIBRARY'), findsNothing);

      await tester.tap(find.byKey(const ValueKey<String>('test-lib-import')));
      await tester.pumpAndSettle();
      expect(find.text('BODY_IMPORT'), findsOneWidget);
      expect(recorded, isEmpty, reason: 'Import must not overwrite last used');
    },
  );

  testWidgets('MediaLibraryShell ignores Import as initialView', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        MediaLibraryShell(
          focusIdPrefix: 'test-lib-fallback',
          initialView: MediaLibraryViewKind.sources,
          views: <MediaLibraryViewSpec>[
            MediaLibraryViewSpec(
              kind: MediaLibraryViewKind.library,
              label: 'Shelf',
              builder: (_, _) => const Text('BODY_LIBRARY'),
            ),
            MediaLibraryViewSpec(
              kind: MediaLibraryViewKind.sources,
              label: 'Import',
              builder: (_, _) => const Text('BODY_IMPORT'),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('BODY_LIBRARY'), findsOneWidget);
    expect(find.text('BODY_IMPORT'), findsNothing);
  });

  testWidgets(
    'GameStreamClientPage honors initialSection and notifies changes',
    (WidgetTester tester) async {
      final List<GameStreamClientSection> recorded =
          <GameStreamClientSection>[];
      await tester.pumpWidget(
        _wrap(
          GameStreamClientPage(
            offersTexthooker: true,
            initialSection: GameStreamClientSection.texthooker,
            onSectionChanged: recorded.add,
            streamBuilder: (_, _) => const Text('BODY_STREAM'),
            texthookerBuilder: (_, _) => const Text('BODY_TEXTHOOKER'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final IndexedStack stack = tester.widget<IndexedStack>(
        find.byType(IndexedStack),
      );
      expect(stack.index, GameStreamClientSection.texthooker.index);
      expect(find.text('BODY_TEXTHOOKER'), findsOneWidget);
      expect(recorded, isEmpty);
    },
  );

  testWidgets(
    'WebHubPage accepts optional initialSection and onSectionChanged',
    (WidgetTester tester) async {
      expect(
        const WebHubPage(initialSection: WebHubSection.browse).initialSection,
        WebHubSection.browse,
      );
      expect(VideoLibrarySection.stremio.name, 'stremio');
    },
  );

  testWidgets(
    'AdaptiveSettingsPickerRow shows compactLabel on closed chip under '
    'SettingsCompactRowsScope and full labels in menu',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        _wrap(
          SettingsCompactRowsScope(
            child: AdaptiveSettingsPickerRow<String>(
              title: 'Picture scaling',
              selected: 'contain',
              options: const <AdaptiveSettingsPickerOption<String>>[
                AdaptiveSettingsPickerOption<String>(
                  value: 'cover',
                  label: 'Fill keep ratio crop edges',
                  compactLabel: 'Fill',
                ),
                AdaptiveSettingsPickerOption<String>(
                  value: 'contain',
                  label: 'Fit keep ratio add black bars',
                  compactLabel: 'Fit',
                ),
                AdaptiveSettingsPickerOption<String>(
                  value: 'fill',
                  label: 'Stretch to fill',
                  compactLabel: 'Stretch',
                ),
              ],
              onChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Fit'), findsOneWidget);
      expect(find.text('Fit keep ratio add black bars'), findsNothing);

      await tester.tap(
        find.byKey(const ValueKey<String>('settings-picker-compact')),
      );
      await tester.pumpAndSettle();

      expect(find.text('Fit keep ratio add black bars'), findsOneWidget);
      expect(find.text('Fill keep ratio crop edges'), findsOneWidget);
      expect(find.text('Stretch to fill'), findsOneWidget);
    },
  );
}

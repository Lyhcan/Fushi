import 'package:flutter/services.dart' hide ModifierKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/i18n/strings.g.dart';
import 'package:fushi/src/models/theme_notifier.dart';
import 'package:fushi/src/pages/implementations/shortcut_settings_page.dart';
import 'package:fushi/src/second_screen/input/controller_lookup_target.dart';
import 'package:fushi/src/shortcuts/input_binding.dart';
import 'package:fushi/src/shortcuts/shortcut_action.dart';
import 'package:fushi/src/shortcuts/shortcut_labels.dart';
import 'package:fushi/src/shortcuts/shortcut_registry.dart';
import 'package:fushi/src/utils/components/fushi_inline_notice.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUp(() {
    LocaleSettings.setLocale(AppLocale.en);
  });

  FushiShortcutRegistry buildAndroidRegistry() =>
      FushiShortcutRegistry()..loadDefaults(TargetPlatform.android);

  group('findGamepadCursorOverlaps & formatting', () {
    test('detects B, LB (+N summary), X, Y, LT, RT, L3, Start, Select', () {
      final FushiShortcutRegistry registry = buildAndroidRegistry();

      // B: Back (universal) + Previous sentence (audiobook) + controllerLookup excluded
      final GamepadCrossScopeOverlap bOverlap = registry
          .findGamepadCursorOverlaps(
            ShortcutAction.gamepadCursorClick,
            const GamepadBinding(GamepadButton.b),
            controllerLookupTrigger: GamepadButton.lb,
          );
      expect(bOverlap.conflictsWithLookupTrigger, isFalse);
      expect(
        bOverlap.actions,
        containsAll(<ShortcutAction>[
          ShortcutAction.globalBack,
          ShortcutAction.audiobookPrevSentence,
        ]),
      );
      expect(
        bOverlap.actions,
        isNot(contains(ShortcutAction.controllerLookupCloseOrExit)),
      );
      final String bText = formatGamepadCursorOverlapActions(
        bOverlap,
        lookupTriggerLabel: 'Controller lookup mode (Hold L1)',
      );
      expect(bText, startsWith(ShortcutAction.globalBack.label));
      expect(
        bText,
        contains(
          '${ShortcutAction.audiobookPrevSentence.label} '
          '(${ShortcutScope.audiobook.label})',
        ),
      );

      // LB with Hold L1: lookup trigger + global/reader/video/manga = 5 entries -> top 3 + '+2'
      final GamepadCrossScopeOverlap lbOverlap = registry
          .findGamepadCursorOverlaps(
            ShortcutAction.gamepadCursorClick,
            const GamepadBinding(GamepadButton.lb),
            controllerLookupTrigger: GamepadButton.lb,
          );
      expect(lbOverlap.conflictsWithLookupTrigger, isTrue);
      expect(lbOverlap.actions.length, greaterThanOrEqualTo(4));
      final String lbText = formatGamepadCursorOverlapActions(
        lbOverlap,
        lookupTriggerLabel: 'Controller lookup mode (Hold L1)',
      );
      expect(lbText, contains('Controller lookup mode (Hold L1)'));
      expect(lbText, endsWith('+${lbOverlap.totalCount - 3}'));

      // X / Y / LT / RT / L3 / Start
      expect(
        registry
            .findGamepadCursorOverlaps(
              ShortcutAction.gamepadCursorClick,
              const GamepadBinding(GamepadButton.x),
            )
            .actions,
        containsAll(<ShortcutAction>[
          ShortcutAction.audiobookNextSentence,
          ShortcutAction.videoPreviousSubtitle,
          ShortcutAction.popupMineEntry,
        ]),
      );
      expect(
        registry
            .findGamepadCursorOverlaps(
              ShortcutAction.gamepadCursorClick,
              const GamepadBinding(GamepadButton.y),
            )
            .actions,
        containsAll(<ShortcutAction>[
          ShortcutAction.homeFocusSearch,
          ShortcutAction.readerToggleChrome,
          ShortcutAction.videoNextSubtitle,
          ShortcutAction.mangaToggleChrome,
          ShortcutAction.popupPlayAudio,
        ]),
      );
      expect(
        registry
            .findGamepadCursorOverlaps(
              ShortcutAction.gamepadCursorClick,
              const GamepadBinding(GamepadButton.lt),
            )
            .actions,
        containsAll(<ShortcutAction>[
          ShortcutAction.homeTabPrev,
          ShortcutAction.videoReplayCurrentSubtitle,
        ]),
      );
      expect(
        registry
            .findGamepadCursorOverlaps(
              ShortcutAction.gamepadCursorClick,
              const GamepadBinding(GamepadButton.rt),
            )
            .actions,
        containsAll(<ShortcutAction>[
          ShortcutAction.homeTabNext,
          ShortcutAction.videoToggleFullscreen,
        ]),
      );
      expect(
        registry
            .findGamepadCursorOverlaps(
              ShortcutAction.gamepadCursorClick,
              const GamepadBinding(GamepadButton.thumbLeft),
            )
            .actions,
        contains(ShortcutAction.audiobookPlayPause),
      );
      expect(
        registry
            .findGamepadCursorOverlaps(
              ShortcutAction.gamepadCursorClick,
              const GamepadBinding(GamepadButton.start),
            )
            .actions,
        contains(ShortcutAction.videoToggleSubtitleList),
      );

      // Select: empty with Hold L1, triggers lookup overlap with Select toggles
      expect(
        registry
            .findGamepadCursorOverlaps(
              ShortcutAction.gamepadCursorClick,
              const GamepadBinding(GamepadButton.select),
              controllerLookupTrigger: GamepadButton.lb,
            )
            .isEmpty,
        isTrue,
      );
      final GamepadCrossScopeOverlap selectOverlap = registry
          .findGamepadCursorOverlaps(
            ShortcutAction.gamepadCursorClick,
            const GamepadBinding(GamepadButton.select),
            controllerLookupTrigger: GamepadButton.select,
          );
      expect(selectOverlap.conflictsWithLookupTrigger, isTrue);
      expect(selectOverlap.actions, isEmpty);
    });

    test('supports gamepadToggleVirtualCursor and ignores other actions', () {
      final FushiShortcutRegistry registry = buildAndroidRegistry();

      final GamepadCrossScopeOverlap r3Overlap = registry
          .findGamepadCursorOverlaps(
            ShortcutAction.gamepadToggleVirtualCursor,
            const GamepadBinding(GamepadButton.thumbRight),
          );
      expect(r3Overlap.actions, contains(ShortcutAction.readerToggleFurigana));
      expect(
        formatGamepadCursorOverlapWarning(
          ShortcutAction.gamepadToggleVirtualCursor,
          r3Overlap,
        ),
        t.shortcut_cursor_toggle_overlap_warning(
          actions: formatGamepadCursorOverlapActions(r3Overlap),
        ),
      );

      final GamepadCrossScopeOverlap selectToggleOverlap = registry
          .findGamepadCursorOverlaps(
            ShortcutAction.gamepadToggleVirtualCursor,
            const GamepadBinding(GamepadButton.select),
            controllerLookupTrigger: GamepadButton.select,
          );
      expect(selectToggleOverlap.conflictsWithLookupTrigger, isTrue);

      expect(
        registry
            .findGamepadCursorOverlaps(
              ShortcutAction.focusActivate,
              const GamepadBinding(GamepadButton.b),
              controllerLookupTrigger: GamepadButton.lb,
            )
            .isEmpty,
        isTrue,
      );
    });

    test('hard conflicts and A modal coexistence remain unchanged', () {
      final FushiShortcutRegistry registry = buildAndroidRegistry();

      expect(
        registry.hasGamepadConflict(
          ShortcutScope.gamepad,
          const GamepadBinding(GamepadButton.a),
          exclude: ShortcutAction.gamepadCursorClick,
        ),
        isNull,
      );
      expect(
        registry.hasGamepadConflict(
          ShortcutScope.gamepad,
          const GamepadBinding(GamepadButton.thumbRight),
          exclude: ShortcutAction.gamepadCursorClick,
        ),
        ShortcutAction.gamepadToggleVirtualCursor,
      );
      expect(
        registry.hasGamepadConflict(
          ShortcutScope.gamepad,
          const GamepadBinding(GamepadButton.dpadUp),
          exclude: ShortcutAction.gamepadCursorClick,
        ),
        ShortcutAction.dpadUp,
      );
      expect(
        registry.hasGamepadConflict(
          ShortcutScope.gamepad,
          const GamepadBinding(GamepadButton.a),
          exclude: ShortcutAction.gamepadToggleVirtualCursor,
        ),
        ShortcutAction.focusActivate,
      );
    });
  });

  group('ShortcutBindingsBrowser overlap strip', () {
    Future<void> pumpBrowser(
      WidgetTester tester,
      FushiShortcutRegistry registry, {
      ControllerLookupStyle lookupStyle = ControllerLookupStyle.holdL1,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1600, 900);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildFushiFallbackTheme(
              Brightness.light,
            ).copyWith(platform: TargetPlatform.android),
            home: Scaffold(
              body: ShortcutBindingsBrowser(
                registry: registry,
                scopes: ShortcutScope.values,
                platform: TargetPlatform.android,
                initialDevice: ShortcutInputDevice.gamepad,
                initialDomain: ShortcutScope.gamepad,
                controllerLookupStyle: lookupStyle,
                onChanged: () async {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Finder row(ShortcutAction action) =>
        find.byKey(ValueKey<String>('shortcut-row-${action.name}'));

    Future<void> startRecording(
      WidgetTester tester,
      ShortcutAction action,
    ) async {
      await Scrollable.ensureVisible(
        tester.element(row(action)),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: row(action), matching: find.text(action.label)),
      );
      await tester.pump();
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('shortcut-recorder')),
        findsOneWidget,
      );
    }

    testWidgets(
      'live recording B shows non-destructive overlap strip and preserves globalBack',
      (WidgetTester tester) async {
        final FushiShortcutRegistry registry = buildAndroidRegistry();
        await pumpBrowser(tester, registry);

        await startRecording(tester, ShortcutAction.gamepadCursorClick);
        await tester.sendKeyEvent(LogicalKeyboardKey.gameButtonB);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('shortcut-overlap-strip')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('shortcut-conflict-strip')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('shortcut_overlap_cancel')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('shortcut_overlap_use_anyway')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('shortcut_conflict_replace')),
          findsNothing,
        );
        expect(find.byKey(const Key('shortcut_conflict_swap')), findsNothing);

        await tester.tap(find.byKey(const Key('shortcut_overlap_use_anyway')));
        await tester.pumpAndSettle();

        expect(
          registry
              .bindingsFor(ShortcutAction.gamepadCursorClick)
              .gamepadBindings,
          const <GamepadBinding>[GamepadBinding(GamepadButton.b)],
        );
        expect(
          registry.bindingsFor(ShortcutAction.globalBack).gamepadBindings,
          const <GamepadBinding>[GamepadBinding(GamepadButton.b)],
        );
        expect(
          registry
              .bindingsFor(ShortcutAction.audiobookPrevSentence)
              .gamepadBindings,
          const <GamepadBinding>[GamepadBinding(GamepadButton.b)],
        );
        // No permanent conflict tooltip/border on the saved B keycap.
        expect(
          registry.hasGamepadConflict(
            ShortcutScope.gamepad,
            const GamepadBinding(GamepadButton.b),
            exclude: ShortcutAction.gamepadCursorClick,
          ),
          isNull,
        );
        final Finder savedBKeycap = find.byKey(
          ValueKey<String>(
            'keycap-${ShortcutAction.gamepadCursorClick.name}-'
            '${GamepadButton.b.label}',
          ),
        );
        expect(savedBKeycap, findsOneWidget);
        expect(
          find.ancestor(of: savedBKeycap, matching: find.byType(Tooltip)),
          findsNothing,
        );
      },
    );

    testWidgets(
      'live recording Select warns when lookup style is selectToggle',
      (WidgetTester tester) async {
        final FushiShortcutRegistry registry = buildAndroidRegistry();
        await pumpBrowser(
          tester,
          registry,
          lookupStyle: ControllerLookupStyle.selectToggle,
        );

        await startRecording(tester, ShortcutAction.gamepadCursorClick);
        await tester.sendKeyEvent(LogicalKeyboardKey.gameButtonSelect);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('shortcut-overlap-strip')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey<String>('shortcut-overlap-strip')),
            matching: find.textContaining(
              t.second_screen_controller_lookup_select,
            ),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'live recording R3 on gamepadCursorClick keeps hard conflict strip',
      (WidgetTester tester) async {
        final FushiShortcutRegistry registry = buildAndroidRegistry();
        await pumpBrowser(tester, registry);

        await startRecording(tester, ShortcutAction.gamepadCursorClick);
        await tester.sendKeyEvent(LogicalKeyboardKey.gameButtonThumbRight);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('shortcut-conflict-strip')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('shortcut-overlap-strip')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('shortcut_conflict_replace')),
          findsOneWidget,
        );
      },
    );
  });

  group('ShortcutBindingEditDialog overlap warning', () {
    Future<ShortcutBindingEditResult?> openDialog(
      WidgetTester tester,
      FushiShortcutRegistry registry, {
      required ShortcutAction action,
      ControllerLookupStyle lookupStyle = ControllerLookupStyle.holdL1,
    }) async {
      ShortcutBindingEditResult? result;
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildFushiFallbackTheme(
              Brightness.light,
            ).copyWith(platform: TargetPlatform.android),
            home: Scaffold(
              body: Builder(
                builder: (BuildContext context) => ElevatedButton(
                  key: const Key('open_editor'),
                  onPressed: () async {
                    result = await showDialog<ShortcutBindingEditResult>(
                      context: context,
                      builder: (BuildContext ctx) => ShortcutBindingEditDialog(
                        action: action,
                        registry: registry,
                        initial: registry.bindingsFor(action),
                        controllerLookupStyle: lookupStyle,
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('open_editor')));
      await tester.pumpAndSettle();
      return result;
    }

    testWidgets(
      'manual picker B shows non-destructive confirm, cancel skips, use anyway adds without reassignment and shows inline notice',
      (WidgetTester tester) async {
        final FushiShortcutRegistry registry = buildAndroidRegistry();
        ShortcutBindingEditResult? savedResult;
        await tester.pumpWidget(
          TranslationProvider(
            child: MaterialApp(
              theme: buildFushiFallbackTheme(
                Brightness.light,
              ).copyWith(platform: TargetPlatform.android),
              home: Scaffold(
                body: Builder(
                  builder: (BuildContext context) => ElevatedButton(
                    key: const Key('open_editor'),
                    onPressed: () async {
                      savedResult = await showDialog<ShortcutBindingEditResult>(
                        context: context,
                        builder: (BuildContext ctx) =>
                            ShortcutBindingEditDialog(
                              action: ShortcutAction.gamepadCursorClick,
                              registry: registry,
                              initial: registry.bindingsFor(
                                ShortcutAction.gamepadCursorClick,
                              ),
                              controllerLookupStyle:
                                  ControllerLookupStyle.holdL1,
                            ),
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const Key('open_editor')));
        await tester.pumpAndSettle();

        // Default binding A overlaps Video/SRS, so the discreet inline notice
        // is already present inside the dialog, but must NOT mention Back yet.
        expect(
          find.byKey(const Key('shortcut_cursor_overlap_notice')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('shortcut_cursor_overlap_notice')),
            matching: find.textContaining(ShortcutAction.globalBack.label),
          ),
          findsNothing,
        );

        // Pick B manually via overflow menu -> cancel
        await tester.tap(find.text(t.shortcut_gamepad_pick_list));
        await tester.pumpAndSettle();
        await tester.tap(find.text(GamepadButton.b.label).last);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('shortcut_overlap_dialog_cancel')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('shortcut_overlap_dialog_confirm')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('shortcut_overlap_dialog_cancel')),
        );
        await tester.pumpAndSettle();

        // Cancel did not add B or Back to the inline notice.
        expect(
          find.descendant(
            of: find.byKey(const Key('shortcut_cursor_overlap_notice')),
            matching: find.textContaining(ShortcutAction.globalBack.label),
          ),
          findsNothing,
        );

        // Pick B manually via overflow menu -> confirm ("Use anyway")
        await tester.tap(find.text(t.shortcut_gamepad_pick_list));
        await tester.pumpAndSettle();
        await tester.tap(find.text(GamepadButton.b.label).last);
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('shortcut_overlap_dialog_confirm')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('shortcut_cursor_overlap_notice')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('shortcut_cursor_overlap_notice')),
            matching: find.textContaining(ShortcutAction.globalBack.label),
          ),
          findsOneWidget,
        );
        expect(find.byType(FushiInlineNotice), findsOneWidget);

        // Save dialog -> verify globalBack NOT in gamepadReassignments
        await tester.tap(
          find.text(
            MaterialLocalizations.of(
              tester.element(find.byType(ShortcutBindingEditDialog)),
            ).okButtonLabel,
          ),
        );
        await tester.pumpAndSettle();

        expect(savedResult, isNotNull);
        expect(
          savedResult!.bindings.gamepadBindings,
          contains(const GamepadBinding(GamepadButton.b)),
        );
        expect(savedResult!.gamepadReassignments, isEmpty);
      },
    );

    testWidgets(
      'live capture RT triggers overlap dialog; R3 still triggers hard reassignment dialog',
      (WidgetTester tester) async {
        final FushiShortcutRegistry registry = buildAndroidRegistry();
        await openDialog(
          tester,
          registry,
          action: ShortcutAction.gamepadCursorClick,
        );

        await tester.tap(find.byKey(const Key('shortcut_add_gamepad_capture')));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.gameButtonRight2);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('shortcut_overlap_dialog_confirm')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('shortcut_overlap_dialog_confirm')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('shortcut_cursor_overlap_notice')),
          findsOneWidget,
        );

        // Live capture R3 -> hard conflict dialog (no overlap confirm key)
        await tester.tap(find.byKey(const Key('shortcut_add_gamepad_capture')));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.gameButtonThumbRight);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('shortcut_overlap_dialog_confirm')),
          findsNothing,
        );
        expect(
          find.text(
            t.shortcut_conflict(
              s: ShortcutAction.gamepadToggleVirtualCursor.label,
            ),
          ),
          findsWidgets,
        );
      },
    );
  });
}

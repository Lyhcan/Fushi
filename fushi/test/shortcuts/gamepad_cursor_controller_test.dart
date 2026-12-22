import 'dart:async';
import 'dart:ui' show FlutterView;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/shortcuts/dictionary_popup_gamepad.dart';
import 'package:fushi/src/shortcuts/gamepad_analog_bridge.dart';
import 'package:fushi/src/shortcuts/gamepad_analog_surface_registry.dart';
import 'package:fushi/src/shortcuts/gamepad_cursor_controller.dart';
import 'package:fushi/src/shortcuts/gamepad_cursor_settings.dart';

class _FakeBridge extends GamepadAnalogBridge {
  _FakeBridge({this.nativeOverlay = false});
  final bool nativeOverlay;
  bool? lastVisible;
  int cancelCount = 0;
  int toggleCursorCalls = 0;
  final List<(GamepadSyntheticTouchAction, Offset, double)> syntheticTouches =
      <(GamepadSyntheticTouchAction, Offset, double)>[];
  void Function()? onDispatchHook;

  @override
  bool get supportsNativeSyntheticTouch => true;

  @override
  bool get supportsNativeCursorOverlay => nativeOverlay;

  @override
  void attach(GamepadAnalogBridgeListener listener) {}

  @override
  void detach(GamepadAnalogBridgeListener listener) {}

  @override
  void syncConfig({
    required bool enabled,
    required List<int> toggleKeyCodes,
    List<int> clickKeyCodes = const <int>[96],
    required bool shortcutCaptureActive,
    required bool rawInputClaimed,
    required bool suspendSelectForLookup,
    required bool cursorVisible,
    GamepadCursorActivationMode activationMode =
        GamepadCursorDefaults.activationMode,
    bool shortcutAutoHide = GamepadCursorDefaults.shortcutAutoHide,
    GamepadCursorStick cursorStick = GamepadCursorDefaults.cursorStick,
    double cursorSpeed = GamepadCursorDefaults.cursorSpeed,
    double deadzone = GamepadCursorDefaults.deadzone,
    int autoHideSeconds = 3,
    bool hoverLookup = GamepadCursorDefaults.hoverLookup,
  }) {}

  @override
  void toggleCursor() => toggleCursorCalls++;

  @override
  void setCursorVisible(bool visible) => lastVisible = visible;

  @override
  Future<void> dispatchSyntheticTouch({
    required GamepadSyntheticTouchAction action,
    required double logicalX,
    required double logicalY,
    required double dpr,
  }) async {
    onDispatchHook?.call();
    syntheticTouches.add((action, Offset(logicalX, logicalY), dpr));
  }

  @override
  void cancelSyntheticTouch() => cancelCount++;

  @override
  void setShortcutCaptureActive(bool active) {}

  @override
  void setSuspendToggle({
    required bool rawInputClaimed,
    required bool suspendSelectForLookup,
  }) {}
}

class _FakeEpubHost implements EpubAnalogSurfaceHost {
  _FakeEpubHost({required this.continuous, this.rect});
  bool continuous;
  Rect? rect;
  final List<Offset> scrolls = <Offset>[];
  final List<Offset> velocities = <Offset>[];
  int resets = 0;
  final List<Offset> hoverLookups = <Offset>[];

  @override
  bool get isContinuousMode => continuous;

  @override
  bool get isVerticalWritingMode => false;

  @override
  Rect? viewportRect() => rect;

  @override
  void scrollContinuousBy(double dx, double dy) => scrolls.add(Offset(dx, dy));

  @override
  void setAnalogScrollVelocity(double vx, double vy) =>
      velocities.add(Offset(vx, vy));

  @override
  void resetScrollQueue() => resets++;

  @override
  void lookupAtViewportPoint(Offset logicalPoint) =>
      hoverLookups.add(logicalPoint);
}

class _FakeVideoHost implements VideoAnalogSurfaceHost {
  _FakeVideoHost(this.clean);
  bool clean;
  @override
  bool get isCleanPlayback => clean;
  @override
  void lookupAtViewportPoint(Offset logicalPoint) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakeBridge bridge;
  late GamepadCursorController controller;

  setUp(() {
    bridge = _FakeBridge();
    controller = GamepadCursorController(bridge: bridge);
    controller.updateViewport(
      size: const Size(1080, 2340),
      devicePixelRatio: 3.0,
    );
    controller.start();
    DictionaryPopupGamepadRegistry.debugClear();
    ActiveVideoSidebarScrollRegistry.resetForTest();
    EpubAnalogSurfaceRegistry.resetForTest();
    VideoAnalogSurfaceRegistry.resetForTest();
  });

  tearDown(() {
    controller.stop();
    controller.resetForTest();
    DictionaryPopupGamepadRegistry.debugClear();
    ActiveVideoSidebarScrollRegistry.resetForTest();
    EpubAnalogSurfaceRegistry.resetForTest();
    VideoAnalogSurfaceRegistry.resetForTest();
  });

  test(
    '3 states: OFF, auto-wake on stick, shortcut toggle + shortcutAutoHide',
    () {
      // 1. OFF ignores stick & shortcut.
      controller.updateConfig(const GamepadCursorConfig(enabled: false));
      controller.onAnalogState(
        const GamepadAnalogSample(leftX: 0, leftY: 0, rightX: 1, rightY: 0),
      );
      expect(controller.visible, isFalse);
      controller.toggleByShortcut();
      expect(controller.visible, isFalse);

      // 2. Auto-wake on stick wakes immediately and shortcut also toggles.
      controller.updateConfig(
        const GamepadCursorConfig(
          enabled: true,
          activationMode: GamepadCursorActivationMode.autoWake,
        ),
      );
      controller.onAnalogState(
        const GamepadAnalogSample(leftX: 0, leftY: 0, rightX: 1, rightY: 0),
      );
      expect(controller.visible, isTrue);
      controller.onAnalogState(GamepadAnalogSample.zero);
      expect(controller.hasAutoHideTimer, isTrue);
      controller.toggleByShortcut();
      expect(controller.visible, isFalse);

      // 3. Shortcut toggle ignores stick bumps when stowed and keeps cursor on screen when shortcutAutoHide == false.
      controller.updateConfig(
        const GamepadCursorConfig(
          enabled: true,
          activationMode: GamepadCursorActivationMode.shortcutToggle,
          shortcutAutoHide: false,
        ),
      );
      controller.onAnalogState(
        const GamepadAnalogSample(leftX: 0, leftY: 0, rightX: 1, rightY: 0),
      );
      expect(controller.visible, isFalse);
      expect(controller.isTickerActive, isFalse);

      controller.toggleByShortcut();
      expect(controller.visible, isTrue);
      controller.onAnalogState(GamepadAnalogSample.zero);
      expect(controller.hasAutoHideTimer, isFalse);

      // Enabling shortcutAutoHide activates timer even in shortcutToggle mode.
      controller.updateConfig(
        const GamepadCursorConfig(
          enabled: true,
          activationMode: GamepadCursorActivationMode.shortcutToggle,
          shortcutAutoHide: true,
          autoHide: GamepadCursorAutoHide.twoSeconds,
        ),
      );
      expect(controller.hasAutoHideTimer, isTrue);
    },
  );

  test(
    '4-tier analog scroll priority: Popup > Sidebar > EPUB > Clean Video (neutral)',
    () {
      final List<double> popupScrolls = <double>[];
      final List<double> sidebarScrolls = <double>[];
      final _FakeEpubHost epub = _FakeEpubHost(
        continuous: true,
        rect: const Rect.fromLTWH(0, 0, 1080, 2340),
      );
      final _FakeVideoHost video = _FakeVideoHost(true);
      EpubAnalogSurfaceRegistry.attach(epub);
      VideoAnalogSurfaceRegistry.attach(video);
      final DictionaryPopupGamepadHooks popup = DictionaryPopupGamepadHooks(
        hasVisiblePopup: () => true,
        entryMove: (_) async {},
        mineFirstEntry: () async {},
        playFirstAudio: () async {},
        scrollBy: (double dy) async => popupScrolls.add(dy),
      );
      DictionaryPopupGamepadRegistry.push(popup);
      final Object sidebarOwner = Object();
      ActiveVideoSidebarScrollRegistry.attach(sidebarOwner, (double dy) {
        sidebarScrolls.add(dy);
        return true;
      });

      // Left stick scrolls (default cursorStick = right).
      controller.onAnalogState(
        const GamepadAnalogSample(leftX: 0, leftY: 1, rightX: 0, rightY: 0),
      );
      controller.stepFrame(0.05);
      expect(popupScrolls, isNotEmpty);
      expect(sidebarScrolls, isEmpty);
      expect(epub.scrolls, isEmpty);

      // Remove popup -> Sidebar wins.
      DictionaryPopupGamepadRegistry.pop(popup);
      controller.stepFrame(0.05);
      expect(sidebarScrolls, isNotEmpty);
      expect(epub.scrolls, isEmpty);

      // Remove sidebar -> EPUB continuous wins (via velocity loop, even with cursor hidden).
      ActiveVideoSidebarScrollRegistry.detach(sidebarOwner);
      controller.stepFrame(0.05);
      expect(epub.velocities, isNotEmpty);
      expect(epub.velocities.last.dy, greaterThan(0));

      // Releasing scroll stick stops EPUB velocity immediately (0 ms stop).
      final int resetsBefore = epub.resets;
      controller.onAnalogState(GamepadAnalogSample.zero);
      expect(epub.velocities.last, Offset.zero);
      expect(epub.resets, greaterThan(resetsBefore));

      // No EPUB, clean video playback -> strictly neutral (no error, no scroll).
      EpubAnalogSurfaceRegistry.detach(epub);
      controller.onAnalogState(
        const GamepadAnalogSample(leftX: 0, leftY: 1, rightX: 0, rightY: 0),
      );
      controller.stepFrame(0.05);
      expect(controller.visible, isFalse);
    },
  );

  test(
    'CoalescedAsyncScroller merges in-flight deltas and discards on clear()',
    () async {
      final List<Offset> dispatched = <Offset>[];
      Completer<void>? gate;
      final CoalescedAsyncScroller scroller = CoalescedAsyncScroller((
        double dx,
        double dy,
      ) {
        dispatched.add(Offset(dx, dy));
        gate = Completer<void>();
        return gate!.future;
      });

      scroller.add(0, 10);
      expect(dispatched, const <Offset>[Offset(0, 10)]);
      scroller.add(0, 15);
      scroller.add(0, 20);
      expect(dispatched.length, 1);
      expect(scroller.pendingDy, 35);

      // Clear discards queued delta immediately (0 ms stop on release).
      scroller.clear();
      expect(scroller.pendingDy, 0);
      gate!.complete();
      await Future<void>.delayed(Duration.zero);
      expect(dispatched.length, 1);
    },
  );

  test('hover lookup is strictly off by default', () {
    final _FakeEpubHost epub = _FakeEpubHost(
      continuous: true,
      rect: const Rect.fromLTWH(0, 0, 1080, 2340),
    );
    EpubAnalogSurfaceRegistry.attach(epub);
    controller.toggleByShortcut();
    controller.onAnalogState(
      const GamepadAnalogSample(leftX: 0, leftY: 0, rightX: 1, rightY: 0),
    );
    controller.stepFrame(0.05);
    expect(epub.hoverLookups, isEmpty);
  });

  test(
    'free cursor movement sends zero synthetic-touch IPC; A orders depth before DOWN',
    () async {
      bool depthActiveAtDown = false;
      bridge.onDispatchHook = () {
        if (bridge.syntheticTouches.isEmpty) {
          depthActiveAtDown = controller.isSyntheticTouchActive;
        }
      };

      controller.toggleByShortcut();
      controller.onAnalogState(
        const GamepadAnalogSample(leftX: 0, leftY: 0, rightX: 0.8, rightY: 0),
      );
      controller.stepFrame(1 / 120);
      controller.stepFrame(1 / 120);
      expect(bridge.syntheticTouches, isEmpty);

      // Pressing A sets _syntheticPointerDepth BEFORE dispatching DOWN.
      controller.onCursorPrimaryButton(true);
      expect(depthActiveAtDown, isTrue);
      expect(bridge.syntheticTouches.last.$1, GamepadSyntheticTouchAction.down);

      // Moving while A is held dispatches MOVE.
      controller.stepFrame(1 / 60);
      expect(bridge.syntheticTouches.last.$1, GamepadSyntheticTouchAction.move);

      // Releasing A dispatches UP and clears depth on completion.
      controller.onCursorPrimaryButton(false);
      await Future<void>.delayed(Duration.zero);
      expect(bridge.syntheticTouches.last.$1, GamepadSyntheticTouchAction.up);
      expect(controller.isSyntheticTouchActive, isFalse);
    },
  );

  test(
    'WebViewAnalogVelocityDriver suppresses steady duplicates, sends 150ms keepalive, and stops at 0ms',
    () async {
      final List<Offset> sent = <Offset>[];
      final WebViewAnalogVelocityDriver driver = WebViewAnalogVelocityDriver(
        onSend: (double vx, double vy) => sent.add(Offset(vx, vy)),
        keepaliveInterval: const Duration(milliseconds: 30),
      );
      driver.setVelocity(0, 300);
      driver.setVelocity(0, 300.5); // within epsilon -> suppressed
      expect(sent, const <Offset>[Offset(0, 300)]);

      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(sent.length, greaterThanOrEqualTo(2));
      expect(sent.first, const Offset(0, 300));
      expect(sent.last, const Offset(0, 300.5));

      driver.stop();
      expect(sent.last, Offset.zero);
      final int countAfterStop = sent.length;
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(sent.length, countAfterStop);
    },
  );

  testWidgets(
    'release-safe scrollFlutterAtPoint scrolls horizontal ListView and SingleChildScrollView without debugCreator',
    (WidgetTester tester) async {
      final ScrollController hListCtrl = ScrollController();
      final ScrollController hSingleCtrl = ScrollController();
      addTearDown(hListCtrl.dispose);
      addTearDown(hSingleCtrl.dispose);

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Column(
            children: <Widget>[
              SizedBox(
                height: 120,
                child: ListView(
                  controller: hListCtrl,
                  scrollDirection: Axis.horizontal,
                  children: List<Widget>.generate(
                    10,
                    (int i) => SizedBox(width: 200, child: Text('Item $i')),
                  ),
                ),
              ),
              SizedBox(
                height: 120,
                child: SingleChildScrollView(
                  controller: hSingleCtrl,
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: List<Widget>.generate(
                      10,
                      (int i) => SizedBox(width: 200, child: Text('Box $i')),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );

      final FlutterView view = tester.view;
      controller.updateViewport(
        size: view.physicalSize / view.devicePixelRatio,
        devicePixelRatio: view.devicePixelRatio,
        viewId: view.viewId,
      );

      expect(
        controller.scrollFlutterAtPointForTest(
          const Offset(100, 60),
          Axis.horizontal,
          120,
        ),
        isTrue,
      );
      expect(hListCtrl.offset, 120);

      expect(
        controller.scrollFlutterAtPointForTest(
          const Offset(100, 180),
          Axis.horizontal,
          90,
        ),
        isTrue,
      );
      expect(hSingleCtrl.offset, 90);
    },
  );

  test(
    'native cursor overlay mode delegates toggle/cursor motion, tracks FIFO synthetic pointer without bouncing touch IPC, and uses piggybacked scroll cursor coords',
    () {
      final _FakeBridge nativeBridge = _FakeBridge(nativeOverlay: true);
      final GamepadCursorController nativeCtrl = GamepadCursorController(
        bridge: nativeBridge,
      );
      addTearDown(() {
        nativeCtrl.stop();
        nativeCtrl.resetForTest();
      });
      nativeCtrl.updateViewport(
        size: const Size(1080, 2340),
        devicePixelRatio: 3.0,
      );
      nativeCtrl.start();

      // toggleByShortcut delegates straight to native bridge.
      nativeCtrl.toggleByShortcut();
      expect(nativeBridge.toggleCursorCalls, 1);
      expect(nativeCtrl.visible, isFalse);

      // Native shows cursor with exact position; no Flutter auto-hide timer runs.
      nativeCtrl.onCursorStateChanged(
        visible: true,
        position: const Offset(300, 500),
      );
      expect(nativeCtrl.visible, isTrue);
      expect(nativeCtrl.position, const Offset(300, 500));
      expect(nativeCtrl.hasAutoHideTimer, isFalse);

      // Primary button updates _syntheticPointerDepth WITHOUT bouncing dispatchSyntheticTouch back.
      nativeCtrl.onCursorPrimaryButton(true, position: const Offset(310, 510));
      expect(nativeCtrl.primaryPressed, isTrue);
      expect(nativeCtrl.isSyntheticTouchActive, isTrue);
      expect(nativeBridge.syntheticTouches, isEmpty);

      nativeCtrl.onCursorPrimaryButton(false, position: const Offset(320, 520));
      expect(nativeCtrl.primaryPressed, isFalse);
      expect(nativeCtrl.isSyntheticTouchActive, isFalse);
      expect(nativeBridge.syntheticTouches, isEmpty);

      // Scroll stick piggybacks exact cursor position for EPUB rect check.
      final _FakeEpubHost epub = _FakeEpubHost(
        continuous: true,
        rect: const Rect.fromLTWH(0, 0, 500, 1000),
      );
      EpubAnalogSurfaceRegistry.attach(epub);
      nativeCtrl.onAnalogState(
        const GamepadAnalogSample(
          leftX: 0,
          leftY: 1,
          rightX: 0,
          rightY: 0,
          cursorPosition: Offset(250, 400),
        ),
      );
      expect(nativeCtrl.position, const Offset(250, 400));
      expect(epub.velocities, isNotEmpty);
      expect(epub.velocities.last.dy, greaterThan(0));
      expect(nativeCtrl.isTickerActive, isFalse);

      // Physical D-pad hides cursor and preserves exact position for Round 2 handoff.
      nativeCtrl.onPhysicalDpadUsed(position: const Offset(410, 620));
      expect(nativeCtrl.visible, isFalse);
      expect(nativeCtrl.lastHiddenByDpadPosition, const Offset(410, 620));
    },
  );

  testWidgets(
    'EPUB continuous scroll with visible cursor keeps WebViewAnalogVelocityDriver active inside text AND on non-scrollable toolbar, while Flutter PopupRoute modal blocks leak',
    (WidgetTester tester) async {
      final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();
      final _FakeBridge nativeBridge = _FakeBridge(nativeOverlay: true);
      final GamepadCursorController nativeCtrl = GamepadCursorController(
        bridge: nativeBridge,
      );
      nativeCtrl.attachTickerProvider(tester);
      nativeCtrl.navigatorKey = navKey;
      addTearDown(() {
        nativeCtrl.detachTickerProvider();
        nativeCtrl.stop();
        nativeCtrl.resetForTest();
      });

      final ScrollController modalScrollCtrl = ScrollController();
      addTearDown(modalScrollCtrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          home: const Column(
            children: <Widget>[
              // Non-scrollable toolbar/margin above the EPUB viewport.
              SizedBox(height: 60, child: SizedBox.expand()),
              Expanded(child: SizedBox.expand()),
            ],
          ),
        ),
      );

      final FlutterView view = tester.view;
      final Size logical = view.physicalSize / view.devicePixelRatio;
      nativeCtrl.updateViewport(
        size: logical,
        devicePixelRatio: view.devicePixelRatio,
        viewId: view.viewId,
      );
      nativeCtrl.start();

      final _FakeEpubHost epub = _FakeEpubHost(
        continuous: true,
        rect: Rect.fromLTWH(0, 60, logical.width, logical.height - 60),
      );
      EpubAnalogSurfaceRegistry.attach(epub);

      // 1. Cursor visible INSIDE epubRect -> WebView velocity loop, Flutter ticker sleeping.
      nativeCtrl.onCursorStateChanged(
        visible: true,
        position: Offset(logical.width * 0.5, 200),
      );
      nativeCtrl.onAnalogState(
        const GamepadAnalogSample(
          leftX: 0,
          leftY: 1,
          rightX: 0,
          rightY: 0,
          cursorPosition: Offset(180, 200),
        ),
      );
      expect(epub.velocities, isNotEmpty);
      expect(epub.velocities.last.dy, greaterThan(0));
      expect(epub.scrolls, isEmpty);
      expect(nativeCtrl.isTickerActive, isFalse);

      // 2. Cursor visible OUTSIDE epubRect on non-scrollable top bar -> STILL WebView velocity loop.
      epub.velocities.clear();
      nativeCtrl.onAnalogState(GamepadAnalogSample.zero);
      epub.velocities.clear();
      nativeCtrl.onAnalogState(
        const GamepadAnalogSample(
          leftX: 0,
          leftY: 1,
          rightX: 0,
          rightY: 0,
          cursorPosition: Offset(100, 10),
        ),
      );
      expect(epub.velocities, isNotEmpty);
      expect(epub.velocities.last.dy, greaterThan(0));
      expect(epub.scrolls, isEmpty);
      expect(nativeCtrl.isTickerActive, isFalse);

      // Reset scroll before opening modal.
      nativeCtrl.onAnalogState(GamepadAnalogSample.zero);
      epub.velocities.clear();

      // 3. Flutter PopupRoute modal open above EPUB with cursor visible INSIDE epubRect.
      unawaited(
        showDialog<void>(
          context: navKey.currentContext!,
          builder: (BuildContext context) => Dialog(
            child: SizedBox(
              height: 200,
              child: ListView(
                controller: modalScrollCtrl,
                children: List<Widget>.generate(
                  30,
                  (int i) => SizedBox(height: 40, child: Text('Row $i')),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      nativeCtrl.onAnalogState(
        GamepadAnalogSample(
          leftX: 0,
          leftY: 1,
          rightX: 0,
          rightY: 0,
          cursorPosition: Offset(logical.width * 0.5, logical.height * 0.5),
        ),
      );
      expect(nativeCtrl.isTickerActive, isTrue);
      expect(epub.velocities, isEmpty);
      nativeCtrl.stepFrame(0.05);
      expect(modalScrollCtrl.offset, greaterThan(0));
      expect(epub.scrolls, isEmpty);
      expect(epub.velocities, isEmpty);

      // Stop ticker cleanly before disposing test widget tree.
      nativeCtrl.onAnalogState(GamepadAnalogSample.zero);
    },
  );
}

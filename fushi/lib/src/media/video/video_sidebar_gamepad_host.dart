import 'package:flutter/gestures.dart'
    show HitTestEntry, HitTestResult, HitTestTarget;
import 'package:flutter/rendering.dart' show RenderMetaData;
import 'package:material_ui/material_ui.dart';
import 'package:fushi/src/shortcuts/gamepad_cursor_controller.dart';

/// Hit-test tag attached via [MetaData] to visible sidebar rows so D-pad
/// handoff from the virtual cursor resolves the exact row under the cursor
/// in O(hit path) without `debugCreator` (100% `--profile`/`--release` safe).
class VideoSidebarRowHitTag {
  const VideoSidebarRowHitTag({required this.owner, required this.index});

  final Object owner;
  final int index;
}

/// Resolves the sidebar row index directly under [globalPos] for [owner].
int? hitTestVideoSidebarRowIndex({
  required Object owner,
  required Offset globalPos,
  int? viewId,
}) {
  final int? resolvedViewId =
      viewId ?? WidgetsBinding.instance.platformDispatcher.implicitView?.viewId;
  if (resolvedViewId == null) return null;
  final HitTestResult result = HitTestResult();
  WidgetsBinding.instance.hitTestInView(result, globalPos, resolvedViewId);
  for (final HitTestEntry<HitTestTarget> entry in result.path) {
    final HitTestTarget target = entry.target;
    if (target is RenderMetaData) {
      final dynamic meta = target.metaData;
      if (meta is VideoSidebarRowHitTag && identical(meta.owner, owner)) {
        return meta.index;
      }
    }
  }
  return null;
}

/// Contract implemented by a push-aside player sidebar (subtitles, live chat,
/// and future comments / chat tabs) so a game controller can browse rows,
/// page through content, trigger the primary action (A), and invoke the row's
/// secondary action (X: dictionary lookup / contextual menu) WITHOUT stealing
/// desktop keyboard focus from the video surface (preserving BUG-2040).
class VideoSidebarGamepadDelegate {
  const VideoSidebarGamepadDelegate({
    required this.onEnter,
    required this.onExit,
    required this.onMove,
    required this.onPage,
    required this.onActivate,
    required this.onSecondaryAction,
    this.onScrollBy,
    this.onSelectAtGlobalPosition,
  });

  /// Called when the sidebar opens in gamepad/traditional highlight mode or
  /// receives its first controller navigation input.
  final VoidCallback onEnter;

  /// Called when gamepad navigation yields (touch/mouse interaction or close).
  final VoidCallback onExit;

  /// Moves selection by [delta] rows (`-1` up, `+1` down). Returns whether
  /// the event was handled.
  final bool Function(int delta) onMove;

  /// Pages selection by [delta] screens (`-1` LB, `+1` RB). Returns whether
  /// the event was handled.
  final bool Function(int delta) onPage;

  /// Primary action (`A`): e.g. jump playback to the selected cue.
  final bool Function() onActivate;

  /// Secondary action (`X`): e.g. dictionary lookup on the selected line or
  /// opening its contextual menu.
  final bool Function() onSecondaryAction;

  /// Continuous 120 Hz analog scroll hook (`dy` logical pixels; positive scrolls
  /// toward later items). Implementations should pause auto-scroll/follow.
  final bool Function(double dy)? onScrollBy;

  /// Selects the row directly under [globalPos] without scrolling when handing
  /// off from the virtual cursor (`Opção B`). Returns `true` when focus landed
  /// on a newly selected row (consuming the 1st D-pad press); returns `false`
  /// when outside any row or when that exact row is already gamepad-selected.
  final bool Function(Offset globalPos)? onSelectAtGlobalPosition;
}

/// Controller owned by the player page and shared with whichever push-aside
/// sidebar tab is currently mounted.
///
/// Only one sidebar delegate is attached at a time; future Phase 3 tabs
/// (Comments, Chat) plug into the exact same controller without changing the
/// player's gamepad dispatch rules.
class VideoSidebarGamepadController extends ChangeNotifier {
  VideoSidebarGamepadDelegate? _delegate;
  bool _active = false;
  bool _disposed = false;

  /// Whether a sidebar panel is currently attached and ready for gamepad input.
  bool get isAttached => _delegate != null;

  /// Whether the attached sidebar is currently showing a gamepad row cursor.
  bool get isActive => _active && _delegate != null;

  /// Registers [delegate] as the active sidebar target.
  void attach(VideoSidebarGamepadDelegate delegate) {
    if (_disposed) return;
    _delegate = delegate;
    ActiveVideoSidebarScrollRegistry.attach(this, scrollBy);
    if (_active) {
      delegate.onEnter();
    }
    notifyListeners();
  }

  /// Unregisters [delegate] if it is still the active owner.
  void detach(VideoSidebarGamepadDelegate delegate) {
    if (!identical(_delegate, delegate)) return;
    _delegate = null;
    _active = false;
    ActiveVideoSidebarScrollRegistry.detach(this);
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Activates gamepad row selection on the attached sidebar (safe to call
  /// before mount: the flag is honoured immediately on [attach]).
  void enterGamepadMode() {
    if (_disposed || _active) return;
    _active = true;
    _delegate?.onEnter();
    notifyListeners();
  }

  /// Clears gamepad row selection (e.g. on touch/mouse input or sidebar close).
  void exitGamepadMode() {
    if (_disposed || !_active) return;
    _active = false;
    _delegate?.onExit();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _delegate = null;
    _active = false;
    ActiveVideoSidebarScrollRegistry.detach(this);
    super.dispose();
  }

  /// Continuous 120 Hz analog scroll delegated to the attached sidebar panel.
  bool scrollBy(double dy) {
    final VideoSidebarGamepadDelegate? delegate = _delegate;
    if (delegate == null || delegate.onScrollBy == null) return false;
    return delegate.onScrollBy!(dy);
  }

  /// Hands off the virtual cursor's global position to select the row directly
  /// underneath it (`Opção B`).
  bool selectAtGlobalPosition(Offset globalPos) {
    final VideoSidebarGamepadDelegate? delegate = _delegate;
    final bool Function(Offset globalPos)? handler =
        delegate?.onSelectAtGlobalPosition;
    if (handler == null) return false;
    final bool landed = handler(globalPos);
    if (!landed) return false;
    if (!_active) {
      _active = true;
      notifyListeners();
    }
    return true;
  }

  /// Moves selection by [delta] rows (`-1` up, `+1` down).
  bool moveSelection(int delta) {
    final VideoSidebarGamepadDelegate? delegate = _delegate;
    if (delegate == null) return false;
    if (!_active) {
      _active = true;
      delegate.onEnter();
      notifyListeners();
      return true;
    }
    return delegate.onMove(delta);
  }

  /// Pages selection by [delta] screens (`-1` LB, `+1` RB).
  bool pageSelection(int delta) {
    final VideoSidebarGamepadDelegate? delegate = _delegate;
    if (delegate == null) return false;
    if (!_active) {
      _active = true;
      delegate.onEnter();
      notifyListeners();
    }
    return delegate.onPage(delta);
  }

  /// Runs the primary action (`A`) on the selected row.
  bool activateSelection() {
    final VideoSidebarGamepadDelegate? delegate = _delegate;
    if (delegate == null) return false;
    if (!_active) {
      _active = true;
      delegate.onEnter();
      notifyListeners();
    }
    return delegate.onActivate();
  }

  /// Runs the secondary action (`X`: lookup / row menu) on the selected row.
  bool openSelectionAction() {
    final VideoSidebarGamepadDelegate? delegate = _delegate;
    if (delegate == null) return false;
    if (!_active) {
      _active = true;
      delegate.onEnter();
      notifyListeners();
    }
    return delegate.onSecondaryAction();
  }
}

/// Provides a [VideoSidebarGamepadController] to a push-aside player sidebar
/// subtree and clears the gamepad highlight when the user touches or clicks
/// inside the sidebar.
///
/// Layout-only wrapper: independent of Material / Cupertino design systems.
class VideoSidebarGamepadHost extends InheritedWidget {
  const VideoSidebarGamepadHost({
    super.key,
    required this.controller,
    required Widget child,
  }) : super(child: child);

  final VideoSidebarGamepadController controller;

  static VideoSidebarGamepadController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<VideoSidebarGamepadHost>()
      ?.controller;

  /// Convenience builder that wraps [child] with both the inherited host and a
  /// translucent pointer listener that yields gamepad selection on real touch
  /// or mouse interaction.
  static Widget wrap({
    required VideoSidebarGamepadController controller,
    required Widget child,
  }) {
    return VideoSidebarGamepadHost(
      controller: controller,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (PointerDownEvent event) {
          if (GamepadCursorController.instance.isSyntheticPointer(
            event.pointer,
          )) {
            return;
          }
          controller.exitGamepadMode();
        },
        child: child,
      ),
    );
  }

  @override
  bool updateShouldNotify(VideoSidebarGamepadHost oldWidget) =>
      !identical(oldWidget.controller, controller);
}

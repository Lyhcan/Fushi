import 'package:flutter/widgets.dart';

/// Semantic layout region for console-style directional focus navigation.
///
/// Design-system and layout-agnostic: shells (Material rail, Apple sidebar,
/// floating top chrome, mobile bottom bar) declare which role each subtree
/// plays so vertical and horizontal D-pad/arrow rules never depend on visual
/// widget types or nested [FocusTraversalGroup] structure.
enum FushiFocusPaneRole {
  /// Persistent left navigation rail or sidebar.
  navRail,

  /// Floating or pinned top chrome (section tabs, category pills, search bar,
  /// page header).
  topChrome,

  /// Primary page content (hero, shelves, grids, lists).
  content,

  /// Mobile portrait bottom navigation bar.
  bottomNav,
}

/// Marks a subtree as a [FushiFocusPaneRole] for directional focus routing.
class FushiFocusPane extends InheritedWidget {
  const FushiFocusPane({
    required this.role,
    required super.child,
    this.topChromeDepth = 0,
    this.onRevealChrome,
    super.key,
  });

  final FushiFocusPaneRole role;

  /// Stacking depth for [FushiFocusPaneRole.topChrome] rows (0 = outermost
  /// shell tab bar, 1 = nested category/filter bar, etc.). Used so horizontal
  /// movement stays on the same chrome row and vertical movement steps cleanly
  /// between stacked chrome rows even when a bar is mid-reveal.
  final int topChromeDepth;

  /// Optional callback to reveal this pane's chrome when focus enters it (e.g.
  /// pressing Up from content into a hidden MD3 floating chrome bar).
  final VoidCallback? onRevealChrome;

  /// Returns the nearest enclosing pane role without registering a dependency,
  /// or `null` when [context] is unmounted or outside any [FushiFocusPane].
  static FushiFocusPaneRole? roleOf(BuildContext context) {
    if (!context.mounted) return null;
    return context.getInheritedWidgetOfExactType<FushiFocusPane>()?.role;
  }

  /// Returns the nearest enclosing [topChromeDepth] without registering a
  /// dependency, or `0` when outside a [FushiFocusPane].
  static int topChromeDepthOf(BuildContext context) {
    if (!context.mounted) return 0;
    return context
            .getInheritedWidgetOfExactType<FushiFocusPane>()
            ?.topChromeDepth ??
        0;
  }

  /// Invokes [onRevealChrome] on every enclosing [FushiFocusPane] (and any
  /// enclosing [FushiChromeOcclusionScope]) without registering dependencies.
  static bool revealChromeOf(BuildContext context) {
    if (!context.mounted) return false;
    bool invoked = false;
    context.visitAncestorElements((Element element) {
      final Widget widget = element.widget;
      if (widget is FushiFocusPane && widget.onRevealChrome != null) {
        widget.onRevealChrome!();
        invoked = true;
      } else if (widget is FushiChromeOcclusionScope &&
          widget.onRevealTopChrome != null) {
        widget.onRevealTopChrome!();
        invoked = true;
      }
      return true;
    });
    return invoked;
  }

  @override
  bool updateShouldNotify(FushiFocusPane oldWidget) =>
      role != oldWidget.role ||
      topChromeDepth != oldWidget.topChromeDepth ||
      !identical(onRevealChrome, oldWidget.onRevealChrome);
}

/// Exposes live global-coordinate occlusion edges of floating top/bottom chrome
/// to descendants without creating rebuild dependencies (safe at 120 Hz touch
/// scroll: only queried in post-frame callbacks while focus ring is active or
/// during focus-driven scrolling).
class FushiChromeOcclusionScope extends InheritedWidget {
  const FushiChromeOcclusionScope({
    required super.child,
    this.topOcclusionGlobalY,
    this.bottomOcclusionGlobalY,
    this.onRevealTopChrome,
    super.key,
  });

  /// Returns the live bottom edge (global Y) of visible floating top chrome,
  /// or `null` when hidden/not occluding.
  final double? Function()? topOcclusionGlobalY;

  /// Returns the live top edge (global Y) of visible floating bottom chrome,
  /// or `null` when hidden/not occluding.
  final double? Function()? bottomOcclusionGlobalY;

  /// Reveals this scope's floating top chrome (e.g. MD3 auto-hidden bar).
  final VoidCallback? onRevealTopChrome;

  /// Maximum visible bottom edge (global Y) across all enclosing scopes,
  /// without registering any inherited dependency.
  static double? topOcclusionGlobalYOf(BuildContext context) {
    if (!context.mounted) return null;
    double? maxBottom;
    context.visitAncestorElements((Element element) {
      final Widget widget = element.widget;
      if (widget is FushiChromeOcclusionScope &&
          widget.topOcclusionGlobalY != null) {
        final double? value = widget.topOcclusionGlobalY!();
        if (value != null && (maxBottom == null || value > maxBottom!)) {
          maxBottom = value;
        }
      }
      return true;
    });
    return maxBottom;
  }

  /// Minimum visible top edge (global Y) across all enclosing scopes,
  /// without registering any inherited dependency.
  static double? bottomOcclusionGlobalYOf(BuildContext context) {
    if (!context.mounted) return null;
    double? minTop;
    context.visitAncestorElements((Element element) {
      final Widget widget = element.widget;
      if (widget is FushiChromeOcclusionScope &&
          widget.bottomOcclusionGlobalY != null) {
        final double? value = widget.bottomOcclusionGlobalY!();
        if (value != null && (minTop == null || value < minTop!)) {
          minTop = value;
        }
      }
      return true;
    });
    return minTop;
  }

  /// Invokes [onRevealTopChrome] on every enclosing scope without registering
  /// dependencies. Returns `true` if at least one callback ran.
  static bool revealTopChromeOf(BuildContext context) {
    if (!context.mounted) return false;
    bool invoked = false;
    context.visitAncestorElements((Element element) {
      final Widget widget = element.widget;
      if (widget is FushiChromeOcclusionScope &&
          widget.onRevealTopChrome != null) {
        widget.onRevealTopChrome!();
        invoked = true;
      }
      return true;
    });
    return invoked;
  }

  @override
  bool updateShouldNotify(FushiChromeOcclusionScope oldWidget) =>
      !identical(topOcclusionGlobalY, oldWidget.topOcclusionGlobalY) ||
      !identical(bottomOcclusionGlobalY, oldWidget.bottomOcclusionGlobalY) ||
      !identical(onRevealTopChrome, oldWidget.onRevealTopChrome);
}

/// Marks a horizontal strip/shelf (e.g. Stremio poster shelf, season chips,
/// video episode rail) so Left/Right stays strictly inside the shelf (with
/// lazy pre-scroll for virtualized lists) and only exits to
/// [FushiFocusPaneRole.navRail] from its start edge when
/// [allowLeftExitToNavRail] is true.
class FushiHorizontalFocusShelf extends InheritedWidget {
  const FushiHorizontalFocusShelf({
    required super.child,
    this.controller,
    this.itemCount,
    this.itemExtent,
    this.allowLeftExitToNavRail = true,
    super.key,
  });

  final ScrollController? controller;
  final int? itemCount;
  final double? itemExtent;
  final bool allowLeftExitToNavRail;

  static Element? elementOf(BuildContext context) {
    if (!context.mounted) return null;
    return context
        .getElementForInheritedWidgetOfExactType<FushiHorizontalFocusShelf>();
  }

  static FushiHorizontalFocusShelf? maybeOf(BuildContext context) {
    if (!context.mounted) return null;
    return context.getInheritedWidgetOfExactType<FushiHorizontalFocusShelf>();
  }

  @override
  bool updateShouldNotify(FushiHorizontalFocusShelf oldWidget) =>
      !identical(controller, oldWidget.controller) ||
      itemCount != oldWidget.itemCount ||
      itemExtent != oldWidget.itemExtent ||
      allowLeftExitToNavRail != oldWidget.allowLeftExitToNavRail;
}

/// Supplies an item's logical index inside its enclosing
/// [FushiHorizontalFocusShelf] for deterministic Left/Right stepping across
/// virtualized lists.
class FushiHorizontalFocusShelfItem extends InheritedWidget {
  const FushiHorizontalFocusShelfItem({
    required this.index,
    required super.child,
    super.key,
  });

  final int index;

  static int? indexOf(BuildContext context) {
    if (!context.mounted) return null;
    return context
        .getInheritedWidgetOfExactType<FushiHorizontalFocusShelfItem>()
        ?.index;
  }

  @override
  bool updateShouldNotify(FushiHorizontalFocusShelfItem oldWidget) =>
      index != oldWidget.index;
}

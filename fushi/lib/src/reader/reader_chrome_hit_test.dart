import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Marks a reader chrome region (bottom bar, floating toolbar, audiobook play
/// bar, status footer pill, top header, top progress pill) so touch gesture
/// surfaces yield direct taps and drags to interactive controls.
class ReaderTouchChromeRegion extends SingleChildRenderObjectWidget {
  const ReaderTouchChromeRegion({super.key, required super.child});

  static bool isRegion(HitTestTarget target) =>
      target is _RenderReaderTouchChromeRegion;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderReaderTouchChromeRegion();
}

class _RenderReaderTouchChromeRegion extends RenderProxyBox {}

/// Real hit-test check answering whether [globalPosition] in [viewId] lands on
/// reader chrome controls rather than the reading canvas / bottom trackpad.
bool readerPointerHitsChrome({
  required Offset globalPosition,
  required int viewId,
}) {
  final HitTestResult result = HitTestResult();
  RendererBinding.instance.hitTestInView(result, globalPosition, viewId);
  return hitPathIsReaderChrome(
    result.path.map((HitTestEntry entry) => entry.target),
  );
}

/// Pure predicate portion of [readerPointerHitsChrome].
bool hitPathIsReaderChrome(Iterable<HitTestTarget> targets) {
  for (final HitTestTarget target in targets) {
    if (ReaderTouchChromeRegion.isRegion(target)) return true;
    if (target is RenderSemanticsAnnotations &&
        target.properties.onTap != null) {
      return true;
    }
  }
  return false;
}

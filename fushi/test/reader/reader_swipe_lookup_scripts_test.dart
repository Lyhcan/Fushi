import 'package:fushi/src/reader/reader_swipe_lookup_scripts.dart';
import 'package:test/test.dart';

void main() {
  final String js = ReaderSwipeLookupScripts.source();

  test('exposes fixed 4-div translate3d pool without reflow APIs', () {
    expect(js, contains('window.fushiSwipeLookup'));
    expect(js, contains('var POOL_SIZE = 4;'));
    expect(js, contains('position:fixed;top:0;left:0'));
    expect(js, contains('will-change:transform'));
    expect(js, contains('translate3d('));
  });

  test('vertical-rl underline paints on the left (furigana-free) side', () {
    expect(js, contains('x = rect.left - thick - 1.5;'));
    expect(js, contains('ruby-position: over'));
  });

  test('CSS.highlights is strictly gated for text_color and BUG-3323', () {
    expect(js, contains("style === 'text_color'"));
    expect(js, contains('window.__fushiCssHighlightsSupported === true'));
    expect(js, contains('window.__fushiEnsureHighlightPaintable('));
    expect(js, contains("var HL_NAME = 'fushi-swipe-text';"));
    expect(
      js,
      contains(
        "var effectiveStyle = style === 'text_color' ? 'underline' : style;",
      ),
    );
  });

  test(
    'Lyrics integration handles ly-nosweep, _lySweepClearCue, and lyrics-blur',
    () {
      expect(js, contains("cueEl.classList.add('ly-nosweep')"));
      expect(js, contains('_lySweepClearCue(cueEl)'));
      expect(js, contains("document.body.classList.contains('lyrics-blur')"));
      expect(js, contains("cueEl.classList.add('revealed')"));
    },
  );

  test(
    'commitSelection clears stale DOM selection before building payload',
    () {
      final int commitIdx = js.indexOf('commitSelection: function');
      expect(commitIdx, isNonNegative);
      final String body = js.substring(commitIdx);
      final int clearIdx = body.indexOf('sel.clearSelection()');
      final int payloadIdx = body.indexOf('sel.buildSelectionPayload(cx, cy)');
      expect(clearIdx, isNonNegative);
      expect(payloadIdx, greaterThan(clearIdx));
    },
  );
}

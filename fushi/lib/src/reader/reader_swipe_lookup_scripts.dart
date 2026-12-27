import 'dart:convert';

/// Static 120 Hz Swipe-to-Lookup JS bridge for the EPUB WebView (`paginated`,
/// `continuous`, `vn`) and the Lyrics overlay WebView (`fushi_lyrics_webview`).
///
/// Key design properties (Phase R4a):
/// - **Zero Dart interpolation** in [source] so `ReaderScriptCompactor` can
///   compact and `node --check` the exact payload identically across modes.
/// - **Zero ImageReader / zero DOM reflow** during dragging: each sentence is
///   pre-measured once via `Range.getClientRects()` and rendered with a fixed
///   reused pool of 4 `position: fixed; transform: translate3d(...)` `<div>`s.
/// - **`vertical-rl` + `<ruby>` safety**:
///   - Offsets map via `fushiSelection.createWalker(...)` (skips `<rt>`/`<rp>`).
///   - Ruby base rects are clamped away from furigana annotations.
///   - `underline` in `vertical-rl` paints on the **left** (`under`) side of
///     the column, matching `reader_content_styles.dart` (`ruby-position: over`)
///     and `reader_selection_scripts.dart` (`MARKERS.underline`), free of `<rt>`.
/// - **`CSS.highlights` discipline**:
///   - Only `textColor` style may use `::highlight(fushi-swipe-text)`, and
///     strictly when `window.__fushiCssHighlightsSupported === true` (BUG-3343).
///   - Every text node passes through `window.__fushiEnsureHighlightPaintable`
///     BEFORE creating a `Range` (BUG-3323 / `reader_highlight_paintable_bug3277_test`).
///   - `pill`, `underline`, and `outline` never touch `CSS.highlights`
///     (avoids BUG-3886 / rounded corners limitations).
class ReaderSwipeLookupScripts {
  const ReaderSwipeLookupScripts._();

  static const String _kSource = r'''
if (typeof window.fushiSwipeLookup !== 'object' || !window.fushiSwipeLookup) {
  window.fushiSwipeLookup = (function() {
    var POOL_SIZE = 4;
    var HL_NAME = 'fushi-swipe-text';
    var STYLE_ID = 'fushi-swipe-hl-style';
    var POOL_ATTR = 'data-fushi-swipe-hl';

    var _pool = null;
    var _styleEl = null;
    var _state = {
      mode: 'epub',
      isVertical: false,
      sentence: '',
      segments: [],
      fullText: '',
      tokens: [],
      startNode: null,
      startOffset: 0,
      endNode: null,
      endOffset: 0,
      lyricsCueEl: null,
      lyricsCueIndex: -1,
      lyricsTextFragmentId: '',
      lyricsPrevNoSweep: false,
      lyricsPrevRevealed: false,
      lyricsBlurred: false,
      lastHighlightedIndex: -1
    };

    function _ensureStyle() {
      if (_styleEl && _styleEl.isConnected) return _styleEl;
      var existing = document.getElementById(STYLE_ID);
      if (existing) { _styleEl = existing; return existing; }
      var el = document.createElement('style');
      el.id = STYLE_ID;
      el.textContent =
        '::highlight(' + HL_NAME + ') {' +
        ' color: var(--fushi-swipe-text-color, #ffb300) !important;' +
        ' background-color: transparent;' +
        ' }';
      (document.head || document.documentElement).appendChild(el);
      _styleEl = el;
      return el;
    }

    function _ensurePool() {
      if (_pool && _pool.length === POOL_SIZE && _pool[0].isConnected) {
        return _pool;
      }
      var list = [];
      var root = document.documentElement || document.body;
      for (var i = 0; i < POOL_SIZE; i++) {
        var div = document.createElement('div');
        div.setAttribute(POOL_ATTR, '1');
        div.style.cssText =
          'position:fixed;top:0;left:0;width:0;height:0;' +
          'pointer-events:none;will-change:transform;z-index:2147483640;' +
          'display:none;box-sizing:border-box;margin:0;padding:0;' +
          'transform:translate3d(0,0,0);';
        root.appendChild(div);
        list.push(div);
      }
      _pool = list;
      return list;
    }

    function _hidePool() {
      if (!_pool) return;
      for (var i = 0; i < _pool.length; i++) {
        _pool[i].style.display = 'none';
      }
    }

    function _clearCssHighlight() {
      if (window.__fushiCssHighlightsSupported &&
          window.CSS && CSS.highlights &&
          typeof CSS.highlights.delete === 'function') {
        try { CSS.highlights.delete(HL_NAME); } catch (_ignored) {}
      }
    }

    function _restoreLyricsCueClasses(preserveNoSweep) {
      var cueEl = _state.lyricsCueEl;
      if (!cueEl) return;
      if (!preserveNoSweep && !_state.lyricsPrevNoSweep) {
        cueEl.classList.remove('ly-nosweep');
      }
      if (_state.lyricsBlurred && !_state.lyricsPrevRevealed) {
        cueEl.classList.remove('revealed');
      }
      _state.lyricsCueEl = null;
      _state.lyricsCueIndex = -1;
      _state.lyricsTextFragmentId = '';
      _state.lyricsPrevNoSweep = false;
      _state.lyricsPrevRevealed = false;
      _state.lyricsBlurred = false;
    }

    function _selectionApi() {
      return window.fushiSelection || null;
    }

    function _isVerticalNode(node) {
      var sel = _selectionApi();
      if (sel && typeof sel.isVerticalTextNode === 'function' && node) {
        return !!sel.isVerticalTextNode(node);
      }
      var el = node && node.nodeType === 1 ? node : (node ? node.parentElement : null);
      if (!el) el = document.body;
      if (!el || !window.getComputedStyle) return false;
      var wm = getComputedStyle(el).writingMode || '';
      return wm.indexOf('vertical') === 0;
    }

    function _visibleBox() {
      var sel = _selectionApi();
      if (_state.mode !== 'lyrics' && sel && typeof sel.visibleContentBox === 'function') {
        return sel.visibleContentBox();
      }
      return {
        left: 0,
        top: 0,
        right: window.innerWidth || document.documentElement.clientWidth || 0,
        bottom: window.innerHeight || document.documentElement.clientHeight || 0
      };
    }

    function _rectIntersectsBox(r, box) {
      if (!r || !(r.width > 0 && r.height > 0)) return false;
      if (!box) return true;
      var eps = 1.5;
      return r.right > box.left + eps &&
        r.left < box.right - eps &&
        r.bottom > box.top + eps &&
        r.top < box.bottom - eps;
    }

    function _clampRubyRect(node, rect, vertical) {
      var sel = _selectionApi();
      var ruby = sel && typeof sel.rubyForNode === 'function' ? sel.rubyForNode(node) : null;
      if (!ruby) return rect;
      var el = node.parentElement || ruby;
      var fs = parseFloat(getComputedStyle(el).fontSize || '16') || 16;
      var maxThick = fs * 1.18;
      if (vertical) {
        if (rect.width > maxThick) {
          var left = rect.right - maxThick;
          return { left: left, top: rect.top, right: rect.right, bottom: rect.bottom, width: maxThick, height: rect.height };
        }
      } else {
        if (rect.height > maxThick) {
          var top = rect.bottom - maxThick;
          return { left: rect.left, top: top, right: rect.right, bottom: rect.bottom, width: rect.width, height: maxThick };
        }
      }
      return rect;
    }

    function _normalizeRect(r) {
      return {
        left: r.left,
        top: r.top,
        right: r.right,
        bottom: r.bottom,
        width: r.width,
        height: r.height
      };
    }

    function _groupRects(rects, vertical) {
      var out = [];
      for (var i = 0; i < rects.length; i++) {
        var r = rects[i];
        if (!(r.width > 0.25 && r.height > 0.25)) continue;
        if (out.length > 0) {
          var prev = out[out.length - 1];
          if (vertical) {
            var cxPrev = (prev.left + prev.right) * 0.5;
            var cxCur = (r.left + r.right) * 0.5;
            if (Math.abs(cxPrev - cxCur) < Math.max(prev.width, r.width) * 0.55) {
              prev.left = Math.min(prev.left, r.left);
              prev.top = Math.min(prev.top, r.top);
              prev.right = Math.max(prev.right, r.right);
              prev.bottom = Math.max(prev.bottom, r.bottom);
              prev.width = prev.right - prev.left;
              prev.height = prev.bottom - prev.top;
              continue;
            }
          } else {
            var cyPrev = (prev.top + prev.bottom) * 0.5;
            var cyCur = (r.top + r.bottom) * 0.5;
            if (Math.abs(cyPrev - cyCur) < Math.max(prev.height, r.height) * 0.55) {
              prev.left = Math.min(prev.left, r.left);
              prev.top = Math.min(prev.top, r.top);
              prev.right = Math.max(prev.right, r.right);
              prev.bottom = Math.max(prev.bottom, r.bottom);
              prev.width = prev.right - prev.left;
              prev.height = prev.bottom - prev.top;
              continue;
            }
          }
        }
        out.push(_normalizeRect(r));
      }
      return out;
    }

    function _createWalker(root) {
      var sel = _selectionApi();
      if (sel && typeof sel.createWalker === 'function') {
        return sel.createWalker(root || document.body);
      }
      return document.createTreeWalker(
        root || document.body,
        NodeFilter.SHOW_TEXT,
        {
          acceptNode: function(node) {
            var p = node.parentElement;
            if (p && p.closest && p.closest('rt, rp')) return NodeFilter.FILTER_REJECT;
            return (node.textContent || '').trim().length > 0
              ? NodeFilter.FILTER_ACCEPT
              : NodeFilter.FILTER_SKIP;
          }
        }
      );
    }

    function _buildTextMapFromRange(sNode, sOff, eNode, eOff) {
      var sel = _selectionApi();
      var segments = [];
      var parts = [];
      var cursor = 0;
      if (!sNode || !eNode) return { segments: [], text: '' };
      if (sNode === eNode) {
        var slice = (sNode.textContent || '').slice(sOff, eOff);
        if (slice.length > 0) {
          segments.push({ node: sNode, start: sOff, end: eOff, uStart: 0, uEnd: slice.length, isSpace: false });
          parts.push(slice);
        }
        return { segments: segments, text: parts.join('') };
      }
      var walker = _createWalker(document.body);
      walker.currentNode = sNode;
      var node = sNode;
      var guard = 0;
      while (node && guard++ < 20000) {
        var content = node.textContent || '';
        var a = node === sNode ? Math.min(sOff, content.length) : 0;
        var b = node === eNode ? Math.min(eOff, content.length) : content.length;
        if (b > a) {
          var chunk = content.slice(a, b);
          segments.push({ node: node, start: a, end: b, uStart: cursor, uEnd: cursor + chunk.length, isSpace: false });
          parts.push(chunk);
          cursor += chunk.length;
        }
        if (node === eNode) break;
        var prevNode = node;
        node = walker.nextNode();
        if (node && sel &&
            typeof sel.hasSkippedWhitespaceBetween === 'function' &&
            typeof sel.isWordGapBetweenChars === 'function' &&
            sel.hasSkippedWhitespaceBetween(prevNode, node) &&
            sel.isWordGapBetweenChars(prevNode.textContent || '', node.textContent || '')) {
          segments.push({ node: null, start: 0, end: 0, uStart: cursor, uEnd: cursor + 1, isSpace: true });
          parts.push(' ');
          cursor += 1;
        }
      }
      return { segments: segments, text: parts.join('') };
    }

    function _buildTextMapFromElement(el) {
      var walker = _createWalker(el);
      var first = null;
      var last = null;
      var n;
      while ((n = walker.nextNode())) {
        if (!first) first = n;
        last = n;
      }
      if (!first || !last) return { segments: [], text: '', sNode: null, sOff: 0, eNode: null, eOff: 0 };
      var built = _buildTextMapFromRange(first, 0, last, (last.textContent || '').length);
      return {
        segments: built.segments,
        text: built.text,
        sNode: first,
        sOff: 0,
        eNode: last,
        eOff: (last.textContent || '').length
      };
    }

    function _trimTextMapToSentence(built) {
      var raw = (built.text || '').replace(/[\n\r]/g, ' ');
      var trimmed = raw.trim();
      var lead = raw.length - raw.trimStart().length;
      if (!trimmed) {
        return { sentence: '', segments: [], lead: 0 };
      }
      var end = lead + trimmed.length;
      var out = [];
      for (var i = 0; i < built.segments.length; i++) {
        var seg = built.segments[i];
        if (seg.uEnd <= lead || seg.uStart >= end) continue;
        var cutStart = Math.max(seg.uStart, lead) - seg.uStart;
        var cutEnd = Math.min(seg.uEnd, end) - seg.uStart;
        if (cutEnd <= cutStart) continue;
        out.push({
          node: seg.node,
          start: seg.isSpace ? 0 : seg.start + cutStart,
          end: seg.isSpace ? 0 : seg.start + cutEnd,
          uStart: Math.max(seg.uStart, lead) - lead,
          uEnd: Math.min(seg.uEnd, end) - lead,
          isSpace: seg.isSpace
        });
      }
      return { sentence: trimmed, segments: out, lead: lead };
    }

    function _boundsFromRects(rects) {
      if (!rects || !rects.length) return null;
      var l = Infinity, t = Infinity, r = -Infinity, b = -Infinity;
      for (var i = 0; i < rects.length; i++) {
        var x = rects[i];
        if (x.left < l) l = x.left;
        if (x.top < t) t = x.top;
        if (x.right > r) r = x.right;
        if (x.bottom > b) b = x.bottom;
      }
      if (!isFinite(l)) return null;
      return [l, t, r, b];
    }

    function _sentenceRects(segments, vertical) {
      var rects = [];
      var range = document.createRange();
      for (var i = 0; i < segments.length; i++) {
        var seg = segments[i];
        if (seg.isSpace || !seg.node || seg.end <= seg.start) continue;
        try {
          range.setStart(seg.node, seg.start);
          range.setEnd(seg.node, seg.end);
          var clientRects = range.getClientRects();
          for (var j = 0; j < clientRects.length; j++) {
            var cr = clientRects[j];
            if (cr.width > 0.25 && cr.height > 0.25) {
              rects.push(_clampRubyRect(seg.node, _normalizeRect(cr), vertical));
            }
          }
        } catch (_ignored) {}
      }
      return rects;
    }

    function _isAnyRectVisible(rects, box) {
      for (var i = 0; i < rects.length; i++) {
        if (_rectIntersectsBox(rects[i], box)) return true;
      }
      return false;
    }

    function _storeSentence(mode, sNode, sOff, eNode, eOff, rawBuilt) {
      var trimmed = _trimTextMapToSentence(rawBuilt);
      if (!trimmed.sentence) return null;
      var vertical = _isVerticalNode(sNode);
      _state.mode = mode;
      _state.isVertical = vertical;
      _state.sentence = trimmed.sentence;
      _state.fullText = trimmed.sentence;
      _state.segments = trimmed.segments;
      _state.tokens = [];
      _state.startNode = sNode;
      _state.startOffset = sOff;
      _state.endNode = eNode;
      _state.endOffset = eOff;
      _state.lastHighlightedIndex = -1;
      return trimmed;
    }

    function _findEpubMatchableRange(normStart, normEnd) {
      var sel = _selectionApi();
      var reader = window.fushiReader;
      if (!sel || typeof sel.getMatchableOffset !== 'function' ||
          !(normStart >= 0) || !(normEnd > normStart)) {
        return null;
      }
      var walker = _createWalker(document.body);
      var sNode = null, sOff = 0, eNode = null, eOff = 0;
      var lastNode = null;
      var node;
      while ((node = walker.nextNode())) {
        var text = node.textContent || '';
        if (!text.length) continue;
        var base = sel.getMatchableOffset(node, 0);
        if (base === null || base === undefined) continue;
        var endPos = sel.getMatchableOffset(node, text.length);
        if (endPos === null || endPos === undefined) continue;
        if (!sNode && endPos > normStart) {
          sNode = node;
          if (window.fushiStudyUnits && typeof window.fushiStudyUnits.unitStartOffset === 'function') {
            sOff = window.fushiStudyUnits.unitStartOffset(text, Math.max(0, normStart - base));
          } else {
            sOff = Math.max(0, Math.min(text.length, normStart - base));
          }
        }
        if (sNode && endPos >= normEnd) {
          eNode = node;
          var targetUnits = Math.max(0, normEnd - base);
          if (window.fushiStudyUnits && typeof window.fushiStudyUnits.isUnitEnd === 'function') {
            var seen = 0;
            var idx = 0;
            while (idx < text.length) {
              var cp = text.codePointAt(idx);
              var w = cp > 0xFFFF ? 2 : 1;
              if (window.fushiStudyUnits.isUnitEnd(text, idx)) {
                seen++;
                if (seen >= targetUnits) { idx += w; break; }
              }
              idx += w;
            }
            eOff = Math.min(text.length, idx);
          } else {
            eOff = Math.max(0, Math.min(text.length, targetUnits));
          }
          break;
        }
        lastNode = node;
      }
      if (!sNode) return null;
      if (!eNode && lastNode) {
        eNode = lastNode;
        eOff = (lastNode.textContent || '').length;
      }
      if (reader && !eNode) return null;
      return { sNode: sNode, sOff: sOff, eNode: eNode, eOff: eOff };
    }

    function _scrollToNodeSameChapter(node, normStart) {
      if (!node) return;
      var el = node.nodeType === 1 ? node : node.parentElement;
      var reader = window.fushiReader;
      if (reader && typeof reader.scrollToCharOffset === 'function' && normStart >= 0) {
        try { reader.scrollToCharOffset(normStart); return; } catch (_ignored) {}
      }
      if (el && typeof el.scrollIntoView === 'function') {
        try { el.scrollIntoView({ block: 'center', inline: 'center', behavior: 'smooth' }); } catch (_ignored) {}
      }
    }

    function _findLyricsCueEl(cueIndex, textFragmentId) {
      if (cueIndex >= 0) {
        var byIdx = document.querySelector('.cue[data-cue-index="' + cueIndex + '"]');
        if (byIdx) return byIdx;
      }
      if (textFragmentId) {
        var all = document.querySelectorAll('.cue[data-text-fragment-id]');
        for (var i = 0; i < all.length; i++) {
          if (all[i].getAttribute('data-text-fragment-id') === textFragmentId) {
            return all[i];
          }
        }
      }
      return null;
    }

    function _findCaretWithProbe(x, y, box) {
      var sel = _selectionApi();
      if (!sel || typeof sel.getCaretRange !== 'function') return null;
      var vertical = _isVerticalNode(document.elementFromPoint(x, y) || document.body);
      var offsets = vertical
        ? [[0, 0], [0, -14], [0, 14], [-14, 0], [14, 0]]
        : [[0, 0], [-14, 0], [14, 0], [0, -14], [0, 14]];
      for (var i = 0; i < offsets.length; i++) {
        var px = x + offsets[i][0];
        var py = y + offsets[i][1];
        if (box && (px < box.left || px > box.right || py < box.top || py > box.bottom)) {
          continue;
        }
        var range = sel.getCaretRange(px, py, box);
        if (range && range.startContainer && range.startContainer.nodeType === Node.TEXT_NODE) {
          var node = range.startContainer;
          if (sel.rubyForNode && sel.isRubyAnnotation && sel.isRubyAnnotation(node)) {
            continue;
          }
          var text = node.textContent || '';
          if (text.trim().length === 0) continue;
          return { node: node, offset: Math.max(0, Math.min(range.startOffset, Math.max(0, text.length - 1))) };
        }
      }
      return null;
    }

    function _stepAcrossParagraph(anchorNode, delta) {
      if (!anchorNode) return null;
      var walker = _createWalker(document.body);
      walker.currentNode = anchorNode;
      var next = delta < 0 ? walker.previousNode() : walker.nextNode();
      var guard = 0;
      while (next && guard++ < 500) {
        var txt = next.textContent || '';
        if (txt.trim().length > 0) {
          return { node: next, offset: delta < 0 ? txt.length - 1 : 0 };
        }
        next = delta < 0 ? walker.previousNode() : walker.nextNode();
      }
      return null;
    }

    function _clearOverlayVisuals(preserveLyricsNoSweep) {
      _hidePool();
      _clearCssHighlight();
      _restoreLyricsCueClasses(!!preserveLyricsNoSweep);
      _state.lastHighlightedIndex = -1;
    }

    return {
      prepareAudioSentence: function(mode, textFragmentId, cueIndex, fallbackText, normStart, normEnd, autoScroll) {
        _clearOverlayVisuals(false);
        if (mode === 'lyrics') {
          var cueEl = _findLyricsCueEl(cueIndex, textFragmentId);
          if (!cueEl) return { status: 'offscreen', sentence: fallbackText || '', isVertical: false };
          var textRoot = cueEl.querySelector('.tx') || cueEl;
          var built = _buildTextMapFromElement(textRoot);
          if (!built.sNode) return { status: 'offscreen', sentence: fallbackText || '', isVertical: false };
          var stored = _storeSentence('lyrics', built.sNode, built.sOff, built.eNode, built.eOff, built);
          if (!stored) return { status: 'offscreen', sentence: fallbackText || '', isVertical: false };
          var box = _visibleBox();
          var cueRect = cueEl.getBoundingClientRect();
          var visible = _rectIntersectsBox(cueRect, box);
          if (!visible && autoScroll) {
            try { cueEl.scrollIntoView({ block: 'center', inline: 'center', behavior: 'smooth' }); } catch (_ignored) {}
            cueRect = cueEl.getBoundingClientRect();
            visible = _rectIntersectsBox(cueRect, box);
          }
          if (!visible) {
            return { status: 'offscreen', sentence: stored.sentence, isVertical: _state.isVertical };
          }
          _state.lyricsCueEl = cueEl;
          _state.lyricsCueIndex = cueIndex;
          _state.lyricsTextFragmentId = textFragmentId || '';
          _state.lyricsPrevNoSweep = cueEl.classList.contains('ly-nosweep');
          _state.lyricsPrevRevealed = cueEl.classList.contains('revealed');
          _state.lyricsBlurred = document.body.classList.contains('lyrics-blur');
          cueEl.classList.add('ly-nosweep');
          if (typeof _lySweepClearCue === 'function') {
            try { _lySweepClearCue(cueEl); } catch (_ignored) {}
          }
          if (_state.lyricsBlurred) cueEl.classList.add('revealed');
          return { status: 'inline', sentence: stored.sentence, isVertical: _state.isVertical };
        }

        // EPUB mode
        var mapped = _findEpubMatchableRange(normStart, normEnd);
        if (!mapped) {
          return { status: 'offscreen', sentence: fallbackText || '', isVertical: _isVerticalNode(document.body) };
        }
        var epubBuilt = _buildTextMapFromRange(mapped.sNode, mapped.sOff, mapped.eNode, mapped.eOff);
        var epubStored = _storeSentence('epub', mapped.sNode, mapped.sOff, mapped.eNode, mapped.eOff, epubBuilt);
        if (!epubStored) {
          return { status: 'offscreen', sentence: fallbackText || '', isVertical: _isVerticalNode(mapped.sNode) };
        }
        var epubBox = _visibleBox();
        var rects = _sentenceRects(epubStored.segments, _state.isVertical);
        var isVisible = _isAnyRectVisible(rects, epubBox);
        if (!isVisible && autoScroll) {
          _scrollToNodeSameChapter(mapped.sNode, normStart);
          rects = _sentenceRects(epubStored.segments, _state.isVertical);
          isVisible = _isAnyRectVisible(rects, epubBox);
        }
        return {
          status: isVisible ? 'inline' : 'offscreen',
          sentence: epubStored.sentence,
          isVertical: _state.isVertical
        };
      },

      prepareVisibleSentenceAt: function(x, y) {
        _clearOverlayVisuals(false);
        var sel = _selectionApi();
        if (!sel || typeof sel.getSentenceContext !== 'function') {
          return { status: 'empty' };
        }
        var box = _visibleBox();
        var hit = _findCaretWithProbe(x, y, box);
        if (!hit) return { status: 'empty' };
        var ctx = sel.getSentenceContext(hit.node, hit.offset);
        if (!ctx || !ctx.sentence || !ctx.sStartNode || !ctx.sEndNode) {
          return { status: 'empty' };
        }
        var built = _buildTextMapFromRange(ctx.sStartNode, ctx.sStartOffset, ctx.sEndNode, ctx.sEndOffset);
        var stored = _storeSentence('epub', ctx.sStartNode, ctx.sStartOffset, ctx.sEndNode, ctx.sEndOffset, built);
        if (!stored) return { status: 'empty' };
        return { status: 'inline', sentence: stored.sentence, isVertical: _state.isVertical };
      },

      stepVisibleSentence: function(delta, autoScroll) {
        var sel = _selectionApi();
        if (!sel || typeof sel.getSentenceContext !== 'function') {
          return { status: 'empty' };
        }
        var pos = null;
        if (delta < 0) {
          pos = typeof sel.charBefore === 'function'
            ? sel.charBefore(_state.startNode, _state.startOffset)
            : null;
          if (!pos) pos = _stepAcrossParagraph(_state.startNode, -1);
        } else {
          pos = typeof sel.charAt === 'function'
            ? sel.charAt(_state.endNode, _state.endOffset)
            : null;
          if (!pos) pos = _stepAcrossParagraph(_state.endNode, 1);
        }
        if (!pos) return { status: 'empty' };
        var ctx = sel.getSentenceContext(pos.node, pos.offset);
        var guard = 0;
        while ((!ctx || !ctx.sentence) && guard++ < 8) {
          var nextPos = _stepAcrossParagraph(delta < 0 ? (ctx ? ctx.sStartNode : pos.node) : (ctx ? ctx.sEndNode : pos.node), delta);
          if (!nextPos) return { status: 'empty' };
          ctx = sel.getSentenceContext(nextPos.node, nextPos.offset);
        }
        if (!ctx || !ctx.sentence || !ctx.sStartNode || !ctx.sEndNode) {
          return { status: 'empty' };
        }
        _clearOverlayVisuals(false);
        var built = _buildTextMapFromRange(ctx.sStartNode, ctx.sStartOffset, ctx.sEndNode, ctx.sEndOffset);
        var stored = _storeSentence('epub', ctx.sStartNode, ctx.sStartOffset, ctx.sEndNode, ctx.sEndOffset, built);
        if (!stored) return { status: 'empty' };
        var box = _visibleBox();
        var rects = _sentenceRects(stored.segments, _state.isVertical);
        var visible = _isAnyRectVisible(rects, box);
        if (!visible && autoScroll) {
          _scrollToNodeSameChapter(ctx.sStartNode, -1);
          rects = _sentenceRects(stored.segments, _state.isVertical);
          visible = _isAnyRectVisible(rects, box);
        }
        return {
          status: visible ? 'inline' : 'offscreen',
          sentence: stored.sentence,
          isVertical: _state.isVertical
        };
      },

      measureTokens: function(utf16Spans) {
        var box = _visibleBox();
        var vertical = _state.isVertical;
        var tokens = [];
        var offPageIndices = [];
        var range = document.createRange();
        for (var i = 0; i < utf16Spans.length; i++) {
          var span = utf16Spans[i];
          var uStart = span[0];
          var uEnd = span[1];
          var segs = [];
          var rawRects = [];
          for (var s = 0; s < _state.segments.length; s++) {
            var seg = _state.segments[s];
            if (seg.isSpace || !seg.node) continue;
            if (seg.uEnd <= uStart || seg.uStart >= uEnd) continue;
            var a = seg.start + Math.max(0, uStart - seg.uStart);
            var b = seg.start + Math.min(seg.end - seg.start, uEnd - seg.uStart);
            if (b <= a) continue;
            segs.push({ node: seg.node, start: a, end: b });
            try {
              range.setStart(seg.node, a);
              range.setEnd(seg.node, b);
              var crs = range.getClientRects();
              for (var k = 0; k < crs.length; k++) {
                var cr = crs[k];
                if (cr.width > 0.25 && cr.height > 0.25) {
                  rawRects.push(_clampRubyRect(seg.node, _normalizeRect(cr), vertical));
                }
              }
            } catch (_ignored) {}
          }
          var grouped = _groupRects(rawRects, vertical);
          var offPage = grouped.length === 0 || !_isAnyRectVisible(grouped, box);
          if (offPage) offPageIndices.push(i);
          tokens.push({
            segments: segs,
            rects: grouped,
            bounds: _boundsFromRects(grouped),
            offPage: offPage
          });
        }
        _state.tokens = tokens;
        return { count: tokens.length, offPageIndices: offPageIndices };
      },

      highlightToken: function(index, style, colorCss, textColorCss) {
        if (index < 0 || index >= _state.tokens.length) {
          _hidePool();
          _clearCssHighlight();
          return { offPage: true, rect: null };
        }
        var tok = _state.tokens[index];
        _state.lastHighlightedIndex = index;
        if (tok.offPage || !tok.rects.length) {
          _hidePool();
          _clearCssHighlight();
          return { offPage: true, rect: tok.bounds };
        }

        // Only textColor uses CSS.highlights, strictly gated on engine capability (BUG-3343).
        if (style === 'text_color' &&
            window.__fushiCssHighlightsSupported === true &&
            typeof Highlight === 'function' &&
            window.CSS && CSS.highlights) {
          _hidePool();
          _ensureStyle();
          document.documentElement.style.setProperty('--fushi-swipe-text-color', textColorCss || colorCss || '#ffb300');
          var ranges = [];
          for (var i = 0; i < tok.segments.length; i++) {
            var seg = tok.segments[i];
            // BUG-3323: ensure text node is paintable BEFORE creating the live Range.
            if (typeof window.__fushiEnsureHighlightPaintable === 'function') {
              window.__fushiEnsureHighlightPaintable(seg.node);
            }
            var r = document.createRange();
            r.setStart(seg.node, seg.start);
            r.setEnd(seg.node, seg.end);
            ranges.push(r);
          }
          if (ranges.length > 0) {
            var hl = new Highlight();
            for (var j = 0; j < ranges.length; j++) hl.add(ranges[j]);
            CSS.highlights.set(HL_NAME, hl);
          }
          return { offPage: false, rect: tok.bounds };
        }

        _clearCssHighlight();
        var pool = _ensurePool();
        var vertical = _state.isVertical;
        var effectiveStyle = style === 'text_color' ? 'underline' : style;
        var useColor = colorCss || '#ffb300';
        var count = Math.min(tok.rects.length, pool.length);
        for (var p = 0; p < pool.length; p++) {
          var div = pool[p];
          if (p >= count) {
            div.style.display = 'none';
            continue;
          }
          var rect = tok.rects[p];
          var x = rect.left;
          var y = rect.top;
          var w = rect.width;
          var h = rect.height;
          if (effectiveStyle === 'underline') {
            var thick = 3;
            if (vertical) {
              // reader_content_styles.dart sets ruby-position: over (right side in vertical-rl),
              // so underline sits on the LEFT (under) side free of furigana.
              x = rect.left - thick - 1.5;
              w = thick;
              y = rect.top - 1;
              h = rect.height + 2;
            } else {
              x = rect.left - 1;
              w = rect.width + 2;
              y = rect.bottom + 1;
              h = thick;
            }
            div.style.backgroundColor = useColor;
            div.style.border = 'none';
            div.style.borderRadius = '2px';
          } else if (effectiveStyle === 'outline') {
            x = rect.left - 2;
            y = rect.top - 2;
            w = rect.width + 4;
            h = rect.height + 4;
            div.style.backgroundColor = 'transparent';
            div.style.border = '2px solid ' + useColor;
            div.style.borderRadius = '5px';
          } else {
            // pill
            x = rect.left - 2.5;
            y = rect.top - 1.5;
            w = rect.width + 5;
            h = rect.height + 3;
            div.style.backgroundColor = useColor;
            div.style.border = 'none';
            div.style.borderRadius = '6px';
          }
          div.style.width = Math.max(1, w) + 'px';
          div.style.height = Math.max(1, h) + 'px';
          div.style.transform = 'translate3d(' + x + 'px,' + y + 'px,0)';
          div.style.display = 'block';
        }
        return { offPage: false, rect: tok.bounds };
      },

      commitSelection: function(index) {
        var sel = _selectionApi();
        if (!sel || index < 0 || index >= _state.tokens.length) {
          _clearOverlayVisuals(false);
          return null;
        }
        var tok = _state.tokens[index];
        if (!tok.segments.length || !tok.bounds) {
          _clearOverlayVisuals(false);
          return null;
        }
        var preserveNoSweep = _state.mode === 'lyrics';
        var lyricsFrag = _state.lyricsTextFragmentId;
        var lyricsIdx = _state.lyricsCueIndex;
        var firstSeg = tok.segments[0];
        var lastEndNode = _state.endNode;
        var lastEndOff = _state.endOffset;
        var maxLen = 400;

        // Clean transition: clear any stale DOM selection BEFORE installing the new one.
        if (typeof sel.clearSelection === 'function') {
          sel.clearSelection();
        }
        // Build selection starting at the committed token's start up to sentence end (max 400 units).
        var ranges = [];
        var text = '';
        var remaining = maxLen;
        var started = false;
        for (var i = 0; i < _state.segments.length && remaining > 0; i++) {
          var seg = _state.segments[i];
          if (seg.isSpace) {
            if (started && remaining > 0) {
              text += ' ';
              remaining -= 1;
            }
            continue;
          }
          if (!seg.node) continue;
          if (!started) {
            if (seg.node !== firstSeg.node || seg.end <= firstSeg.start) continue;
            started = true;
            var s0 = Math.max(seg.start, firstSeg.start);
            var chunk0 = (seg.node.textContent || '').slice(s0, Math.min(seg.end, s0 + remaining));
            if (chunk0.length > 0) {
              ranges.push({ node: seg.node, start: s0, end: s0 + chunk0.length });
              text += chunk0;
              remaining -= chunk0.length;
            }
          } else {
            var e1 = Math.min(seg.end, seg.start + remaining);
            var chunk1 = (seg.node.textContent || '').slice(seg.start, e1);
            if (chunk1.length > 0) {
              ranges.push({ node: seg.node, start: seg.start, end: e1 });
              text += chunk1;
              remaining -= chunk1.length;
            }
          }
          if (seg.node === lastEndNode && seg.end >= lastEndOff) break;
        }
        if (!ranges.length || !text) {
          _clearOverlayVisuals(false);
          return null;
        }
        var cx = (tok.bounds[0] + tok.bounds[2]) * 0.5;
        var cy = (tok.bounds[1] + tok.bounds[3]) * 0.5;
        sel.selection = {
          startNode: ranges[0].node,
          startOffset: ranges[0].start,
          ranges: ranges,
          text: text,
          point: { x: cx, y: cy }
        };
        if (preserveNoSweep) {
          window.__lyricsCueContext = {
            textFragmentId: lyricsFrag,
            cueIndex: lyricsIdx
          };
        }
        var payload = typeof sel.buildSelectionPayload === 'function'
          ? sel.buildSelectionPayload(cx, cy)
          : null;
        if (payload && preserveNoSweep) {
          payload.lyricsCueContext = window.__lyricsCueContext;
        }
        if (payload && !payload.rect) {
          payload.rect = {
            x: tok.bounds[0],
            y: tok.bounds[1],
            width: Math.max(0, tok.bounds[2] - tok.bounds[0]),
            height: Math.max(0, tok.bounds[3] - tok.bounds[1])
          };
        }
        // Clear swipe pool/CSS highlight immediately so normal fushi-selection takes over cleanly.
        _clearOverlayVisuals(preserveNoSweep);
        return payload;
      },

      clear: function(preserveLyricsNoSweep) {
        _clearOverlayVisuals(preserveLyricsNoSweep);
        _state.sentence = '';
        _state.fullText = '';
        _state.segments = [];
        _state.tokens = [];
        _state.startNode = null;
        _state.startOffset = 0;
        _state.endNode = null;
        _state.endOffset = 0;
      }
    };
  })();
}
''';

  /// Static, zero-interpolation JS source installing `window.fushiSwipeLookup`.
  static String source() => _kSource;

  static String prepareAudioSentenceInvocation({
    required String mode,
    required String textFragmentId,
    required int cueIndex,
    required String fallbackText,
    required int normStart,
    required int normEnd,
    required bool autoScroll,
  }) =>
      'JSON.stringify(window.fushiSwipeLookup && '
      'window.fushiSwipeLookup.prepareAudioSentence('
      '${jsonEncode(mode)}, ${jsonEncode(textFragmentId)}, $cueIndex, '
      '${jsonEncode(fallbackText)}, $normStart, $normEnd, $autoScroll))';

  static String prepareVisibleSentenceAtInvocation(double x, double y) =>
      'JSON.stringify(window.fushiSwipeLookup && '
      'window.fushiSwipeLookup.prepareVisibleSentenceAt($x, $y))';

  static String stepVisibleSentenceInvocation(int delta, bool autoScroll) =>
      'JSON.stringify(window.fushiSwipeLookup && '
      'window.fushiSwipeLookup.stepVisibleSentence($delta, $autoScroll))';

  static String measureTokensInvocation(List<List<int>> utf16Spans) =>
      'JSON.stringify(window.fushiSwipeLookup && '
      'window.fushiSwipeLookup.measureTokens(${jsonEncode(utf16Spans)}))';

  static String highlightTokenInvocation({
    required int index,
    required String styleWire,
    required String colorCss,
    required String textColorCss,
  }) =>
      'JSON.stringify(window.fushiSwipeLookup && '
      'window.fushiSwipeLookup.highlightToken('
      '$index, ${jsonEncode(styleWire)}, ${jsonEncode(colorCss)}, '
      '${jsonEncode(textColorCss)}))';

  static String commitSelectionInvocation(int index) =>
      'JSON.stringify(window.fushiSwipeLookup && '
      'window.fushiSwipeLookup.commitSelection($index))';

  static String clearInvocation({bool preserveLyricsNoSweep = false}) =>
      'if (window.fushiSwipeLookup) '
      'window.fushiSwipeLookup.clear($preserveLyricsNoSweep);';
}

import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';

const raw = fs.readFileSync(0, 'utf8');
const payload = JSON.parse(raw);

// Build a lightweight browser-like sandbox to execute production JS slices.
let fakeNow = 100000;
const listeners = Object.create(null);
const scrollByCalls = [];
let domMediaQueryCount = 0;

function addEventListener(type, fn) {
  (listeners[type] ||= []).push(fn);
}
function fireEvent(type, extra = {}) {
  for (const fn of listeners[type] || []) {
    fn(extra);
  }
}

const img1 = {
  nodeType: 1,
  classList: {
    _set: new Set(['block-img']),
    contains(c) { return this._set.has(c); },
    remove(c) { this._set.delete(c); },
  },
  compareDocumentPosition() { return 4; },
};
const gaiji = {
  nodeType: 1,
  classList: {
    _set: new Set(['gaiji']),
    contains(c) { return this._set.has(c); },
    remove(c) { this._set.delete(c); },
  },
  compareDocumentPosition() { return 4; },
};

const documentObj = {
  body: { nodeType: 1, style: {} },
  documentElement: { nodeType: 1, scrollTop: 0 },
  scrollingElement: { scrollTop: 0 },
  contains() { return true; },
  addEventListener,
  querySelectorAll(sel) {
    if (sel === 'img, svg') {
      domMediaQueryCount++;
      return [img1, gaiji];
    }
    return [];
  },
};

const windowObj = {
  innerWidth: 1080,
  innerHeight: 2000,
  getComputedStyle() {
    return {
      writingMode: 'horizontal-tb',
      getPropertyValue() { return ''; },
    };
  },
  scrollBy(opts) {
    scrollByCalls.push(opts);
  },
  fushiReader: {
    _isContinuousShell() { return true; },
    _readContinuousScroll() { return 0; },
    _onContinuousViewportScroll() {},
    noteUserScroll() {},
  },
};

const context = vm.createContext({
  Date: { now: () => fakeNow },
  Math,
  Number,
  Node: {
    DOCUMENT_POSITION_PRECEDING: 2,
    DOCUMENT_POSITION_FOLLOWING: 4,
    DOCUMENT_POSITION_CONTAINED_BY: 16,
  },
  CSS: { highlights: { delete() {} } },
  document: documentObj,
  window: windowObj,
  C: {},
  console,
});
windowObj.window = windowObj;
windowObj.document = documentObj;

// Extract media cache + __fushiImageBetween from audiobook_bridge.dart
vm.runInContext(payload.mediaSnippet, context);

// Extract continuous methods (_isManualScrollActive, _markProgrammaticAudioScroll,
// scrollToTarget) and listener IIFEs from reader_pagination_scripts.dart.
vm.runInContext(
  `var methods = {\n${payload.methodsSnippet}\n};\nObject.assign(window.fushiReader, methods);`,
  context,
);
vm.runInContext(payload.listenersSnippet, context);

const r = windowObj.fushiReader;
r.registerImageLateAnchor = () => {};
r.getRect = () => ({ top: 1900, bottom: 1960, left: 20, right: 200 });

// ── Test A: Media cache avoids repeated querySelectorAll & invalidates cleanly ──
assert.equal(windowObj.__fushiGetChapterMediaNodes().length, 1);
assert.equal(windowObj.__fushiGetChapterMediaNodes().length, 1);
assert.equal(domMediaQueryCount, 1, 'second call must reuse cached media list');
windowObj.__fushiInvalidateMediaCache();
assert.equal(windowObj.__fushiGetChapterMediaNodes().length, 1);
assert.equal(domMediaQueryCount, 2, 'invalidated cache re-queries DOM once');

// ── Test B (Extra Shield #1): Consecutive short sentences via Follow Audio ──
windowObj.__fushiAudioFollowActive = true;
windowObj.__fushiAudioHighlightExplicitReveal = false;

assert.equal(r.scrollToTarget({ id: 'cue-1' }), true);
assert.equal(scrollByCalls.length, 1);

// Smooth scroll emits async scroll events 120ms and 240ms later:
// must NOT poison __fushiLastManualScrollAt.
fakeNow += 120;
fireEvent('scroll');
fakeNow += 120;
fireEvent('scroll');
assert.equal(windowObj.__fushiLastManualScrollAt, 0);

// 300ms after cue-1, short sentence cue-2 arrives -> Follow Audio STILL scrolls!
fakeNow += 60;
assert.equal(r.scrollToTarget({ id: 'cue-2' }), true);
assert.equal(scrollByCalls.length, 2);

// ── Test C: User touch cancels programmatic window and suppresses passive Follow ──
fireEvent('touchstart');
assert.equal(r.scrollToTarget({ id: 'cue-3' }), false, 'active touch suppresses scrollBy');
assert.equal(scrollByCalls.length, 2);

fakeNow += 150;
fireEvent('touchend');
fakeNow += 200; // within 900ms breather
assert.equal(r.scrollToTarget({ id: 'cue-4' }), false, 'breather suppresses scrollBy');
assert.equal(scrollByCalls.length, 2);

// Explicit reveal (seek/jump) bypasses manual scroll suppression!
windowObj.__fushiAudioHighlightExplicitReveal = true;
assert.equal(r.scrollToTarget({ id: 'cue-jump' }), true);
assert.equal(scrollByCalls.length, 3);
windowObj.__fushiAudioHighlightExplicitReveal = false;

// Non-audiobook scrollToTarget (search jump) is NEVER suppressed!
windowObj.__fushiAudioFollowActive = false;
assert.equal(r.scrollToTarget({ id: 'search-match' }), true);
assert.equal(scrollByCalls.length, 4);
windowObj.__fushiAudioFollowActive = true;

// Once 900ms breather expires cleanly, passive Follow Audio resumes!
fakeNow += 1000;
assert.equal(r.scrollToTarget({ id: 'cue-5' }), true);
assert.equal(scrollByCalls.length, 5);

console.log('PASS continuous manual scroll + media cache');

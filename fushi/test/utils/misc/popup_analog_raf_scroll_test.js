const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const popupPath = path.resolve(__dirname, '../../../assets/popup/popup.js');

function loadPopupSandbox() {
  let nowMs = 1000;
  let nextRafId = 1;
  const rafQueue = new Map();
  const windowListeners = new Map();
  const docListeners = new Map();

  const scrollingElement = {
    scrollTop: 0,
    scrollHeight: 5000,
    clientHeight: 800,
    scrollBy(arg0, arg1) {
      const dy = typeof arg0 === 'object' && arg0 !== null ? (arg0.top || 0) : (arg1 || 0);
      this.scrollTop = Math.max(0, Math.min(this.scrollHeight - this.clientHeight, this.scrollTop + dy));
    },
    scrollTo(_x, y) {
      this.scrollTop = y || 0;
    },
  };

  function makeEl() {
    const classes = new Set();
    return {
      nodeType: 1,
      style: {
        zoom: '',
        setProperty(k, v) { this[k] = String(v); },
        getPropertyPriority() { return ''; },
      },
      classList: {
        add(...ns) { for (const n of ns) classes.add(n); },
        remove(...ns) { for (const n of ns) classes.delete(n); },
        contains(n) { return classes.has(n); },
        toggle(n, force) {
          const next = force === undefined ? !classes.has(n) : Boolean(force);
          if (next) classes.add(n); else classes.delete(n);
          return next;
        },
      },
      dataset: {},
      attributes: {},
      children: [],
      innerHTML: '',
      textContent: '',
      setAttribute(k, v) { this.attributes[k] = String(v); },
      getAttribute(k) { return this.attributes[k] ?? null; },
      removeAttribute(k) { delete this.attributes[k]; },
      appendChild(c) { this.children.push(c); return c; },
      removeChild(c) { return c; },
      remove() {},
      addEventListener() {},
      removeEventListener() {},
      querySelector() { return null; },
      querySelectorAll() { return []; },
      getBoundingClientRect() { return { top: 0, left: 0, right: 0, bottom: 0, width: 0, height: 0 }; },
    };
  }

  const docEl = makeEl();
  const body = makeEl();
  const root = makeEl();

  const doc = {
    body,
    documentElement: docEl,
    scrollingElement,
    visibilityState: 'visible',
    createElement: makeEl,
    createTextNode: (t) => ({ nodeType: 3, textContent: String(t) }),
    createDocumentFragment: makeEl,
    getElementById: (id) => (id === 'root' || id === 'popup' ? root : null),
    querySelector: () => null,
    querySelectorAll: () => [],
    addEventListener(type, fn) {
      if (!docListeners.has(type)) docListeners.set(type, []);
      docListeners.get(type).push(fn);
    },
    removeEventListener() {},
  };

  const sandbox = {
    console,
    Math,
    Date,
    Number,
    String,
    Boolean,
    Array,
    Object,
    Map,
    Set,
    RegExp,
    JSON,
    Promise,
    Error,
    parseFloat,
    parseInt,
    isFinite,
    isNaN,
    setTimeout,
    clearTimeout,
    performance: { now: () => nowMs },
    devicePixelRatio: 3,
    innerHeight: 800,
    innerWidth: 400,
    document: doc,
    window: null,
    requestAnimationFrame(cb) {
      const id = nextRafId++;
      rafQueue.set(id, cb);
      return id;
    },
    cancelAnimationFrame(id) {
      rafQueue.delete(id);
    },
    addEventListener(type, fn) {
      if (!windowListeners.has(type)) windowListeners.set(type, []);
      windowListeners.get(type).push(fn);
    },
    removeEventListener() {},
    scrollTo(_x, y) { scrollingElement.scrollTop = y || 0; },
    scrollBy(arg0, arg1) { scrollingElement.scrollBy(arg0, arg1); },
    getComputedStyle: () => ({ getPropertyValue: () => '' }),
    MutationObserver: class { observe() {} disconnect() {} },
    ResizeObserver: class { observe() {} disconnect() {} },
    IntersectionObserver: class { observe() {} disconnect() {} },
    matchMedia: () => ({ matches: false, addEventListener() {}, removeEventListener() {} }),
  };
  sandbox.window = sandbox;
  sandbox.globalThis = sandbox;
  sandbox.self = sandbox;

  const src = fs.readFileSync(popupPath, 'utf8');
  vm.runInNewContext(src, sandbox, { filename: 'popup.js' });

  function stepFrame(dtMs) {
    nowMs += dtMs;
    const entries = [...rafQueue.entries()];
    rafQueue.clear();
    for (const [, cb] of entries) cb(nowMs);
  }

  return {
    sandbox,
    scrollingElement,
    docEl,
    doc,
    rafQueue,
    stepFrame,
    advanceTime: (ms) => { nowMs += ms; },
    emitWindow: (type) => {
      for (const fn of windowListeners.get(type) || []) fn();
    },
    emitDoc: (type) => {
      for (const fn of docListeners.get(type) || []) fn();
    },
  };
}

// 1. Scrolls proportionally to dt / popupCurrentZoom and keeps running with keepalive > 380 ms.
{
  const env = loadPopupSandbox();
  env.docEl.style.zoom = '2';
  env.sandbox.fushiPopupSetAnalogScroll(400); // 400 visual px/s => 200 layout px/s at zoom=2
  assert.equal(env.rafQueue.size, 1);

  env.stepFrame(0); // first frame uses default 1/120 s
  const afterFirst = env.scrollingElement.scrollTop;
  assert.ok(afterFirst > 1 && afterFirst < 3, `expected ~1.67px, got ${afterFirst}`);

  // Advance across 600 ms with 150 ms keepalive pulses (well past 380 ms watchdog).
  for (let i = 0; i < 60; i++) {
    if (i > 0 && i % 15 === 0) env.sandbox.fushiPopupSetAnalogScroll(400);
    env.stepFrame(10);
  }
  assert.ok(env.rafQueue.size === 1, 'keepalive must keep rAF alive past 380 ms');
  assert.ok(
    env.scrollingElement.scrollTop > 110 && env.scrollingElement.scrollTop < 135,
    `expected ~121.67 layout px after 600 ms at 200 layout px/s, got ${env.scrollingElement.scrollTop}`,
  );
}

// 2. Watchdog auto-stops after > 380 ms without pulses.
{
  const env = loadPopupSandbox();
  env.sandbox.fushiPopupSetAnalogScroll(300);
  env.stepFrame(10);
  assert.equal(env.rafQueue.size, 1);
  env.stepFrame(400); // > 380 ms gap without keepalive
  assert.equal(env.rafQueue.size, 0, 'watchdog must auto-stop when pulses cease');
}

// 3. Explicit 0 stops immediately (0 ms).
{
  const env = loadPopupSandbox();
  env.sandbox.fushiPopupSetAnalogScroll(300);
  assert.equal(env.rafQueue.size, 1);
  env.sandbox.fushiPopupSetAnalogScroll(0);
  assert.equal(env.rafQueue.size, 0);
}

// 4. touchstart, __fushiResetPopupScroll, and renderPopup immediately cancel active rAF.
{
  const env = loadPopupSandbox();
  env.sandbox.fushiPopupSetAnalogScroll(300);
  env.emitWindow('touchstart');
  assert.equal(env.rafQueue.size, 0, 'touchstart must stop analog scroll');

  env.sandbox.fushiPopupSetAnalogScroll(300);
  env.sandbox.__fushiResetPopupScroll();
  assert.equal(env.rafQueue.size, 0, '__fushiResetPopupScroll must stop analog scroll');

  env.sandbox.fushiPopupSetAnalogScroll(300);
  env.sandbox.renderPopup();
  assert.equal(env.rafQueue.size, 0, 'renderPopup must stop analog scroll');
}

// 5. visibilitychange to hidden stops immediately.
{
  const env = loadPopupSandbox();
  env.sandbox.fushiPopupSetAnalogScroll(300);
  env.doc.visibilityState = 'hidden';
  env.emitDoc('visibilitychange');
  assert.equal(env.rafQueue.size, 0, 'hidden document must stop analog scroll');
}

console.log('popup_analog_raf_scroll_test: all assertions passed');

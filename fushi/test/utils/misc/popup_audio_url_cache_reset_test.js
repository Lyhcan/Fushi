const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const dictMediaPath = path.resolve(__dirname, '../../../assets/popup/dict-media.js');
const popupPath = path.resolve(__dirname, '../../../assets/popup/popup.js');

function createMinimalElement(tagName) {
  const classes = new Set();
  const el = {
    tagName: String(tagName).toUpperCase(),
    nodeType: 1,
    children: [],
    dataset: {},
    style: {
      setProperty(k, v) {
        this[k] = String(v);
      },
      getPropertyPriority() {
        return '';
      },
    },
    attributes: {},
    className: '',
    textContent: '',
    innerHTML: '',
    isConnected: true,
    parentElement: null,
    parentNode: null,
    classList: {
      add(...names) {
        for (const n of names) if (n) classes.add(n);
        el.className = [...classes].join(' ');
      },
      remove(...names) {
        for (const n of names) classes.delete(n);
        el.className = [...classes].join(' ');
      },
      contains(name) {
        return classes.has(name);
      },
      toggle(name, force) {
        const next = force === undefined ? !classes.has(name) : Boolean(force);
        if (next) classes.add(name);
        else classes.delete(name);
        el.className = [...classes].join(' ');
        return next;
      },
    },
    setAttribute(k, v) {
      this.attributes[k] = String(v);
    },
    getAttribute(k) {
      return this.attributes[k] ?? null;
    },
    removeAttribute(k) {
      delete this.attributes[k];
    },
    appendChild(child) {
      this.children.push(child);
      if (child && typeof child === 'object') {
        child.parentElement = this;
        child.parentNode = this;
      }
      return child;
    },
    removeChild(child) {
      this.children = this.children.filter((c) => c !== child);
      return child;
    },
    remove() {},
    addEventListener() {},
    removeEventListener() {},
    querySelector() {
      return null;
    },
    querySelectorAll() {
      return [];
    },
    getBoundingClientRect() {
      return { top: 0, left: 0, right: 0, bottom: 0, width: 0, height: 0 };
    },
  };
  return el;
}

function loadPopupSandbox() {
  const root = createMinimalElement('div');
  const body = createMinimalElement('body');
  const docEl = createMinimalElement('html');
  const doc = {
    body,
    documentElement: docEl,
    createElement: (tag) => createMinimalElement(tag),
    createTextNode: (text) => ({ nodeType: 3, textContent: String(text) }),
    createDocumentFragment: () => createMinimalElement('#fragment'),
    getElementById: (id) => (id === 'root' || id === 'popup' ? root : null),
    querySelector: () => null,
    querySelectorAll: () => [],
    addEventListener() {},
    removeEventListener() {},
  };
  const win = {
    _renderGeneration: 0,
    audioSources: [{ name: 'local' }],
    needsAudio: true,
    lookupPending: false,
    entries: [],
    kanjiResults: [],
    __fushiRoot: root,
    innerWidth: 400,
    innerHeight: 600,
    devicePixelRatio: 2,
    location: { href: 'about:blank' },
    navigator: { userAgent: 'node-test' },
    getComputedStyle: () => ({ getPropertyValue: () => '' }),
    addEventListener() {},
    removeEventListener() {},
    requestAnimationFrame: () => 0,
    cancelAnimationFrame() {},
    matchMedia: () => ({ matches: false, addEventListener() {}, removeEventListener() {} }),
    flutter_inappwebview: {
      callHandler: () => Promise.resolve(true),
    },
  };
  win.window = win;
  win.document = doc;
  const ctx = {
    window: win,
    document: doc,
    console,
    performance: { now: () => 1000 },
    setTimeout,
    clearTimeout,
    setInterval,
    clearInterval,
    Promise,
    JSON,
    Math,
    Object,
    Array,
    Map,
    Set,
    RegExp,
    Number,
    String,
    Boolean,
    Error,
    URL,
    encodeURIComponent,
    decodeURIComponent,
    navigator: win.navigator,
    requestAnimationFrame: win.requestAnimationFrame,
    cancelAnimationFrame: win.cancelAnimationFrame,
    getComputedStyle: win.getComputedStyle,
    matchMedia: win.matchMedia,
    MutationObserver: class {
      observe() {}
      disconnect() {}
    },
    ResizeObserver: class {
      observe() {}
      disconnect() {}
    },
    CSS: { escape: (s) => String(s) },
  };
  ctx.globalThis = ctx;
  vm.createContext(ctx);
  vm.runInContext(fs.readFileSync(dictMediaPath, 'utf8'), ctx, { filename: dictMediaPath });
  vm.runInContext(fs.readFileSync(popupPath, 'utf8'), ctx, { filename: popupPath });
  return ctx;
}

async function main() {
  const ctx = loadPopupSandbox();
  const pending = [];
  const calls = [];
  ctx.window.flutter_inappwebview.callHandler = (name, payload) => {
    if (name === 'resolveWordAudio') {
      calls.push(payload);
      return new Promise((resolve) => pending.push({ payload, resolve }));
    }
    if (name === 'mineEntry') {
      return Promise.resolve({ ok: true, noteId: 1 });
    }
    return Promise.resolve(true);
  };

  // 1. Same lookup reuses cached audioUrls[0] on replay (only 1 resolveAudioUrl call).
  const firstP = ctx.resolveCachedAudioUrl('猫', 'ねこ', 0, '猫');
  assert.equal(calls.length, 1);
  pending[0].resolve('audio://cat#1');
  assert.equal(await firstP, 'audio://cat#1');
  assert.equal(await ctx.resolveCachedAudioUrl('猫', 'ねこ', 0, '猫'), 'audio://cat#1');
  assert.equal(calls.length, 1, 'same lookup must reuse cached URL');

  // 2. Start an in-flight audio resolve, then trigger window.renderPopup().
  const staleP = ctx.resolveCachedAudioUrl('犬', 'いぬ', 0, '犬');
  assert.equal(calls.length, 2);
  ctx.window.renderPopup();

  // 3. After renderPopup(), cache is cleared so looking up 猫 again fetches fresh.
  const freshP = ctx.resolveCachedAudioUrl('猫', 'ねこ', 0, '猫');
  assert.equal(calls.length, 3, 'window.renderPopup() must clear audioUrls cache');

  // 4. Superseded in-flight resolve finishes — must NOT overwrite new generation cache.
  pending[1].resolve('audio://dog#stale');
  assert.equal(await staleP, 'audio://dog#stale');

  pending[2].resolve('audio://cat#fresh');
  assert.equal(await freshP, 'audio://cat#fresh');
  assert.equal(
    await ctx.resolveCachedAudioUrl('猫', 'ねこ', 0, '猫'),
    'audio://cat#fresh',
    'stale in-flight fetch must not pollute new lookup cache',
  );
  assert.equal(calls.length, 3);

  // 5. Mining fresh-resolve respects _renderGeneration too.
  const staleMineP = ctx.mineEntry('鳥', 'とり', [], [], [], '鳥', 0, '');
  // buildMinePayload awaits earlier steps before calling resolveWordAudio.
  await new Promise((r) => setImmediate(r));
  assert.equal(calls.length, 4);
  ctx.window.renderPopup();
  pending[3].resolve('audio://bird#stale');
  await staleMineP;

  const afterMineResetP = ctx.resolveCachedAudioUrl('鳥', 'とり', 0, '鳥');
  assert.equal(calls.length, 5, 'stale mining resolve must not populate cleared cache');
  pending[4].resolve('audio://bird#fresh');
  assert.equal(await afterMineResetP, 'audio://bird#fresh');

  console.log('popup_audio_url_cache_reset_test: PASS');
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});

// The DOM host of the vs.dom bridge (CLJSJ Phase 3; docs/cljs-compat/design.md §4, the interface vs/term/vs-dom.wit).
// JavaScript by necessity — only a page's own script can touch its DOM (vs/term/SCOPE-DECISIONS.md, decision 8). The
// guest runs in worker.js, unchanged; this thread pumps JSON lines into its fd 0 ring and reads its fd 1: each frame
// (ESC _ vsdom SP <json> ESC \) is a batch of ops, each applied with its one platform call; other bytes are the
// program's output, shown in the console. Nothing is decided here: the node ids, the listener ids, what to prevent and
// which fields to capture all come from the guest. Node ids: 1 document, 2 window, 3 body, 4 head, 5 the root element,
// 6 #app; the guest's own from 17; a node the page made gets a negative id when the guest first sees it.
//
// The generic proxy executor (the px* ops and query kinds below; scope packet P1 of the cljs-thread port) runs beside
// the shadow ops above: a FIXED op set — get / set / call / construct — over the page's own objects, with no eval and
// no guest-supplied code (cljs-thread's proxy shipped code to the screen to be evaluated; this executor deliberately
// has no such op). Values cross in a JSON wire format: a DOM node as {"$node": id, "t": type} in the id space above;
// any other page-side value (a function, a library object, a DOMRect, a Promise) as {"$obj": oid, "t": type}, an id in
// the executor's own object registry — the explicit page-side handle kind; plain data (strings, numbers, booleans,
// arrays, plain objects) as itself, recursively; a page-side failure answers {"$err": message} so a blocking guest
// query is always answered. The guest-side vocabulary is vs.dom's px-get / px-set! / px-call / px-new / px-global,
// plus the pxraf and pxobs channels that forward the page's animation frames and observers beside the event channel.
const SIZE = 1 << 20, enc = new TextEncoder(), dec = new TextDecoder();
// the fd 0 ring of a program in worker.js: {sab, write(bytes), close()} — bytes wait in `pending` for room in the ring,
// and what does not fit goes in as the guest reads (a line larger than the ring — a prove worker's 1.9 MB witness answer —
// arrives in parts: the guest's reader keeps a partial line until its newline)
function makeRing() {
  const sab = new SharedArrayBuffer(16 + SIZE), ctl = new Int32Array(sab, 0, 4), ring = new Uint8Array(sab, 16);
  const pending = [];
  function pump() {
    while (pending.length) {
      const b = pending[0], wi = Atomics.load(ctl, 0), room = SIZE - ((wi - Atomics.load(ctl, 1)) | 0);
      if (room <= 0) { setTimeout(pump, 4); return; }                                         // the guest reads it
      const n = Math.min(room, b.length);
      for (let i = 0; i < n; i++) ring[(wi + i) % SIZE] = b[i];
      Atomics.store(ctl, 0, (wi + n) | 0); Atomics.notify(ctl, 0);
      if (n < b.length) { pending[0] = b.subarray(n); setTimeout(pump, 4); return; }
      pending.shift();
    }
  }
  return { sab, write(b) { pending.push(b); if (pending.length === 1) pump(); },
           close() { Atomics.store(ctl, 2, 1); Atomics.notify(ctl, 0); } };
}
const main = makeRing();
let jspi = null; const early = [];                          // JSPI mode (jspi.js): the program on this thread, fd 0 fed directly
const jspiMode = window.vsJspiSupported && !/[?&]worker=1/.test(location.search);
const send = (m) => {
  const b = enc.encode(JSON.stringify(m) + '\n');
  if (jspiMode) { if (jspi) jspi.feed(b); else early.push(b); return; }
  main.write(b);
};

const nodes = new Map([[1, document], [2, window], [3, document.body], [4, document.head], [5, document.documentElement],
                       [6, document.getElementById('app')]]);
const ids = new WeakMap(); for (const [k, v] of nodes) if (v) ids.set(v, k);
let pageIds = 0;
let timerWaits = 0;                                        // `timer wait`s answered (hostOps.timer.count)
const node = (id) => nodes.get(id);
const put = (id, n) => { nodes.set(id, n); ids.set(n, id); };
function idOf(n) {
  if (n == null) return null;
  let i = ids.get(n);
  if (i === undefined) { i = --pageIds; put(i, n); }
  return i;
}

const FIELDS = ['key', 'code', 'keyCode', 'altKey', 'ctrlKey', 'metaKey', 'shiftKey', 'button', 'buttons', 'clientX',
  'clientY', 'offsetX', 'offsetY', 'deltaX', 'deltaY', 'data', 'inputType', 'isComposing', 'detail', 'repeat'];
function capture(e) {
  const f = {}, t = e.target;
  for (const k of FIELDS) if (e[k] !== undefined && typeof e[k] !== 'object') f[k] = e[k];
  // a paste's or drop's text: InputEvent.data is null for them in a contenteditable, the text is the dataTransfer's
  if (f.data === undefined && e.dataTransfer) f.data = e.dataTransfer.getData('text/plain');
  if (t && t !== window && t !== document) {
    if ('value' in t && typeof t.value === 'string') f.value = t.value;
    if ('checked' in t) f.checked = t.checked;
    if (typeof t.selectionStart === 'number') { f.selectionStart = t.selectionStart; f.selectionEnd = t.selectionEnd; }
  }
  if ('state' in e) f.state = e.state;
  return f;
}
const chord = (e) => (e.ctrlKey ? 'Ctrl+' : '') + (e.metaKey ? 'Meta+' : '') + (e.altKey ? 'Alt+' : '') +
  (e.shiftKey && e.key && e.key.length > 1 ? 'Shift+' : '') + e.key;
const listeners = new Map();                                // listener id -> [node, type, fn, capture]
let cur = null;                                            // the event being dispatched to the program (JSPI mode): the program runs
                                                           // in the microtask checkpoint after this listener returns, still inside the dispatch
function listen(id, type, lid, o) {
  const prevent = o.prevent, fn = (e) => {
    if (prevent === true || (Array.isArray(prevent) && prevent.includes(chord(e)))) e.preventDefault();
    if (o.stop) e.stopPropagation();
    cur = e; setTimeout(() => { if (cur === e) cur = null; }, 0);
    send({ t: 'ev', l: lid, type: e.type, target: idOf(e.target), f: capture(e) });
  };
  listeners.set(lid, [node(id), type, fn, !!o.capture]);
  node(id).addEventListener(type, fn, { capture: !!o.capture, passive: !!o.passive && !prevent });
}

// ── the generic proxy executor ─────────────────────────────────────────────────────────────────────────────────────
// Page-side objects that are not DOM nodes (functions, library objects like a d3 selection, a DOMRect, a Promise)
// live in their own registry: oid -> value, with a WeakMap back so the same object always answers the same handle.
const objs = new Map(), objIds = new WeakMap(); let nextObj = 0;
const observers = new Map();                               // observer id -> the live Mutation/Resize/IntersectionObserver
function objHandle(v) {
  let i = objIds.get(v);
  if (i === undefined) { i = ++nextObj; objs.set(i, v); objIds.set(v, i); }
  return i;
}
const pxType = (v) => v instanceof Node ? ((v.constructor && v.constructor.name) || 'Node')
  : typeof v === 'function' ? 'Function' : ((v.constructor && v.constructor.name) || 'Object');
// a page-side value as its wire value (see the header). Plain data crosses as itself up to depth 8; a cycle or a
// deeper nest falls back to an $obj handle rather than failing.
function toWire(v, depth, seen) {
  if (v === undefined || v === null) return null;
  const t = typeof v;
  if (t === 'string' || t === 'number' || t === 'boolean') return v;
  const known = ids.get(v);                                  // already in the node registry (window is no Node
  if (known !== undefined) return { $node: known, t: pxType(v) };   // instance, but it is node 2): its node handle
  if (v instanceof Node) return { $node: idOf(v), t: pxType(v) };
  if (Array.isArray(v) || v instanceof NodeList || v instanceof HTMLCollection) {
    if (depth >= 8 || seen.has(v)) return { $obj: objHandle(v), t: pxType(v) };
    seen.add(v); const out = Array.from(v, (x) => toWire(x, depth + 1, seen)); seen.delete(v); return out;
  }
  if (t === 'object' && (Object.getPrototypeOf(v) === Object.prototype || Object.getPrototypeOf(v) === null)) {
    if (depth >= 8 || seen.has(v)) return { $obj: objHandle(v), t: pxType(v) };
    seen.add(v); const out = {};
    for (const k of Object.keys(v)) out[k] = toWire(v[k], depth + 1, seen);
    seen.delete(v); return out;
  }
  return { $obj: objHandle(v), t: pxType(v) };
}
const wire = (v) => toWire(v, 0, new Set());
// a wire value back to the page-side value it names: handles resolve through the two registries, plain data rebuilds
function fromWire(w) {
  if (Array.isArray(w)) return w.map(fromWire);
  if (w && typeof w === 'object') {
    if ('$node' in w) return node(w.$node);
    if ('$obj' in w) return objs.get(w.$obj);
    if ('$err' in w) throw new Error(w.$err);
    const out = {}; for (const k of Object.keys(w)) out[k] = fromWire(w[k]); return out;
  }
  return w;
}
// The blocking half of the executor, ridden on the `q` channel as query kinds. Every failure is caught here and
// answered as {"$err": …}: the frame pump only logs a throwing op, so an executor that threw would leave the guest
// blocked on its query forever.
function pxQuery(kind, a) {
  try {
    switch (kind) {
      case 'pxget': return wire(fromWire(a[0])[a[1]]);
      case 'pxcall': { const target = fromWire(a[0]), args = a.slice(2).map(fromWire);
        return wire(a[1] == null ? target(...args) : target[a[1]](...args)); }
      case 'pxnew': { const ctor = fromWire(a[0]); return wire(new ctor(...a.slice(1).map(fromWire))); }
      // the explicit page-global HANDLE source: an object or function global answers a handle, never its members as
      // data — d3's namespace is a plain object, and wire() would send it as a map no px-call can target (MEASURED
      // 2026-10-27, vs/ex/reagami_counter: "not a page handle: {pointRadial …}"); a node (window is node 2) stays a
      // node handle, a primitive itself
      case 'pxglobal': { const v = window[a[0]];
        return v !== null && (typeof v === 'object' || typeof v === 'function') && !ids.has(v) && !(v instanceof Node)
          ? { $obj: objHandle(v), t: pxType(v) } : wire(v); }
      default: return null;
    }
  } catch (e) { return { $err: String(e && e.message || e) }; }
}
// The observer kinds answer on the guest's request channel, repeatedly: {"t":"obs","r":oid,"more":true,"v":[…]}.
// Entries are plain data whose target is the observed node as a wire value; nothing else is captured — the guest
// reads whatever else it needs through pxget.
function pxObserve(oid, kind, target, opts) {
  let ob;
  if (kind === 'mutation') ob = new MutationObserver((rs) => send({ t: 'obs', r: oid, more: true,
    v: rs.map((r) => ({ type: r.type, target: wire(r.target), attributeName: r.attributeName })) }));
  else if (kind === 'resize') ob = new ResizeObserver((rs) => send({ t: 'obs', r: oid, more: true,
    v: rs.map((r) => ({ target: wire(r.target), width: r.contentRect.width, height: r.contentRect.height })) }));
  else if (kind === 'intersection') ob = new IntersectionObserver((rs) => send({ t: 'obs', r: oid, more: true,
    v: rs.map((r) => ({ target: wire(r.target), isIntersecting: r.isIntersecting, ratio: r.intersectionRatio })) }), opts);
  else throw new Error('px: no observer kind ' + kind);
  observers.set(oid, ob);
  ob.observe(target, opts);
}

function query(kind, a) {
  switch (kind) {
    case 'prop': { const v = node(a[0])[a[1]]; return v instanceof Node ? idOf(v) : v; }
    case 'rect': { const r = node(a[0]).getBoundingClientRect();
      return { x: r.x, y: r.y, left: r.left, top: r.top, right: r.right, bottom: r.bottom, width: r.width, height: r.height }; }
    case 'sel': { const s = getSelection(); return s && s.anchorNode ? { an: idOf(s.anchorNode), ao: s.anchorOffset,
      fn: idOf(s.focusNode), fo: s.focusOffset, text: String(s) } : null; }
    case 'active': return idOf(document.activeElement);
    case 'contains': return node(a[0]).contains(node(a[1]));
    case 'qs': return idOf(node(a[0]).querySelector(a[1]));
    case 'computed': { const c = getComputedStyle(node(a[0])), o = {};
      for (let i = 0; i < c.length; i++) o[c[i]] = c.getPropertyValue(c[i]); return o; }
    case 'pxget': case 'pxcall': case 'pxnew': case 'pxglobal': return pxQuery(kind, a);
    default: return null;
  }
}
const headers = (s) => Object.fromEntries(s.trim().split(/[\r\n]+/).filter(Boolean)
  .map((l) => [l.slice(0, l.indexOf(':')).trim().toLowerCase(), l.slice(l.indexOf(':') + 1).trim()]));
const sources = new Map(), workers = new Map();

const ops = {
  el: (id, tag, ns) => put(id, ns ? document.createElementNS(ns, tag) : document.createElement(tag)),
  tx: (id, text) => put(id, document.createTextNode(text)),
  cm: (id, text) => put(id, document.createComment(text)),
  fr: (id) => put(id, document.createDocumentFragment()),
  at: (id, n, v, ns) => (ns ? node(id).setAttributeNS(ns, n, v) : node(id).setAttribute(n, v)),
  ra: (id, n) => node(id).removeAttribute(n),
  pr: (id, n, v) => { if (n === 'vsSelect') node(id).select(); else node(id)[n] = v; },
  st: (id, p, v) => (v == null ? node(id).style.removeProperty(p) : node(id).style.setProperty(p, v)),
  cl: (id, c, on) => node(id).classList.toggle(c, on),
  ap: (p, c) => node(p).appendChild(node(c)),
  ib: (p, c, r) => node(p).insertBefore(node(c), node(r)),
  rc: (p, c) => { const n = node(c); if (n && n.parentNode === node(p)) node(p).removeChild(n); },
  rp: (p, n, o) => node(p).replaceChild(node(n), node(o)),
  on: listen,
  off: (id, type, lid) => { const l = listeners.get(lid); if (l) l[0].removeEventListener(l[1], l[2], { capture: l[3] });
    listeners.delete(lid); },
  fo: (id) => node(id).focus(), bl: (id) => node(id).blur(), sv: (id) => node(id).scrollIntoView({ block: 'nearest' }),
  sel: (an, ao, fn, fo) => { const s = getSelection();
    if (an == null) s.removeAllRanges(); else s.setBaseAndExtent(node(an), ao, node(fn), fo); },
  q: (qid, kind, ...a) => send({ t: 'a', q: qid, v: query(kind, a) }),
  pxs: (target, name, v) => { fromWire(target)[name] = fromWire(v); },   // the executor's set: queued, in order with
                                                           // the other ops; a later query flushes it first, so a
                                                           // pxget after a pxs reads the value the pxs wrote
  pxraf: (rid) => requestAnimationFrame((ts) => send({ t: 'raf', r: rid, v: ts })),
  pxobs: (oid, kind, target, opts) => pxObserve(oid, kind, fromWire(target), opts === undefined ? undefined : fromWire(opts)),
  pxunobs: (oid) => { const ob = observers.get(oid); if (ob) ob.disconnect(); observers.delete(oid); },
  fetch: (rid, url, init) => fetch(url, { method: init.method, headers: init.headers, body: init.body ?? undefined })
    .then(async (r) => send({ t: 'fetch', r: rid, ok: r.ok, status: r.status, statusText: r.statusText, url: r.url,
                               headers: Object.fromEntries(r.headers), body: await r.text() }),
          (e) => send({ t: 'fetch', r: rid, error: String(e) })),
  xhr: (rid, method, url, hs, body) => { const x = new XMLHttpRequest(); x.open(method, url);
    for (const k in hs) x.setRequestHeader(k, hs[k]);
    x.onload = () => send({ t: 'xhr', r: rid, status: x.status, statusText: x.statusText, body: x.responseText,
                            headers: headers(x.getAllResponseHeaders()) });
    x.onerror = () => send({ t: 'xhr', r: rid, error: 'network', status: 0 });
    x.send(body ?? null); },
  es: (id, url) => { const s = new EventSource(url); sources.set(id, s);
    s.onmessage = (e) => send({ t: 'es', r: id, more: true, type: 'message', data: e.data });
    s.onerror = () => send({ t: 'es', r: id, more: true, type: 'error' }); },
  esx: (id) => { const s = sources.get(id); if (s) s.close(); sources.delete(id); },
  wk: (id, url) => { const w = new Worker(url); workers.set(id, w);
    w.onmessage = (e) => send({ t: 'wk', r: id, more: true, data: e.data }); },
  wp: (id, d) => workers.get(id)?.postMessage(d),
  wx: (id) => { workers.get(id)?.terminate(); workers.delete(id); },
  hist: (kind, state, url) => (kind === 'go' ? history.go(state)
    : history[kind === 'push' ? 'pushState' : 'replaceState'](state, '', url)),
  nav: (url) => { if (url !== location.href) location.href = url; }, reload: () => location.reload(),
  scroll: (...a) => window.scrollTo(...a),
  log: (level, text) => console[level](text),
  pd: () => { if (cur) cur.preventDefault(); },              // the guest's (.preventDefault e), applied to the live event
  sp: () => { if (cur) cur.stopPropagation(); },
};
addEventListener('popstate', (e) => send({ t: 'pop', href: location.href, state: e.state }));

// The vs.host families this page serves: the browser's storage (L14 C16), the timer (L15 C24), fetch (the network atom),
// worker (wasm programs in Web Workers, below) and the families a page names by module (below). opfs — text files by name in the origin-private
// file system's directory `vs`; idb — strings by key in an object store of the IndexedDB database `vs`. Each verb is ONE
// platform call; its answer goes back on fd 0 as {"t":"ans","r":rid,"v":…} ({"error":…} for a failure). `?no-opfs=1`
// leaves opfs out of the announcement (a page without OPFS, as the IndexedDB fallback's test needs).
const noOpfs = /[?&]no-opfs=1/.test(location.search) || !(navigator.storage && navigator.storage.getDirectory);
const opfsDir = () => navigator.storage.getDirectory().then((r) => r.getDirectoryHandle('vs', { create: true }));
let idbConn = null;
function idbOpen(store) {
  const open = (version) => new Promise((ok, no) => {
    const r = version ? indexedDB.open('vs', version) : indexedDB.open('vs');
    r.onupgradeneeded = () => { if (!r.result.objectStoreNames.contains(store)) r.result.createObjectStore(store); };
    r.onsuccess = () => ok(r.result); r.onerror = () => no(r.error);
  });
  return (idbConn ? Promise.resolve(idbConn) : open()).then((db) => {
    if (db.objectStoreNames.contains(store)) return (idbConn = db);
    const v = db.version + 1; db.close(); idbConn = null;
    return open(v).then((d) => (idbConn = d));
  });
}
const idbReq = (store, mode, f) => idbOpen(store).then((db) => new Promise((ok, no) => {
  const r = f(db.transaction(store, mode).objectStore(store)); r.onsuccess = () => ok(r.result); r.onerror = () => no(r.error);
}));
const hostOps = {
  opfs: {
    write: (name, v) => opfsDir().then((d) => d.getFileHandle(name, { create: true })).then((h) => h.createWritable())
      .then(async (w) => { await w.write(v); await w.close(); return null; }),
    read: (name) => opfsDir().then((d) => d.getFileHandle(name)).then((h) => h.getFile()).then((f) => f.text(),
      (e) => { if (e && e.name === 'NotFoundError') return null; throw e; }),
    delete: (name) => opfsDir().then((d) => d.removeEntry(name)).then(() => null,
      (e) => { if (e && e.name === 'NotFoundError') return null; throw e; }),
    list: () => opfsDir().then(async (d) => { const out = []; for await (const k of d.keys()) out.push(k); return out; }),
  },
  idb: {
    get: (store, k) => idbReq(store, 'readonly', (o) => o.get(k)).then((v) => (v === undefined ? null : v)),
    put: (store, k, v) => idbReq(store, 'readwrite', (o) => o.put(v, k)).then(() => null),
    delete: (store, k) => idbReq(store, 'readwrite', (o) => o.delete(k)).then(() => null),
    keys: (store) => idbReq(store, 'readonly', (o) => o.getAllKeys()),
  },
  // `timer wait` (L15 C24): the core task loop's wait (core.vs task-sleep!) — the page's setTimeout answers it, and the
  // page keeps delivering the guest's events meanwhile
  // `timer count`: the waits answered so far (L15 C24 — the drivers' proof that the loop's waits went through this op)
  timer: { wait: (ms) => new Promise((ok) => setTimeout(() => { timerWaits++; ok(true); }, ms)), count: () => timerWaits },
  // `fetch get` (the network atom on this page, eve's doc/network-atoms/IMPL-PLAN.md §4.7): one platform fetch, answered as
  // the wasmtime host answers it (vs/term/hosts/wasmtime/vs-term op_fetch_get) — {status, headers (names lower-cased),
  // body}; `as` "b64": the body as base64 text of its bytes; `bodyAs` "b64": the request body is base64 text of the bytes
  // to send; `cf` is Cloudflare's option, which a page has not. A 4xx or 5xx is an answer; a refused request an error.
  fetch: {
    get: (url, method, headers, body, as, _cf, bodyAs) => fetch(url, { method, headers: headers || {},
      body: body == null ? undefined : bodyAs === 'b64' ? Uint8Array.from(atob(body), (c) => c.charCodeAt(0)) : body })
      .then(async (r) => {
        const h = {}; r.headers.forEach((v, k) => { h[k.toLowerCase()] = v; });
        let b;
        if (as === 'b64') { const u = new Uint8Array(await r.arrayBuffer()); let t = '';
          for (let i = 0; i < u.length; i += 32768) t += String.fromCharCode.apply(null, u.subarray(i, i + 32768)); b = btoa(t); }
        else b = await r.text();
        return { status: r.status, headers: h, body: b };
      }),
  },
};
// The families a page names beyond these, each served by an ES module the page names (set before this script loads:
// window.vsHostModules = {family: moduleUrl}): a verb is that module's export `family`'s function of the verb's name,
// imported on the family's first op. They are announced to the program and to its workers like the families above.
const modules = window.vsHostModules || {}, loaded = {};
function lookup(family, verb) {
  if (hostOps[family]) return Promise.resolve(hostOps[family][verb]);
  if (!modules[family]) return Promise.resolve(undefined);
  loaded[family] = loaded[family] || import(modules[family]);
  return loaded[family].then((m) => m[family] && m[family][verb]);
}
// one op of a program: its answer goes back through `reply` (the program's fd 0) as {"t":"ans","r":rid,"v":…}
function hostOp(reply, rid, family, verb, ...a) {
  const p = lookup(family, verb).then((f) => {
    if (!f) throw new Error('this page serves no op ' + family + '/' + verb);
    return f(...a);
  });
  p.then((v) => { if (rid !== null) reply({ t: 'ans', r: rid, v }); },
         (e) => { if (rid !== null) reply({ t: 'ans', r: rid, error: String(e && e.message || e) }); });
}

// A program's output cut into frames: each vs.host frame [rid, family, verb, arg …] to on.host, each vsdom batch to
// on.dom, every other byte to on.text. One cutter per program (the page's own, and each worker's below).
function cutter(on) {
  let out = '';                                             // the program's output not yet cut into frames
  return (bytes) => {
    out += dec.decode(bytes, { stream: true });
    for (;;) {
      const d = out.indexOf('\x1b_vsdom '), h = out.indexOf('\x1b_vshost ');
      const s = d < 0 ? h : h < 0 ? d : Math.min(d, h);
      if (s < 0) { if (out) on.text(out); out = ''; return; }
      if (s > 0) { on.text(out.slice(0, s)); out = out.slice(s); }
      const e = out.indexOf('\x1b\\');
      if (e < 0) return;                                    // the rest of the frame is still coming
      if (s === h) {                                        // a vs.host frame: [rid, family, verb, arg …]
        const [rid, family, verb, ...a] = JSON.parse(out.slice(9, e)); out = out.slice(e + 2);
        on.host(rid, family, verb, a);
        continue;
      }
      const batch = JSON.parse(out.slice(8, e)); out = out.slice(e + 2);
      on.dom(batch);
    }
  };
}
const take = cutter({
  host: (rid, family, verb, a) => hostOp(send, rid, family, verb, ...a),
  dom: (batch) => { for (const [op, ...a] of batch) { try { ops[op](...a); } catch (x) { console.error('vs.dom op', op, a, x); } } },
  text: (t) => console.log(t),
});

// `worker` (host.vs worker-spawn!, worker-send!, worker-close!): a wasm program this page runs in a Web Worker (worker.js,
// its own fd 0 ring) for the page's program. Mode "host": a vs.host worker program (VS_WORKER=1) — each send reaches it
// as {"t":"worker","text":…} and its worker-post-parent! frames come back as {"t":"wkr","r":wid,"text":…}. Mode
// "stdio": a plain program — a send is its fd 0's bytes as given, its output comes back as {"t":"wkr","r":wid,"out":…}.
// Its exit is {"t":"wkr","r":wid,"exit":code}. Its other vs.host frames are served here like the page program's own
// (the families announced to it: timer and the page's module families — a prove worker's `prove` ops).
const children = new Map();
let nextChild = 0;
const childFamilies = ['timer', 'random', ...Object.keys(modules)].join(',');
function spawnChild(url, mode) {
  const wid = ++nextChild, ring = makeRing(), stdio = mode === 'stdio', w = new Worker('worker.js');
  const toParent = (m) => send({ t: 'wkr', r: wid, ...m });
  const reply = (m) => ring.write(enc.encode(JSON.stringify(m) + '\n'));
  const cut = cutter({
    host: (rid, family, verb, a) => (family === 'worker' && verb === 'post' ? toParent({ text: a[0] })
      : hostOp(reply, rid, family, verb, ...a)),
    dom: () => console.warn('vs.dom: worker ' + wid + ' owns no DOM; its vsdom frame is dropped'),
    text: (t) => (stdio ? toParent({ out: t }) : console.log('[worker ' + wid + '] ' + t)),
  });
  w.onmessage = (e) => {
    if (e.data.out) cut(e.data.out);
    if ('exit' in e.data) { children.delete(wid); w.terminate(); toParent({ exit: e.data.exit }); }
  };
  w.postMessage({ sab: ring.sab, url, file: false, env: ['VS_HOST=browser-worker', 'VS_HOST_OPS=' + childFamilies,
                                                        ...(stdio ? [] : ['VS_WORKER=1'])] });
  children.set(wid, { w, ring, stdio });
  return wid;
}
// `random bytes n` (host.vs random-hex): n bytes of the platform's CSPRNG as hex — a compiled program has no random_get
hostOps.random = {
  bytes: (n) => Array.from(crypto.getRandomValues(new Uint8Array(n)), (b) => b.toString(16).padStart(2, '0')).join(''),
};
hostOps.worker = {
  spawn: (url, mode) => spawnChild(url, mode),
  send: (wid, text) => {
    const c = children.get(wid);
    if (!c) throw new Error('no worker ' + wid);
    c.ring.write(enc.encode(c.stdio ? text : JSON.stringify({ t: 'worker', text }) + '\n'));
    return null;
  },
  close: (wid) => { const c = children.get(wid); if (c) { c.w.terminate(); children.delete(wid); } return null; },
};

// `evedom frame` (vs.dom over eve.dom: vendor/eve's adapters/dom/vs): one eve.dom frame of the program's page-object
// ops, its bytes as base64 text, run by eve.dom.screen — the executor every eve guest uses, eve's page bundle
// (vendor/eve-dom/eve-dom.js, eve.dom.page's execFrame / setSender; loaded on the family's first op). The answer is the
// reply frame's base64. A program function the page calls later (an on* property, a listener, a timer) is a stub of
// the screen's, whose call reaches the program's fd 0 as {"t":"evedom","op":"cb","cb":id,"args":<base64 frame>}, and
// its release as {"t":"evedom","op":"rel","cb":id,"gen":g}.
const b64of = (u) => { let t = ''; for (let i = 0; i < u.length; i += 32768) t += String.fromCharCode.apply(null, u.subarray(i, i + 32768)); return btoa(t); };
let eveDomP = null;
const eveDom = () => eveDomP || (eveDomP = new Promise((ok, no) => {
  const s = document.createElement('script');
  s.src = 'vendor/eve-dom/eve-dom.js';
  s.onload = () => {
    const p = window.eve.dom.page;
    p.setSender(0, (m) => send({ t: 'evedom', op: m.op, cb: m.cb, gen: m.gen,
                                 args: m.args ? b64of(new Uint8Array(m.args)) : undefined }));
    ok(p);
  };
  s.onerror = () => no(new Error('eve.dom: the page bundle vendor/eve-dom/eve-dom.js did not load'));
  document.head.appendChild(s);
}));
hostOps.evedom = {
  frame: (b) => eveDom().then((p) => b64of(p.execFrame(Uint8Array.from(atob(b), (c) => c.charCodeAt(0)), 0))),
};

const env = ['VS_DOM=1', 'VS_DOM_HREF=' + location.href, 'VS_DOM_W=' + innerWidth, 'VS_DOM_H=' + innerHeight,
             'VS_HOST=browser-page', 'VS_HOST_OPS=' + [noOpfs ? 'idb' : 'opfs,idb', 'timer', 'fetch', 'worker', 'random', 'evedom',
                                                       ...Object.keys(modules)].join(',')];
const exited = (code) => { window.exitCode = code; console.log('[exit ' + code + ']'); };
if (jspiMode) {
  vsJspiStart('program.wasm', env, { out: take, onExit: exited }).then((p) => { jspi = p; early.forEach((b) => p.feed(b)); });
} else {
  const w = new Worker('worker.js');
  w.onmessage = (e) => {
    if (e.data.out) take(e.data.out);
    if ('exit' in e.data) exited(e.data.exit);
  };
  w.postMessage({ sab: main.sab, env, url: 'program.wasm', file: false });   // a vs.dom page has no file edge
}

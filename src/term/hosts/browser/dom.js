// The page host of a ValueScript program (src/term/hosts/browser): the program runs in worker.js (or on this thread under
// jspi.js); this thread pumps JSON lines into its fd 0 ring and reads its fd 1. Each vs.host frame (ESC _ vshost SP
// <json> ESC \) is one op of a family this page serves (storage, timer, fetch, worker, random, and evedom — eve.dom's
// executor, the program's DOM: vs.dom over eve.dom), answered on fd 0; other bytes are the program's output, shown in
// the console. Nothing is decided here: every op is one platform call (the evedom family: one eve.dom frame, run by
// eve's page executor, vendor/eve-dom).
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
      const n = Math.min(room, b.length), at = ((wi % SIZE) + SIZE) % SIZE, first = Math.min(n, SIZE - at);
      ring.set(b.subarray(0, first), at); if (n > first) ring.set(b.subarray(first, n), 0);   // one copy, split at the wrap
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
const feed = (b) => {
  if (jspiMode) { if (jspi) jspi.feed(b); else early.push(b); return; }
  main.write(b);
};
// one message on the program's fd 0; with `tail` (a Uint8Array) the line says "bytes": n and the n raw bytes follow it —
// vs.host THE WIRE, BYTES CROSS AS BYTES: a body the program asked for as bytes is never base64 text on this page
const lineOf = (m, tail) => enc.encode(JSON.stringify(tail ? { ...m, bytes: tail.length } : m) + '\n');
const send = (m, tail) => { feed(lineOf(m, tail)); if (tail && tail.length) feed(tail); };
// an op's answer with a tail: what an op resolves to when its answer's bytes are the tail (hostOp sends it so)
class Tail { constructor(v, bytes) { this.v = v; this.bytes = bytes; } }

let timerWaits = 0;                                        // `timer wait`s answered (hostOps.timer.count)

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
  // body}; `as` "bytes": the body's bytes as the answer's tail ("body" null) — the arrayBuffer's bytes straight into the
  // fd 0 ring, nothing encoded; `bodyAs` "bytes": the request body is the frame's tail (the op's last argument); `as` /
  // `bodyAs` "b64": base64 text (kept for its callers); `cf` is Cloudflare's option, which a page has not. A 4xx or 5xx
  // is an answer; a refused request an error.
  fetch: {
    get: (url, method, headers, body, as, _cf, bodyAs, tail) => fetch(url, { method, headers: headers || {},
      body: bodyAs === 'bytes' ? tail : body == null ? undefined : bodyAs === 'b64' ? Uint8Array.from(atob(body), (c) => c.charCodeAt(0)) : body })
      .then(async (r) => {
        const h = {}; r.headers.forEach((v, k) => { h[k.toLowerCase()] = v; });
        if (as === 'bytes') return new Tail({ status: r.status, headers: h, body: null }, new Uint8Array(await r.arrayBuffer()));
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
// one op of a program: its answer goes back through `reply` (the program's fd 0) as {"t":"ans","r":rid,"v":…} — with
// its tail when the op answers a Tail. A frame's tail, when it has one, is the op's last argument (in `a`)
function hostOp(reply, rid, family, verb, ...a) {
  const p = lookup(family, verb).then((f) => {
    if (!f) throw new Error('this page serves no op ' + family + '/' + verb);
    return f(...a);
  });
  p.then((v) => { if (rid !== null) { if (v instanceof Tail) reply({ t: 'ans', r: rid, v: v.v }, v.bytes); else reply({ t: 'ans', r: rid, v }); } },
         (e) => { if (rid !== null) reply({ t: 'ans', r: rid, error: String(e && e.message || e) }); });
}

// A program's output cut into frames: each vs.host frame [rid, family, verb, arg …] to on.host, every other byte to
// on.text (decoded as UTF-8, a character split across writes kept for the next). Cut as BYTES: a frame
// `ESC _ vshost SP #<n> SP <json> ESC \` has a TAIL, the n raw bytes after its end (vs.host THE WIRE), which is the op's
// last argument. One cutter per program (the page's own, and each worker's below).
const OPEN = enc.encode('\x1b_vshost '), CLOSE = enc.encode('\x1b\\');
function find(hay, needle, from) {
  for (let i = hay.indexOf(needle[0], from); i >= 0 && i <= hay.length - needle.length; i = hay.indexOf(needle[0], i + 1)) {
    let k = 1; while (k < needle.length && hay[i + k] === needle[k]) k++;
    if (k === needle.length) return i;
  }
  return -1;
}
function cutter(on) {
  let buf = new Uint8Array(0), held = null;                 // buf: output not yet cut; held: [op, n] whose tail is coming
  const td = new TextDecoder();
  const text = (b) => { const t = td.decode(b, { stream: true }); if (t) on.text(t); };
  return (bytes) => {
    if (buf.length) { const b = new Uint8Array(buf.length + bytes.length); b.set(buf); b.set(bytes, buf.length); buf = b; }
    else buf = bytes;
    for (;;) {
      if (held) {
        if (buf.length < held[1]) return;
        const [[rid, family, verb, ...a], n] = held; held = null;
        a.push(buf.slice(0, n)); buf = buf.subarray(n);
        on.host(rid, family, verb, a); continue;
      }
      const s = find(buf, OPEN, 0);
      if (s < 0) {                                          // keep a tail that could start an opener
        let keep = 0;
        for (let k = Math.min(OPEN.length - 1, buf.length); k > 0; k--) {
          let ok = true; for (let j = 0; j < k; j++) if (buf[buf.length - k + j] !== OPEN[j]) { ok = false; break; }
          if (ok) { keep = k; break; }
        }
        if (buf.length > keep) text(buf.subarray(0, buf.length - keep));
        buf = buf.slice(buf.length - keep); return;
      }
      if (s > 0) { text(buf.subarray(0, s)); buf = buf.subarray(s); }
      const e = find(buf, CLOSE, OPEN.length);
      if (e < 0) { buf = buf.slice(0); return; }            // the rest of the frame is still coming
      const t = dec.decode(buf.subarray(OPEN.length, e)); buf = buf.subarray(e + CLOSE.length);
      const m = /^#(\d+) /.exec(t), op = JSON.parse(m ? t.slice(m[0].length) : t);   // [rid, family, verb, arg …]
      if (m) { held = [op, Number(m[1])]; continue; }
      const [rid, family, verb, ...a] = op;
      on.host(rid, family, verb, a);
    }
  };
}
const take = cutter({
  host: (rid, family, verb, a) => hostOp(send, rid, family, verb, ...a),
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
  const reply = (m, tail) => { ring.write(lineOf(m, tail)); if (tail && tail.length) ring.write(tail); };
  const cut = cutter({
    host: (rid, family, verb, a) => (family === 'worker' && verb === 'post' ? toParent({ text: a[0] })
      : hostOp(reply, rid, family, verb, ...a)),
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
// the bundle loads while the program starts, not after its first frame asks for it (first paint waited on both in turn)
eveDom().catch((e) => console.error(String(e)));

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

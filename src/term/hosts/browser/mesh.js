// The browser mesh's bridge (mesh.html): the page side of a VS program's threads — Web Workers over ONE shared wasm memory.
// The mesh is BUILT by a VS program, mesh.vs (served as /mesh.wasm, run here in worker.js like any page program): how many
// threads, which export each one enters, with which arguments, in which order, and what a thread's end means are all
// decided there (operator, chat-peer IMPL-PLAN §U4: "There's a mesh. It's handled by the embedder. In the browser that's
// on the js side. But that's just the bridge. The mesh construction should be handled by logic in VS."). This file holds
// no thread count and no role; it serves the mesh program's vs.host family `mesh`, each verb one platform step:
//
//   mesh load <wasm-url> <sidecar-url>   the program's thread-transformed module, compiled ONCE, and the page's ONE shared
//                                        WebAssembly.Memory, sized by the module's sidecar (transform.py / the mesh link's
//                                        <module>.tcb.json: read, never guessed — initial and maximum pages, grown to hold
//                                        the TCB at tcb_base + tcb_size). Answers the sidecar's keys and `cores`
//                                        (navigator.hardwareConcurrency).
//   mesh spawn <argv> <env>              a Web Worker (mesh-worker.js) instantiating that module over that memory, with
//                                        that WASI argv and environment; answered once the instance exists:
//                                        {thread, exports}.
//   mesh call <thread> <export> <arg…>   that thread enters that export with those i32 arguments (a thread's calls run in
//                                        the order asked); answered when the call ends: {v} returned, {exit} proc_exit,
//                                        {trap} a trap or a host error, named.
//   mesh stop <thread>                   that thread's Worker is ended.
//
// Waiting and waking between threads is the wasm's own (memory.atomic.wait32 / notify over the shared memory — a Web
// Worker may block). Every thread's fd 1/2 is shown on the page as it is written; the mesh program's own output (text
// outside its vs.host frames — its `vs-mesh:` lines) is shown the same way. The run ends when the mesh program exits:
// window.__meshResult = {code, wallMs}; window.__meshState 'running' | 'done' | 'error'; window.__meshOut() the text so
// far. Without cross-origin isolation there is no SharedArrayBuffer and no shared memory: the page fails, named.
const SIZE = 1 << 16, enc = new TextEncoder(), dec = new TextDecoder();
const outEl = document.getElementById('out');
let outText = '';
const show = (s) => { outText += s; if (outEl) outEl.textContent += s; console.log(s); };
window.__meshState = 'running';
window.__meshResult = null;
window.__meshOut = () => outText;
const t0 = performance.now();
const end = (r) => { if (window.__meshState !== 'running') return; window.__meshResult = r; window.__meshState = r.error ? 'error' : 'done';
  console.log('[mesh-end ' + JSON.stringify(r) + ']'); };

// the mesh program's fd 0: a ring like dom.js's (bytes, then the write index, then the notify)
const sab = new SharedArrayBuffer(16 + SIZE), ctl = new Int32Array(sab, 0, 4), ring = new Uint8Array(sab, 16);
const pending = [];
function pump() {
  while (pending.length) {
    const b = pending[0], wi = Atomics.load(ctl, 0), room = SIZE - ((wi - Atomics.load(ctl, 1)) | 0);
    if (room <= 0) { setTimeout(pump, 4); return; }
    const n = Math.min(room, b.length);
    for (let i = 0; i < n; i++) ring[(wi + i) % SIZE] = b[i];
    Atomics.store(ctl, 0, (wi + n) | 0); Atomics.notify(ctl, 0);
    if (n < b.length) { pending[0] = b.subarray(n); setTimeout(pump, 4); return; }
    pending.shift();
  }
}
const send = (m) => { pending.push(enc.encode(JSON.stringify(m) + '\n')); if (pending.length === 1) pump(); };
const answer = (rid, p) => p.then((v) => { if (rid !== null) send({ t: 'ans', r: rid, v: v === undefined ? null : v }); },
                                  (e) => { if (rid !== null) send({ t: 'ans', r: rid, error: String(e && e.message || e) }); });

// ── the family `mesh` ────────────────────────────────────────────────────────────────────────────────────────────
let module = null, memory = null;
const threads = [];                                         // index = the thread's number: {w, calls: Map seq -> resolve}
window.__meshThreads = () => threads.length;                // how many the mesh program spawned (a driver reads it)
let nextSeq = 0;
const mesh = {
  load: async (wasmUrl, sideUrl) => {
    const r = await fetch(sideUrl);
    if (!r.ok) throw new Error(`no sidecar at ${sideUrl} (${r.status}): refusing to guess the TCB address`);
    const side = await r.json();
    module = await WebAssembly.compileStreaming(fetch(wasmUrl));
    memory = new WebAssembly.Memory({ shared: true, initial: side.mem_initial, maximum: side.mem_maximum });
    const need = side.tcb_base + side.tcb_size;
    if (memory.buffer.byteLength < need) memory.grow(Math.ceil((need - memory.buffer.byteLength) / 65536));
    return { ...side, cores: navigator.hardwareConcurrency || 1 };
  },
  spawn: (argv, env) => new Promise((ok, no) => {
    if (!module) throw new Error('mesh spawn before mesh load');
    const k = threads.length, w = new Worker('mesh-worker.js'), th = { w, calls: new Map() };
    threads.push(th);
    w.onmessage = (e) => {
      const m = e.data;
      if (m.t === 'out') show(dec.decode(m.out));
      else if (m.t === 'spawned') { if (m.error) no(new Error(`thread ${k}: ${m.error}`)); else ok({ thread: k, exports: m.exports }); }
      else if (m.t === 'called') {
        const f = th.calls.get(m.seq); th.calls.delete(m.seq);
        if (f) f('trap' in m ? { trap: m.trap } : 'exit' in m ? { exit: m.exit } : { v: m.v });
      }
    };
    // an uncaught error in the Worker itself (outside a call's try): every call it holds ends in it, named
    w.onerror = (e) => { e.preventDefault(); const why = `thread ${k}: worker error: ${e.message || 'unknown'}`;
      for (const f of th.calls.values()) f({ trap: why }); th.calls.clear(); no(new Error(why)); };
    w.postMessage({ t: 'spawn', module, memory, args: argv, env });
  }),
  call: (k, name, ...args) => new Promise((ok) => {
    const th = threads[k];
    if (!th) throw new Error('no thread ' + k);
    const seq = ++nextSeq;
    th.calls.set(seq, ok);
    th.w.postMessage({ t: 'call', seq, name, args });
  }),
  stop: (k) => { const th = threads[k]; if (th) { th.w.terminate(); for (const f of th.calls.values()) f({ trap: 'stopped' }); th.calls.clear(); } return null; },
};

// the mesh program's output cut into frames (dom.js's cutter): a frame [rid, family, verb, arg …] is an op, the rest is text
let cut = '';
function take(bytes) {
  cut += dec.decode(bytes, { stream: true });
  for (;;) {
    const s = cut.indexOf('\x1b_vshost ');
    if (s < 0) { if (cut) show(cut); cut = ''; return; }
    if (s > 0) { show(cut.slice(0, s)); cut = cut.slice(s); }
    const e = cut.indexOf('\x1b\\');
    if (e < 0) return;
    const [rid, family, verb, ...a] = JSON.parse(cut.slice(9, e)); cut = cut.slice(e + 2);
    const f = family === 'mesh' && mesh[verb];
    answer(rid, f ? Promise.resolve().then(() => f(...a)) : Promise.reject(new Error(`this page serves no op ${family}/${verb}`)));
  }
}

if (typeof SharedArrayBuffer === 'undefined' || !crossOriginIsolated) {
  show('vs-mesh: crash: the page is not cross-origin isolated (COOP/COEP): no SharedArrayBuffer, no shared memory, no mesh\n');
  end({ error: 'not cross-origin isolated' });
} else {
  const w = new Worker('worker.js');
  w.onmessage = (e) => {
    if (e.data.out) take(e.data.out);
    if ('exit' in e.data) {
      for (let k = 0; k < threads.length; k++) mesh.stop(k);
      end({ code: e.data.exit, wallMs: Math.round(performance.now() - t0) });   // the mesh program's code: main's, or its crash's
    }
  };
  w.onerror = (e) => end({ error: 'the mesh program failed: ' + (e.message || 'worker error') });
  w.postMessage({ sab, url: 'mesh.wasm', file: false,
                  env: ['VS_HOST=browser-mesh', 'VS_HOST_OPS=mesh', 'VS_PAGE_HREF=' + location.href] });
}

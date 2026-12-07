// The browser mesh's bridge: the vs.host family `mesh`, an ES module the page host (dom.js) imports by name
// (window.vsHostModules.mesh, set by mesh-page.js) — the page side of a VS program's threads: Web Workers over ONE shared
// wasm memory. The mesh is BUILT by a VS program, mesh.vs, which dom.js runs as its page program (/program.wasm on a mesh
// site) with every family dom.js serves: how many threads, which export each one enters, with which arguments, in which
// order, which thread's vs.host ops the page serves, where the page's events go, and what a thread's end means are all
// decided there (operator, chat-peer IMPL-PLAN §U4: "There's a mesh. It's handled by the embedder. In the browser that's
// on the js side. But that's just the bridge. The mesh construction should be handled by logic in VS."). This file holds
// no thread count and no role; each verb is one platform step:
//
//   mesh load <wasm-url> <sidecar-url>   the program's thread-transformed module, compiled ONCE, and the page's ONE shared
//                                        WebAssembly.Memory, sized by the module's sidecar (transform.py / the mesh link's
//                                        <module>.tcb.json: read, never guessed — initial and maximum pages, grown to hold
//                                        the TCB at tcb_base + tcb_size). Answers the sidecar's keys and `cores`
//                                        (navigator.hardwareConcurrency).
//   mesh spawn <argv> <env> <stdin>      a Web Worker (mesh-worker.js) instantiating that module over that memory, with
//                                        that WASI argv and environment, and — stdin true — an fd 0 ring `mesh feed`
//                                        writes (false: fd 0 at its end); answered once the instance exists:
//                                        {thread, exports}.
//   mesh call <thread> <export> <arg…>   that thread enters that export with those i32 arguments (a thread's calls run in
//                                        the order asked); answered when the call ends: {v} returned, {exit} proc_exit,
//                                        {trap} a trap or a host error, named.
//   mesh next                            the vs.host frames the threads wrote since the last `next`, oldest first, each
//                                        {thread, rid, op: [family verb arg …]}; answered when there is at least one.
//   mesh feed <thread> <text>            text into that thread's fd 0 ring (an answer or an event line the mesh program
//                                        routes there).
//   mesh stop <thread>                   that thread's Worker is ended.
//
// A thread's output is cut like dom.js cuts a program's (ESC _ vshost SP <json> ESC \): frames wait for `mesh next`,
// every other byte is shown (mesh-page.js's window.__meshShow: the page's #out and the console). Waiting and waking between threads is
// the wasm's own (memory.atomic.wait32 / notify over the shared memory — a Web Worker may block).
const RING = 1 << 20, enc = new TextEncoder(), dec = new TextDecoder();

// a thread's fd 0 ring (dom.js's makeRing: bytes, then the write index, then the notify; what does not fit waits)
function makeRing() {
  const sab = new SharedArrayBuffer(16 + RING), ctl = new Int32Array(sab, 0, 4), ring = new Uint8Array(sab, 16);
  const pending = [];
  function pump() {
    while (pending.length) {
      const b = pending[0], wi = Atomics.load(ctl, 0), room = RING - ((wi - Atomics.load(ctl, 1)) | 0);
      if (room <= 0) { setTimeout(pump, 4); return; }
      const n = Math.min(room, b.length);
      for (let i = 0; i < n; i++) ring[(wi + i) % RING] = b[i];
      Atomics.store(ctl, 0, (wi + n) | 0); Atomics.notify(ctl, 0);
      if (n < b.length) { pending[0] = b.subarray(n); setTimeout(pump, 4); return; }
      pending.shift();
    }
  }
  return { sab, write(b) { pending.push(b); if (pending.length === 1) pump(); },
           close() { Atomics.store(ctl, 2, 1); Atomics.notify(ctl, 0); } };
}

const show = (s) => (window.__meshShow ? window.__meshShow(s) : console.log(s));
// one thread's output: frames to the `next` queue, text shown
function cutter(k) {
  let out = '';
  return (bytes) => {
    out += dec.decode(bytes, { stream: true });
    for (;;) {
      const s = out.indexOf('\x1b_vshost ');
      if (s < 0) { if (out) show(out); out = ''; return; }
      if (s > 0) { show(out.slice(0, s)); out = out.slice(s); }
      const e = out.indexOf('\x1b\\');
      if (e < 0) return;
      const [rid, ...op] = JSON.parse(out.slice(9, e)); out = out.slice(e + 2);
      frames.push({ thread: k, rid, op });
      if (waiting) { const f = waiting; waiting = null; f(frames.splice(0)); }
    }
  };
}

let module = null, memory = null, nextSeq = 0, waiting = null;
const threads = [], frames = [];                            // threads: index = the thread's number {w, ring, calls}
window.__meshThreads = () => threads.length;                // how many the mesh program spawned (a driver reads it)
const stop = (k) => { const th = threads[k]; if (!th) return;
  th.w.terminate(); if (th.ring) th.ring.close(); for (const f of th.calls.values()) f({ trap: 'stopped' }); th.calls.clear(); };
window.__meshStopAll = () => { for (let k = 0; k < threads.length; k++) stop(k); };   // the page's end (mesh-page.js)

export const mesh = {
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
  spawn: (argv, env, stdin) => new Promise((ok, no) => {
    if (!module) throw new Error('mesh spawn before mesh load');
    const k = threads.length, w = new Worker('mesh-worker.js'), ring = stdin ? makeRing() : null;
    const th = { w, ring, calls: new Map() }, take = cutter(k);
    threads.push(th);
    w.onmessage = (e) => {
      const m = e.data;
      if (m.t === 'out') take(m.out);
      else if (m.t === 'spawned') { if (m.error) no(new Error(`thread ${k}: ${m.error}`)); else ok({ thread: k, exports: m.exports }); }
      else if (m.t === 'called') {
        const f = th.calls.get(m.seq); th.calls.delete(m.seq);
        if (f) f('trap' in m ? { trap: m.trap } : 'exit' in m ? { exit: m.exit } : { v: m.v });
      }
    };
    // an uncaught error in the Worker itself (outside a call's try): every call it holds ends in it, named
    w.onerror = (e) => { e.preventDefault(); const why = `thread ${k}: worker error: ${e.message || 'unknown'}`;
      for (const f of th.calls.values()) f({ trap: why }); th.calls.clear(); no(new Error(why)); };
    w.postMessage({ t: 'spawn', module, memory, args: argv, env, sab: ring ? ring.sab : undefined });
  }),
  call: (k, name, ...args) => new Promise((ok) => {
    const th = threads[k];
    if (!th) throw new Error('no thread ' + k);
    const seq = ++nextSeq;
    th.calls.set(seq, ok);
    th.w.postMessage({ t: 'call', seq, name, args });
  }),
  next: () => (frames.length ? frames.splice(0) : new Promise((ok) => { waiting = ok; })),
  feed: (k, text) => { const th = threads[k];
    if (!th || !th.ring) throw new Error('thread ' + k + ' has no fd 0 ring');
    th.ring.write(enc.encode(text)); return null; },
  stop: (k) => { stop(k); return null; },
};

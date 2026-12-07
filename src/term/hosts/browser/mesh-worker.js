// One thread of the browser mesh (mesh.js's `mesh spawn`): an instance of the page's ONE compiled module over the page's
// ONE shared memory, in this Web Worker, running the exports it is told to call, in order. It decides nothing — which
// export, with which arguments, on which thread and when is the mesh program's (mesh.vs); this file supplies the WASI,
// instantiates, makes each call and reports how it ended:
//   {t:'spawned', exports}                        the instance exists (its active data segments are in the memory)
//   {t:'called', seq, v}                          call `seq` returned v (a number, or null for no result)
//   {t:'called', seq, exit}                       call `seq` ended in proc_exit(exit)
//   {t:'called', seq, trap}                       call `seq` trapped or threw: the message, named
//   {t:'out', fd, out}                            one fd_write's bytes (fd 1 or 2)
// The spawn message: {t:'spawn', module, memory, args, env, sab} — sab, when given, is fd 0's ring.
// The WASI is the terminal page's (worker.js): args and environ as the spawn gives them; fd 0 the thread's ring when the
// spawn gives one (mesh.js `mesh feed` writes it: the vs.host answers and events the mesh program routes to this thread),
// else at its end; fd 1/2 to the page (one message per fd_write), clocks, poll_oneoff over the ring and a clock
// (Atomics.wait — this thread sleeps, the others run), the platform's entropy copied in, proc_exit. The filesystem family
// is present — a VS artifact imports every one, so each must be callable — answering what the terminal page answers with
// no preopen: EBADF, and ENOTCAPABLE for the mutations (so `slurp` throws).
let mem = null, inst = null, args = ['program'], env = [];
let ctl = null, ring = null, SIZE = 0;                     // fd 0's ring (worker.js's layout), when the spawn gives one
const avail = () => (ctl ? (Atomics.load(ctl, 0) - Atomics.load(ctl, 1)) | 0 : 0);
const closed = () => !ctl || Atomics.load(ctl, 2) === 1;
// wait for input: the write index read once, emptiness judged against it, the wait on that same value (worker.js waitInput)
function waitInput(ms) { const s = Atomics.load(ctl, 0); if (((s - Atomics.load(ctl, 1)) | 0) === 0 && !closed()) Atomics.wait(ctl, 0, s, ms); }
const EBADF = 8, ENOTCAPABLE = 76;
const dv = () => new DataView(mem.buffer), u8 = () => new Uint8Array(mem.buffer);
const enc = new TextEncoder();
const sleeper = new Int32Array(new SharedArrayBuffer(4));
function strings(list, ptrs, buf) { const v = dv(), m = u8(); let o = buf;
  list.forEach((s, i) => { const b = enc.encode(s + '\0'); v.setUint32(ptrs + 4 * i, o, true); m.set(b, o); o += b.length; }); return 0; }
function sizes(list, cp, sp) { const v = dv(); v.setUint32(cp, list.length, true);
  v.setUint32(sp, list.reduce((n, s) => n + enc.encode(s).length + 1, 0), true); return 0; }
class Exit { constructor(c) { this.code = c; } }
const wasi = {
  args_sizes_get: (c, s) => sizes(args, c, s), args_get: (p, b) => strings(args, p, b),
  environ_sizes_get: (c, s) => sizes(env, c, s), environ_get: (p, b) => strings(env, p, b),
  fd_prestat_get: () => EBADF, path_open: () => EBADF, path_filestat_get: () => EBADF, fd_readdir: () => EBADF,
  fd_pread: () => EBADF, fd_pwrite: () => EBADF,
  path_create_directory: () => ENOTCAPABLE, path_unlink_file: () => ENOTCAPABLE,
  path_remove_directory: () => ENOTCAPABLE, path_rename: () => ENOTCAPABLE,
  fd_close: () => 0,
  fd_read(fd, iovs, n, nread) {
    if (fd !== 0) return EBADF;
    const v = dv(), m = u8(); let got = 0;
    while (avail() === 0 && !closed()) waitInput(Infinity);
    if (ctl) { let ri = Atomics.load(ctl, 1);
      for (let i = 0; i < n; i++) { const p = v.getUint32(iovs + 8 * i, true), len = v.getUint32(iovs + 8 * i + 4, true);
        for (let k = 0; k < len && avail() > 0; k++) { m[p + k] = ring[ri % SIZE]; ri = (ri + 1) | 0; Atomics.store(ctl, 1, ri); got++; } } }
    v.setUint32(nread, got, true); return 0;   // 0 bytes: the end of input (no ring, or the ring closed and drained)
  },
  fd_write(fd, iovs, n, nw) {
    if (fd !== 1 && fd !== 2) return EBADF;
    const v = dv(), m = u8(); const parts = []; let total = 0;
    for (let i = 0; i < n; i++) { const p = v.getUint32(iovs + 8 * i, true), len = v.getUint32(iovs + 8 * i + 4, true);
      parts.push(m.slice(p, p + len)); total += len; }
    const out = new Uint8Array(total); let o = 0; for (const x of parts) { out.set(x, o); o += x.length; }
    postMessage({ t: 'out', fd, out }, [out.buffer]);
    v.setUint32(nw, total, true); return 0;
  },
  fd_filestat_get(fd, buf) { if (fd > 2) return EBADF; u8().fill(0, buf, buf + 64); dv().setUint8(buf + 16, fd === 0 ? 0 : 2); return 0; },
  random_get(buf, len) { const r = new Uint8Array(len); crypto.getRandomValues(r); u8().set(r, buf); return 0; },
  clock_time_get(cid, _p, out) { const ns = cid === 0 ? BigInt(Date.now()) * 1000000n : BigInt(Math.round(performance.now() * 1e6));
    dv().setBigUint64(out, ns, true); return 0; },
  poll_oneoff(subs, events, n, nevents) {
    // fd 0 is ready when its ring holds bytes or has ended (no ring: at its end, ready at once); otherwise the thread
    // sleeps on the ring's write index (an input byte wakes it) or a private word, for at most the clock's timeout
    const v = dv(); let fdSub = -1, clockNs = null;
    for (let i = 0; i < n; i++) { const s = subs + 48 * i, tag = v.getUint8(s + 8);
      if (tag === 1 || tag === 2) fdSub = i;
      else if (tag === 0) { const t = Number(v.getBigUint64(s + 24, true)); clockNs = clockNs === null ? t : Math.min(clockNs, t); } }
    const ms = clockNs === null ? Infinity : clockNs / 1e6;
    if (fdSub >= 0) { if (ctl) waitInput(ms); }
    else if (ctl) Atomics.wait(ctl, 0, Atomics.load(ctl, 0), ms);
    else if (clockNs !== null) Atomics.wait(sleeper, 0, 0, ms);
    const ready = fdSub >= 0 && (avail() > 0 || closed());
    let k = 0;
    for (let i = 0; i < n; i++) { const s = subs + 48 * i, tag = v.getUint8(s + 8);
      if ((i === fdSub && ready) || (tag === 0 && !ready)) { const e = events + 32 * k++;
        u8().fill(0, e, e + 32); v.setBigUint64(e, v.getBigUint64(s, true), true); v.setUint8(e + 10, tag); } }
    v.setUint32(nevents, k, true); return 0;
  },
  proc_exit(c) { throw new Exit(c); },
};
const said = (x) => (x && x.message ? x.message : String(x));
onmessage = async (e) => {
  const m = e.data;
  if (m.t === 'spawn') {
    mem = m.memory; args = m.args; env = m.env;
    if (m.sab) { ctl = new Int32Array(m.sab, 0, 4); ring = new Uint8Array(m.sab, 16); SIZE = ring.length; }
    try {
      inst = await WebAssembly.instantiate(m.module, { wasi_snapshot_preview1: wasi, env: { memory: m.memory } });
    } catch (x) {
      postMessage({ t: 'spawned', error: 'cannot instantiate: ' + said(x) });
      return;
    }
    postMessage({ t: 'spawned', exports: Object.keys(inst.exports) });
  } else if (m.t === 'call') {
    const f = inst && inst.exports[m.name];
    if (typeof f !== 'function') { postMessage({ t: 'called', seq: m.seq, trap: 'no export ' + m.name }); return; }
    try {
      const v = f(...m.args);
      postMessage({ t: 'called', seq: m.seq, v: v === undefined ? null : Number(v) });
    } catch (x) {
      if (x instanceof Exit) postMessage({ t: 'called', seq: m.seq, exit: x.code });
      else postMessage({ t: 'called', seq: m.seq, trap: (x instanceof WebAssembly.RuntimeError ? 'trap: ' : 'error: ') + said(x) });
    }
  }
};

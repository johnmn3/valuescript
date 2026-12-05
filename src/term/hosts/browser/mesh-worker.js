// One thread of the browser mesh (mesh.js's `mesh spawn`): an instance of the page's ONE compiled module over the page's
// ONE shared memory, in this Web Worker, running the exports it is told to call, in order. It decides nothing — which
// export, with which arguments, on which thread and when is the mesh program's (mesh.vs); this file supplies the WASI,
// instantiates, makes each call and reports how it ended:
//   {t:'spawned', exports}                        the instance exists (its active data segments are in the memory)
//   {t:'called', seq, v}                          call `seq` returned v (a number, or null for no result)
//   {t:'called', seq, exit}                       call `seq` ended in proc_exit(exit)
//   {t:'called', seq, trap}                       call `seq` trapped or threw: the message, named
//   {t:'out', fd, out}                            one fd_write's bytes (fd 1 or 2)
// The WASI is the terminal page's (worker.js) with no ring: args and environ as the spawn gives them, fd 0 at its end,
// fd 1/2 to the page (one message per fd_write), clocks, poll_oneoff over a clock (Atomics.wait on a private word — this
// thread sleeps, the others run), the platform's entropy copied in, proc_exit. The filesystem family is present — a VS
// artifact imports every one, so each must be callable — answering what the terminal page answers with no preopen:
// EBADF, and ENOTCAPABLE for the mutations (so `slurp` throws).
let mem = null, inst = null, args = ['program'], env = [];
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
  fd_read(fd, _iovs, _n, nread) { if (fd !== 0) return EBADF; dv().setUint32(nread, 0, true); return 0; },   // fd 0: at its end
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
    // a clock subscription sleeps this thread for its timeout; fd 0 is at its end, so an fd subscription is ready at once
    const v = dv(); let fdSub = -1, clockNs = null;
    for (let i = 0; i < n; i++) { const s = subs + 48 * i, tag = v.getUint8(s + 8);
      if (tag === 1 || tag === 2) fdSub = i;
      else if (tag === 0) { const t = Number(v.getBigUint64(s + 24, true)); clockNs = clockNs === null ? t : Math.min(clockNs, t); } }
    if (fdSub < 0 && clockNs !== null) Atomics.wait(sleeper, 0, 0, clockNs / 1e6);
    let k = 0;
    for (let i = 0; i < n; i++) { const s = subs + 48 * i, tag = v.getUint8(s + 8);
      if ((fdSub >= 0 && i === fdSub) || (fdSub < 0 && tag === 0)) { const e = events + 32 * k++;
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

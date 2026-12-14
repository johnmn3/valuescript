#!/usr/bin/env -S node --no-warnings
// vs-load-node — the JS embedder of the dynamic-link ABI (vs/docs/dynamic-link-abi.md), Node on V8: the same requests
// and rows as the C embedder (vs/term/hosts/c/vs-embed.c, §6), the same resolution rule (§3).
//   vs/term/hosts/node/vs-load-node.mjs [--memory <initial>:<maximum>] --dir <host>::<guest> <image.wasm> <argv…>
// The image runs in a Worker under node:wasi (preview1) — the vs-term-node precedent (worker.mjs). Its fd 0 is this
// host's: requests arrive through a ring in a SharedArrayBuffer, and a load or a call this host is asked for runs at
// the image's read point, in the image's own realm, against its exported memory (a shared WebAssembly.Memory). A
// WebAssembly.Table cannot be shared across Workers, so every other Worker (`spawn`) instantiates every loaded record
// itself, at start and on each load. Host wrapper only (vs/CLAUDE.md: "For node, we can use JS"): it supplies imports,
// instantiates, spawns Workers and moves bytes; it decides nothing a program means.
import { Worker, isMainThread, workerData, parentPort } from 'node:worker_threads';
import fs from 'node:fs';
import { capRefusal } from './vs-caps.mjs';   // THE LOADER RULE (release gate G9): load refuses an ungranted leaf

const now = () => process.hrtime.bigint();
const us = (a, b) => Number((b - a) / 1000n);

// ── a thread's records: §3's rule — env.memory the session's memory, `c.<name>` the image's export `<name>` (U2.1's
// f<i> g<i> t<i> tbl), any other `<mod>.<name>` the image's export of that whole name, a function nothing exports a
// trap stub LEG!<mod>.<name>, anything else refuses. §4: a record exporting invoke.d0…d3 takes its row R (once, from
// the image's vr-row-alloc over the shared row word) and fills 4R…4R+3 of this thread's tbl; a form record runs once,
// on the loading thread (tid 0). Not exercised against builder 84f500c18547ac32 (no tbl, no vr-row-alloc). ──
// the image's leg rows (ABI §3): its sealed symbol table — `VSYMSEAL` + 44 B + `VSYM`; nrows @16, rows @20, pool @32;
// a 24-byte row = key offset u32, key length u16, kind u8 (5 = leg), n u8, function index i32 → leg key → f<index>
function readLegs(path) {
  const legs = new Map();
  let d;
  try { d = fs.readFileSync(path); } catch (_) { return legs; }
  const o = d.subarray(0, 8).toString('latin1') === 'VSYMSEAL' ? 52 : 0, img = d.subarray(o);
  if (img.subarray(0, 4).toString('latin1') !== 'VSYM') return legs;
  const n = img.readUInt32LE(16), roff = img.readUInt32LE(20), poff = img.readUInt32LE(32);
  for (let i = 0; i < n; i++) {
    const r = roff + 24 * i;
    if (img[r + 6] !== 5) continue;
    const fi = img.readInt32LE(r + 8);
    if (fi < 0) continue;
    const ko = img.readUInt32LE(r), kl = img.readUInt16LE(r + 4);
    legs.set(img.subarray(poff + ko, poff + ko + kl).toString('latin1'), fi);
  }
  return legs;
}
// THE THREAD IDS (Act 5 BUILD 3b, X3a / D5-57 U10 (1)): the four setters the mesh hosts call on every worker, found as
// a leg is — by their rows in the image's table (any kind: the link writes an override row for each), each the image's
// export f<i>. Called on a spawned Worker's own image instance before any record, by the mesh hosts' rule (thread t:
// allocator id t + 1, every other id t); an image instance never started reads 0 for all four, as main's unset ones.
const SETTERS = ['vec_set_current_thread_id', 'vec_transient_set_current_thread_id', 'sarr_set_current_thread_id',
  'alloc_set_current_thread_id'];
function readSetters(path) {
  const got = new Map();
  let d;
  try { d = fs.readFileSync(path); } catch (_) { return got; }
  const o = d.subarray(0, 8).toString('latin1') === 'VSYMSEAL' ? 52 : 0, img = d.subarray(o);
  if (img.subarray(0, 4).toString('latin1') !== 'VSYM') return got;
  const n = img.readUInt32LE(16), roff = img.readUInt32LE(20), poff = img.readUInt32LE(32);
  for (let i = 0; i < n; i++) {
    const r = roff + 24 * i, fi = img.readInt32LE(r + 8);
    const key = img.subarray(poff + img.readUInt32LE(r), poff + img.readUInt32LE(r) + img.readUInt16LE(r + 4)).toString('latin1');
    if (fi >= 0 && SETTERS.includes(key)) got.set(key, fi);
  }
  return got;
}
function makeThread(tid, memory, exportsOf, post, legs = new Map()) {
  const inst = new Map();                                  // k -> instance
  const tbl = exportsOf && exportsOf.tbl, base = tbl ? tbl.length / 4 : 0;   // the image's own rows, before any grow
  function fill(id, k, i, row) {
    if (!i.exports['invoke.d0']) return row;
    if (!tbl) { post(`X ${id} ${tid} ${k} 0 0 0 load no-tbl`); return -1; }
    let R = row;
    if (R === undefined || R < 0) R = exportsOf['vr-row-alloc'] ? exportsOf['vr-row-alloc'](base) : -1;
    if (R < 0) { post(`X ${id} ${tid} ${k} 0 0 0 load no-row`); return -1; }
    if (tbl.length < 4 * R + 4) tbl.grow(4 * R + 4 - tbl.length);
    for (let j = 0; j < 4; j++) { const f = i.exports[`invoke.d${j}`]; if (f) tbl.set(4 * R + j, f); }
    return R;
  }
  function load(id, k, mod, compileUs, row) {
    if (inst.has(k)) return row;
    const io = {};
    let stubs = 0, refused = null;
    for (const im of WebAssembly.Module.imports(mod)) {
      const full = `${im.module}.${im.name}`;
      (io[im.module] ||= {});
      if (im.kind === 'memory' && full === 'env.memory') { io.env.memory = memory; continue; }
      if (im.module === 'l') { const no = capRefusal(im.name); if (no) { refused = no; break; } }   // before any binding
      let got = exportsOf ? exportsOf[im.module === 'c' ? im.name : full] : undefined;
      if (got === undefined && exportsOf && legs.has(full)) got = exportsOf[`f${legs.get(full)}`];
      if (got !== undefined) { io[im.module][im.name] = got; continue; }
      if (im.kind === 'function') { io[im.module][im.name] = () => { throw new Error(`LEG!${full}`); }; stubs++; continue; }
      refused = `UNRESOLVED!${full}`; break;
    }
    if (refused) { post(`X ${id} ${tid} ${k} 0 0 0 load ${refused}`); return row; }
    const t0 = now();
    let i;
    try { i = new WebAssembly.Instance(mod, io); } catch (e) { post(`X ${id} ${tid} ${k} 0 0 0 load ${firstLine(e)}`); return row; }
    const t1 = now();
    inst.set(k, i);
    const R = fill(id, k, i, row);
    const f = i.exports.$entry, np = f ? f.length : -1;
    let st = 'held', tw = '';
    if (np === 0 && tid === 0) { try { f(); st = 'ran'; } catch (e) { st = 'ran-trapped'; tw = ' ' + firstLine(e); } }
    post(`L ${id} ${tid} ${k} ${compileUs} ${us(t0, t1)} ${stubs} ${np}:${st}${tw}${R !== undefined && R >= 0 ? ` row=${R}` : ''}`);
    return R;
  }
  function call(id, k, args) {
    const i = inst.get(k);
    if (!i) { post(`X ${id} ${tid} ${k} 0 0 0 call not-loaded-on-thread`); return; }
    const t0 = now();
    try {
      const r = i.exports.$entry(...args);
      post(`R ${id} ${tid} ${k} ${r} ${Number(now() - t0)} 0 -`);
    } catch (e) { post(`X ${id} ${tid} ${k} ${Number(now() - t0)} 0 0 call ${firstLine(e)}`); }
  }
  return { load, call, inst };
}
function firstLine(e) { const s = String(e && e.message || e); const m = s.match(/LEG!\S+/); return m ? m[0] : s.split('\n')[0]; }
function compileRecord(hostDir, k) {
  const bytes = fs.readFileSync(`${hostDir}/m${k}.wasm`);
  const t0 = now(), mod = new WebAssembly.Module(bytes), t1 = now();
  return { mod, compileUs: us(t0, t1) };
}

// ── the control block: [0] input written · [1] input read · [2] input closed · [3] job seq · [4] doorbell ·
//    [8…] the job: op (1 load · 2 call), id, k, argc, args ──
const RING = 1 << 20;

// ── --bench <dir>: the engine microbench on V8, over the C bench's own fixture bytes (VS_BENCH_EMIT=<dir> vs-embed
//    bench writes a.wasm, b.wasm, m200.wasm): direct / call_indirect / cross-instance, the 200-function module's
//    compile + instantiate, and a futex wait in a Worker's instance woken by the main thread's ──
async function bench(dir) {
  const memory = new WebAssembly.Memory({ initial: 1, maximum: 1, shared: true });
  const A = new WebAssembly.Module(fs.readFileSync(`${dir}/a.wasm`)), B = new WebAssembly.Module(fs.readFileSync(`${dir}/b.wasm`));
  const a = new WebAssembly.Instance(A, { env: { memory } });
  const b = new WebAssembly.Instance(B, { env: { memory }, a: { f: a.exports.f } });
  const N = 20000000;
  for (const [name, f] of [['direct', a.exports.direct], ['indirect', a.exports.indirect], ['cross', b.exports.cross]]) {
    let best = Infinity;
    for (let r = 0; r < 3; r++) { const t0 = now(); if (f(N) !== N) throw new Error(name); const d = Number(now() - t0); best = Math.min(best, d); }
    console.log(`CALL ${name} ${(best / N).toFixed(3)} ns/call (best of 3, ${N} calls)`);
  }
  { const f = a.exports.f, t0 = now(); for (let i = 0; i < 100000; i++) f(i); console.log(`HOSTCALL ${(Number(now() - t0) / 100000).toFixed(1)} ns/call (100000 host->wasm calls)`); }
  const bytes = fs.readFileSync(`${dir}/m200.wasm`);
  let bc = Infinity, bi = Infinity, ba = Infinity;
  for (let r = 0; r < 5; r++) {
    let t0 = now(); const m = new WebAssembly.Module(bytes); bc = Math.min(bc, Number(now() - t0));
    t0 = now(); new WebAssembly.Instance(m, { env: { memory } }); bi = Math.min(bi, Number(now() - t0));
    t0 = now(); await WebAssembly.compile(bytes); ba = Math.min(ba, Number(now() - t0));
  }
  console.log(`MOD200 ${bytes.length} B: compile ${(bc / 1e6).toFixed(2)} ms (sync; async ${(ba / 1e6).toFixed(2)} ms), instantiate ${(bi / 1e3).toFixed(1)} us (best of 5)`);
  const w = new Worker(new URL(import.meta.url), { workerData: { role: 'waiter', memory, A } });
  await new Promise((res) => w.once('message', res));            // parked (or about to): the wake still lands, the word is 1
  await new Promise((res) => setTimeout(res, 50));
  const t0 = now(), woke = a.exports.wake(64);
  const m = await new Promise((res) => w.once('message', res));
  console.log(`FUTEX wait->${m.r} (0 = woken) notify woke ${woke}, wake->resume ${(Number(m.t - t0) / 1e3).toFixed(1)} us (message latency included), across two Workers' instances over one memory`);
  await w.terminate();
}

if (isMainThread && process.argv[2] === '--bench') {
  await bench(process.argv[3]);
} else if (isMainThread) {
  const argv = process.argv.slice(2);
  let dir = null, memLimits = null, symtab = null; const rest = [];
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === '--dir') dir = argv[++i];
    else if (argv[i] === '--memory') memLimits = argv[++i].split(':').map(Number);   // an image that imports env.memory
    else if (argv[i] === '--symtab') symtab = argv[++i];                               // default: <image stem>.symtab
    else rest.push(argv[i]);
  }
  if (!dir || !rest.length || !dir.includes('::')) {
    process.stderr.write('usage: vs-load-node.mjs --dir <host>::<guest> <image.wasm> <argv…>\n'); process.exit(2);
  }
  const [hostDir, guest] = dir.split('::');
  const sab = new SharedArrayBuffer(4 * 64 + RING), ctl = new Int32Array(sab, 0, 64), ring = new Uint8Array(sab, 256);
  const out = (s) => process.stdout.write(s + '\n');
  const feed = (b) => {
    let wi = Atomics.load(ctl, 0);
    for (let i = 0; i < b.length; i++) { ring[wi % RING] = b[i]; wi = (wi + 1) | 0; }
    Atomics.store(ctl, 0, wi); Atomics.add(ctl, 4, 1); Atomics.notify(ctl, 4);
  };
  let pend = null, wantId = -1, firstK = -1, nrec = 0, lastR = null, memory = null, imageMod = null, exitCode = null;
  const records = [];                                      // [{k, mod, compileUs}] in load order
  const threads = [];                                      // spawned Workers
  let jobDone = null;
  const ses = new Worker(new URL(import.meta.url), {
    workerData: { role: 'session', image: rest[0], argv: rest.slice(1), hostDir, guest, sab, memLimits, symtab },
    resourceLimits: { stackSizeMb: 64 } });
  let line = '';
  ses.on('message', (m) => {
    if (m.t === 'out') {
      line += Buffer.from(m.b).toString('latin1');
      let j;
      while ((j = line.indexOf('\n')) >= 0) {
        const s = line.slice(0, j); line = line.slice(j + 1); out(s);
        const f = s.slice(2).split(' ').map(Number);
        if (s[0] === 'V' && f[0] === wantId && firstK < 0) firstK = f[3];
        if (pend && f[0] === wantId && pend.term.includes(s[0])) { if (s[0] === 'D' || s[0] === 'I') nrec = f[5]; const p = pend; pend = null; p.res(); }
      }
    } else if (m.t === 'row') { out(m.s); if (m.s[0] === 'R' || m.s[0] === 'X') lastR = m.s; }
    else if (m.t === 'mem') { memory = m.memory; imageMod = m.image; }
    else if (m.t === 'mod') records.push({ k: m.k, mod: m.mod, compileUs: m.compileUs, row: m.row });
    else if (m.t === 'jobdone') { const d = jobDone; jobDone = null; d && d(); }
  });
  ses.on('error', (e) => { console.error('vs-load-node: image:', e); process.exit(70); });
  // the image's exit ends the host: its Workers stop, stdin is let go, the exit code is the image's
  ses.on('exit', (code) => {
    exitCode = code; if (pend) { const p = pend; pend = null; p.res(); }
    for (const t of threads) t.w.terminate();
    process.stdin.destroy(); process.exitCode = code;
  });

  const sessionRequest = (op, id, payload, term) => new Promise((res) => {
    wantId = id; firstK = -1; pend = { term, res };
    feed(Buffer.concat([Buffer.from(`${op} ${id} ${payload.length}\n`), payload]));
    if (op === 'quit') Atomics.store(ctl, 2, 1);
  });
  const sessionJob = (op, id, k, args = []) => new Promise((res) => {
    jobDone = res;
    ctl[8] = op; ctl[9] = id; ctl[10] = k; ctl[11] = args.length;
    args.forEach((a, i) => { ctl[12 + i] = a; });
    Atomics.add(ctl, 3, 1); Atomics.add(ctl, 4, 1); Atomics.notify(ctl, 4);
  });
  const threadJob = (t, msg) => new Promise((res) => { t.pending = res; t.w.postMessage(msg); });
  const words = (s) => s.trim().split(/\s+/).filter(Boolean).map(Number);

  async function handle(op, id, payload) {
    const t0 = now();
    if (op === 'ecall') {
      const s = payload.toString('latin1'), nl = s.indexOf('\n');
      const a = words(s.slice(0, nl)), argc = a[0] || 0, src = payload.subarray(nl + 1);
      const n0 = nrec;
      await sessionRequest('eval', id, src, 'DE');
      const t1 = now();
      const k0 = firstK >= 0 ? firstK : n0, cnt = Math.max(0, nrec - n0);
      for (let k = k0; k < k0 + cnt; k++) {
        const before = records.length;
        await sessionJob(1, id, k);
        const r = records.slice(before).find((x) => x.k === k);
        if (!r) continue;
        for (const t of threads) await threadJob(t, { op: 'load', id, k, mod: r.mod, compileUs: r.compileUs, row: r.row });
      }
      const t2 = now();
      const callK = await pickArity(k0, k0 + cnt, argc);
      if (callK >= 0) await sessionJob(2, id, callK, a.slice(1, 1 + argc));
      const t3 = now();
      out(`D ${id} ${cnt} ${us(t0, t1)} ${us(t1, t2)} ${us(t2, t3)} ${us(t0, t3)} ecall`);
    } else if (op === 'call' || op === 'xcall') {
      const a = words(payload.toString('latin1')), x = op === 'xcall' ? 1 : 0, t = x ? a[0] : 0, k = a[x];
      if (t === 0) await sessionJob(2, id, k, a.slice(1 + x));
      else if (threads[t - 1]) await threadJob(threads[t - 1], { op: 'call', id, k, args: a.slice(1 + x) });
      else out(`X ${id} ${t} ${k} 0 0 0 ${op} no-such-thread`);
      out(`D ${id} 0 0 0 0 ${us(t0, now())} ${op}`);
    } else if (op === 'spawn') {
      const tid = threads.length + 1;
      const w = new Worker(new URL(import.meta.url), {
        workerData: { role: 'thread', tid, memory, image: imageMod, symtabPath: symtab || rest[0].replace(/\.wasm$/, '') + '.symtab',
                      mods: records.map((r) => ({ k: r.k, mod: r.mod, compileUs: r.compileUs, row: r.row })) },
        resourceLimits: { stackSizeMb: 64 } });
      const t = { w, pending: null };
      threads.push(t);
      await new Promise((res) => {
        t.pending = res;
        w.on('message', (m) => {
          if (m.t === 'row') out(m.s);
          else if (m.t === 'log') process.stderr.write(m.s + '\n');   // a Worker's own stderr can be lost at exit
          else if (m.t === 'done') { const p = t.pending; t.pending = null; p && p(); }
        });
      });
      out(`D ${id} ${tid} 0 0 0 ${us(t0, now())} spawn`);
    } else {
      await sessionRequest(op, id, payload, op === 'stat' ? 'S' : op === 'inst' ? 'IE' : 'D');
    }
  }
  // the arity of each loaded module is the session worker's to read ($entry.length); it answers through `arity`
  const arity = new Map();
  ses.on('message', (m) => { if (m.t === 'arity') arity.set(m.k, m.np); });
  async function pickArity(k0, k1, argc) { let pick = -1; for (let k = k0; k < k1; k++) if (arity.get(k) === argc) pick = k; return pick; }

  // the request loop: `<op> <id> <n>\n` + n bytes, one at a time, in order
  let buf = Buffer.alloc(0), busy = false;
  const queue = [];
  async function drain() {
    if (busy) return; busy = true;
    while (queue.length) {
      const [op, id, p] = queue.shift();
      await handle(op, id, p);
      if (op === 'quit' || exitCode !== null) break;
    }
    busy = false;
    if (exitCode !== null || (queue.length === 0 && inputEnded)) finish();
  }
  let inputEnded = false, finished = false;
  function finish() {
    if (finished) return; finished = true;
    for (const t of threads) t.w.terminate();
    Atomics.store(ctl, 2, 1); Atomics.add(ctl, 4, 1); Atomics.notify(ctl, 4);
  }
  process.stdin.on('data', (c) => {
    buf = Buffer.concat([buf, c]);
    for (;;) {
      const nl = buf.indexOf(10); if (nl < 0) break;
      const [op, id, n] = buf.subarray(0, nl).toString('latin1').split(' ');
      const len = Number(n); if (buf.length < nl + 1 + len) break;
      queue.push([op, Number(id), Buffer.from(buf.subarray(nl + 1, nl + 1 + len))]);
      buf = buf.subarray(nl + 1 + len);
    }
    drain();
  });
  process.stdin.on('end', () => { inputEnded = true; if (!busy) finish(); });
} else if (workerData.role === 'session') {
  // ── the image's thread: node:wasi, fd_read(0) the ring and the read point, fd_write(1) to the main thread ──
  const { WASI } = await import('node:wasi');
  const { image, argv, hostDir, guest, sab, memLimits, symtab } = workerData;
  const ctl = new Int32Array(sab, 0, 64), ring = new Uint8Array(sab, 256);
  const wasi = new WASI({ version: 'preview1', args: ['valuescript.wasm', ...argv], env: process.env,
                          preopens: { [guest]: hostDir }, returnOnExit: true });
  const imports = wasi.getImportObject(), p1 = imports.wasi_snapshot_preview1;
  const read = p1.fd_read, write = p1.fd_write;
  let mem, inst, th, jobSeen = 0;
  const post = (s) => parentPort.postMessage({ t: 'row', s });
  p1.fd_write = (fd, iovs, n, nw) => {
    if (fd !== 1) return write(fd, iovs, n, nw);
    const v = new DataView(mem.buffer), u8 = new Uint8Array(mem.buffer); const parts = []; let got = 0;
    for (let i = 0; i < n; i++) { const p = v.getUint32(iovs + 8 * i, true), l = v.getUint32(iovs + 8 * i + 4, true); parts.push(u8.slice(p, p + l)); got += l; }
    parentPort.postMessage({ t: 'out', b: Buffer.concat(parts) }); v.setUint32(nw, got, true); return 0;
  };
  function runJob() {
    const op = ctl[8], id = ctl[9], k = ctl[10], argc = ctl[11], args = Array.from(ctl.subarray(12, 12 + argc));
    if (op === 1) {
      let r;
      try { r = compileRecord(hostDir, k); } catch (e) { post(`X ${id} 0 ${k} 0 0 0 load ${firstLine(e)}`); return; }
      const row = th.load(id, k, r.mod, r.compileUs);
      const i = th.inst.get(k);
      parentPort.postMessage({ t: 'arity', k, np: i && i.exports.$entry ? i.exports.$entry.length : -1 });
      parentPort.postMessage({ t: 'mod', k, mod: r.mod, compileUs: r.compileUs, row });
    } else if (op === 2) th.call(id, k, args);
  }
  p1.fd_read = (fd, iovs, n, nread) => {
    if (fd !== 0) return read(fd, iovs, n, nread);
    for (;;) {
      const bell = Atomics.load(ctl, 4);
      const js = Atomics.load(ctl, 3);
      if (js !== jobSeen) { jobSeen = js; runJob(); parentPort.postMessage({ t: 'jobdone' }); continue; }
      if (((Atomics.load(ctl, 0) - Atomics.load(ctl, 1)) | 0) > 0 || Atomics.load(ctl, 2) === 1) break;
      Atomics.wait(ctl, 4, bell);
    }
    const v = new DataView(mem.buffer), u8 = new Uint8Array(mem.buffer);
    let got = 0, ri = Atomics.load(ctl, 1);
    for (let i = 0; i < n; i++) {
      const p = v.getUint32(iovs + 8 * i, true), l = v.getUint32(iovs + 8 * i + 4, true);
      for (let k = 0; k < l && ((Atomics.load(ctl, 0) - ri) | 0) > 0; k++) { u8[p + k] = ring[ri % RING]; ri = (ri + 1) | 0; got++; }
    }
    Atomics.store(ctl, 1, ri);
    v.setUint32(nread, got, true); return 0;
  };
  const t0 = now();
  const mod = await WebAssembly.compile(fs.readFileSync(image));
  const t1 = now();
  // U2.1's session copy imports env.memory: this host makes the one shared Memory (JS reflection gives no limits: the
  // operator passes the import's own, --memory <initial>:<maximum>) and every instance is over it — the first included
  const importsMemory = WebAssembly.Module.imports(mod).some((im) => im.kind === 'memory' && im.module === 'env' && im.name === 'memory');
  if (importsMemory) {
    if (!memLimits) { process.stderr.write('vs-load-node: the image imports env.memory: pass --memory <initial>:<maximum>\n'); process.exit(2); }
    imports.env = { memory: new WebAssembly.Memory({ initial: memLimits[0], maximum: memLimits[1], shared: true }) };
  }
  inst = await WebAssembly.instantiate(mod, imports);
  mem = importsMemory ? imports.env.memory : inst.exports.memory;
  process.stderr.write(`vs-load-node: image ready: compile ${us(t0, t1) / 1000 | 0} ms, instantiate ${us(t1, now()) / 1000 | 0} ms\n`);
  parentPort.postMessage({ t: 'mem', memory: mem, image: importsMemory ? mod : null });
  const legs = readLegs(symtab || image.replace(/\.wasm$/, '') + '.symtab');
  process.stderr.write(`vs-load-node: ${legs.size} leg rows\n`);
  th = makeThread(0, mem, inst.exports, post, legs);
  process.exitCode = wasi.start(inst);
} else if (workerData.role === 'waiter') {
  const i = new WebAssembly.Instance(workerData.A, { env: { memory: workerData.memory } });
  parentPort.postMessage('ready');
  const r = i.exports.wait(64), t = now();
  parentPort.postMessage({ r, t });
} else {
  // ── a spawned Worker: its own instances over the one memory; every loaded record at start, then on each load ──
  const { tid, memory, mods, image } = workerData;
  const post = (s) => parentPort.postMessage({ t: 'row', s });
  // the image's own instance on this Worker, over the one memory, never started (ABI §5): only for an image that
  // imports its memory. Its WASI imports are node:wasi's, unstarted: a leg that reaches WASI on this Worker throws.
  let exportsOf = null;
  if (image) {
    const { WASI } = await import('node:wasi');
    const wasi = new WASI({ version: 'preview1', args: ['valuescript.wasm'], env: process.env, returnOnExit: true });
    const io = wasi.getImportObject(); io.env = { memory };
    exportsOf = new WebAssembly.Instance(image, io).exports;
    const ids = [], setters = readSetters(workerData.symtabPath || '');
    for (const name of SETTERS) {
      const f = setters.has(name) && exportsOf['f' + setters.get(name)];
      if (typeof f === 'function') ids.push(`${name}=${f(name === 'alloc_set_current_thread_id' ? tid + 1 : tid)}`);
      else ids.push(`${name}=unpublished`);
    }
    parentPort.postMessage({ t: 'log', s: `vs-load-node: thread ${tid} ids: ${ids.join(' ')}` });   // ahead of 'done'
  }
  const th = makeThread(tid, memory, exportsOf, post, image ? readLegs(workerData.symtabPath || '') : new Map());
  for (const r of mods) th.load(0, r.k, r.mod, r.compileUs, r.row);
  parentPort.postMessage({ t: 'done' });
  parentPort.on('message', (m) => {
    if (m.op === 'load') th.load(m.id, m.k, m.mod, m.compileUs, m.row);
    else if (m.op === 'call') th.call(m.id, m.k, m.args);
    parentPort.postMessage({ t: 'done' });
  });
}

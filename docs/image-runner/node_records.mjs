#!/usr/bin/env -S node --no-warnings
// image-runner spike, Node/V8 arm (docs/image-runner-REPORT.md §2/§8): boot an image's records on V8. Host wrapper
// only, mirroring vs-boot's manifest walk + bind census and src/term/hosts/node/vs-load-node.mjs's §3 rule
// (env.memory the image's memory; c.<name> the image's export <name>; <mod>.<name> its export of that whole name, else
// a leg row's f<i>; a function nothing exports a stub; a global nothing exports (l.* leaf) refused, zero slot).
// Layout (a) --jar <image.jar> [--delta <d.jar>]: entries read in place from the STORE jar's bytes (central directory →
// local header → data offset; no copy). Layout (b) --tree <dir>: the image jar pre-extracted (dir/META-INF/vs/…).
// --read-point: start the image and bind at its first fd_read(0) (unit-1 prototype, leaf relocation). --start: then run the image's _start (session exec lazy session.vs) on stdin, timing to its first R row.
import fs from 'node:fs';
const t = () => Number(process.hrtime.bigint()) / 1e6;
const a = process.argv.slice(2), opt = {};
for (let i = 0; i < a.length; i++) { if (a[i] === '--start') opt.start = true; else opt[a[i].slice(2)] = a[++i]; }
const T0 = t();
function jarEntries(p) {            // STORE zip (classic or ZIP64): name -> Buffer view into the file's bytes
  const b = fs.readFileSync(p), n = b.length, m = new Map();
  let nents = b.readUInt16LE(n - 12), cd = b.readUInt32LE(n - 6);
  if (nents === 65535) { const zo = Number(b.readBigUInt64LE(n - 22 - 20 + 8)); nents = Number(b.readBigUInt64LE(zo + 32)); cd = Number(b.readBigUInt64LE(zo + 48)); }
  for (let i = 0, q = cd; i < nents; i++) {
    const size = b.readUInt32LE(q + 20), nl = b.readUInt16LE(q + 28), xl = b.readUInt16LE(q + 30), cl = b.readUInt16LE(q + 32);
    const off = b.readUInt32LE(q + 42), name = b.toString('utf8', q + 46, q + 46 + nl);
    const data = off + 30 + b.readUInt16LE(off + 26) + b.readUInt16LE(off + 28);
    m.set(name, b.subarray(data, data + size)); q += 46 + nl + xl + cl;
  }
  return m;
}
let get;
if (opt.jar) { const base = jarEntries(opt.jar), d = opt.delta ? jarEntries(opt.delta) : new Map();
               get = (n) => (n !== 'META-INF/vs/caps.edn' && d.get(n)) || base.get(n); }
else if (opt.delta) throw new Error('layout (b): overlay the delta onto the tree first (image_jar overlay); --delta is jar-layout only'); else get = (n) => fs.readFileSync(n.startsWith('/') ? n : opt.tree + '/' + n);
const caps = get('META-INF/vs/caps.edn'), man = (opt.manifest ? fs.readFileSync(opt.manifest) : get('META-INF/vs/image.manifest')).toString('utf8');   // --manifest: a release's boot manifest (core + changed records, absolute paths)
const st = get('META-INF/vs/image.symtab'), imgBytes = get('vs/vs.image.vs.leg');
const tJar = t() - T0;
// the symtab's leg rows (kind 5) and defined-function rows (kind 3): key -> function index
const legs = new Map(), fns = new Map();
{ const o = st.subarray(0, 8).toString('latin1') === 'VSYMSEAL' ? 52 : 0, s = st.subarray(o);
  const n = s.readUInt32LE(16), roff = s.readUInt32LE(20), poff = s.readUInt32LE(32);
  for (let i = 0; i < n; i++) { const r = roff + 24 * i, k = s[r + 6], fi = s.readInt32LE(r + 8); if (fi < 0) continue;
    const key = s.toString('latin1', poff + s.readUInt32LE(r), poff + s.readUInt32LE(r) + s.readUInt16LE(r + 4));
    if (k === 5) legs.set(key, fi); else if (k === 3) fns.set(key, fi); } }
const t1 = t();
const lines = man.split('\n').filter(Boolean).map((l) => l.split(' '));
const mods = lines.map(([p, k, nm, arm, fname]) => [p, k, nm, get(p), Number(arm) || 0, fname]);   // vs-boot.c's manifest: <path> <fn|form> <name> [<arm> [<fname>]]
const tWalk = t() - t1;
const { WASI } = await import('node:wasi');
const t2 = t();
const wasi = new WASI({ version: 'preview1', args: ['valuescript.wasm', 'session', 'exec', 'lazy', 'session.vs'], env: {},
                        preopens: { '/': opt.ses || '/tmp' }, returnOnExit: true });
const io = wasi.getImportObject();
const wasiRead = io.wasi_snapshot_preview1.fd_read;
const wasiWrite = io.wasi_snapshot_preview1.fd_write;
const fdTramp = { f: wasiRead }, fdwTramp = { f: wasiWrite };
io.wasi_snapshot_preview1 = { ...io.wasi_snapshot_preview1, fd_read: (...r) => fdTramp.f(...r), fd_write: (...r) => fdwTramp.f(...r) };
const img = await WebAssembly.instantiate(await WebAssembly.compile(imgBytes), io);
const X = img.exports, mem = X.memory;
const tImg = t() - t2;
const tally = { memory: 0, export: 0, 'leg-row': 0, stub: 0, leaf: 0, refused: 0 }; let refusing = 0, failed = 0, firstRef = null, firstFail = null;
// --read-point (unit-1 prototype): bind at the image's first fd_read(0) — vs-boot's step 5 — with the image running, so a
// leaf global l.<text> goes through THE LEAF RELOCATION when the image exports ThreadUnsafeLoadScratch + vs.load.intern
// (ABI §3: the embedder writes the text into the scratch, the image interns it). Sync compile/instantiate there.
// --serve: also fill each fn record's row (ABI §4: vr-row-alloc(base) → tbl 4R…4R+3 ← invoke.d0–d3, vr-row-record(k, R)),
// run form records at load, and serve the session's `ESC _vshost [rid,"session","delta",<stream>,…] ESC \` frame at the
// next read point the way vs-embed-native.c serve_frame does (the stream's records m<k>.wasm from the --ses dir, two
// passes, the answer `{"t":"ans","r":rid,"v":[last form word, tbl size]}` ahead of stdin), to the session's first R row.
// --bind-cache <file>: the per-module import plan (class + target per import) written on a miss, read on a hit, so a warm
// boot skips WebAssembly.Module.imports + the symtab lookups (leaf values are interned per process, never cached).
const enc = new TextEncoder();
const fnX = (name) => (fns.has(name) ? X['f' + fns.get(name)] : undefined);
const tblBase = () => (X.tbl ? X.tbl.length : 0);
let base0 = -1, lastForm = null, tCompile = 0, tPlan = 0, tInst = 0, tFill = 0, tRun = 0, nRows = 0, nForms = 0;
const planCache = opt['bind-cache'] && fs.existsSync(opt['bind-cache']) ? JSON.parse(fs.readFileSync(opt['bind-cache'], 'utf8')) : null;
const planOut = planCache ? null : {};
function plan(m, key) {
  if (planCache && planCache[key]) return planCache[key];
  const P = [];
  for (const im of WebAssembly.Module.imports(m)) {
    const full = im.module + '.' + im.name, k = im.module === 'c' ? im.name : full;
    if (im.kind === 'memory' && full === 'env.memory') { P.push([im.module, im.name, 'm']); continue; }
    if (X[k] !== undefined) { P.push([im.module, im.name, 'x', k]); continue; }
    if (fns.has(k) && X['f' + fns.get(k)] !== undefined) { P.push([im.module, im.name, 'x', 'f' + fns.get(k)]); continue; }
    if (im.kind === 'function') { const fi = legs.get(full);
      if (fi !== undefined && X['f' + fi]) P.push([im.module, im.name, 'g', 'f' + fi]); else P.push([im.module, im.name, 's', full]); continue; }
    if (im.kind === 'global' && im.module === 'l') { P.push([im.module, im.name, 'l']); continue; }
    P.push([im.module, im.name, im.kind === 'global' ? 'r' : 's', full]);
  }
  if (planOut) planOut[key] = P;
  return P;
}
// THE IMAGE LOADER'S ROWS (program_runtime.vs, ABI §3 "a leaf global", §4.5): the image's function rows (kind 3, f<i>)
// ThreadUnsafeLoadScratch(n) -> a block, vs.load.intern(block, n) -> the leaf (the block freed by the image); the u1 scratch
// images of REPORT §2a exported a global scratch and vs.load.intern(len) instead — read as before when present
let running = false;   // the image has reached its read point: only then may a load call into it (the census mode binds unstarted)
const haveLeaf = () => running && (!!(fnX('ThreadUnsafeLoadScratch') && fnX('vs.load.intern')) || !!(X.ThreadUnsafeLoadScratch?.value && X['vs.load.intern']));
function leafOf(text) {
  const tx = enc.encode(text);
  if (fnX('ThreadUnsafeLoadScratch') && fnX('vs.load.intern')) {
    const at = fnX('ThreadUnsafeLoadScratch')(tx.length) >>> 0;
    new Uint8Array(mem.buffer, at, tx.length).set(tx);
    return fnX('vs.load.intern')(at, tx.length);
  }
  new Uint8Array(mem.buffer, X.ThreadUnsafeLoadScratch.value, tx.length).set(tx);
  return X['vs.load.intern'](tx.length);
}
// THE NAMING and THE ARMS before a fn record's load (blocker 4, fixes 1 and 2): what THE SESSION does when it compiles it
let nNamed = 0, nUnnamed = 0;
function nameOne(k, name, arm) {
  const rn = fnX('vs.load.rowname'), ra = fnX('vs.load.rowarity');
  if (!rn || !ra || !haveLeaf()) { nUnnamed++; return; }
  try { rn(k, leafOf(name)); ra(k, arm); nNamed++; } catch (e) { nUnnamed++; firstFail ||= `name ${name}: ` + String(e.message).split('\n')[0]; }
}
const unesc = (s) => Buffer.from(s.replace(/%([0-9a-f]{2})/g, (_, h) => String.fromCharCode(parseInt(h, 16))), 'latin1').toString('utf8');
function loadOne(key, b, kind) {
  let t0 = t(); const m = new WebAssembly.Module(b); tCompile += t() - t0;
  t0 = t(); const P = plan(m, key), imp = {}; tPlan += t() - t0;
  let refusedHere = false;
  t0 = t();
  for (const [mo, nm, c, x] of P) {
    (imp[mo] ||= {});
    if (c === 'm') { imp[mo][nm] = mem; tally.memory++; }
    else if (c === 'x') { imp[mo][nm] = X[x]; tally.export++; }
    else if (c === 'g') { imp[mo][nm] = X[x]; tally['leg-row']++; }
    else if (c === 's') { imp[mo][nm] = () => { throw new Error('LEG!' + x); }; tally.stub++; }
    else if (c === 'l' && haveLeaf()) { imp[mo][nm] = new WebAssembly.Global({ value: 'i32', mutable: false }, leafOf(nm)); tally.leaf++; }
    else { tally.refused++; refusedHere = true; firstRef ||= mo + '.' + nm; imp[mo][nm] = new WebAssembly.Global({ value: 'i32', mutable: false }, 0); }
  }
  if (refusedHere) refusing++;
  let i;
  try { i = new WebAssembly.Instance(m, imp); } catch (e) { failed++; firstFail ||= key + ': ' + String(e.message).split('\n')[0]; tInst += t() - t0; return; }
  tInst += t() - t0;
  if (!opt.serve) return;
  t0 = t();
  if (i.exports['invoke.d0'] && X.tbl) {
    if (base0 < 0) base0 = Math.floor(tblBase() / 4);
    const R = fnX('vr-row-alloc')(base0);
    if (R >= 0) { if (X.tbl.length < 4 * R + 4) X.tbl.grow(4 * R + 4 - X.tbl.length);
      for (let j = 0; j < 4; j++) { const f = i.exports['invoke.d' + j]; if (f) X.tbl.set(4 * R + j, f); }
      const rr = fnX('vr-row-record'); if (rr) rr(kind.k ?? 0, R); nRows++; }
  }
  tFill += t() - t0;
  const f = i.exports.$entry;
  if (f && f.length === 0 && kind.kind !== 1 && kind.kind !== 5) {
    t0 = t(); try { lastForm = f() >>> 0; nForms++; } catch (e) { lastForm = null; firstFail ||= key + ' ran-trapped: ' + String(e.message).split('\n')[0]; } tRun += t() - t0; }
}
function loadAll() {
  const t3 = t();
  mods.forEach(([p, k, nm, b, arm, fname], ln) => {
    if (opt.serve && k === 'fn' && arm > 0) nameOne(1000000 + ln, fname ? unesc(fname) : nm, arm);   // named before its load
    loadOne(p, b, { kind: k === 'form' ? -1 : 1, k: 1000000 + ln });   // vs-boot.c KBASE + line; only form records run
  });
  if (planOut && opt['bind-cache']) fs.writeFileSync(opt['bind-cache'], JSON.stringify(planOut));
  return t() - t3;
}
function uleb(b, o) { let r = 0, sh = 0; for (;;) { const x = b[o.i++]; r |= (x & 0x7f) << sh; sh += 7; if (!(x & 0x80)) return r >>> 0; } }
function streamRecords(path) {                       // vs-embed-native.c stream_records
  const b = fs.readFileSync(path), o = { i: 0 }, out = [];
  let tag = uleb(b, o);
  while (tag === 5) { const i = uleb(b, o); uleb(b, o); uleb(b, o); const kind = uleb(b, o); o.i += uleb(b, o); const nl = uleb(b, o);
    for (let j = 0; j < nl; j++) { uleb(b, o); o.i += uleb(b, o); } uleb(b, o); out.push({ k: i, kind }); tag = o.i < b.length ? uleb(b, o) : -1; }
  return out;
}
function serveFrame(json) {
  const a = JSON.parse(json), rid = a[0];
  if (a[1] !== 'session' || a[2] !== 'delta') return `{"t":"ans","r":${rid},"error":"no host serves op ${a[1]}/${a[2]}"}\n`;
  const recs = streamRecords(opt.ses + '/' + a[3]); lastForm = null;
  for (let pass = 0; pass < 2; pass++) for (const r of recs) {
    if ((r.kind === 1 || r.kind === 5) !== (pass === 0)) continue;
    loadOne('m' + r.k, fs.readFileSync(`${opt.ses}/m${r.k}.wasm`), r);
  }
  return `{"t":"ans","r":${rid},"v":[${lastForm ?? 0},${X.tbl ? X.tbl.length : 0}]}\n`;
}
function report(tBind, extra) {
  console.log(`NODE-RECORDS ${opt.jar ? 'jar' : 'tree'} read ${tJar.toFixed(0)} ms · manifest walk ${mods.length} modules ${tWalk.toFixed(0)} ms · image compile+instantiate ${tImg.toFixed(0)} ms${extra || ''} · records compile+bind+instantiate ${tBind.toFixed(0)} ms · total ${(t() - T0).toFixed(0)} ms`);
  console.log(`NODE-BIND ${JSON.stringify(tally)} · modules with a refused import ${refusing} · instantiate failed ${failed}${firstFail ? ' (first ' + firstFail + ')' : ''} · first refusal ${firstRef}`);
  console.log(`NODE-RSS maxRSS ${(process.resourceUsage().maxRSS / 1024).toFixed(0)} MB · delta ${!!opt.delta} · caps ${caps.length} B · leaf-relocation ${haveLeaf()} · named ${nNamed} · not named ${nUnnamed}`);
}
if (opt['read-point'] || opt.serve) {
  const t4 = t(); let once = false, tInit = 0, tb = 0, inbuf = opt.serve ? fs.readFileSync(0) : Buffer.alloc(0), pending = null, frame = null, line = '';
  const dv = () => new DataView(mem.buffer), u8 = () => new Uint8Array(mem.buffer);
  const out = (bytes) => {                           // fd 1: rows to stdout, the bridge frame held for the next read
    for (const c of bytes) {
      if (frame !== null) { frame.push(c); const n = frame.length; if (n >= 2 && frame[n - 2] === 0x1b && frame[n - 1] === 0x5c) {
        const s = Buffer.from(frame).toString('latin1'); frame = null; if (s.startsWith('\x1b_vshost ')) pending = s.slice(9, -2); else process.stdout.write(s); } continue; }
      if (c === 0x1b) { frame = [c]; continue; }
      if (c === 10) { process.stdout.write(line + '\n');
        if (line.startsWith('R ') && opt.serve && (!opt['answer-id'] || line.split(' ')[1] === opt['answer-id'])) { const tA = t();
          report(tb, ` · _start to read point ${tInit.toFixed(0)} ms`);
          console.log(`NODE-ANSWER ${line} · first answer ${(tA - T0).toFixed(0)} ms since launch · ${(tA - t4).toFixed(0)} ms since _start · rows filled ${nRows} · forms run ${nForms} · split compile ${tCompile.toFixed(0)} · plan ${tPlan.toFixed(0)}${planCache ? ' (bind-cache hit)' : ''} · bind+instantiate ${tInst.toFixed(0)} · row fill ${tFill.toFixed(0)} · form run ${tRun.toFixed(0)} ms`);
          process.exit(0); }
        line = ''; } else line += String.fromCharCode(c);
    }
  };
  fdTramp.f = (fd, iovs, niov, pn) => {
    if (fd !== 0) return wasiRead(fd, iovs, niov, pn);
    if (!once) { once = true; tInit = t() - t4; running = true; tb = loadAll(); if (!opt.serve) { report(tb, ` · _start to read point ${tInit.toFixed(0)} ms`); process.exit(0); } }
    if (pending) { const ans = Buffer.from(serveFrame(pending)); pending = null; inbuf = Buffer.concat([ans, inbuf]); }
    let n = 0; const d = dv(), m8 = u8();
    for (let j = 0; j < niov && inbuf.length; j++) { const p = d.getUint32(iovs + 8 * j, true), l = d.getUint32(iovs + 8 * j + 4, true), c = Math.min(l, inbuf.length);
      m8.set(inbuf.subarray(0, c), p); inbuf = inbuf.subarray(c); n += c; }
    d.setUint32(pn, n, true); return 0;
  };
  if (opt.serve) { const realW = io.wasi_snapshot_preview1.fd_write;
    fdwTramp.f = (fd, iovs, niov, pn) => {
      if (fd !== 1) return wasiWrite(fd, iovs, niov, pn);
      const d = dv(), m8 = u8(); let n = 0;
      for (let j = 0; j < niov; j++) { const p = d.getUint32(iovs + 8 * j, true), l = d.getUint32(iovs + 8 * j + 4, true); out(m8.subarray(p, p + l)); n += l; }
      d.setUint32(pn, n, true); return 0; }; }
  wasi.start(img);
} else { report(loadAll()); }
if (opt.start) { const t4 = t(); process.on('exit', () => console.log(`NODE-START _start returned ${(t() - t4).toFixed(0)} ms · since launch ${(t() - T0).toFixed(0)} ms`)); wasi.start(img); }

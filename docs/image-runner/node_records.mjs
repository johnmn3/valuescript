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
else if (opt.delta) throw new Error('layout (b): overlay the delta onto the tree first (image_jar overlay); --delta is jar-layout only'); else get = (n) => fs.readFileSync(opt.tree + '/' + n);
const caps = get('META-INF/vs/caps.edn'), man = get('META-INF/vs/image.manifest').toString('utf8');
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
const mods = lines.map(([p, k, nm]) => [p, k, nm, get(p)]);
const tWalk = t() - t1;
const { WASI } = await import('node:wasi');
const t2 = t();
const wasi = new WASI({ version: 'preview1', args: ['valuescript.wasm', 'session', 'exec', 'lazy', 'session.vs'], env: {},
                        preopens: { '/': opt.ses || '/tmp' }, returnOnExit: true });
const io = wasi.getImportObject();
const wasiRead = io.wasi_snapshot_preview1.fd_read;
const fdTramp = { f: wasiRead }; io.wasi_snapshot_preview1 = { ...io.wasi_snapshot_preview1, fd_read: (...r) => fdTramp.f(...r) };
const img = await WebAssembly.instantiate(await WebAssembly.compile(imgBytes), io);
const X = img.exports, mem = X.memory;
const tImg = t() - t2;
const tally = { memory: 0, export: 0, 'leg-row': 0, stub: 0, leaf: 0, refused: 0 }; let refusing = 0, failed = 0, firstRef = null, firstFail = null;
// --read-point (unit-1 prototype): bind at the image's first fd_read(0) — vs-boot's step 5 — with the image running, so a
// leaf global l.<text> goes through THE LEAF RELOCATION when the image exports ThreadUnsafeLoadScratch + vs.load.intern
// (ABI §3: the embedder writes the text into the scratch, the image interns it). Sync compile/instantiate there.
const enc = new TextEncoder();
function loadAll(sync) {
  const t3 = t(), L = X['vs.load.intern'], S = X.ThreadUnsafeLoadScratch;
  for (const [p, k, nm, b] of mods) {
    const m = new WebAssembly.Module(b), imp = {}; const r0 = tally.refused;
    for (const im of WebAssembly.Module.imports(m)) {
      const full = im.module + '.' + im.name, key = im.module === 'c' ? im.name : full;
      (imp[im.module] ||= {});
      if (im.kind === 'memory' && full === 'env.memory') { imp.env.memory = mem; tally.memory++; continue; }
      let x = X[key]; if (x === undefined && fns.has(key)) x = X['f' + fns.get(key)];
      if (x !== undefined) { imp[im.module][im.name] = x; tally.export++; continue; }
      if (im.kind === 'function') { const fi = legs.get(full);
        if (fi !== undefined && X['f' + fi]) { imp[im.module][im.name] = X['f' + fi]; tally['leg-row']++; }
        else { imp[im.module][im.name] = () => { throw new Error('LEG!' + full); }; tally.stub++; } continue; }
      if (im.kind === 'global' && im.module === 'l' && L && S && S.value) {
        const tx = enc.encode(im.name); new Uint8Array(mem.buffer, S.value, tx.length).set(tx);
        imp.l[im.name] = new WebAssembly.Global({ value: 'i32', mutable: false }, L(tx.length)); tally.leaf++; continue; }
      if (im.kind === 'global') { tally.refused++; firstRef ||= full; imp[im.module][im.name] = new WebAssembly.Global({ value: 'i32', mutable: false }, 0); continue; }
      tally.stub++;
    }
    if (tally.refused > r0) refusing++;
    try { new WebAssembly.Instance(m, imp); } catch (e) { failed++; firstFail ||= p + ': ' + String(e.message).split('\n')[0]; }
  }
  return t() - t3;
}
function report(tBind, extra) {
  console.log(`NODE-RECORDS ${opt.jar ? 'jar' : 'tree'} read ${tJar.toFixed(0)} ms · manifest walk ${mods.length} modules ${tWalk.toFixed(0)} ms · image compile+instantiate ${tImg.toFixed(0)} ms${extra || ''} · records compile+bind+instantiate ${tBind.toFixed(0)} ms · total ${(t() - T0).toFixed(0)} ms`);
  console.log(`NODE-BIND ${JSON.stringify(tally)} · modules with a refused import ${refusing} · instantiate failed ${failed}${firstFail ? ' (first ' + firstFail + ')' : ''} · first refusal ${firstRef}`);
  console.log(`NODE-RSS maxRSS ${(process.resourceUsage().maxRSS / 1024).toFixed(0)} MB · delta ${!!opt.delta} · caps ${caps.length} B · leaf-relocation ${!!(X['vs.load.intern'] && X.ThreadUnsafeLoadScratch)}`);
}
if (opt['read-point']) {
  const t4 = t(); let once = false;
  fdTramp.f = (fd, ...r) => {
    if (fd === 0 && !once) { once = true; const tInit = t() - t4; const tb = loadAll(); report(tb, ` · _start to read point ${tInit.toFixed(0)} ms`); process.exit(0); }
    return wasiRead(fd, ...r);
  };
  wasi.start(img);
} else { report(loadAll()); }
if (opt.start) { const t4 = t(); process.on('exit', () => console.log(`NODE-START _start returned ${(t() - t4).toFixed(0)} ms · since launch ${(t() - T0).toFixed(0)} ms`)); wasi.start(img); }

// image-runner spike (REPORT §2j): the Node record loader (node_records.mjs --serve) ported to browser APIs, in a dedicated
// Worker (sync WebAssembly.Module is refused on the main thread). Differences from the Node arm, nothing else:
//  - jars are fetched (image.jar + delta.jar: the u1 leg), entries read in place from the STORE jar's bytes;
//  - the image's WASI is an in-memory shim (the 22 imports u1 declares; the session's files live in a Map);
//  - ?cache=idb keeps each compiled WebAssembly.Module in IndexedDB (structured clone of the module = V8's code cache),
//    keyed by name + length, so a warm boot deserializes instead of compiling.
const q = new URLSearchParams(location.search), tag = q.get('tag') || '', useIdb = q.get('cache') === 'idb';
const t = () => performance.now(); const T0 = t();
const enc = new TextEncoder(), dec = new TextDecoder();
async function fetchBuf(u) { return new Uint8Array(await (await fetch(u, { cache: 'no-store' })).arrayBuffer()); }
function jarEntries(b) {
  const dv = new DataView(b.buffer, b.byteOffset, b.byteLength), n = b.length, m = new Map();
  let nents = dv.getUint16(n - 12, true), cd = dv.getUint32(n - 6, true);
  if (nents === 65535) { const zo = Number(dv.getBigUint64(n - 22 - 20 + 8, true)); nents = Number(dv.getBigUint64(zo + 32, true)); cd = Number(dv.getBigUint64(zo + 48, true)); }
  for (let i = 0, p = cd; i < nents; i++) {
    const size = dv.getUint32(p + 20, true), nl = dv.getUint16(p + 28, true), xl = dv.getUint16(p + 30, true), cl = dv.getUint16(p + 32, true), off = dv.getUint32(p + 42, true);
    const name = dec.decode(b.subarray(p + 46, p + 46 + nl)), data = off + 30 + dv.getUint16(off + 26, true) + dv.getUint16(off + 28, true);
    m.set(name, b.subarray(data, data + size)); p += 46 + nl + xl + cl;
  }
  return m;
}
// ---- IndexedDB module cache ----
let db = null;
async function idbOpen() { return new Promise((res, rej) => { const r = indexedDB.open('vs-boot-modules', 1); r.onupgradeneeded = () => r.result.createObjectStore('m'); r.onsuccess = () => res(r.result); r.onerror = () => rej(r.error); }); }
const idbGet = (k) => new Promise((res) => { const r = db.transaction('m').objectStore('m').get(k); r.onsuccess = () => res(r.result); r.onerror = () => res(undefined); });
const pendingPuts = [];
function idbPut(k, m) { pendingPuts.push(new Promise((res) => { try { const tx = db.transaction('m', 'readwrite'); tx.objectStore('m').put(m, k); tx.oncomplete = () => { stats.putOk = (stats.putOk || 0) + 1; res(); }; tx.onerror = tx.onabort = () => { stats.putFail++; stats.putErr = String(tx.error && (tx.error.name + ': ' + tx.error.message)).slice(0, 160); res(); }; } catch (e) { stats.putFail++; stats.putErr = String(e && (e.name + ': ' + e.message)).slice(0, 160); res(); } })); }
const stats = { hits: 0, misses: 0, putFail: 0 };
// ---- fetch + parse ----
const [imgJar, dltJar, manTxt, stdinTxt] = await Promise.all([fetchBuf('/image.jar'), fetchBuf('/delta.jar'), fetch('/manifest').then((r) => r.text()), fetchBuf('/stdin')]);
const base = jarEntries(imgJar), delta = jarEntries(dltJar);
const get = (n) => (n !== 'META-INF/vs/caps.edn' && delta.get(n)) || base.get(n);
const st = get('META-INF/vs/image.symtab'), imgBytes = get('vs/vs.image.vs.leg');
const tFetch = t() - T0;
const legs = new Map(), fns = new Map();
{ const o = dec.decode(st.subarray(0, 8)) === 'VSYMSEAL' ? 52 : 0, s = st.subarray(o), dv = new DataView(s.buffer, s.byteOffset, s.byteLength);
  const n = dv.getUint32(16, true), roff = dv.getUint32(20, true), poff = dv.getUint32(32, true);
  for (let i = 0; i < n; i++) { const r = roff + 24 * i, k = s[r + 6], fi = dv.getInt32(r + 8, true); if (fi < 0) continue;
    const ko = dv.getUint32(r, true), key = new TextDecoder('latin1').decode(s.subarray(poff + ko, poff + ko + dv.getUint16(r + 4, true)));
    if (k === 5) legs.set(key, fi); else if (k === 3) fns.set(key, fi); } }
const mods = manTxt.split('\n').filter(Boolean).map((l) => l.split(' ')).map(([p, k, nm]) => [p, k, nm, get(p)]);
const tParse = t() - T0 - tFetch;
if (useIdb) db = await idbOpen();
// ---- in-memory WASI ----
const FS = new Map();                 // path -> Uint8Array (the session's files)
const fds = new Map(); let nextFd = 4; const ERR = { BADF: 8, NOENT: 44, NOSYS: 52 };
let mem = null, inbuf = stdinTxt.slice(), pending = null, once = false, frame = null, line = '', tInit = 0, tb = 0, t4 = 0;
const dv = () => new DataView(mem.buffer), u8 = () => new Uint8Array(mem.buffer);
const pathOf = (p, l) => dec.decode(u8().slice(p, p + l)).replace(/^\/+/, '').replace(/^\.\//, '');
const rows = [];
const outRow = (bytes) => {
  for (const c of bytes) {
    if (frame !== null) { frame.push(c); const n = frame.length; if (n >= 2 && frame[n - 2] === 0x1b && frame[n - 1] === 0x5c) {
      const s = new TextDecoder('latin1').decode(new Uint8Array(frame)); frame = null; if (s.startsWith('\x1b_vshost ')) pending = s.slice(9, -2); else rows.push(s); } continue; }
    if (c === 0x1b) { frame = [c]; continue; }
    if (c === 10) { rows.push(line); if (line.startsWith('R ')) { finish(line); } line = ''; } else line += String.fromCharCode(c);
  }
};
function writeFile(fd, data, off) { const f = fds.get(fd); if (!f) return ERR.BADF; const cur = FS.get(f.path) || new Uint8Array(0); const end = off + data.length;
  const nb = end > cur.length ? Object.assign(new Uint8Array(Math.max(end, cur.length * 2)), {}) : cur; if (nb !== cur) nb.set(cur); nb.set(data, off); f.len = Math.max(f.len, end); FS.set(f.path, nb); f.dirty = true; return 0; }
const fileBytes = (path) => { const d = FS.get(path), f = [...fds.values()].filter((x) => x.path === path).reduce((a, x) => Math.max(a, x.len), 0); return d ? d.subarray(0, Math.max(f, FS.lens?.get(path) ?? f)) : null; };
FS.lens = new Map();
const wasi = {
  args_sizes_get: (pc, pb) => { const a = ['valuescript.wasm', 'session', 'exec', 'lazy', 'session.vs'].map((s) => enc.encode(s + '\0')); dv().setUint32(pc, a.length, true); dv().setUint32(pb, a.reduce((s, x) => s + x.length, 0), true); return 0; },
  args_get: (pv, pb) => { const a = ['valuescript.wasm', 'session', 'exec', 'lazy', 'session.vs'].map((s) => enc.encode(s + '\0')); let o = pb; a.forEach((x, i) => { dv().setUint32(pv + 4 * i, o, true); u8().set(x, o); o += x.length; }); return 0; },
  environ_sizes_get: (pc, pb) => { dv().setUint32(pc, 0, true); dv().setUint32(pb, 0, true); return 0; }, environ_get: () => 0,
  clock_time_get: (id, prec, pt) => { dv().setBigUint64(pt, BigInt(Math.round((id === 0 ? Date.now() * 1e6 : performance.now() * 1e6))), true); return 0; },
  random_get: (p, l) => { const tmp = new Uint8Array(l); for (let o = 0; o < l; o += 65536) crypto.getRandomValues(tmp.subarray(o, Math.min(l, o + 65536))); u8().set(tmp, p); return 0; },
  fd_prestat_get: (fd, p) => { if (fd !== 3) return ERR.BADF; dv().setUint8(p, 0); dv().setUint32(p + 4, 1, true); return 0; },
  fd_close: (fd) => { const f = fds.get(fd); if (f) { FS.lens.set(f.path, Math.max(FS.lens.get(f.path) || 0, f.len)); fds.delete(fd); return 0; } return fd < 4 ? 0 : ERR.BADF; },
  path_open: (dirfd, df, pp, pl, of, rb, ri, ff, pfd) => { const path = pathOf(pp, pl); const create = of & 1, trunc = of & 8;
    if (!FS.has(path)) { if (!create) return ERR.NOENT; FS.set(path, new Uint8Array(1024)); FS.lens.set(path, 0); }
    if (trunc) { FS.lens.set(path, 0); }
    const fd = nextFd++; fds.set(fd, { path, pos: 0, len: FS.lens.get(path) || 0 }); dv().setUint32(pfd, fd, true); return 0; },
  fd_write: (fd, iovs, n, pn) => { let w = 0; const d = dv(), m = u8();
    for (let j = 0; j < n; j++) { const p = d.getUint32(iovs + 8 * j, true), l = d.getUint32(iovs + 8 * j + 4, true); const chunk = m.subarray(p, p + l);
      if (fd === 1) outRow(chunk); else if (fd === 2) { /* stderr */ } else { const f = fds.get(fd); if (!f) return ERR.BADF; const r = writeFile(fd, chunk.slice(), f.pos); if (r) return r; f.pos += l; FS.lens.set(f.path, Math.max(FS.lens.get(f.path) || 0, f.len)); }
      w += l; }
    dv().setUint32(pn, w, true); return 0; },
  fd_pwrite: (fd, iovs, n, off, pn) => { let w = 0; const d = dv(), m = u8(); off = Number(off);
    for (let j = 0; j < n; j++) { const p = d.getUint32(iovs + 8 * j, true), l = d.getUint32(iovs + 8 * j + 4, true); const r = writeFile(fd, m.slice(p, p + l), off + w); if (r) return r; w += l; }
    const f = fds.get(fd); FS.lens.set(f.path, Math.max(FS.lens.get(f.path) || 0, f.len)); dv().setUint32(pn, w, true); return 0; },
  fd_pread: (fd, iovs, n, off, pn) => { const f = fds.get(fd); if (!f) return ERR.BADF; const data = FS.get(f.path).subarray(0, FS.lens.get(f.path) || f.len); let r = 0; off = Number(off); const d = dv(), m = u8();
    for (let j = 0; j < n; j++) { const p = d.getUint32(iovs + 8 * j, true), l = d.getUint32(iovs + 8 * j + 4, true), c = Math.max(0, Math.min(l, data.length - off - r)); m.set(data.subarray(off + r, off + r + c), p); r += c; }
    dv().setUint32(pn, r, true); return 0; },
  fd_filestat_get: (fd, p) => { const f = fds.get(fd); const d = dv(); for (let i = 0; i < 64; i += 8) d.setBigUint64(p + i, 0n, true); if (!f) { d.setUint8(p + 16, 3); return 0; } d.setUint8(p + 16, 4); d.setBigUint64(p + 32, BigInt(FS.lens.get(f.path) || f.len), true); return 0; },
  path_filestat_get: (fd, fl, pp, pl, p) => { const path = pathOf(pp, pl), d = dv(); for (let i = 0; i < 64; i += 8) d.setBigUint64(p + i, 0n, true);
    if (path === '' || path === '.') { d.setUint8(p + 16, 3); return 0; } if (!FS.has(path)) return ERR.NOENT; d.setUint8(p + 16, 4); d.setBigUint64(p + 32, BigInt(FS.lens.get(path) || 0), true); return 0; },
  fd_readdir: (fd, buf, bl, cookie, pn) => { dv().setUint32(pn, 0, true); return 0; },
  path_create_directory: () => 0, path_remove_directory: () => 0, path_rename: (fd, a, al, fd2, b, bl) => { const x = pathOf(a, al), y = pathOf(b, bl); if (!FS.has(x)) return ERR.NOENT; FS.set(y, FS.get(x)); FS.lens.set(y, FS.lens.get(x)); FS.delete(x); return 0; },
  path_unlink_file: (fd, pp, pl) => { const p = pathOf(pp, pl); if (!FS.has(p)) return ERR.NOENT; FS.delete(p); return 0; },
  poll_oneoff: () => ERR.NOSYS, proc_exit: (c) => { throw new Error('proc_exit ' + c); },
  fd_read: (fd, iovs, niov, pn) => {
    if (fd !== 0) return ERR.BADF;
    if (!once) { once = true; tInit = t() - t4; tb = loadAll(); }
    if (pending) { const ans = enc.encode(serveFrame(pending)); pending = null; const nb = new Uint8Array(ans.length + inbuf.length); nb.set(ans); nb.set(inbuf, ans.length); inbuf = nb; }
    let n = 0; const d = dv(), m = u8();
    for (let j = 0; j < niov && inbuf.length; j++) { const p = d.getUint32(iovs + 8 * j, true), l = d.getUint32(iovs + 8 * j + 4, true), c = Math.min(l, inbuf.length); m.set(inbuf.subarray(0, c), p); inbuf = inbuf.subarray(c); n += c; }
    d.setUint32(pn, n, true); return 0; },
};
// ---- records ----
const tally = { memory: 0, export: 0, 'leg-row': 0, stub: 0, leaf: 0, refused: 0 }; let failed = 0, firstFail = null, tCompile = 0, tInst = 0, tFill = 0, tRun = 0, nRows = 0, nForms = 0, lastForm = null, base0 = -1;
let X = null;
const fnX = (name) => (fns.has(name) ? X['f' + fns.get(name)] : undefined);
async function getModule(key, b) {
  const k = key + ':' + b.length; let t0 = t();
  if (useIdb) { const m = await idbGet(k); if (m) { stats.hits++; tCompile += t() - t0; return m; } stats.misses++; }
  const m = new WebAssembly.Module(b); tCompile += t() - t0; if (useIdb) idbPut(k, m); return m;
}
function instantiateRec(m, key, kind, wasStubOK) {
  const L = X['vs.load.intern'], S = X.ThreadUnsafeLoadScratch, imp = {}; let t0 = t();
  for (const im of WebAssembly.Module.imports(m)) {
    const full = im.module + '.' + im.name, k = im.module === 'c' ? im.name : full, mo = im.module, nm = im.name; (imp[mo] ||= {});
    if (im.kind === 'memory' && full === 'env.memory') { imp[mo][nm] = mem_; tally.memory++; }
    else if (X[k] !== undefined) { imp[mo][nm] = X[k]; tally.export++; }
    else if (fns.has(k) && X['f' + fns.get(k)] !== undefined) { imp[mo][nm] = X['f' + fns.get(k)]; tally.export++; }
    else if (im.kind === 'function') { const fi = legs.get(full); if (fi !== undefined && X['f' + fi]) { imp[mo][nm] = X['f' + fi]; tally['leg-row']++; } else { imp[mo][nm] = () => { throw new Error('LEG!' + full); }; tally.stub++; } }
    else if (im.kind === 'global' && mo === 'l' && L && S && S.value) { const tx = enc.encode(nm); new Uint8Array(mem_.buffer, S.value, tx.length).set(tx); imp[mo][nm] = new WebAssembly.Global({ value: 'i32', mutable: false }, L(tx.length)); tally.leaf++; }
    else { tally.refused++; imp[mo][nm] = new WebAssembly.Global({ value: 'i32', mutable: false }, 0); }
  }
  let i; try { i = new WebAssembly.Instance(m, imp); } catch (e) { failed++; firstFail ||= key + ': ' + String(e.message).split('\n')[0]; tInst += t() - t0; return; }
  tInst += t() - t0; t0 = t();
  if (i.exports['invoke.d0'] && X.tbl) { if (base0 < 0) base0 = Math.floor(X.tbl.length / 4); const R = fnX('vr-row-alloc')(base0);
    if (R >= 0) { if (X.tbl.length < 4 * R + 4) X.tbl.grow(4 * R + 4 - X.tbl.length); for (let j = 0; j < 4; j++) { const f = i.exports['invoke.d' + j]; if (f) X.tbl.set(4 * R + j, f); } const rr = fnX('vr-row-record'); if (rr) rr(kind.k ?? 0, R); nRows++; } }
  tFill += t() - t0; const f = i.exports.$entry;
  if (f && f.length === 0 && kind.kind !== 1 && kind.kind !== 5) { t0 = t(); try { lastForm = f() >>> 0; nForms++; } catch (e) { lastForm = null; firstFail ||= key + ' ran-trapped: ' + String(e.message).split('\n')[0]; } tRun += t() - t0; }
}
// the read point is synchronous inside the image's fd_read, so modules come from the pre-warmed map (async IDB gets done before _start)
const warm = new Map();
async function prefetch(entries) { if (!useIdb) return; const t0 = t(); await Promise.all(entries.map(async ([key, b]) => { const k = key + ':' + b.length; const m = await idbGet(k); if (m) { warm.set(k, m); } })); stats.prefetchMs = t() - t0; stats.prefetched = warm.size; }
function getModuleSync(key, b) { const k = key + ':' + b.length; let t0 = t(); const w = warm.get(k); if (w) { stats.hits++; tCompile += t() - t0; return w; } stats.misses++;
  const m = new WebAssembly.Module(b); tCompile += t() - t0; if (useIdb) idbPut(k, m); return m; }
function loadAll() { const t3 = t(); mods.forEach(([p, k, nm, b], ln) => instantiateRec(getModuleSync(p, b), p, { kind: k === 'form' ? -1 : 1, k: 1000000 + ln })); return t() - t3; }
function uleb(b, o) { let r = 0, sh = 0; for (;;) { const x = b[o.i++]; r |= (x & 0x7f) << sh; sh += 7; if (!(x & 0x80)) return r >>> 0; } }
function streamRecords(b) { const o = { i: 0 }, out = []; let tag = uleb(b, o);
  while (tag === 5) { const i = uleb(b, o); uleb(b, o); uleb(b, o); const kind = uleb(b, o); o.i += uleb(b, o); const nl = uleb(b, o); for (let j = 0; j < nl; j++) { uleb(b, o); o.i += uleb(b, o); } uleb(b, o); out.push({ k: i, kind }); tag = o.i < b.length ? uleb(b, o) : -1; }
  return out; }
const fileData = (p) => { const d = FS.get(p); return d.subarray(0, FS.lens.get(p) ?? d.length); };
function serveFrame(json) { const a = JSON.parse(json), rid = a[0]; const recs = streamRecords(fileData(a[3])); lastForm = null;
  for (let pass = 0; pass < 2; pass++) for (const r of recs) { if ((r.kind === 1 || r.kind === 5) !== (pass === 0)) continue; const b = fileData(`m${r.k}.wasm`).slice(); instantiateRec(getModuleSync('session/m' + r.k, b), 'm' + r.k, r); }
  return `{"t":"ans","r":${rid},"v":[${lastForm ?? 0},${X.tbl ? X.tbl.length : 0}]}\n`; }
let mem_ = null;
function finish(rowLine) {
  const tA = t(); const res = { tag, cache: useIdb ? 'idb' : 'none', row: rowLine, firstAnswerMs: +(tA - T0).toFixed(0), sinceStartMs: +(tA - t4).toFixed(0), fetchMs: +tFetch.toFixed(0), parseMs: +tParse.toFixed(0), imageCompileInstMs: +tImg.toFixed(0),
    startToReadPointMs: +tInit.toFixed(0), recordsMs: +tb.toFixed(0), compileMs: +tCompile.toFixed(0), bindInstMs: +tInst.toFixed(0), rowFillMs: +tFill.toFixed(1), tally, failed, firstFail, rowsFilled: nRows, formsRun: nForms, idb: stats, records: mods.length,
    imageBytes: imgBytes.length, ua: navigator.userAgent };
  Promise.all(pendingPuts).then(async () => { res.idbWriteMs = +(t() - tA).toFixed(0); if (performance.measureUserAgentSpecificMemory) { try { res.memBytes = (await performance.measureUserAgentSpecificMemory()).bytes; } catch (e) {} } postMessage(res); });
  throw new Error('done');   // unwinds out of the image's fd_write/_start
}
let tImg = 0;
// ---- start the image ----
let t2 = t();
mem_ = null;
const imgMod = useIdb ? ((await idbGet('image:' + imgBytes.length)) || null) : null;
const imgM = imgMod || await WebAssembly.compile(imgBytes); if (useIdb && !imgMod) { idbPut('image:' + imgBytes.length, imgM); }
const memImp = WebAssembly.Module.imports(imgM).find((i) => i.kind === 'memory');
const wasiImports = {}; for (const k of Object.keys(wasi)) wasiImports[k] = (...a) => wasi[k](...a);
const imgImports = { wasi_snapshot_preview1: wasiImports };
if (memImp) { const ty = memImp.module + '.' + memImp.name; imgImports[memImp.module] = { [memImp.name]: new WebAssembly.Memory({ initial: 1, maximum: 32768, shared: true }) }; mem_ = imgImports[memImp.module][memImp.name]; }
const img = await WebAssembly.instantiate(imgM, imgImports);
X = img.exports; mem = mem_ || X.memory; mem_ = mem;
tImg = t() - t2;
await prefetch(mods.map(([p, k, nm, b]) => [p, b]));
t4 = t();
try { img.exports._start(); } catch (e) { if (String(e.message) !== 'done') postMessage({ error: String(e.stack || e), rows: rows.slice(-5), tally, failed, firstFail }); }

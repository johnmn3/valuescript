// image-runner spike (REPORT §2g): the lazy boot's walk. Roots = the Var names the entry's own compiled records import
// as leaves (the session's compile output, m<k>.wasm — the analyzer is THE SESSION's compile, nothing new); closure =
// the transitive deps over the jar's index (deps_index.py). Prints closure size/bytes and walk time; --out writes the
// closure as a manifest (in manifest order) for the boot.
//   node lazy_walk.mjs <index> <manifest> [--roots-dir <dir>]... [--root <name>]... [--out <manifest>]
import fs from 'node:fs';
const a = process.argv.slice(2);
const [idxf, manf] = a;
const rootsDirs = [], rootNames = [], rootRecs = []; let out = null;
for (let i = 2; i < a.length; i++) {
  if (a[i] === '--roots-rec') rootRecs.push(a[++i]); else if (a[i] === '--roots-dir') rootsDirs.push(a[++i]); else if (a[i] === '--root') rootNames.push(a[++i]); else if (a[i] === '--out') out = a[++i];
}
const t0 = process.hrtime.bigint();
const man = fs.readFileSync(manf, 'utf8').split('\n');
const idxt = fs.readFileSync(idxf, 'utf8').split('\n').filter(Boolean);
const n = man.length; const start = new Int32Array(n + 1), len = new Int32Array(n); const adj = [];
const rows = idxt.map(l => l.split(' ').map(Number));
let e = 0; const byLine = new Array(n);
for (const r of rows) byLine[r[0]] = r;
for (let i = 0; i < n; i++) { start[i] = e; const r = byLine[i]; if (r) { len[i] = r[2]; for (let j = 3; j < r.length; j++) { adj.push(r[j]); e++; } } }
start[n] = e; const A = Int32Array.from(adj);
const byName = new Map(); man.forEach((l, i) => { const f = l.split(' '); if (f[2]) byName.set(f[2], i); });
const t1 = process.hrtime.bigint();
// roots: leaf imports of the entry's records
function leaves(b) {
  let o = 8; const r = []; const u = () => { let x = 0, s = 0, c; do { c = b[o++]; x |= (c & 0x7f) << s; s += 7; } while (c & 0x80); return x >>> 0; };
  while (o < b.length) { const id = b[o++]; const sz = u(); const end = o + sz;
    if (id === 2) { const cnt = u(); for (let i = 0; i < cnt; i++) { let l = u(); const m = b.toString('utf8', o, o + l); o += l; l = u(); const nm = b.toString('utf8', o, o + l); o += l; const k = b[o++];
        if (k === 0) u(); else if (k === 1) { o++; const f = u(); u(); if (f & 1) u(); } else if (k === 2) { const f = u(); u(); if (f & 1) u(); } else if (k === 3) { o += 2; if (m === 'l') r.push(nm); } else if (k === 4) { o++; u(); } }
      return r; }
    o = end; }
  return r;
}
const names = new Set(rootNames);
for (const d of rootsDirs) for (const f of fs.readdirSync(d)) if (/^m\d+\.wasm$/.test(f)) for (const l of leaves(fs.readFileSync(d + '/' + f))) names.add(l);
// the session stream's per-record names (d<n>.rec: tag 5 entries, each with its names — the Vars the compile resolved)
for (const f of rootRecs) { const b = fs.readFileSync(f); let o = 0; const u = () => { let x = 0, s = 0, c; do { c = b[o++]; x += (c & 0x7f) * 2 ** s; s += 7; } while (c & 0x80); return x; };
  let tag = u(); while (tag === 5) { u(); u(); u(); u(); { const sk = u(); o += sk; } const nl = u(); for (let i = 0; i < nl; i++) { u(); const l = u(); names.add(b.toString('utf8', o, o + l)); o += l; } u(); if (o >= b.length) break; tag = u(); } }
for (const x of [...names]) if (!byName.has(x) && byName.has('vs.core/' + x)) { names.delete(x); names.add('vs.core/' + x); }
const roots = [...names].filter(x => byName.has(x)).map(x => byName.get(x));
const t2 = process.hrtime.bigint();
function walk() {
  const seen = new Uint8Array(n); const st = roots.slice(); let c = 0, bytes = 0;
  for (const r of st) seen[r] = 1;
  while (st.length) { const v = st.pop(); c++; bytes += len[v]; for (let j = start[v]; j < start[v + 1]; j++) { const w = A[j]; if (!seen[w]) { seen[w] = 1; st.push(w); } } }
  return [c, bytes, seen];
}
const w0 = process.hrtime.bigint(); const [c, bytes, seen] = walk(); const w1 = process.hrtime.bigint();
const reps = []; for (let i = 0; i < 1000; i++) { const s = process.hrtime.bigint(); walk(); reps.push(Number(process.hrtime.bigint() - s) / 1000); }
reps.sort((x, y) => x - y);
let total = 0; for (let i = 0; i < n; i++) total += len[i];
console.log(`LAZY-WALK root names ${names.size} (in manifest ${roots.length}) · closure ${c} / ${idxt.length} records · ${bytes} / ${total} B · walk first ${(Number(w1 - w0) / 1000).toFixed(1)} µs, median ${reps[500].toFixed(1)} µs, p99 ${reps[990].toFixed(1)} µs · index load ${(Number(t1 - t0) / 1e6).toFixed(1)} ms · roots read ${(Number(t2 - t1) / 1e6).toFixed(1)} ms`);
if (out) fs.writeFileSync(out, man.filter((l, i) => seen[i]).join('\n') + (c ? '\n' : ''));

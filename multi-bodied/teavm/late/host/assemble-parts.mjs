// Build-time merger: late-object blobs -> K wasm-gc modules against a core contract.
// Usage: node assemble-parts.mjs CORE.wasm BLOBS_DIR OUT_DIR [K]
// BLOBS_DIR is a Coverage -Dcov.dump directory (index.txt + N.blob).
// Partitioning is by package/namespace, packed first-fit into K size-balanced groups.

import fs from 'node:fs';
import path from 'node:path';
import { lateHost } from './late-host.mjs';
import { methodsOf } from './method-map.mjs';

function uleb(n, a = []) {
  n = n >>> 0;
  while (true) {
    const x = n & 0x7f; n >>>= 7;
    if (n) a.push(x | 0x80); else { a.push(x); return a; }
  }
}
function readUleb(u8, p) {
  let r = 0, s = 0, b;
  do { b = u8[p++]; r += (b & 0x7f) * 2 ** s; s += 7; } while (b & 0x80);
  return [r, p];
}
function readSleb(u8, p) {
  let r = 0, s = 0, b;
  do { b = u8[p++]; r += (b & 0x7f) * 2 ** s; s += 7; } while (b & 0x80);
  if (b & 0x40 && s < 32) r -= 2 ** s; // sleb32-ish; fine for typeref
  // actually for heap types the values are small
  if (b & 0x40) { /* signed */ const bits = s; if (bits < 32) r = r | (-1 << bits); }
  return [r, p];
}

const NOIMM = new Set([
  0x00,0x01,0x05,0x0b,0x0f,0x1a,0x1b,
  ...Array.from({length: 0xc5-0x45}, (_,i)=>0x45+i),
  0xd1,0xd3,0xd4,0xd5,0xd6,
]);

function remapBody(body, mapFn, mapGl) {
  // body is the complete code entry: locals prefix + expr
  const u8 = body instanceof Uint8Array ? body : new Uint8Array(body);
  // find start of expr: parse local groups
  let p = 0;
  const [ng, p1] = readUleb(u8, p); p = p1;
  for (let i = 0; i < ng; i++) {
    const [, p2] = readUleb(u8, p); p = p2;
    const t = u8[p++];
    if (t === 0x63 || t === 0x64) {
      const [, p3] = readSleb(u8, p); p = p3;
    }
  }
  const out = [];
  // copy locals prefix as-is
  for (let i = 0; i < p; i++) out.push(u8[i]);

  const emitUleb = (n) => { uleb(n, out); };
  const copyRaw = (a, b) => { for (let i = a; i < b; i++) out.push(u8[i]); };
  const parseBlocktype = (q) => {
    if (u8[q] === 0x40) return q + 1;
    const t = u8[q];
    if (t === 0x63 || t === 0x64) {
      const [, q2] = readSleb(u8, q + 1);
      return q2;
    }
    if (t === 0x7f || t === 0x7e || t === 0x7d || t === 0x7c || t === 0x70 || t === 0x6f) return q + 1;
    const [, q2] = readSleb(u8, q);
    return q2;
  };

  let depth = 1;
  const end = u8.length;
  while (p < end) {
    const op = u8[p++];
    if (op === 0x10 || op === 0x12 || op === 0xd2) {
      const [idx, p2] = readUleb(u8, p); p = p2;
      out.push(op); emitUleb(mapFn(idx));
    } else if (op === 0x23 || op === 0x24) {
      const [idx, p2] = readUleb(u8, p); p = p2;
      out.push(op); emitUleb(mapGl(idx));
    } else if (op === 0x20 || op === 0x21 || op === 0x22) {
      const [idx, p2] = readUleb(u8, p); p = p2;
      out.push(op); emitUleb(idx);
    } else if (op === 0x02 || op === 0x03 || op === 0x04) {
      const q = parseBlocktype(p);
      out.push(op); copyRaw(p, q); p = q;
      depth++;
    } else if (op === 0x1f) {
      const q = parseBlocktype(p);
      out.push(op); copyRaw(p, q); p = q;
      const [n, p2] = readUleb(u8, p); p = p2; emitUleb(n);
      for (let i = 0; i < n; i++) {
        out.push(u8[p++]); // kind
        if (out[out.length - 1] === 0x00 || out[out.length - 1] === 0x01) {
          const [tag, p3] = readUleb(u8, p); p = p3; emitUleb(tag);
          const [lab, p4] = readUleb(u8, p); p = p4; emitUleb(lab);
        } else {
          const [lab, p4] = readUleb(u8, p); p = p4; emitUleb(lab);
        }
      }
      depth++;
    } else if (op === 0x0b) {
      out.push(op);
      depth--;
      if (depth === 0) {
        if (p !== end) throw new Error('remap: trailing bytes after func end ' + p + '/' + end);
        return new Uint8Array(out);
      }
    } else if (op === 0x0c || op === 0x0d || op === 0x08 || op === 0x09 || op === 0x13 || op === 0x14) {
      const [idx, p2] = readUleb(u8, p); p = p2;
      out.push(op); emitUleb(idx);
    } else if (op === 0x0e) {
      const [n, p2] = readUleb(u8, p); p = p2;
      out.push(op); emitUleb(n);
      for (let i = 0; i < n + 1; i++) {
        const [lab, p3] = readUleb(u8, p); p = p3; emitUleb(lab);
      }
    } else if (op === 0x11) {
      const [t, p2] = readUleb(u8, p); p = p2;
      const [tab, p3] = readUleb(u8, p); p = p3;
      out.push(op); emitUleb(t); emitUleb(tab);
    } else if (op === 0x1c) {
      const [n, p2] = readUleb(u8, p); p = p2;
      out.push(op); emitUleb(n);
      for (let i = 0; i < n; i++) {
        const q = p; const [, p3] = readSleb(u8, p); p = p3; copyRaw(q, p);
      }
    } else if (op === 0x41 || op === 0x42) {
      const q = p; const [, p2] = readSleb(u8, p); p = p2;
      out.push(op); copyRaw(q, p);
    } else if (op === 0x43) { out.push(op); copyRaw(p, p + 4); p += 4; }
    else if (op === 0x44) { out.push(op); copyRaw(p, p + 8); p += 8; }
    else if (op === 0xd0) {
      const q = p; const [, p2] = readSleb(u8, p); p = p2;
      out.push(op); copyRaw(q, p);
    } else if (op === 0xfc) {
      const [sub, p2] = readUleb(u8, p); p = p2;
      out.push(op); emitUleb(sub);
    } else if (op === 0xfb) {
      const [sub, p2] = readUleb(u8, p); p = p2;
      out.push(op); emitUleb(sub);
      if (sub === 0x00 || sub === 0x01) {
        const [t, p3] = readUleb(u8, p); p = p3; emitUleb(t);
      } else if (sub >= 0x02 && sub <= 0x05) {
        const [t, p3] = readUleb(u8, p); p = p3; emitUleb(t);
        const [f, p4] = readUleb(u8, p); p = p4; emitUleb(f);
      } else if (sub >= 0x06 && sub <= 0x0b) {
        const [t, p3] = readUleb(u8, p); p = p3; emitUleb(t);
      } else if (sub >= 0x14 && sub <= 0x1b) {
        const q = p; const [, p3] = readSleb(u8, p); p = p3; copyRaw(q, p);
      } else {
        throw new Error('remap: unhandled 0xfb sub ' + sub);
      }
    } else if (NOIMM.has(op)) {
      out.push(op);
    } else {
      throw new Error('remap: unknown op 0x' + op.toString(16) + ' at ' + (p - 1));
    }
  }
  throw new Error('remap: no end');
}

function parseBlob(u8) {
  let p = 0;
  const ru = () => { const [v, np] = readUleb(u8, p); p = np; return v; };
  const rs = () => { const n = ru(); const s = new TextDecoder().decode(u8.subarray(p, p + n)); p += n; return s; };
  const imports = []; for (let n = ru(); n > 0; n--) imports.push(rs());
  const globals = []; for (let n = ru(); n > 0; n--) globals.push(u8[p++]);
  const funcs = [];
  for (let n = ru(); n > 0; n--) {
    const sig = rs(); const len = ru();
    funcs.push({ sig, body: u8.subarray(p, p + len) }); p += len;
  }
  return { imports, globals, funcs };
}

function encodeBlob(imports, globals, funcs) {
  const out = [];
  const str = (s) => {
    const b = Buffer.from(s, 'utf8');
    uleb(b.length, out);
    for (const x of b) out.push(x);
  };
  uleb(imports.length, out);
  for (const nm of imports) str(nm);
  uleb(globals.length, out);
  for (const k of globals) out.push(k);
  uleb(funcs.length, out);
  for (const f of funcs) {
    str(f.sig);
    uleb(f.body.length, out);
    for (const x of f.body) out.push(x);
  }
  return new Uint8Array(out);
}

function mergeBlobs(blobs) {
  const parsed = blobs.map(parseBlob);
  const imports = [];
  const imap = new Map();
  const addImp = (nm) => { if (!imap.has(nm)) { imap.set(nm, imports.length); imports.push(nm); } };
  for (const b of parsed) for (const nm of b.imports) addImp(nm);
  const globals = [];
  const funcs = [];
  let gbase = 0;
  let fbase = 0;
  for (const b of parsed) {
    const nImp = b.imports.length;
    const nFn = b.funcs.length;
    const mapFn = (idx) => {
      if (idx < nImp) return imap.get(b.imports[idx]);
      return imports.length + fbase + (idx - nImp);
    };
    const g0 = gbase;
    const mapGl = (idx) => g0 + idx;
    for (const f of b.funcs) {
      const body = remapBody(f.body, mapFn, mapGl);
      funcs.push({ sig: f.sig, body });
    }
    globals.push(...b.globals);
    gbase += b.globals.length;
    fbase += nFn;
  }
  return encodeBlob(imports, globals, funcs);
}

function pkgOf(name) {
  // clojure/core$foo -> clojure.core; clojure/string$ -> clojure.string
  const n = name.replace(/\.class$/, '');
  const cut = n.search(/\$|__init/);
  const head = cut >= 0 ? n.slice(0, cut) : n;
  return head.replace(/\//g, '.');
}

const base = process.argv[2];
const blobDir = process.argv[3];
const outDir = process.argv[4];
const K = Number(process.argv[5] || 4);
const classDir = process.argv[6] || '';
fs.mkdirSync(outDir, { recursive: true });
const late = lateHost(base);
const idx = fs.readFileSync(path.join(blobDir, 'index.txt'), 'utf8').trim().split('\n').filter(Boolean)
  .map(line => { const [id, name] = line.split(' '); return { id, name, bytes: fs.statSync(path.join(blobDir, id + '.blob')).size }; });

// group by package, then pack packages into K size-balanced partitions (first-fit decreasing)
const pkgs = new Map();
for (const it of idx) {
  const p = pkgOf(it.name);
  if (!pkgs.has(p)) pkgs.set(p, { name: p, items: [], bytes: 0 });
  const g = pkgs.get(p);
  g.items.push(it); g.bytes += it.bytes;
}
const packs = [...pkgs.values()].sort((a, b) => b.bytes - a.bytes);
const parts = Array.from({ length: K }, () => ({ items: [], bytes: 0, pkgs: [] }));
for (const g of packs) {
  let best = 0;
  for (let i = 1; i < K; i++) if (parts[i].bytes < parts[best].bytes) best = i;
  parts[best].items.push(...g.items);
  parts[best].bytes += g.bytes;
  parts[best].pkgs.push(g.name);
}

const manifest = [];
for (let i = 0; i < K; i++) {
  const items = parts[i].items.sort((a, b) => Number(a.id) - Number(b.id));
  const blobs = items.map(it => new Uint8Array(fs.readFileSync(path.join(blobDir, it.id + '.blob'))));
  const merged = mergeBlobs(blobs);
  const wasm = late.assembleModule(merged);
  const out = path.join(outDir, `part${i}.wasm`);
  fs.writeFileSync(out, wasm);
  let exportBase = 0;
  const methods = [];
  for (const it of items) {
    let ms = [];
    if (classDir) {
      const cand = [
        path.join(classDir, it.name + '.class'),
        path.join(classDir, it.name.replaceAll('.', '/') + '.class'),
      ];
      for (const c of cand) if (fs.existsSync(c)) { ms = methodsOf(fs.readFileSync(c)); break; }
    }
    const cls = it.name.replaceAll('/', '.');
    for (let mi = 0; mi < ms.length; mi++) {
      const m = ms[mi];
      methods.push({
        class: cls, name: m.name, desc: m.desc,
        xname: 'x:' + cls + ':' + m.name + ':' + m.name + m.desc,
        export: 'f' + (exportBase + mi),
      });
    }
    exportBase += ms.length;
  }
  const rec = {
    part: i, classes: items.length, blobBytes: parts[i].bytes, wasmBytes: wasm.length,
    pkgs: parts[i].pkgs, file: out, methods,
  };
  manifest.push(rec);
  console.log(`PART ${i} classes=${rec.classes} blob-bytes=${rec.blobBytes} wasm-bytes=${rec.wasmBytes} pkgs=${rec.pkgs.join(',')}`);
  // validate immediately
  try { new WebAssembly.Module(wasm); console.log(`PART ${i} v8-module ok`); }
  catch (e) { console.log(`PART ${i} v8-module FAIL ${e.message}`); }
}
fs.writeFileSync(path.join(outDir, 'manifest.json'), JSON.stringify(manifest, null, 2));
console.log('DONE');

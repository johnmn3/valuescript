// pin25: proof that strict integer division reaches WasmGCSupport's checking helpers in an image. Finds
// org.teavm.backend.wasm.runtime.WasmGCSupport::{idiv,irem,ldiv,lrem} in the name section and counts call / return_call
// sites to each (opcode 0x10 / 0x12 + the exact LEB index; a byte scan, so an upper bound per body, but a body without
// the sequence surely has no call). Required: all four helpers present and called, clojure.lang.Numbers::quotient*
// (the 01:30 battery trap site) calls one, and spike.late.Late::idiv/ldiv (run-time forms' IDIV/LDIV) call theirs.
// usage: node divcalls.mjs <classes.wasm>   -> DIV-HELPER / DIV-SITE lines, DIVCHECK PASS|FAIL
import { readFileSync } from 'node:fs';
const u8 = new Uint8Array(readFileSync(process.argv[2])); let p = 8;
const uleb = () => { let r = 0, s = 0, b; do { b = u8[p++]; r += (b & 0x7f) * 2 ** s; s += 7; } while (b & 0x80); return r; };
const sleb = () => { let r = 0, s = 0, b; do { b = u8[p++]; r |= (b & 0x7f) << s; s += 7; } while (b & 0x80); return r; };
const str = () => { const n = uleb(); const t = new TextDecoder().decode(u8.subarray(p, p + n)); p += n; return t; };
const valtype = () => { const b = u8[p++]; if (b === 0x63 || b === 0x64) sleb(); };
const limits = () => { const f = u8[p++]; uleb(); if (f & 1) uleb(); };
const enc = (n) => { const a = []; do { let b = n & 0x7f; n = Math.floor(n / 128); if (n) b |= 0x80; a.push(b); } while (n); return a; };
let imported = 0; const bodies = []; const names = new Map();
while (p < u8.length) {
  const id = u8[p++]; const size = uleb(); const end = p + size;
  if (id === 2) {
    const n = uleb();
    for (let i = 0; i < n; i++) { str(); str(); const k = u8[p++];
      if (k === 0) { uleb(); imported++; } else if (k === 1) { valtype(); limits(); } else if (k === 2) limits();
      else if (k === 3) { valtype(); p++; } else if (k === 4) { p++; uleb(); } else throw new Error('import kind ' + k); }
  } else if (id === 10) {
    const n = uleb(); for (let i = 0; i < n; i++) { const sz = uleb(); bodies.push([p, sz]); p += sz; }
  } else if (id === 0) {
    const nm = str();
    if (nm === 'name') while (p < end) { const sid = u8[p++]; const ssz = uleb(); const send = p + ssz;
      if (sid === 1) { const m = uleb(); for (let i = 0; i < m; i++) { const idx = uleb(); names.set(idx, str()); } } p = send; }
  }
  p = end;
}
const byName = new Map([...names].map(([i, n]) => [n, i]));
const H = 'org.teavm.backend.wasm.runtime.WasmGCSupport::';
const helpers = ['idiv', 'irem', 'ldiv', 'lrem'].map((m) => [m, byName.get(H + m)]);
const calls = (bi, idx) => { const [o, sz] = bodies[bi]; const e = enc(idx); let c = 0;
  for (let q = o; q < o + sz - e.length; q++) { if (u8[q] !== 0x10 && u8[q] !== 0x12) continue;
    let ok = true; for (let k = 0; k < e.length; k++) if (u8[q + 1 + k] !== e[k]) { ok = false; break; } if (ok) c++; } return c; };
let ok = true; const called = (pred, idxs) => { const out = [];
  bodies.forEach((_, bi) => { const nm = names.get(imported + bi) || ''; if (!pred(nm)) return;
    const n = idxs.reduce((s, x) => s + (x === undefined ? 0 : calls(bi, x)), 0); out.push([nm, n]); }); return out; };
for (const [m, idx] of helpers) {
  if (idx === undefined) { console.log(`DIV-HELPER ${m} MISSING`); ok = false; continue; }
  let sites = 0, fns = 0; bodies.forEach((_, bi) => { const c = calls(bi, idx); if (c) { sites += c; fns++; } });
  console.log(`DIV-HELPER ${m} index=${idx} call-sites=${sites} in ${fns} functions`); if (!sites) ok = false;
}
const idxs = helpers.map(([, i]) => i);
const q = called((n) => /^clojure\.lang\.Numbers::quotient(_\d+)?$/.test(n), idxs);
for (const [nm, n] of q) console.log(`DIV-SITE ${nm} helper-calls=${n}`);
if (!q.some(([, n]) => n > 0)) { console.log('DIV-SITE clojure.lang.Numbers::quotient* has no helper call'); ok = false; }
const l = called((n) => /^spike\.late\.Late::[il](div|rem)$/.test(n), idxs);
for (const [nm, n] of l) { console.log(`DIV-SITE ${nm} helper-calls=${n}`); if (!n) ok = false; }
console.log(`DIVCHECK ${ok ? 'PASS' : 'FAIL'}`); process.exit(ok ? 0 : 1);

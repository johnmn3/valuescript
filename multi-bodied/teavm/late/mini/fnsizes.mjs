// pin25: per-function code body sizes of a wasm module, by name (name section). The wasm limit TeaVM's renderer
// enforces is 65536 bytes per body; GenBridges' Bridges::type (one string switch over every census type) is the
// generated function nearest it.
// usage: node fnsizes.mjs <classes.wasm> [name-prefix=spike.late.Bridges] [limit=65536]
//   prints FN-MAX <bytes> <name>, FN-COUNT <n> for functions whose name starts with the prefix, the module-wide
//   max, and FN-SIZES PASS|FAIL (every matching function under the limit; FAIL also when none match).
import { readFileSync } from 'node:fs';
const [file, prefix = 'spike.late.Bridges', limitS = '65536'] = process.argv.slice(2);
const limit = +limitS; const u8 = new Uint8Array(readFileSync(file)); let p = 8;
const uleb = () => { let r = 0, s = 0, b; do { b = u8[p++]; r += (b & 0x7f) * 2 ** s; s += 7; } while (b & 0x80); return r; };
const sleb = () => { let r = 0, s = 0, b; do { b = u8[p++]; r |= (b & 0x7f) << s; s += 7; } while (b & 0x80); return r; };
const str = () => { const n = uleb(); const t = new TextDecoder().decode(u8.subarray(p, p + n)); p += n; return t; };
const valtype = () => { const b = u8[p++]; if (b === 0x63 || b === 0x64) sleb(); };
const limits = () => { const f = u8[p++]; uleb(); if (f & 1) uleb(); };
let imported = 0; const bodies = []; const names = new Map();
while (p < u8.length) {
  const id = u8[p++]; const size = uleb(); const end = p + size;
  if (id === 2) {
    const n = uleb();
    for (let i = 0; i < n; i++) { str(); str(); const k = u8[p++];
      if (k === 0) { uleb(); imported++; } else if (k === 1) { valtype(); limits(); } else if (k === 2) limits();
      else if (k === 3) { valtype(); p++; } else if (k === 4) { p++; uleb(); } else throw new Error('import kind ' + k); }
  } else if (id === 10) {
    const n = uleb(); for (let i = 0; i < n; i++) { const sz = uleb(); bodies.push(sz); p += sz; }
  } else if (id === 0) {
    const nm = str();
    if (nm === 'name') while (p < end) { const sid = u8[p++]; const ssz = uleb(); const send = p + ssz;
      if (sid === 1) { const m = uleb(); for (let i = 0; i < m; i++) { const idx = uleb(); names.set(idx, str()); } } p = send; }
  }
  p = end;
}
const top = [];
let max = 0, maxName = '', count = 0, gmax = 0, gname = '';
bodies.forEach((sz, i) => { const nm = names.get(imported + i) || ('#' + (imported + i));
  if (sz > gmax) { gmax = sz; gname = nm; }
  if (nm.startsWith(prefix)) { count++; top.push([sz, nm]); if (sz > max) { max = sz; maxName = nm; } } });
top.sort((a, b) => b[0] - a[0]); for (const [sz, nm] of top.slice(0, 5)) console.log(`FN-TOP ${sz} ${nm}`);
console.log(`FN-COUNT ${count} prefix=${prefix} (module: ${bodies.length} bodies, ${imported} imported, ${names.size} named)`);
console.log(`FN-MAX ${max} ${maxName}`);
console.log(`FN-MODULE-MAX ${gmax} ${gname}`);
console.log(`FN-SIZES ${count > 0 && max < limit ? 'PASS' : 'FAIL'} max=${max} limit=${limit}`);
process.exit(count > 0 && max < limit ? 0 : 1);

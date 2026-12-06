import fs from 'node:fs'; import { instantiate, Trap } from './interp.mjs'; import { readVsi } from './vsi.mjs';
const wasmB = fs.readFileSync(process.argv[2]), irB = fs.readFileSync(process.argv[3]);
const M = readVsi(irB); const wm = new WebAssembly.Module(wasmB);
const h = (s) => { let x = 2166136261; for (let i = 0; i < s.length; i++) { x ^= s.charCodeAt(i); x = Math.imul(x, 16777619); } return x >>> 0; };
function mk(seed) { const trace = []; const stubs = {};
  for (const im of M.imports) if (im.kind === 0) { (stubs[im.module] ||= {})[im.name] = (...a) => { const k = im.module + '.' + im.name; const r = (h(k + a.join(',') + ':' + seed) % 7) - (seed & 1); trace.push(k + '(' + a.join(',') + ')'); return im.sig.endsWith(':i') ? r : 0; }; }
  const globals = []; let gi = 0; for (const im of M.imports) if (im.kind === 3) globals.push(new WebAssembly.Global({ value: 'i32', mutable: false }, (h('g' + gi++ + ':' + seed) % 50) + 1));
  return { trace, stubs, globals }; }
const run = (kind, seed, entry, args) => { const { trace, stubs, globals } = mk(seed);
  const memory = new WebAssembly.Memory({ initial: 1, maximum: 32768, shared: true });
  const imports = { env: { memory }, ...stubs };
  const gl = {}; let g = 0; for (const im of M.imports) if (im.kind === 3) (imports[im.module] ||= {})[im.name] = globals[g++];
  let res; try { const ex = kind === 'aot' ? new WebAssembly.Instance(wm, imports).exports : instantiate(irB, { imports, memory, globals }).exports; res = ex[entry](...args); } catch (e) { res = 'trap:' + (e instanceof Trap || e instanceof WebAssembly.RuntimeError ? 'T' : e.message); }
  return JSON.stringify([res ?? null, trace, h(Buffer.from(memory.buffer).toString('latin1'))]); };
let n = 0, bad = 0, calls = 0;
for (let seed = 0; seed < 60; seed++) for (const [entry, na] of [['$entry', 2], ['invoke.d0', 2], ['invoke.d1', 3], ['invoke.d2', 4], ['invoke.d3', 5]]) {
  for (const base of [0, 1, 40, 4000]) { const args = Array.from({ length: na }, (_, i) => base + i * 8);
    const a = run('aot', seed, entry, args), b = run('ir', seed, entry, args); n++; if (a !== b) { bad++; if (bad < 4) console.log('MISMATCH', seed, entry, args, '\n aot', a.slice(0, 300), '\n ir ', b.slice(0, 300)); } else calls += JSON.parse(a)[1].length; } }
console.log(`DIFF cases ${n} mismatches ${bad} traced import calls (matching) ${calls}`);

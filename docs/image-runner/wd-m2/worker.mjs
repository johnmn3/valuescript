import wasmMod from './modinv.wasm'; import irB from './modinv.vsi';
import { instantiate, Trap } from './interp.mjs'; import { readVsi } from './vsi.mjs';
const irBytes = new Uint8Array(irB); const M = readVsi(irBytes);
const h = (s) => { let x = 2166136261; for (let i = 0; i < s.length; i++) { x ^= s.charCodeAt(i); x = Math.imul(x, 16777619); } return x >>> 0; };
function mk(seed) { const trace = []; const stubs = {};
  for (const im of M.imports) if (im.kind === 0) { (stubs[im.module] ||= {})[im.name] = (...a) => { const k = im.module + '.' + im.name; const r = (h(k + a.join(',') + ':' + seed) % 7) - (seed & 1); trace.push(k + '(' + a.join(',') + ')'); return im.sig.endsWith(':i') ? r : 0; }; }
  const globals = []; let gi = 0; for (const im of M.imports) if (im.kind === 3) globals.push(new WebAssembly.Global({ value: 'i32', mutable: false }, (h('g' + gi++ + ':' + seed) % 50) + 1));
  return { trace, stubs, globals }; }
const memHash = (mem) => { const u = new Uint8Array(mem.buffer); let x = 2166136261; for (let i = 0; i < u.length; i += 4) { x ^= u[i] | (u[i + 1] << 8); x = Math.imul(x, 16777619); } return x >>> 0; };
let SHARED = true;
function run(kind, seed, entry, args) { const { trace, stubs, globals } = mk(seed);
  let memory; try { memory = new WebAssembly.Memory({ initial: 1, maximum: 32768, shared: SHARED }); } catch (e) { SHARED = false; memory = new WebAssembly.Memory({ initial: 1, maximum: 32768 }); }
  const imports = { env: { memory }, ...stubs }; let g = 0; for (const im of M.imports) if (im.kind === 3) (imports[im.module] ||= {})[im.name] = globals[g++];
  let res; try { const ex = kind === 'aot' ? new WebAssembly.Instance(wasmMod, imports).exports : instantiate(irBytes, { imports, memory, globals }).exports; res = ex[entry](...args); } catch (e) { res = 'trap:' + (e instanceof Trap || e instanceof WebAssembly.RuntimeError ? 'T' : e.message); }
  return JSON.stringify([res ?? null, trace, memHash(memory)]); }
function diff() { let n = 0, bad = 0, calls = 0, first = null;
  for (let seed = 0; seed < 60; seed++) for (const [entry, na] of [['$entry', 2], ['invoke.d0', 2], ['invoke.d1', 3], ['invoke.d2', 4], ['invoke.d3', 5]]) for (const base of [0, 1, 40, 4000]) {
    const args = Array.from({ length: na }, (_, i) => base + i * 8); const a = run('aot', seed, entry, args), b = run('ir', seed, entry, args); n++;
    if (a !== b) { bad++; first ||= { seed, entry, a: a.slice(0, 200), b: b.slice(0, 200) }; } else calls += JSON.parse(a)[1].length; }
  return { cases: n, mismatches: bad, tracedCalls: calls, first, sharedMemory: SHARED, irBytes: irBytes.length, wasmBytes: 964 }; }
function time(kind, reps) { const s = performance.now(); for (let r = 0; r < reps; r++) run(kind, r % 7, '$entry', [0, 8]); return (performance.now() - s) / reps; }
async function handle(u) {
  if (u.pathname.endsWith('/ping')) return { ok: 1 };
  if (u.pathname.endsWith('/diff')) return diff();
  const reps = +(u.searchParams.get('reps') || 200); const s0 = time('aot', 5), s1 = time('ir', 5); // warm
  const aot = time('aot', reps), ir = time('ir', reps);
  return { reps, aot_ms_per_call_incl_instantiate_and_stubs: aot, ir_ms_per_call_incl_instantiate_and_stubs: ir, ratio: ir / aot };
}
export class BenchDO { constructor(s) { this.s = s; } async fetch(req) { return new Response(JSON.stringify(await handle(new URL(req.url)))); } }
export default { async fetch(req, env) { const u = new URL(req.url);
  if (u.pathname.startsWith('/do')) return env.DO.get(env.DO.idFromName('a')).fetch(req);
  return new Response(JSON.stringify(await handle(u))); } };

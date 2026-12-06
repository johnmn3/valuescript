import aot from './aot.wasm'; import reg from './reg.wasm'; import clo from './clo.wasm';
import { setup, N_SUM } from './setup.mjs';
const T0 = Date.now();
let B = null;
async function init() { if (!B) { const inst = {}; for (const [k, m] of [['aot', aot], ['reg', reg], ['clo', clo]]) inst[k] = await WebAssembly.instantiate(m); B = setup(inst); } }
function run(u) {
  const k = u.searchParams.get('k'), t = u.searchParams.get('t'), reps = +(u.searchParams.get('reps') || 1);
  let v = 0; const s = performance.now();
  for (let r = 0; r < reps; r++) v = t === 'fib' ? B[k].fib(30) : B[k].sum(N_SUM);
  return { k, t, reps, v, inner_ms: performance.now() - s };
}
export class BenchDO { constructor(state) { this.state = state; }
  async fetch(req) { await init(); const u = new URL(req.url); return new Response(JSON.stringify(u.pathname.endsWith('/ping') ? { ok: 1 } : run(u))); } }
export default { async fetch(req, env) {
  const u = new URL(req.url);
  if (u.pathname.startsWith('/do')) return env.DO.get(env.DO.idFromName('a')).fetch(req);
  await init();
  if (u.pathname === '/ping') return new Response('{"ok":1}');
  return new Response(JSON.stringify(run(u)));
} };

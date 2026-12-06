import bundled from './t.wasm';
import raw from './t.bin';
async function probe(name, fn) {
  const t0 = performance.now();
  try { const v = await fn(); return {name, ok: true, v: String(v), ms: performance.now() - t0}; }
  catch (e) { return {name, ok: false, err: String(e && e.message || e)}; }
}
const top = [];
try { top.push('top-level new Module: ' + new WebAssembly.Instance(new WebAssembly.Module(new Uint8Array(raw))).exports.f()); } catch (e) { top.push('top-level new Module: ' + e.message); }
try { top.push('top-level new Function: ' + new Function('return 1')()); } catch (e) { top.push('top-level new Function: ' + e.message); }
export class ProbeDO {
  constructor(state, env) {}
  async fetch(req) {
    const r = [];
    try { r.push('DO new Module: ' + new WebAssembly.Instance(new WebAssembly.Module(new Uint8Array(raw))).exports.f()); } catch (e) { r.push('DO new Module: ' + e.message); }
    try { r.push('DO instantiate bundled: ' + (await WebAssembly.instantiate(bundled)).exports.f()); } catch (e) { r.push('DO bundled: ' + e.message); }
    return new Response(JSON.stringify(r));
  }
}
export default {
  async fetch(req, env) {
    this.env = env;
    const url = new URL(req.url);
    if (url.pathname === '/top') return new Response(JSON.stringify(top));
    if (url.pathname === '/do') { const id = this.env.DO.idFromName('a'); return this.env.DO.get(id).fetch(req); }
    const bytes = new Uint8Array(raw);
    const out = [];
    out.push(await probe('instantiate(bundled Module)', async () => (await WebAssembly.instantiate(bundled)).exports.f()));
    out.push(await probe('new WebAssembly.Module(runtime bytes)', () => new WebAssembly.Instance(new WebAssembly.Module(bytes)).exports.f()));
    out.push(await probe('WebAssembly.compile(runtime bytes)', async () => new WebAssembly.Instance(await WebAssembly.compile(bytes)).exports.f()));
    out.push(await probe('WebAssembly.instantiate(runtime bytes)', async () => (await WebAssembly.instantiate(bytes)).instance.exports.f()));
    out.push(await probe('WebAssembly.validate(runtime bytes)', () => WebAssembly.validate(bytes)));
    out.push(await probe('new Function', () => new Function('return 6*7')()));
    out.push(await probe('eval', () => eval('6*7')));
    return new Response(JSON.stringify(out, null, 1));
  }
};

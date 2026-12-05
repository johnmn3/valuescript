// worker.mjs — the Cloudflare Worker host of the vs.host bridge (L18 C8). `export default { fetch }`: a request becomes
// an `http` event for ONE live instance of the program (created on the isolate's first request and kept; one that traps
// is replaced on the next request — wasi.mjs `Live`), and the program's `respond` op becomes the Response. The wasm module
// is the bundle's own import (a Worker compiles no wasm bytes at run time); `vs/scripts/build-cf-worker` writes it beside
// this file. Nothing is decided here (wasi.mjs): a bundle with a Durable Object is ONE program that answers as the Worker
// (`VS_HOST` cloudflare-worker, deciding which object serves a request, forwarding with `host/do-fetch`) and as the object.
import program from './program.wasm';
import { Program, Live, bindOps, bindingOps, commonOps, envOf } from './wasi.mjs';
export { ProgramDO } from './do.mjs';       // the Durable Object class a bundle's wrangler.toml binds, when it binds one

const live = new Live((env, own) => {
  const p = new Program(program, {
    env: envOf(env, { VS_HOST: 'cloudflare-worker', VS_HOST_OPS: 'http,fetch,timer,kv,do,binding,analytics' }),
  });
  p.ops = bindOps(p, { ...own, ...commonOps, ...bindingOps(env || {}, null) });
  return p;
});

export default { fetch: (request, env, ctx) => live.fetch(request, env, ctx) };   // ctx: the turn's waitUntil (wasi.mjs THE TURN'S LIFE)

// miniflare_serve.mjs — serves a build-cf-worker bundle under Miniflare, which gives it what bare workerd cannot: a
// local D1 database (miniflare's SQLite-backed D1 shim). Test tooling for d1_test.py (GAPS H3), nothing else.
//   node miniflare_serve.mjs <miniflare-index.js> <bundle-dir> <port> <state-dir>
// Binds DB (D1), PROGRAM_DO (the bundle's ProgramDO, SQLite-backed) and VS_HOST_DEBUG=1, with the compatibility date
// and flags hostlib.capnp gives bare workerd. Prints READY once serving; exits when its stdin closes.
import { mkdirSync, readFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const [mfIndex, dirArg, port, stateArg] = process.argv.slice(2);
const dir = resolve(dirArg), state = resolve(stateArg);
// Miniflare caches the request.cf object under ./.wrangler/cache: in the state directory, never the caller's tree
mkdirSync(state, { recursive: true });
process.chdir(state);
const M = await import(pathToFileURL(mfIndex).href);
// Miniflare 5 (wrangler 4.152.0's) takes `workers: [{config …}]`; it converts the v4 single-Worker options below itself
const v4 = (o) => typeof M.convertV4MiniflareOptions === 'function' ? M.convertV4MiniflareOptions(o) : o;
const mod = (name, type) => ({ type, path: join(dir, name), contents: readFileSync(join(dir, name)) });
const mf = new M.Miniflare(v4({
  host: '127.0.0.1',
  port: Number(port),
  modules: [mod('worker.mjs', 'ESModule'), mod('wasi.mjs', 'ESModule'), mod('do.mjs', 'ESModule'),
            mod('program.wasm', 'CompiledWasm')],
  modulesRoot: dir,
  compatibilityDate: '2026-10-01',
  compatibilityFlags: ['no_handle_cross_request_promise_resolution'],
  d1Databases: ['DB'],
  d1Persist: join(state, 'd1'),
  durableObjects: { PROGRAM_DO: { className: 'ProgramDO', useSQLite: true } },
  durableObjectsPersist: join(state, 'do'),
  bindings: { VS_HOST_DEBUG: '1' },
}));
await mf.ready;
console.log('READY');
process.stdin.on('end', async () => { await mf.dispose(); process.exit(0); });
process.stdin.resume();

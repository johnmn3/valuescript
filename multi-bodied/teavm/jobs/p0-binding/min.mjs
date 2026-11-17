// P0 MINIATURE — the harness's core sections at 5-second scale:
// one shared Memory, kernel instantiated on the MAIN thread, one
// TeaVM body (role "time": main returns promptly) driven on the
// MAIN thread. Proves: memory, kernel step-call, region bind,
// body load, main-thread main() completion — or names the locus
// where one of them refuses.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';
import { bindRegion } from './eve-region-imports.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const require = createRequire(import.meta.url);
require(path.join(here, 'img', 'wasm-gc-runtime.js'));

const work = path.join(here, 'work-min');
fs.rmSync(work, { recursive: true, force: true });
fs.mkdirSync(work, { recursive: true });
process.chdir(work);

const pages = 24576;
const memory = new WebAssembly.Memory({ initial: pages, maximum: pages, shared: true });
const kmod = await WebAssembly.compile(fs.readFileSync(path.join(here, 'img', 'kernel.wasm')));
const kinst = await WebAssembly.instantiate(kmod, { env: { memory } });
if (kinst.exports.alloc_set_current_thread_id) kinst.exports.alloc_set_current_thread_id(1);
const block = kinst.exports.alloc_block(8);
console.log('MINI kernel alloc_block', block);
new Uint8Array(memory.buffer, 0, 4096 + 120 * 128).fill(0);
new DataView(memory.buffer).setInt32(0, 0x32564545, true);
console.log('MINI kernel stepped: alloc_block returned on the main thread');

let waits = 0;
const bodyText = '{:dir "mb" :body :a :peer :b :role "time" :tag 7}';
const region = bindRegion(memory.buffer, work, memory, bodyText);
const origWait = region.tbl.i32Wait;
region.tbl.i32Wait = (...a) => { waits++; return origWait(...a); };
const teavm = await globalThis.TeaVM.wasmGC.load(path.join(here, 'img', 'classes.wasm'), {
  installImports(importObj) { region.install(importObj); },
});
console.log('MINI body loaded on main thread');
const t = Date.now();
await teavm.exports.main([]);
console.log('MINI body main returned in', Date.now() - t, 'ms; eve.region i32_wait calls:', waits);
console.log('MINI DONE');

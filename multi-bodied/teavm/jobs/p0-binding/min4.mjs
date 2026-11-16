// P0 DISCRIMINATOR 3 — the serve role alone on the main thread.
// One load only (no second body): kernel + serve body, pump
// heartbeat in a SAB read by the watchdog observer. Question:
// after READY, does control ever return to the pump while the
// serve body waits for requests nobody can post?
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';
import { Worker } from 'node:worker_threads';
import { bindRegion } from './eve-region-imports.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const require = createRequire(import.meta.url);
require(path.join(here, 'img', 'wasm-gc-runtime.js'));
const say = (s) => fs.writeSync(2, s + '\n');

const hb = new SharedArrayBuffer(8);
const hbI = new Int32Array(hb);
const wdLog = path.join(here, 'watchdog-min4.log');
fs.rmSync(wdLog, { force: true });
const wd = new Worker(new URL('./watchdog.mjs', import.meta.url), {
  workerData: { sab: hb, log: wdLog, maxMs: 300000 },
});

const work = path.join(here, 'work-min4');
fs.rmSync(work, { recursive: true, force: true });
fs.mkdirSync(work, { recursive: true });
process.chdir(work);

const pages = 24576;
const memory = new WebAssembly.Memory({ initial: pages, maximum: pages, shared: true });
const kmod = await WebAssembly.compile(fs.readFileSync(path.join(here, 'img', 'kernel.wasm')));
const kinst = await WebAssembly.instantiate(kmod, { env: { memory } });
if (kinst.exports.alloc_set_current_thread_id) kinst.exports.alloc_set_current_thread_id(1);
const block = kinst.exports.alloc_block(8);
new Uint8Array(memory.buffer, 0, 4096 + 120 * 128).fill(0);
new DataView(memory.buffer).setInt32(0, 0x32564545, true);
say('MIN4 kernel alloc_block ' + block);
Atomics.store(hbI, 1, 1);

const bodyText = '{:dir "mb" :body :a :peer :b :role "serve" :tag 7}';
const region = bindRegion(memory.buffer, work, memory, bodyText);
const teavm = await globalThis.TeaVM.wasmGC.load(path.join(here, 'img', 'classes.wasm'), {
  installImports(importObj) { region.install(importObj); },
});
say('MIN4 serve body loaded; heartbeat ticks once, then main is invoked');
Atomics.add(hbI, 0, 1);
Atomics.store(hbI, 1, 3); // phase 3 = inside serve main
const t = Date.now();
const p = teavm.exports.main([]);
Atomics.store(hbI, 1, 4); // reached only if main returns/unwinds
Atomics.add(hbI, 0, 1);
say('MIN4 serve main call returned to the pump after ' + (Date.now() - t) + ' ms');
let settled = false;
p.then(() => { settled = true; }, () => { settled = true; });
// Pump attempt: tick for 20 s of wall time.
const deadline = Date.now() + 20000;
while (Date.now() < deadline) {
  Atomics.add(hbI, 0, 1);
  await new Promise((r) => setTimeout(r, 50));
}
say('MIN4 pump ticked for 20 s; serve settled=' + settled);
say('MIN4 DONE');
await wd.terminate();
process.exit(0);

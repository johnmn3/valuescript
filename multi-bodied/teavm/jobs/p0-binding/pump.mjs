// P0 — the one-pump proof, main-thread arm.
// Both bodies on ONE shared Memory beside the VS kernel, on the
// MAIN thread, driven by this host's pump (the only loop here).
//
// Phase 1: two role-"time" bodies sequentially — instantiation +
//   stepwise drive + joiner claim-wait count.
// Phase 2: the Phase-0 exchange shape (serve :a, call :b) on the
//   main thread. The pump starts the serve body, then attempts to
//   run its turns; the watchdog log (watchdog.mjs) measures from
//   outside whether the pump keeps turning.
//
// A missing BINDING-MINI DONE is failure, never exit 0.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';
import { Worker } from 'node:worker_threads';
import { bindRegion } from './eve-region-imports.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const require = createRequire(import.meta.url);
require(path.join(here, 'img', 'wasm-gc-runtime.js'));
const log = (s) => { fs.writeSync(1, s + '\n'); };

const hb = new SharedArrayBuffer(8);
const hbI = new Int32Array(hb);
const wdLog = path.join(here, 'watchdog.log');
fs.rmSync(wdLog, { force: true });
const wd = new Worker(new URL('./watchdog.mjs', import.meta.url), {
  workerData: { sab: hb, log: wdLog, maxMs: 900000 },
});
const setPhase = (n) => Atomics.store(hbI, 1, n);
const tick = () => Atomics.add(hbI, 0, 1);

async function freshMemory() {
  const pages = 24576;
  const memory = new WebAssembly.Memory({ initial: pages, maximum: pages, shared: true });
  const kmod = await WebAssembly.compile(fs.readFileSync(path.join(here, 'img', 'kernel.wasm')));
  const kinst = await WebAssembly.instantiate(kmod, { env: { memory } });
  if (kinst.exports.alloc_set_current_thread_id) kinst.exports.alloc_set_current_thread_id(1);
  const block = kinst.exports.alloc_block(8);
  new Uint8Array(memory.buffer, 0, 4096 + 120 * 128).fill(0);
  new DataView(memory.buffer).setInt32(0, 0x32564545, true);
  return { memory, block };
}

async function loadBody(memory, work, bodyText) {
  const region = bindRegion(memory.buffer, work, memory, bodyText);
  const counter = { waits: 0 };
  const origWait = region.tbl.i32Wait;
  region.tbl.i32Wait = (...a) => { counter.waits++; return origWait(...a); };
  const teavm = await globalThis.TeaVM.wasmGC.load(path.join(here, 'img', 'classes.wasm'), {
    installImports(importObj) { region.install(importObj); },
  });
  return { teavm, counter };
}

const edn = (role, me, peer) =>
  '{:dir "mb" :body ' + me + ' :peer ' + peer + ' :role "' + role + '" :tag ' +
  (me === ':a' ? '7' : '42') + '}';

// ---------------- Phase 1: two returning bodies, one pump ----------------
setPhase(1);
{
  const work = path.join(here, 'work-p1');
  fs.rmSync(work, { recursive: true, force: true });
  fs.mkdirSync(work, { recursive: true });
  process.chdir(work);
  const { memory, block } = await freshMemory();
  log('P1 kernel alloc_block ' + block);
  tick();
  const a = await loadBody(memory, work, edn('time', ':a', ':b'));
  await a.teavm.exports.main([]);
  tick();
  log('P1 body :a (creator, role time) main returned; i32_wait calls=' + a.counter.waits);
  const b = await loadBody(memory, work, edn('time', ':b', ':a'));
  await b.teavm.exports.main([]);
  tick();
  log('P1 body :b (joiner, role time) main returned; i32_wait calls=' + b.counter.waits);
  log('P1 CLAIM-WAIT creator=' + a.counter.waits + ' joiner=' + b.counter.waits);
}

// ---------------- Phase 2: the exchange on the main thread ----------------
setPhase(2);
{
  const work = path.join(here, 'work-p2');
  fs.rmSync(work, { recursive: true, force: true });
  fs.mkdirSync(work, { recursive: true });
  process.chdir(work);
  const { memory, block } = await freshMemory();
  log('P2 kernel alloc_block ' + block);
  const serve = await loadBody(memory, work, edn('serve', ':a', ':b'));
  log('P2 serve body loaded; invoking main on the main thread (not awaited)');
  tick();
  const hbBefore = Atomics.load(hbI, 0);
  log('P2 heartbeat before serve main: ' + hbBefore);
  setPhase(3); // phase 3 = inside serve main invocation
  const t = Date.now();
  const p = serve.teavm.exports.main([]);
  // If main yields/returns, control reaches here and the pump turns.
  setPhase(4); // phase 4 = serve main returned/unwound to the pump
  log('P2 serve main call returned to pump after ' + (Date.now() - t) + ' ms');
  let settled = false;
  p.then(() => { settled = true; }, (e) => { settled = true; log('P2 serve main rejected: ' + e); });
  const call = await loadBody(memory, work, edn('call', ':b', ':a'));
  log('P2 call body loaded; invoking main');
  const q = call.teavm.exports.main([]);
  q.catch((e) => log('P2 call main rejected: ' + e));
  // Pump turns: interleave ticks with event-loop yields for 30 s.
  const deadline = Date.now() + 30000;
  while (Date.now() < deadline) {
    tick();
    await new Promise((r) => setTimeout(r, 50));
  }
  log('P2 pump turns executed after serve start: heartbeat=' + Atomics.load(hbI, 0));
  log('P2 serve settled=' + settled + ' serve i32_wait calls=' + serve.counter.waits +
      ' call i32_wait calls=' + call.counter.waits);
}
setPhase(9);
log('BINDING-MINI DONE');
await wd.terminate();
process.exit(0);

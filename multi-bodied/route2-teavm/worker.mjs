import { workerData, parentPort } from 'node:worker_threads';
import { createRequire } from 'node:module';
import { bindRegion } from './eve-region-imports.mjs';
import { bindProcess } from './eve-process-imports.mjs';
import { lateHost } from '../teavm/late/host/late-host.mjs';

const require = createRequire(import.meta.url);
require(workerData.runtime);
const region = bindRegion(workerData.memory.buffer, workerData.snap, workerData.memory, workerData.bodyText);
const proc = bindProcess();
// C2 3a: in-image defineClass emits late Wasm GC modules; the host links them (lazy: costs nothing until the first eval)
const late = lateHost(workerData.wasm, { dump: process.env.LATE_DUMP, memEvery: Number(process.env.LATE_MEM_EVERY || 0) });
const teavm = await globalThis.TeaVM.wasmGC.load(workerData.wasm, {
  installImports(importObj) { region.install(importObj); proc.install(importObj); late.install(importObj); },
});
late.attach(teavm);
const lines = [];
const orig = console.log;
console.log = (...xs) => { const s = xs.join(' '); lines.push(s); parentPort.postMessage({ kind: 'out', text: s }); };
try {
  await teavm.exports.main(workerData.args);
} catch (e) {
  parentPort.postMessage({ kind: 'out', text: 'FAIL ' + (e && e.stack ? e.stack : e) });
  process.exit(1);
}
console.log = orig;

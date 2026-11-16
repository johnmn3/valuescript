// Phase 2 one-pump harness: the PEER body in its own Worker (the
// process-shaped side of the topology). worker.mjs's exact shape plus
// host-side claim-wait counting on the eve.region import group: the
// i32_wait counter is the W3/claim-wait measurement (TOPOLOGY S2 4.2);
// Lane B measured it 0 on every body, and this harness re-measures it
// on both sides of the one-thread topology.
import { workerData, parentPort } from 'node:worker_threads';
import { createRequire } from 'node:module';
import { bindRegion } from './eve-region-imports.mjs';
import { bindProcess } from './eve-process-imports.mjs';

const require = createRequire(import.meta.url);
require(workerData.runtime);
const region = bindRegion(workerData.memory.buffer, workerData.snap, workerData.memory, workerData.bodyText);
const proc = bindProcess();
let claimWait = 0;
const teavm = await globalThis.TeaVM.wasmGC.load(workerData.wasm, {
  installImports(importObj) {
    region.install(importObj);
    proc.install(importObj);
    const w = importObj['eve.region'].i32_wait;
    importObj['eve.region'].i32_wait = (off, exp, t) => { claimWait++; return w(off, exp, t); };
  },
});
const lines = [];
const orig = console.log;
console.log = (...xs) => { const s = xs.join(' '); lines.push(s); parentPort.postMessage({ kind: 'out', text: s }); };
try {
  await teavm.exports.main(workerData.args);
  console.log('PEER-CLAIM-WAIT ' + claimWait);
} catch (e) {
  parentPort.postMessage({ kind: 'out', text: 'FAIL ' + (e && e.stack ? e.stack : e) });
  process.exit(1);
}
console.log = orig;

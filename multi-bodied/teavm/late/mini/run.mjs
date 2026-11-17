import { createRequire } from 'node:module';
import { lateHost } from '../host/late-host.mjs';
const [wasm, runtime] = process.argv.slice(2);
const require = createRequire(import.meta.url);
require(runtime);
const late = lateHost(wasm, { dump: process.env.LATE_DUMP });
// pin23: the evefill mode's image imports eve.region / eve.journal / eve.process (eve's TeaVM adapters).
// Link them with the body's own producers (route2-teavm/worker.mjs: shared EEV2 region memory, bindRegion, bindProcess).
let eve = null;
if (process.argv.slice(4).includes('evefill')) {
  const fs = await import('node:fs');
  const { bindRegion } = await import('../../../route2-teavm/eve-region-imports.mjs');
  const { bindProcess } = await import('../../../route2-teavm/eve-process-imports.mjs');
  const snap = process.env.EVE_SNAP || '/tmp/mini-evefill';
  fs.rmSync(snap, { recursive: true, force: true });
  fs.mkdirSync(snap, { recursive: true });
  const memory = new WebAssembly.Memory({ initial: 2048, maximum: 2048, shared: true });
  new DataView(memory.buffer).setInt32(0, 0x32564545, true);
  eve = [bindRegion(memory.buffer, snap, memory, ''), bindProcess()];
}
const teavm = await globalThis.TeaVM.wasmGC.load(wasm, { installImports(o) { if (eve) { for (const b of eve) b.install(o); } late.install(o); } });
late.attach(teavm);
await teavm.exports.main(process.argv.slice(4));   // extra args: e.g. g25 measure 3 1 (G2.5 miniature roles)
console.log('HOST-STATS ' + JSON.stringify(late.stats));

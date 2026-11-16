// Wrapper host: like run-gc.js but polls v8 heap stats and writes heap
// snapshots when used_heap_size crosses staged thresholds (env SNAP_AT_MB).
const v8 = require("v8");
const path = require("path");
const outDir = process.argv[2];       // snapshot output dir
const wasm = process.argv[3];         // classes.wasm
const rest = process.argv.slice(4);   // workload args for main
require(path.join(path.dirname(path.resolve(wasm)), "wasm-gc-runtime.js"));
const thresholds = (process.env.SNAP_AT_MB || "20").split(",").map(x => parseFloat(x) * 1048576);
let ti = 0;
const timer = setInterval(() => {
  if (ti >= thresholds.length) return;
  const used = v8.getHeapStatistics().external_memory;
  if (used >= thresholds[ti]) {
    const f = path.join(outDir, `snap-at-${process.env.SNAP_AT_MB.split(",")[ti]}mb.heapsnapshot`);
    v8.writeHeapSnapshot(f);
    console.error(`SNAP wrote ${f} at used=${(used / 1048576).toFixed(1)}MB`);
    ti++;
  }
}, 1);
(async () => {
  const t0 = performance.now();
  const teavm = await TeaVM.wasmGC.load(path.resolve(wasm));
  const t1 = performance.now();
  await teavm.exports.main(rest);
  clearInterval(timer);
  console.error(`load ${(t1 - t0).toFixed(1)}ms main ${(performance.now() - t1).toFixed(1)}ms snaps=${ti}`);
})().catch(e => { console.error("FAIL", e); process.exit(1); });

// run-harness.js — the C0 instrument's Node runner for TeaVM modules.
// Copied next to classes.wasm by harness.py (build.sh already places
// wasm-gc-runtime.js there). Same loading contract as run/run-gc.js,
// plus M12 counts on stderr: GC event count / total GC pause (perf_hooks
// PerformanceObserver, no flags needed) and V8 heap-used delta.
// stderr lines:
//   load <ms> main <ms>
//   HARNESS-COUNTS gc_events=<n> gc_ms=<x.x> heap_used_delta=<bytes>
require("./wasm-gc-runtime.js");
const path = require("path");
const v8 = require("v8");
const { PerformanceObserver } = require("perf_hooks");
let gcEvents = 0, gcMs = 0;
try {
  const obs = new PerformanceObserver((list) => {
    for (const e of list.getEntries()) { gcEvents++; gcMs += e.duration; }
  });
  obs.observe({ entryTypes: ["gc"] });
} catch (e) { /* counts stay 0; harness records na on parse failure */ }
(async () => {
  const t0 = performance.now();
  const teavm = await TeaVM.wasmGC.load(path.resolve(process.argv[2]));
  const t1 = performance.now();
  const heapBefore = v8.getHeapStatistics().used_heap_size;
  await teavm.exports.main(process.argv.slice(3));
  const heapAfter = v8.getHeapStatistics().used_heap_size;
  console.error(`load ${(t1 - t0).toFixed(1)}ms main ${(performance.now() - t1).toFixed(1)}ms`);
  console.error(`HARNESS-COUNTS gc_events=${gcEvents} gc_ms=${gcMs.toFixed(1)} heap_used_delta=${heapAfter - heapBefore}`);
})().catch(e => { console.error("FAIL", e); process.exit(1); });

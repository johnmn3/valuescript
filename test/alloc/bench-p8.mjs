// vs/test/alloc/bench-p8.mjs — ALLOC-P8 bench-class15-global-spinlock-4w.
//
// Gap: class-15 reuse is one current page behind a single global spinlock
// (hsc_lock, a CAS spin on slab-header cell 584, guarding the current
// coalescing page on cell 452; program_runtime.vs:380-440). Benchmark: 1 vs 4
// workers x 5k allocations of 20,480 B blocks (past the 10,240 B bitmap-class
// ceiling -> class-15 path), driven through the same lock protocol the live
// alloc_sized uses. Metric: ns per allocation; ratio 4w/1w.
import { measureWorkers } from './common.mjs';

const K = 5000;
const r1 = await measureWorkers({ nw: 1, op: 'class15', iters: K, memPages: 4096 });
const r4 = await measureWorkers({ nw: 4, op: 'class15', iters: K, memPages: 4096 });
console.log(JSON.stringify({
  test: 'bench-p8-class15', iters: K, size: 20480, unit: 'ns/alloc',
  w1_ns: r1.medNs / K, w4_ns: r4.medNs / K,
  ratio_4w_1w: r4.medNs / r1.medNs,
}));

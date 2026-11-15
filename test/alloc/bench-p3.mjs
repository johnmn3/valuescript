// vs/test/alloc/bench-p3.mjs — ALLOC-P3 bench-per-block-atomics-unavoidable.
//
// Gap: thread identity never reaches the allocator — alloc_block's signature is
// [class_idx] (alloc.vs:928), no alloc_set_current_thread_id export exists — so
// the fast path cannot elide atomics. Benchmark: single worker x 500k class-4
// allocations, zero contention. Metric: ns per allocation (the "before" number
// for the zero-contention fast path; includes 3 atomic loads + 1 CAS + 1 atomic
// store per block that VSv1 did with plain ops).
import { measureWorkers } from './common.mjs';

const ITERS = 500000;
const r = await measureWorkers({ nw: 1, op: 'alloc', iters: ITERS, cls: 4 });
console.log(JSON.stringify({
  test: 'bench-p3-single', iters: ITERS, class: 4, unit: 'ns/alloc',
  ns_per_alloc: r.medNs / ITERS,
}));

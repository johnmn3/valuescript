// vs/test/alloc/bench-p1.mjs — ALLOC-P1 bench-bitmap-cas-convoy-4w.
//
// Gap: bitmap CAS convoy — every block claim runs bitmap_alloc (alloc.vs:596-660):
// atomic-load the NEXT_FIT cursor, scan words, claim one bit with atomic-rmw-cas,
// atomic-store the cursor — all threads starting at the same cursor on the same
// shared current page. Benchmark: N workers (1, 2, 4) x 200k class-4 allocations
// via the live alloc_block path, start barrier, no frees. Metric: per-worker ns
// per allocation; ratio t(4w)/t(1w).
import { measureWorkers } from './common.mjs';

const ITERS = 200000;
const r1 = await measureWorkers({ nw: 1, op: 'alloc', iters: ITERS, cls: 4 });
const r2 = await measureWorkers({ nw: 2, op: 'alloc', iters: ITERS, cls: 4 });
const r4 = await measureWorkers({ nw: 4, op: 'alloc', iters: ITERS, cls: 4 });
console.log(JSON.stringify({
  test: 'bench-p1-convoy', iters: ITERS, class: 4, unit: 'ns/alloc',
  w1_ns: r1.medNs / ITERS, w2_ns: r2.medNs / ITERS, w4_ns: r4.medNs / ITERS,
  ratio_2w_1w: r2.medNs / r1.medNs, ratio_4w_1w: r4.medNs / r1.medNs,
}));

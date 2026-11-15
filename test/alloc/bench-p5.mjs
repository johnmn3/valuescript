// vs/test/alloc/bench-p5.mjs — ALLOC-P5 bench-owner-never-consulted-on-free.
//
// Gap: read_page_owner is dead (zero callers) — the free path never consults
// the page owner, so every free pays an atomic RMW (bitmap_free_in_page,
// alloc.vs:1086-1088: atomic-rmw-and on the bitmap word plus an atomic cursor
// store) even where the owner could clear a bit with a plain store.
// Benchmark: 1 vs 4 workers x 200k free_block_off calls on pre-allocated
// blocks spread across shared (owner-0) pages. Metric: ns per free;
// ratio 4w/1w.
import { measureWorkers } from './common.mjs';

const ITERS = 200000;
const r1 = await measureWorkers({ nw: 1, op: 'freepre', iters: ITERS, cls: 4 });
const r4 = await measureWorkers({ nw: 4, op: 'freepre', iters: ITERS, cls: 4 });
console.log(JSON.stringify({
  test: 'bench-p5-free', iters: ITERS, class: 4, unit: 'ns/free',
  w1_ns: r1.medNs / ITERS, w4_ns: r4.medNs / ITERS,
  ratio_4w_1w: r4.medNs / r1.medNs,
}));

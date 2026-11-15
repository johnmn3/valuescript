// vs/test/alloc/bench-p2.mjs — ALLOC-P2 bench-shared-cur-page-same-vs-distinct-class.
//
// Gap: one shared per-class current page for all threads (get_cur_page /
// set_cur_page, alloc.vs:359-370; slots at slab-header 64..127). Benchmark:
// 4 workers x 100k allocations each; variant A: all class 4 (same cur_page
// slot); variant B: classes 4,5,6,7 (distinct slots). Metric: per-worker
// ns/alloc; ratio A/B (today A collapses relative to B).
import { measureWorkers } from './common.mjs';

const ITERS = 100000;
const A = await measureWorkers({ nw: 4, op: 'alloc', iters: ITERS, cls: 4 });
const B = await measureWorkers({ nw: 4, op: 'alloc', iters: ITERS, cls: [4, 5, 6, 7] });
console.log(JSON.stringify({
  test: 'bench-p2-classes', iters: ITERS, unit: 'ns/alloc',
  same_class_ns: A.medNs / ITERS, distinct_class_ns: B.medNs / ITERS,
  ratio_same_distinct: A.medNs / B.medNs,
}));

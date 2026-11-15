// vs/test/alloc/bench-p4.mjs — ALLOC-P4 bench-page-claim-4w.
//
// Gap: alloc_page_for_thread is dead (zero callers), so page claims go through
// the shared alloc_block slow path instead of the owner-stamping API.
// Benchmark: 1 vs 4 workers, each claiming K=64 fresh pages via the (currently
// dead) alloc_page_for_thread(class, REGION_SIZE, tid) API directly. Metric:
// wall ns per page claim; ratio 4w/1w.
import { measureWorkers } from './common.mjs';

const K = 64;
const r1 = await measureWorkers({ nw: 1, op: 'pageclaim', iters: K, cls: 4 });
const r4 = await measureWorkers({ nw: 4, op: 'pageclaim', iters: K, cls: 4 });
console.log(JSON.stringify({
  test: 'bench-p4-pageclaim', claims_per_worker: K, unit: 'ns/page-claim',
  w1_ns: r1.medNs / K, w4_ns: r4.medNs / K,
  ratio_4w_1w: r4.medNs / r1.medNs,
}));

// vs/test/alloc/bench-p6.mjs — ALLOC-P6 bench-worker-churn-region-growth.
//
// Gap: release_page_ownership is dead (zero callers) — a worker that exits
// never releases its pages, so orphaned pages are never returned to the pool.
// Benchmark: 8 sequential worker lifecycles on ONE shared slab; each worker
// allocates 50k class-4 blocks then exits (no release possible today).
// Metric: REGION_CTR (slab-header cell 0) after each lifecycle — how many fresh
// 1 MB regions the allocator claims because it cannot reuse or adopt orphans.
import { openSlab, regionCtr, runWorkers } from './common.mjs';

const LIFECYCLES = 8, ITERS = 50000;
const mem = new WebAssembly.Memory({ initial: 1024, maximum: 32768, shared: true });
const slab = openSlab(mem);
const ctrs = [regionCtr(slab)];
for (let l = 0; l < LIFECYCLES; l++) {
  await runWorkers({ nw: 1, op: 'alloc', iters: ITERS, cls: 4, mem });
  ctrs.push(regionCtr(slab));
}
console.log(JSON.stringify({
  test: 'bench-p6-churn', lifecycles: LIFECYCLES, iters_per_lifecycle: ITERS,
  region_ctr: ctrs,
  deltas: ctrs.slice(1).map((c, i) => c - ctrs[i]),
  total_new_regions: ctrs[LIFECYCLES] - ctrs[0],
}));

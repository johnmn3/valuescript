// vs/test/alloc/worker-m2.mjs — ALLOC-M2 worker W1 (allocator id 2).
//
// Per the plan of record (docs/test-plans/allocator-test-plan.md
// §ALLOC-M2, test 2 `adopt-before-claim-on-churn`): W1 allocates via the
// LIVE PATH (alloc_block) until it owns pages, then exits through the
// worker-exit hook (alloc_release_thread_pages), which orphans its
// directory-registered pages for adoption by the next thread.
//
// (An earlier version of this fixture claimed pages through the raw
// owner-page API instead. That API's contract is ALLOC-M2 test 1,
// exercised in the main instance by test-m2-orphan.mjs; pages claimed
// through it are the host's own bookkeeping and are not the exit
// hook's to release — the hook releases the pages the allocator's own
// lifecycle registered. Corrected 2026-10-16, fix wave D.)
import { workerData, parentPort } from 'node:worker_threads';
import { openSlab } from './common.mjs';

const { mem } = workerData;
const slab = openSlab(mem);
const ex = slab.ex;

ex.alloc_set_current_thread_id(2); // this worker's allocator id
let allocd = 0;
// 3000 class-4 blocks span several graduated pages (a 64 KB page holds
// ~900 class-4 blocks), so W1 owns >= 2 pages when it exits.
for (let i = 0; i < 3000; i++) {
  if (ex.alloc_block(4) <= 0) break;
  allocd++;
}
const released = ex.alloc_release_thread_pages();
parentPort.postMessage({ ok: true, allocd, released });

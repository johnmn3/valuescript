// vs/test/alloc/worker-c1.mjs — ALLOC-C1 concurrency variant.
// Worker A (role 'alloc') claims a page as owner 2 and fills it with blocks;
// worker B (role 'free') frees them "as a foreign thread" via free_block_off.
// Barrier-synced so the interleaving is deterministic, not timing luck.
import { workerData, parentPort } from 'node:worker_threads';
import { openSlab } from './common.mjs';

const { mem, sab, blocks, role, n } = workerData;
const slab = openSlab(mem);
const ex = slab.ex;
const bar = new Int32Array(sab);
const blk = new Int32Array(blocks);

if (role === 'alloc') {
  const page = ex.alloc_page_for_thread(4, 1048576, 2);
  for (let i = 0; i < n; i++) blk[i] = ex.bitmap_alloc_in_page(page);
  Atomics.store(bar, 2, page);
  Atomics.add(bar, 0, 1);
  while (Atomics.load(bar, 1) === 0) Atomics.wait(bar, 1, 0);
  while (Atomics.load(bar, 3) === 0) Atomics.wait(bar, 3, 0);
  parentPort.postMessage({ page });
} else {
  Atomics.add(bar, 0, 1);
  while (Atomics.load(bar, 1) === 0) Atomics.wait(bar, 1, 0);
  const page = Atomics.load(bar, 2);
  for (let i = 0; i < n; i++) ex.free_block_off(blk[i]);
  Atomics.store(bar, 3, 1);
  Atomics.notify(bar, 3, 1);
  parentPort.postMessage({ ok: true, page });
}

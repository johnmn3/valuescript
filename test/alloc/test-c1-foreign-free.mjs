// vs/test/alloc/test-c1-foreign-free.mjs — ALLOC-C1 foreign-free-queued-not-bitmap-cleared.
//
// Gap: cross-thread frees have nowhere to go; ownership is never assigned.
// VSv1: free(addr) with page.owner !== this.threadId pushes the offset onto the
// page's return queue with one atomic add; the bitmap is untouched
// (1b37d45e:src/vs/eve/thread_alloc.js:311-345).
// VSv2 today: free_block_off (alloc.vs:1662-1672) never reads the page owner —
// it goes straight to bitmap_free_in_page, which clears the bit with an atomic
// RMW. The return-queue cursor does not move. THIS TEST FAILS TODAY.
import { Worker } from 'node:worker_threads';
import { openSlab, check, finish, rqOf, readOwner, bitmapBitSet } from './common.mjs';

// ---- single-threaded: free "as a foreign thread" ----
{
  const slab = openSlab();
  const ex = slab.ex;
  const page = ex.alloc_page_for_thread(4, 1048576, 2);
  check('setup: page owner stamped 2', readOwner(slab, page) === 2, `owner=${readOwner(slab, page)}`);
  const blk = ex.bitmap_alloc_in_page(page);
  check('setup: block claimed on the owned page', blk > 0, `blk=${blk}`);
  const rq = rqOf(slab, page);
  const w0 = ex.rq_read_write(rq);
  check('setup: block bit set before free', bitmapBitSet(slab, page, blk) === 1);
  ex.free_block_off(blk); // owner 1 freeing owner-2's block: must queue, not clear
  const w1 = ex.rq_read_write(rq);
  const bit = bitmapBitSet(slab, page, blk);
  check('C1: foreign free queued on the page return queue (w1 == w0+1)', w1 === w0 + 1,
    `write cursor w0=${w0} w1=${w1} (unmoved: free went to the bitmap, not the queue)`);
  check('C1: bitmap bit untouched until the owner drains the queue', bit === 1,
    `bit=${bit} (cleared immediately: no queueing happened)`);
}

// ---- concurrency variant: worker A allocates, worker B frees, barrier-synced ----
{
  const N = 1000;
  const mem = new WebAssembly.Memory({ initial: 256, maximum: 32768, shared: true });
  const sab = new SharedArrayBuffer(16);
  const bar = new Int32Array(sab);
  const blocks = new SharedArrayBuffer(N * 4);
  const run = (role) => new Promise((res, rej) => {
    const w = new Worker(new URL('./worker-c1.mjs', import.meta.url),
      { workerData: { mem, sab, blocks, role, n: N } });
    w.on('message', (m) => { w.terminate(); res(m); });
    w.on('error', rej);
  });
  const both = Promise.all([run('alloc'), run('free')]);
  while (Atomics.load(bar, 0) < 2) await new Promise((r) => setTimeout(r, 5));
  Atomics.store(bar, 1, 1);
  Atomics.notify(bar, 1, 2);
  const [ra] = await both;
  const slab = openSlab(mem);
  const ex = slab.ex;
  const page = ra.page;
  const w = ex.rq_read_write(rqOf(slab, page));
  const blkArr = new Int32Array(blocks);
  let bitsSet = 0;
  for (let i = 0; i < N; i++) bitsSet += bitmapBitSet(slab, page, blkArr[i]);
  check('C1-mt: 1000 cross-thread frees queued (cursor advanced by 1000)', w === N,
    `write cursor=${w} (expected ${N})`);
  check('C1-mt: all bitmap bits still set (nothing reclaimed before drain)', bitsSet === N,
    `bits still set=${bitsSet}/${N}`);
}

finish('ALLOC-C1 foreign-free-queued-not-bitmap-cleared');

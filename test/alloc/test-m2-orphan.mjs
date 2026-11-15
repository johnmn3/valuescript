// vs/test/alloc/test-m2-orphan.mjs — ALLOC-M2 orphan adoption.
//
// - release-then-adopt-api: the owner-page API contract in isolation
//   (claim stamps the owner, release zeroes it, try_adopt_page CASes
//   0 -> new owner and refuses an owned page).
// - adopt-before-claim-on-churn: W1 allocates via the live path, then
//   exits through the worker-exit hook (alloc_release_thread_pages),
//   orphaning its pages; W2's live-path alloc must adopt one of those
//   orphans instead of claiming a fresh region (the
//   allocator test plan's ALLOC-M2).
import { Worker } from 'node:worker_threads';
import { openSlab, check, finish, readOwner, regionCtr, backingPage } from './common.mjs';

{ // M2a: API contract in isolation
  const slab = openSlab();
  const ex = slab.ex;
  const page = ex.alloc_page_for_thread(4, 1048576, 2);
  check('M2a-setup: owner==2 after claim', readOwner(slab, page) === 2);
  ex.release_page_ownership(page);
  check('M2a: release_page_ownership zeroes the owner', readOwner(slab, page) === 0,
    `owner=${readOwner(slab, page)}`);
  const ok = ex.try_adopt_page(page, 3);
  check('M2a: try_adopt_page CAS 0->3 succeeds', ok === 1 && readOwner(slab, page) === 3,
    `ok=${ok} owner=${readOwner(slab, page)}`);
  const ok2 = ex.try_adopt_page(page, 4);
  check('M2a: try_adopt_page on an owned page refuses (owner stays 3)', ok2 === 0 &&
    readOwner(slab, page) === 3, `ok=${ok2} owner=${readOwner(slab, page)}`);
}

{ // M2b: integration — release at exit, adopt before claiming
  const mem = new WebAssembly.Memory({ initial: 512, maximum: 32768, shared: true });
  const slab = openSlab(mem);
  const ex = slab.ex;
  // W1 (allocator id 2): allocate via the live path until it owns
  // pages, then exit — its exit hook releases them (see worker-m2.mjs).
  const w1 = new Worker(new URL('./worker-m2.mjs', import.meta.url), { workerData: { mem } });
  const w1msg = await new Promise((res, rej) => { w1.on('message', res); w1.on('error', rej); });
  await w1.terminate();
  check('M2b-setup: W1 exit hook released its pages', w1msg.ok && w1msg.released >= 2,
    `worker reported ${JSON.stringify(w1msg)}`);
  const ctr0 = regionCtr(slab);
  // W2 (allocator id 3): no owned pages, one live-path allocation.
  // (The main instance stands in for W2; set its allocator id explicitly.)
  ex.alloc_set_current_thread_id(3);
  const blk = ex.alloc_block(4);
  // Pages are graduated sub-pages inside a region; read the owner of
  // the sub-page actually backing the block, not the region base.
  const page2 = backingPage(slab, blk);
  const o = readOwner(slab, page2);
  const ctr1 = regionCtr(slab);
  check('M2b: W2 adopted an orphaned page (owner==3)', o === 3,
    `owner of the page backing W2's block=${o}`);
  check('M2b: no fresh region claimed (orphan reused instead)', ctr1 === ctr0,
    `REGION_CTR ${ctr0} -> ${ctr1} (fresh region claimed; orphans stranded)`);
}

finish('ALLOC-M2 orphan-adoption');

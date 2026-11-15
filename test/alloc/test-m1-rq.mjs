// vs/test/alloc/test-m1-rq.mjs — ALLOC-M1 return queue.
//
// Gap: the per-page return queue exists in the header layout but rq_push has
// zero callers and NO DRAIN ROUTINE exists anywhere in wasm.
// - rq-push-then-drain-contract: push works; the drain export is absent.
//   THIS TEST FAILS TODAY (at the missing drain).
// - rq-full-push-does-not-leak: a full queue rolls the cursor back and returns
//   0 (alloc.vs:1131-1136) with no fallback — a foreign free through this path
//   would vanish. THIS TEST FAILS TODAY.
import { openSlab, check, finish, rqOf, RQ2_INITIAL_ENTRIES } from './common.mjs';

{ // M1a: rq-push-then-drain-contract
  const slab = openSlab();
  const ex = slab.ex;
  const page = ex.alloc_page_for_thread(4, 1048576, 2);
  const rq = rqOf(slab, page);
  const r = ex.rq_push(rq, 123456);
  check('M1a-setup: rq_push succeeds', r === 1, `rq_push returned ${r}`);
  check('M1a-setup: pushed entry readable via rq_entry_at', ex.rq_entry_at(rq, 0) === 123456,
    `entry=${ex.rq_entry_at(rq, 0)}`);
  check('M1a: drain routine (rq_drain) is exported — pushed entries can be drained',
    'rq_drain' in ex, 'no rq_drain export: entries pushed are never drained');
}

{ // M1b: rq-full-push-does-not-leak
  const slab = openSlab();
  const ex = slab.ex;
  const page = ex.alloc_page_for_thread(4, 1048576, 2);
  const rq = rqOf(slab, page);
  let okc = 0;
  for (let i = 0; i < RQ2_INITIAL_ENTRIES; i++) okc += ex.rq_push(rq, 1000 + i);
  check('M1b-setup: queue filled to capacity', okc === RQ2_INITIAL_ENTRIES &&
    ex.rq_read_write(rq) === RQ2_INITIAL_ENTRIES,
    `pushed=${okc} cursor=${ex.rq_read_write(rq)}`);
  const r = ex.rq_push(rq, 999999); // one more: the foreign free that must not vanish
  check('M1b: full-queue push does not silently drop the free', r === 1,
    `rq_push returned ${r} (cursor rolled back, alloc.vs:1131-1136): the free is lost with no fallback`);
}

finish('ALLOC-M1 return-queue');

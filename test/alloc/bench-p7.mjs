// vs/test/alloc/bench-p7.mjs — ALLOC-P7 bench-in-page-alloc-equals-bitmap-alloc.
//
// Gap (NF-1): bitmap_alloc_in_page is literally (bitmap_alloc page)
// (alloc.vs:1052-1053) despite the "owner-only (no atomics)" contract in its
// own doc comment (alloc.vs:990-998) — the owner fast path is a lie; every claim
// pays CAS even on an owned page. Benchmark: single-threaded, K=500k
// alloc+free pairs via bitmap_alloc_in_page on an owned page vs on a shared
// (live-path) page, in interleaved rounds (cancels CPU warmup/order effects).
// Metric: ratio of the two ns/op figures — 1.0 today proves the comment false
// (identical code, identical cost; the disassembly is `local.get 0; call 15;
// end` — see static-checks.sh).
import { openSlab } from './common.mjs';

const N = 200000, ROUNDS = 5;
const slab = openSlab();
const ex = slab.ex;
ex.alloc_block(4); // live path claims region 0 -> shared page at 65536
const shared = 65536;
const owned = ex.alloc_page_for_thread(4, 1048576, 7);

function timeInPage(page) {
  const t0 = process.hrtime.bigint();
  for (let i = 0; i < N; i++) {
    const b = ex.bitmap_alloc_in_page(page);
    ex.bitmap_free_in_page(page, b);
  }
  return Number(process.hrtime.bigint() - t0) / N;
}
timeInPage(owned); timeInPage(shared); // warmup
const ownedTs = [], sharedTs = [];
for (let r = 0; r < ROUNDS; r++) { ownedTs.push(timeInPage(owned)); sharedTs.push(timeInPage(shared)); }
const med = (a) => [...a].sort((x, y) => x - y)[Math.floor(a.length / 2)];
const mO = med(ownedTs), mS = med(sharedTs);
console.log(JSON.stringify({
  test: 'bench-p7-inpage', iters: N, rounds: ROUNDS, unit: 'ns/op (alloc+free pair)',
  owned_ns: mO, shared_ns: mS,
  ratio_owned_shared: mO / mS,
}));

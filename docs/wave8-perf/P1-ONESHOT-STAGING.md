# P1 for the NEXT shared kernel pair: the one-shot literal and the assoc staging

Branch `perfc/p1-oneshot`, cut from `origin/perfc/kernel-u2-u3` @ 1b098545aac (the pair being built carries that tree's
Parts 1–3). Coordinator's ruling: these two parts join the next shared kernel pair, first in its change list. Nothing
here is built on its own. Times are US Eastern.

## Part 1, THE ONE-SHOT LITERAL. `program_runtime.vs` `rk_kvmapown` only (+ its guarded builder `pg_hm_build`; no `dvw_*`, no `il_*`)

**What it does.** A map literal of k pairs makes one call to `kernel/hm_build_entries` over its k key mints. Every node
is built whole and sealed once. Before, it was k persistent assocs from `{}`, and each intermediate root was
path-copied, sealed and then retired. A record's map is its literal, so records take the same path. The chain is kept
as `rk_kvmap_chain` and still builds:

- the empty literal;
- any literal past 256 pairs;
- any literal in which two key fingerprints (`kfp`) are equal. That covers a key written twice at run time
  (`{k1 1 k2 2}` with k1 = k2) and two keys whose 24-bit fingerprints collide.

**Byte for byte the chain's map.**

- **The tree.** `hm_build_entries` builds the `hm_assoc_off` chain's map node for node, with the same root SHA and
  `hm_check_canonical` = 0. That is hamt.vs THE ONE-PASS BUILD, pinned by
  `toolchain/wasm-threads/tests/kernel_direct_hm_build.py` `canonical` for 413 and 10,000 keys. A key given twice keeps its last
  value. PSCR promotion already relies on this (`pscr_promote_core`).
- **The order bytes** (`+325` bit 4, `+336` the count, `+337` three fingerprint bytes a key) are replayed as the
  chain's `aord_w` leaves them:
  - The one-shot only runs when the k fingerprints are all distinct, so it always has k distinct keys.
  - k ≤ 8: the chain adds a key to the order while the map holds fewer than 8, and `khm0` starts ordered at 0. So the
    replay orders all k.
  - k > 8: the 9th key makes the chain a hash map, so the replay stamps no order.
  - Whenever those conditions fail, the chain builds the literal.
- **The seals.** Still one seal per node at construction, so John's question (digest at construction or on first need)
  is untouched. No stored byte of any value changes.
- **canonical_form_test does not pin this.** It pins the reduce spellings' canonical form.

**Gate** (the hand gate 1(a), `bench/perfc/runs-2026-11-30/p1-oneshot-gate-{1,2}.txt`). The base is release-2-perf
@ d1d430745fdc via pair ae0d1731; rows are read by `count`; load 6.5–8.

| shape | literal | one assoc making the same map |
| --- | --- | --- |
| k=2 | 29.1k ns · 27.7 allocations | 17.6k · 13.3 |
| k=3 | 43.6k · 40.0 | 20.0k · 13.3 |
| k=8 | 139.5k · 101.8 | 31.9k · 15.3 |
| record | 50.9k · 42.3 | 25.3k / 19.9k · 16.3 |

**Bars, stated before the build:**

- alloc-map2: 15,900 ns / 27 allocations → about 9,500 ns, at most 14 allocations;
- record-new: 25,500 ns → about 12,500 ns, at most 17 allocations;
- an 8-key literal under 25 % of today's;
- every other prim row unchanged.

**Test:** `test/vs/oneshot_literal_test.vs`.

- It compares the root's SHA (`(rt-block-text (+ (rt-addr m) 32) 32)`), its order bytes, `=`, `hash` and the order of
  keys against the same map built by `assoc`, for k = 0, 1, 2, 3, 8, 9 and 20 and for mixed key kinds.
- It also covers a key written twice at run time, a pair of keywords whose fingerprints collide (found by search) and
  records (the SHA against the same record built by `assoc`).
- Allocation pin: 1,000 2-key literals claim fewer than 20,000 blocks (before: 28,004).
- On the base pair (before), only the allocation pin fails. There the literal *is* the chain, so every
  byte-identity row passes by construction, which shows the test reads what it claims.

**Part 1: ready (P1)** — the port gate result is below.

## Part 2, THE ASSOC STAGING. `hamt.vs` `hm_assoc_off`; `thread_word.vs` (one global, one function, both appended last)

**What it does.** Each `hm_assoc_off` used to claim three staging blocks and free them on return: a class-4 block
for the 64-B value slot, and two class-3 blocks for the 16-B key hash and the 4-B count-delta cookie. Now those
three are spans of `thw_hma_scratch`, one block per thread:

- the value slot at `@0` (EXTCID_CORE bytes);
- the hash at `@EXTCID_CORE`;
- the cookie at `@EXTCID_CORE+16`.

The block is sized from `EXTCID_CORE` (`size_to_class (EXTCID_CORE + 20)`). This serves every assoc, not only literals.

**Rule 12's four conditions, as they hold in the code:**

- (a) Its one name is the global `ThreadUnsafe_THW_HMA_SCRATCH` (thread_word.vs, after `ThreadUnsafe_THW_XXH_WS`),
  one per instance and so one per thread. Nothing stores or publishes the address.
- (b) It holds no value: a slot image that `hm_assoc` copies into the node it builds, 16 hash bytes and a 4-B cookie.
  No reader, slot or count names the block.
- (c) Every byte read is written first in the same call:
  - `write_extcid_local` writes the whole slot;
  - `xxh3_128` writes the 16 hash bytes;
  - `hm_assoc` stores the cookie (0) before it reads it (hamt.vs `hm_assoc`: `i32-store added_flag_off 0` first).
  - No call under `hm_assoc_off` runs another `hm_assoc_off` on the thread. A fault is caught and served outside
    `hm_assoc_off` (`pg_hm_assoc_off`); the whole call is then retried and every span rewritten.
- (d) It is claimed between `tally_quiet_begin` and `tally_quiet_end`, kept for the instance's life and freed by
  nothing. The tally, the epoch and the free lists never learn of it.

**The name.** The store is `ThreadUnsafe_THW_HMA_SCRATCH`, which carries the prefix. The accessor `thw_hma_scratch`
follows `thw_hm_scratch` / `thw_atom_scratch` / `thw_xxh_ws`.

**Measured before** (base pair ae0d1731, `bench/perfc/runs-2026-11-30/p1-assoc-class-allocs-base.txt`): 1,000
single-key assocs claim class 3 ×5,000, class 4 ×2,001, class 5 ×4,002, class 7 ×1,001 and class 8 ×1,000. In the
map-literal samples, `hm_assoc_off`'s own `alloc_block` / `free_block_off` were 2.5–2.8 % / 3.2–4.8 % of all samples.

**Bars:**

- class 3 at most 3,100 and class 4 at most 1,100 per 1,000 assocs;
- 13 → 10 claims per assoc, 9 with Part 3's xxh3 workspace (class 5 −1);
- map-assoc and vec-assoc lower by the staging's share of their samples. They are not separately measured: no stack
  table of map-assoc on this base yet.

**Test:** `test/vs/assoc_staging_scratch_test.vs`. It pins the class-3 and class-4 claims over 1,000 assocs, and the
answers of a 200-key assoc chain, a value replaced (the cookie reads 0) and mixed key kinds. On the base pair (before),
the allocation pin fails.

**Not in this part: the single-key mint.** `k7tokey` answers a key leaf that every caller frees. A scratch mint means
changing the free of every caller of the assoc row, and a long key (over 1,950 bytes) is interned by content, so it
can never be scratch. The one-shot literal also needs its k mints alive at once. So the mint is a unit of its own
(about 4.5 % of a literal's samples), and it is not written.

**Part 2: ready (P1).** The kernel build itself checks `hamt.vs` and `thread_word.vs`; the port gate covers
`program-runtime` only.

## The port gate

`scripts/dsl-port-gate program-runtime` on this tree: see the receipt `bench/perfc/runs-2026-11-30/p1-oneshot-portgate.txt`.

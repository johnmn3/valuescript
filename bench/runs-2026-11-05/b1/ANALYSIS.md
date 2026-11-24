# B1 — 1BRC instrumentation and analysis (2026-11-05, ValueScript agent 1)

Analysis only: no fix is proposed or chosen here. The fix options come next, from these numbers.

## What was measured

- **Program:** `vanilla_1brc.vs` (the 2026-10-25 vanilla program, copied here).
- **Data:** the first 500,000 lines of a 5M-row `bench/1brc/generate.js` file (6,851,605 B).
- **Pair:** compiled on main's pair, valuescript.wasm d96a5aa51e72963b with core d05c7d289148e479.
- **Run:** `wasmtime run -W threads=y -W shared-memory=y -W exceptions=y` with chunk-lines 250000. This is the serial leg; no mesh.

| run                               | wall      | maxrss       | output vs C reference |
| --------------------------------- | --------- | ------------ | --------------------- |
| serial 1                          | 55,883 ms | 1,284,168 KB | identical             |
| serial 2                          | 53,872 ms | 1,167,700 KB | identical             |
| serial 3                          | 52,808 ms | 1,167,692 KB | identical             |
| guest-profiled (1 ms)             | 71,278 ms | —            | identical             |
| C reference (`gcc -O3`, 1 worker) | 20 ms     | —            | —                     |

The vanilla program is about 2,650× slower than C. That is about 106 µs per row, and about 1.17 GB resident for a 6.8 MB input.

**Profile:** wasmtime's guest profiler, run on a copy whose `_start` returns instead of calling `proc_exit` (otherwise the profile is never written). It took 62,517 weighted samples.

**Names:** the profile's function numbers are _defined-function_ indices, so absolute index = profile index + 21 imports.

- This program links over the whole artifact: its 16,968 functions match the old valuescript.wasm signature for signature, and the program's own 88 functions follow them.
- The artifact names come from the o4c land's `valuescript.names`, shifted by its one inserted function at old index 1071.
- The kernel range (316–1338) is named by aligning its signature sequence against `kernel.wasm`'s 1,716 functions. Names are in the keystream rebuild's order: 925 aligned, 878 of them size-agreeing.
- The result is `vanilla-old-pair.names`. The tools in `tools/` read it as `all.names` in their working directory.

## Where the time goes — self time by family (`categories.txt`)

| family                                                      | self      |
| ----------------------------------------------------------- | --------- |
| THE TALLY (`tl_*`, `tally_*`)                               | **33.7%** |
| allocator: pages, bitmaps, free, region checks              | **20.3%** |
| SHA-256 block sealing / canonical hashing                   | **10.9%** |
| keystream (`eek_pool_fill`, `ks_on`, `ks_load*`, `ks_fill`) | **10.5%** |
| collections (vec/slot builders)                             | 5.2%      |
| **the program and vs.core together**                        | **4.6%**  |
| debug trace (`w7dbg_trace`, in the allocator path)          | 1.7%      |
| other (mostly allocator size helpers)                       | 13.1%     |

Memory management (tally + allocator + its helpers) is well over half the run. The program's own computation is under 5%.

## Why — the inclusive chains (`attr-named.txt`, `callers.txt`)

1. **Every lazy-seq cell is an atom, and realizing it is a sealed CAS.**
   - `(map parse-line lines)` and `partition-all` are lazy. `lazy-seq*` creates an atom (`rt-atom-new → katom`, 7.0% inclusive).
   - `lazy-force`/`lazy-cas!` realize it through `program/kcas` (**16.4% inclusive**). That path runs `slot_store_root → _slot_image → vec_seal_pending → seal_block → _seal_sha0`, which is SHA-256 over the stored value (`seal_block` **15.2%**, `sha_compress` 5.4% self). It also refills the keystream pool (`eek_pool_fill` via kcas, 4.2% self).
   - The cost of a lazy step is the cost of an eve atom write: canonical serialization, hash and keystream.
2. **Every scope close flushes the tally.**
   - `program/leg:r.sc` (38.7% inclusive) is the per-call scope close at `add-row`, `parse-line`, `lazy-force`, `lzhofix` and `char-subs`. It runs `tally_scope_close` (**38.1%**), then `tally_scope_toss` (27.8%).
   - That runs `tally_flush → tl_flush_run → tl_flush_round` (**14.8%**), plus `tl_close_to → alloc_domain_of_id → free_block_off` (about 7.7%).
   - The epoch-queued drop is flushed at every small scope exit, not amortized.
3. **The per-block allocator path is long.**
   - `free_block_off` (14.3% inclusive) and `alloc_block` (9.0%) go through page-header reads (`read_data_off`, `read_class_idx`, `page_of`, `region_in_foreign_run`), and each of those is a keystream load (`ks_load32 → ks_on`).
   - The disabled debug trace (`w7dbg_trace`) is still entered on every bitmap alloc and free (1.7%).
4. **The tally's own bookkeeping is word-level and uncached.**
   - `tl_cnt`, `tl_col`, `tl_word`, `tl_count_word`, `tl_desc` and `tl_page_of_desc` are each 1.5–2.4% self, about 13% together.
   - Each hold or drop re-derives a block's descriptor and count word from its page.

The 1.17 GB resident set is the same story from the memory side: values kept by scopes and the run (below) and sealed atom images, for a 6.8 MB input.

## The O4 memory question, located (`arm/`)

This is the store-loop, 1,000,000 `aset`s over one slot of a local `make-array`, on the o4c pair (7ef0932c706badf9; this program links over the core). It ran in 4,688 ms, guest-profiled, with names in `arm/sp-new-pair.names`.

- `rt-acc-set → pstore` takes **the counted tail every time**: `tally_store → tally_hold` (6.0%), then `tally_release(old, 1)` (8.5%). `tally_drop_ruled`, arm (C) of the o4c landing, never appears in a sample. So the acc's data block **is counted**, and the O4 handoff's premise ("the container is uncounted") is wrong for this shape (`arm/acc-set-subtree.txt`).
- `tally_release(old, 1)` keeps `old` first: `tl_keep_rel` with `bottom 1` goes to `tl_keep_run`, which is 4.8% of the run against 0.45% elsewhere (`arm/keep-rel.txt`).
  - tally.vs's own comment on RELEASE says bottom 1 is "the run's (… a var's replaced root, which a frame of any scope may still read) — and v lives until that scope's toss (the run's: never)".
  - **pstore releases every overwritten value into the run's scope, so every overwritten box lives until exit.** That is the measured ~52 B per store, and nqueen's growth.
- O4(C) changed only the uncounted branch, which this path never takes. That is why the old and new pairs gave byte-identical counts (`../o4c/FINDINGS.md`).

## Reproduce

- **Timings and profile:** `b1b.sh`, which is on the box at `/home/user/b1work`. Its inputs are logged in `compile.log`, `serial*.err` and `profile.err`.
- **Summaries:** `python3 tools/inc2.py prof.json`, `tools/cat.py prof.json` and `tools/callers.py prof.json <abs idx…>`, run with `all.names` in the working directory.
- **Subtree:** `tools/sub.py <prof.json> <names> <abs idx> <depth>`.
- **Store-loop:** `arm/run.sh`.

## Corrections (from the PLANS.md review, 2026-11-05 15:05 ET)

- **Page-header reads do not go through the keystream.** Kernel modules read `KS_ON_G` inline, and the keystream is off in this run: there are 0 samples in `ks_class` or any `aes_*` function. The allocator readers' cost is call overhead, not encryption.
- **The "keystream refill" under `kcas` is not encryption of the stored value.** It is the per-epoch EEK key draw (`eek_issue`/`eek_pool_fill`), which `program_runtime.vs:17681` says nothing in the slab consumes yet.
- **Frame 1091 is `tally_log_close`, not `alloc_domain_of_id`,** whose body calls nothing (`tally.vs:1674`).
  - The "tl_close_to → alloc_domain_of_id" line above should read "tl_close_to → tally_log_close".
  - The name band 1088–1117 is suspect until it is rebuilt from the profiled kernel (d96a5aa51e72963b). It may be off by one where the keystream-rebuild order differs.
- **The B1 runs were inliner-off** (`-C inlining` not passed; `scripts/vs-wasm-leg:313-334`). Call-overhead shares may shrink with the inliner on.

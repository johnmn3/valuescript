# 1BRC hot paths: correctness-preserving plans (scoping)

## Summary

The four problems, the plan for each, and the effect we can expect:

1. **Lazy carriers.** Each row's lazy step creates one sealed atom and performs two sealed CASes. `katom` plus `kcas` cost 23.4% of the profiled run; the "about 16%" figure is `kcas` alone. **Plan:** keep the atom, both swaps and the epoch advance. Change the carrier's state from a sealed vector to a 3-slot frame that the slot image identifies by identity. That removes the SHA-256 seal (11.84%) and the vector build (4.99%).
2. **Scope close (38.7%).** The tally flush (14.8%) runs at every materialized toss, but all of its safety checks happen inside the flush round itself. **Plan:** gate the toss flush so it runs at the unit's toss, under queue pressure, or when this toss queued a zero. Also hand the close's own hold over to the parent's keep, and stage log chunks.
3. **Tally bookkeeping.** Each hold, drop or log operation derives the block's descriptor and page 3 to 5 times. It also bumps statistics counters that nothing reads, all on one shared cache line. **Plan:** derive once per operation, count statistics only when armed, and skip the allocator's free-check for blocks still LOGGED.
4. **Allocator, keystream and trace.** In this run, page-header reads do not go through the encryption layer. Kernel modules read the keystream flag inline, and the keystream is off. The cost is call overhead, dead lookups that only feed tracking, and debug-trace calls that run even though tracing is unarmed. **Plan:** remove the dead lookups, guard the trace call sites, and inline `ks_on`. The per-CAS EEK key draw (4.4%) is mandated by standing rulings and stays as it is. It may still fall if fewer flushes mean fewer epoch advances, which a measurement will show.
5. **Combined effect.** First, one measurement unit that needs no build. Then one kernel landing, costed at about 2,617 s plus the runtime leg, which has no price row. The gross upper bounds add up to about 46% of the profiled run, but they overlap a lot. The firm part is the seal: 11.84% of the run is about 6.3–6.6 s of the 53–56 s serial run. The rest is mostly call and atomic overhead. Its net effect has to be measured against a baseline with the inliner on before anyone quotes a number.

Conventions used below:

- Paths are relative to `/home/user/wt-1brc/vs` unless stated otherwise.
- Percentages are shares of the profiled run: 71.28 s, 62,517 samples, inliner off (`bench/runs-2026-11-05/b1/ANALYSIS.md`, `attr-named.txt`, `callers.txt`).
- Seconds are converted with the unprofiled 53–56 s serial run.
- Every saving is a gross upper bound unless it is labelled otherwise.

## What the measured picture got wrong

The plan rests on these corrections:

- **Page-header reads skip the keystream.** Under K1 INLINE, a kernel module that defines `KS_ON_G` reads the flag inline (`src/vs/wasm/transpile.vs:3784`, `:4245-4290`). In the profile the alloc.vs readers are leaves with no `ks_*` child; their whole cost is the call (`src/vs/kernel/wasm/alloc.vs:577-590`).
- **The keystream is off in the measured run.** The profile has 1,172 samples in `ks_on` and none in `ks_class` or any `aes_*` function. `ks_on` reaches `ks_class` only when the flag is set (`src/vs/kernel/wasm/ks.vs:351-354`).
- **The "keystream refill" under kcas is not encryption of the stored value.** It is the per-epoch EEK key draw, and the code itself says "Nothing in the slab consumes the key yet" (`src/vs/kernel/wasm/program_runtime.vs:17681`).
- **The profile frame named `1091 alloc_domain_of_id` is really `tally_log_close`.** `alloc_domain_of_id` calls nothing (`src/vs/kernel/wasm/tally.vs:1674`), and frame 1091's callees match `tally_log_close`'s body (`tally.vs:1612-1666`). So ANALYSIS.md's "tl_close_to → alloc_domain_of_id → free_block_off ~7.7%" line should read "tl_close_to → tally_log_close". The whole name band 1088–1117 is suspect until the name map is rebuilt from the profiled kernel.
- **Profiler caveat.** The guest profiler appears to sample at epoch checks, so host time inside imports (`random_get`) is charged to the next wasm frame. This is inferred, not verified. Leaf self times are upper bounds.
- **Inliner caveat.** The B1 runs did not use `-C inlining=y` (`scripts/vs-wasm-leg:313-334`). Most of the tally, allocator and shim savings below are call removals that the inliner would also make.

---

## Area 1: Lazy carriers as atoms

**What it costs (measured):**

- `kcas` is 16.35% inclusive (`program_runtime.vs:17831-17856`). It is reached from `lazy-force` (8.48%) and from `lazy-cas!` (7.86%).
- `katom` is 7.03% (`program_runtime.vs:17580-17595`).
- `vec_seal_pending` (SHA-256 over the state vector) costs 7.84% under `kcas` and 4.00% under the `katom` that `lazy-seq*` calls. The other 1.11% belongs to the vars path, which this plan does not touch.
- Building the state vectors (`k.vp`/`k.vc` directly under the lazy functions) costs 4.99%.
- `eek_issue` under `kcas` is 4.53%.
- The whole lazy protocol, excluding thunk bodies, is 39.71%. That includes 8.46% of `r.sc` scope closes, which belong to Area 2.
- The carrier count is inferred at one per row, from the unchunked list segment (`src/vs/core.vs:8273-8278`, `:7041`, `:7143`, `program_runtime.vs:23028-23088`). It has not been counted.

**What it protects:**

- **Realize-once across mesh workers.** The measured failure without it was `runs= 4892 agree= 1108 of 3000` (`core.vs:1409-1414`).
- **Operator ruling D5-62.** Lazy cells and similar objects are mutated only through atom swap (`../docs/port-gap-closure/coordination/reports/model-migration-act5-COORDINATOR.md:75`).
- **The `[0 f] → [1 tid f] → [2 v]` protocol.** It runs inside the writer's pin (`core.vs:1488-1539`).
- **One epoch advance per won CAS.** This drives the flush gate (`docs/memory-model.md:51-55`).

**What is redundant:**

- `atom_cas` compares the digest band (`src/vs/kernel/wasm/atom.vs:285-317`). That compare is the seal's only consumer on this path.
- Every protocol CAS passes as `old` the exact block it peeked under its own pin, or the claim block it installed itself. So an identity compare decides the same races.
- **Why identity is safe:** no published state can be freed and reused while a racer is pinned.
  - `kcas` holds the new state before the CAS (`program_runtime.vs:17838`).
  - It drops the old state before advancing the epoch (`program_runtime.vs:17847-17853`).
  - The flush frees a block only 2 epochs behind `min_safe`, and only while its count is still zero (`tally.vs:1273-1283`).
  - The only frees that skip the epoch are the LOST log close of blocks no holder ever counted (`tally.vs:1980-1987`) and the private free of keep blocks (`tally.vs:2238-2245`, `:2262-2289`). A published state is always counted, so neither applies.
- The T_VEC representation (a root of at least 288 B plus a tail leaf) is also redundant: frames already image by identity (`src/vs/kernel/wasm/eve.vs:4189-4217`).
- **Not redundant:** the atom, both swaps, the epoch advance, and the one-carrier-per-row count. Clojure's `partition-all` segment is unchunked too.

### Option A (survives): carrier state as an LZST frame, imaged by identity

Change list, with the amendments from both reviews folded in:

1. **core.vs (records).** Change `lazy-seq*` (`:1428`), `lazy-seq-named` (`:1448`), `lazy-force` (`:1504-1525`), `lazy-run` (`:1527-1532`), `lazy-cas!` (`:1534-1539`) and `lazy-realized?` (`:1543-1547`):
   - Build each state inline with `frame-create` and slot stores. Do **not** add an `lzst` helper defn: each call would add a scope close, about 1.5M extra on this bench.
   - Slot 0 holds `f` or `v` (the only edge), slot 1 the tag, slot 2 the tid. Store the int slots before the offset slot, so K6's publish walk sees the ints in place.
   - Keep tid in the same representation on both sides of the self-force compare.
   - Rewrite the protocol comments at `core.vs:1407-1408` and `:1488-1503` in the same change.
2. **tally.vs.** Add an LZST arm in `tl_edges` that walks slot 0 only, placed **before** the `tl_formp`/`tl_rawformp` tests (`tally.vs:601-608`, `:805-809`, `:855-856`). Add LZST to `tl_freeable` (`:651-654`).
   - Without these, `tl_rawformp` silently keeps the frame unfreeable, which leaks it. It is never reported as an unknown leaf.
3. **retire.vs.** Add the `RT_TK_LZST` constant (`src/vs/kernel/wasm/retire.vs:167-170`).
4. **Typekey check at review.** The key must not equal any of `_slot_flat_kind`'s keys (`eve.vs:4087-4092`, `:4111-4116`). Its 16-byte head must match no `_tier2_span` CID (`eve.vs:3112ff`) and neither of `_val_kind`'s CID tests (`eve.vs:2625-2635`).
5. **Invariant written into the commit.** No path may free a published carrier state outside the epoch-gated flush. Name the two immediate-free paths above as non-applicable.
6. **Dropped from this landing:** the `fcre` bytes +12..15 hygiene item (`program_runtime.vs:9583-9598`). CAS correctness does not need it, it changes the tier-4 image of every frame, and `mkblk` (`:5730-5737`) has the same gap.

Correctness:

- `kcas`, `katom` and `atom_cas` are unchanged.
- Realize-once, the throw-restores-pending path, the self-force exception and the single publish keep their meaning.
- One correctness gain: today a stale racer can win by content against a restored, content-equal `[0 f]`. The restored state then leaks together with `f`. Under identity that racer fails and re-reads.
- Open exposure, the same as LZSQ has today: at depth 0 or inside a quiet window, `pg_frame_store` may hold an edge twice (`program_runtime.vs:27433-27439`, `tally.vs:1157-1197`). That would be a leak, not a use-after-free. It is checked before the freeze (Unit 0).

Saving:

- Gross 16.8% (seal 11.84 + vector build 4.99), about 8.9–9.4 s of 53–56 s.
- From that, subtract the added `frame-create` and the `r.ss`/`tally_store` work of the three slot stores. That cost is unmeasured.
- The seal is real SHA-256 work, not call overhead, so the inliner does not shrink it.
- RSS should fall (a 36-B frame replaces a root of 288 B or more plus a leaf). Not measured.

Validation:

- Tests: `test/vs/lazy_atom_test.vs` (all five deftests), `test/vs/lazy_seq_test.vs`, `test/vs/pkt_a4_lazy_test.vs`, `test/vs/lazy_map_filter_test.vs`, `test/vs/aset_retention_test.vs`.
- Mesh: `wasm-threads/tests/progs/g1_y5_lazy_contention_direct.vs` must read `agree= 3000 of 3000`.
- New deftests:
  - the throw-restore race: a stale racer must fail, and neither state may leak;
  - N carriers realized inside a scope: FREED and ZEROS rise by about 2N, UNHELD stays flat;
  - the same at depth 0.
- Leak check: held and freed counts at exit plus maxrss. Do not use `TALLY_CNT_UNKNOWN_OFF`.

### Option C (survives): find why the EEK draw costs 4.53%; fix only a measured defect

- Measurement first, with no build (Unit 0):
  - Disassemble the shipped kernel. Check that function 948 has `eek_pool_fill`'s shape (`src/vs/kernel/wasm/enc.vs:452-474`) and that 2871 is the only caller of `random_get` (`program_runtime.vs:500`, `:17717`).
  - Count `getrandom` syscalls with `strace -f -c -e trace=getrandom` around a background run. First confirm that wasmtime's WASI `random_get` makes one syscall per call.
- In-kernel counters ride Unit 1: `eek_pool_fill` calls, entries into the ACTIVE/DRAINING ring-wrap branch (`program_runtime.vs:17708-17715`, which scans the ring via `retire_min_safe_epoch`, `retire.vs:977-1001`), and returns there with no key.
- Candidate causes, none verified:
  1. Host `random_get` time charged to `eek_pool_fill`.
  2. Pool misses, because non-CAS epoch advances push batches out of the 64-epoch window. The flush moves the epoch +2 per round (`tally.vs:1468-1475`, `:1487-1490`), and a tally CAS adds one more (`:1739`). `tally.vs:1447-1450` already records a MEASURED case where the advancing flush kept the pool from draining.
  3. The ring-wrap scan.
- Any fix must keep:
  - no key written into an ACTIVE or DRAINING slot;
  - no key issued on a failed draw;
  - the 64-epoch bound (D-OPT-4) and the per-epoch key (2026-10-12) (`program_runtime.vs:17675-17695`);
  - the shred as a crypto shred, never a memory-reuse zero;
  - `retire_epoch_inc` on every lazy CAS.
- Any gate goes **inside** `eek_issue`, because the epoch advance is its argument at both call sites (`program_runtime.vs:17806`, `:17852`).
- Upper bound 4.53%. The real saving is unknown until counted. If the cause is (2), the Area 2 flush gate is the fix, and this saving must not be counted twice.

**Rejected in Area 1:**

- **B, identity images for all ephemeral atoms.** Some slot writers ignore the mark: `runtime_cas_BANG` (`src/vs/kernel/wasm/runtime.vs:2588-2599`) and `tally_atom_new`/`atom_alloc_root` (`tally.vs:1690-1699`). A mixed-image CAS never matches, so `lazy-force` recurs forever or throws a spurious self-force exception, and `kwrite`'s unbounded retry hangs. For lazy seqs, A also does strictly more.
- **D, chunked partition-all segments.** This changes observable Clojure semantics (32-ahead realization, the answer of `chunked-seq?`). `core.vs:6972-6990` requires Clojure-faithful chunking.

---

## Area 2: Scope close and the toss flush

**What it costs (measured):**

- `r.sc` is 38.70% inclusive and `tally_scope_close` 38.14% (`attr-named.txt:73-74`).
- The `r.sc` subtree breaks down as:

| Part                                               | Share of run |
| -------------------------------------------------- | ------------ |
| flush                                              | 14.78%       |
| LOST log close (`tl_close_to` → `tally_log_close`) | 7.77%        |
| keep into parent                                   | 4.99%        |
| `tl_free_private`                                  | 3.63%        |
| hold of v                                          | 3.21%        |
| other toss work                                    | 1.61%        |
| drop of v                                          | 1.45%        |
| rest                                               | 1.28%        |

- Top sites: `lazy-force` 4.86, `add-row` 4.58, `parse-line` 3.55, `lzhofix` 3.39, `char-subs--3` 3.34.
- Inside the flush, the non-round part of `tl_flush_run` is 1.18% (`attr-named.txt:14`, `:88`). Per-block work (`free_block_off` 3.48, `tl_edges` 2.79, `tl_drop_child` 2.42, `tl_flushable` 0.61) is about 9.4%. Those blocks really died, so batching moves that work but does not remove it.

**What it protects:**

- THE TALLY's deferred release: still-zero CAS, 2-epoch margin, TAKEN and the park epoch, all checked inside `tl_flush_round` (`tally.vs:1311-1398`).
- L24 per-form promptness (`docs/memory-model.md:180-183`; `tally.vs:2205-2212`).
- The LOST log close, which frees never-held intermediates (`tally.vs:1605-1611`).
- The close's hold across the toss, which protects the form's value (`program_runtime.vs:27407-27416`).

**What is redundant:**

- Running the flush at every materialized toss. Its safety does not depend on when it runs, and the write path already uses a non-advancing flush (`tally.vs:1446-1453`).
- The close's count churn on a counted v: +1 at the close, +1 at the keep, −1 at the drop.
- Taking LOGGED and LOGHELD with two separate atomics.
- Allocating and freeing a log chunk per materialization.

### Option A (survives): gate the toss flush (`tally.vs` only)

- In `tally_scope_toss` (`:2254`), call `tally_flush` only when one of these holds:
  - `d = 1`, the thread's unit (what the depth-1 rigs rely on: `wasm-threads/tests/kernel_direct_tally.py:580-597`);
  - the queue count, read masked as at `:1464`, is at least `TALLY_ZQ_CAP/2`;
  - **this toss itself parked a block.** A `ThreadUnsafe_` flag is set when `tl_free_private`'s or the inline drop's `tl_drop_y` returns "parked". This trigger keeps L24's timing claim exactly.
- A threshold trigger (flush once **this thread** has parked at least T zeros since its last advancing flush, counted in `ThreadUnsafe_TALLY_ZPEND`; T is not the shared queue's length) is built in but **disarmed by default**. It is armed through a header cell, so the batched variant can be measured without a second build. Making it the default relaxes `memory-model.md:180-183` and `:210`, which is an operator question (below).
- `tally_flush`, `tally_flush_gated`, `r.cf` (`program_runtime.vs:27497-27500`) and the rigs are unchanged.
- **Dropped:** the optional carry of `d/pg/tn` from the partition into the round. The queue lock is released between them (`tally.vs:1341`), and blocks can be "freed while queued and handed out again" (`:1329-1331`).
- Side effect: `retire_set_last_swept` advances less often, so later `min_safe` scans walk further (`retire.vs:976-1000`). This costs time, not correctness. Report `RT_CNT_RING_SLOTS` before and after.
- Saving: at most about 1.8–2.5% direct (the fixed per-call work). The keystream share is counted as 0 until Area 1 C's counts show the link. The default strict mode's share is unknown until the flush-call counters below are read.

### Option C, merged with tally T2 (survives): the close hands its hold to the parent's keep

Scope-flush C and tally-bookkeeping T2 describe the same change. It is presented once and counted once.

- Add `tl_keep_in_owned(s, v)`, the body of `tl_keep_in` (`tally.vs:2092-2145`) without the hold. It returns 1 when the hold is now recorded and 0 when the caller must drop it. **Every** early return answers 0: `s == 0`, `tl_keep_skip`, inline duplicate (`:2120-2121`), newest-slot duplicate (`:2129-2137`), refused promotion.
  - The refusal tests at `:2123` and `:2140` are removed. They must not become early returns that skip recording v.
  - `tl_keep_in`'s own `tally_hold(nf)` for new keep blocks stays.
- **Detach (T2).** When the closing frame itself keeps v, take over that keep's count as the in-flight hold instead of taking a new one. Allowed only when `SDEPTH == d` **and** `tl_scope_depth(ThreadUnsafe_TALLY_SCOPE) == d`, and done before `tl_close_to` and before the keep block is freed.
- **Refused hold** (`h = 0`). Fall back to today's path: toss, then `tally_scope_keep`, which tries the hold again, then no drop. So `wasm-threads/tests/kernel_direct_refused_hold.py` h3 still reads unheld +2 (rig `:141-156`) and no rig expectation changes.
- At depth 0: `tl_keep_run` (`:2069-2079`), then drop h as today.
- The close-path `_d` variants remove the second and third `tl_keep_skip` (tally T1 item 5). They apply on the close path only, because deref and release reach `tally_scope_keep`/`tl_keep_in` with their own gate.
- Correctness: the counts at the end are the same, and at no instant is the count lower than today's, so no other thread's still-zero CAS can newly succeed.
- Saving: at most 3.5% (`tally_hold` under `tl_keep_in` under the close, 2.07%, plus the close's drop of v, 1.45%), likely under 2.5%. The detach case's frequency is unmeasured; `parse-line` returns a fresh vector, so the detach does not apply there.
- Separate, not in this plan's units: widening the inline keep to three values (T2b). It changes the D7-32 frame record. It is not per-thread scratch under rule 12, because the inline slots hold values. It needs its own reviewed change list.

### Option D (survives): log housekeeping (`tally.vs` only)

1. **Stage log chunks the way worklist chunks are staged** (`tl_chunk_take`/`tl_chunk_give`, `tally.vs:498-547`).
   - Give a chunk back only on the LOST read loop (`:1660-1663`), after its last entry and its `older` pointer have been read. Never on the WON splice path (`:1622-1636`).
   - Rewrite the contract comment at `:507-509` ("Never called with a log chunk").
   - This fits rule 12's four conditions, following the U5.9 4′ precedent.
2. **Clear LOGGED|LOGHELD in one step.** Do it only when the old word had LOGGED set: a single CAS on the flags word that requires LOGGED. If LOGGED is clear, clear nothing and drop nothing.
   - A plain combined AND is wrong: it could drop a count that belongs to another log when LOGHELD is set and LOGGED is clear.

Saving: at most 1.5% (`tl_take_flag` 1.09% under the log close, plus an unseparable share of the chunk frees).

**Rejected in Area 2:**

- **E, merged close of small scopes.**
  - It makes uncounted call results eligible for the analyzer's mode-2 `rt-drop-own` frees (`src/vs/analyzer.vs:10221-10232`), a possible use-after-free.
  - It allocates before taking the hold, which widens the take-back window.
  - Its retention is bounded in entries, not bytes.
  - `marker != 0` does not rule out a WON attempt log that forgets its entries (`tally.vs:1606-1610`).
  - It changes L24 granularity without a ruling, and the share of closes it applies to is unmeasured.
- **A's carry of `d/pg/tn`**: the descriptor-reuse window, as above.

---

## Area 3: Tally per-operation bookkeeping

**What it costs (measured, self time):**

| Function                | Self                                 |
| ----------------------- | ------------------------------------ |
| `tl_cnt`                | 2.36%                                |
| `tl_col`                | 2.02%                                |
| `tl_page_of_desc`       | 2.39% (1.05 of it under `tl_forget`) |
| `tl_word`               | 2.01%                                |
| `tl_count_word`         | 1.96%                                |
| `tl_ccas`               | 1.11%                                |
| `tl_set_flag`           | 0.60%                                |
| `tl_desc`               | 1.50%                                |
| `region_in_foreign_run` | 2.38% (2.03 under `tl_desc`)         |
| `tl_push_ref`           | 0.80%                                |

**What it protects:**

- THE TALLY's counts and flags (`docs/memory-model.md:151-162`).
- THE LOG'S HOLD (`tally.vs:31-36`).
- THE REFUSED HOLD (`:1031-1038`).
- `tl_desc`'s guards against raw words that only look like block pointers (`:252-330`).
- The publish-time dangling check (`:1011-1015`).

The statistics counters protect nothing. No control decision reads them. The rigs do gate pass/fail on UNHELD (`kernel_direct_refused_hold.py:104-109`, `:147-156`; `kernel_direct_tally.py:239`, `:320`, `:354`, `:417`), on FREED (`:766`) and on entries/queued (`:447`).

**What is redundant:**

- Re-deriving the page for a descriptor already in hand. Its inputs never change while the page exists (`tally.vs:20-23`; `TOTAL_BLOCKS` is written only at mint, `alloc.vs:1351`, `:2995`, `:4672`).
- The second `tl_desc` in `tl_enqueue`.
- The extra `tl_keep_skip` calls (now in Area 2's handover).
- The allocator's free-check on a block that is still LOGGED.
- The hot-path statistics atomics.

### Option T1 (survives): derive once, arm the stats, let LOGGED skip the free check (`tally.vs` + one header-map row)

1. Add the `tl_dn` helper and the `_n` wrapper forms, built on `tl_col_pg` (`:375`). Use them in `tl_hold_one_d` (`:987`), `tl_drop_y` (`:1080`), `tally_log_close`'s loop (`:1636-1657`), `tl_claim_private`, `tally_count` and `tl_keep_skip`.
2. Add `tl_enqueue_d` and `tl_park_stamp_d`, which take the `d` the caller already holds.
3. **Item 4, narrowed.** The `DROP` walks (flush `:1414-1433`, `tl_free_private` `:2271-2284`, `tl_lost_free` `:1580-1606`) keep `tl_desc` at push. A raw word could become a live block between push and pop, and a drop on it would be a premature free. In the `HOLD` walk only (`tally_hold`, `:1053-1071`), the push filter repeats `tl_desc`'s first guards exactly: at least `HEADER_SIZE`, 4-aligned, `≤u mend−32`, bit 31 clear, plus the region `PAGE_MAGIC` load (`:291`). A mistake there would leak, not free early.
4. **Item 6.** Call `alloc_kstat_block_free` (`:1013`) only when the block lacks LOGGED. Why this is safe:
   - every free runs `tl_forget` before its dispatch (`alloc.vs:3351`; for a foreign free, `:2397-2403`);
   - the hold's `tl_fcas` compares the whole flags word (`tally.vs:1021`), so a concurrent clear of LOGGED makes the CAS fail and the retry runs the check.
5. **Item 7.** Add a `TALLY_STATS_ARM` header cell, with a row in `header-map.vs` (cells 800 and 812 are free, `:141`, `:144`).
   - HOLDS, DROPS, ZEROS, TAKEN, PUBLISHED, FORGOT, FLUSHES and `tl_free_private`'s FREED are counted only when armed.
   - UNHELD, OVF, UNKNOWN, LOSTFREE and the flush round's FREED stay unconditional.
   - Both rigs arm the stats at world setup, before the first `st0` read.
6. **Excluded:** item 8 (`alloc_block` passing the descriptor). That is allocator territory.

Saving:

- Upper bound about 15% (the self family above).
- Before the inliner, about 7% is the defensible estimate.
- Most of it is call overhead, which the inliner (Unit 0) also removes, so the net is unknown until measured over the inlined baseline.

Validation:

- Run with stats armed.
- On workloads without lazy carriers (the kernel rigs `kernel_direct_tally.py` T1–T9 including the freed-set equality, `kernel_direct_refused_hold.py` 5/5): ZEROS, FREED, TAKEN, PUBLISHED, LOSTFREE and UNHELD must be unchanged. HOLDS and DROPS may move only by the handover's equal delta.
- Tests: `test/vs/retire_escape_test.vs`, `gap_coll_parity_transients_test`, `retire_oracle_*`.
- 1BRC through the mesh leg.

**Rejected in Area 3:**

- **T3, pstore uses the store rule.** It allows a concrete use-after-free that changes output:
  - Program: `(+ (aget a 0) (bump! a) (* 2.0 (aget a 0)))`. The emitter holds no arguments for a core-arithmetic callee (`src/vs/jit_wasm.vs:16068`, `:16094-16096`), nor in wext/wxc/wmulti/def-store frames (`:16071`, `:16076-16079`).
  - Inside `bump!`, the new drop frees the first box. The third argument reuses its address, and the result is 7.0 instead of 5.0. Today's run-scope release (`program_runtime.vs:25245-25250`) keeps the program correct.
  - It also misses the second `pstore` caller (`program_runtime.vs:86076-86077`).
  - Its saving on 1BRC is about 0.
- **T4, THE LOG'S HOLD as a flush gate.**
  - The decline races the re-park and leaks a block permanently.
  - `tl_claim_private` would be able to free a still-logged block at count 1 (`tally.vs:2294-2296`).
  - It creates K6 store churn.
  - It changes the free decision, which needs a ruling.
  - Its anchor is the misnamed frame 1091.
- **T1 item 4 in the DROP walks**: the premature-free window described above.

---

## Area 4: Allocator, keystream shims, debug trace

**What it costs (measured):**

- `free_block_off` 14.34% inclusive. About 6.8% of it arrives through the tally flush and log close (`callers.txt`).
- `alloc_block` 8.97% inclusive.
- `page_has_queue` 3.75% inclusive.
- `w7dbg_trace` 1.66% self.
- Keystream shim calls about 4.0% self (`ks_on` 1.87). `ks_fill`/`ks_copy` 1.93% is real bulk work.
- `eek_pool_fill` 4.15% self.

**What it protects:**

- `tl_forget` first in every free (`alloc.vs:3352`).
- The foreign-region and static-constant refusals (`alloc.vs:3364-3381`).
- The owner/queue choice between plain and atomic bitmap clears (M9c, `alloc.vs:202-214`).
- The bitmap as the allocation index.
- The armable trace ring (`program_runtime.vs:25977-25987`).
- The keystream's ON arm (`ks.vs:1-30`, `:79-118`).

**What is redundant:**

- `page_of` + `read_class_idx` feeding `track_free_bump` while tracking is off (`alloc.vs:3353-3356`, `:2559-2562`, default `:468`).
- The second `page_of` in the dispatch (`alloc.vs:3393`/`:3396`).
- The re-read class in `free_on_owned_page` (`:3685`).
- Trace calls while unarmed.
- Shim call levels while the keystream is off.

### O0 (survives): measure with the inliner before any build

- Re-run B1 with `-C inlining=y` (the bench row, `scripts/vs-wasm-leg:313-334`). Report **both** baselines: the run row with the inliner off (D-OPT-3; that is the 53–56 s the user measured) and the bench row with it on. Every later delta is stated against both.
- Run compiles in the background and record peak RSS with `/usr/bin/time -v`. A 5.71 MB module peaked at 4.76 GB (`vs-wasm-leg:318-319`); the linked pair is about 14.8 MB.
- Byte-compare the inlined run's output too, so an inlining miscompile cannot hide behind the profile.

### O1 (survives): remove dead lookups and unarmed trace calls (`alloc.vs`)

- **(a)** Put the whole `(when (>=u off HEADER_SIZE) … rc == 1 … track_free_bump …)` block under one `ThreadUnsafe_ALLOC_TRACK_ON` test.
- **(b)** Compute `page` once in the dispatch and pass `cls` into `free_on_owned_page`, which has a single caller (`:3418`). The justification is "same call, same off, the page already passed the magic test". It is **not** `ks.vs:243`, because evicted regions are re-headered in place (`eve.vs:2890-2906`).
- **(c)** Guard trace call sites with the same `W7DBG_EN` load `w7dbg_trace` uses (`:519-528`).
  - At `fl_pop` (`:2697`), hoist the side effect first: `(wasm/let [bs (bitmap_mark_plain off)] (wasm/when EN (w7dbg_trace off bs 1)))`.
  - The other 15 sites' arguments were checked and are pure; say so in the commit.
- **(d)** Inline the header reads in `bitmap_free_in_page_plain` and `bitmap_mark_plain`.

Saving: at most 4.9%, shrinking with the inliner and with whatever the tally changes remove from the number of frees.

Validation:

- Tests: `test/vs/aset_retention_test.vs`, `scalar_blocks_test.vs`, `l07_c4_swap_win_allocation_test.vs`, `ks_enable_flip_test.vs`, `ks_migration_test.vs`.
- Trace equivalence with the trace armed, and tracking equivalence.
- A new **unarmed** `fl_pop` check: popped blocks read as allocated, and no two live handles are equal. The armed-trace test cannot catch a lost re-mark, because the armed path never had the bug.
- `bench/1brc/idiomatic_1brc_fold.vs` at 1k/10k/100k/1M (rule 11).

### O3-C1 (survives): inline `ks_on`'s body into `ks_load8/32` and `ks_store8/32` (`ks.vs:351-397`)

- It changes nothing in either keystream posture.
- Saving at most 1.87%, probably free under the inliner.
- Validation: the four `ks_enable_*`/`ks_migration` tests plus a `VS_SLAB_ENCRYPT=1` 1BRC run, byte-identical.

### O2 (survives, conditional): a per-thread memo of the page's queue verdict

- Only if Unit 0 shows `page_has_queue` at 2% or more under **both** inliner rows.
- **The memo is keyed on the page and its `PHV2_PAGE_CID`** (`alloc.vs:4664-4665`, `:2987`), so any future path that re-headers a page cannot serve a stale verdict.
- It is also invalidated at every `page_init` site (`:1357`, `:3001`, `:4678`), at release, adopt and `clear_identity_globals`, and in `alloc_set_current_thread_id` (`:3553`).
- It is used only after `owner == my` has been established in the same call (`:3400-3401`), or on this instance's own current pages.
- It falls under the 2026-10-29 per-thread memo allowance. It is not rule-12 scratch.
- Its hit counter rides the same build.
- Tests:
  - thread A exits and releases a page, thread B adopts it and frees into it;
  - a NO-QUEUE page and a queued page owned by the same instance each get the right clear;
  - `idiomatic_1brc_fold.vs` at four sizes.
- Saving: at most 3.75% × the hit rate (unknown).

### O3-C2(i) (survives, conditional and separate): give `runtime.wasm` and the port modules the inline flag test by importing the kernel's `KS_ON_G`

Run it only after two open questions are answered:

- Does `byform-link`/bake bind a wasm global import **per instance, per thread**?
- Does `kernel-rebuild` take `vs.wasm.transpile` from source or from the artifact (`art_has_ns`)?

It needs a records landing of `transpile.vs` before the kernel landing, so two units. It also needs a mesh test: `ks_enable` under quiescence, then `ks_sync` on the worker, then a keyed boxed-i32 round trip through both modules. Saving at most about 2.1%, overlapping C1's 1.87%.

### O4 (survives as "no change"): the per-won-CAS EEK issue is ruled

The 2026-10-12 and 2026-10-19 rulings stand (`program_runtime.vs:17675-17695`; `enc.vs:336-345`). The likely cause of its cost, pool misses from non-CAS epoch advances, is handed to Area 1 C and to Area 2 A. "No change" describes the default: Unit 1 also builds an opt-in skip of the key draw while the keystream is off (`VS_EEK=skip-when-ks-off`; see Unit 1, "Switches as built" (a)), so the tradeoff can be measured.

**Rejected in Area 4:**

- **O3-C2(ii), port modules read header cell 480.** A worker attached before its `ks_sync` would see kernel and port code disagree inside one instance, giving a torn keyed value (`runtime_module.vs:36-41`).
- **Gating `eek_issue` at its call site** (an O4(a) sketch). The epoch advance is the argument there, so the gate would stop reclamation.

---

## Correctness findings from this review (the work, not a list to hand on)

None of these has been run; all come from reading the source. Each gets a deftest on the **current** pair during Unit 0. A producer fix joins Unit 1's frozen list only if the test reproduces.

1. **`kcas` drops the caller's expected `old`, not the value the CAS displaced** (`program_runtime.vs:17847-17849`), while `atom_cas` compares content (`atom.vs:236-249`, `:297-299`).
   - Effect: `compare-and-set!` with an equal-but-distinct expected value decrements a block the atom never held, and the displaced value leaks.
   - Deftest: `(let [a (atom [1 2]) e [1 2]] (compare-and-set! a e [3]) e)` under churn.
   - Fix: drop the inner offset of the slot actually overwritten.
2. **LZSQ frame-store double hold at depth 0 or inside a quiet window** (`program_runtime.vs:27433-27439`, `tally.vs:1545-1552`). A leak that Option A would inherit.
3. **Cross-thread take-back window.** Between `r.ls` dropping a quiet box to zero (`program_runtime.vs:27420`) and `r.sc`'s hold (`tally.vs:2307`), another thread's advancing flush can free it. Needs a mesh deftest.
4. **Stale comments, fixed in Unit 1:**
   - `runtime.vs:2580-2584` claims an inner-offset compare that `atom_cas` does not make;
   - `program_runtime.vs:25239-25241` says "released into the form's scope", but the code releases to the run scope;
   - ANALYSIS.md's 1091 attribution (see the corrections above).

---

## Combined sequencing

Rule 22 applies: every change in a unit is enumerated before its build. `tally.vs`, `retire.vs`, `alloc.vs`, `ks.vs`, `enc.vs`, `header-map.vs` and `program_runtime.vs` are kernel sources, so all of this pass's kernel edits share one kernel rebuild. No surviving option is records-only; the one records-only option, Area 1 D, was rejected. The `core.vs` edit for Option A is a records change, but it must ride the same landing as its tally arm, because without that arm every carrier leaks.

### Unit 0: measurement, no build (cost: bench runs only; no `prices.tsv` row)

Ranked first: the information is high, nothing is built, and it fixes the baseline every other number is read against.

- O0's two baselines: 3 timed runs + maxrss + one guest profile on each row, plus compile peak RSS.
- The `getrandom` count via `strace`. The final epoch from a copy of the bench program that prints `(rt-epoch-current)` (`core.vs:9875`). That is a bench-file edit, not a landing.
- Disassemble the shipped kernel to confirm frames 948, 2871 and 1091. Rebuild the name map for band 1088–1117 from the profiled pair's kernel (`d96a5aa51e72963b`).
- Deftests for findings 1–3 on the current pair.
- A grep of the test tree and rigs for live-block assertions made after a drop at depth > 1 without an explicit drain. This matters only if batched flush mode is ever made the default.
- **Done-bar:** these numbers recorded in the b1 run directory: inliner-off and inliner-on wall medians, maxrss, compile peak; `getrandom` per run; epochs per row; the confirmed names; and reproduce or no-reproduce for each finding.

### Unit 1: one kernel landing (the hot-path unit)

Frozen list, ranked by saving × confidence:

| Rank | Change                                                                | Gross bound                       | Confidence                      |
| ---- | --------------------------------------------------------------------- | --------------------------------- | ------------------------------- |
| 1    | Area 1 A: LZST carrier (`core.vs` records + `tally.vs` + `retire.vs`) | ≤ 16.8% (seal 11.84 is real work) | high                            |
| 2    | Area 3 T1, items 1–3, 4-narrowed, 6, 7 (+ `header-map.vs` row)        | ≤ ~15%, mostly call overhead      | medium (inliner overlap)        |
| 3    | Area 4 O1 (a–d)                                                       | ≤ 4.9%                            | medium (inliner overlap)        |
| 4    | Area 2 C ∪ T2 handover (+ close-path `_d` from T1 item 5)             | ≤ 3.5%                            | medium                          |
| 5    | Area 2 A flush gate (strict default; T trigger disarmed)              | ≤ 2.5% (+ EEK if linked)          | medium                          |
| 6    | Area 2 D log-chunk staging + single CAS                               | ≤ 1.5%                            | medium                          |
| 7    | Area 4 O3-C1                                                          | ≤ 1.87%                           | low (likely free under inliner) |

Switches as built. These are part of the frozen list; the code differs from the area sections above in the ways stated here:

- **(a) The EEK switch.** `VS_EEK=skip-when-ks-off` makes `boot.vs` `switch-env!` store 1 at `EEK_MODE_OFF` 968 (`boot.vs:13624`, `:13667-13668`; `header-map.vs:174`). It is opt-in, for measurement. The default is 0, which draws as today (`boot.vs:13702`). The gate is inside `eek_issue`, after the ring-wrap drain and before `eek_pool_issue` (`program_runtime.vs:17722-17736`). It skips the key draw only while `ks_enabled` (the shared header slot 480) reads 0. The epoch advance is never skipped, because it is the argument `kcas`/`kwrite` pass in, so this is not the rejected call-site gate of Area 4. Each skip adds 1 to `EEK_CNT_SKIPPED` 920 (`program_runtime.vs:17734`; `header-map.vs:171`). It was added because the user asked "try it and let me know the tradeoffs", which builds the measurement behind operator question 2 instead of leaving it open. O4's "no change" still describes the default.
- **(b) Strict trigger (the default, `TALLY_FLUSH_MODE_OFF` 960 = 0).** Besides `d = 1` and the CAP/2 pressure, a toss flushes when this thread has parked any zero since its last advancing flush (`ThreadUnsafe_TALLY_ZPEND` ≠ 0; `tally.vs:1622-1630`, `:1639-1640`). This is a superset of Area 2 A's "this toss itself parked a block" (`:159` above). The reason is given at `tally.vs:1627-1630`: that trigger alone lets zeros parked by `r.ls` and `kcas` wait for an unrelated toss's park, which is the batched relaxation. An advancing flush resets the count to 0, or to 1 when entries remain queued (`tally.vs:1661`, `:1696-1698`).
- **(c) Batched trigger (`VS_TALLY_FLUSH=batched`, cell 960 = 1).** A toss flushes when it is the unit's toss (`d = 1`), when the CAP/2 pressure holds (both modes, `tally.vs:1621-1622`, `:1644-1645`), or when `ZPEND ≥ T`. T is cell 964 (`TALLY_FLUSH_T_OFF`), default 1024 (`boot.vs:13623`, `:13666`, `:13701`); a stored 0 reads as 1 (`tally.vs:1641-1642`).

Counters and readouts in the same build:

- flush calls, and flush calls that freed nothing;
- `eek_issue` calls, which equal won CASes and confirm the carrier count;
- `eek_pool_fill` calls, ACTIVE/DRAINING branch entries, and no-key returns;
- a `tally_stats` readout a program can reach, needed for the HOLDS/DROPS receipt.
- the T1 item 7 stats arm (header cell 800) reachable by a program, both ways: (A) `term/hosts/wasmtime/vs-mesh` stores 1 at cell 800 before `_start` under `VS_MESH_TALLY_STATS=1` (host-only, no kernel change; its `tally` line now prints `armed=`); (B) `boot.vs` `switch-env!` reads `VS_TALLY_STATS=1` and sets cell 800 (set-only, so (A) survives the boot). (B) is inside this kernel build and works on every host, but it reads the environ only when the environ fits the staging block (≤ 4080 B; this box's inherited environ measured 9,245 B), the same limit `VS_TALLY_FLUSH` and `VS_EEK` live under.

Doc edits in the same build: `core.vs` protocol comments, `tally.vs:507-509`, `runtime.vs:2580-2584`, the `pstore` comment.

Conditional items. Each is decided **before** the freeze from Unit 0's numbers, or else it waits for a later unit:

- O2 (if `page_has_queue` is at 2% or more on both rows);
- a producer fix for Area 1 C, if Unit 0's zero-build evidence names one;
- the fixes for findings 1–3, if their deftests reproduce.

Cost:

- `kernel-rebuild` 1,236 s;
- the runtime leg (`docs/procedure.md:104`), which has no price row;
- `mint-file` 234.5 s (`core.vs`);
- `probe-pair` 360 s, a row dated 2026-10-28 and measured "over an existing cut", before U4.4 (i) removed the cut step, so possibly stale;
- `linkstream` 4 + `link` 347 + `land` 435 s.

Total about 2,617 s plus the runtime leg. The probe reuses the rebuilt kernel and the landing reuses it again. A second `kernel-rebuild` of the same sources is charged as lost time, and each step is killed at twice its price. `scripts/dsl-port-gate program-runtime` must read EMITTED; the WAT mirrors were deleted per D10-39 (`scripts/dsl-port-gate:4-6`), so no step re-mirrors anything.

Validation:

- All the named tests above:
  - `aset_retention_test`, below 1,000 live blocks;
  - the lazy tests and `g1_y5` with 3000/3000;
  - `retire_escape_test`, `gap_coll_parity_transients_test`, `retire_oracle_*`;
  - `kernel_direct_tally.py`, `kernel_scope_spike.py`, `kernel_direct_refused_hold.py` (h3 still +2), `kernel_direct_pin_retire_threads.py`, `kernel_direct_key_ring.py`;
  - the `ks_*` tests, `scalar_blocks_test`, `l07_c4_swap_win_allocation_test`;
  - `idiomatic_1brc_fold` at 1k/10k/100k/1M.
- The new deftests: throw-restore race, carriers realized at depth 0, handover return chain, mixed keep-block slot, a throw through nested materialized scopes with the stages in use, `fl_pop` unarmed re-mark.
- 1BRC 500k serial: output byte-identical to `/home/user/b1work/ref.txt` (the C reference), 3 timed runs, maxrss, and a guest profile cut with the B1 tools (`tools/sub.py`, `tools/inc2.py`), on both inliner rows.

Done-bar (measured numbers):

- 0 samples of `vec_seal_pending` under `kcas` or `katom`;
- 0 samples of `w7dbg_trace`, and no `page_of`/`read_class_idx` under `free_block_off`;
- `tl_cnt` self at about 0 when unarmed;
- OVF = 0, and UNHELD unchanged;
- on the lazy-free rigs, HOLDS and DROPS fall by the same delta while ZEROS, FREED and TAKEN are unchanged;
- maxrss at or below the 1.17 GB baseline;
- flush calls per row recorded;
- serial wall median reported against the Unit 0 inliner-off baseline.

The expected delta is stated up front as at least about 5 s. That comes from the seal share alone: 11.84% of 53–56 s is 6.3–6.6 s, less the unmeasured frame-store cost. It is derived from the profile, not measured. A result below that leads with the gap.

### Unit 2: follow-up kernel unit (only if Unit 1's counters justify it)

Possible contents:

- an EEK producer fix named by Unit 1's counters;
- O2, if it was deferred;
- T2b with its own reviewed change list;
- making the batched flush trigger the default (operator question 1).

Same cost shape as Unit 1, without the `core.vs` mint. Done-bar: `eek_pool_fill` calls per won CAS, and the Unit 1 numbers re-measured.

### Unit 3: O3-C2(i), last

Two landings: `transpile.vs` records (`landing-records` 786 s plus its mint, whose price is not in the ledger), then a kernel landing. Only after its two open questions are answered. Done-bar: 0 samples of `ks_load*`/`ks_on` in the off posture, and the keyed 1BRC byte-identical.

---

## Where savings overlap (do not add these)

- **Lazy A against the scope and tally areas.** A keeps the atoms and swaps, and builds states inline, so the lazy functions' 8.46% of `r.sc` stays in Area 2's base. A's bound (seal + vector build) does not overlap `r.sc`. A does shrink the per-block tally and allocator work (one block per state instead of two or three), which is already inside Areas 2–4's bounds. Do not credit it to both.
- **Handover against T1 item 5.** The 2.07% hold and the extra `tl_keep_skip` work are counted once, under the handover.
- **T1, O1 and O3-C1 against the inliner.** These are mostly call removals. Their nets are read over the inliner-on baseline as well, and are not added to the inliner's gain.
- **O1 against Areas 1–3.** About 6.8% of `free_block_off` arrives through the flush and log close. Fewer frees (Option A, chunk staging) shrink O1's base.
- **The flush gate against EEK (4.4%).** If pool misses come from flush epoch advances, the gate reduces `eek_pool_fill` as well. That is credited to one area only, once measured. Today it is 0. `r.cf`'s unconditional flush (`program_runtime.vs:27497-27500`) limits this effect.
- The gross sum, about 46%, is an upper bound with the overlaps still inside it. It is not a forecast.

## Raised by one reviewer only (not part of this plan)

None of these has been reviewed by both skeptics:

- Advance the epoch in `tl_flush_run` only when an entry is within the margin.
- Per-thread statistics counters folded into the header at toss.
- Pushing `d` alongside `x` in worklists.
- A persistent NO_QUEUE header bit written at `page_init`.
- `r.ls` handing the let's return hold to `r.sc`, which would close finding 3.
- `tally_cas` freeing two boxes per call (`tally.vs:1737-1738`).
- A sticky "foreign run ever recorded" cell for `region_in_foreign_run`. It must be set before the first foreign bit and never cleared.
- Gating the `r.cf` carry flush.
- Per-thread staging slots for `k_extcid` (at most about 1.7%; it needs two distinct `ThreadUnsafe_` slots).
- For O4 retention: releasing to the unit's root scope ("bottom 2"). Note that bottom 0 does not protect a caller across a callee's toss.

## Open questions for the operator

1. **Flush batching and L24.** May counted-then-dropped intermediates wait for a batched flush (T further zeros, or the unit's toss) instead of their own scope's toss? This relaxes `docs/memory-model.md:180-183` and `:210`, the per-form design of 2026-10-24 (`src/vs/jit_wasm.vs:9280-9283`). R6's "freeing later is always safe" covers lets only. Unit 1 ships the strict default and measures the batched mode by arming a header cell, so the question is asked with numbers attached.
2. **EEK when the keystream is off.** Only if Unit 1's counters show the draw cost surviving the flush gate: does the 2026-10-12 "the ring comes back" ruling require a key on every won CAS while the keystream is off and nothing consumes the key (`program_runtime.vs:17681`)? And does D-OPT-4's 64-epoch bound mean raw epochs, or won-CAS epochs? Unit 1 builds the skip as an opt-in mode (`VS_EEK=skip-when-ks-off`, Unit 1 "Switches as built" (a)), so this question is asked with numbers attached; the default still draws.
3. **D-OPT-3 on the run row.** If Unit 0 shows the inliner removes most of the call-overhead share on 1BRC, does inliner-off on the `run` row (`scripts/vs-wasm-leg:329`) still stand?
4. **pstore's run-scope release (O4 retention, 52 B per store).** Was releasing to the run scope deliberate? `git log -S` finds no reason, and the code comment says "the form's scope". The answer decides whether a bottom-2 design is opened as its own unit. Its 1BRC effect is about 0; the gain would be memory in store-heavy programs.

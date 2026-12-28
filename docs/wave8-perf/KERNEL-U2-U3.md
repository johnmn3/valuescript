# kernel-u2-u3: ONE kernel pair for U2 (P4b) and U3 (P3). The combined change list, frozen before the build

Branch `perfc/kernel-u2-u3`, cut from `origin/perfc/release-2-perf` @ 842e88c8bce5. P5's seal stays out. Coordinator's
ruling (3:11 PM ET): one kernel build carries both parts. Each part is hand-gated first and marked "ready" below.
Whichever part is ready first waits for the other. P4b runs the build.

## Part 1, U2: THE IN-FRAME VIEW. Seat P4b. Section: `dvw_*` of `src/vs/kernel/wasm/program_runtime.vs` and its one call in `clobox`

- **What it does.** A vector literal, or a map literal with distinct keyword-literal keys, is never built when every
  read of it is served. The served reads are `nth`/`count`/`get`/keyword reads with literal keys. The literal is
  either let-bound (after THE INLINER, so a callee's returned literal counts) or read directly. Anything else
  builds it exactly as today. Design and escape rule: `docs/wave8-perf/P4b-call-views.md` §3, §5.
- **Changes since the 95ad4592 pair:**
  - `dvw_core` also serves `vs.core/char-count`. A user namespace's `count` is routed there (analyzer.vs:17163), and
    without it `(count [i i])` was never served.
  - The pre-inliner pass of perfc/p4b-dvw-preinline is NOT carried. It was reverted here; it was aimed at a
    misread disassembly.
- **Hand gate:** `p4b-vec-return-{1,2}.txt` (2.31–2.58 ns, 0 frees) and `bench/perfc/p4b_direct_shapes.clj` (the
  served direct shape 1.2–1.6 ns). On pair 95ad4592 the let-bound path measured v0 2.31–2.51 ns and w0 2.99–3.09
  ns, 0 frees (`p4b-after-run{1,2,3}.txt`).
- **Tests:** `destructured_view_test` (40, answers equal to Clojure 1.12) and `destructured_view_alloc_test` (run with
  `VS_TALLY_STATS=1`).
- **Rows:** probe v0/w0 under 5 ns, 0 frees. Not graded on alloc-vec2/alloc-map2 until the base's regression is
  fixed (coordinator, 3:2x PM ET).

**U2: ready (P4b).** The port gate is re-run on the final module, after Part 2 lands, before the build.

## Part 2, U3: the three callee proofs. Seat P3. Section: THE INLINER of `program_runtime.vs` (`il_root` / `il_call` / `il_note`)

- **What it does.** THE INLINER takes two callees it calls today:
  - **THE PROVEN CALLEE (hof-call).** A call arg that names a template (`il_tname`: a defn that is never
    `^:dynamic` or `^:redef`, from an earlier form) is substituted for its param outright (`il_pure`). The copy's
    calls of that param are then calls of the name, and `il_subwalk` inlines them once (`il_call`'s `sub` 1, so
    `(h h)` stops after one level).
  - **THE INLINED CLOSURE (closure-call).** A call whose callee is a local bound by a `let` to a fn literal
    (`il_lfok`: one fixed arity, at most 8 params, a body `il_size` admits as a `vs.` template, no self slot, the
    slot never `set!`) is inlined. The fn's own bound slots are renumbered (`il_copy`'s new `bnd`); its captures
    stay as they are: their bindings are in scope at the call. The map is the chain of let bindings in scope that
    `il_walk` hands down, a binding's cell standing only while its let is open; `il_lfscan` lists the slots some
    `set!` targets, which are never taken. **Corrected 2026-12-27:** until then the map was one `slot -> fn` list
    over the whole definition, on the premise that slots are unique per form. They are not: sibling lets and the
    lets inside a nested fn bind a slot again, and the call ran the slot's last fn
    (`test/vs/inlined_closure_scope_test.vs`: 9 of 12 answers wrong).
  - Anything else keeps today's call exactly.
- **Not in this pair: protocol-mono.** Its impl lives in the deftype's method table, which is not a template at
  the pre-pass. That proof needs the type table (U1) to name the constructor's type and the impl's body. It is
  reported, not built.
- **Changes** (`program_runtime.vs`, THE INLINER's section only, no `dvw_*`):
  - `il_pure` and the new `il_tname`;
  - `il_copy` gains `bnd`; its root callers pass 0;
  - `il_call` gains `sub` and the local-callee path, its tail moved into the new `il_splice`;
  - new `il_subwalk`, `il_argname`, `il_lfkey` / `il_lfn` / `il_lfok` / `il_lfscan`;
  - `il_root` sets and clears the map (var key 01 "ilv", unused before; gone since the correction above);
  - `il_walk` calls `(il_call a 0)`.
- **Hand gate:** `bench/perfc/p3_callee_hand.vs`, receipt `p3-callee-hand.txt` (shipped pair of 842e88c8bce5, 3 runs,
  load 4.3–4.7):

  | row | as compiled | inlined by hand |
  | --- | --- | --- |
  | closure-call | 1,300–1,529 ns · 1.686 allocations an op | 1.74–2.15 · 0 |
  | hof-call | 1,306–1,417 · 1.686 | 1.58–2.64 · 0 |

- **Test:** `test/vs/inliner_callee_test.vs`. Answers are Clojure 1.12's: the proven callee, the closure with two
  captures, an inner let, escaping, in a loop, a named recursive fn. The allocation pins are < 100 blocks over
  100,000 iterations for closure-call and hof-call. Before: answers pass and the pins fail
  (`p3-inliner-test-before.txt`).
- **Rows:** closure-call and hof-call under 5 ns at 0 allocations; every other prim row unchanged.

- **Static check:** `scripts/dsl-port-gate program-runtime` on this part: `DSL-PORT: 1/1 emitted` (1,317,558 B,
  exports 1,315, 552 s; `.work`-local log, quoted here).
- **Not proven yet:** behaviour. That needs the kernel pair, and is checked there by the test above, both PAR tests
  at 4 workers, and closure-call / hof-call / the rest of prim_rows, 3 processes a side.

**U3: ready (P3)** — 2026-11-30 4:05 PM ET.

## Part 3, THE KEYWORD PROBE: xxh3_128's workspace is the thread's. Seat P1. Files: `xxhash.vs`, `thread_word.vs`, `digest_module.vs`

- **What it does.** `xxh3_128` used to claim a 128-B workspace (`alloc_block 5`) and free it (`free_block_off`) on
  every call. It now takes `thw_xxh_ws`: one 128-B block per thread, made on that thread's first hash with the
  tally quiet. Inputs of 0–3 bytes take no workspace at all, because `len0` and `len1to3` never read one. Every
  digest is unchanged.
- **Why.** 2,000 gdb samples of a keyword-probe loop on pair 4ce95931 (`p1-kwprobe-stacks.txt`): `xxh3_128` is on
  the stack in 24.5 % of samples. Of that, the per-call `alloc_block` is 6.9 % and `free_block_off` 13.5 %; the hash
  arithmetic (`len1to3`) is 3.0 %.
- **Changes** (from perfc/p1-generic-paths commit 719a2263377, carried here as one commit; no `program_runtime.vs`
  line):
  - `xxhash.vs` `xxh3_128`: the 0- and 1–3-byte paths run before the workspace is taken; the rest take `(thw_xxh_ws)`
    and no longer free it.
  - `thread_word.vs`: the global `ThreadUnsafe_THW_XXH_WS`, appended last after `ThreadUnsafe_THW_HM_SCRATCH` so no
    global index moves, and the function `thw_xxh_ws`, appended last after `thw_hm_scratch`.
  - `digest_module.vs`: a `thw_xxh_ws` stand-in over its fixed band at 2048, the same band its `alloc_block`
    stand-in answered. That module splices `xxhash.vs`'s body and has no `thread_word.vs`.
- **Rule 12's four conditions, as they hold in the code:**
  - (a) Its one name is the global `ThreadUnsafe_THW_XXH_WS` (thread_word.vs:128), one per wasm instance and so one
    per thread (rule 11). Nothing stores or publishes the address; `xxh3_128` gets it from `thw_xxh_ws` on each call.
  - (b) It holds no value. Its words are raw i64 intermediates: `MUL_HI` @0, `MIX32_LO` @8, `MIX32_HI` @16 and the
    eight accumulators @24–87. No value word, slot, reader or count names the block. `xxh3_128` returns its digest at
    the caller's `out_off`, never inside `ws`.
  - (c) Every word is written before it is read, in the same call; nothing zeroes it and nothing needs to. By path:
    - `len0`, `len1to3`: never read `ws`.
    - `len4to8`: reads `ws+0` only after `mul64to128` stored it. That store is unconditional at xxhash.vs:118, and the
      load follows in the same `let`.
    - `len9to16`: two `mul64to128` calls, each storing `ws+0` before the load after it.
    - `len17to128`, `len129to240`: each `mix32B` runs `mul128_fold64`, which stores `ws+0` through `mul64to128`
      before loading it (xxhash.vs:122–124). `mix32B` then stores `ws+8`/`ws+16`, and only after that do
      `mix32B_lo`/`_hi` read them.
    - `hash_long`: `acc_init` writes all eight accumulators @24–87 before `hash_long_loop` reads them (accumulate,
      `scramble_acc`); `merge_accs` reads them afterwards and stores `ws+0` before each load, through
      `mul128_fold64`.
    - `xxh3_128` calls nothing that hashes, so no call on the thread nests inside another and overwrites the block.
  - (d) `thw_xxh_ws` claims the block between `tally_quiet_begin` / `tally_quiet_end`, so no open scope's log notes
    it. It keeps the block for the instance's life and nothing frees it. The tally, the epoch and the free lists
    never learn of it — the same lifecycle as `thw_hm_scratch` / `thw_atom_scratch` (thread_word.vs:171–195).
- **The name.** The thread-local store is the global `ThreadUnsafe_THW_XXH_WS` (thread_word.vs:128), which carries
  the prefix. The accessor follows the existing `thw_*` convention of `thw_hm_scratch` (thread_word.vs:183, global
  `ThreadUnsafe_THW_HM_SCRATCH` at :127) and `thw_atom_scratch` (:171). Both read a `ThreadUnsafe_…` global and
  neither name carries the prefix. Rule 12 names the backing store, not its accessor, so no rename.
- **Proven on its own kernel pair** (47f3e3cf84e23964: kernel K1 ac491c560ff18859 over the P1 tree, records stale 0
  · doubled 0):
  - class-5 claims over 1,000 keyword lookups: 1,001 → 1 at every key length (`p1-xxh3-allocs-{base,pair}.txt`);
  - `rt-hm-get3` of a 1-character key: 697 / 917 → 275 / 475 ns; a miss 762 / 1,125 → 207 / 344 (two paired runs,
    `p1-kwprobe-x-*` on perfc/p1-generic-paths);
  - prim_rows (with P1's keyword door): kw-lookup ~2,950 → ~1,130, record-field ~4,300 → ~1,190.
- **Test:** `test/vs/xxh3_thread_workspace_test.vs`, no Java interop. It pins `hash` of strings and keywords at every
  length path (0, 1–3, 4–8, 9–16, 17–128, 129–240, 241+, past 1,024) to the base pair's values, a repeat-on-one-
  thread check, lookups at every length, and the allocation count (< 1,000 class-5 claims over 1,000 lookups per
  key). Base pair: 5 passed, 4 failed (the allocation rows). Pair 47f3e3cf: 9 passed, 0 failed.
- **Rows on the shared pair:** kw-lookup and record-field each about 300–400 ns under the U2+U3 tip's own numbers;
  every other row unchanged or lower, since any hash of more than 3 bytes no longer allocates.

**Part 3: ready (P1)** — 2026-11-30 3:55 PM ET. It touches no `program_runtime.vs` line, so the port gate for
`program-runtime` is unaffected.

## The build (P4b runs it, once, after both parts read "ready")

1. `scripts/dsl-port-gate program-runtime` must print `EMITTED … 1/1`.
2. `/home/user/bin/vsbuild build <tree> --kernel --link <work>`, in the background with a 2-hour job timeout. Kill
   line: 2 × (kernel-rebuild 1,236 s + link 1,500 s).
3. On the pair:
   - every part's tests (Part 3: `xxh3_thread_workspace_test`, 9/0 expected);
   - `vs run --workers 4` on par_ordered_steps_test (27/0) and par_light_steps_test (18/0);
   - each part's rows, 3 processes a side through `/home/user/bin/probe`, loadavg in each receipt.

**Frozen before the build (P4b, 4:07 PM ET).**
- **Base:** `origin/perfc/release-2-perf` @ d1d430745fd, merged into this branch at 6a8709635f9. It carries the
  zero-heap bare-source fix (24264687629), P2's array edge and P3's emitter unit. The merge was clean and changed
  no kernel source.
- **Kernel edits the pair carries, and nothing else:**
  - Part 1: `program_runtime.vs` `dvw_*` (P4b).
  - Part 2: `program_runtime.vs` THE INLINER (P3).
  - Part 3: `xxhash.vs`, `thread_word.vs`, `digest_module.vs` (P1).
- **P5's seal is out.**
- **Tests on the pair:**
  - destructured_view_test and destructured_view_alloc_test (VS_TALLY_STATS=1);
  - inliner_callee_test, xxh3_thread_workspace_test, p1_generic_paths_test;
  - attestation_test (82/0) and meter_input_test (124/0);
  - `vs run --workers 4` on par_ordered_steps_test (27/0), par_light_steps_test (18/0) and auto_par_scan_test (47/1).
- **Rows, 3 processes a side (base pair = the tree's shipped pair at this merge):**
  - probe v0/w0, alloc-vec2, alloc-map2;
  - closure-call, hof-call;
  - kw-lookup, record-field.
- **Expected rows, stated before the build** (coordinator, 4:1x PM ET):
  - probe v0/w0: 2.3–3.1 ns, 0 frees;
  - alloc-vec2 and alloc-map2: below today's 2,123 and 15,856 ns (the direct-read rule now matches
    `vs.core/char-count`; the served shape measured by hand is 1.2–1.6 ns);
  - closure-call and hof-call: under 5 ns at 0 allocations (P3);
  - kw-lookup and record-field: about 1,130 and 1,190 ns (P1).
- **Caveat on BEFORE:** the tree's shipped pair at this merge is 4ce95931a56eed7f, the perf landing's. If the
  zero-heap fix lives only in records, that pair does not carry it, and its alloc rows stay at the regressed values.
  The receipt then says so, and the bar is graded against the 2,123 / 15,856 the coordinator measured.

## Result (P4b, 5:55 PM ET). Receipts `bench/perfc/runs-2026-11-30/u2u3-*.txt`

**The build:**
- Port gate: `DSL-PORT program-runtime EMITTED … defns=3131/3131 … 1/1`.
- `vsbuild build --kernel --link` ran 4:24 to 5:42 PM ET (78 min against the 91-min kill line):
  `KERNEL-ENCODE-PARITY 3130/3130 equal`, `RECORDS-CHECK stale 0 · doubled 0`.
- Kernel: K1 ac491c560ff18859. **Pair: d58d46948b66abf1.** The rebuilt `kernel.wasm` is not committed. The records
  are.

**Tests on the pair (base pair 4ce95931 in brackets):**
- destructured_view_test 40/0 [40/0].
- destructured_view_alloc_test 9/1 [7/3]. The one failure is `(count {:a i :b i})`: the map literal is still
  built, 2 frees an op. kv, cv, km and ev pass.
- zh_bare_source_test 19/0.
- inliner_callee_test 13/0 [11/2].
- xxh3_thread_workspace_test 9/0 [5/4].
- p1_generic_paths_test 66/0 [66/0].
- attestation_test 82/0 [82/0]; meter_input_test 124/0 [124/0].
- With `--workers 4`, par_ordered_steps 27/0 and par_light_steps 18/0. auto_par_scan is 47/1, failing
  `(split-as-cores? 0)`, which is the expected 47/1. On the base pair all three refused the thread transform and
  ran on one thread.

**Rows: 3 processes a side; prim rows are medians in ns; base = the tree's pair 4ce95931:**

| row | base | pair | stated before |
| --- | --- | --- | --- |
| probe v0 | 1,837 · 1,915 · 1,846 (2 frees) | 2.32 · 2.32 · 2.36 (0) | 2.3–3.1, 0: **met** |
| probe w0 | 2,028 · 2,035 · 1,835 (2) | 3.00 · 2.94 · 2.94 (0) | **met** |
| alloc-vec2 | 48,198 · 46,234 · 57,888 * | 1.22 · 1.22 · 1.24 | below 2,123: **met** |
| alloc-map2 | 115,644 · 115,213 · 153,260 * | 15,280 · 16,485 · 15,143 | below 15,856: **missed** (unchanged; the map literal is not served) |
| closure-call (P3) | 1,372 · 1,336 · 1,529 | 1.70 · 1.73 · 1.69 | under 5: met |
| hof-call (P3) | 1,368 · 1,432 · 1,715 | 1.74 · 1.74 · 1.74 | under 5: met |
| kw-lookup (P1) | 3,031 · 3,000 · 2,880 | 1.22 · 1.24 · 1.23 | about 1,130: far under |
| record-field (P1) | 3,654 · 3,849 · 3,817 | 1,190 · 1,196 · 1,222 | about 1,190: met |

\* The base pair 4ce95931 predates the zero-heap fix, which lives in records, so its alloc rows are the regressed
ones. The fixed base is the coordinator's 2,123 and 15,856.

**alloc-map2, a named defect in U2, not fixed in this pair.** `(count {:a i :b i})` is not served on this pair, and
neither is `cm` in the allocation test. The let-bound map read by a known callee is served. Cause not yet
re-derived. My hypothesis, unverified: the map literal's keys/vals slots reach the pre-pass in a form `dvw_agg`
does not take, such as an INT32 box around the list, which `il_copy` already handles. The next kernel build carries
the fix after an IR check. The rule allows no rebuild for it in this unit.

**Note on kw-lookup (coordinator, 6 PM ET).** The pair's 1.22 ns kw-lookup is THE IN-FRAME VIEW serving `(:b m)` from
the frame's own literal `{:a 1 :b 2 :c 3}`. It is not a faster keyword lookup. P1's row for a real map is
record-field's 1,190–1,222 ns.

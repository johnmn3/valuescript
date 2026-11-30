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
    stay as they are, because slots are unique per form. The map comes from `il_lfscan`, is built from the root's
    own IR and lives only for `il_root`'s walk.
  - Anything else keeps today's call exactly.
- **Not in this pair: protocol-mono.** Its impl lives in the deftype's method table, which is not a template at
  the pre-pass. That proof needs the type table (U1) to name the constructor's type and the impl's body. It is
  reported, not built.
- **Changes** (`program_runtime.vs`, THE INLINER's section only, no `dvw_*`):
  - `il_pure` and the new `il_tname`;
  - `il_copy` gains `bnd`; its root callers pass 0;
  - `il_call` gains `sub` and the local-callee path, its tail moved into the new `il_splice`;
  - new `il_subwalk`, `il_argname`, `il_lfkey` / `il_lfn` / `il_lfok` / `il_lfscan`;
  - `il_root` sets and clears the map (var key 01 "ilv", unused before);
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

## The build (P4b runs it, once, after both parts read "ready")

1. `scripts/dsl-port-gate program-runtime` must print `EMITTED … 1/1`.
2. `/home/user/bin/vsbuild build <tree> --kernel --link <work>`, in the background with a 2-hour job timeout. Kill
   line: 2 × (kernel-rebuild 1,236 s + link 1,500 s).
3. On the pair:
   - both parts' tests;
   - `vs run --workers 4` on par_ordered_steps_test (27/0) and par_light_steps_test (18/0);
   - each part's rows, 3 processes a side through `/home/user/bin/probe`, loadavg in each receipt.

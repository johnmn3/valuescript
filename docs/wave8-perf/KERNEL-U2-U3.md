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

(P3 writes this part: the proofs for closure-call, hof-call and protocol-mono, their hand gates, tests and expected rows.)

**U3: not ready.**

## The build (P4b runs it, once, after both parts read "ready")

1. `scripts/dsl-port-gate program-runtime` must print `EMITTED … 1/1`.
2. `/home/user/bin/vsbuild build <tree> --kernel --link <work>`, in the background with a 2-hour job timeout. Kill
   line: 2 × (kernel-rebuild 1,236 s + link 1,500 s).
3. On the pair:
   - both parts' tests;
   - `vs run --workers 4` on par_ordered_steps_test (27/0) and par_light_steps_test (18/0);
   - each part's rows, 3 processes a side through `/home/user/bin/probe`, loadavg in each receipt.

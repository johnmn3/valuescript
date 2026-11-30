# kernel-next: the NEXT shared kernel pair. The combined change list, frozen before the build (NOT started)

Branch `perfc/kernel-next`, cut from `perfc/kernel-u2-u3` @ 87b1f62cb61a (pair d58d46948b66abf1's tree) and merged with
`origin/perfc/p1-oneshot` (the merge was clean). Then integration @ 4b7953317bd8 was merged too; it touched no kernel or
corpus file. The coordinator decides when it builds: John decides whether
kernel-u2-u3 lands first or this pair replaces it. P4b runs the build, once, after every part reads "ready".

## Part A: THE IN-FRAME VIEW serves the lowered map literal. Seat P4b. Section: `dvw_*` of `program_runtime.vs`

- **Root cause, measured on pair d58d46948b66abf1** (`bin/vs compile --debug` of `cm`, then `wasm-objdump`):
  - A map literal holding a symbol or a call is lowered by the analyzer to `(vs.core/rt-kvmap-own [k0 v0 k1 v1 …])`
    (analyzer.vs:586 → `lu-literal-form` :20771).
  - `cm`, `(count {:a i :b i})`, calls `rt-kvmap-own` ×2 and then `vs.core/char-count`.
  - `dvw_agg` took only an IRVector or an IRMap, so it returned 0 for that call. That is the one red pin of
    `destructured_view_alloc_test` (9/1) and alloc-map2's miss.
- **The change, in `dvw_*` only:**
  - `dvw_kvl` recognises the `rt-kvmap-own` call over a vector of alternating keys and values: an even count, distinct
    keyword-literal keys.
  - `dvw_k`, `dvw_item` and `dvw_key` read the field count, the items and the keys of all three aggregate shapes;
    `dvw_items` is gone.
  - `dvw_core` also matches `vs.core/nth` and `vs.core/get`.
  - **Closed before the build (7:0x PM ET):** a keyword read `(:k m)` reaches the pre-pass as
    `(get m :k [d])`, an IRCall whose callee is an IRSymRef with the bare name `get`.
    - Source: analyzer.vs:4003 `(make-call-node (make-var-node (__vs-internId "get") "get") …)`; ir.vs:447 makes
      op "var" an IRSymRef.
    - `dvw_core` already matches `get` (n = 3). The `vs.core/prog--get--2` in `km`'s module is THE LINK's member
      for `get`/2, not the IR name.
    - So no other name is needed. The `vs.core/nth|get` arms stay as a guard; they cost nothing when unused.
    - `km` was built on pair d58d4694 only because its map came through `rt-kvmap-own`, which Part A now serves.
    - The analyzer path that turned `(:k m)` into a callee whose head is a keyword literal is never taken, so
      `dvw_site`'s keyword-invoke arm is dead code.
  - Nothing else changes: the escape rule, the let-bound and direct rules, and the call site in `clobox`.
- **How it meets Part B:** Part B changes what `rk_kvmapown` builds, not the IR call. `dvw_*` runs in the pre-pass
  before emission, so a served literal is never handed to `rk_kvmapown`. An escaping literal is built by Part B's
  one-shot path, exactly as it would be without Part A.
- **Port gate:** `bench/perfc/runs-2026-11-30/kn-port-gate.txt` (recorded below when it finishes).
- **Expected:**
  - alloc-map2 under 15,856 ns: the served shape, toward the 1.2 ns that alloc-vec2 reached;
  - `destructured_view_alloc_test` 10/0;
  - `destructured_view_test` 40/0.

**Part A: ready (P4b)** — 6:2x PM ET. Port gate on the combined module (Part A + Part B's `rk_kvmapown`): `DSL-PORT program-runtime EMITTED … defns=3136/3136 … 1/1` (`kn-port-gate.txt`).

## Part B: THE ONE-SHOT LITERAL, `rk_kvmapown`. Seat P1

Spec, tests and receipts: `docs/wave8-perf/P1-ONESHOT-STAGING.md` Part 1. Pin: `oneshot_literal_test`. Expected
where a literal is still built: alloc-map2 about 9,500 ns with at most 14 allocations; record-new about 12,500 ns
with at most 17. **Part B: ready (P1)**, per P1-ONESHOT-STAGING.md:63.

## Part C: THE ASSOC STAGING, `hamt.vs` `hm_assoc_off` and `thread_word.vs`. Seat P1

Spec: P1-ONESHOT-STAGING.md Part 2, with rule 12's four conditions. Pin: `assoc_staging_scratch_test`.
**Part C: ready (P1)**, per P1-ONESHOT-STAGING.md:115.

## The build: P4b, once, on the coordinator's word

1. `scripts/dsl-port-gate program-runtime`: EMITTED 1/1.
2. `/home/user/bin/vsbuild build <tree> --kernel --link <work>`, with a 2-hour job timeout.
3. On the pair:
   - every part's pin: destructured_view_test, destructured_view_alloc_test (VS_TALLY_STATS=1),
     oneshot_literal_test, assoc_staging_scratch_test;
   - the previous pair's pins: inliner_callee, xxh3_thread_workspace, p1_generic_paths, zh_bare_source;
   - attestation_test 82/0 and meter_input_test 124/0;
   - `--workers 4` on par_ordered_steps (27/0), par_light_steps (18/0) and auto_par_scan (47/1).
4. Rows, three processes a side against pair d58d46948b66abf1:
   - probe v0/w0;
   - alloc-vec2, alloc-map2;
   - record-new, record-field, kw-lookup;
   - closure-call, hof-call.

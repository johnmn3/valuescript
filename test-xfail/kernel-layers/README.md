# Kernel layers — expected-fail tests (L01)

Implements the L01 plan §2 (constraints
C1–C23) for the two audit gaps JIT-01 (fixed/variadic arity dispatch) and
JIT-02 (closure `set!` cells). 8 files, one test per constraint group, each
self-contained (every `vs test` file compiles as its own program, so helpers
are defined per file, not shared).

## Why test-xfail/

These tests assert the VSv1/Clojure contract from the gap doc §6. On current
code most of them FAIL by design — that is the point: each failing test proves
its gap (`va_call` packs every call to the rest arm's count before THE LINK
sees it; `w5-emit-mkclo` captures by value at creation). They live in
`vs/test-xfail/` — a sibling of `vs/test/`, NOT under it: `vs test` discovers
`*.vs` recursively, so expected-fail files under `vs/test/` would turn the main
suite (and `vs/.vs-test-receipt.json`) red. They move to `vs/test/vs/` when
green (the two relocated ones under their original names
`jit_arity_dispatch_test.vs` / `jit_closure_capture_test.vs`; the three new
ones as `jit_reader_probes_test.vs`, `jit_value_paths_test.vs`,
`jit_closure_cells_more_test.vs`).

Run them with the test-dir override (from `vs/`):

```
VS_TEST_DIR=test-xfail/kernel-layers bin/vs test
```

On a scratch gen-1 (the leg that sees the port edits, master plan §5):

```
bash toolchain/chain <scratch> cut gen1   # from vs/, after L00 lands
VALUESCRIPT_PATH=<scratch>/gen1.wasm VS_TEST_DIR=test-xfail/kernel-layers bin/vs test
```

## Status key (per file header)

- **FAILS TODAY** — asserts the VSv1/Clojure contract; fails on current code for
  the documented reason. Turns green when the gap is fixed in
  `src/vs/kernel/wasm/program_runtime.vs` (+ the `boot.vs` link rule for C7's multi-arity var call; the single-arity
  var call is `va_varpack`, compile time).
- **PASSES TODAY (contract guard)** — passes now; guards the fix against
  regressing what already works (variadic reach C3, the arity error's
  catchable shape C5, self-calls C8, the sibling slot-aliasing shape C23).

## Files

- `kl_c2_arity_dispatch_test.vs` — relocated `vs/test/vs/jit_arity_dispatch_test.vs`;
  C1 (fixed arm wins at its count) + C4 (N = F runs the rest arm with a nil
  rest), over the arity sets Clojure accepts: `pad-one-short-variadic-first` (kept) and, round 5, `legal-*` (a fixed arm
  wins at its own count whichever order the arms are written in, the rest arm takes the counts above, a count below
  every arm is an ArityException, through a value and apply). The six rows whose set Clojure refuses left for
  `test-xfail/jit-backend/` (C8).
- `kl_c2_reader_probes_test.vs` — the reader's probes
  (evidence-ten-readers.md:1758-1783); C1, C3 (reach guard), C4 (the 0-arity shape). The two C2 probes (a fixed arm above the
  rest arm's count, `fixed-above-rest-count`, and the wide 9-param shape, `wide-fixed-beside-rest`) assert a set Clojure refuses: they are
  compile-refusal rows (`test-xfail/jit-backend/`, C8); the legal wide shapes are `kl_c2_wide_arms_test.vs`.
- `kl_c2_value_paths_test.vs` — C5 (the catchable `clojure.lang.ArityException`,
  class + `Wrong number of args (N) passed to` prefix, static and value/apply
  arms), C6 (let-bound value, apply, mapv, reduce), C7 (`((var f) …)` /
  `(#'f …)` dispatch by count), C8 (self-call arms). Measured on the committed
  builder: `FAIL (3 passed, 6 failed)` — the 3 passes are the guards
  (`arity-error-no-arm`, `arity-error-count-in-message`,
  `self-call-same-rest-arity`), the 6 failures `self-call-other-arity`, the four
  C6 deftests and `var-call-fixed-and-rest`.
- `kl_c2_var_rest_packs_test.vs` — C7 `var-call-rest-defn-packs`: `(#'r2 1 2)`.
- `kl_c2_var_arity_error_test.vs` — C5 `arity-error-through-value-and-var`:
  `(#'fv 1)`.
  These two are separate files because each trips RUN-TRIP on the committed
  builder (a trip no `try` catches) and **a trip kills the whole program, so one
  trip anywhere walls every deftest of its file**. The first round's note that
  an `is` placed LAST "so the earlier assertions report first" was wrong:
  measured, `kl_c2_value_paths_test.vs` read `WALLED(run: form 89
  kl-c2-value-paths-test/r2)` with no per-deftest record at all. Each trip-prone
  deftest now walls only its own file (`WALLED(run: form 9 …/r2)`, `WALLED(run:
  form 75 …/fv)`), and the other nine deftests report FAIL/PASS.
  **Post-integration (2026-10-13, measured on the integrated builder 6387fc254,
  which carries the round-2 ports):** `kl_c2_var_arity_error_test` and
  `kl_c2_value_paths_test` still walled at `fv` (`WALLED(run: form 75 …/fv)`, `form
  87 …/fv`), and the trap was not where the first rounds placed it. `(#'fv 1)` and
  `(#'fv 1 2 3)` read `RUN-TRIP form <k> user/fv`: the var is `rt-var-of-fn` →
  `fnval` → `clo0 "user/fv"`, a CLO whose cid is the name leaf, applied through the
  chain `invoke.d<k>` — NOT a funcref ROW, so `lk_rowfill`'s named-row rule never
  sees it. `invoke.d1` / `d3` of the linked probe held no arm for the leaf
  (`masplit` had renamed the rest arm to the private leaf `0x01"va"user/fv`, and
  no def of `user/fv` sits at arity 1 or 3), and the chain's wall `local.get 0 ·
  throw 0` threw the name. The fix is the producer, `boot.vs` `lk_clofill`: for a
  value leaf the link resolves nowhere, a rest-pack arm over its rest arm when
  `p-1 <= k` (`lk_restdef`), else the arity-error arm when the program defines the
  name at other arities (`lk_pnamed`); the static (`va_call`) and value
  (`sv_afn`) paths were already right and are unchanged. The expected run on a
  builder that carries it is `files=8 pass=8`. Still unserved (named, not hidden):
  a var call with four or more arguments (`calln` → `arity_throw` for a name CLO),
  and a name whose every arm is wide (`0x01"wa"` leaves only).
- `kl_c2_wide_arms_test.vs` — C2/C6, audit B2 (round 2): the WIDE fixed arms (eight
  or more params) alone, and (round 5, audit M2) beside a rest arm whose required count is at least the arm's (the
  sets Clojure accepts: `legal-*`), through the name and through the
  fn's value, one wide arm or two on one name; an exactly-eight-param arm whose
  body mints no closure. Every call that may throw is wrapped in `try`, so a wrong
  answer is a failed assertion of its own deftest, not a trip that walls the file.
  Committed builder: `FAIL (2 passed, 9 failed)` — the two passes are the static
  no-rest guards (`wn`, `wn8`: green on the old kernel, an ArityException after
  the round-1 port).
- `kl_c1_closure_cells_test.vs` — relocated `vs/test/vs/jit_closure_capture_test.vs`;
  C9–C12 (the reader's four closure shapes). Deftest names kept.
- `kl_c1_closure_cells_more_test.vs` — C13 (fn-param cell), C14 (reify method
  body), C15 (loop body / loop-iteration closure), C16 (loop binder across
  recur), C17 (apply / HOF travel), C22 (escaping closures — the cell outlives
  the frame), C18 (two cells, catch binder), C23 (sibling slot-alias guard);
  and the audit-B1 addendum: `cell-local-callee` (a cell local in callee
  position reads the fn the cell holds) and `user-reset-of-cell-local-guard`
  (a program's own `(reset! a v)` on a cell local, green today, guards the
  pass order cb_derefwrap-then-cb_setrewrite).

## Corrections vs the first-round plan (2026-10-12, measured)

- **D2d** (corrected twice). The first-round comment ("Clojure throws ArityException ... after the fix this file walls here") was wrong
  (audit new_defects #3), and its first correction, `(is (= :variadic (c2-pad-no-one 1)))`, was ClojureScript's answer, not Clojure's: JVM
  Clojure 1.12.0 REFUSES `(defn c2-pad-no-one ([x y] :fixed) ([x & xs] :variadic))` at compile time ("Can't have fixed arity function with
  more params than variadic function", measured 2026-10-14). L12 C8 (ruling): a user namespace refuses it, so D2d and every
  other row over a set Clojure refuses is a compile-refusal row now (`test-xfail/jit-backend/compile_refusals_test.vs`,
  `probe-arity-refusal.sh`); the dispatch rows are restated over the sets Clojure accepts (round 5, audit M2: `legal-*` here and in
  `kl_c2_wide_arms_test.vs`).
- **The two-leg wasm-leg/js-leg harness** (`docs/test-plans/jit-test-plan.md`
  §C1) does not exist at HEAD — no JS arm; `vs test` IS the wasm leg.
- **Three shapes the audit named untested** are now tested: the fn-param cell
  (C13), a closure that both captures a cell and travels through apply/HOF
  (C17), and the escaping-closure shapes that distinguish a slab-resident cell
  from a frame slot (C22).
- **The arity-error message tail is not pinned**: the tests assert the class
  `clojure.lang.ArityException` and the prefix `Wrong number of args (N)
  passed to` (Clojure's wording; the repo's tail `passed to a fn` diverges
  from Clojure's with no ruling on record — master plan §2 rule 5).
- **C8 `self-call-other-arity`** (changed by the first round, kept): the plan's
  `(is (= [0 1 2] (sc 0)))` was today's output (R5), the same raw-rest defect as
  JIT-01 — `r` bound to the bare 2. Clojure binds a rest parameter to a seq, so
  the contract is `[0 1 '(2)]`; the test asserts that. Measured in the test
  comment: `(= r 2)` true, `(= r (list 2))` false through `(sc 0)`.
- **Moved by the fix round**: `var-call-rest-defn-packs` and
  `arity-error-through-value-and-var` left `kl_c2_value_paths_test.vs` for their
  own files (the RUN-TRIP wall, above). The expected run is now `files=8` (the round-2 wide-arm file).

## Receipts ledger (round-2 audit M2)

Twelve of the work's first fifteen commits carry no receipts in their body. They
cannot be rewritten (pushed history), so this section records, per commit, what
it changed and the measurement that covers it NOW. "Committed builder" is
`vs/src/vs/kernel/wasm/valuescript.wasm` baked from `fc45a5aa3`: it contains none
of this work's port edits, so `vs test` against it observes the OLD kernel, and
every green the port is meant to produce is **unobserved** - no gen-1 exists
(the chain is not run from this work; L00 owns it). What is measured is: the red
side (the old kernel's answers), the transpile + mirror identity of the ports
(`dsl-port-gate`) and the import DAG. Nothing below claims a FAIL->PASS.

(Round 5 note, L12: the per-file counts below are the round-2 receipts. `kl_c2_arity_dispatch` and `kl_c2_reader_probes` lost the rows over
sets JVM Clojure refuses (C8) and gained the legal ones; the committed builder now reads `kl_c2_arity_dispatch (6 passed, 0 failed)`,
`kl_c2_reader_probes (5 passed, 0 failed)`, `kl_c2_value_paths (9 passed, 0 failed)`, `kl_c2_var_arity_error (1 passed)`,
`kl_c2_var_rest_packs (1 passed)`, and `WALLED(compile rc 77: V 15 0 3313 vs.jit-wasm/emit-gap) kl_c2_wide_arms` (measured 2026-10-14 ET).)

Measurements (this work, round 2, committed builder, `VS_TEST_DIR=test-xfail/kernel-layers`):

- before round 2 (`2badb6ed7`): `kl_c1_closure_cells_more (2 passed, 12 failed)`,
  `kl_c1_closure_cells (0 passed, 4 failed)`, `kl_c2_arity_dispatch (1 passed, 6 failed)`,
  `kl_c2_reader_probes (1 passed, 6 failed)`, `kl_c2_value_paths (3 passed, 6 failed)`,
  `WALLED kl_c2_var_arity_error`, `WALLED kl_c2_var_rest_packs`; `VS-TEST: files=7 pass=0 fail=5 walled=2`.
- after round 2 (tip `df9da1017`+, same committed builder): `kl_c1_closure_cells_more (2 passed, 16 failed)`,
  `kl_c1_closure_cells (0 passed, 4 failed)`, `kl_c2_arity_dispatch (1 passed, 6 failed)`,
  `kl_c2_reader_probes (1 passed, 6 failed)`, `kl_c2_value_paths (3 passed, 6 failed)`,
  `kl_c2_wide_arms (2 passed, 9 failed)`, `WALLED kl_c2_var_arity_error`, `WALLED kl_c2_var_rest_packs`;
  `VS-TEST: files=8 pass=0 fail=6 walled=2` (the old kernel; the only change is the
  new reds: +4 in closure_cells_more, +the wide-arms file).
- gates at the tip: `dsl-port-gate boot slab-io vars program-runtime closures` -> `DSL-PORT: 5/5 identical`
  (program-runtime 234192 B sha256=8b8dbebaf2f0ec8c349d50347ea6268e5ea47e76d4650f144b04b42b1b70687a);
  `python3 vs/scripts/check-import-dag` -> `-> FAILED (FLAGS)`, the single line
  `toolchain/bake-cut assembles with [... '--enable-multi-memory']` (L00's file, section 3 (d)).

| commit                                                | what it changed                                                                                                                                                                                                                                                                                                          | measurement that covers it now                                                                                                                                                                                                                                                 |
| ----------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `a927b6810` (Toby)                                    | the five red-by-design test files (JIT-01/02)                                                                                                                                                                                                                                                                            | carried its own FAIL/WALLED lines (the only first-round commit with receipts); superseded by the "before" line above                                                                                                                                                           |
| `bbd8d2f8d`                                           | C1 closure cells ported (`cb_setwalk`, `cb_sym`, `cb_setrewrite`, `cb_wrap_child`, `cb_derefwrap`, `cb_cellbox`, `cb_boxfnparams`, `cb_paramwrap`, `cb_slots`, `cb_binds`, `cb_atom`, `cb_recurwrap`, `cb_walk` cells parameter, `clobox` cells) and the C2 helpers (`fa_key`, `vn_key`, `fw_key`, `va_leaf`, `wa_leaf`) | transpile+identity: `dsl-port-gate program-runtime` IDENTICAL (tip). Behaviour: unobserved. Defects found in it by round-2 audit/reading: IRRecur double visit (B1, fixed 326a2f1a4), interop args (M4, fixed 858c66ea1)                                                       |
| `7651c89cc`                                           | C2 static path: `masplit` registers `fa:`/`vn:`/`fw:` and renames the rest/wide arms; `va_call` checks them                                                                                                                                                                                                              | transpile+identity as above. Defects found in it: the `fa:` bit test used `wasm/and` (bitwise) and never fired for N >= 1; `va_call` returned before the wide test; 8-param closure-free arm renamed but not re-framed; one `fw:` count per name (all four fixed in 2f2291ea0) |
| `b590ef75a`, `aafc588f3`, `84db63e61`                 | C2 value path: `sv_fix` `make-arity-fn`, `sv_mfv`/`sv_afn` (re-applied; one extra paren removed that broke the transpile)                                                                                                                                                                                                | transpile: the gate's DSL-PORT lines above (a TRANSPILE-FAILED would show there). Defect found: no `fw:` entries, built only when `fa:` non-empty (fixed in 2f2291ea0)                                                                                                         |
| `ff600a007`                                           | `boot.vs` `lk_rowfill` named-row rule over the private `0x01"va"` leaf (`lk_va_leaf`)                                                                                                                                                                                                                                    | `dsl-port-gate boot` IDENTICAL (tip). Serves MULTI-arity names only; the single-arity var call is `va_varpack` (532adff30)                                                                                                                                                     |
| `3ff19528a`                                           | `masplit` registers `va:`+public name; C8 `self-call-other-arity` expectation corrected to `[0 1 '(2)]` (the plan's `[0 1 2]` was today's raw rest)                                                                                                                                                                      | test side: `kl_c2_value_paths (3 passed, 6 failed)` before/after round 2 (unchanged by it). Plan C8 text: the correction is in the test and in the "Corrections" list above                                                                                                    |
| `92fec7d7e`                                           | the five mirrors regenerated (dsl-emit text); `interpreter` dropped from `dsl-port-gate`/`check-import-dag` lists; self-test control retargeted to vars; `interpreter.wat` deleted                                                                                                                                       | gates: 5/5 identical; check-import-dag red only on FLAGS (above). `interpreter.wat` retirement line: not written, no `.vs-retired-surfaces` exists (L17's, sub-plan section 6)                                                                                                 |
| `ed53778bc`                                           | `docs/import-dag.md` measured block (`--write-doc`)                                                                                                                                                                                                                                                                      | `check-import-dag` no longer reports DOC; 402 imports unchanged by round 2                                                                                                                                                                                                     |
| `445338298`                                           | `check-import-dag` self-test `with_import` regex for the one-line mirrors                                                                                                                                                                                                                                                | the self-test's controls: see the audit (every control read red, none vacuous); its first step fails only on the same FLAGS line                                                                                                                                               |
| `6daf05c3e`                                           | merge of the design tip                                                                                                                                                                                                                                                                                                  | n/a                                                                                                                                                                                                                                                                            |
| `1f07245cc`, `ff9ef95fc`, `2badb6ed7` (round 1 fixes) | `cb_derefwrap` before `cb_setrewrite`; `host_interop_g3_test` reads the port; one RUN-TRIP deftest per file                                                                                                                                                                                                              | carried receipts; B1's mirror was left stale until `df9da1017`                                                                                                                                                                                                                 |

Round-2 commits and what each could and could not observe:

- `326a2f1a4` B1 (IRRecur visited once): red side on the committed builder only; green unobserved.
- `2f2291ea0` B2 (wide arms, and the bitwise-`wasm/and` defect): `kl_c2_wide_arms (2 passed, 9 failed)`; the 2 passes are the no-rest static guards.
- `532adff30` B3 (var call of a single-arity rest defn): `WALLED kl_c2_var_rest_packs` on the old kernel.
- `858c66ea1` M4 (interop receiver/argument): `kl_c1_closure_cells_more (2 passed, 16 failed)`.
- `df9da1017` M1 (mirror): `5/5 identical`.
- the toolchain commit M5 (`wat-roundtrip` default list): `bash -n` only.

Gap moved by the work, as measured: none that a green shows. JIT-01 and JIT-02 are
"closed in source" (the port + its mirror carry the rewrite and the tests state the
Clojure contract); "closed in an artifact" needs `chain cut` + a gen-1 and the
eight files at `files=8 pass=8`.

## Post-integration fix receipt (L01 fix agent, 2026-10-13)

Source commit `b0e0cf2e3` (`boot.vs` `lk_clofill`: `lk_restdef`, `lk_pnamed`, `lk_shape` kind 3; `boot.wat` regenerated).
Observed on a scratch cut baked from that tree (`bash toolchain/bake-cut`: `BAKE-CUT: … cut.wasm 2229687 B sha256
9d84e612f26b11d80296f9a9deeccbef68efd20af8cee48dc057aff7edbbd0a4`), probes compiled through it (the cut has no core, so it cannot
run a `try`; the chain arms are read from the emitted module) — the chain `invoke.d<k>` arms keyed by the leaf `user/fv`:

|             | before (integrated builder 6387fc254)      | after (scratch cut)                                                                               |
| ----------- | ------------------------------------------ | ------------------------------------------------------------------------------------------------- |
| `invoke.d0` | none; the wall `local.get 0 · throw 0`     | `i32.const 0 · call rt-arity-throw`                                                               |
| `invoke.d1` | none; the wall                             | `i32.const 1 · call rt-arity-throw`                                                               |
| `invoke.d2` | `local.get 2 · local.get 3 · call user/fv` | the same                                                                                          |
| `invoke.d3` | none; the wall                             | `local.get 2 · local.get 3 · call rest:new · local.get 4 · call rest:conj · call 0x01"va"user/fv` |

`(defn f2b ([a] :one) ([a b c & r] …))`, count 3 = the rest arm's fixed count: `local.get 2 · 3 · 4 · i32.const 0 · call 0x01"va"user/f2b`
(a nil rest); count 2: the arity error. Running `((vs.core/rt-var-of-fn "user/fv") 1 2 3)` exits 0 on the cut (rc 1,
`RUN-TRIP form 1 user/fv`, on the integrated builder); `… 1)` throws the ArityException (the cut's own `leg!trip` then fails
printing the throwable map for want of a core) where the integrated builder threw the name. The eight files on a gen-1 that
carries it are the coordinator's chain leg.

## Graduation (2026-10-16, graduation sweep, landed builder 9706ad34)

`VS_TEST_DIR=test-xfail/kernel-layers bin/vs test` → files=8 pass=7
fail=0 walled=1. The seven green files graduated to `vs/test/vs/`:
`kl_c2_arity_dispatch_test.vs` → `jit_arity_dispatch_test.vs`,
`kl_c1_closure_cells_test.vs` → `jit_closure_capture_test.vs`,
`kl_c2_reader_probes_test.vs` → `jit_reader_probes_test.vs`,
`kl_c2_value_paths_test.vs` → `jit_value_paths_test.vs`,
`kl_c1_closure_cells_more_test.vs` → `jit_closure_cells_more_test.vs`,
`kl_c2_var_arity_error_test.vs` and `kl_c2_var_rest_packs_test.vs`
under their own names (no plan-named destination).

`kl_c2_wide_arms_test.vs` STAYS: its compile walls deterministically
on the landed builder — `WALLED(compile rc 77: V 15 0 3345
vs.jit-wasm/emit-gap)`, identical on the directory run and a solo
re-run. The file compiled on the era builder (it read FAIL 2/9
there); the landed builder's emit validation refuses its wide-arm
shapes before any assertion runs. First error recorded in the
graduation sweep of 2026-10-16.

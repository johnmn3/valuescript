# JIT backend — expected-fail tests

Lane L12, two rounds. Round 2 files (C1-C3, C7, C10) are in the second
table below (`vs/test/vs/jit_call_head_test.vs`, the C3 literal/computed-head half, passes on the landed builder and so lives there). Unit `L12-callmethod` of work L12: no L12 constraint C1-C10 names
it. It serves **L00's done bar — artifact freshness** (`vs/scripts/check-artifact-freshness`, rule 4: no stale kept
member), measured `kept=80 kept-changed=1 -> STALE`, the member `vs.core/async-to-array`.

**Moved (EM0 landing A, 2026-10-19 ET).** `letfn_outer_capture_test.vs` now live in `vs/test/vs/`: they PASS on the builder landing A lands (fixed point `60ae551b`, chain from `a5e3038b8`; read on its candidate gen-2 `f8c470d8`: 6/0). The table below is their history.

## Why test-xfail/

These files assert the contract the producer change delivers and fail (or wall) on the landed builder by design. They
live in `vs/test-xfail/`, a sibling of `vs/test/`, so the main suite stays green; they move to `vs/test/vs/` when green.

```
VS_TEST_DIR=test-xfail/jit-backend bin/vs test                                   # from vs/
VALUESCRIPT_PATH=<generation>.wasm VS_TEST_DIR=test-xfail/jit-backend bin/vs test    # a builder carrying the emitter change
```

## Files

| file | status on the landed builder | gate |
|---|---|---|
| `call_method_fn_value_test.vs` | WALLS: `RUN-TRIP form … call` (h.c1 has no `call` ground row; the wide arm throws IllegalArgumentException) | `(.call f this a …)` on a fn value answers `(f a …)` |
| `probe-no-hc-import.sh` | FAILS: `async-to-array` record has 2 `call <h.c1>` | the generation's record for `vs.core/async-to-array` calls no h.c0/h.c1/h.c2 and validates (the freshness contract: DROP_HC keeps a member only if no record calls them) |
| `letfn_outer_capture_test.vs` | WALLS: `invalid module: lfn…: type mismatch: expected i32, found f64` (main a4d410914, 2026-10-17 ET); compiled alone, a letfn reading a deftype field gives `unknown local 4`, and one reading a let binding validates and answers the wrong local (`0` for `[:x :x]`). JVM Clojure 1.12.0: 6/6 | a letfn fn that reads an enclosing local (a fn argument, a let binding, a method's field or argument) answers it: the kernel's LETFN HOISTING (`program_runtime.vs` `$lf_ok`) checks the captured slots only when `$w4co` answers a kernel vector, never when it answers a FORM — JIT-12, owned by L20 (the L20 plan C8). **PASS 6/0 on L20's scratch builders** (gen-1 `0acfc4d8` and gen-2 `e4ce3634` / `ea79082e`, branch `work-L20-vs-hot-path`, 2026-10-17 ET; `analyzer.vs` `vs-letfn-hoistable` + `$lf_ok`'s FORM arm); it moves to `vs/test/vs/` with the landing that carries them |

The probe is a documented command, not a `vs test` file: it compiles one window of `core.vs` with a builder (the chain's
`compile pair` step) and reads the record's module with `wasm-objdump`. A builder carries the emitter change only from
generation 2 on (the cut holds the frozen pair's emitter; generation 1 compiles `jit_wasm.vs` with it).

## Round 2 files (JIT-03..11)

| file | constraint | status on the landed builder (integration 49be59d30) | gate |
|---|---|---|---|
| `nested_multi_arity_test.vs` | C1 / C2 (JIT-03) | WALLS: `compile rc 77: V 8 0 2977 vs.jit-wasm/emit-gap` | a multi-arity `defn` under when/if/let/do or inside a defn body compiles and answers `[1 2]`; the fix is `$masplit_deep` / `$masplit-all` (program_runtime.vs, called by boot.vs `e4_emit`), reached by a builder cut from this branch |
| `probe-call-head-nil.sh` | C3 (JIT-04) | FAILS: a one-form file `(nil 1)` compiles (rc 0) on the landed builder; PASSES on a builder carrying analyzer.vs `vs-analyze-list`'s `(nil? head)` arm (member-link leg: `X 2 0 2753 Can't call nil`, rc 75) | `(nil 1)` is refused at compile time with "Can't call nil" |
| `probe-gap-names.sh` | C2 (JIT-03) | FAILS on the landed builder: `vs -e` rc 77, `V 0 0 2897 vs.jit-wasm/emit-gap` and no `G` row; expected PASS on a builder cut from this branch (boot.vs `print_g`) | a gapped top-level form prints `G <form> <kind> <def name>` after its V row |
| `closure_width_test.vs` | C7 | WALLS: `vs -e` rc 77 `vs.jit-wasm/emit-gap` on the 5-capture immediately-applied shape | closure widths 5, 6, 8, 12, 16 answer |
| `probe-validate-jit-tests.sh` | C7 gate line | prints `BAD <file>` per JIT test whose module `wasm-validate` refuses | `PROBE-VALIDATE: <n> files, 0 bad` |
| `jit_closure_width_dsl_test.vs`, `jit_closure_width_invalid_test.vs` | C10 | moved here from `vs/test/vs/` (red by design: DSL-backend capc>4 gap; NF2b invalid module) | the C7 width fix |
| `jit_perf_gate_test.vs` | C4 (JIT-06) | **GRADUATED 2026-10-17 (landing chain 2) -> `vs/test/vs/jit_perf_gate_test.vs`** — FAILS (red by design) on a builder without the rung: P1-P6 medians 11.6x-29.9x the 11.27 ms reference against the plan's 3x bound (measured 2026-10-14, box load 4-9); three guards (long overflow throws, a long sum exact past 2^53, the sum's class is Long) are green and pin the Clojure semantics an inline arm must keep | `p1-within-3x` .. `p6-within-3x`: value assertion kept, median of 3 within 3 x 11.27 ms |
| `protocol_dispatch_bench_test.vs` | C5 (JIT-08) | WALLED(run trap) (red by design): one run of 1M protocol calls on a deftype is 10531 ms against 187 ms for a direct fn call, 56x (the rule's bound is 2x); the second million traps in `vs.core/prog-h-vs-type` (core.vs) | `protocol-dispatch-within-2x-of-direct` |

## Round 3 files (the hoist divergence)

| file | constraint | status on the landed builder (integration ff12dd322) | gate |
|---|---|---|---|
| `nested_defn_branch_test.vs` | C1 (JIT-03) | red by design: a defn under a branch that does not run is bound (`$def_hoist` lifted it); multi-arity under `when false` also gaps (rc 77). JVM Clojure 1.12.0: 5 tests, 10 assertions, 0 failures (measured 2026-10-14) | unrun branch / cond / case / and / or / fn body leave the var unbound; a branch that runs binds it and its fn answers by name |
| `nested_defn_straight_test.vs` | C1 | green on any builder that links nested defns (a guard: the straight-line chain keeps the hoist). JVM: 3 tests, 7 assertions | let / do-in-def / loop bodies answer by name |
| `probe-nested-defn-direct.sh` | C1 | FAILS: pv1 pv2 pv4 pv5 hoisted to program defs, MULTI compile rc 77; `PROBE_WRONG=1` adds `pw1` (a capturing straight-line def, var-routed): the direct half detects a wrong classification | straight-line = a program def (`user/<name>` in the `.names` file), branch / fn-body nested = none |

## Round 4 files (the unbound-var call arm of THE LINK)

| file | constraint | status on the committed builder (and chain18's gen2, c66ea817b) | gate |
|---|---|---|---|
| `unbound_call_test.vs` | C1 (JIT-03) | WALLED(run: form 108 vs.jit-backend-unbound-call-test/uc-zz) on both builders (measured 2026-10-14) — the call of a declared, unbound name throws the NAME, a trip no `try` takes. JVM Clojure 1.12.0: IllegalStateException "Attempting to call unbound fn: #'<ns>/uc-zz" at every arity | the catchable IllegalStateException with that text at 0 / 1 / 7 args. On the next builder carrying this commit (a landing's by-form build, or a session build of the edited sources), from vs/: `VALUESCRIPT_PATH=<builder> VS_TEST_DIR=test-xfail/jit-backend bin/vs test -v unbound_call` and `... -v nested_defn_branch` |
| `nested_defn_branch_test.vs` (`unbound-call-throws-before-the-branch-runs`) | C1 | WALLS on the committed builder (measured 2026-10-14): `compile rc 77: V 9 0 3041 vs.jit-wasm/emit-gap` (multi-arity under `when false`); on a round-3 builder without round 4 the calls trip `RUN-TRIP form <k> <ns>/hz1` | the same error for hz1 hz2 hc3 hz4 before their branches ran |

Both builders-with-the-port legs belong to a generation carrying program_runtime.vs `$hb_lift` / `$lf_child_cd` (round 3) and boot.vs `$lk_unbound_fi` (round 4).

## Round 5 files (the rounds-2/2b audit: B1, M1-M6, nits)

Files from earlier rounds the table above did not list: `nested_defn_capture_test.vs` (C1: a capturing nested def stays in its frame and is
called through its var, `rd:`; 7 tests), `probe-arity-refusal.sh` (C8: the 15 refusal rows and the legal guards, now with the `--vs-dialect "cljs"`
guard row), `nested_defn_straight_test.vs`, `probe-nested-defn-direct.sh` (round 3, listed above).

| file | constraint | status on the committed builder / a member link (measured 2026-10-14, see the commit bodies) | gate |
|---|---|---|---|
| `closure_width_test.vs` (11 new `closure-spelling-*` deftests) | C7 / B1 | WALLS (invalid module) on chain18's gen2 with and without the analyzer's C7 members: `fn*`, `fn nm`, `clojure.core/fn`, map / set / vector+map body all compile rc 0 and `wasm-validate` says `type mismatch in local.set, expected [f64] but got [i32]`; a destructuring param is rc 77 emit-gap. Green over the member link of jit_wasm.vs `w5-collect-pairs` + `w5-check-declared` (verify.sh `b1-*`, all VALID and answering) | every spelling of the five-capture immediately-applied closure is a valid module and answers (JVM: 15 / 15 / 15 / true / true / true / 18 / 17 / 45 / 15 / 25) |
| `compile_refusals_test.vs` | C3 / C8 / M3 / M5 | red on any builder without analyzer.vs `fn-arities-error` / the nil-head arm: each refusal row reads FAIL. A `vs test` file that drives read + analyze (as `source_loc_test.vs` does) and catches the refusal; moves to `vs/test/vs/` when a landing carries the arms | the 13 + 2 refused sets answer with Clojure's message, the 5 legal sets, a `{:vs/lang true}` namespace and a cljs-dialect namespace analyze clean, `(nil 1)` is refused |
| `nested_defn_pick_test.vs` | C1 / M4 | single-arity: `(if false (defn pf [] 1) (defn pf [] 2)) (pf)` answers 1 on the committed builder (a silent wrong answer; JVM 2); multi-arity forms gap (rc 77). Round 3's private name (`hb:`+name) was shared by same-named defs; round 5 names each lifted body by its site | the arm that ran defines the var: 2, 1, [3 4], [1 2], and a cond's middle arm |
| `verify.sh` | M6 | the audit's section 7 leg, parameterised: `bash test-xfail/jit-backend/verify.sh <gen2.wasm>` | `VERIFY: <n> checks, 0 bad` |
| `probe-gap-names.sh` | C2 / M1 | re-pointed at a shape that still gaps (see its header) | a `G <form> <kind> <def>` row after the V row |
| `kernel-layers/kl_c2_wide_arms_test.vs`, `kl_c2_arity_dispatch_test.vs` (`legal-*`) | C8 / M2 | the dispatch rows over the sets Clojure accepts | a wide (8+) fixed arm beside a rest arm of the same required count dispatches at its count |


## Round 6 files (post-redef: a name defined twice)

| file | constraint | status on the committed builder (measured 2026-10-14, 2:3x PM ET) | gate |
|---|---|---|---|
| `redef_test.vs` | post-redef (THE LINK keeps the first def of a name) | FAIL (8 passed, 10 failed): `(defn pf [] 1) (println (pf)) (defn pf [] 2) (println (pf))` prints `1 1`; a caller defined before the redefinition, `(map q2 …)` after it, a recursive redefinition, a closure over the name and `apply` all answer the FIRST def. JVM Clojure 1.12.0: 1 then 2 | a later `def` replaces the earlier for every call after it (18 assertions, JVM-measured) |
| `redef_shapes_test.vs` | post-redef | FAIL (2 passed, 3 failed): a multi-arity def redefined as another arity set keeps the first set's arities (JVM: the old arity is an arity error); a rest-param def redefined keeps the first body | the arity set and the body are the later def's (5 assertions) |
| `../../test/eval-parity/probe-float-huge.sh` | the `1e20` hand-off (L16 round 2) | FAIL: `vs -e '1e20'` throws IllegalArgumentException "Value out of range for long: 1.0E20" out of the PRINTER (scripts/eval-render.vs `(= v (long v))`); the reader reads a Double and `(println 1e20)` prints 1.0E20 | the printer answers `1.0E20` (8 rows, JVM-measured); eval-parity's float-huge row pinned to it |

Leg for the first two (program_runtime.vs reaches an artifact only through a chain): on a gen2 carrying this round's port
change, from vs/: `VALUESCRIPT_PATH=<gen2.wasm> VS_TEST_DIR=test-xfail/jit-backend bin/vs test -v redef`; then move both files
to `vs/test/vs/` on green. The probe needs no chain (eval-render.vs is spliced into the program at run time).

## post-swap-stmt (2026-10-14 ET)

| file | status on chain18's gen2 | gate |
|---|---|---|
| `l12_wide_frame_call_result_test.vs` | WALLS / FAILS: an eight-param closure-less defn's let / loop / if-joined binding of a call of four or more arguments is the slab offset read as a number (`vs.jit-wasm/call-external` stopped at three arguments) | the binding holds the value; the three-argument, seven-param, nine-param and eight-with-closure controls are right on every builder |

The cause is a compiler defect, so a builder carries the fix only if its compiler was baked from `jit_wasm.vs` with it (the cut
holds the previous emitter; generation 1 compiles `jit_wasm.vs` with it): PASS from chain19's gen1 on. Verified here over
`toolchain/member-check` links of chain18's gen2 (the one-form `call-external` member; then `prog-h-state-commit-loop-w!`
compiled by that link, for `atoms/l07_c1_stmt_swap_known_fn_test.vs`).

## Round 8 files (C4, the unboxed long rung)

| file | constraint | status | gate |
|---|---|---|---|
| `jit_long_rung_test.vs` | C4 (JIT-06) | **GRADUATED 2026-10-17 (landing chain 2) -> `vs/test/vs/jit_long_rung_test.vs`** — on the committed builder: `54 passed, 6 failed` — the six `pN-runs-unboxed` allocation assertions (P1-P6 at 200,000 iterations allocate 195,148 - 571,287 slab blocks, a fresh box per `inc` / `+` / `*`); the value / overflow / unchecked / promotion rows (54 assertions, before the long-literal rows were added) pass: the checked tower already answers Clojure's values. Over a member link of the rung (`jit_wasm.vs` + `wasm/backend.vs` + `wasm/encode.vs`) on the committed builder the deftest harness TRAPS in `LEG!r.h` (the committed runtime has no binding-site hold legs, the unified emitter emits them: work doc "Round 8, continuation"), so the deftests are BUILDER-BOUND — they run on a builder carrying the tree (chain21's gen-2) | every P-loop allocates under 1,000 blocks; checked long `+ - *` / `inc` / `dec` overflow throws ArithmeticException "integer overflow" at the exact edges; `unchecked-*` wrap; 2^53 + 1 exact; long / Double promotion and compare rows; the boxed edges |
| `probe-long-rung.sh` | C4 | the same shapes as plain programs (no `try`, no host-typed binding), so it runs over ANY builder: committed builder RED (`PROBE-LONG-RUNG: 17 checks, 6 bad`: the six `alloc P<k>` rows, 199,960 - 580,212 blocks); over the member link of the three sources GREEN (`17 checks, 0 bad`: 34 value rows, 9 overflow throws, 12 - 13 blocks) | `PROBE-LONG-RUNG: <n> checks, 0 bad` |


## Round 9 files (C4-1b, the long rung's unproven-parameter edge)

| file | constraint | status | gate |
|---|---|---|---|
| `jit_long_rung_param_test.vs` | C4-1b (JIT-06) | **GRADUATED 2026-10-17 (landing chain 2) -> `vs/test/vs/jit_long_rung_param_test.vs`** — the contract: a loop bounded by a long parameter allocates under 1,000 blocks over 200,000 iterations, and every value row is JVM Clojure 1.12.0's (a long, a Double, a BigInt, a Ratio, a Long past i32, nil, a non-number; the overflow class). Red on any builder without the edge: `param-bounded-loop-runs-unboxed` / `param-bounded-sum-runs-unboxed` (199,953 / 399,681 blocks); the value rows are green on the committed builder (the boxed body is the tower's). Runs as a `vs test` file on a builder carrying the tree (the deftest harness binds host values: holds) | `vs test` on that builder: all deftests pass |
| `probe-long-rung-param.sh` | C4-1b | the same shapes as plain programs, one process a row, over ANY builder; a row that traps in a `LEG!` stub (a builder without the binding-site hold legs, a frame with a host-typed let) is `WALLED`, named. Committed builder: `38 checks, 2 bad, 0 walled` (the two allocation rows); a member link of the unify-tip sources (the C4 rung without the edge): `38 checks, 2 bad, 9 walled`. `--jvm` prints JVM Clojure's answers for the same file | `PROBE-LONG-RUNG-PARAM: <n> checks, 0 bad, <w> walled` |
| `bench-long-rung-param.vs` | C4-1b | the cost half: P1-P6 (no parameter: no check) and the parameter shapes, one shape a process, three timed runs each | the 3x bar (33.8 ms / 1M iterations) still met by P1-P6; the parameter loops near the rung |

The edge reaches an artifact only through a chain that compiles `jit_wasm.vs` / `wasm/backend.vs` / `jit/runtime_abi.vs`.
THE INLINER (program_runtime.vs) copies a small non-looping defn into its caller, so a direct call of `scale` runs the caller's copy: a
shape whose own frame must run is a loop, a recursion, or called as a value (`map`).

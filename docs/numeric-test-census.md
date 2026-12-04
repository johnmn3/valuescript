# Numeric-typed `if` tests in the corpus — census (lane p665)

Measured 2026-10-04, 05:17–05:41 PM ET (clock reads: the emit done 05:17:50, the classification done before 05:41:57), on the committed builder `valuescript.wasm` `34c7769c…` (the Phases 1–4
landing), corpus at `6da1a353`.

## The defect

`vs -e '(if 0 :yes :no)'` → `:no` (Clojure: `:yes`); `(when 0 :w)` → nil; `(and 0 :a)` → `0`; `(or 0 :o)` → `:o`;
`(cond 0 :c :else :e)` → `:e`; `(if (- 1 1) :yes :no)` → `:no`; `(if (bit-and 2 1) :y :n)` → `:n`; `(if 0.0 :yes :no)`
→ `:no`; `(if-let [x 0] x :none)` → `:none`; `(when-let [x 0] [:got x])` → nil (all verified here). A host-typed
(runtime) 0 is already right: `(if (first [0]) :y :n)` → `:y`, `(if (get {:a 0} :a) :y :n)` → `:y`. The producer is
`src/vs/jit_wasm.vs` `w5-emit-test-generic`: a test typed f64 lowers as `x ≠ 0.0` (`f64.const 0; f64.ne`), a test
typed i32 is used raw (nonzero ⇒ then), so an i32 or f64 _number_ 0 tests false. An i32 is also how this emitter
carries a boolean (a compare's 0/1) and, outside the uni frame, nil and false (0): the raw use is right for those and
wrong only for a number.

## Question

Does the compiler's own code — the ten corpus files it compiles itself from — reach that lowering with a number, i.e.
does any corpus `if` / `when` / `cond` / `and` / `or` / `if-let` / `when-let` test a number and rely on 0 → false? A
fix that makes a numeric test always truthy changes the behaviour of exactly those sites.

## Method

1. **Emit.** One `compile pair <file>` process per corpus file on the committed builder — the chain's posture and the
   argv `scripts/corpus-emit` runs — keeping every `m<k>.wasm` the process writes (corpus-emit deletes them).
   `W <form> <module> <bytes>` rows on stderr map modules to forms. All ten files `rc 0`, 0 gaps:

   | file                       |     forms |   modules | conditions |
   | -------------------------- | --------: | --------: | ---------: |
   | reader.vs                  |        79 |        80 |      1,633 |
   | ir.vs                      |       113 |       121 |      1,284 |
   | analyzer_scope.vs          |       111 |       111 |      2,272 |
   | macros.vs                  |       285 |       288 |     11,629 |
   | analyzer.vs                |       291 |       325 |      6,489 |
   | core.vs                    |       971 |     1,071 |      9,113 |
   | src/vs/jit/wasm_numtype.vs |        50 |        50 |        699 |
   | src/vs/jit/wasm_builder.vs |       135 |       135 |        938 |
   | jit_wasm.vs                |       825 |       952 |     24,835 |
   | src/vs/jit/runtime_abi.vs  |       157 |       157 |      1,263 |
   | **total**                  | **3,017** | **3,290** | **60,155** |

2. **Read back.** Every module disassembled (wabt 1.0.39 `wasm2wat`); every `if` (60,146) and `br_if` (9) — the
   `conditions` column — classified by the instructions that compute its condition. An i32 test leaves the test
   expression's own last instruction right before the `if` (the generic lowering adds nothing), an f64 test leaves
   `f64.const 0; f64.ne`, a host-typed test leaves the uni frame's inline truthiness decode (`local.tee; i32.eqz; if …
   memory.size … 0x88888888 … 0xEAEAEAEA … end end`) or a `u.tr` / `h.T` call. So a numeric test would show as an `if`
   right after `f64.const 0; f64.ne`, or right after a value instruction: `i32.const` other than 0/1, `local.get` /
   `local.tee`, a load, arithmetic, a call returning a number, or a block yielding one.
3. **Leaves.** For each condition built by `i32.and` / `i32.or` or by an `if (result i32)` join, the operands were
   found by stack-effect accounting (call arity from the module's type section) and followed recursively to their
   leaves; a condition is boolean when every leaf is a compare (`i32.eq` … `f64.ge`, `i32.eqz`), a truthiness or
   discriminant import (`u.tr`, `h.T`, `r.sf` runtime_is_slab_form, `r.qe` runtime_str_eq_p — each answers 0/1), or a
   0/1 constant.

## Result

| what computes the condition                                                                                                                                                             |                    sites |
| --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -----------------------: |
| a compare (`i32.eq`/`ne`/`lt`/…, `i32.eqz`, `f64.lt`/`ge`/`gt`/`le`)                                                                                                                    | 45,242 (incl. 9 `br_if`) |
| `i32.and` / `i32.or` of compares (and nested and/or)                                                                                                                                    |                    1,794 |
| `i32.load8_u offset=517; i32.const 1; i32.and` — `w6k-emit-type-byte`'s own KNC_FLAG_SET bit test, inside the `type-byte` intrinsic's lowering (not a source test; 0/1 by construction) |                       57 |
| `i32.and` / `i32.or` with an `r.qe` leaf (the eq-typekey arm's string content-eq, 0/1)                                                                                                  |                        8 |
| the uni frame's inline truthiness decode (a host-typed test)                                                                                                                            |                   12,198 |
| `call u.tr` / `call h.T` (a host-typed test)                                                                                                                                            |                       23 |
| `call r.sf` (`runtime_is_slab_form`, the form-read discriminant guard, 0/1)                                                                                                             |                      810 |
| an `if (result i32)` join whose arms are compares / 0 / `u.tr` (the handle-or-native guards)                                                                                            |                       23 |
| **`f64.const 0; f64.ne` — an f64-typed test**                                                                                                                                           |                    **0** |
| **an i32 number: `i32.const` ≠ 0/1, `local.get`/`local.tee`, a load, arithmetic, a numeric call or block**                                                                              |                    **0** |
| **total**                                                                                                                                                                               |               **60,155** |

**Classification: 0 sites reach the numeric-test lowering with a number.** (a) 0 · (b) 0. Every condition the
corpus compiles to is a 0/1 boolean or a host-value truthiness decode; no corpus test is a number, so none relies on
0 → false (and none could be a Clojure-intended truthy number either). A fix confined to numeric-typed test nodes
changes no corpus site's lowering or behaviour, so the self-compile's fixed point (gen3 = gen2) is unaffected; the
emitter's own new code is compiled like any other corpus code (its tests are compares and predicate calls).

The source agrees: `grep -E '\((if|when|if-not|when-not|and|or|cond) \((bit-and|bit-or|bit-xor|…|frame-slot-int|
frame-count|form-count|ir-type-key|ir-lit-kind|…|inc|dec|\+|-|\*|count|quot|rem|mod) '` over the ten files finds no
test on a numeric call.

## Beyond the corpus: the toolchain and the DSL transpiler

The builder also compiles the .vs programs the chain and the gates run — `toolchain/*.vs` (20), `src/vs/toolchain/*.vs`
(14), the wasm DSL (`src/vs/wasm/*.vs`, 6), `wat-port.vs`, `scripts/eval-render.vs`: 42 files. A later chain compiles
them with the new builder, so they were read back the same way (05:51–05:53 PM ET, committed builder, `compile pair`,
all 42 `rc 0`, 0 gaps): 37,256 `if` conditions — 25,116 compares, 3,473 and/or of compares, 8,631 inline truthiness
decodes, 35 `h.T` — and 1 raw local test, `src/vs/toolchain/code.vs` `same-instr?` (line 162): an `and` temp holding
`(same-named? …)`'s unboxed host result, not a number node, so the change leaves it as it is. 0 `f64.const 0; f64.ne`,
0 numbers. Their 357 `not` / `when-not` / `if-not` sites: none with a number literal, an arithmetic or bitwise
operand, or a symbol let-bound to one. (a) 0 · (b) 0.

## The suite (what else the bake changes)

`vs test` compiles every `.vs` under test with the builder; read back the same way (06:00–06:04 PM ET, committed
builder, `compile pair`, 125 files — all but this lane's new test — all `rc 0`, 0 gaps): 15,603 `if` conditions, 15,598
boolean by their leaves; 5 raw tests of a local bound to the literal `1` (`macros_by_name_test.vs` `m9-conditionals`:
the `if-let` / `when-let` temps) — number nodes, so the bake lowers them as `drop; i32.const 1` and they take the same
branch as before (1 was true either way). 0 f64 tests; no `not` / `if-not` / `when-not` on a number (source scan: 110
sites). So no suite file's answers move but the new `numeric_truthiness_test.vs`.

## `not` (and `if-not` / `when-not`)

`(not x)` over an i32 is `i32.eqz` (`w5-emit-call`'s raw `not` arm), so `(if-not 0 :y :n)` → `:y`, `(when-not 0 :w)`
→ `:w`, `(not 0)` → `1` (verified here; Clojure: `:n`, nil, false). Census of the ten sources' code (comments cut):
325 `not` sites, no `if-not` / `when-not`. 290 take a call — 84 distinct heads (`=` 91, `nil?` 18, `-truthy?` 14,
`and` 9, `reader-symbol?` 9, `or` 8, …), none arithmetic or bitwise; 35 take a symbol (`t` 8, `from` 2, `raw?` 2, `done`,
`any`, `sig`, `opts`, `result`, `sn`, `wit`, …), none let-bound to a number literal or an arithmetic / bitwise call
(each binding before the site, in its top-level form, read: WIT types, strings, booleans, option objects); none takes a
number literal. So 0 sites, (a) 0 · (b) 0 here too.

## The change (lane p665, jit_wasm.vs)

`w5-num-node?` — a number literal (int, float, wide int), an arithmetic or bitwise call (`+ - * /` with one operand
or more, `inc` / `dec`, `bit-and` … `unsigned-bit-shift-right` with two or more), or a local whose let binding was
emitted raw (i32 / f64) from such a node (the num mark the two let walkers stamp, as they stamp the bool mark; an
alias of a marked local is marked). A test typed i32 or f64 that is such a node evaluates it, drops it and reads 1;
`not` over such an i32 operand evaluates it, drops it and answers 0. Every other node keeps its lowering. Not marked:
a loop local, a param — their raw i32 may be any rep the frame carries, and they keep the raw reading.

## The regression checks (committed builder 34c7769c, before the bake → after it)

| check                        | now (measured)                                                                                                      | after the bake                                         |
| ---------------------------- | ------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------ |
| `vs test numeric_truthiness` | FAIL 15 passed, 25 failed (05:42 PM ET) — every number assertion                                                    | 40 passed, 0 failed                                    |
| `test/host-exception/run`    | 29/31 (05:48 PM ET) — case 10's two `(throw nil)` rows                                                              | 31/31                                                  |
| `test/eval-parity/run`       | rows 334 same 256 listed 74 diff 4 (05:55–06:00 PM ET) — `if-zero` and `throw-nil`, eval and -e, their pins dropped | diff 0 (those 4 SAME, the bank's `:yes` / `throw nil`) |

# Unit 7 — Cost types and certificates

Written 2026-12-11 ET from valuescript main `73cc31ba0f2`. It is the skeleton of unit 7 of
[`PLAN.md`](PLAN.md); the tests it names are under `test/xfail/type-system/u7/`. Every file, line and name below was
read this session unless it is marked NOT VERIFIED. No number in it is a measurement of this unit: where a baseline is
needed it reads "unmeasured: phase 0 receipt" (`docs/receipts/2026-12-11-type-system-phase0/`).

**Steps 1–4 are built** (2026-12-11 ET, branch `ts/unit-7`): `src/vs/cost/{axioms,pin,infer,check}.vs` and their tests
in `test/vs/u7_*`. Where building them settled something this skeleton left open or had wrong, the section below was
changed in the same commit and §2.10 lists each change with its reason; §5 holds what was measured. **One thing they
found is open and red**: the allocator counts blocks the rules do not — what the runtime allocates for a call beside
the values it makes (§2.4b, gap TS-U7.9, `test/xfail/type-system/u7/u7_scope_bookkeeping_test.vs`). A `blocks` bound
proved today is a bound on the values' blocks.

## 0. The unit

A definition can declare a performance claim on its name: `^:no-alloc`, `^{:alloc '(<= …)}`, `^:sink-only`,
`^:unboxed`, `^:balanced`. The compiler infers an upper bound on the blocks the definition allocates, as a linear form
over the sizes of its parameters, by AARA's method: a potential annotation per node, the linear constraints the typing
rules place on them, and a solution of that linear program. It writes a **certificate** — the definition's cost IR,
the solution, the bound and the claims — beside the definition's code (in its record, or in its var's metadata for a
program). A small `.vs` **checker** regenerates the constraints from the cost IR and the axiom table and checks the
solution by substitution; it is the trust base with the kernel, and it runs at tier 2. A **pin harness** runs each
claimed definition between two `vs.memstat` laps and fails when the measurement exceeds the bound. A definition with
no claim is never refused: when no bound can be inferred it compiles, and its certificate says why.

The plan's row (§8), verbatim:

> | 7 | **Cost types and certificates.** AARA bounds, the checker, the claims of §6 on the scoreboard rows | every scoreboard row's definition carries a checked claim and its pin agrees | the claims make the board's numbers guarantees |

## 1. What exists today

| what | where (read this session) | how this unit uses it |
| --- | --- | --- |
| σ, the cost schedule, as data | `src/vs/meter/schedule.vs` (304 lines): `cost` :241, `frame-bytes` :254, `canonical` :279, `schedule-id` :300 | `canonical` gives the axiom table its id (§2.5); σ is the unit of the σ resource (§3 step 9) |
| the σ injector `vs.toolchain.meter` (MW-1) | **absent**: named only at `schedule.vs:41` (`injector-version "vs.toolchain.meter/1"`) and `docs/metering.md:8`; `src/vs/toolchain/` holds no `meter*` file, and `docs/metering/` (which `docs/metering.md:8` cites for the plan) is not in this tree. No fuel reader exists either: `fuel` appears in `src/` only in comments (`program_runtime.vs:1764`, `:16075`, `jit_wasm.vs:7049`), and `src/term/hosts/c/vs-embed.c` has no fuel call | the σ pin has no instrument (§7 Q1) |
| a size measure checkable from a commitment | `src/vs/meter/input.vs` `checked-count` :359 (a map or vector argument's count read at @257 of its root block after a re-hash; its ns doc cites "metering plan §4.6 #5: a certificate bounds meter ≤ bound(size(input))") | the settlement-side reader of a bound's `|x|` (§7 Q6); not on this unit's path |
| the allocation instrument | `src/vs/memstat.vs` `lap!` :126 — 34 entries: allocations of classes 0–15 (`[0,16)`), frees (`[16,32)`), class 15's grown and shrunk BYTES (32, 33). Classes 0–14 are counted by the kernel's tracking; class 15 only as a net byte change from its census (:127–131) | the pin harness (§2.7) |
| the escape tests' allocation pin | `vs.core/start-alloc-tracking` / `stop-alloc-tracking`, `src/vs/core.vs:1333`, `:1338` (16 rows `{:cls :blockSize :allocs :frees :leaked}`); used by `test/vs/escape_analysis_test.vs:90–92` (`allocs`) and `test/vs/view_carried_test.vs:15–17` | the same counters `lap!` reads; the harness uses `lap!` because it also carries class 15 |
| bytes kept per operation, bounded | `test/xfail/vs-temporaries/lu_frees_test.vs` (`kept-per-op`, bound 64 B an iteration) | the shape of the `balanced` pin (§2.7) |
| the scoreboard rows | `test/perf/scoreboard/prim_rows.clj`: 31 `row` + 3 `srow` definitions (lines 20–71), one line each; a portable file run by VS and by JVM Clojure (:4–6) | each row's `defn` gets a claim (§3 step 8) |
| copying board rows into a test | `test/vs/view_carried_test.vs:19–22` ("the three rows of the scoreboard, as written there") | the scoreboard pin test copies the rows and a gate holds the copies equal to the board (§2.8) |
| a def's name metadata is EVALUATED, in VS as in Clojure | `src/vs/analyzer.vs:1965` ("`^{:k (+ 1 2)}` is {:k 3}") | the bound in `^{:alloc …}` must be quoted (§2.1; §7 Q2) |
| where a def's name metadata is read at compile time | `vs-def-core`, `analyzer.vs:1877`; its `_pv` at :1901 reads `(reader-symbol-meta-form name-sym)` and the pending defn meta `dmeta` through `meta-form-private?` (:2131); `vs-def` (:1861) does the same for a def that reads a local (:1868) | the claim reader hooks in beside `_pv` (§2.2) |
| a defn's var metadata form | `defn-meta-form`, `analyzer.vs:2100`; only in a namespace whose defs carry metadata, `user-def-meta?` :1976 | a program definition's certificate rides its var metadata (§2.6) |
| the record file and its digest | `records.vs` `record-text` :1886 (line order: head, `module`, `leaf`, `inline`, `link`, `layout`), `record-digest` :216 (leaves out only `layout`/`minter`/`order`, :197), `read-record` :294 (steps over a line it does not know: :320–321). `inline` lines come from the compile output (`(get js (:r0 @u) [])`, :1696) | `cost` lines join the record after `inline`, inside the digest (§2.6) |
| `records.vs` is a front source | `src/vs/main/front.sources` row `f3ae…ff09 src/vs/toolchain/records.vs` | changing it needs the packs (CLAUDE.md, "Main moves only with its packs") |
| the wasm reader | `src/vs/toolchain/wasm.vs` (577 lines: `parse` :333, `parse-code` :405, `instr-end` :100) | the σ checker's walk over a record's module (§3 step 9) |
| tier 2 | `scripts/gate-battery`: gates 2–21 (1, 4, 11 retired), gate 21 runs a `.vs` checker through `bin/vs run` (:109); `docs/maintenance.md:66–87` | gate 22 (certificates) and gate 23 (pins) (§2.9) |
| `eval` in a test | `test/vs/def_elision_world_test.vs:40` | the refusal tests compile a claimed definition through `eval` |

## 2. Interfaces

All new code is `.vs` under `src/vs/cost/` (not a top-level folder). Owners: this unit, unless named.

| namespace | file | in the corpus? | what |
| --- | --- | --- | --- |
| `vs.cost.axioms` | `src/vs/cost/axioms.vs` | yes (the analyzer reads it) | the axiom table and its id |
| `vs.cost.infer` | `src/vs/cost/infer.vs` | yes | claim reading, CIR, constraints, solver, certificate text |
| `vs.cost.check` | `src/vs/cost/check.vs` | no | the checker — the trust base |
| `vs.cost.pin` | `src/vs/cost/pin.vs` | no | the pin harness, over `vs.memstat` |
| the gate | `toolchain/check-cost-certs.vs` | no | tier 2 gate 22 |

Adding two corpus files is a landing (`docs/build.md:171–176`: the corpus list and the manifest's commit).

### 2.1 Claim syntax (on a definition's name)

| claim | metadata | meaning | the certificate must show |
| --- | --- | --- | --- |
| no-alloc | `^:no-alloc` | allocates no block | bound ≡ 0 |
| alloc bound | `^{:alloc '(<= <lf>)}` | blocks allocated ≤ the linear form | bound ≤ the form, term by term |
| sink-only | `^:sink-only` | a pipeline allocates only its sink | every `:op`/`:call` outside unit 5's sink node costs 0 |
| unboxed | `^:unboxed` | no number on this path is a block | no `:op` with a `"box"` representation for a number |
| balanced | `^:balanced` | what is allocated and does not escape is freed by scope close | unit 3's ownership summary balances, and a `kept` bound exists |
| σ bound | `^{:sigma '(<= <lf>)}` | σ units ≤ the form | σ bound ≤ the form (§3 step 9) |

`<lf>` is `n`, `k`, `(* k n)` or `(+ …)` of those, with `k` a non-negative integer or ratio literal and `n` a parameter
name. The quote is required: the name's metadata is evaluated (`analyzer.vs:1965`), so an unquoted `(<= (* 2 n))`
reads `n` at load and fails, on VS and on the JVM. A claim on a namespace (`(ns x {:vs.cost/claims [:no-alloc]} …)`)
applies to every definition in it. `{:vs.cost/certs true}` on an `ns` attaches certificates to unclaimed definitions
too (for tests).

```
(vs.cost.infer/claims meta-form dmeta)  ; -> [[:no-alloc] [:alloc lf] [:sink-only] [:unboxed] [:balanced] [:sigma lf]]
                                        ;    throws {:vs.cost/claim-syntax {:form f}} on a malformed claim
(vs.cost.infer/holds? claim bound)      ; -> true when the bound (or nil = none) satisfies the claim
```

### 2.2 The compile-time hook and refusal

In `vs-def-core` (`analyzer.vs:1877`), beside `_pv` (:1901), and in `vs-def` (:1868): read the claims from
`(reader-symbol-meta-form name-sym)` and `dmeta`. After the init is analyzed, call

```
(vs.cost.infer/def-certificate! qualified cir claims callee-sigs)   ; -> certificate text (§2.6)
```

- No claim: never refused. No bound → the certificate is a `cost none` certificate.
- A declared claim the certificate does not prove (no bound, or `holds?` false) is a compile error:
  `(ex-info "vs.cost: <qualified> does not prove its claim <claim>: <why>" {:vs.cost/refused {:def q :claim c :why w :node n}})`,
  `w` ∈ `:no-bound :exceeds :recursion :any :no-sigma-counter`, `n` the CIR node where the bound was lost. The tests
  compile a claimed definition through `eval` and read this ex-data from what it throws; that a compile error under
  `eval` reaches the caller as the thrown ex-info is NOT VERIFIED (the tests also `slurp` repository paths, which
  assumes `vs test` runs from the repository root: NOT VERIFIED).
- `cir` is unit 1's typed core of the definition, converted by `(vs.cost.infer/cir-of typed-def)` (§2.3). `callee-sigs`
  maps a callee's qualified name to its bound, read from its record's `cost bound` line or from the session's own
  certificates.

### 2.3 CIR, the cost IR (what the certificate carries)

A-normal form, as EDN data printed with `pr-str` on one line. `N` is the node's pre-order index, written so LP
variables are named stably; the checker refuses a CIR whose indices are not its pre-order.

```
def   [0 :defn "<qualified>" ["<param>" …] node]
node  [N :var "<name>"]
      [N :const <integer or nil or :other>]              ; an integer literal keeps its value (a loop's init)
      [N :let "<name>" node node]
      [N :if node node node]
      [N :op "<op>" ["<rep>" …] node …]                 ; a primitive with an axiom row; rep per argument
      [N :call "<qualified>" node …]                    ; a definition with a certificate
      [N :loop [["<name>" node] …] node]
      [N :recur node …]
      [N :fn ["<captured>" …]]                          ; a closure literal: its allocation only
      [N :any "<reason>"]                               ; nothing known: no bound
atom  [N :var "<name>"] | [N :const …]                  ; the only arguments that have a SIZE (§2.4)
rep   "raw" | "box" | "any"                             ; from unit 1's table: in-flight [i64]/[f64]/[i32] scalar
                                                        ; is "raw"; a number in a handle is "box"; else "any"
```

An argument is a node (R7's own pattern nests a `quot` in a `<`, and the tests' CIRs nest a `vector` in a `conj`): its
cost is added to the op's (R2, R5), and only an atom has a size. An op that dispatches on its receiver (`conj`,
`count`) is written only where the receiver is the kind its axiom row was read for (the row's `:of`, §2.5): `cir-of`
writes it where unit 1 types the receiver so, and an `:any` node anywhere else — a deftype's own `cons` is arbitrary
code (`core.vs:5208`, `prog--conj`).

`rep` comes from the U1 type table's `:in-flight` (`docs/wave8-perf/P3-immediates.md` §5.2, the table's shape).

### 2.4 The rules — one set, generated by the inference, regenerated by the checker

`C(N)` is a linear form `c0 + Σ cᵥ·|v|` over the definition's parameters; `|v|` is `count` for a counted value,
`max(0, v)` for an integer, and `max(0, ⌈v⌉)` for any other finite number (a loop counting up to 2.5 makes 3 trips, so
R7 needs the ceiling). `≥` between forms is term by term. `A(op, reps)` and `Bᵢ(op, reps)` are the axiom row's
constant and size coefficients. Every variable is ≥ 0. A bound is the cost of a call that RETURNS: a call that throws
has no result to bound, and the exception it builds is outside every row.

The rules are written once and applied per **resource**. There are two: `blocks` (classes 0–14, what `lap!` counts;
variables `c.N`, `p.N`) and `c15` (class 15's bytes, which `lap!` reports only as bytes; variables `b.N`, `q.N`; the
row fields `:c15`, `:c15-size`). A row with no `:c15` gives the definitions that use it no class-15 bound: they are
certified for `blocks` alone.

| rule | node | constraints |
| --- | --- | --- |
| R1 | `:var`, `:const` | `C(N) ≥ 0` |
| R2 | `:op` | `C(N) ≥ A + Σ Bᵢ·|xᵢ|`; a `Bᵢ > 0` on an atom that is not a parameter (or an integer constant) → no bound |
| R3 | `:let` | `C(N) ≥ C(e₁) + C(e₂)` |
| R4 | `:if` | `C(N) ≥ C(t) + C(a)` and `C(N) ≥ C(t) + C(b)` |
| R5 | `:call f` | `C(N) ≥ bound(f)` with f's parameters replaced by the atoms; a positive coefficient on a non-parameter atom → no bound |
| R6 | `:recur` | `C(N) ≥ Σ C(argᵢ)` |
| R7 | counted loop: `[N :loop [[i [_ :const a]] …] [_ :if [_ :op "<" _ [_ :var i] t] body exit]]`, every `:recur` in `body` in tail position with first argument `[_ :op "inc" _ [_ :var i]]`, `i` and `t` not rebound, `a ≥ 0`, `t` a parameter `[_ :var n]` (`|t| = |n|`) or `[_ :op "quot" _ [_ :var n] [_ :const k]]`, `k > 0` (`|t| = |n|/k`) | `p.N ≥ C(guard) + C(body)` with `p.N` a constant (no size terms: per-iteration cost must be constant); `C(N) ≥ Σ C(initᵢ) + p.N·|t| + C(guard) + C(exit)` |
| R8 | seq walk: `[N :loop [[s [_ :op "seq" _ [_ :var x]]] …] [_ :if [_ :var s] body exit]]`, recur's first argument `[_ :op "next" _ [_ :var s]]`, `x` a parameter | as R7 with `|t| = |x|` |
| R9 | any loop whose `C(guard) + C(body)` is the zero form | `C(N) ≥ Σ C(initᵢ) + C(exit)` (no iteration bound is needed) |
| R10 | `:fn` | `C(N) ≥ A("fn", [captured count])`; a call of a local closure is `:any` |
| R11 | `:any`, any other loop | no bound |
| R12 | the definition | `bound = C(1)` (the body); a self call is R5 with `bound(f) = C(1)`: a cycle whose costs are all zero solves at zero; any other cycle → `:recursion`, no bound |

**§2.4a What the result may keep (the `kept` line).** The spec had the line and no rule; this is v1's, the same in
the inference and the checker. Walk the body's tail positions: a constant, a parameter and a `:recur` hold none of the
call's blocks; an `:op` holds its row's `:kept`, and — when the row says its result `:holds` its arguments, as a
collection's does (a `conj`'s result shares the vector it was given) — what each argument holds, by this same walk; a
`:call` its callee's kept form at the arguments and what each argument holds; an `:if` the larger of its branches; a
`:let` and a `:loop` what their body holds, where a `let`'s local holds what its init holds (this walk again) and a
`loop`'s local may hold all the call allocated; anything else (a `:fn`) may hold all the call allocated — its blocks
bound, which also caps a sum that passes it. So `(let [v (conj [] x)] (conj v x))` keeps 17 of its 19 blocks,
`(count v)` in its place keeps 0, and `(conj v x)` on a parameter `v` keeps the conj's own 8
(`u7_check_rules_test/kept-follows-what-the-result-is-built-from`). The line is written only when every op has a row
and every callee a kept form; the checker refuses a `kept` line below what this walk derives. Unit 3's ownership
summary replaces the walk in step 5.

**§2.4b What the rules do not count yet (gap TS-U7.9).** `blocks` is what `vs.memstat/lap!` counts, the allocator's
blocks of classes 0–14, and the runtime allocates blocks for a call beside the values the call makes. The rules and
the table above count the values' blocks alone. MEASURED 2026-12-11 (§5), each the same on every repeat:

| what the runtime allocates | measured | read from |
| --- | --- | --- |
| THE TALLY's scope log: one chunk when a scope first owns something | 1 block (class 5, 28 entries); a log past 28 entries grows by 10,240 B chunks (class 14, 2,556 entries) | `tally.vs:3212` `tl_scope_mat` → `:2700` `tl_log_open_raw` → `:768` `tl_chunk`; `:220`, `:222` the two classes |
| a loop that carries a heap value, at its entry | 3 blocks (classes 3, 4, 5; the class-5 block freed at the loop's exit) | `jit_wasm.vs:12499` `w5-emit-loop-at2` opens a carry scope, an init scope one above it, and an iteration scope at the loop head that every recur closes; the carry slots live in the carry scope's keep block, the class-5 block (`tally.vs:3672` `tally_keep_set`, `:3267` `tl_scope_keepblk`). **The class-3 and class-4 blocks were not located** |
| a long answered through a fn value | 1 block outside −1024..65535 | `program_runtime.vs:21809` `cbox_i32` |
| THE TALLY's keep block: a scope keeps its first value in its frame and makes a block for its second | 1 block (class 5, 26 slots), freed when the scope closes: a window around two calls of a thunk reads it, a window around one does not, and a window around three or nine reads no more | `tally.vs:309` `TALLY_KEEP_INLINE`, `:328` `TALLY_KEEP_FIRST_CLASS`, `:3154` `tl_keep_block` |
| the call's own shape: a defn that calls its parameter, or `apply`, around a call that allocates nothing | 4 blocks (class 3), freed inside the call — through the defn at 2,000, 70,000 and 140,000 trips of the callee's loop alike, through `apply` at 140,000; `(f a)` from a closure that holds `f` (how `pin!` calls) reads 0 | **not read** |

So a bound proved today can be under the measurement: the conj loop at 0 trips measures 5 blocks over a bound of 1,
the same loop answering its vector 6 over 1, and a raw loop that answers its long sum 2 over 0 (the box, and the log
chunk of the scope that owns it). `test/xfail/type-system/u7/u7_scope_bookkeeping_test.vs` holds those three pins,
red. The fix is rows and rules read from `tally.vs` and the rung's code — a scope's blocks by the construct that
opens it (`jit_wasm.vs:12123` `w5-emit-sc-open-for`), the log's growth as a coefficient on what the scope allocates,
the keep block by the values a scope keeps, the boundary's box by the definition's result — and not a tolerance in
the pin. Until then a certificate's `blocks` bound is a bound on the values' blocks. A body that carries no heap
value and answers no long outside the permanent range measured 0 called as `pin!` calls it, at 140,000 trips as at
1,000 (§5): `u7_pin_test.vs` proves `^:no-alloc` and `^:unboxed` of such a loop and pins both.

**Corrected 2026-12-11** (the first reading of this section said a raw loop allocates 4 blocks once past 65,535
trips, and held a red pin for it). Re-derived with the loop called by name, through a defn that calls its parameter,
through `apply` and from a closure that holds it, at 2,000 to 140,000 trips (§5): the 4 blocks are the
parameter-calling defn's and `apply`'s, the same at every trip count read, and the loop itself reads 0 as `pin!`
calls it. The discriminator was the call shape of the probe, not the trip count; the pin is green and moved to
`test/vs/u7_pin_test.vs`.

**No bound.** `cost none <reason> <N>` with reason `:any` (R11), `:recursion` (R12), `:no-axiom` (an op with no row),
`:loop` (a loop that is neither R7/R8 nor zero-cost, or whose trip cost is not a constant), `:size` (a size
coefficient on an argument with no size), `:callee` (a callee with no bound) or `:overflow`. A declared claim on such
a definition is refused with `:why` `:recursion`, `:any`, or `:no-bound` for the rest (§2.2).

This is AARA's linear, non-amortized fragment: potential sits on the inputs (`cᵥ`) and on the interval `t − i` of a
counted loop (`p.N`, released one unit an iteration); no potential moves into data. Amortized bounds (a transient's
leaf every 32 `conj!`) and degree-2 bounds (a loop inside a loop over a parameter) are outside it (§7 Q4).

**The solver.** v1's constraint graph has one cycle kind only (R12's self call), so the least solution is computed by
one bottom-up pass (each `C(N)` the max or sum its rule names), with R12's zero fixpoint; `(vs.cost.infer/solve lp)`
returns it. No general LP solver is needed while that holds; the checker never solves, it substitutes.

```
(vs.cost.infer/constraints cir axioms callee-sigs) ; -> {:resources ["blocks" …] :vars ["c.1" "p.1" …]
                                                    ;     :rows [{:rule :R7 :node 1 :lhs "p.1" :rhs [...]} …]}
                                                    ;    or {:none :recursion :node n}; axioms nil = vs.cost.axioms/rows
                                                    ;    callee-sigs {"q/name" {"blocks" lf "c15" lf "kept" lf}}, each
                                                    ;    over $0 $1 … (the callee's parameters by position)
(vs.cost.infer/sig-of text)                         ; -> a certificate as its callers' callee-sigs entry
(vs.cost.infer/solve lp)                            ; -> {"c.1" lf, "p.1" lf, …}
(vs.cost.infer/certificate cir opts)                ; -> certificate text; opts {:axioms :callees :claims}, each optional
(vs.cost.infer/parse-certificate text)              ; -> {:cir :lp {"c.1" lf …} :bound lf :kept lf :claims […] :none […]}
```

A linear form at an API surface is `{:const r :coef {"n" r}}`, `r` an exact rational written `[num den]`
(`den > 0`, lowest terms); the checker does its own `[num den]` arithmetic on longs, and an overflow is a refusal.

### 2.5 The axiom table (`vs.cost.axioms`)

```
(def rows
  {["conj" ["any" "raw"]] {:blocks <A> :size [<B₀> <B₁>] :c15 <bytes> :c15-size […] :kept <K> :of "vector"
                           :pin "u7_axiom_pins_test/conj-any-raw" :why "<code read>"}
   …})
(defn row [op reps] …)        ; the row or nil
(defn id-of [table] (str "sha256:" (vs.toolchain.sha256/hex (vs.meter.schedule/canonical (escaped table)))))
(defn axioms-id [] (id-of rows))
```

Values are integers or `[num den]`; `canonical` (`schedule.vs:279`) refuses floats and symbols, so the table is
written with strings and integers. `canonical` also refuses every character outside σ's alphabet (letters, digits,
`_ . - / :`), which an op's name (`<`, `+`) and a `:why` are not written in: `id-of` escapes each string first, one to
one (a character of the alphabet other than `_` is itself; any other printable ASCII character is `_` and its two hex
digits). `:size` and `:c15-size` are optional (no size term); **`:c15` absent means class 15 is not bounded** (§2.4);
`:of` names the receiver the row was read for (§2.3); `:holds true` marks a result that may hold what its arguments
hold (§2.4a). The table as built (20 rows): `vector` (1 block), `conj` onto a
vector with a raw, boxed or other element (10, 9, 9), `count` of a vector (0), `fn` (1), and fourteen raw rows at 0
(`< > <= >= + - * inc dec quot rem bit-and bit-or bit-xor`). Each row's bound is set from the code it describes (`vec.vs`'s path copy, the box
rule past 65,535) and pinned by a measured test; no value is written here (rule 19). A row the pin exceeds fails its
pin; the row is fixed, never the pin.

### 2.6 The certificate — exact lines

In a record: after the `inline` lines and a `link` line, before `layout` (`record-text`, `records.vs:1886`). The
lines are inside the record digest (they are not provenance, `records.vs:197`): a caller's bound is computed from its
callees' bounds, so a changed bound must move the caller's stamp.

```
cost v1 resources=blocks[,c15] axioms=sha256:<64 hex>
cost cir <pr-str of the CIR>
cost callee <qualified> blocks|c15|kept <lf over $0 $1 …>   ; one per bound of each callee the CIR calls (R5)
cost lp c.<N> <lf>                         ; one per node, sorted by N; the zero form is written 0
cost lp p.<N> <rational>                   ; one per R7 / R8 loop
cost lp b.<N> <lf>  ·  cost lp q.<N> <rational>             ; the same for c15, when the head lists it
cost bound blocks <lf>
cost bound c15 <lf>                        ; bytes; only when the head lists c15
cost kept blocks <lf>                      ; blocks the result may keep: 0 for a raw scalar, 1 a boxed one; absent = unknown
cost claim no-alloc | alloc <lf> | sink-only <N> | unboxed | balanced | sigma <lf>   ; one line per declared claim
```

`<lf>` text: the constant, then `name:coef` terms sorted by name, space-separated (`3 m:2 n:1/32`; the zero form `0`).
The checker cannot regenerate R5 without the callee's bound, so the certificate carries the bounds it used as `cost
callee` lines; the checker takes them as given, and gate 22 compares each with the callee's own certificate.
A definition with no bound writes `cost v1 …`, `cost cir …`, then `cost none <reason> <N>` and no `lp`/`bound`
lines. A definition with several arities suffixes `@<argc>` to `cir`, `lp`, `bound`, `kept` and `none`. A program
definition (no record) carries the same text, lines joined by `\n`, as its var's `:vs.cost/cert` metadata
(`defn-meta-form`, `analyzer.vs:2100`): only for a claimed definition or an `ns` with `{:vs.cost/certs true}`.

### 2.7 The checker and the pin harness

```
(vs.cost.check/check text)        ; -> {:ok true :bound lf :c15 lf-or-nil :kept lf-or-nil :sigma lf-or-nil :claims [...]}
                                  ;    a `cost none` certificate checks: {:ok true :none [reason node]}
                                  ;    | {:ok false :refused [{:why w :rule r :node n :var v :lhs x :rhs y} …]}
                                  ;    w ∈ :axioms :cir-order :missing-var :negative :overflow :constraint :bound
                                  ;        :claim :syntax
(vs.cost.check/parse text)        ; the lines as data, unchecked (the pin harness reads a certificate with it)
(vs.cost.check/check-record raw)  ; the same over a record file's bytes (its cost lines); a record with none -> {:ok true :none :absent}
(vs.cost.check/cert-of v)         ; (:vs.cost/cert (meta v))
(vs.cost.check/lf-zero? lf)
```

**Algorithm.** (1) Parse the lines; refuse a line out of grammar. (2) Refuse when `axioms=` is not
`(vs.cost.axioms/axioms-id)`. (3) Read the CIR; refuse indices that are not pre-order. (4) Walk the CIR once,
recognizing R7/R8/R9 by the patterns of §2.4 and generating each rule's constraints; every variable named must have an
`lp` line, every value must be ≥ 0. (5) Substitute and compare exactly; refuse the first failing row with its rule,
node and both sides. (6) Refuse unless `bound` equals `C(1)` and, for a self call, the R12 condition holds. (7) Check
each `claim` line with `holds?`'s rule (§2.1), re-implemented here. The checker requires only `clojure.string` and
`vs.cost.axioms` (which requires `vs.meter.schedule` and `vs.toolchain.sha256` for the id); never the analyzer, never
`vs.cost.infer`. Its numbers are `[num den]` with both parts at most 2³¹ − 1, so no product or sum it forms can pass
2⁶³ whether long arithmetic wraps or throws (PLAN §3a); a part past the cap is refused `:overflow`, never computed
with. As built: 393 lines; `test/vs/u7_check_rules_test.vs` (`the-checker-is-small`) holds the ceiling and the two
requires until step 7's gate does.

**Size target: at most 400 lines** in `src/vs/cost/check.vs`, enforced by gate 22 (a fixed ceiling, not a ratchet).
Why: it is the part a reader must trust, so it must be readable in one sitting — one walk, twelve rules, rational
arithmetic and a line parser; ansatz's kernel, the other trusted piece, is 8,960 lines for a far richer logic
(PLAN §2), and `vs.meter.schedule`, a comparable data-and-canonical namespace, is 304.

```
(vs.cost.pin/measure thunk)                 ; -> {:value v :blocks a :freed f :c15-grown g :c15-shrunk s :classes […]}
                                            ;    a = Σ lap[0..15), f = Σ lap[16..31), of the thunk's window LESS an
                                            ;    empty thunk's (the lap counts itself: below)
(vs.cost.pin/size-of x)                     ; count of a counted value, max(0, x) of an integer, else nil
(vs.cost.pin/bound-at lf sizes)             ; the form at {"n" size …} -> [num den]
(vs.cost.pin/pin! cert f args)              ; -> {:ok bool :measured m :bound b :c15-grown g :c15-bound b15 :claims [...]
                                            ;     :failed [...]}; sizes from args by param name
(vs.cost.pin/marginal thunk)                ; -> {:blocks :freed :c15-grown :classes}: a window of THREE calls less a
                                            ;    window of TWO, after one warm call: what one more call takes (the
                                            ;    axiom pins)
(vs.cost.pin/kept thunk)                    ; the blocks (thunk) leaves LIVE, its value held (the class census), to
                                            ;    within `resolution`
vs.cost.pin/resolution                      ; 1024: the live census's noise on this kernel (§2.7, §7 Q13)
(vs.cost.pin/assert-pin! cert f args)       ; throws {:vs.cost/pin-exceeded {:def :measured :bound :claim}} when not ok
(vs.cost.pin/pin-balanced! cert f small large) ; fails when kept(small) or kept(large), less `resolution`, is over the
                                            ;    `cost kept` bound at that size
(vs.cost.pin/pin-sigma! cert f args)        ; step 9: the σ count of the call against `cost bound sigma`
```

A pin fails when `blocks > bound` at the arguments' sizes, or class 15's growth in bytes is over the `c15` bound; for
`no-alloc` also when `c15-grown > 0`; for `unboxed` when the measurement exceeds the bound computed with every `"box"`
row at 0; for `balanced` when a call leaves more than `resolution` blocks live over the `kept` bound, at either size
(below). A measurement over a checked bound is a soundness defect in an axiom row, the model or the checker (PLAN §6),
and it fails the gate.

**The window, as measured.** `lap!` is inside what it counts: a window between two laps holds the first lap's own
tail and the second's receipt block — an empty window reads 8 blocks allocated and 4 freed (classes 4, 5, 7), the
same every time. `measure` therefore takes two windows of one shape, around an empty thunk and around the caller's,
and answers their difference; an empty thunk reads exactly 0. Before each window it laps until two laps in a row are
equal with no class-15 change (at least four): what an earlier call let go is reclaimed at a later flush, and a lap
reports a class-15 change past 65,535 as a boxed number, and either would otherwise land in the window. The counters
are the calling thread's (`ThreadUnsafe_` globals of the instance): a call that allocates on another thread is not
measured. Class 15 is a net census change in bytes: an extent allocated and released inside the window does not show.

**The window counts the allocator, not the values.** A window holds every block the runtime allocated for the call:
the blocks of the values it made, and the blocks THE TALLY and the call boundary allocate to keep them (§2.4b). The
window's own scope is one of those: its log opens with a chunk (class 5) when the thunk answers a new vector, a new
closure or a var's vector, so `(fn [] [])` reads 2 blocks in a window, the root and that chunk, and a thunk that
answers nil, a boolean or a number in its permanent box reads none. `measure` and `pin!` report all of it.
`(marginal thunk) -> {:blocks :freed :c15-grown :classes}` answers what ONE MORE call allocates — a window around
three calls less a window around two, the thunk called once before either (six calls: the thunk must answer the same
each time) — so what a scope pays once, its log's chunk and its keep block, is in both windows and cancels. Three and
two, not two and one: the scope's second kept value makes its keep block (§2.4b), so a window around two calls less
one around one read `[]` at 2 blocks and a conj onto a 5-element vector at 4, one class-5 block over the values' 1
and 3, and the same block against three calls and against nine (§5). The axiom rows are pinned with `marginal`.

**Balanced.** A free is deferred to a flush, and a flush inside `lap!` runs while the counters are stopped, so
allocated-less-freed of a window is not what a call kept. `pin-balanced!` reads the live blocks instead
(`vs.memstat/classes`, the bitmaps' set bits) before and after the call, the laps settled each time, its value held.
It calls `f` once at the larger arguments first: a permanent box is made at a value's first boxing
(`program_runtime.vs:21809`) and stays, which is the process's and not the call's. The census has a **resolution**: a
block that reached zero stays set in its bitmap until a later flush, and how many are waiting changes from one
reading to the next (§5: a call of nothing read −204, −100 and −169 blocks; a call that built and dropped a
1,000-element vector 162, 236 and 349; running each call in a unit of its own, `rt-unit-begin` / `rt-unit-end`, did
not steady it). So `pin-balanced!` fails a kept set that passes its bound by more than `vs.cost.pin/resolution`
(1,024 blocks), which a kept set that grows with n does at a large enough n, and it cannot tell a smaller excess from
none. A census that resolves one call needs a kernel receipt of the blocks waiting in the zero queue, or an entry
that drains it; neither exists for a program (§7 Q13).

### 2.8 The scoreboard rows

Each row in `test/perf/scoreboard/prim_rows.clj` gets its claim on its own line, quoted so the JVM side still loads.
At the done bar every row carries at least `^:balanced`; a row carries the strongest claim its checked certificate
proves (`^:no-alloc`, or `^{:alloc '(<= …)}` with the inferred form copied from its certificate). The pins run on
copies of the rows in `test/vs/u7_scoreboard_claims_test.vs` (moved there from
`test/xfail/type-system/u7/u7_scoreboard_claims_test.vs`); gate 22 holds each copy's line byte-equal to the board's.

### 2.9 Where it runs

- **Every compile:** claims are read and certificates inferred where compiling already runs (§2.2). Nothing reaches the
  launch path: `vs -e` compiles only the expression (CLAUDE.md, "A fresh install's first `vs -e`"); a certificate is
  written only to a record or to a claimed definition's var.
- **Tier 2, gate 22** `bin/vs run toolchain/check-cost-certs.vs`: `check-record` over every record in `records/`;
  every record whose source definition declares a claim has a certificate proving it; `check.vs` ≤ 400 lines and its
  requires as above; the scoreboard copies equal the board. One `run_gate` line in `scripts/gate-battery` (as gate 21,
  :109) and one row in `docs/maintenance.md`'s tier-2 table.
- **Tier 2, gate 23** `bin/vs test test/vs/u7_scoreboard_claims_test.vs` and `test/vs/u7_axiom_pins_test.vs`: the pins.
- **Tier 3:** the same files, in the suite.

### 2.10 What building steps 1–4 settled (2026-12-11 ET)

Each line: what this skeleton said or left open, what was built, and why. The sections above already read as built.

| # | was | built | why |
| --- | --- | --- | --- |
| 1 | `axioms-id` = sha256 of `canonical rows` | strings escaped before `canonical` (§2.5) | `canonical` refuses `<`, `+` and a `:why`'s spaces (`schedule.vs:270`, `canon-word`); MEASURED: it throws on `"<"` |
| 2 | `:op` and `:call` arguments are atoms | arguments are nodes; only atoms have sizes (§2.3) | R7's own pattern nests `quot` in `<`, and the tests' CIRs nest ops |
| 3 | one resource, `blocks` | a second, `c15`, in bytes, with its own variables and bound line (§2.4, §2.6) | `lap!` counts class 15 only as bytes; a `blocks` bound says nothing of it, and `no-alloc` must cover it |
| 4 | a row always bounds everything | a row with no `:c15` bounds no class-15 bytes; its users are certified for `blocks` alone | a conj loop grows class 15 (§5), by a producer not yet read: no number is written for it (rule 19) |
| 5 | `["conj" ["any" "raw"]]` bounds `conj` | the row is for a vector receiver (`:of`), and `cir-of` must write the op only for one (§2.3) | `conj` on "any" reaches lists, sets, maps, lazy seqs and a deftype's own `cons` (`core.vs:5208`) |
| 6 | the checker regenerates R5 from the CIR | the certificate carries `cost callee` lines (§2.6) | a callee's bound is not in the caller's CIR; gate 22 compares the line with the callee's certificate |
| 7 | refusals `:negative …` | `:overflow` added; parts capped at 2³¹ − 1 (§2.7) | "+ - * on longs wrap" (PLAN §3a): the checker must not compute with a value that could wrap |
| 8 | `kept` line, no rule | the tail rule, §2.4a: a result holds its own blocks and what its arguments hold (`:holds`), a `let`'s local what its init holds | the checker cannot check a line it has no rule for; a first rule that counted an op's own `:kept` alone was under for `(conj v x)` on a vector the call made; unit 3 replaces the walk |
| 9 | `cost none` reasons `:recursion`, `:any` | also `:no-axiom :loop :size :callee :overflow`; a claim on those is refused `:no-bound` (§2.4) | each is a distinct way the rules give no bound; §2.2's `w` set is unchanged |
| 10 | `|v|` = `max(0, v)` of an integer | a non-integer number rounds up (§2.4) | a loop to 2.5 makes 3 trips |
| 11 | `measure` = two laps around the thunk | two windows (an empty one subtracted), the laps settled first (§2.7) | MEASURED: an empty window reads 8 blocks; a window after a large drop read 3 more and 381,008 B of class 15 shrunk |
| 12 | `balanced` pin = allocated − freed between two sizes | the live-block census against the `kept` bound, at both sizes, to a resolution of 1,024 blocks (§2.7) | frees are deferred, and a flush inside `lap!` is not counted; MEASURED: the census of a call that kept nothing read −204 to 402 |
| 15 | a row's pin measures one call | a pin measures one MORE call: `marginal` (three calls less two), or n more trips of a loop of the op (§2.5, §2.7) | MEASURED: a window around `[]` reads 2 blocks, the root and the log chunk of the window's own scope; two calls less one reads 2 as well, the root and the scope's keep block |
| 16 | a row's `:kept` is pinned | `:kept` is read from the code and not measured | the census cannot tell one call's blocks from none |
| 17 | `blocks` = what the rules count | the rules count the values' blocks; what the runtime allocates for a call beside them has no row (§2.4b, gap TS-U7.9, red) | MEASURED: the conj loop at 0 trips 5 over a bound of 1; `tally.vs`'s scope code was read as far as §2.4b cites |
| 13 | `<lf>` example `3 n:1/32 m:2` | `3 m:2 n:1/32` | "sorted by name" |
| 14 | the checker requires `vs.meter.schedule` and `vs.toolchain.sha256` | it requires `clojure.string` and `vs.cost.axioms` only | the id is computed in `vs.cost.axioms` |

## 3. The work, in dependency order

1. **The axiom table and its pins.** `src/vs/cost/axioms.vs`; `test/vs/u7_axiom_pins_test.vs` (one deftest per row,
   `vs.cost.pin/measure` of the op at two sizes). Fast loop: a new namespace, no corpus change yet. Turns green: the
   axiom half of `u7_pin_exceeded_test.vs`.
2. **The pin harness.** `src/vs/cost/pin.vs` over `vs.memstat/lap!`. Turns green: `u7_pin_exceeded_test.vs`, and
   `an-empty-lap-reads-zero` in `u7_no_alloc_test.vs` (the instrument's precondition: an empty window reads 0).
3. **The inference, pure.** `src/vs/cost/infer.vs`: `claims`, `holds?`, `constraints`, `solve`, `certificate`, over a
   CIR given as data. Turns green with step 4: `u7_tampered_cert_test.vs`.
4. **The checker.** `src/vs/cost/check.vs` (§2.7). Turns green: `u7_tampered_cert_test.vs`.
5. **The analyzer hook** (PROBE PAIR, then a LANDING: `analyzer.vs` and two new corpus files). `cir-of` over unit 1's
   typed core; the claim reading and refusal of §2.2 in `vs-def-core` / `vs-def`; the var-metadata certificate of
   §2.6. Turns green: `u7_no_alloc_test.vs`, `u7_conj_loop_bound_test.vs`, `u7_no_claim_never_refused_test.vs`.
6. **Certificates in records** (LANDING, with packs: `records.vs` is a front source). The compile output carries the
   `cost` lines beside `inline` (`records.vs:1696`); `record-text` (:1886) writes them; `read-record` already steps
   over them (:320–321). Every record changes, so the landing re-mints the universe. Steps 5 and 6 share ONE probe
   pair and one landing; their change list (both corpus files, the analyzer hook, `records.vs`, the axiom table as
   pinned in step 1) is frozen before the pair is linked (rule 22). Turns green: `u7_record_cert_test.vs`.
7. **Gate 22.** `toolchain/check-cost-certs.vs`, its `run_gate` line, its `docs/maintenance.md` row. Turns green:
   gate 22 PASS on the landed pair.
8. **Claims on the board.** Claims on `prim_rows.clj`'s 34 rows; the test's copies; gate 23. Turns green:
   `u7_scoreboard_claims_test.vs` — the done bar.
9. **σ.** A `sigma` resource: σ fees per metered block from `vs.meter.schedule` over the record's module
   (`src/vs/toolchain/wasm.vs`), loop counts from the CIR's R7/R8 potentials; its pin needs the σ counter, which does
   not exist (§1). Until it does, a declared `^{:sigma …}` is refused `:no-sigma-counter` (never silently accepted).
   Turns green: `u7_sigma_test.vs`, once the counter exists (§7 Q1).

## 4. The tests (`test/xfail/type-system/u7/`, and `test/vs/` once green)

Moved to `test/vs/` with steps 1–4 (2026-12-11): `u7_pin_exceeded_test.vs` and `u7_tampered_cert_test.vs`, unchanged.
Added there with the same steps: `u7_axiom_pins_test.vs` (one deftest a row of the axiom table, named by the row's
`:pin`, each a measurement of one more call, and one holding the table and the file to each other), `u7_pin_test.vs`
(the harness: an empty window reads 0, also after a large drop; what one call and one more call of a known allocation
read; sizes and bounds; an inferred conj-loop bound pinned at n = 1,000 and 100,000; a raw loop's `^:no-alloc` and
`^:unboxed` proved and pinned at 1,000 and 140,000 trips; `balanced` both ways, to its resolution) and
`u7_check_rules_test.vs` (R2–R12 one by one over hand-written CIRs, each certificate then tampered with and refused;
the `cost none` reasons; claims read from metadata; `def-certificate!`'s refusals; the numbers the checker will not
compute with; the checker's 400-line ceiling and its two requires). `an-empty-lap-reads-zero` of `u7_no_alloc_test.vs` is green
as `u7_pin_test/an-empty-window-reads-zero`; the file itself stays red until step 5.

Added RED with the same steps, here under `u7/`: `u7_scope_bookkeeping_test.vs` (gap TS-U7.9, §2.4b) — three pins of
certificates that check and measure over their bound: the conj loop at 0 trips, a loop that answers its vector, a raw
loop that answers its long. It turns green when the rules count what the runtime allocates for a call, and it is the
reason `u7_conj_loop_bound_test.vs` pins "at three sizes" will need sizes above 0 or that fix.

Gap ids (each file's `;; gaps:` line):

| id | gap |
| --- | --- |
| TS-U7.1 | claims are read from a definition's name; a declared claim the certificate does not prove is refused by name |
| TS-U7.2 | linear AARA inference writes a certificate (CIR, LP solution, bound) per definition |
| TS-U7.3 | the checker re-derives the LP and refuses a tampered certificate |
| TS-U7.4 | the pin harness measures each claim, and a measurement over the bound fails |
| TS-U7.5 | an undeclared definition with no bound compiles, with a `cost none` certificate |
| TS-U7.6 | every scoreboard row carries a checked claim and its pin agrees (the done bar) |
| TS-U7.7 | records carry certificates in their digest; gate 22 re-checks every record |
| TS-U7.8 | the σ resource: a bound and its pin (no counter exists) |
| TS-U7.9 | a bound covers every block the allocator counts for the call: the values' blocks and what the runtime allocates for them (THE TALLY's scope log and keep block, a carrying loop's entry, a long result's box). Found by the pins of steps 1–4, 2026-12-11 (§2.4b) |

| file | deftest | asserts | green at |
| --- | --- | --- | --- |
| `u7_no_alloc_test.vs` | `an-empty-lap-reads-zero` | `measure` of a no-op reads 0 blocks, 0 class-15 bytes | 2 |
| | `a-no-alloc-defn-is-certified` | a `^:no-alloc` arithmetic defn: certificate checks, bound zero, claim line present | 5 |
| | `a-no-alloc-loop-is-measured-at-zero` | a `^:no-alloc` counted loop: checks; pins at n = 0, 1,000, 100,000 (past 65,535) measure 0 | 5 |
| | `a-no-alloc-claim-on-an-allocating-defn-is-refused` | `eval` of a `^:no-alloc` conj loop throws `:vs.cost/refused` with `:claim :no-alloc`, `:why :exceeds` | 5 |
| `u7_conj_loop_bound_test.vs` | `a-conj-loop-gets-a-linear-bound` | the bound's only term is `n`, its coefficient > 0; an R7 potential `p.N` exists; `solve` of `constraints` equals the certificate's `lp` | 5 |
| | `a-declared-bound-is-checked-against-the-inferred-one` | `holds?` true for the bound raised by 1 on each term, false for `n`'s coefficient lowered, false for `[:no-alloc]`, false against no bound | 5 |
| | `the-pin-agrees-with-the-bound` | pins at n = 0, 1,000, 100,000 ok; the measurement grows with n | 5 |
| `u7_tampered_cert_test.vs` | `an-untouched-certificate-checks` | a hand-written CIR's certificate checks | 4 |
| | `a-lowered-loop-potential-is-refused` | `p.N` set to 0 and the bound rewritten to match: refused `:constraint` at R7 | 4 |
| | `a-bound-that-disagrees-with-the-lp-is-refused` | bound line lowered alone: refused `:bound` | 4 |
| | `a-missing-lp-line-is-refused` | one `cost lp` line dropped: refused `:missing-var` | 4 |
| | `a-foreign-axiom-table-is-refused` | `axioms=` changed: refused `:axioms` | 4 |
| `u7_pin_exceeded_test.vs` | `a-measurement-over-the-bound-fails-the-pin` | a certificate claiming 0 for an allocating fn: `pin!` not ok, `assert-pin!` throws `:vs.cost/pin-exceeded` | 2 |
| | `a-growing-kept-set-fails-balanced` | a fn that keeps what it builds: `pin-balanced!` not ok | 2 |
| | `every-axiom-row-names-its-pin` | each `vs.cost.axioms/rows` entry has `:pin` and `:why` | 1 |
| `u7_no_claim_never_refused_test.vs` | `an-unboundable-defn-compiles-and-runs` | a recursive allocating defn with no claim runs; its certificate is `cost none :recursion` and checks | 5 |
| | `a-declared-claim-it-cannot-infer-is-refused` | the same body with `^{:alloc '(<= (* 100 n))}`: refused `:recursion` | 5 |
| | `a-dynamic-call-is-any-not-an-error` | a defn calling through `resolve` compiles and runs; `cost none :any` | 5 |
| | `a-zero-cost-recursion-is-no-alloc` | a self-recursive defn with no allocation proves `^:no-alloc` (R12) | 5 |
| `u7_record_cert_test.vs` | `a-core-record-carries-a-checked-certificate` | `records/vs.core/prog--identity/record` has `cost v1`, checks, bound 0 | 6 |
| `u7_scoreboard_claims_test.vs` | `every-row-carries-a-checked-claim` | each of the 34 copies: a claim, a certificate that checks and proves it | 8 |
| | `every-rows-pin-agrees` | each row's pins at n = 1,000 and 10,000 | 8 |
| | `the-copies-are-the-boards-rows` | each copy's line equals its line in `prim_rows.clj` | 8 |
| `u7_sigma_test.vs` | `a-sigma-bound-is-certified-and-pinned` | `long-add`'s σ bound checks, grows with n, and the σ count is under it at n = 1,000 and 100,000 | 9 |
| | `a-sigma-claim-compiles-once-the-counter-exists` | a `^{:sigma …}` equal to the certificate's own bound rounded up compiles | 9 |

## 5. The measurements

| what | baseline | command |
| --- | --- | --- |
| each scoreboard row: blocks at n = 1,000 / 10,000 against its bound | unmeasured: phase 0 receipt | `bin/vs test test/xfail/type-system/u7/u7_scoreboard_claims_test.vs` |
| the board itself must not move (certificates change no code) | the scoreboard on main, unmeasured: phase 0 receipt | `vs bench` (`test/perf/scoreboard/scoreboard.vs`), before and after the landing |
| compile cost of inference per edit | `t-edit` 0.556 s (`toolchain/prices.tsv:34`) | `toolchain/fast-loop <dev-image.wasm>` on the landed dev image |
| module bytes unchanged by the certificates | every `module … sha256:` line of `records/` before and after | compare the `module` lines of the two trees (the `cost` lines are the only difference) |
| gate 22 and gate 23 prices | none yet | `scripts/gate-battery`, its two rows; a row in `toolchain/prices.tsv` once measured |

The unit moves no row by design: PLAN §8 states its rows as "the claims make the board's numbers guarantees".

**Measured with steps 1–4** (2026-12-11 ET; the shipped pair of main `118cc688a50`, records release 0.9.5.65, this
session's 4-core Linux box; `bin/vs run` of a probe calling `vs.memstat/lap!` as §2.7's window does; blocks are of
classes 0–14, by class in brackets as `class×count`):

| what | read | from the code |
| --- | --- | --- |
| an empty window, raw | 8 allocated, 4 freed [4×2, 5×2, 7×4], six of six | the lap's own tail and receipt (§2.7) |
| an empty window, as `measure` answers it | 0, four of four | — |
| `[]` | 1 [7×1] | `vec_create`, the root |
| boxing 65,535 · 65,536 · −1,024 · −1,025 | 0 · 1 · 0 · 1 [3×1] | `cbox_i32`'s permanent range, `program_runtime.vs:21809` |
| one `conj` of a small number onto a vector of 0 · 31 · 32 · 1,056 · 32,800 | 3 · 3 · 3 · 5 · 6 (1 freed each: the staging slot) | `vec_conj_off`; the row's 9 is the same path at the deepest trie |
| the same with 70,000 (boxed afresh) | one more [3×1] | the row's tenth block |
| `count` of a vector, any size | 0 | — |
| `(fn [x] x)` · `(fn [x] (+ x k))` | 1 · 1 [4×1] | `clo_new` |
| `seq` of a vector of 1 · of 32 or more; `next` on it | 14 · 76 (39 freed); 0, or 6 at a 1-element vector | not read: **no `seq` / `next` row**, so R8 certifies nothing yet |
| a conj loop (§4's `conj-loop`) at n = 1,000 · 10,000 · 100,000 | 45 · 335 · 37,704 blocks (the last: 3,229 leaves and 34,463 boxes of i ≥ 65,536) | under the bound `1 + 10·n` |
| the same loop's class 15 | 0 B · 86,064 B · 1,560,688 B grown, released at a later flush; one persistent `conj` alone grows 0 | **producer not read**: the conj rows carry no `:c15` (§2.10 row 4) |
| the first boxing of each value 40,000–65,535, in a loop | 25,529 blocks [class 3] once, 1 the next time the same loop ran | `cbox_i32`'s wide table is filled at first use |
| `long-add` (§4), which answers its long sum: by name at the literal 1,000 · as `pin!` calls it at 1,000 · through a defn that calls its parameter at 70,000 · 140,000 | 1 [3×1] · 2 [3×1, 5×1] · 7 [3×6 (5 freed), 5×1] · 7, 0 class-15 bytes | the result's box (499,500 is past 65,535), and the log chunk of the scope that owns it; 4 of the 7 are that call shape's (below): **what step 5's `^:no-alloc` pin on it reads until unit 2 and TS-U7.9** |
| the same loop answering a boolean, as `pin!` calls it (`(f a)` from a closure that holds `f`), at 1,000 · 140,000 trips | 0 · 0 | pinned green with `^:no-alloc` and `^:unboxed` proved (`u7_pin_test.vs`) |
| the same, through a defn that calls its parameter at 2,000 · 70,000 · 140,000 trips; through `apply` at 140,000 | 4 · 4 · 4 [3×4, all freed]; 4 | the call shape's, at every trip count; not read (§2.4b) |
| the same, called by name on a var's value, at 2,000 · 70,000 · 140,000 trips | 0 · 65,904 [class 3, 4,465 freed] · 74,465 [class 3, all freed] (`long-add` the same way: 4,468 · 74,468 at 70,000 · 140,000) | a box a trip: under 65,536 the boxes are the permanent ones, made at first use and kept; past it one block a trip. The call by name is compiled differently from the call through a fn value; **not read — unit 2's ground** |

**Measured after the first test run of steps 1–4** (the same pair and box; `bin/vs run` of probes 5, 6 and 7 and of
the test files; a reading is the window of §2.7, an empty window subtracted, the same on every repeat unless said):

| what | read | from the code |
| --- | --- | --- |
| a thunk that answers `[]` · a new closure · a var's vector · `(conj v5 :x)`, one call in a window | 2 [5×1, 7×1] · 2 [4×1, 5×1] · 1 [5×1] · 4 [4×1, 5×1, 7×1, 8×1] | the value's blocks and one class-5 block: the log chunk of the window's own scope (`tally.vs:3212`, `:768`) |
| two calls of a thunk in a window less one: `(vector)` · `(conj v5 :x)` · a conj onto 32 · onto 33 elements · a var's vector · nil | 2 [5×1 freed, 7×1] · 4 [4×1 freed, 5×1 freed, 7×1, 8×1] · 4 [4×1, 5×1, both freed, 7×2] · 4 · 0 · 0 | the value's blocks and one class-5 block, allocated and freed: the scope's keep block, made at its second kept value (`tally.vs:309`, `:328`) |
| three calls less one · nine less one, of `(vector)`; three less one of the conj | 3 [5×1, 7×2] · 9 [5×1, 7×8]; 7 [4×2, 5×1, 7×2, 8×2] | the same one class-5 block at any count: it is the scope's, not the call's |
| so one MORE call, three less two (`marginal`) | `(vector)` 1 [7×1], the conj onto 5 elements 3 [4×1 freed, 7×1, 8×1] | the value's blocks alone: the tests' pins |
| the same copies written in one body, `(let [a (vector) b (vector)] nil)` less `(let [a (vector)] nil)` · of two closures less one · of two `count`s less one | 2 [5×1, 7×1], as through a thunk · 1 [4×1 freed] · 0 | — |
| a thunk that answers nil · a boolean · a number in its permanent box | 0 | no scope owns anything |
| a `let` that binds a new vector and answers its count | 4 [4×1 freed, 7×3]: the vector's root and the conj's three | no scope block |
| a loop that carries a parameter's vector and allocates nothing, 3 trips | 3 [3×1, 4×1, 5×1 freed] | the carry scope (§2.4b); classes 3 and 4 not located |
| the conj loop at n = 0 · 1 · 32 · 33 · 64 · 1,000 · 10,000 | 5 · 6 · 8 · 9 · 10 · 45 · 336 (and 341 once) | under `1 + 10·n` from n = 1; over it at n = 0 |
| the same loop answering its vector, at n = 0 · 1 · 33 · 1,000 | 6 · 7 · 10 · 46 | one more class-5 block than the loop that answers a count |
| the live census around a call of nothing, three times | −204 · −100 · −169 blocks (of about 93,800 live) | blocks at zero wait in the queue for a later flush (`tally.vs:1355` `tl_zq_put_d`); 107 to 360 entries were queued |
| the census around a build-and-drop of 1,000 elements · of 10,000 | 162, 236, 349 · 31, −126, −92 | the same; a unit around the call (`rt-unit-begin` / `rt-unit-end`) read 401, −118, −147 |

## 6. Dependencies

| unit | what crosses |
| --- | --- |
| 1 | per definition, its typed core and each binding's U1 table entry (`:name`, `:in-flight`): `cir-of` reads them for `rep` and for the A-normal form. If unit 1 records no typed core, step 5 adds the CIR emission itself |
| 2 | the raw/boxed representation unit 2 makes the rung follow: `rep` `"raw"` must mean the emitted code holds no box, or `^:unboxed` and `^:no-alloc` pins fail |
| 3 | the ownership summary per definition (owned/borrowed/shared per value; what escapes through the result): the static half of `balanced` and the `kept` bound |
| 5 | the fusion certificate's sink node (a CIR node index): `sink-only` |
| 6 | theorem 4, cost soundness, over these rules R1–R12 and the axiom table's meaning; the differential check, which is what ties a CIR to its module (§7 Q3) |
| 4 | none directly; a σ budget or allocation ceiling as a §4.1 constraint reuses `holds?` |

## 7. Open questions, each with a recommendation

1. **The σ pin has no counter** (§1: the injector and any fuel reader are absent). Recommend: the σ resource and its
   pin are step 9, built on the injector of `docs/metering.md` (`vs.toolchain.meter`, the name `schedule.vs:41`
   reserves) once it exists; until then a declared `^{:sigma …}` is refused by name, and the done bar is met with the
   allocation claims, which PLAN §6's claim table is made of.
2. **Unquoted bounds.** PLAN §6 writes `^{:alloc (<= (* 2 n))}`. Name metadata is evaluated (`analyzer.vs:1965`; the
   same in Clojure's `def`, NOT VERIFIED here on a JVM), so that form throws at load on both sides of `prim_rows.clj`.
   Recommend the quoted form `^{:alloc '(<= (* 2 n))}` (§2.1), not a special case in the evaluator.
3. **What ties the CIR to the code?** The checker proves the bound for the CIR it is given; the CIR rides in the same
   record as the module and inside its digest. Re-deriving it from source in the checker would put the reader and the
   macroexpander in the trust base. Recommend: carry the CIR; the link CIR ↔ module is unit 6's differential check
   plus this unit's pins.
4. **Bounds v1 cannot express.** A loop inside a loop over two parameters (`list-walk`, `vec-seq-walk`, `vec-reduce`)
   costs degree 2 when its inner step allocates (`list-walk`'s `next` does: GEOMEAN-LEVERS §4.2 P5); amortized costs (a transient's leaf every 32) need
   potential in data. Recommend: those rows carry `^:balanced` at the done bar; multivariate degree-2 potentials and
   data potentials are a later extension of R7/R8 with the same certificate lines (more `lp` variables), and a general
   exact simplex enters `vs.cost.infer` only then.
5. **Program definitions have no record.** The scoreboard rows are a program. Recommend the var-metadata certificate
   of §2.6, attached only to claimed definitions or an opted-in namespace, so no unclaimed program pays for it.
6. **Settlement.** `vs.meter.input/checked-count` reads a committed argument's count; a certificate's bound at that
   count is what a verifier compares a metered run to. Recommend: no work here; the bound's `|x|` is defined as that
   count so the two agree.

Raised by steps 1–4 (2026-12-11), each measured in §5:

7. **What grows class 15 in a conj loop?** 1,560,688 B at n = 100,000, none for one persistent `conj`. The producer
   has not been read (candidates seen, not confirmed: the linear accumulator of `vec_conj_lin`, `vec.vs:875`, or the
   tally's log). Until it is, the conj rows bound no class-15 bytes. Recommend: read it in step 5, then either give the
   rows a `:c15` or add a loop rule; no row gets a number before that (rule 19).
8. **Receiver kinds.** `conj` and `count` dispatch on their receiver, up to a deftype's own method. The rows are for a
   vector (`:of`). Recommend: `cir-of` writes the op only where unit 1's type says vector, and rows for lists, sets and
   maps are added one by one, each from its kernel path with its pin.
9. **`seq` and `next` have no row**, so R8 certifies nothing yet: `seq` of a vector measured 76 blocks, and its code
   (`core.vs`) has not been read for a bound. Recommend: rows in step 8, when a scoreboard row first needs them.
10. **A raw loop that answers a long is not at zero today.** `long-add` reads 2 blocks as `pin!` calls it at
    n = 1,000 — its result's box and the log chunk of the scope that owns it — and called by name on a var's value
    it boxes once a trip (§5). The same loop answering a boolean reads 0 at 140,000 trips and is pinned green with
    `^:no-alloc` proved. The rows are right (n more trips allocate nothing: the raw pins); the result's box is not
    in the model. Recommend: unit 2 removes the boxes (its done bar); the rest is Q12.
11. **Permanent boxes.** A value in −1,024..−1 or 4,096..65,535 is boxed once per process, at first use. `blocks`
    counts that (the raw conj row's tenth block covers it); the `balanced` pin runs the call once first so that it is
    not read as kept. Recommend: keep both; state it in theorem 4's reading of "allocates" (unit 6).
12. **The runtime's own blocks have no rows** (§2.4b, gap TS-U7.9, `u7_scope_bookkeeping_test.vs` red). The window
    counts the allocator; the rules count the values. Two ways to close it, and they are not exclusive. (a) Rows and
    rules: a constant for each construct that opens a tally scope (its log's chunk, and its keep block when it keeps
    a second value), a coefficient for the log's growth, the boundary's box by the definition's result — read from
    `tally.vs` (its scope section is about 1,000 lines, `:3154`–`:4138`) and the emitter's scope rules
    (`jit_wasm.vs:11800`–`:12560`). (b) A second receipt: the kernel's alloc tracking
    counts the tally's own allocations (`tl_alloc`) apart from the rest, so a lap answers values and bookkeeping
    separately and each is bounded as its own resource. (b) is a kernel port edit, so it lands with a probe pair.
    Recommend (a) for the claims the board needs first (`no-alloc`, `unboxed`, `sink-only`: bodies whose scopes own
    nothing), and decide (b) with unit 3, whose ownership summary changes which scopes materialize.
13. **The balanced pin cannot resolve one call** (§2.7: the census moves by hundreds of blocks with the zero queue).
    Recommend: a kernel receipt of the blocks waiting in the zero queue (a row of `rt-kstat-tally`), subtracted from
    the census; with (b) of Q12 it is one kernel edit and one landing. Until then `balanced` is proved by the checker
    and pinned only against growth.

# Unit 7 — Cost types and certificates

Written 2026-12-11 ET from valuescript main `73cc31ba0f2`. It is the skeleton of unit 7 of
[`PLAN.md`](PLAN.md); the tests it names are under `test/xfail/type-system/u7/`. Every file, line and name below was
read this session unless it is marked NOT VERIFIED. No number in it is a measurement of this unit: where a baseline is
needed it reads "unmeasured: phase 0 receipt" (`docs/receipts/2026-12-11-type-system-phase0/`).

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
      [N :op "<op>" ["<rep>" …] atom …]                 ; a primitive with an axiom row; rep per argument
      [N :call "<qualified>" atom …]                    ; a definition with a certificate
      [N :loop [["<name>" node] …] node]
      [N :recur node …]
      [N :fn ["<captured>" …]]                          ; a closure literal: its allocation only
      [N :any "<reason>"]                               ; nothing known: no bound
atom  [N :var "<name>"] | [N :const …]
rep   "raw" | "box" | "any"                             ; from unit 1's table: in-flight [i64]/[f64]/[i32] scalar
                                                        ; is "raw"; a number in a handle is "box"; else "any"
```

`rep` comes from the U1 type table's `:in-flight` (`docs/wave8-perf/P3-immediates.md` §5.2, the table's shape).

### 2.4 The rules — one set, generated by the inference, regenerated by the checker

`C(N)` is a linear form `c0 + Σ cᵥ·|v|` over the definition's parameters; `|v|` is `count` for a counted value,
`max(0, v)` for an integer. `≥` between forms is term by term. `A(op, reps)` and `Bᵢ(op, reps)` are the axiom row's
constant and size coefficients. Every variable is ≥ 0.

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

This is AARA's linear, non-amortized fragment: potential sits on the inputs (`cᵥ`) and on the interval `t − i` of a
counted loop (`p.N`, released one unit an iteration); no potential moves into data. Amortized bounds (a transient's
leaf every 32 `conj!`) and degree-2 bounds (a loop inside a loop over a parameter) are outside it (§7 Q4).

**The solver.** v1's constraint graph has one cycle kind only (R12's self call), so the least solution is computed by
one bottom-up pass (each `C(N)` the max or sum its rule names), with R12's zero fixpoint; `(vs.cost.infer/solve lp)`
returns it. No general LP solver is needed while that holds; the checker never solves, it substitutes.

```
(vs.cost.infer/constraints cir axioms callee-sigs) ; -> {:vars ["c.1" "p.1" …] :rows [{:rule :R7 :node 1 :lhs "p.1" :rhs [...]} …]}
                                                    ;    or {:none :recursion :node n}; axioms nil = vs.cost.axioms/rows
(vs.cost.infer/solve lp)                            ; -> {"c.1" lf, "p.1" lf, …}
(vs.cost.infer/certificate cir opts)                ; -> certificate text; opts {:axioms :callees :claims}, each optional
(vs.cost.infer/parse-certificate text)              ; -> {:cir :lp {"c.1" lf …} :bound lf :kept lf :claims […] :none […]}
```

A linear form at an API surface is `{:const r :coef {"n" r}}`, `r` an exact rational written `[num den]`
(`den > 0`, lowest terms); the checker does its own `[num den]` arithmetic on longs, and an overflow is a refusal.

### 2.5 The axiom table (`vs.cost.axioms`)

```
(def rows
  {["conj" ["any" "raw"]] {:blocks <A> :size [<B₀> <B₁>] :kept <K> :pin "u7_axiom_pins_test/conj-any-raw" :why "<code read>"}
   …})
(defn axioms-id [] (str "sha256:" (vs.toolchain.sha256/hex (vs.meter.schedule/canonical rows))))
```

Values are integers or `[num den]`; `canonical` (`schedule.vs:279`) refuses floats and symbols, so the table is
written with strings and integers. Each row's bound is set from the code it describes (`vec.vs`'s path copy, the box
rule past 65,535) and pinned by a measured test; no value is written here (rule 19). A row the pin exceeds fails its
pin; the row is fixed, never the pin.

### 2.6 The certificate — exact lines

In a record: after the `inline` lines and a `link` line, before `layout` (`record-text`, `records.vs:1886`). The
lines are inside the record digest (they are not provenance, `records.vs:197`): a caller's bound is computed from its
callees' bounds, so a changed bound must move the caller's stamp.

```
cost v1 resources=blocks axioms=sha256:<64 hex>
cost cir <pr-str of the CIR>
cost lp c.<N> <lf>                         ; one per node, sorted by N; the zero form is written 0
cost lp p.<N> <rational>                   ; one per R7 / R8 loop
cost bound blocks <lf>
cost kept blocks <lf>                      ; blocks the result may keep: 0 for a raw scalar, 1 a boxed one; absent = unknown
cost claim no-alloc | alloc <lf> | sink-only <N> | unboxed | balanced | sigma <lf>   ; one line per declared claim
```

`<lf>` text: the constant, then `name:coef` terms sorted by name, space-separated (`3 n:1/32 m:2`; the zero form `0`).
A definition with no bound writes `cost v1 …`, `cost cir …`, then `cost none <reason> <N>` and no `lp`/`bound`
lines. A definition with several arities suffixes `@<argc>` to `cir`, `lp`, `bound`, `kept` and `none`. A program
definition (no record) carries the same text, lines joined by `\n`, as its var's `:vs.cost/cert` metadata
(`defn-meta-form`, `analyzer.vs:2100`): only for a claimed definition or an `ns` with `{:vs.cost/certs true}`.

### 2.7 The checker and the pin harness

```
(vs.cost.check/check text)        ; -> {:ok true :bound lf :kept lf-or-nil :sigma lf-or-nil :claims [...]}
                                  ;    a `cost none` certificate checks: {:ok true :none [reason node]}
                                  ;    | {:ok false :refused [{:why w :rule r :node n :var v :lhs x :rhs y} …]}
                                  ;    w ∈ :axioms :cir-order :missing-var :negative :constraint :bound :claim :syntax
(vs.cost.check/check-record raw)  ; the same over a record file's bytes (its cost lines); a record with none -> {:ok true :none :absent}
(vs.cost.check/cert-of v)         ; (:vs.cost/cert (meta v))
(vs.cost.check/lf-zero? lf)
```

**Algorithm.** (1) Parse the lines; refuse a line out of grammar. (2) Refuse when `axioms=` is not
`(vs.cost.axioms/axioms-id)`. (3) Read the CIR; refuse indices that are not pre-order. (4) Walk the CIR once,
recognizing R7/R8/R9 by the patterns of §2.4 and generating each rule's constraints; every variable named must have an
`lp` line, every value must be ≥ 0. (5) Substitute and compare exactly; refuse the first failing row with its rule,
node and both sides. (6) Refuse unless `bound` equals `C(1)` and, for a self call, the R12 condition holds. (7) Check
each `claim` line with `holds?`'s rule (§2.1), re-implemented here. The checker requires only `clojure.string`,
`vs.meter.schedule` (for `canonical`), `vs.toolchain.sha256` and `vs.cost.axioms`; never the analyzer, never
`vs.cost.infer`.

**Size target: at most 400 lines** in `src/vs/cost/check.vs`, enforced by gate 22 (a fixed ceiling, not a ratchet).
Why: it is the part a reader must trust, so it must be readable in one sitting — one walk, twelve rules, rational
arithmetic and a line parser; ansatz's kernel, the other trusted piece, is 8,960 lines for a far richer logic
(PLAN §2), and `vs.meter.schedule`, a comparable data-and-canonical namespace, is 304.

```
(vs.cost.pin/measure thunk)                 ; -> {:value v :blocks a :freed f :c15-grown g :c15-shrunk s}
                                            ;    two lap! calls around (thunk); a = Σ lap[0..15), f = Σ lap[16..31)
(vs.cost.pin/size-of x)                     ; count of a counted value, max(0, x) of an integer, else nil
(vs.cost.pin/bound-at lf sizes)             ; the form at {"n" size …} -> [num den]
(vs.cost.pin/pin! cert f args)              ; -> {:ok bool :measured m :bound b :claims [...]}; sizes from args by param name
(vs.cost.pin/assert-pin! cert f args)       ; throws {:vs.cost/pin-exceeded {:def :measured :bound :claim}} when not ok
(vs.cost.pin/pin-balanced! cert f small large) ; kept(large) − kept(small) ≤ 0 when the kept bound is constant
(vs.cost.pin/pin-sigma! cert f args)        ; step 9: the σ count of the call against `cost bound sigma`
```

A pin fails when `blocks > bound` at the arguments' sizes; for `no-alloc` also when `c15-grown > 0`; for `unboxed`
when the measurement exceeds the bound computed with every `"box"` row at 0; for `balanced` when kept blocks grow
between the small and the large run. A measurement over a checked bound is a soundness defect in an axiom row, the
model or the checker (PLAN §6), and it fails the gate.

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

## 4. The tests (`test/xfail/type-system/u7/`)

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

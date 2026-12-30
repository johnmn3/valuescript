# Unit 7 — Cost types and certificates

Written 2026-12-11 ET from valuescript main `73cc31ba0f2`. It is the skeleton of unit 7 of
[`PLAN.md`](PLAN.md); the tests it names are under `test/xfail/type-system/u7/`. Every file, line and name below was
read this session unless it is marked NOT VERIFIED. No number in it is a measurement of this unit: where a baseline is
needed it reads "unmeasured: phase 0 receipt" (`docs/receipts/2026-12-11-type-system-phase0/`).

**Steps 1–4 are built** (2026-12-11 ET, branch `ts/unit-7`): `src/vs/cost/{axioms,pin,infer,check}.vs` and their tests
in `test/vs/u7_*`. Where building them settled something this skeleton left open or had wrong, the section below was
changed in the same commit and §2.10 lists each change with its reason; §5 holds what was measured. One thing they
found — the allocator counts blocks the rules did not, what the runtime allocates for a call beside the values it
makes (gap TS-U7.9) — is closed by the coordinator's (a) (§7 Q12, 2026-12-11 ET): the rules S1–S6 and seven `scope/…`
rows (§2.4b), each row pinned, and `test/vs/u7_scope_bookkeeping_test.vs` green. A `blocks` bound now covers what the
allocator counts for a call in the steady state §2.4b names; the kernel receipt that would count the tally apart, (b),
waits on unit 3. The coordinator's ruling on Q10 (§7, 2026-12-11 ET) is (ii): a claim covers the body only. The box a
number answered through a fn value takes at the generic entry is the call shape's, a row of the harness
(`vs.cost.pin/call-shape`, §2.7) that `pin!` subtracts and no rule charges; S6 charges only a definition that is not
raw-result (§2.4b).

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
| the σ injector `vs.toolchain.meter` (MW-1) | **written in this unit** (2026-12-14, §7 Q1): `src/vs/toolchain/meter.vs` (`inject`, `profile`), the charge `leg:k.mc` and the host words `vs.core/rt-meter-set!` / `rt-meter-left` (`program_runtime.vs` THE METER), the thread's meter word `ThreadUnsafe_THW_METER` (`thread_word.vs`), the driver hook `vs.jit-wasm/def-meter!` (`boot.vs` `$e4_emit`). Before it: named only at `schedule.vs:41` and `docs/metering.md:8`, and no fuel reader existed (`fuel` only in comments) | the σ pin's instrument (§3 step 9) |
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
  with `:dom d` added when the definition states a domain (§2.8 (B)),
  `w` ∈ `:no-bound :exceeds :recursion :any`, `n` the CIR node where the bound was lost. The tests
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
An argument is `"raw"` only where the rung consumes the op that takes it: a `let` or `loop` init, a `recur` argument,
an operand of a consumed op, an `if` test, an arm of a consumed `if`, a loop's exit, and the definition's result
(consumed: §2.10 row 22 — a raw-result definition answers its result raw, and the box around the call is the call
shape's, which S6 charges a non-raw-result definition and `pin!` subtracts from a raw-result one; the coordinator's
ruling, 2026-12-12 11:20 PM ET). An op in value position — a call's argument, a collection item — is the generic
`num-*` call, which boxes its result and its constants, so its arguments are `"box"` (`jit_wasm.vs:4001`, the
parameter edge; §2.4b, measured).
`cir-of` writes the reps by this rule; the checker does not re-derive it, so a `"raw"` sink is caught by the pin.

The names a CIR binds — its parameters, each `:let`'s and each `:loop`'s — are distinct: the scope rules (§2.4b) read
what a name is by the ops that take it, over the whole definition, so a rebound name would merge two values. The checker
refuses a CIR that binds a name twice (`:cir-order`), and `cir-of` (step 5) must rename a shadowing binder apart.
It renames where each binder binds, in the CIR's pre-order (`bind-name!`): the k-th binding of a source name gets a
`'<k>` suffix. *Amended 2026-12-15:* it renamed by the analyzer's slot, but the analyzer hands a closed scope's slot to a
later binder, so two binders on one slot kept one name. MEASURED on the base 40a0bda9b5e's records, gate 22 refused
1,177 certificates `:cir-order` (vs.macros/-sig-arities: a loop's `k`, then `(let [k …])`); pinned by
`cir-of-names-a-reused-slot-apart` in `test/vs/u7_check_rules_test.vs`.

*Amended 2026-12-16:* `cir-of` reads a program's loop as written where the analyzer's ZH rewrote it. ZH (`zh-walk-top`,
run on a program namespace's top-level forms before analysis) makes a loop that builds a local seeded `[]`, `{}` or a
name a transient one, written through THE TRANSIENT WRITE DOOR: `(transient [])` at the init, `(let [r (rt-conj-door v
x)] (if (rt-same? r v) r (conj! v x)))` at the recur, `(persistent! v)` at the exit, and a guard that keeps the
as-written loop beside a name's. `cir-of` reads the init back as `[]` (a name's as the name), the door as `(conj v x)`,
`persistent!` of the local as the local and a `conj!` on it as `conj`, so the certificate's rows are the as-written
loop's; S3's builder is ZH's own (§2.4b). An assoc door is not read back: it stays `:any`, and so does a loop seeded by
a name of no known kind, as it is written (its conj receiver; the guard's `vector?` `map?` `record?` `nil?` have no rows). MEASURED before (pair pmt4,
ts/unit-7 cc6e40182ee): `u7_conj_loop_bound_test`'s conj loop read no bound (`(:none lp)` `:any`), no size term and no
counted loop. A program's double literal is `(vs.core/rt-dbl-bits hi lo)` and a long past 32 bits `(vs.core/rt-lng-bits
hi lo)` (`analyzer.vs` `num-literal-node`): `cir-of` writes the first `[N :const :other]` and the second its value; both
were `[N :any "no-axiom …"]`. Read on pmt4 with the new `cir-of` loaded: the scoreboard's double-add, `cost none :any 3`
before, is bound 3 (its double result's S6 box), and `(+ n 5000000000)` `cost none :overflow 1` where it was `:any`.

### 2.4 The rules — one set, generated by the inference, regenerated by the checker

`C(N)` is a linear form `c0 + Σ cᵥ·|v|` over the definition's parameters; `|v|` is `count` for a counted value and
for a string (UTF-16 units, as `count` answers: `"x😀y"` is 4, MEASURED 2026-12-11 11:15 PM ET; a string is not
`counted?`; agreed with unit 6, whose `VsM.sizes` already counts a string's UTF-16 units, in/u6.md 11:24 PM ET on ts/mailbox), `max(0, v)` for an integer, and `max(0, ⌈v⌉)` for any other finite number (a loop counting up to 2.5 makes 3 trips, so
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
`loop`'s local may hold all the call allocated, unless it is raw (§2.4b: a number carried in no slot holds nothing);
anything else (a `:fn`) may hold all the call allocated — its blocks bound, which also caps a sum that passes it. So `(let [v (conj [] x)] (conj v x))` keeps 17 of its 19 blocks,
`(count v)` in its place keeps 0, and `(conj v x)` on a parameter `v` keeps the conj's own 8
(`u7_check_rules_test/kept-follows-what-the-result-is-built-from`). The line is written only when every op has a row
and every callee a kept form; the checker refuses a `kept` line below what this walk derives. A result S6 charges
(§2.4b) also holds its box: one block more, and the sum is capped at the blocks bound, all the call allocated. A
definition that is raw-result holds none: its box is the call shape's (§7 Q10, ruling (ii)). Unit 3's ownership
summary replaces the walk in step 5.

**§2.4b What the runtime allocates for a call: the rules S1–S7 (gap TS-U7.9, closed by (a), §7 Q12; S7 2026-12-16).**
`blocks` is what `vs.memstat/lap!` counts, the allocator's blocks of classes 0–14, and the runtime allocates blocks for
a call beside the values the call makes. Seven rules charge them, each from a `scope/…` row of the axiom table (§2.5),
at the node whose construct makes them; the inference and the checker apply the same seven (`scope-terms` in
`vs.cost.infer`, `scope` in `vs.cost.check`), as terms added to that node's R-rule row. They read four facts off the
definition:

- **held**: the parameters and every name an op takes as `"any"` or `"box"`; **raws**: the names some op takes as
  `"raw"` that are not held (a loop carries them in no slot);
- **raw-result**: every leaf of the result answers a number made in raw flight — an integer constant, an op whose row
  `:answers "number"`, a name all of whose sources are (a `let`'s init; a `loop`'s init and its recurs' arguments); a
  self call answers what the other leaves do. A parameter is no source: a `let` of a parameter answers the parameter's
  own box (0 blocks at 100,000), and a loop counting from a parameter carries it, past 2³¹ in a class-5 keep block
  (§5, probes 14–15). Such a definition's box is the call shape's (§2.7), and S6 charges nothing;
- **boxed**, unless raw-result: the leaves of the result (its tail positions, §2.4a) that may answer a number from raw
  flight — an op whose row `:answers "number"`, a name that is not held, an integer constant outside −1,024..65,535;
- **heap**: whether some leaf may answer a heap value — a name that is not raw, an op whose row answers no scalar
  (no `:answers`), a call of another definition, a `:fn`.

| rule | at | charges | row | read from |
| --- | --- | --- | --- | --- |
| S1 keep | an `:op` whose row `:holds`; a `:call` of another definition, or a self call when the result may be heap; a `:loop` whose value may be heap | ½ block each: a closing scope's value is kept into the open one, the first in its frame, the next 26 in one keep block, then a block per 2,553, so k kept values make at most k/2 | `scope/keep`, [1 2] | `tally.vs:4126` `tally_scope_close` → `:3624` `tl_keep_in_owned`, `:3640`, `:3655`; freed at the toss, `:3964` |
| S2 carry | a `:loop` that binds a held name | 1: the carry scope's keep block, freed at the exit | `scope/carry`, 1 | `jit_wasm.vs:12499` `w5-emit-loop-at2`, `:11819`; `tally.vs:3672` `tally_keep_set`, `:3267` |
| S3 builder | a `:loop` binding of a held name seeded by `[]` or by a name | 4 seeded by `[]`; 16 + \|s\|/28 by a name with s items | `scope/builder` [] and ["any"] | `analyzer.vs:12318` ZH/P9; `program_runtime.vs:20759` `accnew`, `:23786` `accvec`; `vec.vs:1713` |
| S4 drop | a `:let` whose init is a `:call` or a `:fresh` op | 1: the sink its last-use drop runs in, freed | `scope/drop`, 1 | `analyzer.vs:23195` A1; `program_runtime.vs:30864`; `retire.vs:827` → `:785` → `:791` |
| S5 supersede | each `:recur` argument that is an op whose row `:holds` | 1 a trip: the same sink | `scope/supersede`, 1 | `analyzer.vs:23203` A2; `program_runtime.vs:30867`; `retire.vs:835` |
| S6 box | each boxed leaf, of a definition that is not raw-result | 3: the box the result holds and, for a long past 32 bits, a block for each word outside −1,024..65,535, freed (a double 2) | `scope/box`, 3 | `jit_wasm.vs:4874` `w5-emit-box-local`; `program_runtime.vs:21809` `cbox_i32`, `:21849` `box-f64`; `vs.core/rt-lng-bits`, `num-double` |
| S7 argument box | each argument of a `:call`, a self call's included, that may be a number in raw flight: an integer constant outside −1,024..65,535, or a name that is not held whose sources are numbers made in raw flight (raw-result's test). A parameter is its own box, already made; an op there takes `"box"` and is the sink of §2.3 | 3: the box the argument takes on its way into the callee's generic entry, as S6's. On a self call the recursion then allocates and R12 gives no bound (`cost none :recursion`) | `scope/box`, 3 | the box is `w5-emit-box-local`'s (`jit_wasm.vs:5283` today); the emitter site of a user call's argument is not traced, and the row is the measurement's: MEASURED 2026-12-16 (pair pmt4, ts/unit-7 cc6e40182ee), `(defn down3 [n] (if (< n 1) 0 (let [m (dec n)] (down3 m))))`, certified bound 0 before S7, read 0 blocks at n = 1,000 and 68,899 at 100,000 (class 3 34,464, class 5 34,435: two blocks a call past 65,535) |

Each charge is an upper bound for its construct, never a count of it: a fresh call's value consumed in place reads no
keep (§5, K6), a builder the analyzer does not make, a drop of a value no holder counts — the rules charge each the
same. Each row is pinned in `u7_axiom_pins_test.vs` as the construct compiled: a call's window less its other parts
(§2.5), at the readings of §5.

What no rule covers (named again in `vs.cost.axioms`'s docstring), so a bound is over these only as the pin measures:

- THE TALLY's log chunks. A scope that materializes takes its log chunk from its thread's stage (`tally.vs:806`
  `tl_chunk_take`; `:824` gives it back at the close, up to `TALLY_CSTK_CAP` 31, `:326`), so a call allocates none
  once a call of its shape has run: a bound is a steady state's, and `measure` calls the thunk once before its window.
  More than 31 scopes materialized at once inside one call take chunks the stage cannot serve.
- *(Read since 2026-12-16: S7.)* A raw number passed as an argument through a callee's generic entry was listed here as
  not read, unit 2's ground (§7 Q10); down3's 68,899 blocks under a zero bound (S7's row) made it a rule.
- The box of the number a raw-result definition answers through a fn value: the call shape's, by ruling (ii) (§7
  Q10). It is the harness's row, `vs.cost.pin/call-shape` (§2.7), which `pin!` subtracts.
- The call's own shape: a defn that calls its parameter, or `apply`, allocates 4 class-3 blocks around the call (§5,
  not read). `pin!` calls `(f a …)` from a closure that holds `f`, which reads 0 beside the box above.
- **An op the rung does not consume runs boxed.** The rung runs an op raw only where it consumes the value: a `let`
  or `loop` init, a `recur` argument, an operand of a consumed op, an `if` test, an arm of a consumed `if`, a loop's
  exit, and the definition's result (§2.3: consumed, per §2.10 row 22). An op in value position — a call's argument, a
  collection item — is "a boxed sink": the generic `num-*` call, which boxes its result and each constant operand outside the box table
  (`cbox_i32`'s −1,024..65,535, as two words past 32 bits; a double outside `r.bf`'s cache) (`jit_wasm.vs:4001`, the
  parameter edge). MEASURED (§5, probes 17 and 20): `(+ n 2000000000)` as a definition's result reads 2 blocks,
  `(* (+ n 70000) (- n 90000))` 5, `(+ x 0.5)` 3, all freed, from a driver that calls each by name and answers nil,
  so they are the body's, not the entry's; the same ops in a loop read none at every trip count. (Read against row 22
  since the 2026-12-12 ruling: a definition's result is consumed in the CIR, and its box is the call shape's, which the
  certificate and the pin account for there; that reading of probes 17 and 20 is NOT re-measured.) So the `"raw"` rows
  of §2.5 hold where the rung consumes the op, and an op in value position takes `"box"`, for which the table has no
  arithmetic or comparison row: the certificate is `cost none :no-axiom` and no claim is proved. Step 5's `cir-of`
  must write the reps by this rule; a CIR that writes `"raw"` for a sink is unsound, and the pin catches it.
  *Amended 2026-12-16:* the table now has those rows, the fourteen box rows of §2.5. A `"box"` op is the generic
  `num-*` row over handles, and around that row the emitter does in a rung frame what the walk does not see: an
  operand it holds raw is boxed for the call (`jit_wasm.vs:5260` `w5-emit-box-local-raw`, the `scope/box` row's box:
  3 blocks at most for a long, 2 for a double), an op whose operands are all rung values is taken raw and its answer
  boxed once (`:7612` K8, `:7643` `w5-emit-box-rung`: 3 at most), and a bit op is always taken raw, an operand the
  rung does not class long read through the bit door (`:6512`; `program_runtime.vs:4745` `num-bnot`, 1 block for a
  Long past i32). Each box row's bound is the most those paths allocate together: `+ - * quot rem` 7 (two operands
  boxed and the answer), `inc dec` 4, `bit-and bit-or bit-xor` 5 (two doors and K8's box), `< > <= >=` 6 (two operands
  boxed; the answer a cached BOOL). MEASURED (#19's pair `a0388bd686e1352b`, u7 boxm ~2:05 PM ET and boxp2 2:14 PM
  ET): `(sink (inc a))` and its kin, their operands parameters, read `cost none :no-axiom 2` before the rows and, as
  the call's window less the same call with the bare operand, 1 block at most (class 3) for `+ - * quot rem inc dec`
  (0 where the answer is in the box table), 0 for every comparison, and for the bit ops 1 for each operand Long past
  i32, 2 at two (`v-band` is a rung frame: the doors' complements, the answer read raw by the inlined `sink`); c15 0.
  The 1-block bound first proposed for these rows (and ruled 2:08 PM ET) is short of that last reading, which is why
  the bounds are the paths' sum. MEASURED, the paths themselves (#19's pair, u7 boxp3, 2:25 PM ET; each a vector
  item, less the same one-item vector, at 281479271743489 = 65537·2^32 + 65537, both words outside the box table):
  `(inc (bit-and a -1))` 4 (the door 1, K8's box 3), `(+ (bit-and a -1) (bit-and b -1))` 5 (two doors, K8's box),
  `(+ (bit-and a -1) b)` 5 (the door, the operand boxed for the call 3, the answer 1), `(< (bit-and a -1) b)` 4 (the
  door, the operand's box 3); class 3, c15 0. Under the box rows those shapes are charged 9, 17, 12 and 11, and the
  pins `inc-box`, `add-box` and `lt-box` hold them there. The measured shapes box at most one operand. The bounds
  also cover two operands boxed for one call. They stay that wide because the rule that two rung operands always take
  K8 or the fused test has not been read for every rung class.
  Readings of sinks depend on the box memo (`program_runtime.vs:21827`: once a value was boxed outside every scope a
  box of it costs none, even inside one): probe 10's B2 and B7 and probe 14's `(+ n 70000)` at 30,000 read 0 extra
  blocks so, where probe 17 at n = 1 read one.
- A conj loop's class 15 (§7 Q7).

**What found the gap.** MEASURED 2026-12-11 ET before the rules (§5), each the same on every repeat:

| what the runtime allocates | measured | read from |
| --- | --- | --- |
| THE TALLY's scope log: one chunk when a scope first owns something | 1 block (class 5, 28 entries); a log past 28 entries grows by 10,240 B chunks (class 14, 2,556 entries). Read in the window's own scope while it held the value; a window that drops the value reads none (§2.7) | `tally.vs:3212` `tl_scope_mat` → `:2700` `tl_log_open_raw` → `:768` `tl_chunk`; `:220`, `:222` the two classes |
| a loop that carries a heap value, at its entry | 3 blocks (classes 3, 4, 5; the class-5 block freed at the loop's exit) | `jit_wasm.vs:12499` `w5-emit-loop-at2` opens a carry scope, an init scope one above it, and an iteration scope at the loop head that every recur closes; the carry slots live in the carry scope's keep block, the class-5 block (`tally.vs:3672` `tally_keep_set`, `:3267` `tl_scope_keepblk`) — S2. The class-3 and class-4 blocks, first not located, are the analyzer's in-place builder of the carried accumulator (S3), found by reading every `tl_alloc` site and the emitted module |
| a long answered through a fn value | 1 block outside −1024..65535 | `program_runtime.vs:21809` `cbox_i32` |
| THE TALLY's keep block: a scope keeps its first value in its frame and makes a block for its second | 1 block (class 5, 26 slots), freed when the scope closes: a window around two calls of a thunk reads it, a window around one does not, and a window around three or nine reads no more | `tally.vs:309` `TALLY_KEEP_INLINE`, `:328` `TALLY_KEEP_FIRST_CLASS`, `:3154` `tl_keep_block` |
| the call's own shape: a defn that calls its parameter, or `apply`, around a call that allocates nothing | 4 blocks (class 3), freed inside the call — through the defn at 2,000, 70,000 and 140,000 trips of the callee's loop alike, through `apply` at 140,000; `(f a)` from a closure that holds `f` (how `pin!` calls) reads 0 | **not read** |

So a bound proved before the rules could be under the measurement: the conj loop at 0 trips measured 5 blocks over a
bound of 1, the same loop answering its vector 6 over 1, and a raw loop that answers its long sum 2 over 0 (the box,
and the log chunk of the window's scope that held it). `u7_scope_bookkeeping_test.vs` held those three pins, red.
Under S1–S6 their bounds are 7, 13/2 and 1, the fix is rows read from the code and not a tolerance in the pin, and the
file is green in `test/vs/`; under ruling (ii) (§7 Q10) they are 6, 13/2 and 0, the count's and the long sum's boxes
the call shape's. A body that carries no heap value and answers no number from raw flight still proves
0: `u7_pin_test.vs` proves `^:no-alloc` and `^:unboxed` of such a loop and pins both at 1,000 and 140,000 trips.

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
hold (§2.4a); `:answers "number"` or `"boolean"` marks an op whose result is a scalar (S1, S6), and `:fresh true` one
whose result no one else holds (S4). (B)'s rows add four fields (§2.8): `:dom true` marks a row that holds only for a
receiver of its `:of` kind, which the checker re-derives; `:key` names the class of the row's keys (`:kw`, a keyword
literal of at most 62 B printed, or `:int`, an integer within 32 bits), read from the operands `:at` names, else the
second; and `:stores true` marks an op that keeps its value past the call (S8). The vec-assoc and char-scan unit adds
two (§2.8): `:true-of` and `:false-of` list the kinds of operand on which a type predicate answers true, or false, so a
test the domain decides costs only its arm. The table as built (75 rows: the 43 below, (A)'s nine, (B)'s eleven and
the vec-assoc and char-scan unit's twelve, §2.8): `vector` (1 block), `conj` onto a
vector with a raw, boxed or other element (10, 9, 9), `count` of a vector (0), `fn` (1), fourteen raw rows at 0
(`< > <= >= + - * inc dec quot rem bit-and bit-or bit-xor`), the same fourteen ops in value position (§2.4b, rep
`"box"`: the generic `num-*` row and what the emitter does around it, `+ - * quot rem` 7 blocks, `inc dec` 4,
`bit-and bit-or bit-xor` 5, `< > <= >=` 6, the answer a cached BOOL box), the seven rows of S1–S6 (§2.4b):
`scope/keep` ½, `scope/carry` 1, `scope/builder` 4 and 16 + |s|/28, `scope/drop` 1, `scope/supersede` 1, `scope/box` 3, and σ's two
(`sigma/node`, `sigma/entry`, §3 step 9). Each row's
bound is set from the code it describes (`vec.vs`'s path copy, the box rule past 65,535, the tally's keep blocks) and
pinned by a measured test; no value is written here (rule 19). A row the pin exceeds fails its pin; the row is fixed,
never the pin. Every string in the table is printable ASCII, which the id's escaping requires.

**The number rows' domain** (2026-12-16; ruled by the coordinator 2:08 PM ET). BigInt, Ratio and BigDecimal operands
fall outside every number row, raw and box alike: no row bounds what an op allocates over one, and a certificate's
bound holds only for Long and Double operands. Unit 6's theorem 4 premise states it (§6 row 6). The domain is
narrower still for the raw rows: they hold for a Double operand only where unit 1 types that operand `:double`.
Unit 1 types a parameter by a type variable: MEASURED (#19's pair `a0388bd686e1352b`, the typed core), `build`'s and
`down`'s `n` read `t100001` and `t100015`, never `:long`. So such an operand may be any number at run time. A rung
frame guards its parameters: a Long passes; anything else fails the guard, and the frame runs its boxed body instead,
the generic rows over handles (`program_runtime.vs:3938` `n_arith`, `:4018` `n_qr`). Their other arms allocate by
the operand's size. MEASURED (#19's pair, u7 bail, 2:15 PM ET; each definition certified `cost bound blocks 0`, its
ops `"raw"`, blocks of one call less the control's 0; c15 0):

| definition | Long 5 | Double 5.5 | BigInt 5N | BigInt 10^30 | Ratio 5/2 | BigDecimal 5.5M |
| --- | --- | --- | --- | --- | --- | --- |
| `(loop [i 0] (if (< i n) (recur (inc i)) i))` | 0 | 0 | 6 | not run | 40 | 34 |
| `(let [m (+ n 1)] (if (< m 0) 0 1))` | 0 | 1 | 4 | 4 | 42 | 12 |
| `(let [m (* n n)] (if (< m 0) 0 1))` | 0 | 1 | 4 | 4 (one of class 5) | 37 | 10 |

So the bail path allocates 4 to 42 blocks per call at these arguments, all of class 4 but one, and a Double
operand of a raw `+` or `*` 1 block, the answer's box (class 3). Those readings are outside every row. They are
written here so that the uncovered domain is named, not implied. The loop over a Double bound allocates none: its
`i` stays a Long.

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
                                            ;    a = Σ lap[0..15), f = Σ lap[16..31), of a window around the thunk,
                                            ;    its value dropped, LESS an empty thunk's (the lap counts itself:
                                            ;    below); v from one call before the window
(vs.cost.pin/size-of x)                     ; count of a counted value, max(0, x) of an integer, else nil
(vs.cost.pin/bound-at lf sizes)             ; the form at {"n" size …} -> [num den]
(vs.cost.pin/pin! cert f args)              ; -> {:ok bool :measured m :bound b :c15-grown g :c15-bound b15 :claims [...]
                                            ;     :failed [...] :call-shape c}; sizes from args by param name; m is
                                            ;     the call less the call shape's row when the definition is raw-result
(vs.cost.pin/call-shape v)                  ; the call shape's row at the value answered: {:blocks :freed :classes}, or
                                            ;     nil for a value no generic entry boxes (§7 Q10, ruling (ii))
(vs.cost.pin/marginal thunk)                ; -> {:blocks :freed :c15-grown :classes}: measure of THREE calls less
                                            ;    measure of TWO: what one more call takes (the primitives' pins)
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

**The call shape's row** (§7 Q10, ruling (ii)). A claim covers the body only. A number a definition answers in raw
flight is boxed when it leaves through a fn value, at the generic entry (`jit_wasm.vs:4874` `w5-emit-box-local`), and
that box is the call shape's. `vs.cost.pin/call-shape` is its row, read from that code, by the value answered, every
block of class 3: a long in −1,024..65,535 is a permanent box, 0; a long that fits 32 bits is `r.bi`'s block
(`program_runtime.vs:21809` `cbox_i32`), 1; a wider long is `vs.core/rt-lng-bits` over `r.bi` of its two words, 1 and
1 more, freed, for each word outside −1,024..65,535 (2 at 4,999,950,000, 3 at 2⁴⁸ + 100,128); a double is `r.bf`'s
block (`:21849` `box-f64`, cached when integral in [0, 4096)), freed, and `vs.core/num-double`'s, 2, or 1 when cached.
So the row is one block only for a long that fits 32 bits. `u7_pin_test.vs` pins each value against what a call
through a fn value reads (`the-call-shapes-row-is-what-a-call-reads`; §5, probe 16). `pin!` subtracts the row at the
value the call answered from the measurement of a raw-result definition, class by class and never past what a class
read, and reports what it took as `:call-shape`; `pin-balanced!` subtracts the box it leaves live. A definition that is
not raw-result has its box in the body, charged by S6 (§2.4b), and nothing is subtracted. Unit 2's unboxing shrinks the
row without invalidating any certificate. The row reads `-0.0` as `0.0` (both cached) and does not model `r.bi`'s memo
(`:21827`), which is filled only outside every scope, so a window never reads it.

**The window, as measured.** `lap!` is inside what it counts: a window between two laps holds the first lap's own
tail and the second's receipt block — an empty window reads 8 blocks allocated and 4 freed (classes 4, 5, 7), the
same every time. `measure` therefore takes two windows of one shape, around an empty thunk and around one that calls
the caller's and drops its value, and answers their difference; an empty thunk reads exactly 0. The caller's thunk is
called once before, for its value. Before each window it laps until two laps in a row are
equal with no class-15 change (at least four): what an earlier call let go is reclaimed at a later flush, and a lap
reports a class-15 change past 65,535 as a boxed number, and either would otherwise land in the window. The counters
are the calling thread's (`ThreadUnsafe_` globals of the instance): a call that allocates on another thread is not
measured. Quiet laps were not enough: called right after a certificate was inferred and checked in the same caller,
`pin!` read 5 blocks of the lap's own classes over the call shape for the sum loop ([4 2 2] [5 3 3], all freed), where
the same call read none at top level and after inference or checking alone (§5, probe 19). So `measure` takes the pair
of windows again until two pairs in a row agree (at most ten, else it throws `:vs.cost/unsteady`) and answers that
difference: the steady state a bound is of (§2.4b). Class 15 is a net census change in bytes: an extent allocated
and released inside the window does not show.

**The window counts the allocator, not the values.** A window holds every block the runtime allocated for the call:
the blocks of the values it made, and the blocks THE TALLY and the call boundary allocate for it (§2.4b), which the
rules S1–S6 charge. The window's own scope would be one of those: a window that HOLDS the thunk's value keeps it, and
its log opens with a chunk (class 5) when that value is a new vector, a new closure or a var's vector — `(fn [] [])`
read 2 blocks so, the root and that chunk, and 1 in a window that drops it (§5, probe 10). That keep is the window's,
not the call's, so `measure` drops the value. A thunk that answers nil, a boolean or a number in its permanent box
reads none either way. `measure` and `pin!` report all the rest: the call's values and what the runtime allocates
for it. `(marginal thunk) -> {:blocks :freed :c15-grown :classes}` answers what ONE MORE call allocates — `measure` of
three calls less `measure` of two (each measured once before its window: ten calls, so the thunk must answer the same
each time) — so what a scope pays once, its log's chunk and its keep block, is in both and cancels. Three and two, not
two and one: the scope's second kept value makes its keep block (§2.4b), so a window around two calls less one around
one read `[]` at 2 blocks and a conj onto a 5-element vector at 4, one class-5 block over the values' 1 and 3, and the
same block against three calls and against nine (§5). The primitives' rows are pinned with `marginal`; the scope rows
with `measure`, as the construct compiled (§2.4b).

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

*Amended 2026-12-16:* until the done bar a row carries a claim only once its certificate proves it in the board's own
namespace, and its pin agrees. A claim that does not prove stops the compile (§2.2), and the board is the file `vs
bench` runs. ae06058d92d gave all 34 rows `^:balanced` before they proved. MEASURED: `bin/vs run
test/perf/scoreboard/prim_rows.clj 1` exits 75 at `double-add … balanced: any` on landing #18's pair db4409a6cbc846e7
and on #19's a0388bd686e1352b. Read on unit 7's probe pair pmt5 (ts/unit-7 8b9dca7a614), each row's claim alone, with
and without `VS_TYPES=1` and `:vs.cost/certs` alike: eight prove — long-add, double-add, double-mul-add, double-cmp,
vec-conj, atom-swap, alloc-vec2, alloc-map2. Each of the eight passes `pin-balanced!` (1,000 / 10,000) and `pin!` at
1,000, 10,000 and 100,000. The other 26 carry none until theirs proves:
- 22 read `:any`;
- defn-call-long and defn-call-double read `:no-bound`: the callees f1 and fd carry no claim, and the board's
  namespace asks for no certificates, so they have no bound in the session (R5 `:callee`, §2.2);
- protocol-mono and protocol-bi threw other than a refusal under `eval`.

*Read again 2026-12-16 on the probe pair pmt6 (`0de2ab7cfb2f7f65`, ts/unit-7 `fcad9e7ad27`):* each row's certificate
with `cost claim balanced` appended and checked (`.work` probe, the rows as the test copies them, in a namespace with
`{:vs.cost/certs true}`). Twelve prove: the eight above and defn-call-long, defn-call-double, protocol-mono and
record-new. f1 and fd prove `^:balanced` at bound 0, and with that claim on them the four prove in a namespace that asks
for no certificates, as the board's does; the board and the test carry those six claims (the test: 129 passed, 66
failed; the board: rc 0, 31 `ROW`, 3 `SROW`). The other 22 are refused `:no-kept`, each at a `cost none :any` node —
the first place its bound is lost, so a fix can expose the next:

| node | rows |
| --- | --- |
| `no-axiom vs.core/rt-get-door` (then `rt-same?`, `prog--get--2`) | kw-lookup, map-get-int, record-field |
| `no-axiom vs.core/rt-nth-door` (then `rt-same?`, `prog--nth--2`) | vec-nth |
| `op do` (then `deref`, the get or nth door) | stored-record, stored-map2, stored-vec2 |
| `op do` (then `aget`) | aset-long |
| `no-axiom aget` | aget-long |
| `no-axiom clojure.core/identical?` | kw-eq, lazy-map-reduce (then `range`) |
| `no-axiom vs.core/prog-h-c9-vsum` (then `identical?`, `vector?`, a `count` receiver) | list-walk, vec-seq-walk |
| `count-receiver` (a string's count) | str-concat |
| `no-axiom vs.core/num-even?` | protocol-bi |
| `no-axiom vs.core/num-long` | char-scan |
| `op call` (a local fn) | closure-call |
| `op var` (a fn as a value) | hof-call, vec-reduce |
| `op map` (a let-bound map literal) | multimethod-call |
| `no-axiom clojure.core/transient` | map-assoc |
| `no-axiom clojure.core/vector?` (then `map?`, `record?`, `nil?`) | vec-assoc |

*Ruled 2026-12-16 (C, 6:47 and 6:57 PM ET):* the 22 rows fall in three groups.
- **(A)**: kw-eq, protocol-bi, str-concat, map-assoc. Each node is an op with one path, which gets a row.
- **(B)**: the other 14 rows except closure-call. Each node is a receiver whose kind the body does not show. A
  definition states that kind in a domain line. These are the conditions:
  - a caller takes the bound only where unit 1's type, or the caller's own domain line, proves the argument's kind,
    and otherwise reads `:any "dom"`;
  - the checker re-derives every `:of` op on a domain parameter, and gate 22 refuses a domain line the body
    contradicts;
  - check.vs stays within its 400 lines;
  - the board's claim names the domain.
  closure-call's body is in the same unit.
- **(C)**: hof-call, multimethod-call and lazy-map-reduce. Each goes in this ledger with its blocking node and the
  command that shows it.

*(A), written 2026-12-16:*
- **Rows**, each pinned in u7_axiom_pins_test:
  - `["identical?" ["any" "any"]]`;
  - `["even?" ["raw"]]` and `["even?" ["box"]]`;
  - `["str" ["any" "raw"]]` and `["count-text" ["any"]]`;
  - `["map" []]`, `["assoc!" ["any" "raw" "raw"]]`, `["count-map" ["any"]]` and `["scope/map-builder" []]`.
- **CIR in vs.cost.infer:**
  - identical? and num-even? as ops;
  - THE STR DOOR read back as the str it was written as (`sd-door`), and a text operand (`text-node?`);
  - the empty map literal (`empty-map?`);
  - ZH's map seed, its write door read as `assoc!` (`zh-door`), and the map local's count (`zh-map?`).
- **vs.cost.check:** S3 writes `scope/map-builder` for a loop accumulator seeded by `{}`.
- **MEASURED on pmt6, 7:15 PM ET:** u7_axiom_pins_test passed 662 and failed 0.
- **The map loops' windows differ** in frees and in the retire sinks' class-4 blocks. So their pin reads an upper bound:
  the most of three windows at 2n trips, less the fewest at n.
- **The board** takes a row's claim once it proves on a probe pair that carries this code.

*Read on pmt8 (`84d843e7bb4b9a9b`, ts/unit-7 `1d20908b1fd`), 2026-12-16 8:38-8:58 PM ET, with main `775cfae3270`'s row
bodies (its z, `(bit-and n (quot n (inc n)))`, XORed into i in six rows):*
- **Sixteen rows prove.** They are pmt6's twelve, with defn-call-long and protocol-mono on their new bodies, and (A)'s
  four: kw-eq, protocol-bi, str-concat and map-assoc.
- **The board and the test carry those sixteen claims**, plus f1's and fd's.
  `bin/vs run test/perf/scoreboard/prim_rows.clj 1` exits 0, with 31 `ROW` lines and 3 `SROW` lines.
- **u7_axiom_pins_test** passed 663 and failed 0.
- **(B)'s fourteen rows** stop at the nodes in the table above.
- **Gate 22 over pmt8's universe mint of `96db8c89b67` reads GREEN** (9:22 PM ET): 8,820 records, 8,820 certified, 0
  absent, 0 refused, board rows 37/37, check.vs 400 lines. All 8,820 certificates name `axioms=sha256:40ad3f356f1e…`,
  the table measured from source.
- **The test**, `u7_scoreboard_claims_test`, passed 149 and failed 54. The 54 are the 18 unclaimed rows, three
  assertions each.
- **Fifteen of the sixteen u7 tests pass.** u7_record_cert_test passed 2 and failed 3, as on pmt6. It reads the
  tree's `records/`, whose certificates name landing #19's table, `2b98e4ec…`. It turns GREEN when #20's landing
  re-stamps the records under the new table.

*(C), the ledger.* Each row's node on pmt8, then the command that shows it. Each command prints the row's certificate:
its `cost none :any <k>` line names node k of its `cost cir` line. No row bounds these nodes today.

| row | node on pmt8 | what the node is |
| --- | --- | --- |
| hof-call | `[2 :any "op var"]` | `f1` passed to `apply-f` as a value. apply-f's bound would hold for whatever `g` it calls, and a fn value carries no bound |
| multimethod-call | `[2 :any "op map"]` | the let-bound literal `{:kind :a}`, and `{:kind :b}` at node 4. Behind them, `mm` as a value at node 18 and its call at node 19: the dispatch through the multimethod's table |
| lazy-map-reduce | `[4 :any "no-axiom clojure.core/deref"]` | the guard of the fold site that `(reduce + 0 (map f1 (range n)))` is compiled to: a var's value compared by `identical?`. Behind it, `range` at node 13, `prog-h-worker?`, `prog--available-processors--0`, `prog-h-fold-counted?`, `prog-h-fold-site` and two calls through values |

Run each command with `VALUESCRIPT_PATH` set to a pair that carries this unit's code. All three were MEASURED on pmt8
from 8:50 to 8:58 PM ET, each exiting 0 and printing the node above:

```bash
bin/vs -e "(ns c {:vs.cost/certs true} (:require [vs.cost.check :as check])) (defn f1 [x] (+ x 3)) (defn apply-f [g n] (let [z (bit-and n (quot n (inc n)))] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (g (bit-xor i z)))) acc)))) (defn hof-call [n] (apply-f f1 n)) (println (check/cert-of (var hof-call)))"
```

```bash
bin/vs -e "(ns c {:vs.cost/certs true} (:require [vs.cost.check :as check])) (defmulti mm (fn [x] (:kind x))) (defmethod mm :a [_] 1) (defmethod mm :b [_] 2) (defn multimethod-call [n] (let [a {:kind :a} b {:kind :b}] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (mm (if (even? i) a b)))) acc)))) (println (check/cert-of (var multimethod-call)))"
```

```bash
bin/vs -e "(ns c {:vs.cost/certs true} (:require [vs.cost.check :as check])) (defn f1 [x] (+ x 3)) (defn lazy-map-reduce [n] (reduce + 0 (map f1 (range n)))) (println (check/cert-of (var lazy-map-reduce)))"
```

*(B), written 2026-12-16 and 17.* A domain line states a parameter's kind. It is written on the definition as
`^{:balanced true :vs.cost/dom '{m :map}}`, and in its certificate as `cost dom m map`. The four conditions are
above. A refusal names the domain: "does not prove its claim balanced for m a map".
- **CIR in vs.cost.infer:**
  - The get, nth, deref, reset!, aget and aset doors are read back as written (`door-read`). Each becomes an op of
    the receiver's kind (`dom-op` over `kind-of`):
    - `get-map`: the key is a keyword literal whose printed form is at most 62 B (the key memo's bound, `kw-lit?`),
      or an integer within 32 bits (`int-key?`: a literal, or a rem by a nonzero literal of at most 2^31);
    - `nth-vector`, `deref-atom`, `aget-longs` and `aset-longs`;
    - `reset-atom`: the value must be of the atom's content kind.

    Any other receiver or key is `:any "dom <f>"`.
  - A vector literal of one to six locals or literals is `vector`. A map literal of one to three pairs keyed by
    keywords is `map`.
  - `(do …)` is read as its forms.
  - A call of a let-bound single-arity fn literal is read as that fn's body (`:lcall`), when the kernel inlines it
    (THE INLINED CLOSURE: one arity, at most 8 parameters, a body of at most 64 IR nodes, no reference to itself).
- **The analyzer's core** writes a keyword literal's printed length (`ty-kw-text`). Before, it wrote the length of
  `str` of the reader's keyword object, 9 for every keyword (MEASURED in the fast check below: `[:lit "kw" 9]` for
  `:a` and for a 71-byte keyword alike).
- **vs.cost.check, 400 lines:**
  - `kind` re-derives a receiver's kind from the domain lines: a parameter, a deref of an atom kind, a literal.
  - `dom-fails` refuses `:dom` for each of these:
    - a domain line that names no parameter;
    - an op whose row reads its receiver's kind (`:of`) applied to another kind, or (`:dom`) to an unknown one;
    - a reset-atom whose value is not of the atom's content kind;
    - a key not of its row's class (`kc`: `:kw`, or `:int`);
    - a callee's, a self call's or a recur's argument not of the stated kind.
  - S8: a body with an op whose row `:stores` keeps all it allocates.
- **Rows**, each pinned in u7_axiom_pins_test:
  - `get-map` with a keyword key and with an integer key;
  - `nth-vector`, `deref-atom`, `aget-longs`, `aset-longs` and `reset-atom`;
  - `vector` of two items, any or raw;
  - `map` of two pairs, any or raw.
- **The fast check on pmt8** (`84d843e7bb4b9a9b`) compiles renamed copies of the tree's vs.cost.infer and
  vs.cost.check, reads the rows from source, and mirrors the analyzer's core. It ran 2026-12-16 at 11:07 PM ET, and
  at 11:27 PM ET after the keyword fix. Eight rows prove: kw-lookup, map-get-int, vec-nth, aget-long, aset-long, stored-map2,
  stored-vec2 and closure-call. Each of these is refused:
  - stored-vec2 with a domain of atom/map: `:dom`;
  - a stored-vec2 certificate whose dom line was edited to atom/map: `:dom` at nodes 8 and 16;
  - a 71-byte keyword in a get or a map literal;
  - a get key of `(rem i 4294967296)`, and a get key that is a local.
- **Measured on pmt8 a trip, allocations only** (.work/st st5, the board's bodies and arguments):
  - 0: map-get-int, record-field over its board record, char-scan over the board's ASCII text;
  - 6/7: char-scan over a text of `a` and `é`;
  - about 2, and a box once i passes 65,535: stored-record;
  - vec-assoc over a 1,000-item vector: 43 blocks over the call, and a box each trip once i passes 65,535.

- **A loop pin takes the reading its windows agree on** (u7_axiom_pins_test `alloc-more`). Before, it took the
  most of three windows at 2n trips less the fewest at n. On pmt8 one window in six read 5 blocks short, twice:
  - rm-cxv-loop, each window less an empty one's: [1330000 1329995 1330000] at 70,000 trips and
    [2660000 2660000 2659995] at 140,000, so 1,330,005 against its row's 19 a trip;
  - read whole, a two-item vector store: [2018 2018 2013] at 1,000 trips and [4018 4018 4018] at 2,000.

  Neither repeats when read again apart. rm-cxv-loop's window read 19n + 20 and the empty one's 18, in each of three
  windows at 1,000, 70,000 and 140,000 trips (.work/st st7). The two vector stores read 2,020 in each of thirty
  windows, and an empty thunk 18 in each of thirty (st8). So a loop is now read at each size until two windows agree.
  A trip's blocks are in every window, so agreement never leaves one out. When no two of seven windows agree, the pin
  falls back to the old reading. The rows stay as they were. The reading is pinned by the deftest `agreed-reading`
  on window sets written out (C, 11:43 PM ET): a set with one short window reads the agreed count, and a set where 2n
  allocates one trip more, in every window or in two of three, still counts that trip.

*Read on pmt9* (`b557bbcbbca3e1eb`, ts/unit-7 `be96ea254bd`), 2026-12-17. The build ran 11:43 PM to 12:21 AM ET
(38:19; its stale set 31 records in analyzer.vs, axioms.vs and infer.vs).
- **u7_axiom_pins_test** passed 818 and failed 0 (12:25 AM ET), `agreed-reading` included.
- **Gate 22 over pmt9's universe mint reads GREEN** (12:52 AM ET): 8,840 records, 8,840 certified, 0 absent, 0
  refused, board rows 37/37, check.vs 400 lines. All 8,840 certificates name `axioms=sha256:47c31faa07df…`.
- **The board compiles** with all 24 claims. `bin/vs run test/perf/scoreboard/prim_rows.clj 1` exits 0, with 31 `ROW`
  lines and 3 `SROW` lines.
- **u7_scoreboard_claims_test** passed 189 and failed 30. The 30 are the 10 unclaimed rows, three assertions each.
- **Fourteen of the sixteen u7 tests pass.**
  - u7_record_cert_test passed 2 and failed 3, as on pmt8: it reads the tree's `records/`, stamped under an older
    table.
  - u7_check_rules_test passed 183 and failed 1. A refusal carried `:dom []` for a definition that states no
    domain, which §2.2's refusal shape does not have. Fixed at its producer: `def-cert` adds `:dom` only when a domain
    is stated. The fix rides the next pair. The fast check on pmt9, infer read from source (1:37 AM ET), reads the
    undomained refusal `{:def "t/v", :claim :no-alloc, :why :exceeds, :node 1}`, and the five domained refusals with
    their `:dom`.

*(B), what does not prove on this pair.*
- **list-walk, vec-seq-walk and vec-reduce: the bound is a product.**
  - Each row's fold (`prog-h-c9-vsum`, the c9 site) answers when every element is an INT32 box. Otherwise its rerun
    arm walks the collection with a boxed add an element.
  - MEASURED (st5), blocks an outer trip:

    | row | the board's all-int collection | a collection ending in 1.5 |
    | --- | --- | --- |
    | list-walk | 2 | 1,006 |
    | vec-seq-walk | 3 | 997 |
    | vec-reduce | 6 | 1,060 |

  - The cost is (n/1000)·|l|, a product of two sizes. A certificate's bound is a linear form: vs.cost.infer's R7
    takes a constant potential and refuses any other (`cost none :loop`).
  - Proving these rows needs bounds with products of two sizes, in the certificate's form and in check.vs's
    arithmetic. Ruled (C, 2026-12-16 11:23 PM ET): not in this unit. The three rows stay unclaimed on the board and
    keep their rows, and check.vs's cap stays at 400 lines.
- **record-field and stored-record: the record's long path.**
  - `(:a r)` reads the slot through the get door when :a holds a value: 0 a trip.
  - When :a holds nil, or r's type has no :a, the door answers no door. Then src/vs/core.vs:5480 prog--get--2 asks
    prog-h-iface-method, which calls the var ` vs-iface-method` through the type's interfaces.
  - The record kind cannot promise either. MEASURED (.work/st st6 on pmt8, 2026-12-16 11:26 PM ET), allocations a
    trip of `(if (nil? (:a r)) …)`:
    - `:a` holding 6: 0 (-1 a window, the lap's own);
    - `:a` nil, a record type with no `:a`, records extending one and three protocols, and a record whose `:a` was
      assoc'd nil: 3 a trip, all of class 3, none kept (2,999 at n 1,000; 210,000 at n 70,000).

    The reading does not change with the protocols the type extends.
  - Ruled (C, 11:23 PM ET): both rows stay unclaimed on this pair. The producer fix is the next unit's: the kernel door
    answers a declared field's nil itself (pm_get_door's record arm), and the domain names the record's type, whose
    fields the checker can read.
- **vec-assoc and char-scan: the next unit** (C, 11:23 PM ET), its change list frozen here (written below):
  1. Boolean constants in the CIR (`[n :const :true]`, `[n :const :false]`), and a test the domain decides. Examples:
     `(vector? v)` on a vector; `rt-map?` on a text; `num-int?` on a raw operand. infer and check cost only the arm
     the test takes, and `pure?` and `kept` skip the other.
  2. vec-assoc's rows:
     - `transient` of a vector: the builder's copy, a weight on |v|;
     - the transient write door at a raw index: its core arm when the index is a raw scalar;
     - `persistent!` and `count` of the builder.
  3. char-scan's rows: `rt-text-ascii-base`, `rt-text-count`, `mmap/u8`, `num-int?` and `num-long` on a raw; the
     slow arm's `nth` of a text (a char block a non-ASCII char); `prog-h-text-miss!`'s throw.
  4. A pin for each row, then one probe pair.

*The vec-assoc and char-scan unit, written 2026-12-17* (C, 1:38 AM ET: "Go ahead with vec-assoc and char-scan on the
frozen list").
- **A test the domain decides.**
  - The CIR carries boolean constants, `[n :const :true]` and `[n :const :false]`.
  - A row may list `:true-of` or `:false-of`: the kinds of operand on which its predicate answers true, or false.
    `(vector? v)` is true of a vector; `(rt-map? s)` is false of a text.
  - A test is decided (`tv`) when it is a boolean constant, an op whose row lists its operand's kind, or an `:if` of
    decided tests. An `:if` over a decided test costs only the arm it takes (`arms`): the rows under it, R4,
    `kept` and `pure?` read the live arms alone. `facts`, S8's `:stores` and `dom-fails` still read every node, the
    dead arm's included, in infer and check alike.
  - vs.cost.infer's `constraints` takes the domain as a fourth argument. vs.cost.pin passes the certificate's; the two
    tests that call it pass nil.
- **CIR in vs.cost.infer:**
  - `true` and `false` literals;
  - the type predicates `vector?` and `rt-map?` as ops;
  - ZH's vector seed, a loop accumulator bound to a local of kind vector, and its write door read as `assoc!-vector`
    at a raw index (`zh-vec?`). Any other receiver of the door is `:any "assoc!-receiver"`;
  - THE TEXT CURSOR's reads over a text: `rt-text-ascii-base`, `rt-text-count` (as `count-text`),
    `prog-h-text-miss!`, `rt-ch-code`, `num-long`, `num-int?` and `mmap/u8`, and `nth` of a text as `nth-text`;
  - `num-equals` as `=` when both operands are numbers or chars (`num-or-char?`), else `:any`. A deftype's `=` runs
    its own equiv, so it is never read as a number's.
- **Rows** (twelve), each pinned in u7_axiom_pins_test:

  | row | blocks | kept | note |
  | --- | --- | --- | --- |
  | `["vector?" ["any"]]` | 0 | 0 | `:true-of ["vector"]` |
  | `["rt-map?" ["any"]]` | 0 | 0 | `:false-of ["text"]` |
  | `["assoc!-vector" ["any" "raw" "raw"]]` | 8 | 5 | box-around 3 + 3, a push's doubling copy 1, the trie at the exit 1 |
  | `["text-ascii-base" ["any"]]` | 1 | 1 | `:dom` text: the address of an ASCII text's bytes, a box past 65,535 |
  | `["text-miss" ["any" "raw"]]` | 0 | 0 | `:dom` text: it returns on no path |
  | `["ch-code" ["any"]]` | 1 | 1 | a char's code, a box past 65,535 |
  | `["long" ["raw"]]`, `["int?" ["raw"]]`, `["u8" ["raw"]]` | 0 | 0 | the rung's own reads |
  | `["=" ["raw" "raw"]]` | 6 | 0 | box-around for two operands; MEASURED 0 a trip |
  | `["nth-text" ["any" "box"]]` | 2 | 2 | `:dom` text: a surrogate half's char, 2 blocks |
  | `["nth-text" ["any" "raw"]]` | 5 | 2 | `:dom` text: the box row, and its index boxed for the door, 3 |

- **Measured on pmt9** (`b557bbcbbca3e1eb`), allocations only, 2026-12-17 1:15 to 2:00 AM ET (.work/st st9 to st12):
  - vec-assoc's transient and `persistent!` over a vector of v items: 44 blocks at 1,000 items, 77 at 2,000, 1,069 at
    32,800 and 6,742 at 70,000. The same for small integer, large integer and double items.
  - vec-assoc's writes, a trip: 0 for small integers, 1 for an item past 65,535 (its box), 2 for a double (one freed).
    Pushes past the end free what they copy, beyond the final vector.
  - char-scan over the board's ASCII text: 1 block in all, 0 a trip. Over a text of é: 857 for 1,000 trips (one
    block an é). Over astral chars: 1,846 for 1,000 trips (two blocks a surrogate half).
  - A cursor index outside the text throws, as `text-miss`'s row says.
- **A row corrected: `scope/builder ["any"]`.** Its bound, 5 + 13·|s|/80 for a builder seeded by a vector of s items,
  is exceeded past about 75,000 items. src/vs/core.vs:5116 prog-h-cat boxes its loop index for rt-seqat past 65,535,
  so the transient's seeding allocates one class-3 block for each item past 65,535, whatever the items are. MEASURED on
  pmt9 (st11, st12): 4,479 blocks at 70,000 items (4,466 of class 3), 37,709 at 100,000 (the old row: 16,255) and
  140,935 at 200,000 (the old row: 32,505). The row is now 5 + 32·|s|/31. Its pin, `scope-builder-seeded`, reads
  sizes up to 100,000 and counts the class-3 blocks past 65,535.
- **How the frozen list landed.** The transient of a vector and its `persistent!` at the exit are S3's seeded builder,
  `scope/builder ["any"]` (corrected above); the write door is `assoc!-vector`; the exit's count is `count` of a
  vector. char-scan's items are the rows above; its slow arm's `nth` is `nth-text`.
- **The fast check on pmt9** (`b557bbcbbca3e1eb`, 2026-12-17, done 2:05 AM ET) compiles renamed copies of the tree's
  vs.cost.axioms, vs.cost.infer and vs.cost.check (75 rows read from source) and mirrors the analyzer's core:
  - vec-assoc with `{v :vector}` proves balanced: `cost bound blocks 9 n:17/2 v:32/31`, kept 1. Its CIR's
    `(vector? v)` test is decided true, and the arm that assoc's a non-vector (`:any "no-axiom assoc"`) is not costed;
  - char-scan with `{s :text}` proves balanced: `cost bound blocks 5 n:15`, kept 1. Its slow arm's `(rt-map? s)` is
    decided false, and the map arm (`:any "dom get"`, a call through `vs.interop/invoke`) is not costed;
  - refused `:any`: vec-assoc with no domain and with `{v :map}`, char-scan with no domain;
  - the eight earlier proofs and five earlier refusals read as before, and so do the tampered dom line and the
    undomained refusal.
- **u7_axiom_pins_test on pmt9, the 75 rows read from source** (a copy whose table is the tree's vs.cost.axioms):
  passed 930 and failed 0, done 2:13 AM ET. No pin exceeds its row, so the rows go into the pair as written.
- **Open unit: the seeding's index box** (C, 2:15 AM ET 12-17: a defect, not a row property; ledgered here, fixed
  after pmt10, not on it). Closed by 473a25bddae; its unit and pmt11's read are below. Producer: src/vs/core.vs:5116 `prog-h-cat`. A transient of a vector (core.vs:14674
  `prog--transient--1`, :14676) copies the vector's items into the builder in `prog-h-cat`'s loop. The loop passes its
  index `i` to `rt-seqat` for each item, and an index past 65,535 is boxed for that call: one class-3 block an item
  past 65,535, freed after the call. Its other callers, the cons and builder-seq paths (:5162, :5175, :5186, :5216,
  :5237), run the same loop.
  - MEASURED on pmt9 (st12, 2026-12-17 ~1:55 AM ET), a loop seeded by a vector of k integers and run 0 trips, blocks
    allocated (class 3 allocated / freed):
    - k = 100,000: 37,709 (34,466 / 34,465);
    - k = 200,000: 140,935 (134,466 / 134,465).

    The rest: 3,229 and 6,455 blocks of class 12, none freed, and 14 of other classes at both sizes.
  - The repro:

    ```bash
    bin/vs -e "(ns c (:require [vs.cost.pin :as pin])) (defn mk [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) v))) (defn grow-from [v n] (loop [i 0 w v] (if (< i n) (recur (inc i) (conj w i)) w))) (doseq [k [100000 200000]] (let [v (mk k) z (nth [0] 0) m (pin/measure (fn [] (grow-from v z)))] (println k (:blocks m) (pr-str (first (:classes m))))))"
    ```

    MEASURED on pmt10 (`ed62fe278a28480e`, 2026-12-17 2:40-2:42 AM ET, `VALUESCRIPT_PATH` set to it), exit 0:
    `100000 37709 [3 34466 34465]` and `200000 140935 [3 134466 134465]`, the same as on pmt9.
  - The row `scope/builder ["any"]` bounds what the code does today, 5 + 32·|s|/31. The commit that fixes the
    producer measures the seeding again and corrects the row to that reading, with its pin.

*Read on pmt10* (`ed62fe278a28480e`, ts/unit-7 `c720d33dc67`), 2026-12-17. The build ran 2:15 to 2:36 AM ET (21:30;
its stale set 20 records in axioms.vs and infer.vs).
- **u7_axiom_pins_test** passed 930 and failed 0 (2:40 AM ET), the twelve new pins and the 100,000-item seeding
  included.
- **Gate 22 over pmt10's universe mint reads GREEN** (3:12 AM ET): 8,849 records, 8,849 certified, 0 absent, 0
  refused, board rows 37/37, check.vs 400 lines. All 8,849 certificates name `axioms=sha256:da67afd471e6…`, the table
  the fast check read from source.
- **The board compiles** with all 26 claims. `bin/vs run test/perf/scoreboard/prim_rows.clj 1` exits 0, with 31 `ROW`
  lines and 3 `SROW` lines, vec-assoc's and char-scan's among them.
- **u7_scoreboard_claims_test** passed 199 and failed 24 (3:57 AM ET). The 24 are the 8 unclaimed rows, three
  assertions each:
  - hof-call, multimethod-call and lazy-map-reduce, (C) above;
  - list-walk, vec-seq-walk and vec-reduce, the product bounds;
  - record-field and stored-record, the record's long path.

  vec-assoc and char-scan pass every assertion, their pins included.
- **Fifteen of the sixteen u7 tests pass.** u7_check_rules_test passed 184 and failed 0, so the `:dom` producer fix
  holds on the pair.
  - u7_record_cert_test passed 2 and failed 3. Its `FAIL:` lines are the certificate's table and its bound
    (`(str/includes? … (str "axioms=" (axioms/axioms-id)))`, `(check/lf-zero? nil)`).
  - Re-derived at this pin: the tree's `records/vs.core/prog--identity/record` is the commit's (842e1a0f9a4, landing
    #19's re-stamp) and names `axioms=sha256:2b98e4ec2fac`. pmt10's table is `da67afd471e6`.
  - The same five assertions over pmt10's own mint of that record (.work/pmt10-records) passed 5 and failed 0. So the
    red is the tree's records, stamped under the table before, and the test turns green when a landing re-stamps
    `records/` under this one.
- **The (C) command for hof-call** reads as on pmt9: its certificate's `cost none :any 2`, and the claim form refused
  (exit 75, "does not prove its claim balanced: any").
- **After pmt10, the u8 row's text.** Tier 1, at the commit that would have carried this read, refused the
  `vs.cost.axioms/rows` record that pmt10's build harvested into `records/`: `CAP REFUSED: record vs.cost.axioms/rows
  names host-bound mmap/u8 at an address the rung holds raw: …` (release-check-caps, 1 finding over 23,666 records).
  - vs.toolchain.caps reads a record's string constants as names (release.vs `record-leaves`), and a string that
    starts with a strict host prefix (`mmap/`, caps.vs `strict-prefix`) is a host-bound name. The row's `:why` began
    with `mmap/u8`. c720d33dc67 passed tier 1 because the record was not harvested yet.
  - The row's `:why` now begins "a byte read through mmap/u8". Its bounds are unchanged. The table's id changes with
    its text: pmt10's `da67afd471e6…` is now `2adf2aeeea12…` (read from source, 75 rows). The record re-harvested by
    `bin/vs build` (4:19 AM ET, stale 0) carries the new text.

*The seeding's index box, fixed: the unit, written 2026-12-17* (C, 2:15 AM ET: fixed after pmt10, not on it; C,
4:31 AM ET: the change list frozen here before any pair).
- **The fix.** `prog-h-cat` (src/vs/core.vs:5116) now calls the kernel's `rt-acc-cat` (program_runtime.vs:30589,
  f1147), which runs `$pcat` (:24081). `$pcat` is the same walk with its index an i32: nil adds nothing, an items kind
  of 0 adds no item, and any other kind adds its `$seqn` items by `$seqat`, in order. f1147's own note reads the same
  box off concat's walk in core.vs. The form keeps its twelve lines, so every later `core.vs:<line>` cite still holds.
- **The fast check, on pmt10** (`ed62fe278a28480e`, .work/st st13, 4:35 AM ET, exit 0). The old loop (called as
  `vs.core/prog-h-cat`) and `rt-acc-cat`, each into a new builder:
  - the builders are equal for vectors of 0, 5, 33, 1,100, 70,000 and 100,000 items, `'(1 2 3)`, `"abc"`, `{:a 1}`,
    `#{7}`, `()`, `(range 5)` and nil;
  - the blocks are equal up to 1,100 items (2, 2, 4, 9). At 70,000 items the loop allocates 4,479 and `rt-acc-cat` 14;
    at 100,000, 34,479 and 14. The difference is all class 3: 4,465 and 34,465 blocks, one an index of 65,535 or more.
- **The seeding's reading without the box** (pmt10, .work/st st14, 4:37 AM ET, exit 0). A loop seeded by a vector of s
  integers, run 0 trips, as the pin measures it. x below is its blocks less the class-3 blocks past the handle, less
  the carry's 1:

  | s | 0 | 1 | 5 | 33 | 65 | 100 | 1,024 | 1,057 | 1,100 | 3,000 | 32,768 | 33,000 | 65,536 | 100,000 | 200,000 |
  |---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
  | x | 3 | 4 | 4 | 7 | 10 | 12 | 43 | 47 | 48 | 108 | 1,072 | 1,083 | 2,130 | 3,243 | 6,469 |

  Class 12, the trie `persistent!` builds, is most of it: 1,068 of 33,000's blocks, 3,229 of 100,000's and 6,455 of
  200,000's. That is s/32 leaves with one node for each 32 below it (under s/31), plus a rounding node at each level.
  The rest is the builder's handle and its storage as the copy fills it: 7 blocks at 33 items, 15 at 200,000.
  x − s/31 is largest at 33,000 items, 18.45.
- **The row, corrected to that reading: `scope/builder ["any"]` is now 16 + |s|/28.** Over s/31, the slope's extra
  s/28 − s/31 grows faster than the rounding nodes and the builder's growth, which add a block or so a level and a
  size class. At the table's sizes, the row is closest at 1,057 items: x 47 against 53.75. The old row, 5 + 32·|s|/31,
  bounded the box: one block an item.
- **The frozen change list** for the unit's one pair, pmt11:
  1. src/vs/core.vs:5115-5126 `prog-h-cat`, as above (twelve lines kept);
  2. src/vs/cost/axioms.vs `scope/builder ["any"]`: `:blocks 16 :size [[1 28]]`, its `:why` rewritten for the copy
     without a box (75 rows, so the table's id moves);
  3. test/vs/u7_axiom_pins_test.vs `scope-builder-seeded`: the sizes 0, 5, 33, 1,057, 3,000, 33,000 and 100,000,
     and the class-3 count exactly 1 (the builder's handle) at each;
  4. this entry and the lines above (§2.4's S3 row, §2.5's list).

  Consumers, read on pmt11: u7_axiom_pins_test; the repro above (at 100,000 items, a class-3 count of 1); the fast
  check's vec-assoc certificate, which moves with the row; the mint and gate 22; the sixteen u7 tests and the xfails;
  the claims test; and the board.

*Read on pmt11* (`26510afd6f32b947`, ts/unit-7 `473a25bddae`), 2026-12-17. The build ran 4:48 to 5:15 AM ET (26:26).
Its stale set was 2 records, `vs.core/prog-h-cat` and `vs.cost.axioms/rows`; RECORDS-CHECK stale 0.
- **The repro** (5:19 AM ET, exit 0) reads `100000 3244 [3 1 0]` and `200000 6470 [3 1 0]`, where pmt10 read 37,709 and
  140,935. The one class-3 block is the builder's handle.
- **st13 and st14 on pmt11** (5:21 to 5:24 AM ET, exit 0): `prog-h-cat` and `rt-acc-cat` both allocate 14 blocks at
  70,000 and at 100,000 items, and every builder compared equal. The seeding table equals pmt10's blocks less the
  index boxes at all 22 sizes, and every class but class 3 is unchanged.
- **u7_axiom_pins_test** passed 932 and failed 0 (5:19 AM ET). `scope-builder-seeded`'s seven sizes, 100,000
  included, are within 16 + |s|/28, with one class-3 block each.
- **Gate 22 over pmt11's universe mint reads GREEN** (5:55 AM ET; the mint took 21:48, the gate 8:14): 8,849 records,
  8,849 certified, 0 absent, 0 refused, board rows 37/37, check.vs 400 lines. All 8,849 certificates name
  `axioms=sha256:f4a3342aab64…`, the table the fast check read from source.
- **Fifteen of the sixteen u7 tests pass**, with the same counts as on pmt10. u7_record_cert_test passed 2 and failed
  3, on the same two lines. Its five assertions over pmt11's own mint (.work/st rc11) passed 5 and failed 0, so the red
  is still the tree's records, stamped under an older table, until a landing re-stamps `records/`.
- **u7_scoreboard_claims_test** passed 199 and failed 24 (6:32 AM ET), the same 24 as on pmt10: the direct run's
  output equals pmt10's but for its timings.
- **The board** exits 0 with 31 `ROW` lines and 3 `SROW` lines (6:38 AM ET). The (C) commands read as before: the
  certificate's `cost none :any 2`, and the claim form refused (exit 75).

*The eight unclaimed rows, written 2026-12-17* (C, 1:45 PM ET: "Work those 8 now, on ts/unit-7 over the base
93048a17f3d"; it lifts the 11:23 PM ET ruling of 12-16 that kept the product bounds and the record rows out of the
unit before). The eight are record-field, stored-record, list-walk, vec-seq-walk, vec-reduce, hof-call,
multimethod-call and lazy-map-reduce. Five check in the fast check (a renamed copy of this tree's vs.cost.* run on the
committed pair, .work/binf): each certificate `{:ok true :claims [[:balanced]]}`. Those five are this unit's pair,
pmt12. The other three are the next unit (below).
- **The records.** The kernel's get door answers a field the record's type declares, nil included: pm_get_door's
  record arm (program_runtime.vs, `rec_kw_field`) returns the slot's word when the keyword is one of the type's fields.
  Before, a nil field fell to prog--get--2 and its interface walk, 3 blocks a trip (st6 above). The analyzer notes a
  deftype's fields (`note-record-type!`); a domain line names the type, `{r :record/R}` and `{a :atom-record/R}`; the
  certificate writes its fields (`cost fields R :a :b`), so the checker reads them. Rows: `get-record ["any" "any"]`
  (a keyword literal the type declares) and `record ["any" "raw" "any"]` (the constructor), each with its pin.
- **Products of two sizes.** A bound's key may be a monomial, its factors' names sorted and joined by a comma: "l,n"
  is |l|·|n| (vs.cost.infer `mono`, `lf-x`; check.vs `lf-x`). R7 now takes a loop potential times a size and multiplies
  the two forms; R7's refusal of a non-constant coefficient is gone. vs.cost.pin's `size-at` multiplies a monomial's
  factors. check.vs stays at 400 lines (two blank lines removed and two arglist lines joined).
- **The sum site, read back.** The analyzer compiles `(reduce + ACC c)` (C9, f6-c9-emit) and the seq walk
  `(loop [s (seq c) a ACC] (if s (recur (next s) (+ a (first s))) a))` (sc-fold-ask) to one shape: ask
  core.vs:19839 prog-h-c9-vsum first, and on `:vs.fold/rerun` run the rerun the analyzer wrote over c. vs.cost.infer
  `sum-site` matches that shape, and only when the rerun calls nothing but core's (`sum-heads`), the site's locals and
  its own fn and loops. It reads the whole site as one op of the receiver's kind, `sum-vector` or `sum-list`, over
  COLL and ACC. C9's site sits under a guard that `+` is still core's var (`guard-test?`), and its else arm calls `+`
  through the var. The guard is read as its fast arm, as a callee's bound is read as loaded (R5). The var's value
  hoisted to a local (`+__h8`) is a constant.
- **The rows.** `sum-vector` is 9 + 4·|c| blocks and no class 15. `sum-list` is 13 + 2·|c| blocks and 696 + 16·|c|
  bytes of class 15 (the rerun's builder). Each row takes ACC raw, boxed or any, six rows, each with its pin. No row
  carries σ: the rerun's loops run in the definition's module, by the count. So a definition with a sum site has
  blocks, class 15 and kept bounds, and no σ bound. MEASURED (pair 69b9c0351eaaff28, .work/st st16 and st17,
  2026-12-17 2:28 to 2:42 PM ET), one more trip at 0 to 140,000 elements of Longs, Doubles and Longs of 2^61:
  - vectors at most 9 + 4n; the most at 140,000 is 481,010 (C9 over Longs of 2^61);
  - lists at most 13 + 2n; class 15 at 140,000 is 1,560,688 bytes, under 16n + 696.

  A vector of 65,536 or more on a second processor sums on the mesh's workers. lap! counts the calling instance's
  blocks only (alloc.vs:489); each worker sums its range in place.
- **What the fast check reads** (2:45 to 2:48 PM ET): list-walk `l,n:1/500 n:13/1000` blocks and `l,n:2/125
  n:87/125` class 15; vec-seq-walk and vec-reduce `n:9/1000 n,v:1/250` blocks, no class 15. All three are balanced
  for their domains (`{l :list}`, `{v :vector}`).
- **The frozen change list** for the unit's one pair, pmt12 (wt21 over efb3473f61e, kernel included):
  1. src/vs/kernel/wasm/program_runtime.vs: pm_get_door's record arm, `rec_kw_field`;
  2. src/vs/analyzer.vs: `cost-note-record!`, vs-deftype's `note-record-type!` call, the keyword literal's text;
  3. src/vs/cost/infer.vs: record kinds, `get-record` and `record` ops, monomials and R7's product, `sum-site`,
     `guard-test?`, the hoist read as a constant;
  4. src/vs/cost/check.vs: `cost fields`, the record kind, monomials (400 lines). Also its kept rule: a callee's kept
     form with a term past the linear ones ("$0,$1") is read as all the call allocated. It had read the linear terms
     alone, so a certificate that kept too little would have checked once a callee's kept form had a product. Found
     before the build, at 3:01 PM ET, and added here;
  5. src/vs/cost/axioms.vs: two record rows and six sum rows;
  6. src/vs/cost/pin.vs: `size-at` over a monomial;
  7. the tests: u7_axiom_pins_test (two record pins, six sum pins), u7_check_rules_test (the records, the keyword's
     text, the sum site, a callee's kept form past linear terms), u7_pin_test (a product's bound-at);
  8. test/perf/scoreboard/prim_rows.clj and the claims test's copy: the five rows claimed with their domains;
  9. this entry.

  Gated before the build on the committed pair, with renamed copies of this tree's vs.cost.* (.work/pre8): the
  check-rules test, the pin test and the axiom pins. Consumers, read on pmt12: u7_axiom_pins_test; the mint and gate
  22; the sixteen u7 tests and the xfails; the claims test; and the board. The expected delta: the board's claimed
  rows from 26 to 31 of 34, and the claims test's failures from 24 to 9 (three assertions a row).

  **Where it stopped (3:10 PM ET):** C's order of 1:43 PM, which reached this session at 3:08 PM ("Stop work on unit 7
  now, push anything unpushed to ts/unit-7, post your tip and the list of unfinished items in in/u7.md, then stand
  down"), stopped the unit before pmt12 was built. The nine items above are written and pushed, but **no pair carries
  them, so none of the five rows is proved on a pair**. What was measured:
  - **The fast check (renamed copies on the base pair `69b9c0351eaaff28`):** all five rows print
    `{:ok true :claims [[:balanced]]}`. That read predates item 4's kept fix.
  - **The pre-build gates, read before item 4's kept fix and its assertion were written (2:54 to 3:04 PM ET):**
    - u7_pin_test: 111 passed, 0 failed.
    - u7_check_rules_test: 212 passed, 1 failed. The failing assertion was not read.
    - u7_axiom_pins_test: `WALLED(run: form 93 vs.cost.pin/marginal)`. The gate file bundled the new axioms but took
      vs.cost.pin from the pair, and the runner's windowed compile left it unresolved. That is the kit, not the
      product. The corrected kit bundles this tree's pin.vs and runs the file with `vs run`, but it was stopped before
      reading.
  - Not run: pmt12's build, the mint and gate 22, the u7 tests on a pair, the claims test (its docstring's counts are
    still pmt10's), and the board.

- **The next unit: hof-call, multimethod-call, lazy-map-reduce.** The fast check's cores (2:51 to 2:53 PM ET):
  - hof-call: apply-f calls its parameter g (`[:lcall 0 …]`, unit 1's type `[:fn [[:long] …]]`), and hof-call
    passes `f1` as `[:other "var"]`, which names no var. The design: a call through a parameter costs a symbol `@g`
    per call, in every resource; the loop multiplies it as it does a size ("@g,n"). The caller fills `@j` with
    the passed definition's bounds, when they are constants. That needs the var's name in the core, a row for a call
    through a value, and check.vs's callee arm reading monomials.
    That code is written but neither measured nor run. It is kept in ts/mailbox as `in/u7-probes/g3a-hof-call.patch`
    (infer.vs, check.vs, axioms.vs; it applies to ts/unit-7's tip, and check.vs stays at 400 lines).
    APPLIED 2026-12-17 by C, NOT BUILT, NOT TESTED (John's order: every lane implemented, no testing): the patch, with
    one fix (check.vs's `:callee` arm closed one form too many), the analyzer's `(= op "var") [:other "var" (.-name n)]`
    in `cost-core`, and `^:balanced` on apply-f and hof-call in the board's claims file. Still to do: its
    `["call/value" []]` row is a placeholder (`:why "PROVISIONAL"`, 1 block, kept 1), awaiting the measurement
    `.work/st/st18.vs` (written, not run), a real :why and a pin. The analyzer's cost core must name a var
    (`(= op "var") [:other "var" (.-name n)]`), and the board and the claims test must claim `^:balanced` on apply-f and
    hof-call.
  - multimethod-call: the map literals `{:kind :a}` are `[:other "map"]`, with no entries; the call of `mm` is a
    let-bound var value called (`callee__v`). The kernel's multimethod door (program_runtime.vs mfn_call) answers a
    reader-keyword dispatch over a map from this thread's method cache: one atom word read a call once filled. The
    read-back needs the defmulti's reader keyword and each defmethod's certificate. Its bound holds for the methods as
    loaded, as R5's does for a callee.
  - lazy-map-reduce: the fold site's guard, then `prog-h-fold-site` on the mesh when the range has two or more
    elements and the box two or more processors. Its units build each slice's mapped vector on a worker. The serial
    arm is a range loop calling f1. A bound needs what the fold site allocates on the calling instance, and what its
    units allocate on the workers, which lap! does not count.
- **The three rows of the next unit, entry of 2026-12-18. Everything below is written 2026-12-18, NOT BUILT, NOT
  TESTED: no pair carries it, no test has run, and no count in it is measured.**
  - **multimethod-call, the read-back: written 2026-12-18, NOT BUILT, NOT TESTED.**
    - `src/vs/analyzer.vs`: `cost-core`'s `(= op "map")` arm renders a map literal of constants as `[:map keys vals]`
      (it was `[:other "map"]`). `cost-multi-note!` (called from `vs-def-core`, `_mm`) notes a def whose init is
      `(vs.core/prog-h-defmulti-kwr … :k)` with its reader keyword. `cost-method-note!` (wrapped around the dispatcher's
      last arm, `vs-analyze-call`) notes each `(defmethod-add m dv (fn …))` with the dispatch value's keyword text and
      the fn's core; it answers the node unchanged. Both are in the file's `declare`, catch every throw, and note only
      outside the `vs.` namespaces (the method note) or for a def of that one shape (the multimethod note).
    - `src/vs/cost/infer.vs`: `multis`, `note-multi!`, `note-method!` (the table); `method-ok?`, `multi-cir` (the
      multimethod as a definition of one parameter x, a map: `[1 :op "call/multi" ["any" "any"] [2 :var x] CHAIN]`,
      CHAIN the methods' bodies under `[:if [:var x] …]` tests no kind decides, so R4 takes the dearest; the op is
      `call/multi-box` where a body may answer a number its module boxes); `multi-sig!` (its certificate under `x map`,
      kept as the callee's sig, with the domain `$0 map`); `multi-names`, `multi-prep!` (run by `analyzer-certificate`
      before the walk); `arg-kind`; in `cir-walk`, the `:let` entry's `:var` and `:lk`, the `:lcall` arm that writes a
      let-bound multimethod's call over a map as `[i :call q x]` (R5, with its `cost callee q …` lines), and the `:map`
      arm; `cir-kind`'s `:if` arm. `record-certificate` is unchanged: a record's certificate reads no multimethod.
    - `src/vs/cost/check.vs` (400 lines, as before): `kind` reads an `:if` whose arms agree and a let's name through
      `:ldom` (its init's kind, built in `check*` for `dom-fails`), so the argument `(if (even? i) a b)` of two
      let-bound map literals meets the callee's `dom $0 map`.
    - `src/vs/cost/axioms.vs`: rows `["call/multi" ["any" "any"]]` (0 blocks, kept 0) and `["call/multi-box" ["any"
      "any"]]` (3 blocks, kept 1). Each is read from `program_runtime.vs` `mfn_call`'s cached arm and says so in its
      :why; neither is measured. The rows bound a call the method cache answers. A call that misses (a thread's first
      for a dispatch value, a multimethod written since, an entry another name's fill took in the 512-entry table)
      runs `kderef` and the corpus `get`, which the rows do not bound; two names that share an entry miss at every
      call. That case needs its own measurement before the rows are trusted for `:alloc`.
    - The bound covers the methods the analyzer compiled in this session before the caller. A method loaded from a
      record, added by a call the analyzer cannot read, or defined after the caller is not in it. `prefer-method` and
      a hierarchy are not read.
    - **multimethod-call's claim is NOT inferred yet, and the board does not claim it.** One piece is missing: the
      rows of the constant map literal. `{:kind :a}` now reads `[i :op "map" ["const" "const"] …]`, which has no row,
      so the certificate is `cost none :no-axiom 2` (it was `:any 2`). The rows are not written because the literal
      has three emit paths (`jit_wasm.vs` `w5-emit-map`'s two arms and `wuni-emit-map`: two vectors and a `zipmap`
      call, or `hm_create` and an `hm_assoc_off` a pair), which one the board's row takes is not established, and no
      count of them is measured. The measurement: `(pin/marginal (fn [] {:kind :a}))` in a pin beside
      `u7_axiom_pins_test.vs` `map-two-any`, run by `bin/vs test test/vs/u7_axiom_pins_test.vs`.
  - **lazy-map-reduce: NOT WRITTEN.** The reason is the one above, unchanged by this entry: the mesh arm
    (`vs.core/prog-h-fold-site`) allocates on worker instances, which `lap!` on the calling instance does not count,
    so a row for the site cannot be pinned by `vs.cost.pin`, and a claim must bound both arms. The serial arm alone (a
    range loop calling f1) is not a bound of the row. No code was written for it.
  - **st18, the `["call/value" []]` row: its :why and its pin written 2026-12-18, NOT BUILT, NOT TESTED; the
    measurement is NOT TAKEN.** The row keeps the applied patch's 1 block and kept 1; its :why now says what the count
    is read from (the answer boxed for the caller, by the `scope/box` row's reading) and that it is not measured.
    `.work/st/st18.vs` is not in this tree. The pin that takes the measurement is `call-value` in
    `test/xfail/type-system/u7/u7_new_rows_pins_test.vs` (a loop of `(g i)` for a parameter g, 1,000 to 2,000 trips
    and 70,000 to 140,000), with `call-multi` and `call-multi-box` beside it. The command:
    `bin/vs test test/xfail/type-system/u7/u7_new_rows_pins_test.vs` on a pair built from this tree.
  - **Found wrong on this tree.** `test/vs/u7_axiom_pins_test.vs` `every-row-is-pinned-here` does not hold since the
    applied patch: the table has a row (`call/value`, now three with the two above) whose :pin names no deftest of
    that file, and its `pinned` list is one short of the rows. The three pins are in the xfail file above; they and
    their names move into that file once they have run. The board (`test/perf/scoreboard/prim_rows.clj`) did not
    carry `^:balanced` on apply-f and hof-call, though the entry above says it does; it does now (2026-12-18), so the
    claims test's copies and the board's rows are the same lines again. An unproved claim stops the board's compile
    (exit 75): hof-call's and the five rows of 2026-12-17 are claimed there on code no pair has compiled.
  - **The eight rows, read against the code on 2026-12-18 (read, not run).** record-field, stored-record, list-walk,
    vec-seq-walk, vec-reduce: every row their CIRs name is in the table (`get-record`, `record` any/raw/any,
    `deref-atom`, `reset-atom`, `sum-vector` and `sum-list` three each) and the reading found no missing piece. hof-call and
    apply-f: the patch's path reads through (`@g`, `call/value`, `fn-arg`), no missing piece found. multimethod-call:
    one missing piece, above. lazy-map-reduce: not written, above.

### 2.9 Where it runs

- **Every compile:** claims are read and certificates inferred where compiling already runs (§2.2). Nothing reaches the
  launch path: `vs -e` compiles only the expression (CLAUDE.md, "A fresh install's first `vs -e`"); a certificate is
  written only to a record or to a claimed definition's var.
- **Tier 2, gate 22** `bin/vs run toolchain/check-cost-certs.vs`: `check-record` over every record in `records/`;
  every definition's record carries a certificate (§3 step 6), and every record whose source definition declares a
  claim has a certificate proving it. A definition's record has a qualified `name` and is not a kernel port's body: a
  `layout kernel` record is emitted from its port's DSL and never analyzed (its allocations are what the axioms pin),
  a closure's record (`name clo-<16 hex digits>`, `records/_/`) is not a definition (R10 charges a closure's creation to
  the definition that makes it), and a statement's record (`name <ns>/__form<digits>`) is a top-level form that defines
  nothing, named after the mint by `src/vs/toolchain/records.vs` (:2209, :2236). Each skip matches its exact shape, and
  the gate's CHECK-COST-CERTS line counts each kind (C, 2:04 PM ET 2026-12-15); `check.vs` ≤ 400 lines and its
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
| 17 | `blocks` = what the rules count | the rules counted the values' blocks; what the runtime allocates for a call beside them had no row (§2.4b, gap TS-U7.9) — closed by row 18 | MEASURED: the conj loop at 0 trips 5 over a bound of 1; `tally.vs`'s scope code was read as far as §2.4b cites |
| 18 | (row 17) | the rules S1–S6 and seven `scope/…` rows, each pinned as the construct compiled (§2.4b, §2.5) | the coordinator's (a), §7 Q12; read from `tally.vs`, the emitter, the analyzer's ZH, A1 and A2, and `retire.vs`; measured by probe 10 (§5) |
| 19 | `measure` = a window around the thunk | a window around a thunk that calls it and drops its value, the value read from one call before (§2.7) | MEASURED: a window that held `[]` read 2 blocks, one that dropped it 1; the second block is the window's own keep, not the call's |
| 20 | a CIR's binders may repeat | they are distinct; the checker refuses a repeat `:cir-order` (§2.3) | the scope rules read what a name is over the whole definition |
| 21 | `kept` = the tail walk | plus the result's box (S6), capped at the blocks bound (§2.4a) | the box is the result's; a result holds no more than the call allocated |
| 22 | S6 charges each boxed leaf 1; `pin!` reports the call as measured | S6 charges only a definition that is not raw-result, at 3; `pin!` subtracts the call shape's row (`vs.cost.pin/call-shape`) from a raw-result definition's measurement (§2.4b, §2.7) | the coordinator's ruling (ii) on §7 Q10; the row as read from `jit_wasm.vs:4874` and pinned per value (§5, probes 14–16) |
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
   pinned in step 1, and the kernel receipt of the blocks waiting in the zero queue that the balanced pin subtracts —
   §7 Q13, decided 2026-12-11) is frozen before the pair is linked (rule 22). Turns green: `u7_record_cert_test.vs`.
7. **Gate 22.** `toolchain/check-cost-certs.vs`, its `run_gate` line, its `docs/maintenance.md` row. Turns green:
   gate 22 PASS on the landed pair.
8. **Claims on the board.** Claims on `prim_rows.clj`'s 34 rows; the test's copies; gate 23. Turns green:
   `u7_scoreboard_claims_test.vs` — the done bar.
9. **σ.** A `sigma` resource over the CIR, as `blocks` and `c15` are: two axiom rows (`sigma/node`, `sigma/entry`),
   loop counts from the CIR's R7/R8 potentials, pinned by the σ counter that `vs.toolchain.meter` injects (§7 Q1 has the
   choice and its reasons). A definition whose certificate bounds σ is metered where it is emitted; `pin-sigma!` reads
   the call's σ from the meter. A declared `^{:sigma …}` is proved against the σ bound, or refused `:no-bound` /
   `:exceeds` (the `:no-sigma-counter` refusal is gone with the counter's absence). Turns green: `u7_sigma_test.vs`.

**Steps 6–9: the change list, frozen 2026-12-14 11:05 AM ET before the pair** (rule 22; C's order of 10:57 AM ET, out/all.md:
every lane works from claude/brave-babbage-fnyrq0 9fdefce30cc and builds its own pair). Step 5 is in the base
(c54b324e66a). Each item is written and compile-checked before the pair is built; the pair is the build's last step.

1. **The record certificate, analyzer side** (`src/vs/analyzer.vs`, corpus). `vs-def-core` already asks `cost-def-cert`
   for a claimed definition. When THE SESSION is minting records (`ty-on?`, and not `__vs-session-exec?`, which is
   the session under exec; U2 §2.2 (c) spells the same pair of conditions), it also asks for every unclaimed
   definition. That certificate never throws, and it is never put on the var. The certificate text joins a vector
   atom (`cost-cert-rows`, builder code keeps collections as vector atoms, out/u1.md 10:20 AM ET). `ty-dump-rows`
   appends one `<qualified> <cost line>` row per certificate line, in the certificate's own order, after its sorted
   type rows. A program compile under exec computes nothing new. The `F` row carries a definition's facts, and a
   certificate line is told from a type text by its `cost ` prefix.
   *Amended 2026-12-15* (C, 9:36 AM ET: "Go ahead with fix 1"): minting reads `ty-armed`, not `ty-on?`. Inference was
   opt-in from 29185682d88 (`VS_TYPES=1`; John, "Ship it off") until the fast-inference lane's flip
   (`docs/receipts/2026-12-15-u1-fast.md`; `VS_TYPES=0` turns it off since), and a minting session that read `ty-on?` wrote no
   `cost v1` line into any record, so gate 22 would refuse every record. With inference on, the record's core carries
   unit 1's facts (`cost-typed-core`). With it off, `cost-record-core` builds the core with no types and runs no solver:
   every receiver reads `:any` (§2.10 row 5), and a bound that needs a typed receiver is absent, never wrong. A claimed
   definition (`cost-def-cert`) still infers its own facts.
   *Amended 2026-12-15* (C, 1:51 PM ET: "Landing #16 carries: unit 7's producer fix and gate-22 scope to definitions per
   §2.9"): the note runs in every namespace. It ran only for a lang namespace's definition, so eve's closure (user
   namespaces, minted by `vs build eve-mint`) wrote no `cost v1` line: MEASURED on the base 40a0bda9b5e, 8,619 of
   23,428 records carried one and eve.* 5,613 records none. A claimed definition's record carries the certificate its
   claim was proved by (`cost-def-cert`'s, claim lines included), so gate 22 re-checks the claim from the record; an
   unclaimed one's carries `record-certificate`'s, and no definition is inferred twice for its certificate.
   *Amended again 2026-12-15* (C, 2:25 PM ET: "a user namespace's unclaimed definition gets record-certificate only in a
   session that writes records (the mint / eve-mint sessions), never in vs run / vs -e; a claimed definition keeps its
   proof everywhere"). The amendment above also inferred one for every definition of a program `vs run` compiles (its
   session is armed and not under `exec`), a tax of about 32 ms a definition (measured on jit_wasm's forms) for records
   no repository keeps. The gate is a session word, `certs`: boot.vs's session parses it and re-arms inference with 2
   (`ty-arm!`, the import the session already makes), which sets the analyzer's `cost-cert-mint`; `cost-record-wanted?`
   lets a user namespace's unclaimed definition through only then. Only `vs build eve-mint` passes `certs` (both of its
   session launches, `toolchain/vs-build.vs`). `library` is no such signal: `vs run`'s harvest
   (`src/vs/main/run.vs` `inc-harvest!`) is a `macros library` session too, writing the run cache's records, and `vs
   run`'s whole-file compile (`lazy macros`, `src/vs/main/build.vs`) writes none. A lang namespace's definition is noted
   in every minting session as before (the corpus mint passes no word). A claimed definition's record carries the
   certificate its claim was proved by, wherever it is minted, with no inference beyond the claim's own. `vs -e`
   evaluates through `load-string` in a program, which opens no session and mints none.
   *Amended 2026-12-15* (fix 2): with inference on, a definition is inferred once. `cost-record-note!` no longer types
   an unclaimed definition's core by inferring it again (`cost-typed-core`, which inferred the root and put the session
   env back); it queues the definition (`cost-pending`), and `ty-infer-root!`, after the root's own inference in stage
   2, takes each queued definition of that root, its core typed by the frames that inference left (`cost-core-of`), and
   notes its certificate (`cost-pending-flush!`). A queued name the root does not define (its form failed in stage 2) is
   dropped. `cost-typed-core` is now only a claimed definition's (`cost-def-cert`), and `cost-record-core` is gone: with
   inference off, the note takes `record-certificate` over the untyped `cost-core-of` at once, as `cost-record-core` did.
   No toolchain session sets `VS_TYPES` (`toolchain/`, `src/vs/main/`, `aot/vs.c`, `scripts/`), so no mint's records
   change.
2. **The rows, cost side** (`src/vs/cost/infer.vs`, corpus). `cert-rows`, a certificate text → its dump rows.
3. **The record lines** (`src/vs/toolchain/records.vs`, a front source). The `F` row parse sends a `cost ` text to the
   name's cost lines, and a `cost v1` line starts them afresh, so a later form of the name replaces them. `record-text`
   writes them after the `link` line, before `layout`, inside the digest (§2.6). The `deps` file gains every `cost
   callee` name, as it gains a typed-call's callee.
   *Amended 2026-12-15* (gate 22 on #16's re-minted tree, 4fcc07a6a26: definitions 13,247 · certified 13,071 · absent
   176 · refused 2). Every record takes the lines noted for its definition, wherever the write frames it. Two writer
   paths took none:
   - **A rest arm** (`\x01va<q>`, or `va<q>` where a variadic macro's record lost the 0x01 byte) took the lines of
     its own name only, and the session notes them under q. 91 rest arms read ABSENT. `unit-cost-lines` gives
     an arm q's lines when none are noted under its own name.
   - **A definition framed by reach that goes home** (`units-every`, `write --forms`) was built bare, after
     `units-of` had given every other unit its name's facts. 87 such records, every one `order 1000000`, carried no
     `cost` line: eve.mem/-load-i32 and seven more of eve.mem's methods, 47 protocols' `--vs-fn`,
     eve.flat.chunk/col-min, ->Ctx, Ctx--vs-new, and the arms of vs.interop/construct and invoke.

   The same definitions, re-analyzed in a session on the same image, all certify (u7-probe v2, 0 THREW). A unit now
   takes its facts in one place, `unit-facts!` (type line, `cost` lines, typed lines), and `home-unit` builds the
   unit sent home with them. Pinned by `test/vs/u7_record_cert_lines_test.vs`. The 2 refused records are the corpus
   `:cir-order` pair, fixed in `cir-of` (step 5).
4. **Gate 22** (`toolchain/check-cost-certs.vs`, new). It checks four things:
   - every definition's record under `records/` carries a `cost v1` head that `check-record` accepts (*amended
     2026-12-15*, C 1:51 PM ET: "gate-22 scope to definitions per §2.9": as frozen it read every record, and on the
     base 40a0bda9b5e 3,918 kernel-port records (`layout kernel`), 2,864 closure records (`clo-…`) and the statement
     records (`<ns>/__form<n>`, C 2:04 PM ET) carry none by construction; §2.9 gives the scope);
   - every `cost claim` line is proved;
   - `check.vs` is at most 400 lines, with its two requires;
   - each scoreboard copy is byte-equal to the board's line.

   One `run_gate` line in `scripts/gate-battery` (as gate 21) and one row in `docs/maintenance.md`.
5. **Claims on the board** (`test/perf/scoreboard/prim_rows.clj`). `^:balanced` on all 34 rows, as the test's copies
   already carry it (§2.8's floor). A row is strengthened only to what its checked certificate proves, measured on the
   pair, in the board and the copy in one commit. Gate 23 is a `run_gate` line running
   `bin/vs test test/vs/u7_scoreboard_claims_test.vs test/vs/u7_axiom_pins_test.vs`.
6. **σ** (step 9). As frozen at 11:05 AM ET this item kept the refusal and wrote no counter. C reversed that at
   11:38 AM ET (out/u7.md: "σ does not stay at the refusal … Write the injector (vs.toolchain.meter, U7 §7 Q1) here …
   and make u7_sigma_test green"), so the item is, and the pair P2 carries it (§7 Q1 for the choices):
   - `src/vs/toolchain/meter.vs` (new, corpus): the injector, `inject` and `profile`;
   - the counter: `thread_word.vs` `ThreadUnsafe_THW_METER` with `thw_meter` / `thw_meter_set` (kernel.wasm, so the
     pair is built `--kernel`), `program_runtime.vs` THE METER (`leg:k.mc`, `vs.core/rt-meter-left`,
     `rt-meter-set!`), `core.vs`'s declare of the two;
   - the hook: `analyzer.vs` `cost-sigma-note!` (a certificate with a `cost bound sigma` line names its definition),
     `jit_wasm.vs` `def-meter!`, `boot.vs` `$e4_emit`'s call of it once the module is whole;
   - the resource: `axioms.vs` (`:sigma` on every row, `sigma/node` 8, `sigma/entry` 128), `infer.vs` and `check.vs`
     (the third pass, the `cost bound sigma` line, `sig-of`, the claim), `pin.vs` (`spent`, `pin-sigma!`);
   - the tests: two pins in `u7_axiom_pins_test.vs` (`sigma-node`, `sigma-entry`), the σ asserts of
     `u7_check_rules_test.vs` and `u7_pin_test.vs` re-stated, `u7_sigma_test.vs`.
7. **cost/infer.vs in builder code.** Only what the pair shows trapping is rewritten (C, 10:57 AM ET). The accconj fix
   in the base serves `conj` on a set. Nothing is rewritten before a measurement names it.
8. **The build.** It has three legs:
   - `vs build --link <work>` over this tree (procedure.md §1: harvest, check, linkstream, one link), the pair P1;
   - then P1 re-mints the universe, so its records carry the `cost` lines (§3 step 6: every record changes);
   - then the u7 files (`test/xfail/type-system/u7/u7_*`, `test/vs/u7_*`) and gate 22 on P1 and those records.

   The landing's own re-mint is C's. The base's two changed kernel ports (boot.vs, program_runtime.vs) ride P1 unless
   main has moved with them first.
9. **P2, frozen 2026-12-14 1:10 PM ET** (rule 22: P1 measured, so the second build carries every change P1 named, and
   nothing is added after it starts). Over ts/unit-7 merged with the base 4a1a7c12c1e (C, out/all.md 12:34, 12:48 and
   12:50 PM ET: the vs/cost caps row, ty-prelude's cut key, unit 3's bound edge). `timeout 7200000 bin/vs build --link
   <work>/p2 --kernel --jobs 4` (`--kernel`: thread_word.vs is kernel.wasm's). It carries:
   - item 6's σ, whole;
   - what P1 MEASURED (xfails on P1, 12:34 PM ET: `VS-TEST: files=6 pass=0 fail=0 walled=6`):
     - a program that requires a corpus namespace reads that namespace's value defs ALONE in front of itself
       (vs.main.compose/carried-data), so no value def of a non-language corpus namespace calls its own file's fns:
       `infer.vs` `zero` is a literal (walled `Unable to resolve symbol: lf`), `axioms.vs` `rows` names `pin` and
       `raw` by their qualified names or as literals (walled `pin`), `schedule.vs`'s value defs call `op-key`,
       `wasi` and `host` qualified;
     - `boot.vs` `$pl_progns`: the records of vs.cost.* and vs.toolchain.meter, the corpus's non-language namespaces,
       bind core names as a program's, as vs.interop's do (walled `vs.core/conj-slab-arm`: vs.cost.infer/bad-claim's
       bare `pr-str` reached the compiler's own through DIRECT/dispatch-1);
   - `toolchain/meter.vs` in the eleven corpus lists, and `vs.toolchain.meter` in library vs/cost's caps
     (`release/caps/vs/cost.caps.edn`, RELEASE.edn re-stamped by `bin/vs release caps-change`);
   - `test/vs/meter_inject_test.vs`, the injector's own test.
   Watched on P2, not explained on P1 and so not changed: a bare compile of `{:vs.cost/certs true} (def x 1)` died
   `page 0000000a… is not resident and no tier serves it`, and `vs run` of a plain program (no requires) died `out of
   memory: no memory left in the slab, building a vector`. Each is re-derived on P2 before anything is made of it.

   **Restarted 2026-12-14 1:44 PM ET** (rule 22: a change that arrives mid-build stops the build and restarts it
   carrying the change). The first P2, started 1:16 PM ET on e6c8380ca, was stopped in its harvest, 28 min lost. The
   cause: C's correction at 1:13 PM ET and then base 697bfb3208f. Every program link on a pair without that base takes
   the core walk's coarse fallback, so no size, speed or σ-charge number taken on P1, or on that P2, counts. The
   restart is over the base merged and carries, beyond the list above:
   - infer.vs: the keyword `::q` becomes `::self-name`. Its text `vs.cost.infer/q` was the key of the fn `q`'s member
     row in P1's symtab.
   - infer.vs: `vs.core/rt-supersede` is never bare text (two sites). It is an override row (kind 3), the same kind as
     `make-fn-value/1`, `lookup-value` and the three names the base cut. It is cut from a longer constant, as backend.vs
     does it.

   The first check on the pair: a 3-line program's E row reads 0 in fields 3 and 4 (C, 1:13 PM ET). σ's two weights
   are re-taken from the pair's own profile of long-add's module.

   **Attempt 2 failed, 1:49:53 to 2:13:50 PM ET, 24 min, at a named producer defect.** The run was on bb902842d. The
   corpus harvest passed (rc 0) and the boot port passed (507/507 equal). The program_runtime port's WAT failed wabt:
   `port.wat:1:7828813: error: type mismatch at end of function, expected [] but got [i32]`, at the end of THE METER's
   `meter_charge`. `exit_unwind` is typed `(result i32)` though it always throws, and its call in a void `when` was not
   dropped. Fixed: `(wasm/drop (exit_unwind 96))`.

   Two fast checks preceded attempt 3:
   - the same drop applied to a copy of the emitted port.wat: wat2wasm 1.0.39, rc 0, 1,427,418 B;
   - `scripts/kernel-rebuild` over the tree with wat2wasm, because P1 used main's kernel.wasm and thread_word.vs's meter
     word had never been assembled.

   Attempt 3 keeps attempt 2's harvested records (the provenance rule holds them valid), so its stale set is the
   changed kernel port. The kernel-rebuild check passed: `scripts/kernel-rebuild` rc 0 (1,895 bodies, 48 windows), then
   wat2wasm 1.0.39 with `--enable-threads --enable-exceptions --enable-multi-memory` rc 0, kernel.wasm 425,709 B,
   exporting `thw_meter` and `thw_meter_set`.

   **Attempt 3 stopped, 2:23:28 to 2:34 PM ET, 11 min lost** (rule 22: two changes arrived while it ran, so it was
   restarted carrying them, one build instead of two). C, out/all.md 2:30 and 2:33 PM ET:
   - base 908b1c030de. Its 0e4bd3b0c5e names the corpus's four new files in core-modules' `compiler-namespaces`. A pair
     without it keeps every function of the four in its core, which C measured on landing 4: a 3-line program grew
     2,075,888 to 2,821,940 B. So no size or speed number on attempt 3 would have counted. The base's other commit calls
     jit_wasm's three hook installs qualified.
   - unit 7's own init forms. An init form is a root of the core, so a function it calls stays in every program:
     `instructions` and `s1-v1` called `op-key`, `wasi-v1` called `wasi`, `host-v1` called `host`, and axioms' `rows`
     called `raw`, which calls `pin`. (`infer.vs`'s `zero` was already a literal.)

   Attempt 4 runs over ts/unit-7 merged with 908b1c030de. On top of the list above it carries:
   - schedule.vs: `instructions` and `s1-v1` write `op-key` out as its own definition, `(+ (* prefix 65536) sub)`, or
     the bare opcode. `wasi-v1` and `host-v1` write each row out as the map `wasi` or `host` returns. Both fns stay for
     their callers.
   - axioms.vs: `rows` writes each `raw` row out, with its `:pin` the text `pin` makes. That supersedes the qualified
     calls of the P2 list above.
   - `vs.toolchain.meter`, unit 7's σ injector, as the fifth new name in both copies of `compiler-namespaces`
     (toolchain/core-modules.vs and toolchain/core-minimal.vs).
   Checked before it, statically:
   - each written-out row is its function's body over the call's own arguments (read row by row in the diff);
   - no value def of schedule.vs, axioms.vs, infer.vs, meter.vs or sha256.vs calls a function of a unit 7 namespace,
     bare or qualified (a scan of every `(def …)` body);
   - the change's only new string constants are the 14 `:pin` texts, and none of them is a row of P1's symtab.
   The run check failed on P1 itself: a program printing schedule-id and axioms-id from either source died
   `out of memory: no memory left in the slab, building a vector`, at P1's coarse fallback (`E 992 15509 33687841 0`).
   On the pair, the tables are held by `meter_schedule_test`, `u7_axiom_pins_test` and `u7_check_rules_test`.

   **Attempt 4 linked, 2:39:01 to 3:25:05 PM ET, 46 min, rc 0, on 95c58ebd6**: `byform.wasm` 95a57129a8f748ba,
   23,001,469 B. The stale set was 12 records in 4 files. The records check read `definitions 22998 · stale 0 ·
   doubled 0`. ARM-CHECK was clean, with arms 562, the two `vs.analyzer/host-js-obj` arms unserved as on P1. Kernel K1
   was 425,709 B, the size of the kernel-rebuild check's.
   - **A named gap, not a red (C, 3:16 PM ET):** `VS-BUILD KERNEL-PARITY NOT RUN: the WAT-free leg did not build`. The
     census session ran this tree's encoder over the installed pair (source commit 4be8653ef7c). encode.vs:1316 calls
     `ra/wuni-type-section-t`, which unit 2's commits added after that pair was built, so the emit tripped:
     `X 4 0 1569 vs.jit.runtime-abi/wuni-type-section-t`, census `failed 1894`. The gap clears at its producer once the
     base carries a landed pair built after unit 2's commits. P3, on the landed base, runs the parity check.
   - The 3-line program (`(ns three) (defn f [x] (+ x 1)) (println (f 2))`), bare-compiled on attempt 4, reads
     `E 9756 384119 0 0`, so fields 3 and 4 are 0 (C, 1:13 PM ET). Its sizes do not count: THE CORE's walk still rooted
     the cost code. Its `vs run` died in the source map's tool, `out of memory: no memory left in the slab, building a
     vector`. C measured the same on landing 4: the tool built over that core runs out of slab, and main's tool
     attaches with rc 0. On attempt 4, with the attach off (`VS_SOURCEMAP=0`, build.vs:870), the same program prints
     `3` (1 min 3 s): only the tool failed, the program did not. So stage 2's tests run on attempt 4 with
     `VS_SOURCEMAP=0`, and P3 runs them without it.
   - long-add's module m2.wasm is byte-equal to P1's, so σ's profile and its two weights stand.

   **The real root (C, 3:05 and 3:10 PM ET):** boot.vs `lk_compiler_key`. THE CORE's walk roots the member, override
   and ground rows of every namespace but the compiler's twelve. Base cb8901739ac adds vs.cost.*, vs.meter.* and
   vs.toolchain.sha256 to it. P3 is over that base, and its change list is:
   - `lk_compiler_key` also answers `vs.toolchain.meter` (18 bytes, the words at 0, 8 and 10). It sits above the m=5
     case with the prefix checks, because the m=18 case (`vs.jit.runtime-abi`) returns early.
   - what attempt 4's stage 2 names, below.

   **Stage 2 on attempt 4, 3:34 to 3:47 PM ET, with `VS_SOURCEMAP=0`.** Attempt 4 predates d7e82a1d8, so these are
   probe readings, not clean numbers.
   - The u7 xfails read `VS-TEST: files=6 pass=0 fail=1 walled=5`. Five walled `X 2 0 <pages> vs.core/conj-slab-arm`:
     conj_loop_bound, no_alloc, no_claim_never_refused, scoreboard_claims and sigma. u7_record_cert failed 4 of 5,
     because it reads records the new pair has not minted yet (stage 3's re-mint mints them).
   - `test/vs` `u7_*` read `VS-TEST: files=8 pass=2 fail=1 walled=5`.
     - u7_pin_exceeded passed 96/0 and fin_u7_cljs_arrays passed 8/0.
     - u7_axiom_pins walled `X 2 0 1409 vs.core/conj-slab-arm`.
     - u7_check_rules, u7_pin, u7_scope_bookkeeping and u7_tampered_cert walled `RUN-TRIP form <k> vs.cost.infer/certificate`.
     - fin_u7_arrays (another plan's series) timed out at 60 s.
   - corpus_lists_agree passed 24/0. meter_inject walled `RUN-TRIP … vs.toolchain.meter: an operator outside σ v1
     {:op 65 …}`, and meter_schedule walled `RUN-TRIP form 43 vs.meter.schedule/op-key`.

   There are two causes. Both were read from attempt 4's names, symtab and code, and a probe run confirmed the second.
   - **Sets in builder code.** A set literal of items, `#{a b}`, is `(hash-set a b)` (analyzer.vs:2943).
     vs.core/vs-hash-set calls conj-slab-arm, and the pair has no row for it, so the call trips by name. A set called
     as a function takes `__vs-setGetArm`, which is also a trap stub in the pair. The compiler's own corpus makes no
     such set; it seeds only with `#{}`. infer.vs made these sets in with-facts, heap-value?, unproved and the
     certificate's resource tests, which the analyzer's certificate hook runs. schedule.vs made one in zero-weight.
   - **Functions of two arities.** A program reaches these five namespaces through the pair's rows: vs.main.compose
     `lib-chain` does not compile from source a namespace that the artifact's symtab carries.
     - A function of one arity binds its row and runs. On attempt 4, lu_noret_test (vs.analyzer-scope, vs.reader)
       passed 16/0. So did the single-arity calls of these files: u7_pin_exceeded's `axioms-id` and `rows`.
       meter_inject's `inject` also bound and ran until its own refusal.
     - A function of two arities binds a trap. A probe on attempt 4 read `s/instructions` (278), `s/s0-v1` (278) and
       `s/sigma-v1` from a program, then stopped at `(s/op-key 0xfc 2)` with `RUN-TRIP form 32
       vs.meter.schedule/op-key`.
     - There are seven such functions: infer's certificate and constraints, and schedule's op-key, cost,
       variable-charge, frame-bytes and schedule-id. Five of them are rows of the template (indexes 203 and 284-287),
       each with a trap stub (`TRIP!vs.cost.infer/certificate` is 6132).
     - meter_inject's `{:op 65}` is not yet explained. σ v1 has a row for 0x41, since the probe read s0-v1's 278 rows.
       So the lookup inside the injector failed: its call of `s/cost`, a function of two arities, or the value defs
       after zero-weight's set, made at init inside the pair. Both are changed below, and P3 says which one held.

   A CORRECTION of P1's reading (the `boot.vs` `$pl_progns` bullet above): the conj-slab-arm walls came from the sets,
   not from bad-claim's `pr-str`. The `$pl_progns` exception did not stop them on attempt 4, and d7e82a1d8 removed its
   premise, since the cost files are language namespaces now. It is taken out.

   **P3's change list**, frozen 2026-12-14 at 3:58 PM ET:
   - base d7e82a1d8 merged ({:vs/lang true} on infer and axioms), and the same marker on vs.toolchain.meter's ns (C,
     3:38 PM ET).
   - boot.vs `$pl_progns`: the exception for vs.cost.* and vs.toolchain.meter/ is removed.
   - no set made in infer.vs, axioms.vs or schedule.vs:
     - names are vectors, read through infer's `in?` or `some`;
     - `(map vector …)` becomes `(map (fn [a b] [a b]) …)`;
     - axioms' `plain` is a string searched;
     - schedule's alphabet is a byte test;
     - the unused `compare-ops` is deleted.
   - one arity for each of the seven:
     - certificate takes `[cir opts]` and constraints `[cir table callees]`; every caller already passed both.
     - op-key takes `[prefix sub]`; nothing called its one-argument identity.
     - schedule's other four become pairs: `<f>-under` names σ, and `<f>` reads σ v1. meter_schedule_test calls the
       `-under` form where it named σ, and its assertions are unchanged.
   - before the build, records/vs.cost.infer, records/vs.cost.axioms and records/vs.toolchain.meter are moved to
     scratch. Then the stale set harvests all three files (C, 3:43 PM ET: a marker changes no form's span, so it stales
     nothing).

   **P3, stopped once and relaunched (C, 4:00 PM ET).** P3 started at 3:57:29 PM ET over 6c5c58d33 and was stopped at
   about 3:59 PM ET, still in its stale-set phase. Under `{:vs/lang true}`, `*`, `+` and `<=` are the core's raw
   arithmetic and `numerator` does not resolve, so the base's 620b5f09a51 had to be merged first or the harvest would
   refuse on infer.vs. C charges the restart to that defect. The relaunch carries P3's list above and:
   - 620b5f09a51 merged (infer.vs lines 25-30 and 64-68, clean over this unit's edits). gcd, rat, r+, r*, r<= and
     claim-lf's `num` call vs.core/num-* by name. Reviewed: those are the sites whose rationals form products up to
     2^62. Every other arithmetic site in infer counts small values.
   - The same audit of this unit's other marked files (C, 3:56 and 4:00 PM ET). Every sum or product that can pass 2^53
     names vs.core/num-*.
     - vs.meter.schedule. op-key's `(+ (* prefix 65536) sub)` stays below 2^33: the prefix is a byte and the
       sub-opcode a u32. σ v1's table keys are below 2^24. variable-charge-under's `(* rate n)` multiplies a count the
       caller gives (memory.fill's bytes reach 2^32) by any σ's rate, so it now calls vs.core/num-mul and num-add.
       frame-bytes-under sums byte counts that wasm bounds, so it stays raw.
     - vs.toolchain.meter. Every value is a byte, an offset into the module, a u32 or i32 LEB's value, or a block's
       fee, all below 2^36. No site is routed. MEASURED, 4:01 PM ET on the installed pair: in a namespace marked
       `{:vs/lang true}`, copies of uleb, enc-u and enc-s gave exact answers, and so did mod, quot and rem, at the u32
       and i32 bounds and on negatives: `(enc-s -2147483648)` is `[128 128 128 128 120]`, `(mod -129 128)` is 127,
       `(quot -133 128)` is -1. A control in the same namespace read `(* 2147483647 2147483647)` as the raw
       4611686014132420600 and answered a false `<=` true, so the raw arithmetic was the one measured. `(reduce + 0
       …)` there answered 20.
     - vs.cost.axioms. It has three sites, all a hex digit's index, so none is routed.

   **A producer defect, named (C, 4:00 PM ET): a program binds a trap for a function of two arities in a namespace the
   pair's symtab carries.** vs.main.compose `lib-chain` (`art-has-ns?`) does not compile that namespace from source, so
   the program binds the pair's rows. A function of one arity binds its row and runs. A function of two arities is a
   template name with a trap stub, so its call trips by name.
   - The failing command, on attempt 4 (P2): `VALUESCRIPT_PATH=<attempt 4>/link/byform.wasm VS_SOURCEMAP=0 bin/vs run
     sched_probe.vs`. sched_probe.vs is `(ns sched-probe (:require [vs.meter.schedule :as s]))`, then one println
     each of `(count s/instructions)`, `(count s/mnemonics)`, `(count s/s0-v1)`, `(count s/s1-v1)`, `s/sigma-v1`,
     `(s/canonical [1 :a "b"])` and `(s/op-key 0xfc 2)`. It printed 278, 278, 278, 8, `true 278` and `[1 :a "b"]`,
     then stopped at `RUN-TRIP form 32 vs.meter.schedule/op-key` (rc 1, 45 s).
   - Unit 7's workaround is P3's one arity per function. C accepts it (4:00 PM ET). With op-key single, this probe
     no longer trips on P3. The defect stays for every other function of two arities in a carried namespace.
   - The fix belongs at the producer: compose.vs `lib-chain`, or the rows THE LINK writes for such a function. Who
     takes it is open. C takes it after the landing unless unit 7 does first.

   **P3, measured (b4c8f46b6; byform.wasm ea0091253572c53d, linked at 4:35:34 PM ET).**
   - The build: stale set 159 records in 7 files; harvest stale 0; records check 23002 definitions, stale 0, doubled 0;
     kernel boot 507/507 equal. Every function of the seven has one arity in the symtab, with no trap stub.
   - Stage 1: E row `E 9713 377617 0 0`. KERNEL-PARITY NOT RUN, as on P2: the census session exits 75 at
     `vs.jit.runtime-abi/wuni-type-section-t`, since the installed pair has no row for unit 2's form. C (4:59 PM ET):
     noted, not a blocker; it clears once a landing installs that form.
   - The source map does not attach on P3: `vs run three.vs` gives rc 1, "out of memory … building a vector". **The
     base's defect, not this unit's (C, 4:53 and 4:59 PM ET).** The new base compiles vs.toolchain.wasm/uleb so that it
     misreads a float-boxed position, and the parse loop never ends. C owns the fix. Stages 2 and 3 run with
     `VS_SOURCEMAP=0`.
   - Stage 2 (VS_SOURCEMAP=0, 4:39–4:50 PM ET):
     - the u7 xfails: `files=6 pass=0 fail=1 walled=5`;
     - test/vs u7_*: `files=8 pass=2 fail=1 walled=5`;
     - corpus_lists_agree: 24/0;
     - meter_inject and meter_schedule: walled.
     - fin_u7_arrays (timeout 60 s) matched the glob but is UP1's unit 7, not this unit's.

   A CORRECTION of the CORRECTION above: the sets were not the whole cause. P3 makes no set, and its walls remain:
   `X 2 0 <n> vs.core/conj-slab-arm` in five xfail compiles and u7_axiom_pins, and RUN-TRIP conj-slab-arm in u7_check_rules,
   u7_pin, u7_scope_bookkeeping and u7_tampered_cert. What P3's walls are, measured by single calls from a program
   (`VALUESCRIPT_PATH=<P3>/link/byform.wasm VS_SOURCEMAP=0 bin/vs run <probe>`, 5:00–5:15 PM ET):
   - **conj-slab-arm, in vs.cost.infer's member code.**
     - `(i/constraints <cir> nil nil)` and `(i/solve …)` over a CIR of one var, and constraints over one op, each give
       `RUN-TRIP form 32 vs.core/conj-slab-arm`.
     - A trip names no caller, so the site is read from the source, not measured. conj-slab-arm is served natively only
       for a vector onto a vector (jit_wasm.vs w5-emit-conjslab-arm). Every other shape takes the host leg u.d2, which
       the pair has no row for.
     - Reaching it: conj passed as a value (infer's `(update … conj …)` and `(reductions conj …)`), which hands it a
       host array (core.vs -c2-conj2); and `(into v xs)` with a lazy xs. The one-var CIR's only such site is
       constraints' `(into ["blocks"] (map …))`.
     - A direct `(conj v x)` is the u.f2 GROUND row accconj: a vector or a set, a trap on nil.
     - In program code the same shapes run. `(reduce conj [] …)`, `(update {} :a conj 1)`, `(reductions conj [] …)`,
       `[c & ts]`, `(apply distinct? …)` and `(reduce disj #{…} …)` all answered as Clojure does. So vs.cost.check and
       vs.cost.pin, which a program compiles, are not changed.
     - **A base defect, owned by C (C's ruling, 5:21 PM ET): NOT FIXED.** P4's direct calls in infer's member code
       (below) step around it; the base still has no row for conj-slab-arm's host leg u.d2. The failing command, on
       P3 (b4c8f46b6): `VALUESCRIPT_PATH=<P3>/link/byform.wasm VS_SOURCEMAP=0 bin/vs run q01.vs`, where q01.vs is
       `(ns q01 (:require [vs.cost.infer :as i] [vs.meter.schedule :as s]))` and
       `(println (pr-str (i/constraints [0 :defn "t/f" ["a"] [1 :var "a"]] nil nil)))`. It gives
       `RUN-TRIP form 32 vs.core/conj-slab-arm`.
   - **cons-cell, in member code.** `(i/lf-of "3")` gives `RUN-TRIP vs.core/cons-cell`. lf-of's `[c & ts]` is the
     only rest destructure on that path.
     - **A base defect, owned by C (C's ruling, 5:21 PM ET): NOT FIXED.** P4's lf-of reads by first and rest and steps
       around it. The failing command, on P3 (b4c8f46b6): `VALUESCRIPT_PATH=<P3>/link/byform.wasm VS_SOURCEMAP=0 bin/vs
       run attr.vs`, where attr.vs requires vs.cost.axioms and vs.cost.infer and calls `(i/lf-of "3")` after two
       ax/row calls. It gives `RUN-TRIP form 23 vs.core/cons-cell`. A rest destructure in a language namespace's member
       code, alone, is not yet measured.
   - **A wrong read in infer's `claims`.**
     - `(i/claims {:no-alloc true} nil)` gives `[]`.
     - `(i/claims :no-alloc nil)` gave `[]` once, and once threw "page … is not resident and no tier serves it".
     - `(i/claims nil {:no-alloc true})` threw that every time.
     - Program keywords cross correctly: `(i/holds? [:sink-only] 1)` is true, and `(s/canonical {:a 1})` is `"{:a 1}"`.
       So does a get on a parameter: `(i/lf-text <program map>)` is right.
     - The cause is not measured. It is the class C suspects for the base's uleb (4:53 PM ET): long-slot facts in a
       language namespace. claims' one-let form has local closures over a map that a `cond` chose.
   - **meter_inject's `{:op 65}`: a front defect, vs.main.compose `carried-data`.**
     - Explained by measurement. carried-data compiles the value defs of only the namespaces a file requires
       directly. So a program that requires vs.toolchain.meter alone runs the injector with vs.meter.schedule/sigma-v1
       unset.
     - The repro is `(ns r04 (:require [vs.toolchain.meter :as m]))` + `(m/inject add3)`: `RUN-TRIP form 6 throw … "an
       operator outside σ v1" {:op 65 :at 24}`. The same program, also requiring vs.meter.schedule, answers 50 bytes.
     - The same defect waits behind conj-slab-arm in u7_scope_bookkeeping and u7_tampered_cert: they require infer
       and check, not axioms or schedule.
     - Reported to C at about 5:08 PM ET. C ruled at 5:21 PM ET: fix it at the producer, with the tests unchanged.
       So the fix is in vs.main.compose, in its own commit on ts/unit-7:
       - `carried-chain` walks the requires transitively over carried namespaces, dependencies first and each once,
         as lib-chain does.
       - `carried-data` and build.vs's `carried` list (the :sources print-sources gives) both read it.
       - The commit also fixes the multi-arity trap below. C carries compose.vs into the landing, with a re-minted front
         seed and packs.
       - It is pinned by test/vs/carried_chain_test.vs, which is r04's shape: it requires vs.toolchain.meter and not
         vs.meter.schedule.
     - **A multi-arity defn of a carried namespace binds its trap stub.**
       - Measured on P3: a program requiring vs.macros, calling `(m/expand-if-not 'a 'b)`, gives
         `RUN-TRIP form 17 vs.macros/expand-if-not`.
       - P3's symtab has that name as a template row, with a TRIP twin and the two bodies as rows of their own. A variadic
         member answers: `(m/expand-thread-first 'x '(f a))` reached its body.
       - The fix: `multi-arity-carry` puts a copy of each multi-arity defn of a carried language namespace in the
         program, after `(declare …)` of the namespace's other defns that its bodies name.
       - Measured on P3 (probe12): the copy with `(declare -if-not2 -if-not3)` answers `[(if (not a) b) (if (not a) b c)]`.
         Without the declare, the program's compile refuses `Unable to resolve symbol: -if-not2`.
       - The corpus's carried multi-arity defns, by source scan: vs.macros' expand-if-not, expand-if-let and
         expand-if-some, and vs.core's fold-cache-arm!. No program requires vs.core.
   - **meter_schedule's `+`.** schedule's own `(reduce + 0 …)` runs in member code: `(s/frame-bytes [:i32] 0)` is 68.
     The trip is P3 stage 2's `WALLED(run: form 46 +)`. The prelude has 31 forms, so form 46 is about the test's form
     15, `s1-the-variable-operators`.
     - A CORRECTION of what this bullet said before: it named the test's five-argument `(+ 64 4 8 8 16)` as the trip,
       citing probe w08. The measure says the opposite. w08 runs that `+` from a program, and it answers 100 on P3 and
       on the shipped pair.
     - Each of the test's schedule calls also answers alone on P3 (probe11, 5:17–5:21 PM ET):
       - `(s/variable-charge-under …)` with a `:per-unit 2` row gives 2049;
       - the variable-charge values give `[1 1 1]`;
       - the s1 rows' check gives `[8 true]`;
       - num-mul and num-add, called directly, give `[2048 2049]`.
     - So the site is not found. It is measured again on P4 before anything is changed.
   - Working, measured: s/cost, s/cost-under, op-key, block-at, profile, frame-bytes, variable-charge (S1 key and not),
     lf-text, canonical, holds?. `m/inject add3` answers 50 bytes when schedule's defs are set.

   **P4's change list**, frozen 2026-12-14 at 5:15 PM ET, in vs.cost.infer only, the member code that P3 measured
   wrong:
   - no core fn as a value. `(update m k conj x)` becomes `conj-at` (assoc of a direct conj onto `(get m k [])`), at
     raw-result?'s add, walk's :self and :rows, and parse-certificate's :claims. `(reductions conj sh names)` becomes
     `scopes`, a loop of direct conjes. `(apply distinct? …)` becomes `all-distinct?`, a loop of `=`. `second`,
     `vector?` and `keyword?` as values become closures that call them by name. `(swap! a assoc k v)` becomes
     `(swap! a (fn [m] (assoc m k v)))`.
   - no conj onto nil: every conj-at seeds `[]`.
   - every `(into <vector> <lazy>)` puts the lazy source through `vec` (the u.f1 GROUND row vecof). These are
     counted's inner, walk's loop scope, scope-terms' loop terms, kept's loop scope, and constraints' :resources, :vars
     and :rows.
   - lf-of reads its words by first and rest, with no `[c & ts]`.
   - claims becomes top-level parts that take the claim map as an argument: claim-map, claim-flag, claim-bound and
     claims-of. Nothing is a local closure over a map that a `cond` chose.
   - not changed: axioms, schedule, vs.toolchain.meter, check and pin. Each of their measured paths runs.
   - the records: none is moved aside. Every edit is inside a form, so the stale set reads it.

   **P4, measured.** The pair was linked from 56870ce02. Stage 2 ran with VS_SOURCEMAP=0 on 2026-12-14, evening ET.
   - The u7 xfails: `files=6 pass=0 fail=1 walled=5`.
     - Five compiles walled `X 2 0 <n> vs.core/conj-slab-arm`: conj_loop_bound 1249, no_alloc 1201,
       no_claim_never_refused 1105, scoreboard_claims 1313, sigma 1201.
     - record_cert: 1 passed, 4 failed.
   - test/vs u7_*: `files=8 pass=2 fail=1 walled=5`.
     - pin_exceeded passed, 96/0.
     - axiom_pins walled at compile, `X 2 0 1441 vs.core/conj-slab-arm`.
     - check_rules, pin, scope_bookkeeping and tampered_cert stopped at run, `vs.core/conj-slab-arm` at forms 112, 164,
       158 and 105.
     - UP1's fin_u7_cljs_arrays (8/0) and fin_u7_arrays (a 60 s timeout) match the glob. They are not this unit's.
   - The meter group passed carried_chain 4/0, carried_ns_value_defs 2/0, corpus_lists_agree 24/0, meter_inject 11/0 and
     backend_uni_module 32/0.
     - meter_schedule walled `WALLED(run: form 49 +)`. The cause is schedule's own `(reduce + …)` in frame-bytes-under:
       member code that passes `+` as a value.
   - So P4's direct calls stepped around the sites P3 measured, and the walls moved into core's own bodies. Member code
     that calls a core fn whose VSv1 body (vs.core/vs-*) reaches a host stub with no row in the pair trips there.

   **Base defects owned by C: NOT FIXED.** Each was measured on P4 by one call from a program:
   `VALUESCRIPT_PATH=<P4>/link/byform.wasm VS_SOURCEMAP=0 bin/vs run rN.vs`, where rN.vs is `(ns rN)` followed by
   `(println "ok" (pr-str <expr>))`.
   - `RUN-TRIP form 1 vs.core/cons-cell`:
     - `(vs.core/vs-rest [1 2 3])`, `(vs.core/vs-seq [1 2])`, `(vs.core/vs-next [1 2])` and `(vs.core/vs-cons 1 [2])`;
     - `(vs.core/vs-every? (fn [x] (= x 1)) [1 1])` and `(vs.core/vs-some (fn [x] (= x 2)) [1 2])`.
   - `RUN-TRIP form 1 vs.core/seq-chain`: `(vs.core/vs-seq (map (fn [x] x) [1 2]))`, and vs-rest of the same lazy seq.
   - `RUN-TRIP form 1 vs.core/is-empty`: `(vs.core/vs-empty? [1 2])` and `(vs.core/vs-empty? [])`.
   - `RUN-TRIP form 1 vs.core/conj-slab-arm`: `(vs.core/vs-conj [] 2)`, `(vs.core/vs-conj nil 1)` and
     `(vs.core/vs-conj #{1} 2)`.
   - Not in the pair: `(vs.core/vs-get {:a 1} :a)` and `(vs.core/vs-nth [1 2] 1)` each stop `RUN-TRIP form 1` on their
     own name.
   - A wrong answer: `(vs.core/vs-merge {:a 1} {:b 2})` answers `{}`.
   - These answer right: vs-first, vs-count (of a vector and of a list), vs-str, vs-pr-str, vs-keys, vs-merge-with,
     vs-apply, vs-contains?, vs-pop, vs-assoc-in, `(vs.core/vs-cons 1 (map (fn [x] x) [2]))` and
     `(vs.core/vs-conj {} [:a 1])`.
   - From a program requiring infer and schedule:
     - `(vs.cost.infer/cir-walk (atom {}) {} [:lit "int" 0] 1 true)` answers `[[1 :const 0] 2]`.
     - `(vs.cost.infer/in? ["a"] "a")` answers true.
     - `(vs.cost.infer/lf-text (vs.cost.infer/lf-of "3"))` stops `RUN-TRIP form 47 vs.core/cons-cell` (lf-of's `rest`).

   **Re-derived 2026-12-16** on #18's probe pair e0f73ed7c8570cb0, its dev image, at macro time. Macro time reads the
   image's own members. Each read is one program, run as `VS_CLI_SESSION_IMAGE=<image> VALUESCRIPT_PATH=<pair> bin/vs
   run`, because a trip fails the whole compile.
   - On a kernel LIST built the way the ground row `range` builds one, `(conj (conj (conj () 2) 1) 0)`:
     - vs-first answers 0;
     - vs-rest trips `RUN-TRIP vs.core/cons-cell`, and so does vs-seq;
     - vs-seq of `(list 0 1 2)` trips the same way;
     - vs-seq of the session's `(range 3)` trips `RUN-TRIP vs.core/seq-chain`, the same on #17's pair.
   - **A ground row, fixed in this unit.** In the pair, member code's bare `vec` is served by program/vecof, through
     call-by-name: a ground row wins over a member of the same name. vecof counted any rep other than a builder, a FORM
     or a kernel vector as a kernel vector. Two results:
     - `instructions`, which is `(vec (concat …))`, read [] at 0 rows, where 278 are due;
     - the builder's `(vs.meter.schedule/frame-bytes x 0)` threw "page … is not resident and no tier serves it" for a
       lazy map, a lazy concat, a `for` or a list of `[:i32 :i64 :f64]`, where the vector answers 84.

     vecof now reads every such rep through `$items_vec`, as setof does; call packs keep the direct read
     (`test/vs/builder_vec_items_test.vs`, red on that image). This does not admit the pipeline into builder code: a
     realized `for` reaches vs-seq by name, and vs-seq trips as above.
   - **The ns-level request for certificates was lost in the analyzer, fixed in σ's last commit.** Read on the vecof
     unit's probe pair 3de2203944d8f779 (ts/unit-7 3c10513e215):
     - vecof: every rep answers 84 at macro time (vector, lazy map, lazy concat, `for`, list).
     - σ's two axiom pins pass. u7_axiom_pins_test's three failures are scope-carry's, unit 3's.
     - u7_sigma_test stayed red: `cert-of #'long-add` was nil.
     The analyzer hands the ns attr map to `analyzer-certificate` as text, and vs-form-to-string keeps no keyword
     namespace, so `{:vs.cost/certs true}` arrived as `{:certs true}` (`:vs.cost/claims` the same).
     `cost-form-text` keeps the namespace for those three texts only (`test/vs/u7_ns_certs_test.vs`).
     With a certificate on long-add and the test marked `^{:vs/repl true}`, every other read of u7_sigma_test was green on
     that pair (`vs test`, 8 passed, a name-level σ claim standing in): check :ok, the σ line, pin-sigma! ok and metered
     at 1000 and 100000, the claim's eval. Without the REPL that eval answers "eval needs the REPL".

   **P5's change list**, frozen 2026-12-14 at 6:41 PM ET. Member code in builder style, so that it reaches none of those
   bodies:
   - vs.cost.infer: every walk goes through the builder kit at the top of the file:
     - a reduce into a vector with a direct conj (the GROUND row accconj);
     - count and nth over a vector, assoc and get on a map, and loop/recur;
     - a string read by subs and count (an index, a split, a prefix test), and its codes by vs.core/char-code-at-0 (the
       GROUND row cc0);
     - a stable insertion sort of strings in compare's order;
     - parse-long's digits through vs.core/num-* by name.
     - No lazy seq, no regex, no clojure.string, no sort (the pair's is prog--sort, a lazy seq), and no core fn passed
       as a value.
     - parse-certificate's `cir` line is read back only from a program: def-certificate!, analyzer-certificate and
       record-certificate pass the CIR they wrote (parse-cert, def-cert, sig-of-cert).
     - The public fns and their arities are unchanged.
   - vs.cost.axioms: esc becomes a loop over the string's indices, and escaped becomes a reduce into the map or the
     vector.
   - vs.meter.schedule:
     - canonical sorts by an insertion and joins by a loop: no sort-by, interpose or apply;
     - frame-bytes-under's sum becomes a loop through vs.core/num-add, as variable-charge-under's is (the `+` of P4's
       wall).
   - vs.toolchain.sha256/hex joins its 32 digit pairs by a loop, not `(apply str …)`.
   - vs.toolchain.sha256 is a front source (src/vs/main/front.sources), as compose.vs is: the landing re-mints the
     front seed for both.
   - Equivalence, MEASURED on THE SESSION (2026-12-14, 6:37–6:41 PM ET). The run used vs-embed, `session exec lazy`, on
     the landing's dev image src/vs/kernel/wasm/valuescript-dev.wasm, with each file sent as one eval.
     - HEAD's sha256, schedule, axioms and infer were loaded, then the new four renamed eqv.*, side by side.
     - Then one program compared old and new with `=` on the u7 tests' 25 CIRs and 10 typed cores:
       - certificate (bare, with claims, with callees, with a table);
       - constraints, solve, parse-certificate, sig-of, def-certificate! (each claim), cert-rows and sigma-bound?
         (with \r\n and blank lines);
       - cir-of, analyzer-certificate (8 metadata shapes), record-certificate, claims (10 maps), holds?, lf-of and
         lf-text;
       - axioms-id, id-of (and its refusal), canonical, schedule-id-under, frame-bytes and hex.
     - It answered `[:compared 664 :differ 0 :canary [[:canary] 1 2] :out []]`. The canary is a planted difference,
       reported. The program ran 162 s. The receipt, with its program, is
       `docs/receipts/2026-12-14-u7-builder-equivalence/`.
     - The session says nothing about traps on a pair: the dev image serves every core body (§ above), so P5 is the
       measure of that.
   - Added 2026-12-14 at 11:20 PM ET, before P5 was built, at C's request (ts/mailbox out/all.md, 11:10 PM ET): no
     closure in vs.cost.infer over more than four values (50a8ddbf17c).
     - In the linked builder, a closure over more than four values is packed through vs-vector, whose host leg is the
       INTRINSIC stub. Pair 9a1914f9, the base's first landing build, stopped every `vs run` at
       `RUN-TRIP form 0 vs.core/conj-slab-arm`. Its call graph had pass → DIRECT/shape-6 and counted, walk →
       DIRECT/shape-5 → vs-vector.
     - pass's try body became pass-solved, walk's row body became row-at, and counted's op? and me? became op-n? and
       var-is?.
     - A scratch capture count over the five corpus members found exactly these three over four, and none after the
       edit. No arity in them has more than six params, the rest ABI's limit (backend.vs d-sc-wrap's note).
     - Equivalence, MEASURED the same way as the 6:37 PM run above, 11:14–11:19 PM ET. The old side was 50a8ddbf17c's
       parent. The new side was its infer, renamed eqv.infer, beside the same axioms, schedule and sha256.
       It answered `[:compared 664 :differ 0 :canary [[:canary] 1 2] :out []]`, and the program ran 232 s.
       Receipt: `docs/receipts/2026-12-14-u7-closure-captures/`.
   - The base: C's landing from e66432d30d2, merged rather than rebased once C posts that it landed. e66432d30d2 is
     after c57b3a62ceb, C's float-box fix, and carries 51157c1b803's uni-frame fix and ty-sccs's own fix of this
     shape. P5 is linked from that merge, and VS_SOURCEMAP=0 is dropped there.
   - The records: none is moved aside. Every edit is a form, or a new form the stale set reads as new. The ns forms of
     infer and axioms lose their unused clojure.string require.
   - Expected on P5: the walls above leave conj-slab-arm, cons-cell, seq-chain and is-empty, and meter_schedule passes.
     Each red left is named here with its failing command.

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

Added RED with the same steps, then moved to `test/vs/` with S1–S6 (2026-12-11 ET): `u7_scope_bookkeeping_test.vs`
(gap TS-U7.9, §2.4b) — three pins of certificates that check: the conj loop at 0 trips, a loop that answers its
vector, a raw loop that answers its long, each measuring within its bound (7, 13/2, 1) as the rules give it. With it
`u7_axiom_pins_test.vs` gained a pin per `scope/…` row, `u7_pin_test.vs` pins the conj loop at n = 0 as well, and
`u7_check_rules_test.vs` re-derives each rule's numbers with S1–S6 (its `down` loop answers a boolean, and the same
loop answering its long proves its one box). The n = 0 pin of `u7_conj_loop_bound_test.vs` (step 5) now has a bound
over what it measures, 7 against 5 (6 against 5 under ruling (ii), §7 Q10).

MEASURED 2026-12-11 ET at `b02fb7d33`: `bin/vs test -v vs/u7_` (9:07–9:15 PM) passed five files — check_rules 124
assertions, pin_exceeded 90, pin_test 66, scope_bookkeeping 9, tampered_cert 8, none failed — and walled
`u7_axiom_pins_test.vs` at `report-pass!` with 200 callees unresolved. That run read the file while it still defined
a macro to write out keeps26–28. Written out by hand, `bin/vs test -v vs/u7_axiom_pins_test.vs` (9:15–9:16 PM) passed
238 assertions, none failed. Before `b02fb7d33` every u7 file walled: `522a7eadf` named its kept cap `cap`, which
replaced both namespaces' rational ceiling of that name.

MEASURED 2026-12-11 ET with ruling (ii) built (§7 Q10): `bin/vs test -v vs/u7_` (10:35–10:40 PM) passed all six
files — axiom_pins 234 assertions, check_rules 139, pin_exceeded 90, pin_test 104, scope_bookkeeping 9, tampered_cert
8 — VS-TEST files=6 pass=6 fail=0 walled=0. The run before it (10:21–10:26 PM) failed two, each fixed at its producer:
check_rules' kept walk let a raw loop local hold all the call allocated (§2.4a), and scope_bookkeeping's sum read 5
blocks of the lap's own classes in a caller that had just inferred and checked (§2.7, §5 probe 19).

Gap ids (each file's `;; gaps:` line):

| id | gap |
| --- | --- |
| TS-U7.1 | claims are read from a definition's name; a declared claim the certificate does not prove is refused by name. Closed 2026-12-16: `u7_no_claim_never_refused_test.vs` 12 passed on the probe pair pmt6 (b32915a4f3a) and moved to `test/vs` |
| TS-U7.2 | linear AARA inference writes a certificate (CIR, LP solution, bound) per definition. Closed 2026-12-16: `u7_conj_loop_bound_test.vs` 17 passed and `u7_no_alloc_test.vs` 18 passed on the probe pair pmt5 (8b9dca7a614); both moved to `test/vs` |
| TS-U7.3 | the checker re-derives the LP and refuses a tampered certificate. Closed 2026-12-16 with TS-U7.2: `u7_conj_loop_bound_test.vs` moved to `test/vs` |
| TS-U7.4 | the pin harness measures each claim, and a measurement over the bound fails. Closed 2026-12-16 with TS-U7.2: both files moved to `test/vs` |
| TS-U7.5 | an undeclared definition with no bound compiles, with a `cost none` certificate. Closed 2026-12-16: `u7_no_claim_never_refused_test.vs` 12 passed on the probe pair pmt6 (b32915a4f3a) and moved to `test/vs` |
| TS-U7.6 | every scoreboard row carries a checked claim and its pin agrees (the done bar) |
| TS-U7.7 | records carry certificates in their digest; gate 22 re-checks every record, and holds every definition's to carry one. Closed 2026-12-16: `u7_cert_gate_test.vs` 9, `u7_one_inference_test.vs` 10 and `u7_record_cert_test.vs` 5 passed on pmt5 (8b9dca7a614) and moved to `test/vs`; gate 22 there: certified 13,261, absent 0, refused 0 |
| TS-U7.8 | the σ resource: a bound and its pin (the counter: `vs.toolchain.meter`, §7 Q1). Closed 2026-12-16: `u7_sigma_test.vs` 8 passed on the probe pair pmt4 (cc6e40182ee) and moved to `test/vs` |
| TS-U7.9 | a bound covers every block the allocator counts for the call: the values' blocks and what the runtime allocates for them (THE TALLY's scope log and keep block, a carrying loop's entry, a long result's box). Found by the pins of steps 1–4, 2026-12-11 (§2.4b); closed by (a), S1–S6, the same day. (b), the kernel receipt, waits on unit 3 (§7 Q12) |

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

**Measured for S1–S6, probe 10** (2026-12-11 ET, 8:12–8:13 PM; the same pair and box; `bin/vs run` of a probe whose
window drops the value, `(fn [] (f a) nil)` against `(fn [] nil)`, or holds it where marked; every reading the same on
both repeats). `a` is a var's number; `v5` a 5-element vector, `v70k` a 70,000-element one:

| id | what | read | the rule it pins |
| --- | --- | --- | --- |
| H1 · H2 | `(defn id [v] v)` on `v5` · `(defn vec0 [] [])` | 0 · 1 [7×1] | the window's own keep is gone when it drops the value |
| H3 | `(defn kv [x] (conj [] x))` | 4 [4×1 freed, 7×3, 1 freed] | the values alone |
| H4 | a sum loop answering its long, 1,000 trips | 1 [3×1] | S6 |
| H5 · H6 | the conj loop answering its vector at n = 0 · 3; at 0 with the value held | 5 [3×1, 4×1, 5×1 freed, 7×2, 1 freed] · 6; 6 [5×2, 1 freed] | S2, S3 (`[]`); the held window's own chunk |
| K1 · K2 | two · three generic `conj`s in one body, each counted | 7 [4×2 freed, 5×1 freed, 7×2, 8×2] · 10 [5×1 freed] | S1: one keep block from the second kept value on |
| K3 · K4 | two `(count (let [a []] (conj a 1)))` · three `(count (kv a))` | 9 · 13, each [5×1 freed] | S1 |
| K5 | a loop calling `kv` twice a trip, 0 · 1 · 3 trips | 0 · 9 · 27 [5×3 freed at 3] | S1: the keep block is the trip's scope's |
| K6 | two `(count (vec0))` | 2 [7×2 freed] | S1 charges a keep the analyzer drops here (a fresh call consumed in place): an upper bound |
| B1 · B2 | `(count v)` answered, on `v70k` · on `v5`; `(< 5 (count v70k))` | 1 [3×1] · 0; 0 | S6 by the value; a boolean answers no box |
| B3 | a loop answering its parameter, 3 or n trips, at 70,000 | 0 · 0 | a held name is no box |
| B4 · B5 · B6 | `(defn big [] 100000)` · `(let [x (+ n 70000)] x)` · `(if (< n 5) (+ n 70000) 0)` | 1 [3×1 freed] · 1 [3×1] · 1 [3×1] | S6: a constant, a let's local, a branch |
| B7 | B5 called by name from a defn answering a boolean | 0 | the typed entry takes the long raw |
| C1–C4 | loops carrying a number or nil (a counter, a parameter's number, `nil`) | 0 each | S2 charges only a held name |
| L1 · L2 | `(let [a []] 5)` · `(let [a []] (count (id a)))` | 2 [4×1 freed, 7×1 freed] · 1 [7×1 freed] | S4: the drop's sink; L2 passes its value on and runs none, which S4 charges anyway |
| L3 · L4 | `(let [w (conj v :x)] (count w))` on `v5` · `(let [g (fn …)] (g 1))` | 3 [4×1 freed, 7×1, 8×1] · 1 [4×1] | no drop of a conj's value (not `:fresh`) |

**Measured for ruling (ii), probes 14–16** (2026-12-11 ET, 10:07–10:13 PM; the same pair and box; `bin/vs run` of a
probe calling each definition through a fn value, `(fn [] (f a))`, as `pin!` does, unless marked by name; the readings
`[class count freed]`):

| what | read | what it settles |
| --- | --- | --- |
| `long-add` (§4) at n = 1,000 · 65,537 · 92,683 · 100,000 (answering 499,500 · 2,147,516,416 · 4,295,022,903 · 4,999,950,000) | [3 1 0] · [3 2 1] · [3 1 0] · [3 2 1] | the call shape's row by value (§2.7): a long that fits 32 bits 1; past 32 bits 1 and a freed block for each word outside −1,024..65,535 |
| a loop from 2⁴⁸ answering 2⁴⁸ + 3; one from 4,999,950,000 at 0 and 10 trips | [3 2 1]; [3 2 1] · [3 2 1] | the same row; a wide constant a loop starts from reads none |
| `(let [x (+ n 70000)] x)` at 30,000 · at 4,999,950,000 | [3 1 0] · [3 2 1] | a let's local made raw is raw-result |
| a double loop answering 0.5 · 3.0 · 500.0; the same answering a boolean | [3 2 1] · [3 1 0] · [3 1 0]; 0 | `r.bf`'s block (cached when integral in [0, 4096)) and `num-double`'s |
| `(let [y x] …)` answering `y` at 100,000 | 0 | a let of a parameter answers the parameter's own box: not raw-result |
| a loop from a parameter answering its local at 100,000 · 2,000,000,000 · 3,000,000,000 · 4,999,950,000 | [3 1 0] · [3 1 0] · [5 1 1] · [5 1 1] | a local from a parameter carries the parameter's box past 2³¹, in a keep block: not raw-result, S6 charges it |
| `(if (< n 5) (+ n 70000) v)`, a vector parameter `v`, by name at n = 1 · 9 | [3 1 1] · 0 | a raw number meeting a heap value is boxed in the body: S6 |
| `(+ n 2000000000)` · `(+ n 3000000000)` · `(+ n 4999950000)` at n = 1 | [3 2 1] · [3 3 2] · [3 3 2] | one freed block beyond the call shape's row of each value: the constant's box: the op is a boxed sink (probes 17, 20; §2.4b, what no rule covers) |

**Probe 19, the window's context** (2026-12-11 ET, 10:32–10:33 PM; the same pair and box): the sum loop of
`u7_scope_bookkeeping_test.vs` at n = 1,000, its certificate inferred and checked, read by `pin!` (the call shape's
row subtracted) or by `measure`:

| what | read | what it settles |
| --- | --- | --- |
| `pin!` with a certificate made at load, at top level, before and after the rest | 0 · 0 | the body allocates none |
| `pin!` inside a defn that first infers and checks the certificate (the test's `pinned`), three times | 5 [4 2 2] [5 3 3] each | the lap's own classes, all freed: the context's, not the call's |
| `measure` after inferring alone · after checking alone, in a `let` | [3 1 1] · [3 1 1] | the call shape's box only |
| the conj loop and the loop answering its vector, the same way | 5 · 5, as before | unchanged |

So `measure` repeats its pair of windows until two pairs agree (§2.7).

**Probes 17 and 20, ops in value position** (2026-12-11 ET, 10:41–10:45 PM; the same pair and box). Probe 17 reads each
definition through a fn value with the call shape's row beside it; probe 20 reads each from a driver that calls it
by name and answers nil, so no call shape is in the window:

| what | read | what it settles |
| --- | --- | --- |
| `(+ n K)` at n = 1, K = 65,535 · 65,536 · 70,000 · 10⁶ · 2³⁰ · 2×10⁹ · −2×10⁹, through a fn value | the row · then the row and [3 1 1] for every K past 65,535 | the constant is boxed per call (`cbox_i32`; −2×10⁹ the same) |
| `(< n 2000000000)` · `(< n 70000)` · `(< n 3000000000)`, answering a boolean | [3 1 1] · [3 1 1] · [3 2 2] | a comparison boxes its constant too; a wide one as two words |
| `(< (+ n 2000000000) 0)` · the same with 70,000 · with a `let` of the constant; `(< (inc (+ n 0)) 0)` | [3 2 2] each; 0 | the constant and the sum, each boxed; values in the table cost none |
| loops adding 2×10⁹ or 70,000 a trip, or comparing with 2×10⁹, at 0 · 1 · 10 · 100 trips | 0 each | in a loop, raw: the rung |
| by name from a nil driver: `(+ n 2000000000)` · `(+ n 2147483648)` · `(+ n 70000)` · `(< n 3000000000)` · `(< (+ n 2000000000) 0)` | [3 2 2] · [3 3 3] · [3 2 2] · [3 2 2] · [3 2 2] | the same boxes by name: they are the body's, not the entry's |
| by name: `(* (+ n 70000) (- n 90000))` at 5 · `(+ x 0.5)` at 1.25 | [3 5 5] · [3 3 3] | two constants and three results; a double constant and result |

## 6. Dependencies

| unit | what crosses |
| --- | --- |
| 1 | per definition, its typed core and each binding's U1 table entry (`:name`, `:in-flight`): `cir-of` reads them for `rep` and for the A-normal form. If unit 1 records no typed core, step 5 adds the CIR emission itself |
| 2 | the raw/boxed representation unit 2 makes the rung follow: `rep` `"raw"` must mean the emitted code holds no box, or `^:unboxed` and `^:no-alloc` pins fail |
| 3 | the ownership summary per definition (owned/borrowed/shared per value; what escapes through the result): the static half of `balanced` and the `kept` bound |
| 5 | the fusion certificate's sink node (a CIR node index): `sink-only` |
| 6 | theorem 4, cost soundness, over these rules R1–R12 and the axiom table's meaning; the differential check, which is what ties a CIR to its module (§7 Q3). **`VsM.Bound`'s form**, which unit 7 fixes (U6 table row 7). A bound is per definition and arity. Each component is a `VsM.Lin`: `c0 + Σᵢ coefs[i]·sizes[i]` over the parameters in order, with exact non-negative rationals `VsM.Q` (num, den), and `Lin.at` is its floor, which is exact for an integer count. Components: `blocks` (Σ of `Cost.allocs` over classes 0–14, allocated, not net), `kept` (`Cost.live`, if live is net of the run), `c15` (class 15's bytes, no `Cost` field today) and `sigma` (Σ `Sched.weights`·`Cost.ops`, step 9). Sizes are §2.4's. The form excludes the call shape's box (§7 Q10), THE TALLY's log chunks (§2.4b) and a call that throws (§2.4). Where it does not fit U6's `cost_sound` as written (posted to unit 6 through the coordinator, 10:53 PM ET 2026-12-11; unit 6's to settle):<br>(1) `blocks` and `sigma` bound sums, so a componentwise `CostLe` cannot state them; recommend a `VsM.Within` over the sums.<br>(2) The premise admits a thrown result; recommend requiring `Out.r o = ok v`.<br>(3) U6 charges a box for every long result outside [-1024, 65535], while the machine and these rules charge none for an op the rung consumes (§2.4b). Under that charge `long-add`, whose `^:no-alloc` is proved and whose body measures 0, would be charged 638 boxes at n = 1,000. Recommend charging the box only at an op that is not consumed. |
| 4 | none directly; a σ budget or allocation ceiling as a §4.1 constraint reuses `holds?` |

## 7. Open questions, each with a recommendation

1. **The σ pin's counter — DECIDED 2026-12-14** (C, 11:38 AM ET: write the injector here; "if the spec leaves a design
   choice open, pick the simplest one that makes the test's assertions hold, and write the choice into U7 §7"). The
   choices, each the simplest that holds `u7_sigma_test.vs`'s assertions:
   - **Where σ is counted: the definition's own module.** σ v1 is over a module (`docs/metering.md`); a definition's
     σ bound covers what its emitted module runs. An op's work in the kernel or in a core fn reached by name is not
     metered, so every op row's `:sigma` is 0, and a call costs its callee's certificate's `sigma` bound (no bound, no
     σ bound for the caller).
   - **What is metered: a definition whose certificate bounds σ** (a `cost bound sigma` line): `vs.analyzer/
     cost-sigma-note!` names it, `boot.vs` `$e4_emit` calls `vs.jit-wasm/def-meter!` on its module once it is whole,
     which runs `vs.toolchain.meter/inject`. A module the injector refuses fails the compile, naming the definition
     and the injector's refusal: a σ-certified definition never runs unmetered (C, 3:30 AM ET 2026-12-16: "a refused
     inject must not run silently"; before, `def-meter!` caught the refusal and answered 0, and every σ-certified def
     ran unmetered because the builder's `vs.meter.schedule/s0-v1` read {} — schedule.vs THE TABLES ARE BUILT AS
     BUILDER CODE IS). Certificates are asked for only by a claim or a `{:vs.cost/certs true}`
     namespace (§2.2), so no other program is metered; builder code never is (its records' certificates are made by
     `record-certificate`, which names nothing).
   - **Where meter_left lives: one word a thread.** `ThreadUnsafe_THW_METER` in kernel.wasm (rule 12's per-thread
     word: never shared, holds no value), holding what is spent below 2^63−1, so its zero start is an unlimited meter.
     A linked image gives a host no handle on one module's own global, which metering.md's per-module global would
     need; `vs.core/rt-meter-set!` and `rt-meter-left` are the host's reads.
   - **The rows: two, `sigma/node` and `sigma/entry`.** Every CIR node is charged `sigma/node` (8), and a counted
     loop's trip one more (its test and branch back); the body's root `sigma/entry` (128) once a call. One weight a
     node, not one a kind, because one pin measures it: MEASURED on pair P1 (2026-12-14, `vs.toolchain.meter/profile`
     of the counted long loop `long-add`'s module) a trip is 29 over its 10 charges, the entry's blocks 36 and the
     exit's 15 — so `long-add`'s bound, 184 + 80·n, is over its σ, 51 + 29·n, by the margins the rows' :why name. A
     `:fn` node (one block a capture) and a `:call` node's own instructions are not measured alone; a pin that shows one
     over 8 corrects the row (§2.5), or splits it by kind.
   - **What gets no σ bound:** a loop the rules do not count (R9: a trip costs σ, so its repeating part is no longer 0)
     and self-recursion (R12 solved at 0 only while the bound is 0), as for allocation with a positive trip.
   - **Claims.** `^{:sigma '(<= …)}` is proved against the σ bound like `:alloc` against blocks (`unproved`,
     `claim-fails`); `holds?` reads the blocks bound and so holds no σ claim. `:sink-only` is about allocation, and
     σ terms do not count against it.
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
    **With S1–S6 (2026-12-11 ET):** the result's box is in the model (S6) and the log chunk was the window's (§2.7),
    so `long-add` proves a bound of 1 and measures 1 (H4, §5). That makes `^:no-alloc` on it refused at compile time,
    while `u7_no_alloc_test/a-no-alloc-loop-is-measured-at-zero` (step 5) expects the claim proved and pinned at 0 —
    and most of step 8's rows answer a long or a double (`prim_rows.clj:20–40`). The box is the generic entry's: a
    caller through a fn value reads it (H4, B4–B6), a compiled caller by name takes the long raw (B7). **Open, for the
    coordinator**, two readings: (i) a claim is of the call as callers make it through the generic entry, which is
    what `pin!` measures and `lap!` counts — such rows claim `^{:alloc '(<= 1)}` (and `^:unboxed`, which S6 does not
    break: its row takes no `"box"`), and that test's expectation changes; (ii) a claim is of the body at its typed
    entry — S6 is reported on its own line and `pin!` calls through a compiled caller. Recommend (i): it needs no new
    machinery and keeps `blocks` = what the allocator counts; (ii) needs a typed-entry caller in the harness, which
    exists today only as compiled code.
    **DECIDED (ii), the coordinator, 2026-12-11 ET, verbatim:** "Ruling on Q10: (ii), the claim covers the body only.
    The single block boxed when a long or double comes back through a fn value is the call shape's own cost. It gets
    its own pinned row in the harness, measured once and subtracted, and it is never charged to the callee's claim. So
    step 5's ^:no-alloc test stays at 0 allocations for the body. Unit 2's unboxing work later shrinks the call-shape
    row without invalidating any certificate. Write that row's pin and its subtraction into the harness as part of your
    current step, then carry on with TS-U7.9's next step."
    **Built:** `vs.cost.pin/call-shape`, subtracted by `pin!` and `pin-balanced!` from a raw-result definition (§2.7);
    S6 narrowed to definitions that are not raw-result, in `vs.cost.check` and `vs.cost.infer` alike (§2.4b). No typed
    caller was needed: the row is subtracted from the call through a fn value. Measured (§5, probes 14–16): the row is
    a single block only for a long that fits 32 bits. A long past 32 bits is boxed over its two words (1 and a freed
    block for each word outside −1,024..65,535, so 1 to 3), a double through `r.bf` and `num-double` (1 or 2). The row
    is written as read and each value is pinned against a call (`u7_pin_test.vs`). S6's own row went to 3 to match, since
    the body boxes a number the same way where a raw branch meets a heap one. `long-add` proves `^:no-alloc` and its
    pin reads 0 for the body at n = 0, 1,000 and 100,000 (`u7_pin_test/a-claim-covers-the-body-only`), which is step
    5's expectation.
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
    **DECIDED 2026-12-11 ET**, the coordinator, verbatim: "TS-U7.9: take (a), rows and rules for each construct that
    opens a scope. (b), the kernel receipt, waits until unit 3's ownership work shows which scopes still exist."
    **(a) built the same day:** S1–S6 and seven rows (§2.4b), each pinned; the scope bookkeeping pins green in
    `test/vs/`. Reading the code found what the skeleton guessed wrong: no rule needs the log's growth as a
    coefficient — a steady-state call takes its chunks from the thread's stage (§2.4b) — and the carrying loop's
    classes 3 and 4 are the analyzer's in-place builder, not the tally. (b) is not built.
13. **The balanced pin cannot resolve one call** (§2.7: the census moves by hundreds of blocks with the zero queue).
    Recommend: a kernel receipt of the blocks waiting in the zero queue (a row of `rt-kstat-tally`), subtracted from
    the census; with (b) of Q12 it is one kernel edit and one landing. Until then `balanced` is proved by the checker
    and pinned only against growth.
    **DECIDED 2026-12-11 ET**, the coordinator, verbatim: "Balanced pin: stays at its stated 1,024-block resolution
    for now. Its kernel receipt rides the same probe pair as steps 5–6, not a separate build." The receipt is on that
    pair's change list (§3 step 6).

# U6 — VsM and the meta-theorems (`vsm-model`)

Written 2026-12-11 (ET) from valuescript main `73cc31ba0f2` and replikativ/ansatz `1611f9a4c1705ad8c74dc96625c74a683ed25a72`
(cloned read-only at `/home/user/ext/ansatz`). Every file, line and name below was read this session; what was not is
marked NOT VERIFIED. No number here is an estimate (rule 19). The baselines unit 0 measures are written "unmeasured:
phase 0 receipt": `docs/receipts/2026-12-11-type-system-phase0/` exists and is empty at this writing.

## 0. The unit

VsM is a model of ValueScript inside ansatz's kernel, built the way ansatz models Clojure (CljM), plus what VS has
that Clojure does not: the slab block and its holder count, the scope, the epoch, the cell (atom, volatile, var) and
the host call. Its evaluation answers a value together with a **cost vector** (model steps per operation, blocks
allocated per size class, holds, drops, frees, peak live blocks, materialized scopes) and a **trace** of memory and
host events. Its claims go one way, as CljM's do: the model may decline to answer, never answer wrong. Over it the
unit states and proves the five theorem groups of PLAN §6, has the kernel check them, re-checks them in Lean 4, and
runs the differential check: VsM's evaluation against `vs run` on generated inputs. The unit changes no corpus file,
no analyzer pass and no kernel port, so no step needs a probe pair or a landing.

The plan's row, verbatim (`docs/type-system/PLAN.md` §8):

> | 6 | **VsM and the meta-theorems** in ansatz: type, ownership, rewrite and capability soundness. The differential check over the corpus tests | the theorem groups of §6 checked by ansatz and by Lean 4 | none: correctness |

## 1. What exists today

### 1.1 In ansatz (`/home/user/ext/ansatz`, commit `1611f9a`)

- **CljM's universe.** `src/ansatz/clj_model.clj:37-54`, `ctors`: 16 constructors in an append-only order (`vnil`
  `vbool` `vlong` `vdouble` `vchar` `vstr` `vkw` `vsym` `vcons` `ventry` `vlist` `vlseq` `vvec` `vmap` `vset`
  `vment`). `doc/clojure-semantics.md` says "15"; the code has 16 (`vment`, the map entry, was appended).
- **How a model is written.** As generated `a/defn ^:lean` forms, evaluated by `install-model!`
  (`clj_model.clj:195-202` `model-forms`, `:425-431` `install-model!`). Every op has type `V → … → Option V`; `none` is
  no claim (`clj_model.clj:1-24`, the ns docstring).
- **Recursion on fuel.** `CljM.fix1` … `CljM.fix8`: structural recursion on a `Nat` fuel, `none` when it runs out
  (`clj_model.clj:365-405`); adequacy is `CljM.fix<k>.induct` (`src/ansatz/clj_model/recursion.clj:1-25`).
- **The translator.** `src/ansatz/clj_model/translate.clj:1-39`: Clojure source → one Lean function per Clojure
  function (a shallow embedding), A-normal form, `Option.bind` per call, refusals as
  `{:kind :clj/refused :reason r :form f}`. Refused: interop, mutable state, `try`, `eval`, protocols, regexes, side
  effects (`doc/clojure-model-contract.md:297-321`, "Refused forms").
- **The differential check.** `src/ansatz/clj_check.clj:629-639` `model-verdict` (`:agree` `:throws` `:no-claim`
  `:model-bug` `:resource`), `:706` `check-model!`; generated inputs at `:546` `random-edn`, `:601` `gen-edn-inputs`.
- **The surface.** `src/ansatz/core.clj:4044` `inductive` (`:in Prop` for a predicate, `:indices` for a family; Prop
  inductives are used in `test/ansatz/examples_test.clj:687-693`), `:3724` `defn`, `:3965-3970` `theorem` (`[name params
  prop & tactics]`), `:3256` `prove-theorem`. Statements use `(forall [x T, …] P)`, `(=> A B)`, `And`, `Not`,
  `(Exists (fn [x :- T] P))` (`test/ansatz/elab_expected_type_test.clj:47`).
- **How an unproved theorem is marked.** The tactic `(sorry)` (or `(admit)`, or the term `sorry`) closes a goal with
  Lean's `sorryAx` (`core.clj:1329-1332`) and prints `warning: declaration uses \`sorry\`: <name>`
  (`core.clj:1769-1775` `warn-if-uses-sorry!`). `sorryAx` then appears under `:axioms :other` of the trust report
  (`src/ansatz/clj_model/proof.clj:446-470`, `standard-axioms` = `propext` `Quot.sound` `Classical.choice`), and in the
  `:axioms` of a Lean export (`test/ansatz/tactic/sorry_test.clj:52-55`). A theorem is proved exactly when its trust
  report's `:other` is empty.
- **The Lean 4 re-check.** `src/ansatz/export/writer.clj:396-403` `write-closure!` writes a constant's closure as
  lean4export NDJSON and returns `:axioms` and `:non-safe`; `tools/lean-replay` (Lean `v4.33.1`, its `lean-toolchain`)
  replays it in Lean's kernel (`doc/kernel-validation.md:122-170`).
- **The kernel.** Java, `src-java/` (9,339 lines of `.java`, `wc -l` this session); built by `clj -T:build javac`
  into `classes/` (`build.clj:22-28`), which `deps.edn` puts on the classpath (`:paths ["src" "classes" "resources"]`).
  Runtime deps from Maven: Clojure 1.12.0, data.json, persistent-sorted-set 0.5.144, boring 0.1.27, konserve 0.9.398,
  hasch 0.4.104, core.cache 1.1.234 (`deps.edn:3-22`). Tests: `clj -M:test` (cognitect test-runner, `deps.edn:57-65`).
  Licence Apache-2.0 (`LICENSE`, `NOTICE`); `modules/clj-core` is EPL-1.0 and is not needed.

### 1.2 In valuescript

- **THE TALLY**, the events VsM models (`docs/memory-model.md:204-325`): the writer holds what it stores and drops
  what it lets go; a count reaching zero only queues the block under the epoch; the flush frees it only while its count
  is still zero, then drops its children; a lost CAS frees its own log; every fn body and loop iteration is a scope, a
  let opens none (L24, `:234-240`); a scope's toss frees what it logged and no holder took; no scope open is the run's
  scope (RUN-KEPT, `:279-284`). The kernel's entries: `src/vs/kernel/wasm/tally.vs:1665` `tally_hold`, `:1891`
  `tally_retire`, `:1922` `tally_drop`, `:1946` `tally_store`, `:2001` `tally_permanent`, `:3019` `tally_atom_cas`,
  `:3184` `tally_scope_open`, `:3710` `tally_release`, `:3964` `tally_scope_toss`, `:4126` `tally_scope_close`. A scope
  materializes its record and log only when something is logged (`tally.vs:3196-3199` `tl_scope_mat_cur`).
- **The model's points 1–6** (`docs/memory-model.md:42-75`): values are trees of blocks, an update path-copies; a
  small value lives inline in its slot, anything else is its own block (point 1); a won CAS advances the epoch exactly
  once (point 3); a free forgets the blob (point 6).
- **The cost schedule σ** (`docs/metering.md:14-24`): S0 per wasm operator, S1 variable operators (rate 0 in v1), S2
  per call and frame, S3 host imports (uncalibrated). σ is defined over **wasm operators**, not source forms; σ v1
  equals wasmtime 45 fuel (`metering.md:196-210`). `src/vs/meter/schedule.vs:241` `cost`, `:254` `frame-bytes`. The
  injector `vs.toolchain.meter` that would meter a run is **not in the tree** (grep finds the name only in
  `src/vs/meter/schedule.vs` and `docs/metering.md`), so no instrument here measures a run's σ counter today.
- **The memory instruments.** `src/vs/memstat.vs:34` `class-count` 16; `:126-137` `lap!` (allocations and frees per
  class 0–14 since the last lap, then class 15's grown / shrunk bytes); `:139-147` `lap-bytes`; `:90-105` `tally`
  (`:counters` = holds drops zeros taken freed overflow unheld lost-attempt-frees unknown-kinds made-counted forgotten
  flush-rounds 0 queue-entries). There is no peak-live counter (`classes` reports live blocks now, `:57-65`).
- **Number boxes.** A long in i32 range is boxed by `cbox_i32` (`src/vs/kernel/wasm/program_runtime.vs:21809-21816`):
  values in [-1024, 65535] past the small range come from a permanent wide table, others through a per-thread memo that
  may allocate; outside i32 range `mk_lng` uses a cache up to 2^53 or a fresh LONG box (`program_runtime.vs:3105-3112`).
  So whether a long result allocates is decided by its value and by memo state.
- **The value kinds.** `src/vs/interop.vs:266-342` `class-name-of` enumerates every kind a VS value can be: nil, var,
  namespace, tuple, reduced, typed host value (ex-info, deftype map), struct, map (sorted, delay, array map, hash map),
  boolean, BigInt, Ratio, BigDecimal, Long / Double, keyword, symbol, char, string, Java array, map entry, vector, set
  (sorted, hash), cons, list, lazy seq, fn, regex, ref, agent, atom, volatile. The slab type bytes: `src/vs/core.vs:442-447`
  (0xED map, 0x16 array map, 0x12 vector, 0xEE set, 0x13 list, 0x1A struct, ≥ 0x40 deftype). The binary leaf:
  `program_runtime.vs:94698` `bin_new`.
- **The two semantic models.** A user namespace gets Clojure's numbers (ratio for `(/ 1 3)`, a long overflow throws);
  a namespace marked `{:vs/lang true}` keeps JavaScript's (a division is a double, `count` / `subs` in bytes, 32-bit bit
  operations) (`docs/semantics.md:6-20`). **All thirteen corpus files are language namespaces** (each `ns` form carries
  `{:vs/lang true}`: `reader.vs`, `ir.vs:53`, `analyzer_scope.vs`, `macros.vs:65`, `analyzer.vs`, `core.vs`,
  `jit/wasm_numtype.vs:51`, `jit/wasm_builder.vs`, `jit_wasm.vs`, `jit/runtime_abi.vs`, `compiler_utils.vs`,
  `wasm/backend.vs:44`, `wasm/encode.vs`; corpus list `docs/build.md:171-176`). Transients, atoms, volatiles:
  `docs/semantics.md:195-216`, `:218-302`, `:304-316` (`vswap!` is a CAS swap).
- **Capabilities.** `src/vs/cap.vs:14` `capabilities` (name → descriptor); `src/vs/host.vs:197` `check-world!`;
  `host.vs:956-975` `proc-run` / `proc-spawn` / `proc-wait` (the `:proc` op family, native host only).
- **Vendoring.** `deps.edn:44-52`: `:cohost/vendor-tool` and the `eve/eve` entry (`:git/url`, `:git/sha`, `:dest`,
  `:paths`, `:version`); `vendor/eve/PIN` (header: `lib`, `repo`, `commit`, `version`, then one git blob id per file);
  the procedure `docs/build.md:208-226`, run by `scripts/vendor.py` (Python, an existing tool; CLAUDE.md: the bash and
  Python in `scripts/` are being removed and none is added).
- **Precedents for a JVM leg in the tree.** `src/hosts/jvm/deps.edn` (a Clojure 1.12.0 JVM host with Maven deps);
  `test/eve-kernel/jvm_ref.clj` and `test/xfail/eve-migration/differential/{record.vs,replay.clj}` (a `.vs` program
  records, a `.clj` program replays and diffs). `scripts/known-gaps:62-80` counts `_test.clj` files under `test/xfail/`;
  `vs test` walks only `*.vs` and `*.cljs` (`src/vs/main/test.vs:115-122`).
- **Records.** `records/<ns>/<name>/record` carries `name`, `source`, `span` (e.g. `records/vs.core/-atom%3f/record`),
  which locate a definition's source for the translator.
- **The tier runners.** `docs/maintenance.md:16-22` (tier 2: `scripts/gate-battery`, `scripts/host-smoke`; tier 3:
  `scripts/tier3`), all bash; `:131-141` "Kept outside the tiers, run when their leg changes" lists `.vs` checks run on
  demand. `toolchain/pins.tsv:20`: `javac >= 21`.

## 2. Interfaces

Owner of everything here: unit 6. Kernel names are in the `VsM.` namespace of the ansatz environment; Clojure
namespaces are under `src/vsm/src/vsm/`; `.vs` tooling is under `src/vs/toolchain/` and `toolchain/`.

### 2.1 Files the unit adds

| path | what | language |
| --- | --- | --- |
| `vendor/ansatz/` + `vendor/ansatz/PIN` | ansatz at `1611f9a…`: `src`, `src-java`, `resources`, `tools/lean-replay`, `deps.edn`, `build.clj`, `LICENSE`, `NOTICE` | upstream |
| `deps.edn` `:cohost/vendor` | `replikativ/ansatz {:git/url "https://github.com/replikativ/ansatz" :git/sha "1611f9a4c1705ad8c74dc96625c74a683ed25a72" :dest "vendor/ansatz" :paths ["src" "src-java" "resources" "tools/lean-replay" "deps.edn" "build.clj" "LICENSE" "NOTICE"]}` | EDN |
| `.gitignore` | `vendor/ansatz/classes/` (javac output, never tracked) | — |
| `src/vsm/deps.edn` | `{:paths ["src"] :deps {replikativ/ansatz {:local/root "../../vendor/ansatz"}}}`, aliases `:test` (test-runner over `../../test/xfail/type-system/u6`, later `../../test/vsm`), `:check` (`-m vsm.differential`), `:export` (`-m vsm.export`) | EDN |
| `src/vsm/src/vsm/model.clj` | the universe, heap, cost, events, syntax, program, grant (§2.2); `install!` | Clojure (ansatz forms) |
| `src/vsm/src/vsm/eval.clj` | `VsM.eval`, its op helpers, `VsM.evalClosed`, `VsM.answerOf`, `VsM.observe`; `run` (compiled runtime over EDN terms, §2.4) | Clojure (ansatz forms) |
| `src/vsm/src/vsm/typing.clj` | the judgments of §2.3 | Clojure (ansatz forms) |
| `src/vsm/src/vsm/theorems.clj` | the five groups (§2.5) and their proofs; `install!`; `rule-constructors` (the `VsM.Rule` constructor names, in order) | Clojure (ansatz forms) |
| `src/vsm/src/vsm/terms.clj` | EDN term → kernel term (`edn->E`, `edn->V`) and → surface form (`edn->form`), mechanical, no semantics | Clojure |
| `src/vsm/src/vsm/differential.clj` | the JVM side of the check (§2.6) | Clojure |
| `src/vsm/src/vsm/export.clj` | `write-closure!` of the theorem closure for `tools/lean-replay` | Clojure |
| `src/vsm/rows.edn` | the differential rows (§2.6) | EDN |
| `src/vs/toolchain/vsm_translate.vs` | `vs.toolchain.vsm-translate`: VS source → VsM term EDN, with named refusals | `.vs` |
| `src/vs/toolchain/vsm_observe.vs` | `vs.toolchain.vsm-observe`: `observe` runs one call and reports value, allocations, tally counters | `.vs` |
| `src/vs/toolchain/vsm_check.vs` | `vs.toolchain.vsm-check`: `check-rows`, `verdict-line`, `scope-allowance`, `census` | `.vs` |
| `toolchain/vsm-check.vs` | the driver script over `vs.toolchain.vsm-check` (as `toolchain/check-build-twice.vs` is over `vs.toolchain.build-twice`): rows → observer runs → JVM checker → one verdict line | `.vs` |

None of these is a corpus file (`docs/build.md:171-176`) or a kernel port, so all of them move on the fast loop or
outside the compiler entirely.

### 2.2 The universe and the evaluation relation (in ansatz's surface syntax)

Constructor order is append-only for every inductive below, as CljM's is (`clj_model.clj:33-34`).

```clojure
(a/inductive VsM.Mode [] (user) (lang))          ; docs/semantics.md:6-20 — the corpus is all `lang`

;; A SLOT: what a variable, a collection element or a cell holds. Inline, or a reference to a block
;; (docs/memory-model.md:44-47, model point 1). Keywords and symbols are interned and RUN-KEPT
;; (memory-model.md:262-266), so they are modelled inline.
(a/inductive VsM.V []
  (vnil) (vbool [b Bool]) (vlong [i Int]) (vdouble [f Float]) (vchar [c Char])
  (vkw [s String]) (vsym [s String]) (vref [l Nat]))

;; A BLOCK's content, one constructor per kind of interop.vs:266-342 that the subset needs.
(a/inductive VsM.B []
  (bstr [s String])                                   ; STRING_LEAF
  (bbin [bytes (List Nat)])                           ; binary leaf (program_runtime.vs bin_new)
  (bbox [v VsM.V])                                    ; a number box: a long / double not inline (cbox_i32, mk_lng)
  (bexact [kind Nat] [n Int] [d Int])                 ; BigInt 0 · Ratio 1 · BigDecimal 2 (n unscaled, d scale)
  (bvec [items (List VsM.V)])                         ; 0x12 vector, and the tuple (one struct block)
  (bmap [array Bool] [entries (List (Prod VsM.V VsM.V))]) ; 0x16 array map (insertion order) · 0xED HAMT
  (bset [items (List VsM.V)])                         ; 0xEE
  (blist [items (List VsM.V)])                        ; 0x13
  (bcons [h VsM.V] [t VsM.V])                         ; Cons
  (bentry [k VsM.V] [v VsM.V])                        ; MapEntry
  (blazy [thunk (Option (Prod Nat (List VsM.V)))] [v VsM.V]) ; unrealized: code + captures; realized: v
  (bfn [code Nat] [caps (List VsM.V)])                ; a closure
  (bcell [kind Nat] [v VsM.V])                        ; atom 0 · volatile 1 · var 2 (semantics.md: every place is an atom)
  (btrans [kind Nat] [live Bool] [items (List VsM.V)]); transient vector 0 · map 1 · set 2; live=false after persistent!
  (bstruct [type String] [fields (List VsM.V)])       ; deftype / defrecord / ex-info
  (breduced [v VsM.V]))                               ; Reduced

(a/inductive VsM.St [] (live) (queued [epoch Nat]) (freed))
(a/structure VsM.Cell [] (blk VsM.B) (cls Nat) (holders Nat) (st VsM.St) (kept Bool)) ; kept = RUN-KEPT
(a/structure VsM.Heap []
  (cells (List (Prod Nat VsM.Cell)))   ; location → cell
  (next Nat) (epoch Nat)
  (scopes (List (List Nat))))           ; the scope stack, innermost first; each a log of locations

;; The cost vector. `ops` counts model steps per VsM.Op index (the time component, §7 Q6);
;; `allocs` is blocks per size class 0..15 (vs.memstat class-count).
(a/structure VsM.Cost []
  (ops (List Nat)) (allocs (List Nat)) (holds Nat) (drops Nat) (frees Nat)
  (live Nat) (peak Nat) (scopes Nat))

(a/inductive VsM.Ev []
  (alloc [l Nat] [cls Nat]) (hold [l Nat]) (drop [l Nat]) (queue [l Nat] [epoch Nat])
  (free [l Nat] [count Nat]) (scopeOpen [d Nat]) (scopeClose [d Nat]) (casWon [l Nat] [epoch Nat])
  (host [cap String] [op String] [args (List CljM.V)])   ; theorem 5's events
  (evalIn [ceiling (List String)]))                       ; an eval / load-string / resolve under a ceiling

(a/inductive VsM.R [] (ok [v VsM.V]) (thrown [v VsM.V]))
(a/structure VsM.Out [] (r VsM.R) (heap VsM.Heap) (cost VsM.Cost) (trace (List VsM.Ev)))

;; The answer. `done` is a claim; the other three are not, except that `stuck` is what theorem 1 rules out.
(a/inductive VsM.Ans []
  (timeout [tr (List VsM.Ev)])                 ; fuel ran out: no claim
  (noclaim [why String] [tr (List VsM.Ev)])    ; not modelled (an op, spawn, a host oracle with no answer)
  (stuck [cls String] [tr (List VsM.Ev)])      ; a runtime type error: VS throws `cls` (ClassCastException …)
  (done [o VsM.Out]))

(a/inductive VsM.Op [] …)  ; primitive operations, append-only; the initial set is the phase-0 census's VsM row (§3 step 0)

;; The syntax: a DEEP embedding, de Bruijn locals (§7 Q1 says why not CljM's shallow one).
(a/inductive VsM.E []
  (lit [v VsM.V]) (loc [i Nat]) (glob [name String])
  (let1 [e VsM.E] [body VsM.E]) (if1 [c VsM.E] [t VsM.E] [f VsM.E]) (seq2 [a VsM.E] [b VsM.E])
  (lam [code Nat] [arity Nat] [caps (List Nat)]) (app [f VsM.E] [args (List VsM.E)])
  (prim [op VsM.Op] [args (List VsM.E)])
  (loop1 [inits (List VsM.E)] [body VsM.E]) (recur1 [args (List VsM.E)])
  (throw1 [e VsM.E]) (try1 [body VsM.E] [handler VsM.E])
  (host [cap String] [op String] [args (List VsM.E)])
  (evalf [form VsM.E]) (resolve [name VsM.E])
  (cast [t Nat] [e VsM.E]))                     ; the checked `Any` boundary (PLAN §6 theorem 1); t indexes VsM.Ty

(a/structure VsM.Prog [] (mode VsM.Mode) (code (List (Prod Nat VsM.E))) (vars (List (Prod String VsM.V))))
(a/inductive VsM.Constraint [] (pathPrefix [cap String] [prefix String]) (hostIn [cap String] [hosts (List String)]))
(a/structure VsM.Grant [] (caps (List String)) (constraints (List VsM.Constraint)))  ; names from vs.cap/capabilities
(a/structure VsM.Host [] (answer (=> String String (List CljM.V) (Option CljM.V))))   ; the host oracle
(a/structure VsM.Sched [] (weights (List Nat)))                                     ; σ̂ per VsM.Op (§7 Q6)

;; The evaluator: structural on the fuel n, as CljM.fix<k> (clj_model.clj:365-405).
;; VsM.eval : VsM.Prog → VsM.Grant → VsM.Host → VsM.Sched → Nat → (List VsM.V) → VsM.E → VsM.Heap → VsM.Ans
```

What `VsM.eval` must do, each rule with its source:

- **Scopes.** `app` of a closure and each `loop1` iteration push a scope and pop it with the value (L24,
  `memory-model.md:234-240`); `let1` pushes none. A scope's log records what was allocated in it; the pop keeps the
  value into the parent and frees each logged block no holder took (the toss). A materialized scope adds 1 to
  `Cost.scopes` (`tally.vs:3196-3199`). With the scope stack empty the run's scope keeps what it reads (RUN-KEPT).
- **Holds and drops.** A store of a reference into a block or a cell is a `hold` (count + 1); a replaced element or
  version is a `drop`; a count reaching 0 is `queue` at the current epoch; the flush at a toss frees a queued block whose
  count is still 0 and then drops its children (`memory-model.md:209-224`). A `casWon` advances the epoch once.
- **Numbers.** `vlong` results inside the permanent box range [-1024, 65535] (`program_runtime.vs:21809-21816`) cost
  nothing; any other long result is charged one `bbox` allocation (an upper bound: the memo and the 2^53 cache can only
  answer without allocating). `user` mode: long overflow is `thrown` ArithmeticException, `/` of longs is a Ratio
  `bexact` when it does not divide. `lang` mode: `/` is a double (`semantics.md:6-20`).
- **Allocation classes.** `VsM.layout : VsM.B → List Nat` gives the classes a block's build allocates (a vector of n
  items is more than one block in the kernel: a root, its trie and its tail), and `VsM.pathCopy` the classes an update
  allocates. Each is read from the kernel's layout code (vec.vs, hamt.vs) in step 3 and pinned by the differential
  check against `vs.memstat/lap!`. NOT VERIFIED here: the exact layouts; this spec names the functions only.
- **Host calls.** `host cap op args` appends `(VsM.Ev.host cap op deep-args)` to the trace and answers what the
  oracle `VsM.Host.answer` answers; no answer is `noclaim`. The evaluator does **not** check the grant: theorem 5 is
  that well-typed programs never leave it.
- **`eval`, `load-string`, the resolvers.** `evalf` decodes the form value with `VsM.formToE`, appends
  `(VsM.Ev.evalIn ceiling)`, computes `VsM.rowOf` of the decoded term (an executable mirror of unit 4's runtime check)
  and, when the row is within the ceiling in force, evaluates it under that ceiling; otherwise it throws the refusal
  by name (PLAN §4.1, §9 point 6). `resolve` answers a Var only when its published row is within the ceiling.
- **Deep values.** `VsM.observe : VsM.Heap → VsM.V → Option CljM.V` reads a slot as a location-free value in CljM's
  universe (so CljM's `cljv->edn` / `strict=` compare it); a fn, a cell or an unrealized lazy seq answers `none`.
  `VsM.Obs` is (result as `Option CljM.V`, thrown?, the host events) of an answer.
- **Out of the model in this unit** (answer `noclaim` with a reason): `future` / `spawn` / `pmap` (concurrency), sorted
  collections, regexes, Java interop, protocols and multimethods — unless the phase-0 census puts one in the corpus's
  subset, in which case step 0 adds it to the change list before step 3 starts.

### 2.3 The judgments the theorems speak of (`vsm.typing`)

```clojure
(a/inductive VsM.Own [] (owned) (borrowed) (shared))        ; PLAN §4: ESC's LOCAL / READ-SINK / SHARED as types
(a/structure VsM.Row [] (alloc Bool) (reads Bool) (writes Bool) (throws Bool) (io Bool) (spawns Bool)
                        (caps (List String)))                ; PLAN §4 effect rows + §4.1 capability labels
(a/inductive VsM.Ty []                                       ; P3 §5.2's :name set + PLAN §4's class / row types
  (tlong) (tdouble) (tbool) (tchar) (tkw) (tnil) (trun) (tnilOr [t VsM.Ty]) (tunion [a VsM.Ty] [b VsM.Ty])
  (ttuple [ts (List VsM.Ty)]) (tnamed [fields (List (Prod String VsM.Ty))]) (tstruct [name String] [fields (List VsM.Ty)])
  (tvec [t VsM.Ty]) (tmap [k VsM.Ty] [v VsM.Ty]) (tset [t VsM.Ty]) (tseq [t VsM.Ty])
  (tfn [args (List VsM.Ty)] [eff VsM.Row] [ret VsM.Ty]) (tcell [t VsM.Ty]) (tany))
;; VsM.Ctx := List (Prod VsM.Ty VsM.Own)
```

| name | type | meaning |
| --- | --- | --- |
| `VsM.ProgOk` | `VsM.Prog → Prop` | every code entry and var is typed |
| `VsM.HasType` | `Prog → Ctx → E → Ty → Row → Prop` | the declarative mirror of units 1 and 3's rules (inductive, `:in Prop`) |
| `VsM.ValTy` / `VsM.EnvTy` | `Heap → V → Ty → Prop` / `Heap → List V → Ctx → Prop` | a slot / an environment has a type in a heap |
| `VsM.HeapOk` | `Heap → Prop` | every live cell's content is typed; no live block references a freed one |
| `VsM.OutTy` | `Out → Ty → Row → Prop` | `ok v` with `ValTy`, or `thrown` only if the row throws |
| `VsM.TallyInv` | `Heap → Prop` | each live block's `holders` equals its counted holders (blocks, cells, scopes); a queued block has 0 |
| `VsM.NoFreeWhileHeld` | `List Ev → Prop` | every `free l c` has `c = 0` and no later event names `l` before a new `alloc l` |
| `VsM.Balanced` | `Heap → Out → Prop` | every block live in the output heap and not in the input heap is reachable from the result, a var or a cell |
| `VsM.RowWithin` / `VsM.TraceWithin` | `Row → Grant → Prop` / `Grant → List Ev → Prop` | caps ⊆ grant; every `host` event's cap is granted and meets its constraints; every `evalIn` ceiling ⊆ the grant |
| `VsM.Bound`, `VsM.Bound.at` | structure; `Bound → Sched → List Nat → Cost` | an AARA-style bound per component as a function of input sizes (unit 7 fixes its form) |
| `VsM.HasCost` | `Prog → Ctx → E → Bound → Prop` | the resource judgment |
| `VsM.sizes`, `VsM.CostLe` | `Heap → List V → List Nat`; `Cost → Cost → Prop` | input sizes; componentwise ≤ |
| `VsM.Rule`, `VsM.RuleApplies`, `VsM.applyRule` | inductive `(unbox) (neverBuild) (reuse) (fuseMapMap) (fuseMapFilter) (fuseCat) (fuseTake) (intoSink)`; `Prog → Ctx → Rule → E → Prop`; `Rule → E → E` | the rewrites of PLAN §5–6 |
| `VsM.Equiv` | `Prog → Ctx → E → E → Prop` | for every typed environment, heap, grant, oracle and schedule: whenever one side answers `done`, the other answers `done` at some fuel with the same `VsM.Obs`, and neither is `stuck` |

### 2.4 The term encoding (between the `.vs` translator and the JVM)

One EDN vector per constructor, keyword head = constructor name: `[:lit [:vlong 1]]`, `[:loc 0]`,
`[:prim :add [[:loc 0] [:lit [:vlong 1]]]]`, `[:lam 7 1 [0]]`, `[:host "wasi:cli/environment" "get" [...]]`. A program
is `{:mode :user|:lang :code {7 <term> …} :vars {"ns/name" <slot> …} :entry <term>}`. `vsm.terms/edn->E` decodes one
into a kernel term and `vsm.terms/edn->form` into the surface form a statement can quote. `vsm.eval/run` takes
`{:prog … :grant {:caps [...] :constraints [...]} :host {"<cap>/<op>" <edn answer> …} :fuel n}` and answers
`{:ans :done|:timeout|:noclaim|:stuck :value <edn> :thrown <class> :class <class, for :stuck> :why <string, for
:noclaim> :cost {:ops [...] :allocs [16 numbers] :holds :drops :frees :live :peak :scopes} :trace [{:ev :host :cap
"…" :op "…" :args [...]} {:ev :alloc :l n :cls c} …]}`. `VsM.evalClosed : VsM.Mode → Nat → VsM.E → VsM.Ans` is
`VsM.eval` with the empty program, grant, oracle and heap and the unit schedule; `VsM.answerOf : VsM.Ans → Option
CljM.V` is the observed `ok` value of a `done` answer, `none` otherwise. Together they let a test state a closed
evaluation as a kernel equation and close it by `rfl`.

The translator: `vs.toolchain.vsm-translate/translate-form [form opts]` and `translate-def [qualified-symbol]` answer
`{:term <program> :source "<path>"}` or `{:refused {:reason <keyword> :form <form>}}`, exactly one of the two; the
reasons are CljM's where they mean the same (`:interop` `:regex` `:dispatch` `:unmodelled-fn` …,
`doc/clojure-model-contract.md:297-321`) plus `:spawn`.

### 2.5 The five theorem groups (statements; proofs are the unit's work)

Until proved, each is written with the tactic `(sorry)`; ansatz then warns and lists `sorryAx` in the trust report's
`:axioms :other` (§1.1). The tests (§4) restate each statement and close it with `(exact VsM.<name>)`, so a statement
cannot be weakened without the test going red, and require `:other` empty.

```clojure
;; 1. Type soundness: a well-typed program is never stuck, and what it answers has its type.
(a/theorem VsM.type_sound
  [p :- VsM.Prog, g :- VsM.Grant, h :- VsM.Host, s :- VsM.Sched, n :- Nat, G :- VsM.Ctx, e :- VsM.E,
   t :- VsM.Ty, r :- VsM.Row, env :- (List VsM.V), H :- VsM.Heap,
   hp :- (VsM.ProgOk p), ht :- (VsM.HasType p G e t r), he :- (VsM.EnvTy H env G), hh :- (VsM.HeapOk H)]
  (And (forall [c String, tr (List VsM.Ev)] (Not (= (VsM.eval p g h s n env e H) (VsM.Ans.stuck c tr))))
       (forall [o VsM.Out] (=> (= (VsM.eval p g h s n env e H) (VsM.Ans.done o)) (VsM.OutTy o t r))))
  (sorry))

;; 2. Ownership soundness: the tally's invariant is kept, nothing is freed while held, nothing leaks;
;;    and an owned value updated in place is not observable (the reuse rule's instance).
(a/theorem VsM.ownership_sound
  [p :- VsM.Prog, g :- VsM.Grant, h :- VsM.Host, s :- VsM.Sched, n :- Nat, G :- VsM.Ctx, e :- VsM.E,
   t :- VsM.Ty, r :- VsM.Row, env :- (List VsM.V), H :- VsM.Heap,
   hp :- (VsM.ProgOk p), ht :- (VsM.HasType p G e t r), he :- (VsM.EnvTy H env G), hh :- (VsM.HeapOk H),
   hi :- (VsM.TallyInv H)]
  (forall [o VsM.Out]
    (=> (= (VsM.eval p g h s n env e H) (VsM.Ans.done o))
        (And (VsM.TallyInv (VsM.Out.heap o))
             (And (VsM.NoFreeWhileHeld (VsM.Out.trace o)) (VsM.Balanced H o)))))
  (sorry))

(a/theorem VsM.owned_update_unobservable
  [p :- VsM.Prog, G :- VsM.Ctx, e :- VsM.E,
   hp :- (VsM.ProgOk p), ha :- (VsM.RuleApplies p G VsM.Rule.reuse e)]
  (VsM.Equiv p G e (VsM.applyRule VsM.Rule.reuse e))
  (sorry))

;; 3. Rewrite soundness: every rule, where it applies, keeps the program's meaning.
(a/theorem VsM.rewrite_sound
  [p :- VsM.Prog, G :- VsM.Ctx, q :- VsM.Rule, e :- VsM.E,
   hp :- (VsM.ProgOk p), ha :- (VsM.RuleApplies p G q e)]
  (VsM.Equiv p G e (VsM.applyRule q e))
  (sorry))

;; 4. Cost soundness: an L1 cost annotation bounds the cost vector of every run, for every schedule.
(a/theorem VsM.cost_sound
  [p :- VsM.Prog, g :- VsM.Grant, h :- VsM.Host, s :- VsM.Sched, n :- Nat, G :- VsM.Ctx, e :- VsM.E,
   t :- VsM.Ty, r :- VsM.Row, b :- VsM.Bound, env :- (List VsM.V), H :- VsM.Heap,
   hp :- (VsM.ProgOk p), ht :- (VsM.HasType p G e t r), hc :- (VsM.HasCost p G e b),
   he :- (VsM.EnvTy H env G), hh :- (VsM.HeapOk H)]
  (forall [o VsM.Out]
    (=> (= (VsM.eval p g h s n env e H) (VsM.Ans.done o))
        (VsM.CostLe (VsM.Out.cost o) (VsM.Bound.at b s (VsM.sizes H env)))))
  (sorry))

;; 5. Capability safety: whatever the run's end (done, thrown, out of fuel), its trace stays inside the grant,
;;    through eval and by-name resolution included.
(a/theorem VsM.capability_safe
  [p :- VsM.Prog, g :- VsM.Grant, h :- VsM.Host, s :- VsM.Sched, n :- Nat, G :- VsM.Ctx, e :- VsM.E,
   t :- VsM.Ty, r :- VsM.Row, env :- (List VsM.V), H :- VsM.Heap,
   hp :- (VsM.ProgOk p), ht :- (VsM.HasType p G e t r), hw :- (VsM.RowWithin r g),
   he :- (VsM.EnvTy H env G), hh :- (VsM.HeapOk H)]
  (VsM.TraceWithin g (VsM.Ans.trace (VsM.eval p g h s n env e H)))
  (sorry))
```

`VsM.Ans.trace` answers `tr` of `timeout` / `noclaim` / `stuck` and `(VsM.Out.trace o)` of `done o`, so theorem 5
covers a run that never finishes. Cost soundness is stated for every `VsM.Sched`, so a measured σ̂ table instantiates
it without re-proving (§7 Q6).

### 2.6 The differential check

- **Rows** (`src/vsm/rows.edn`), one per definition or form: `{:def "vs.core/smoke-c" :params [] :runs 1
  :max-no-claim 0.0}` names a corpus definition; `{:form (fn [x y] (+ x y)) :params [[x :long] [y :long]] :runs 40
  :max-no-claim 0.0}` carries its own source. The kinds and edge values follow ansatz's (`clj_check.clj:546-617`), plus
  VS's: longs at the box-range edges (-1025, -1024, 65535, 65536, 2^31, 2^53), strings past 10,216 bytes
  (`semantics.md:234`). `:mutant <keyword>` selects a deliberately wrong model (below).
- **The VS side.** `vs.toolchain.vsm-observe/observe [f args]` takes a fn value or a fully qualified symbol and an
  argument vector, laps `vs.memstat/lap!` around the call, and answers `{:result {:ok <edn>} | {:thrown "<class>"
  :message "…"} :allocs [16 numbers] :c15 [grown shrunk] :tally {:holds n :drops n :freed n}}`. The driver writes one
  small program per row (`(ns vsm-obs (:require [<ns>] [vs.toolchain.vsm-observe :as o])) (prn (o/observe '<def>
  <args>))`, or the row's form in place of the symbol) and runs it with `bin/vs run`, one process a row (as
  `test/xfail/eve-migration/differential/record.vs` runs one row a process). `vs.toolchain.vsm-check/scope-allowance`
  measures the 16 class counts one materialized scope allocates (a fn body that logs one block, lapped, minus the
  block). The translator `vs.toolchain.vsm-translate/translate-def` reads the def's source span from its record
  (`records/<ns>/<name>/record`, `source` and `span`) and emits its term (§2.4); `translate-form` takes a form.
- **The JVM side.** `vsm.differential/check-row` evaluates the translated program on the same arguments with
  `vsm.eval/run` and classifies each call as ansatz does (`clj_check.clj:629-639`): `:agree` (`done ok`, equal under
  CljM's `strict=` after `VsM.observe`), `:throws` (model `thrown`, VS throws the same class), `:no-claim`
  (`timeout` / `noclaim`), `:model-bug` (anything else, including `stuck` where VS answered), `:resource`. Then the
  cost verdict: `:cost-bug` when a measured class count exceeds the model's (`lap!` classes 0–14 against `Cost.allocs`
  plus the measured per-scope allowance of §5) — the cost claim is one-directional too, an upper bound. Holds and drops
  are reported, not gated, until step 5's first measurement shows how the kernel's counters line up with the model's.
- **The driver.** `vs.toolchain.vsm-check/check-rows [rows]` runs every row (observer under `bin/vs run`, the JVM side
  through `vs.host/proc-run` [`clojure` `-M:check` …] with `:cwd "src/vsm"`) and answers `{:rows :agree :throws
  :no-claim :model-bug :cost-bug :resource :model-bugs [...] :cost-bugs [...] :over-no-claim [...]}`; `verdict-line`
  renders it; `toolchain/vsm-check.vs <rows.edn>` prints that line:
  `VSM-DIFF: rows <n> agree <a> throws <t> no-claim <c> model-bug <m> cost-bug <k> resource <r>`; exit 0 iff
  `model-bug` and `cost-bug` are 0, `agree` > 0 and every row is within its `:max-no-claim`. `:mutant` on a row runs a
  deliberately wrong model (e.g. `:add-off-by-one`), which must read `model-bug > 0`: the check can fail.

## 3. The work, in dependency order

No step changes the corpus, `analyzer.vs` or a kernel port, so **no step needs a probe pair or a landing**. Steps 2,
3, 6, 7, 8 run on the JVM only; steps 4 and 5 are `.vs` tooling outside the corpus, on the fast loop.

0. **Freeze the subset.** Read the phase-0 receipt's VsM row (`docs/receipts/2026-12-11-type-system-phase0/`; not yet
   written): the special forms and core operations the corpus's definitions reach. Write the initial `VsM.Op` list and
   any kind §2.2 put out of the model that the census puts in, as this unit's change list (rule 22). No test.
1. **Vendor ansatz.** The `deps.edn` `:cohost/vendor` entry (§2.1), `python3 scripts/vendor.py sync` (the existing
   mechanism, `docs/build.md:208-226`), `vendor/ansatz/PIN`, the `.gitignore` line. `python3 scripts/vendor.py check`
   reads OK. Green: `vsm_vendor_test.vs` (TS-U6.11).
2. **The universe.** `src/vsm/deps.edn`, `vsm.model` with §2.2's inductives and structures and `install!` (as
   `install-model!`, `clj_model.clj:425-431`; it also runs `ansatz.clj-model/install-model!` for `CljM.V`). Green:
   `vsm_model_test.clj` `the-universe-is-installed` (TS-U6.1).
3. **The evaluator.** `vsm.eval`: `VsM.eval` and the ops of step 0, scopes, the tally's events, cells and CAS, host
   events, `evalf` / `resolve`, the layout functions read from the kernel, `run`. Green: the rest of
   `vsm_model_test.clj` (TS-U6.1).
4. **The translator.** `src/vs/toolchain/vsm_translate.vs`, with VS's own reader and macro expansion (§7 Q3). Green:
   `vsm_translate_test.vs` (TS-U6.2).
5. **The differential check.** `src/vs/toolchain/vsm_observe.vs`, `toolchain/vsm-check.vs`, `vsm.terms`,
   `vsm.differential`, `src/vsm/rows.edn`. First measure: the per-scope allowance (the allocations a materialized
   scope makes, by `lap!` around an empty-bodied scope that logs one block). Green: `vsm_differential_test.vs`
   (TS-U6.9, TS-U6.10). Its `VSM-DIFF` line is the unit's first measurement (§5).
6. **The judgments.** `vsm.typing` (§2.3), with the vocabularies units 1, 3, 4, 5 and 7 hand over (§6). No test turns
   green alone; the theorem tests need step 7.
7. **The proofs**, one group at a time, each its own commit: theorem 1 (by induction on the fuel, the definitional
   interpreter method: a proof about `eval` at fuel n uses the claim at n − 1), then 2, then 5, then 3 rule by rule,
   then 4 once unit 7 fixes `VsM.Bound`. Green: `vsm_theorems_test.clj`, one deftest per group (TS-U6.3 … TS-U6.7).
8. **The Lean 4 re-check.** `vsm.export` writes the closure of the five groups; `tools/lean-replay` (vendored) answers
   `Accepted N declarations.` Green: `vsm_theorems_test.clj` `lean-4-replays-the-closure` (TS-U6.8).
9. **The ledgers.** `docs/maintenance.md:131-141` gains `toolchain/vsm-check.vs` and the `src/vsm` kernel check
   (`cd src/vsm && clojure -M:test`) under "Kept outside the tiers, run when their leg changes" (the leg: `src/vsm/`,
   `vendor/ansatz/`, `src/vs/kernel/wasm/tally.vs`, the layout code); `PLAN.md` §7 is corrected in the same commit
   (§7 Q7). Each test moves out of `test/xfail/type-system/u6/` in the commit that turns it green: `.vs` to `test/vs/`,
   `.clj` to `test/vsm/` (`vs test` does not read `.clj`, `src/vs/main/test.vs:115-122`).

## 4. The tests (`test/xfail/type-system/u6/`)

| file | gap ids | deftests: what each asserts | green at |
| --- | --- | --- | --- |
| `vsm_vendor_test.vs` | TS-U6.11 | `ansatz-is-pinned-in-deps-edn` (the `:cohost/vendor` entry, sha, `:dest`); `the-pin-names-the-commit` (`vendor/ansatz/PIN` `lib` / `repo` / `commit`); `it-is-apache-2` (LICENSE); `the-kernel-and-lean-replay-are-vendored` (`src-java/ansatz/kernel`, `tools/lean-replay/Main.lean`); NEGATIVE `the-epl-module-is-not-vendored` (`modules/` absent), `the-class-files-are-ignored` (`.gitignore`) | step 1 |
| `vsm_model_test.clj` | TS-U6.1 | `the-universe-is-installed` (constants, 8 slot and 16 block constructors); `a-small-long-add-allocates-nothing`; `a-long-past-the-box-range-is-charged-one-box`; `overflow-throws-in-user-mode`; `division-follows-the-mode` (user Ratio, lang 0.5); `a-dropped-literal-is-freed-at-its-scopes-toss` (live 0, frees = allocs, holds = drops, a materialized scope); `a-returned-literal-survives-the-toss`; `a-type-error-is-stuck-not-done`; NEGATIVE `unmodelled-is-noclaim-never-done` (the `:spawn` op), `out-of-fuel-is-timeout`; `a-host-call-is-a-trace-event`; `the-kernel-agrees-with-the-compiled-evaluator` (a closed evaluation stated as a kernel equation over `VsM.evalClosed` and `VsM.answerOf`, closed by `(rfl)`) | steps 2–3 |
| `vsm_translate_test.vs` | TS-U6.2 | `a-fn-translates-to-a-lam`; `loop-recur-translates`; `atoms-and-swap-translate` (CljM refuses `:mutable-state`; VsM must not); `eval-translates-to-evalf` (CljM refuses `:eval`); `try-translates`; `a-lang-namespace-translates-in-lang-mode` (`vs.core/-atom?`: exactly one of term and refusal); NEGATIVE `interop-is-refused-by-name`, `spawn-is-refused-by-name`, `no-refusal-is-silent` (every refusal has a reason keyword and the form); `a-corpus-def-translates-from-its-record` (`vs.core/smoke-c`, core.vs:385, its record's `source`, lang mode) | step 4 |
| `vsm_differential_test.vs` | TS-U6.9, TS-U6.10 | `the-observer-reports-value-and-allocations`; `the-observer-reports-a-throw-by-class`; `the-scope-allowance-is-measured` (prints `VSM-SCOPE-ALLOWANCE:`); `the-check-agrees-on-the-seed-rows` (agree > 0, model-bug 0, cost-bug 0); NEGATIVE `a-mutant-model-is-caught` (model-bug > 0); `the-verdict-line-is-printed` | step 5 |
| `vsm_theorems_test.clj` | TS-U6.3 … TS-U6.8 | `t1-type-soundness` … `t5-capability-safety`, one per group (t2 also `VsM.owned_update_unobservable`; t3 also the `VsM.Rule` constructor list): the statement restated, closed by `(exact VsM.<name>)`, the trust report's `:other` empty; `the-closure-exports-with-standard-axioms-only` (`write-closure!` `:axioms` ⊆ `standard-axioms`, `:non-safe` empty); `lean-4-replays-the-closure` (`tools/lean-replay` exit 0, `Accepted`) | steps 7–8 |

The `.clj` files run with `cd src/vsm && clojure -M:test`; the `.vs` files with
`bin/vs test test/xfail/type-system/u6/<file>` (`test/xfail/type-system/README.md`). Both kinds carry `;; gaps:` in
their first 15 lines, which `scripts/known-gaps` reads for `_test.clj` as for `_test.vs` (`scripts/known-gaps:73`).

## 5. The measurements

The row moves nothing on the scoreboard (PLAN §8: "none: correctness"). What the unit measures and reports:

| measure | baseline | command |
| --- | --- | --- |
| theorem groups proved (trust report `:other` empty) | 0 of 5: none is stated in the tree (grep `VsM.` finds nothing outside `docs/type-system/`) | `cd src/vsm && clojure -M:test -n vsm-theorems-test` |
| the corpus definitions VsM translates / refuses, by reason | unmeasured: phase 0 receipt | `bin/vs run toolchain/vsm-check.vs --census` (prints `VSM-CENSUS: defs <n> translated <t> refused <reason> <k> …`) |
| the differential verdicts | unmeasured: step 5 is the first run | `bin/vs run toolchain/vsm-check.vs src/vsm/rows.edn` (the `VSM-DIFF:` line) |
| the per-scope allowance (allocations of a materialized scope) | unmeasured: step 5 | `vsm_differential_test.vs` prints it as `VSM-SCOPE-ALLOWANCE: <classes>` |
| the price of the kernel check and of the differential run | unmeasured; each becomes a `toolchain/prices.tsv` row with its receipt before it is quoted (CLAUDE.md, "Heavy jobs run alone") | the two commands above, timed, alone |
| Lean 4 re-check | unmeasured: step 8 | `vendor/ansatz/tools/lean-replay/.lake/build/bin/lean-replay <closure.ndjson>` after `lake build` there |

## 6. Dependencies on other units

| unit | what crosses | direction |
| --- | --- | --- |
| 0 | the VsM row of the phase-0 census: the special forms and core ops the corpus reaches, per definition (`docs/receipts/2026-12-11-type-system-phase0/`) | 0 → 6 (step 0) |
| 1 | the type table's `:name` vocabulary (P3 §5.2: long double boolean char keyword nil-or union tuple named struct run any) and the inference rules, as data: one row per rule naming its premises. `VsM.Ty` and `VsM.HasType` mirror them; a rule unit 1 uses with no `VsM.HasType` constructor is a gap theorem 1 does not cover | 1 → 6 |
| 3 | the effect labels (pure, allocates, reads / writes a cell, throws, I/O, spawns) and the ownership classes (owned, borrowed, shared) with their rules; `VsM.Row`, `VsM.Own` and theorem 2 | 3 → 6 |
| 4 | the capability labels (`vs.cap/capabilities` keys), the constraint forms, the ceiling semantics of `eval` and the resolvers; `VsM.evalf`, `VsM.rowOf`, theorem 5. Unit 4's runtime check and `VsM.rowOf` must agree on the differential rows that call `eval` | 4 ↔ 6 |
| 5 | the fusion law names in a certificate (`map∘map`, `map` then `filter`, `cat`, `take`, `into` as sink) = `VsM.Rule` constructors; theorem 3's instances are what a certificate cites | 6 → 5 |
| 7 | `VsM.Cost`, `VsM.Bound`, `VsM.HasCost`, `VsM.Sched`: unit 7's checker reads a certificate as a claim about these; theorem 4 is what makes it a guarantee. Unit 7 fixes the bound's form (AARA's linear potentials) before theorem 4 is proved | 6 ↔ 7 |
| 2, 8 | the unbox rule (`VsM.Rule.unbox`) and every retired shape pass's replacement rule are theorem 3 instances | 6 → 2, 8 |

Units 6 and 7 start beside unit 1 (PLAN §8): steps 0–5 need only unit 0's census.

## 7. Open questions, each with a recommendation

1. **Deep or shallow embedding?** CljM is shallow: one Lean function per Clojure function (`translate.clj:1-39`). Its
   theorems are about one function. The five groups quantify over every program and every rewrite, which needs
   syntax as data. **Recommend deep** (`VsM.E`, `VsM.eval`), with the per-definition translation as data in that
   syntax; the differential check then tests the translator and the evaluator together, as ansatz's tests its
   translation.
2. **The observable universe.** **Recommend `VsM.observe` into `CljM.V`**: its codecs and `strict=` exist
   (`clj_model.clj:21-24`), and a value VS and the JVM print alike compares the same way. A VS-only observable (a
   double in `lang` mode printed as JavaScript prints it) is the first place this may not fit; the differential check
   will say.
3. **Where the translator runs.** On the JVM it would read VS source with Clojure's reader and expand Clojure's
   macros, which are not VS's (`macros.vs`). **Recommend `.vs`**, with VS's reader and `clojure.walk/macroexpand-all`
   (`core.vs:16633`, served by the runtime compiler's hook, `core.vs:16610`). NOT VERIFIED: whether a program under
   `bin/vs run` reaches `macroexpand-all`; if not, the fallback is the analyzer's IR before its optimization passes.
4. **Where the model sources live.** **Recommend `src/vsm/`** (under `src/`, which holds "the language and everything
   that runs it"; no new top-level folder), with `src/vsm/deps.edn` as `src/hosts/jvm/deps.edn` is.
5. **The language of the model files, and what the operator would accept.** **Recommend ansatz's Clojure surface on
   the JVM** (`.clj` namespaces of `a/inductive` / `a/defn` / `a/theorem` forms). Why: they are proof-assistant input,
   checked by the kernel — the counterpart of a `.lean` file, not product code and not pipeline tooling. Writing VsM in
   `.vs` and emitting ansatz forms would put an untrusted translation between what is written and what the kernel
   checks, and VS cannot host ansatz's elaborator. Everything that is tooling stays `.vs` (translator, observer,
   driver); no bash or Python is added (the one Python use, `scripts/vendor.py`, is the existing vendoring tool; if its
   `.vs` replacement lands first, use that). What the operator would have to accept:
   - `.clj` proof sources in the tree (`src/vsm/`) and `.clj` tests (`test/xfail/type-system/u6/`, then `test/vsm/`);
   - a JVM with the Clojure CLI and ansatz's Maven deps (§1.1) on the box that runs this leg — the JDK is already
     required at tier 2 (`docs/maintenance.md:21`), the Clojure CLI and the Maven downloads are new to this leg;
   - ansatz's Java kernel (9,339 lines) as part of the trust base for these theorems, re-checked by Lean 4;
   - a Lean 4 toolchain (`leanprover/lean4:v4.33.1`, `tools/lean-replay/lean-toolchain`) via elan / lake for the
     re-check only;
   - ~11 MB of vendored upstream (`src` 4.1 MB, `src-java` 468 KB, `resources` 6.4 MB, `du -sh` this session), the
     6 MB of which is the bundled Lean Init tier `resources/ansatz/init-medium.ndjson.gz`.
6. **The time component.** σ is defined per wasm operator (`metering.md:14-24`) and no instrument in the tree meters a
   run. **Recommend**: VsM counts model steps per `VsM.Op` (`Cost.ops`); theorem 4 is stated for every schedule
   `VsM.Sched` (σ̂ per op), so a measured σ̂ instantiates it later; the components gated by the differential check now
   are the ones `vs.memstat` measures (blocks per class). A size-dependent op (a `conj` that path-copies) needs σ̂ as
   a function of size, not a constant: that is part of the same later calibration.
7. **Where it runs.** PLAN §7 says tiers 2 and 3. Their runners are bash (`scripts/gate-battery`, `scripts/tier3`),
   and CLAUDE.md forbids adding bash. **Recommend** the "Kept outside the tiers, run when their leg changes" list
   (`docs/maintenance.md:131-141`), with `toolchain/vsm-check.vs` as the leg's `.vs` runner, and correct PLAN §7 in the
   commit that lists it.
8. **Concurrency.** `future`, `spawn`, `pmap` and the mesh are `noclaim` in this unit. **Recommend** keeping them out
   until a later unit; theorem 2 then covers single-threaded runs only, which must be said wherever it is cited.
9. **Peak live.** `vs.memstat` has no high-water counter (`memstat.vs:57-65` reports live now). Adding one is a kernel
   port change (a probe pair and a landing). **Recommend** not adding it in this unit: `Cost.peak` is proved about
   and not gated until an instrument exists.
10. **Lean versions.** The bundled Init tier is Lean 4.36.0 (ansatz `CLAUDE.md`, "Quick Tests") and `tools/lean-replay`
    pins `v4.33.1`. NOT VERIFIED that a closure over the 4.36.0 Init replays on 4.33.1; step 8 settles it first, and
    a mismatch is fixed by the replay's pin, upstream.
11. **Running processes from `.vs`.** The driver starts `bin/vs run` and `clojure` through `vs.host/proc-run`, which
    only the native host serves (`host.vs:940-963`: "Throws `no host serves op family :proc` where no host runs
    programs"). NOT VERIFIED: that `bin/vs test` and `bin/vs run` on this box serve `:proc`. **Recommend** checking it
    first in step 5; if they do not, the driver runs only as `toolchain/vsm-check.vs` under the native host, and
    `vsm_differential_test.vs`'s `the-check-agrees-on-the-seed-rows` reads that script's `VSM-DIFF:` line instead of
    calling `check-rows` in-process.

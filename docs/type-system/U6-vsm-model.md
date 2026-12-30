# U6 — VsM and the meta-theorems (`vsm-model`)

Written 2026-12-11, 11 AM ET, from valuescript main `6be8cc6d84c`. Reworked the same day after John's rulings, quoted
in PLAN §7: "Why bash? Why isn't it built into vs? I asked that this be part of the analyzer." · "This is to be built in
VS. I'm okay with using lean and foreign bits for that check step. But otherwise all of our stuff is built in VS." · On
numbers (PLAN §9 point 8): "No, we're not going to have a language where `{:vs/lang true}` is in some place somewhere.
We'll never be doing that ever, despite that we're accidentally doing it now. VSv1 was built on JS. We ported it to
wasm. We want Clojure/JVM number semantics though." · and, refining it (PLAN §3a, at `9353b831bf1`): "we'll default
to wasm number semantics, then clojure number semantics, then cljs semantics". replikativ/ansatz
`1611f9a4c1705ad8c74dc96625c74a683ed25a72` (cloned read-only at `/home/user/ext/ansatz`) is the design reference and nothing more. Every file, line and name below was read this session; what was not is marked
NOT VERIFIED. No number here is an estimate (rule 19). The baselines unit 0 measures are written "unmeasured: phase 0
receipt".

## 0. The unit

VsM is a model of ValueScript written in `.vs` and checked in `.vs`. It is built the way ansatz models Clojure (CljM),
plus what VS has that Clojure does not: the slab block and its holder count, the scope, the epoch, the cell (atom,
volatile, var) and the host call. Its evaluation answers a value with a **cost vector** (model steps per operation,
blocks allocated per size class, holds, drops, frees, peak live blocks, materialized scopes) and a **trace** of memory
and host events. Its claims go one way, as CljM's do: the model may decline to answer, never answer wrong. It models
**the one number semantics of PLAN §3a and nothing else**: wasm's instruction where the operation is one, Clojure's
where wasm has none, ClojureScript's where neither answers. So `+ - * inc dec` on longs wrap and throw nothing, and
`/` on integers is a Ratio unless exact. It has no second mode, no compatibility mode, and no refusal reason or tag
for the marked model. The marker and the second model leave the compiler in unit N (PLAN §8).

Over VsM the unit states the five theorem groups of PLAN §6 and proves them. Everything is `.vs`, in namespaces the
analyzer requires (`vs.vsm.*`, §2.1), run by `vs`:

- the model, the translator, the typing and cost judgments, the theorem statements, the proof terms;
- **the proof checker**, a small kernel for a subset of the Calculus of Inductive Constructions (§2.2).

The unit also runs the differential check: VsM's evaluation against the compiled program on generated inputs.

There is one foreign step, the independent re-check. The verb `vs recheck` exports the proof terms to Lean 4's format,
fetches the pinned Lean toolchain, and runs Lean's kernel over the export. With `--ansatz` it also runs ansatz's kernel
as a second checker (§2.7). Nothing else is foreign. Nothing is vendored, no `.clj` file and no JVM program is on any VS
path, and no bash or Python is added.

The plan's row, verbatim (`docs/type-system/PLAN.md` §8):

> | 6 | **VsM and the meta-theorems, in VS, in the analyzer**: type, ownership, rewrite and capability soundness. The differential check over the corpus tests | the theorem groups of §6 checked by the `.vs` checker under `vs`, and re-checked by Lean 4 | none: correctness |

## 1. What exists today

### 1.1 The design reference: ansatz (`/home/user/ext/ansatz`, commit `1611f9a`)

None of this is fetched, vendored or run on a VS path. One exception: `vs recheck --ansatz` (§2.7).

- **The kernel.** A Lean 4 CIC kernel in Java: 9,339 lines of `.java` in `src-java/` (`wc -l` this session); PLAN §2
  cites 8,960 for `src-java/ansatz/kernel`. It is the reference for each rule the `.vs` kernel implements: universe
  levels, definitional equality, inductive declarations and the recursors generated for them.
- **CljM's universe.** `src/ansatz/clj_model.clj:37-54`, `ctors`: 16 constructors in an append-only order
  (`clj_model.clj:33-34`). Every op has type `V → … → Option V`, and `none` means no claim (`clj_model.clj:1-24`).
  Recursion is structural on a `Nat` fuel, `CljM.fix1` … `fix8` (`clj_model.clj:365-405`).
- **The translator.** `src/ansatz/clj_model/translate.clj:1-39`. It is a shallow embedding: one Lean function per
  Clojure function. Its refusals have the form `{:kind :clj/refused :reason r :form f}`. The refused forms are listed
  in `doc/clojure-model-contract.md:297-321`: interop, mutable state, `try`, `eval`, protocols, regexes.
- **The differential check.** `src/ansatz/clj_check.clj:629-639` `model-verdict`, whose verdicts are `:agree`
  `:throws` `:no-claim` `:model-bug` `:resource`. Inputs are generated at `:546` `random-edn` and `:601`
  `gen-edn-inputs`.
- **How an unproved theorem is marked.** The tactic `(sorry)` closes a goal with Lean's axiom `sorryAx`
  (`src/ansatz/core.clj:1329-1332`). It warns `declaration uses \`sorry\`` (`core.clj:1769-1775`). The trust report
  lists `sorryAx` under `:axioms :other` (`src/ansatz/clj_model/proof.clj:446-470`). `standard-axioms` there is
  `propext` `Quot.sound` `Classical.choice`.
- **The Lean 4 re-check.** `src/ansatz/export/writer.clj:396-403` `write-closure!` writes a closure of constants as a
  lean4export NDJSON file, format 3.1.0. `tools/lean-replay` replays it in Lean's kernel and prints `Accepted N
  declarations.`; it stops at the first rejection and names it (`doc/kernel-validation.md:122-170`). Its pins:
  `tools/lean-replay/lean-toolchain` is `leanprover/lean4:v4.33.1`, and `lake-manifest.json` pins lean4export at
  `15f6055e299ad5b89345e533cc2192f4cc00f659`. Lean's replay requires that each inductive's recursors in the file equal
  the ones Lean's kernel generates (`kernel-validation.md:140-144`). ansatz also replays NDJSON in its own kernel:
  `src/ansatz/export/replay.clj:249` `replay-file`.

### 1.2 In valuescript

- **THE TALLY**, the events VsM models (`docs/memory-model.md:204-325`):
  - the writer holds what it stores and drops what it lets go;
  - a count reaching zero only queues the block under the epoch;
  - the flush frees a block only while its count is still zero, then drops its children;
  - a lost CAS frees its own log;
  - every fn body and loop iteration is a scope, and a `let` opens none (L24, `:234-240`);
  - a scope's toss frees what it logged and no holder took;
  - when no scope is open, the run's scope keeps what it reads (RUN-KEPT, `:279-284`).

  The kernel's entries are all in `src/vs/kernel/wasm/tally.vs`: `:1665` `tally_hold`, `:1891` `tally_retire`, `:1922`
  `tally_drop`, `:1946` `tally_store`, `:2001` `tally_permanent`, `:3019` `tally_atom_cas`, `:3184` `tally_scope_open`,
  `:3710` `tally_release`, `:3964` `tally_scope_toss`, `:4126` `tally_scope_close`. A scope materializes its record and
  log only when something is logged (`tally.vs:3196-3199` `tl_scope_mat_cur`).
- **The model's points 1–6** (`docs/memory-model.md:42-75`). Values are trees of blocks, and an update path-copies. A
  small value lives inline in its slot; anything else is its own block (point 1). A won CAS advances the epoch exactly
  once (point 3). A free forgets the blob (point 6).
- **The cost schedule σ** (`docs/metering.md:14-24`): S0 per wasm operator, S1 for variable operators (rate 0 in v1), S2
  per call and frame, S3 for host imports (uncalibrated). σ is defined over **wasm operators**, not source forms, and
  σ v1 equals wasmtime 45 fuel (`metering.md:196-210`). See `src/vs/meter/schedule.vs:241` `cost` and `:254`
  `frame-bytes`. The injector `vs.toolchain.meter` is **not in the tree** (PLAN §6; U7 §9 builds it).
- **The memory instruments** (`src/vs/memstat.vs`):
  - `:34` `class-count` is 16;
  - `:126-137` `lap!` reports allocations and frees per class 0–14 since the last lap, then class 15's grown and shrunk
    bytes;
  - `:139-147` `lap-bytes`;
  - `:90-105` `tally` reports the counters holds, drops, zeros, taken, freed and others;
  - there is no peak-live counter: `classes` reports the blocks live now (`:57-65`).
- **Number boxes.** A long in i32 range is boxed by `cbox_i32` (`src/vs/kernel/wasm/program_runtime.vs:21809-21816`).
  Values in [-1024, 65535] past the small range come from a permanent wide table; the others go through a per-thread
  memo that may allocate. Outside i32 range, `mk_lng` uses a cache up to 2^53 or makes a fresh LONG box
  (`program_runtime.vs:3105-3112`).
- **The value kinds.** `src/vs/interop.vs:266-342` `class-name-of` lists every kind a VS value can be. The slab type
  bytes are at `src/vs/core.vs:442-447`. The binary leaf is made at `program_runtime.vs:94698` `bin_new`.
- **Numbers, today and decided.** An unmarked namespace gets Clojure's numbers: a ratio for `(/ 1 3)`, and a throw
  on long overflow. A namespace marked `{:vs/lang true}` gets JavaScript's, left over from VSv1
  (`docs/semantics.md:6-20`). All thirteen corpus files carry the marker (corpus list `docs/build.md:171-176`); PLAN
  §3a counts 709 source files. Decided (PLAN §3a): one semantics, op by op. Where the operation is one wasm
  instruction, that instruction's answer: `+ - * inc dec` on longs are `i64.add/sub/mul` and wrap; `quot` / `rem` are
  `i64.div_s` / `i64.rem_s`, and the division-by-zero trap surfaces as Clojure's exception; bit operations and shifts
  are the `i64` ones, with the shift count mod 64; double → long is `i64.trunc_sat_f64_s`. Where wasm has no answer,
  Clojure's: `/` gives a Ratio unless exact, `+' -' *'` promote to BigInt, `=` is false across categories and `==` is
  numeric, and `hash` and printing are Clojure's. Where neither answers, ClojureScript's. Overflow-checked arithmetic
  exists only by name (the `addExact` family). So the change reaches unmarked namespaces too: today their long
  overflow throws, and after unit N it wraps. Unit N (PLAN §8) makes every namespace answer this way and removes the
  marker and the second model from the compiler. Transients, atoms and volatiles: `docs/semantics.md:195-216`, `:218-302`,
  `:304-316`.
- **Capabilities.** `src/vs/cap.vs:14` `capabilities`; `src/vs/host.vs:197` `check-world!`. The `:proc` op family is
  `host.vs:940-975` `proc-run` / `proc-spawn` / `proc-wait`, served by the native host only.
- **Verbs.** `src/vs/main.vs:603-646` maps a verb to a plan. `vs build` is `{:do :build}`, and `vs.main.run/build-run`
  (`src/vs/main/run.vs:875-895`) compiles `toolchain/vs-build.vs` once per key. It runs that program on the native
  launcher with the bridge on, because "the build spawns its sessions … through vs.host's proc family, which `vs run`
  does not serve" (its docstring). A pin file for a tool a verb fetches: `toolchain/release.pin`, read by `vs release` /
  `vs hydrate` (`run.vs:942-1100`). `main.vs`, `main/run.vs` and `main/help.vs` are front sources
  (`src/vs/main/front.sources`), so a new verb moves main only with its packs and a current front seed (CLAUDE.md).
- **The analyzer.** `src/vs/analyzer.vs` is a corpus file: `(ns vs.analyzer {:vs/lang true})` at `:27`. Its entries are
  `:16363` `vs-analyze` and `:16431` `vs-analyze-all`. A change to the analyzer needs a probe pair, because the
  session's own compile does not reach a redefined analyzer fn (`docs/escape-analysis-ARCHAEOLOGY.md:52-61`, "Notes
  from building on it"). It reaches users through a landing (`docs/procedure.md` §1, §3).
- **Records.** `records/<ns>/<name>/record` carries `name`, `source` and `span`. The `span` is
  `sha256:<hex> <length>` of the definition's text. Example: `records/eve.bin/varint-len/record` has source
  `vendor/eve/src/eve/bin.cljc` and a 95-byte span, which is the form at `bin.cljc:172`:
  `(defn- varint-len [n] (loop [n n k 1] (if (< n 0x80) k (recur (bit-shift-right n 7) (inc k)))))`. `eve.bin` carries
  no marker, so its compiled numbers are Clojure's today (a long overflow throws; after unit N it wraps, PLAN §3a).
- **`vs test`** walks `*.vs` and `*.cljs` only (`src/vs/main/test.vs:115-122`). `scripts/known-gaps:62-80` reads the
  `;; gaps:` line of a test.

## 2. Interfaces

Owner of everything here: unit 6. Every file is `.vs` under `src/vs/vsm/` (namespace `vs.vsm.<name>`) or `toolchain/`.
No file carries the marker.

### 2.1 Files the unit adds

| path | namespace | what | trusted? |
| --- | --- | --- | --- |
| `src/vs/vsm/kernel.vs` | `vs.vsm.kernel` | the checker (§2.2): levels, terms, environments, type inference, definitional equality, inductive declarations with their recursors. Its interface: `empty-env` `add-decl` `infer` `whnf` `defeq?` `axioms-of`, and the readers `ctors` (an inductive's constructor names, in order), `mutual-group` (the names declared with it) and `fields` (a structure's field names) | **yes: the trust base** |
| `src/vs/vsm/prelude.vs` | `vs.vsm.prelude` | the base declarations, each with Lean's own name and shape: `Nat` `Bool` `List` `Option` `Prod` `Eq` `True` `False` `And` `Or` `Not` `Iff` `Exists` `Int`, written as kernel terms and checked by the kernel; `env` answers the checked environment | checked |
| `src/vs/vsm/surface.vs` | `vs.vsm.surface` | an elaborator from an ansatz-shaped surface (`inductive` `structure` `mutual` `defn` `theorem`) to kernel declarations; `elab-type` elaborates one statement in an environment | no: its output is checked |
| `src/vs/vsm/tactic.vs` | `vs.vsm.tactic` | tactics that build proof terms: `intro` `apply` `exact` `cases` `induction` `rfl` `rw` `simp-only` `decide` `admit`; `prove [env name statement tactics]` answers `{:env …}` or `{:error …}` from the kernel's `add-decl` | no: its output is checked |
| `src/vs/vsm/model.vs` | `vs.vsm.model` | VsM's universe, heap, cost, events, syntax, program, grant (§2.3), and `VsM.eval`, all as surface declarations. `env` answers the checked environment; `term` turns the short form (§2.6) into a kernel term; `datum` turns a VS value into a kernel term of type `VsM.D` | checked |
| `src/vs/vsm/run.vs` | `vs.vsm.run` | a call-by-value evaluator of closed kernel terms, with native naturals and integers. `run` evaluates `VsM.eval` itself from the environment, not a second hand-written model. It takes `{:prog {:code {n <short>} :vars {} :entry <short>} :grant {:caps […] :constraints […]} :host {"<cap>/<op>" <value>} :fuel n}` and answers `{:ans :done\|:timeout\|:noclaim\|:stuck :value v :thrown <class> :class <class> :why <string> :cost {:ops […] :allocs [16] :holds :drops :frees :live :peak :scopes} :trace [{:ev :host :cap … :op … :args […]} …]}` | no: pinned by `rfl` agreement (§4) |
| `src/vs/vsm/typing.vs` | `vs.vsm.typing` | the judgments of §2.4, as surface declarations | checked |
| `src/vs/vsm/theorems.vs` | `vs.vsm.theorems` | the five groups (§2.5) and their proof scripts; `env` (everything checked), `theorem-names` | checked |
| `src/vs/vsm/translate.vs` | `vs.vsm.translate` | an analyzed form, or a definition named by its record → a VsM program term, or a refusal by name (§2.6) | no: tested by the differential |
| `src/vs/vsm/observe.vs` | `vs.vsm.observe` | `observe` runs one call in-process and reports its value, allocations per class and tally counters | no |
| `src/vs/vsm/check.vs` | `vs.vsm.check` | the differential (§2.6): `check-rows`, `verdict-line`, `scope-allowance`, `census`, `driver-source` | no |
| `src/vs/vsm/export.vs` | `vs.vsm.export` | kernel environment → lean4export NDJSON 3.1.0, and the reader back (§2.7) | see §2.8 |
| `src/vs/vsm/recheck.vs` | `vs.vsm.recheck` | reads `toolchain/recheck.pin`, fetches, runs the foreign checkers, parses their verdicts (§2.7) | no |
| `toolchain/vs-prove.vs` | — | `vs prove`'s program: check the theorems, print `VSM-PROVE:`; `--diff <rows>` writes the rows' program and runs it, which prints `VSM-DIFF:`; `--census [<ns> …]` prints `VSM-CENSUS:` | — |
| `toolchain/vs-recheck.vs` | — | `vs recheck`'s program: export, fetch, run Lean (and with `--ansatz`, ansatz), print `VSM-RECHECK:` | — |
| `toolchain/recheck.pin` | — | the foreign pins (§2.7) | — |
| `src/vs/main.vs`, `src/vs/main/run.vs`, `src/vs/main/help.vs` | — | the verbs `prove` and `recheck`, dispatched as `build` is (`{:do :prove}` / `{:do :recheck}`, compiled once per key, run on the native launcher with the bridge on); their usage lines | — |

**In the analyzer.** The analyzer requires `vs.vsm.kernel` and `vs.vsm.translate`. That makes them corpus files, with
the namespaces they require. This is the last step (§3 step 10): a probe pair, then a landing. Until then the `vs.vsm.*`
namespaces are ordinary library namespaces, built on the fast loop and run by `vs test`, `vs prove` and `vs recheck`.
This is how a compile comes to check what it claims (PLAN §7): the checker that proves the meta-theorems is the one the
compiler calls. The certificates a compile checks are units 5 and 7's.

### 2.2 The checker: a CIC subset, and why not LCF

**Recommendation: a small CIC kernel, Lean-compatible in its terms, in `.vs`.** The alternative was an LCF kernel: an
abstract theorem type whose only constructors are the inference rules of a higher-order logic. The reasons for CIC:

1. **The Lean re-check checks the same object.** Kernel terms are Lean's terms, so the export is a serialization and
   Lean's kernel checks exactly what ours checked. An LCF kernel keeps no proof object. Reaching Lean would need either
   a translation from HOL derivations into Lean terms, a large untrusted component between the two checks, or a second
   proof written for Lean, which would no longer be a re-check.
2. **The theorems are about inductive data and inductive predicates.** `VsM.E`, `VsM.Ans` and `VsM.HasType` are
   inductive types and families. CIC declares them directly, with a recursor the kernel generates and checks. A HOL
   kernel needs an inductive-definitions package built on fixed points: more code above the kernel, and its
   derivations grow with each definition.
3. **Closed computations are proved by conversion.** `VsM.eval` on a closed term reduces in the kernel, so a test of
   one evaluation is `rfl` (§4 `the-kernel-agrees-with-the-runner`). In LCF the same fact is a chain of rewrite steps.
4. **There is a working reference for every rule.** ansatz's kernel implements the same rules, and Lean checks the
   result independently. A `.vs` CIC kernel can be compared rule by rule against both.

The cost of choosing CIC is that definitional equality, universe levels and recursor generation are larger than an
LCF core. The subset keeps them small:

- **Levels:** `zero` `succ` `max` `imax` `param`, with Lean's normalization and `≤` check.
- **Terms**, the `.vs` data the whole unit passes around:
  - `[:bvar i]` — a bound variable by de Bruijn index;
  - `[:sort l]`;
  - `[:const name levels]`;
  - `[:app f a]`;
  - `[:lam name type body]` and `[:pi name type body]`, with Lean's binder info (default, implicit, inst-implicit,
    strict-implicit) as a fifth element;
  - `[:let name type value body]`;
  - `[:nat n]`, a natural literal.

  Free variables exist only inside the checker, as locals it makes while it checks. There are no metavariables, and
  `mdata` and `proj` are not used. Structures are one-constructor inductives whose projections are definitions by their
  recursor.
- **Declarations:** `axiom`, `def`, `theorem`, and `inductive`: one type, or a mutual block, with parameters and
  indices. The kernel generates each recursor and its reduction rules as Lean's kernel does, checks strict positivity
  and the universe constraints, and restricts large elimination out of `Prop`. **Nested inductives are refused**: VsM
  writes a list of terms as a mutual `Es` beside `E` (§2.3). This avoids Lean's nested-to-mutual translation and its
  auxiliary recursors (`kernel-validation.md:148-149`). There are no quotients.
- **Reduction:** β, δ (unfolding definitions, not theorems), ι (recursor on constructor), ζ (`let`), η for functions,
  and the `Nat` literal extension for `Nat.add` `Nat.sub` `Nat.mul` `Nat.div` `Nat.mod` `Nat.beq` `Nat.ble`, which Lean's
  kernel also has. This is needed so that `VsM.eval`'s fuel and `rfl` tests on numbers do not unfold unary naturals.
- **Interface:**
  - `(vs.vsm.kernel/empty-env)`;
  - `(add-decl env decl)` answers `{:env env'}` or `{:error {:reason <keyword> :decl <name> :detail <string>}}`;
  - `(infer env term)`, `(whnf env term)`, `(defeq? env a b)`;
  - `(axioms-of env name)` answers the set of axiom names the declaration depends on, transitively.

  A declaration is a map:
  - `{:kind :axiom :name "…" :levels ["u" …] :type T}`;
  - `{:kind :def … :type T :value v}`;
  - `{:kind :theorem … :type T :value p}`;
  - `{:kind :inductive :levels […] :params n :types [{:name :type :ctors [{:name :type}]}]}`.
- **An unproved theorem** is closed by the tactic `(admit)`, which uses the axiom `sorryAx` (Lean's name, so a Lean
  export shows it too). **A theorem is proved exactly when `axioms-of` is empty.** The prelude declares no axioms;
  `propext` and `Classical.choice` are added, with Lean's exact types, only if a proof needs them.

The tactics and the surface elaborator are outside the trust base: the kernel checks what they produce. This is the de
Bruijn criterion, the same split ansatz makes (PLAN §2, point 1).

### 2.3 The universe and the evaluation relation (surface declarations in `vs.vsm.model`)

Constructor order is append-only for every inductive, as in CljM (`clj_model.clj:33-34`). The surface is ansatz's
shape, read by `vs.vsm.surface`. There is **no mode**: the numbers are PLAN §3a's.

```clojure
;; Strings are lists of UTF-16 code units: PLAN §3a has `count` count chars, as the JVM's String.length does (§7 Q4).
;; Doubles are their 64-bit patterns; double arithmetic is modelled op by op (§7 Q5).
(inductive VsM.V []                                   ; a SLOT: inline, or a reference (memory-model.md:44-47)
  (vnil) (vbool [b Bool]) (vlong [i Int]) (vdouble [bits Nat]) (vchar [c Nat])
  (vkw [s (List Nat)]) (vsym [s (List Nat)]) (vref [l Nat]))   ; keywords, symbols: interned, RUN-KEPT (memory-model.md:262-266)

(inductive VsM.B []                                   ; a BLOCK's content, one constructor per kind (interop.vs:266-342)
  (bstr [s (List Nat)]) (bbin [bytes (List Nat)]) (bbox [v VsM.V])
  (bexact [kind Nat] [n Int] [d Int])                 ; BigInt 0 · Ratio 1 · BigDecimal 2
  (bvec [items (List VsM.V)]) (bmap [array Bool] [entries (List (Prod VsM.V VsM.V))])
  (bset [items (List VsM.V)]) (blist [items (List VsM.V)]) (bcons [h VsM.V] [t VsM.V]) (bentry [k VsM.V] [v VsM.V])
  (blazy [thunk (Option (Prod Nat (List VsM.V)))] [v VsM.V]) (bfn [code Nat] [caps (List VsM.V)])
  (bcell [kind Nat] [v VsM.V])                        ; atom 0 · volatile 1 · var 2
  (btrans [kind Nat] [live Bool] [items (List VsM.V)]) (bstruct [type (List Nat)] [fields (List VsM.V)])
  (breduced [v VsM.V]))

(inductive VsM.St [] (live) (queued [epoch Nat]) (freed))
(structure VsM.Cell [] (blk VsM.B) (cls Nat) (holders Nat) (st VsM.St) (kept Bool))      ; kept = RUN-KEPT
(structure VsM.Scope [] (log (List Nat)) (keeps (List Nat)))   ; an open scope: what it logged, what it keeps
(structure VsM.Heap [] (cells (List (Prod Nat VsM.Cell))) (next Nat) (epoch Nat) (scopes (List VsM.Scope)))
(structure VsM.Cost [] (ops (List Nat)) (allocs (List Nat)) (holds Nat) (drops Nat) (frees Nat)
                       (live Nat) (peak Nat) (scopes Nat))
;; a location-free value: what VsM.observe reads and a host call carries. D and Ds are one mutual block
(mutual
  (inductive VsM.D []
    (dnil) (dbool [b Bool]) (dlong [i Int]) (ddouble [bits Nat]) (dchar [c Nat]) (dstr [s (List Nat)])
    (dkw [s (List Nat)]) (dsym [s (List Nat)]) (dlist [xs VsM.Ds]) (dvec [xs VsM.Ds]) (dmap [kvs VsM.Ds])
    (dset [xs VsM.Ds]) (dexact [kind Nat] [n Int] [d Int]))        ; dmap: key then value; dexact: bexact's
  (inductive VsM.Ds [] (dsnil) (dscons [d VsM.D] [rest VsM.Ds])))
(inductive VsM.Ev []
  (alloc [l Nat] [cls Nat]) (hold [l Nat]) (drop [l Nat]) (queue [l Nat] [epoch Nat]) (free [l Nat] [count Nat])
  (scopeOpen [d Nat]) (scopeClose [d Nat]) (casWon [l Nat] [epoch Nat])
  (host [cap (List Nat)] [op (List Nat)] [args VsM.Ds])
  (evalIn [ceiling (List (List Nat))]))
(inductive VsM.R [] (ok [v VsM.V]) (thrown [v VsM.V]))
(structure VsM.Out [] (r VsM.R) (heap VsM.Heap) (cost VsM.Cost) (trace (List VsM.Ev)))
(inductive VsM.Ans []
  (timeout [tr (List VsM.Ev)]) (noclaim [why (List Nat)] [tr (List VsM.Ev)])
  (stuck [cls (List Nat)] [tr (List VsM.Ev)]) (done [o VsM.Out]))
(inductive VsM.Op [] …)       ; primitive operations, append-only; the 113 of "The op list" below (§3 step 0)

;; The syntax: a DEEP embedding with de Bruijn locals. E and Es are one mutual block: the kernel refuses nested inductives.
(mutual
  (inductive VsM.E []
    (lit [v VsM.V]) (loc [i Nat]) (glob [name (List Nat)])
    (let1 [e VsM.E] [body VsM.E]) (if1 [c VsM.E] [t VsM.E] [f VsM.E]) (seq2 [a VsM.E] [b VsM.E])
    (lam [code Nat] [arity Nat] [caps (List Nat)]) (app [f VsM.E] [args VsM.Es]) (prim [op VsM.Op] [args VsM.Es])
    (primRaw [op VsM.Op] [args VsM.Es])                ; a rung op in a consumed position: its long result is raw
    (loop1 [inits VsM.Es] [body VsM.E]) (recur1 [args VsM.Es])
    (throw1 [e VsM.E]) (try1 [body VsM.E] [handler VsM.E])
    (host [cap (List Nat)] [op (List Nat)] [args VsM.Es]) (evalf [form VsM.E]) (resolve [name VsM.E])
    (cast [t Nat] [e VsM.E]))                          ; 0 the checked `Any` boundary (PLAN §6 theorem 1); 1-4 the rung's (below)
  (inductive VsM.Es [] (enil) (econs [e VsM.E] [rest VsM.Es])))

(structure VsM.Prog [] (code (List (Prod Nat VsM.E))) (vars (List (Prod (List Nat) VsM.V))))
(inductive VsM.Constraint [] (pathPrefix [cap (List Nat)] [prefix (List Nat)]) (hostIn [cap (List Nat)] [hosts (List (List Nat))]))
(structure VsM.Grant [] (caps (List (List Nat))) (constraints (List VsM.Constraint)))   ; names from vs.cap/capabilities
(structure VsM.Host [] (answer (=> (List Nat) (List Nat) VsM.Ds (Option VsM.D))))
(structure VsM.Sched [] (weights (List Nat)))           ; σ̂ per VsM.Op (§7 Q6)

;; VsM.eval : Prog → Grant → Host → Sched → Nat → List V → E → Heap → Ans, structural on the fuel (as CljM.fix<k>)

;; The evaluator inside VsM.eval threads one state and answers one result (step 4):
(structure VsM.S [] (heap VsM.Heap) (cost VsM.Cost) (trace (List VsM.Ev)))     ; the trace's newest event first
(inductive VsM.Res []
  (ok [v VsM.V] [s VsM.S]) (thrown [v VsM.V] [s VsM.S]) (recur [vs (List VsM.V)] [s VsM.S])
  (timeout [s VsM.S]) (noclaim [why (List Nat)] [s VsM.S]) (stuck [cls (List Nat)] [s VsM.S]))
(def VsM.EvalFn [] Type (=> (List VsM.V) VsM.E VsM.S VsM.Res))
;; VsM.ev p g h sc : Nat → EvalFn      by recursion on the fuel: 0 is `timeout`, n+1 is VsM.step over (VsM.ev … n)
;; VsM.step p g h sc ih env e s        one arm a constructor of VsM.E, each arm a small definition of its own
;; VsM.prim p ih op vs s               one arm an op of VsM.Op: its rule, or `noclaim` with the op's name
;; VsM.eval p g h sc n env e H = VsM.Res.toAns (VsM.ev p g h sc n env e (VsM.S.mk H VsM.Cost.zero nil))
```

What step 3–4 settled that the block above did not say (2026-12-11):

- **`VsM.D` is declared, with `VsM.Ds`.** The kernel refuses nested inductives, so a `D`'s children are a `Ds`, and a
  host event and the oracle take a `Ds`. `dexact` is added to CljM's shape: a Ratio and a BigInt are values a program
  answers (`long-division-is-a-ratio`, `promoting-add-is-a-bigint`).
- **A scope is a holder.** `VsM.Scope` has the log (what it allocated) and the keeps (what it holds: a value a `deref`
  handed out, a child scope's value). `Heap.scopes` is a list of them, the innermost first.
- **Locals.** `loc 0` is the innermost binding. A closure's body runs over its arguments (the last one `loc 0`), then
  its captures in `caps`' order. A loop's body runs over its bindings (the last one `loc 0`), then the enclosing
  locals. A `try1` handler runs with the thrown value as `loc 0`.
- **A loop iteration costs fuel.** `recur1` closes the iteration's scope with the new values and re-enters the loop
  through the evaluator one fuel lower, so the evaluator stays structural on the fuel.
- **An exception an op throws** is a `bstruct` whose type is the class name (`"ArithmeticException"`), with no fields.
  `stuck` carries the class VS throws for the type error (`"ClassCastException"`).
- **A closure** is a `bfn` block of 24 B and 4 B a capture (`closures.vs` `clo_new`). FIRST READING, to be pinned by the
  differential: a `lam` builds one each time it is evaluated, a capture-free one included (VS keeps one block a NAME
  for a fn value read by name, `program_runtime.vs` `$fnval`; that is `glob`'s value, not `lam`'s).
- **Not ruled yet, each a `noclaim` by name:** `evalf`, `resolve`, a `cast` to a type other than 0 (`Any`), and the ops
  `vs.vsm.model/ruled-ops` does not list. `VsM.pathCopy` is not declared: `conj` is charged the new block's `layout`.

What `VsM.eval` must do, each rule with its source:

- **Scopes.** An `app` of a closure and each `loop1` iteration push a scope, and pop it with the value (L24,
  `memory-model.md:234-240`). A `let1` pushes none. The pop keeps the value into the parent and frees each logged block
  that no holder took (the toss). A materialized scope adds 1 to `Cost.scopes` (`tally.vs:3196-3199`). With the scope
  stack empty, the run's scope keeps what it reads (RUN-KEPT).
- **Holds and drops.** Storing a reference into a block or a cell is a `hold`. A replaced element or version is a
  `drop`. A count reaching 0 is a `queue` at the current epoch. The flush at a toss frees a queued block whose count is
  still 0 and drops its children (`memory-model.md:209-224`). A `casWon` advances the epoch once.
- **Numbers: the one semantics of PLAN §3a, op by op.** A `vlong` holds an `Int` in [-2^63, 2^63), and `VsM.wrap64`
  maps an `Int` into that range mod 2^64.
  - `+ - * inc dec` on longs (`i64.add` / `i64.sub` / `i64.mul`) answer `VsM.wrap64` of the exact result and throw
    nothing: 2^63 − 1 plus 1 is −2^63.
  - `quot` / `rem` are `i64.div_s` / `i64.rem_s`, truncating toward zero. A zero divisor is `thrown`
    `ArithmeticException`, which is the trap surfacing as Clojure's exception.
  - Bit operations are the `i64` ones; a shift takes its count mod 64.
  - `==`, `<` and the other comparisons are the `i64` / `f64` compares. `=` across categories is false: `(= 1 1.0)`.
  - Long → double is `f64.convert_i64_s`. Double → long is `i64.trunc_sat_f64_s`: it saturates, and NaN gives 0.
  - **Where wasm has no instruction, Clojure's answer.** `/` of two longs that does not divide exactly is a Ratio
    `bexact`. `+' -' *'` promote to a BigInt `bexact` on overflow. `hash` and printing are Clojure's.
  - Checked arithmetic is an op of its own name (the `addExact` family, whose names PLAN §3a leaves open), and throws
    `ArithmeticException` on overflow. No other op checks.
  - A long result is boxed by its op's position, read off the syntax as `jit_wasm.vs:4001` reads the IR (the
    coordinator's ruling, 2026-12-11 11:05 PM ET, point 3).
    - In a consumed position, a rung op runs raw: `E.primRaw` answers its long result unboxed and charges nothing.
      The consumed positions are:
      - a let or loop binding's init, and a recur feed;
      - an operand of a consumed rung op;
      - an if's test, and an arm of a consumed if;
      - a let's body or a do's last form, where the let or the do is consumed;
      - the loop's exit.

      The rung ops with a long answer are `+ - * inc dec`, the unchecked family, `quot rem mod min max long`, the
      bitwise ops and `count` (`w5-rung-opname`); the comparisons and `=` are fused tests. `/` is no rung op (it maps
      to 0): it is always the num-div row.
    - Everywhere else the op is the generic num-* call (`E.prim`). `VsM.Res.sink` boxes its long result: inside the
      permanent box range [-1024, 65535] (`program_runtime.vs:21809-21816`) it costs nothing, and any other long,
      a wrapped one included, is charged one `bbox` allocation. This is an upper bound: the memo and the 2^53 cache
      can only answer without allocating.
    - A long stored as a block's slot (`VsM.slot`) is boxed the same way.
  - **The frame** (step 6; `vs.vsm.translate/frame`, read off `jit_wasm.vs`'s emitted WAT, `eve.bin/varint-len`'s the
    witness). Each code body is translated as the rung emits it:
    - **The guard.** The parameters the rung reads unboxed where it pays — a direct operand of a rung op or a fused
      test in a consumed position, or a loop binding's whole init — are tested first: `(cast 2 x)` answers whether x
      is an INT32 box, a long in i32 range (`w5-emit-guard-test-one`). A failing guard runs the **boxed body**, where
      no local is a rung long and every op is its row call.
    - **The bit door.** A bit op runs raw whatever its operands. One the rung does not class is read through
      `num-bnot` (`w5-emit-rung-bit-door`): `(cast 1 x)` charges that row's box when x is a long past i32 and hands x
      on.
    - **The rung's boxing.** A raw long in a value position is boxed by the rung: `(cast 3 x)`, an INT32 box in i32
      range (`box-i32`), past it `vs.core/rt-lng-bits` over its two words, each an INT32 box first, then the long's own.
    - **The carry.** A loop whose locals carry slab offsets — a binding the rung does not class, its init no literal —
      keeps them in a carry scope (`jit_wasm.vs` `w5-emit-loop-at2`, `w5-cx-carry?`), and the scope's first
      `tally_keep_set` makes its keep block (`tally.vs` `tl_scope_keepblk`): `(cast 4 loop)` charges that block, one
      class-5 allocation freed at the loop's exit, and hands the loop's value on (unit 7's S2). An upper bound: the
      emitter elides the scope of a loop that allocates nothing. Its witness is `eve.bin/varint-len` past i32, whose
      failing guard runs the boxed body's loop over a held long (MEASURED 2026-12-12: class 5 measured 1, the model 0,
      on its six rows past i32 before this rule).
    - **The frame's result** is the call shape's box (ruling (ii), Q10): no bound counts it, so the model leaves a raw
      result raw and `vs.vsm.check` allows that box (`shape-boxes`) only where the model's answer is a raw long.
  - **`/` of two longs** is `program_runtime.vs` n_div, charged block by block (`VsM.divLongs`): reduced by the i64
    gcd, the sign on the numerator; a whole quotient a long; else both terms as BIGINTs (`bign_of_i64`) and `rat_make`
    over them — `bi_gcd`'s `bi_abs` of each negative and its `bi_qr` steps, then the `bi_qr` of each by the gcd. A
    `bi_qr` takes 4 class-4 blocks (3 when the dividend is the smaller: no `dm_divmod` scratch), all but its answer
    freed before it returns. A MIN operand skips the i64 reduction. Measured 2026-12-12 against `vs.memstat/lap!`
    through `vs.vsm.observe`, the hand count equals the class-4 count on every row: `(/ 7 2)` 19, `[1 -1025]` 19,
    `[-1 -1024]` 18, `[2 65535]` 22, `[7 65536]` 26, `[MIN -7]` 21, `[65536 MIN]` 19 (pinned in `vsm_model_test`).
    An exact number's block is `nt_alloc`'s: 24 B and its text, class 4 at 64 B or less.
    - A raw long a definition answers, for example a loop's exit, is not boxed by the model. Its box is the call
      shape's, which a bound excludes (ruling (ii), Q10).

    `vs.vsm.translate` writes the positions (`mark-raw`, over the translated program).

  `quot` of −2^63 by −1 answers −2^63, the JVM's answer and the wrapping `(- a)`'s: `i64.div_s` traps there, so the
  emitter answers `0 - a` on a `b == -1` arm (decided, `UN-one-number-system.md` §2.1, the "`quot` at the edge" row;
  §7 Q11). `rem` and `mod` of −2^63 by −1 answer 0.

  The JavaScript answers of the marked model (a division that is a double, 32-bit bit operations, `count` in bytes)
  are in no rule, no op and no tag of VsM.
- **Allocation classes.** `VsM.layout : B → List Nat` gives the classes a block's build allocates, and `VsM.pathCopy`
  the classes an update allocates. They are read from the kernel's layout code in step 4 and pinned by the differential
  against `vs.memstat/lap!`. NOT VERIFIED here: the exact layouts.
- **Maps, keyed by keywords** (step 6, 2026-12-12; the differential's `(get (assoc m k 1) k)` row). A map is its
  entries (`bmap`); its trie is not stored, because the trie of a set of keys is one: an assoc splits a slot only
  when two keys share it. Each rule follows `program_runtime.vs` and `hamt.vs`:
  - **The key's hash.** `VsM.xxh128` is `xxhash.vs` `xxh3_128`'s 1-16-byte paths, step for step over `Nat`, with the
    kernel's primes and the xors of the kSecret words those paths read. A keyword's canonical bytes are `[1] ":"`
    and its text (`k7tokey` → `kw_key` → `kmap.vs` `tks`), the text's UTF-8 its units while they are ASCII. Other
    keys, and keys past 16 bytes, are `noclaim`.
  - **`get`** of a keyword key allocates nothing: `pm_hm_get3` probes with the key built in the thread's key scratch.
    `nil` and other keys take the mint path, which has no rule yet.
  - **`assoc`** (`passoc`) first probes. The key's mint is a staging block (class 4 up to 64 B) and the leaf
    `string_create` copies it into, of 24 B plus the key. `pg_kp` makes two class-3 blocks. A held key adds
    `hm_get_off`'s class-4 block. All of these are freed in the call. When the key holds a value identical to the new
    one (`ident_raw`: nil, booleans, keywords by their text, longs in i32 by value, a block by its reference), the
    answer is the map itself. A double or an exact number on either side is `noclaim`, because those compare across
    representations. Every other pair counts as not identical, an upper bound. Otherwise `hm_assoc` writes a new root
    (class 7) and the nodes on the key's path in the new trie (`VsM.hamt.path`). Each node is of class
    `node_class(269 + 64·children + Σ(88 + key bytes) over its inline entries)`, from the root node down to the node
    that holds the key inline. `make_two_entry_node`'s chain of one-child nodes is on that path. A node past
    10,240 B, or a collision bucket, is `noclaim`. The model's map is that root: `VsM.allocL` charges the root and
    the path, and the cell is the root.
- **Host calls.** `host cap op args` appends `(VsM.Ev.host cap op deep-args)` to the trace and answers what the oracle
  answers. No answer is `noclaim`. The evaluator does **not** check the grant: theorem 5 is that well-typed programs
  never leave it.
- **`eval`, `load-string`, the resolvers.** `evalf` decodes the form value with `VsM.formToE` and appends
  `(VsM.Ev.evalIn ceiling)`. It then computes `VsM.rowOf` of the decoded term, an executable mirror of unit 4's
  runtime check. When that row is within the ceiling in force, it evaluates the term under that ceiling; otherwise it
  throws the refusal by name (PLAN §4.1, §9 point 6). `resolve` answers a Var only when its published row is within
  the ceiling.
- **Deep values.** `VsM.observe : Heap → V → Option D` reads a slot as a location-free value; `VsM.D` is CljM's shape
  (nil, bool, long, double, char, string, keyword, symbol, list, vector, map, set). A fn, a cell or an unrealized lazy
  seq answers `none`.
- **Outside the model in this unit** (the answer is `noclaim` with a reason): `future` / `spawn` / `pmap`, sorted
  collections, regexes, Java interop, protocols and multimethods. If unit 0's census puts one of these in the corpus's
  subset, step 0 adds it to the change list.

#### The op list (step 0, frozen 2026-12-11)

`VsM.Op`'s constructors, in order, append-only. They are the runtime leaves and `vs.core` entries unit 0's census puts
in the corpus (`docs/receipts/2026-12-11-type-system-phase0/`: `census-core-public-callees.txt`,
`census-bare-leaves-top400.txt`) that work on the kinds §2.3 models. A core function that is `.vs` code over these
(`reduce`, `map`, `into`, `merge`, `update`, `empty?`, `some?`, `not`, …) is no op: the translator reads its
definition. An op takes its arguments evaluated, left to right; an n-ary Clojure call (`(+ a b c)`, `(< a b c)`) is
folded to binary ops by the translator. The keyword is the op's name in the short form (§2.6) and in the tests.

| family | constructors, in order (keyword · Clojure's name where it differs) |
| --- | --- |
| numbers, PLAN §3a (30) | `add` (`:add` · `+`), `sub` (`-`), `mul` (`*`), `inc`, `dec`, `neg` (unary `-`), `quot`, `rem`, `mod`, `div` (`/`), `addPromoting` (`:add-promoting` · `+'`), `subPromoting` (`-'`), `mulPromoting` (`*'`), `incPromoting` (`inc'`), `decPromoting` (`dec'`), `lt` (`<`), `le` (`<=`), `gt` (`>`), `ge` (`>=`), `numEquals` (`:num-equals` · `==`), `bitAnd` (`:bit-and`), `bitOr`, `bitXor`, `bitNot`, `bitAndNot`, `bitShiftLeft`, `bitShiftRight`, `unsignedBitShiftRight`, `long`, `double` |
| equality and order (4) | `equals` (`:equals` · `=`), `identical` (`:identical?`), `compare`, `hash` |
| kind tests (16) | `nilP` (`:nil?`), `booleanP`, `numberP`, `integerP`, `doubleP`, `ratioP`, `stringP`, `charP`, `keywordP`, `symbolP`, `vectorP`, `mapP`, `setP`, `listP`, `seqP`, `fnP` (each `:<name>?`) |
| collections (26) | `vector`, `hashMap` (`:hash-map`), `hashSet`, `list`, `cons`, `conj`, `assoc`, `dissoc`, `disj`, `get`, `nth`, `count`, `contains` (`:contains?`), `find`, `key`, `val`, `first`, `rest`, `next`, `seq`, `vec`, `peek`, `pop`, `subvec`, `keys`, `vals` |
| strings and names (8) | `str`, `subs`, `name`, `namespace`, `keyword`, `symbol`, `char`, `prStr` (`:pr-str`) |
| cells (9) | `atom`, `deref`, `reset` (`reset!`), `swap` (`swap!`), `compareAndSet` (`:compare-and-set` · `compare-and-set!`), `volatile` (`volatile!`), `vreset` (`vreset!`), `reduced`, `reducedP` (`:reduced?`) |
| transients (5) | `transient`, `persistent` (`persistent!`), `conjT` (`:conj!`), `assocT` (`:assoc!`), `disjT` (`:disj!`) |
| calls and laziness (4) | `apply`, `lazySeq` (`:lazy-seq`), `delay`, `force` |
| exceptions (4) | `exInfo` (`:ex-info`), `exData`, `exMessage`, `exCause` |
| bytes (4) | `byteArray` (`:byte-array`), `alength`, `aget`, `aset` (over `bbin`) |
| metadata (2) | `meta`, `withMeta` (`:with-meta`) |
| outside the model (1) | `spawn` (`future`, `thread-future`, `pmap`, the mesh) |

`swap`, `apply`, `force` and the ops that realize a lazy seq (`seq`, `first`, `rest`, `next`, `count`, …) call a
closure, so `VsM.eval` gives each op the application at one less fuel. An op with no rule yet answers `noclaim` with
its own name, never a value; `vs prove --census` prints how many of the 113 have a rule (`ops <n> ruled <k>`).

**The change list** (rule 22): what the census puts in the corpus's subset that §2.3 above leaves out, and what this
unit does with each. Every one is a named `noclaim` or a named translator refusal, so the census counts it.

| the census row | in this unit |
| --- | --- |
| `.` (210 records), `new` (10), host method leaves (`lastIndexOf`, `charCodeAt`, `toString`, …) | refused `:interop` (§2.3, "Outside the model") |
| `meta` (50), `with-meta` (23), `reset-meta!`, `alter-meta!` | `VsM.B` has no metadata field: `meta` and `withMeta` are ops and answer `noclaim "meta"`; a field is an append to `VsM.B`, decided when the differential counts these |
| `byte-array` (139), `alength` (175), `aget` (309), `aset` (170) | byte arrays are `bbin`, written in place by `aset`. Every other array (`int-array`, `double-array`, `object-array`, the marked model's `js-nth` 999) has no block kind: `noclaim "array"` |
| `var` (49), `binding` (15), `set!` (14), `with-redefs`, `alter-var-root` | `(var x)` is the var's `bcell`; dynamic binding and assignment are refused `:dynamic-var` |
| `try` / `catch` (26), `finally` (36), `throw` (42) | `try1` and `throw1`; a `finally` is written into both arms by the translator |
| `case` (25), `cond`, `and`, `or`, `when` | nested `if1` over `equals`, after macroexpansion |
| `letfn` (17) | refused `:letfn`: closures that name each other need a cyclic capture |
| a `fn` of several arities or with `&` (`make-variadic-fn` 18) | `lam` has one arity: refused `:multi-arity` |
| `quote` (86) and literal collections, strings | RUN-KEPT cells of the run's initial heap (memory-model.md, compile data), named by `lit (vref l)`; they cost the run nothing |
| `defrecord` (10), `deftype`, `reify`, protocols, multimethods, sorted collections, regexes, `format`, `read-string` | `noclaim` or refused by name (§2.3, "Outside the model") |
| `future` (12), `thread-future`, `pmap`, `agent` | the op `spawn`: `noclaim "spawn"`; refused `:spawn` |
| doubles (`double` 19, `NaN?` 103, `Infinity`, `parse-double`) | `add sub mul div`, the compares, `long` and `double` are IEEE 754 binary64 on the bit pattern, round-to-nearest-even; printing a double (`str`, `pr-str`) is `noclaim "print-double"`; every other double function is outside (§7 Q5) |

### 2.4 The judgments (`vs.vsm.typing`)

`VsM.Own` = owned | borrowed | shared (PLAN §4). `VsM.Row` holds booleans `alloc` `reads` `writes` `throws` `io`
`spawns` and the capability names `caps` (PLAN §4, §4.1). `VsM.Ty` and `VsM.Tys` are one mutual block. `VsM.Ty` has
P3 §5.2's `:name` set (`docs/wave8-perf/P3-immediates.md:117`: long double boolean char keyword nil-or union tuple
named struct run any) plus PLAN §4's `tvec` `tmap` `tset` `tseq` `tfn` `tcell`. `VsM.Ctx` is `List (Prod Ty Own)`.

| name | type | meaning |
| --- | --- | --- |
| `VsM.ProgOk` | `Prog → Prop` | every code entry and var is typed |
| `VsM.HasType` | `Prog → Ctx → E → Ty → Row → Prop` | the declarative mirror of units 1 and 3's rules, an inductive family in `Prop` |
| `VsM.ValTy`, `VsM.EnvTy` | `Heap → V → Ty → Prop`, `Heap → List V → Ctx → Prop` | a slot, an environment has a type in a heap |
| `VsM.HeapOk` | `Heap → Prop` | every live cell's content is typed; no live block references a freed one |
| `VsM.OutTy` | `Out → Ty → Row → Prop` | `ok v` with `ValTy`, or `thrown` only if the row throws |
| `VsM.TallyInv` | `Heap → Prop` | each live block's `holders` equals its counted holders; a queued block has 0 |
| `VsM.NoFreeWhileHeld` | `List Ev → Prop` | every `free l c` has `c = 0`, and no later event names `l` before a new `alloc l` |
| `VsM.Balanced` | `Heap → Out → Prop` | a block live in the output heap and not in the input is reachable from the result, a var or a cell |
| `VsM.RowWithin`, `VsM.TraceWithin` | `Row → Grant → Prop`, `Grant → List Ev → Prop` | caps ⊆ the grant; every `host` event's cap is granted and meets its constraints; every `evalIn` ceiling ⊆ the grant |
| `VsM.Q`, `VsM.Lin`, `VsM.Lin.at` | structures `num den`, `c0 coefs`; `Lin → List Nat → Nat` | unit 7's linear potential: c0 + Σᵢ coefs[i]·sizeᵢ over exact non-negative rationals, read as its floor |
| `VsM.Bound` | structure `blocks c15 kept sigma` | unit 7's bound, one per definition and arity (in/u7.md 2026-12-11 10:53 PM ET): `blocks` a `Lin`, the others `Option Lin` |
| `VsM.HasCost` | `Prog → Ctx → E → Bound → Prop` | the resource judgment |
| `VsM.sizes` | `Heap → List V → List Nat` | an input's size: a counted value its count (a string's in UTF-16 units), a long max(0,i), another finite number max(0,⌈x⌉), anything else 0 |
| `VsM.Within` | `Cost → Bound → Sched → List Nat → Prop` | Σ_{c<15} allocs[c] ≤ `Lin.at blocks`; live ≤ `Lin.at kept` when present; Σₖ weights[k]·ops[k] ≤ `Lin.at sigma` when present. No per-class split; `c15` stays outside, since `VsM.Cost` has no bytes |
| `VsM.Rule`, `VsM.RuleApplies`, `VsM.applyRule` | inductive `(unbox) (neverBuild) (reuse) (fuseMapMap) (fuseMapFilter) (fuseCat) (fuseTake) (intoSink)`; `Prog → Ctx → Rule → E → Prop`; `Rule → E → E` | the rewrites of PLAN §5–6 |
| `VsM.Equiv` | `Prog → Ctx → E → E → Prop` | for every typed environment, heap, grant, oracle and schedule: when one side answers `done`, the other answers `done` at some fuel with the same observation, and neither is `stuck` |

### 2.5 The five theorem groups (statements; the proofs are the unit's work)

Each is a surface `theorem` form in `vs.vsm.theorems`. Until proved, its script ends `(admit)`. The tests (§4) rebuild
each statement, compare it with `defeq?` to the type of the declaration the checker accepted, and require `axioms-of`
to be empty. So a statement cannot be weakened without a test going red.

```clojure
;; 1. Type soundness: a well-typed program is never stuck, and what it answers has its type.
(theorem VsM.type_sound
  [p :- VsM.Prog, g :- VsM.Grant, h :- VsM.Host, s :- VsM.Sched, n :- Nat, G :- VsM.Ctx, e :- VsM.E,
   t :- VsM.Ty, r :- VsM.Row, env :- (List VsM.V), H :- VsM.Heap,
   hp :- (VsM.ProgOk p), ht :- (VsM.HasType p G e t r), he :- (VsM.EnvTy H env G), hh :- (VsM.HeapOk H)]
  (And (forall [c (List Nat), tr (List VsM.Ev)] (Not (Eq (VsM.eval p g h s n env e H) (VsM.Ans.stuck c tr))))
       (forall [o VsM.Out] (=> (Eq (VsM.eval p g h s n env e H) (VsM.Ans.done o)) (VsM.OutTy o t r))))
  (admit))

;; 2. Ownership soundness: the tally's invariant is kept, nothing is freed while held, nothing leaks;
;;    and an owned value updated in place is not observable (the reuse rule's instance).
(theorem VsM.ownership_sound
  [p :- VsM.Prog, g :- VsM.Grant, h :- VsM.Host, s :- VsM.Sched, n :- Nat, G :- VsM.Ctx, e :- VsM.E,
   t :- VsM.Ty, r :- VsM.Row, env :- (List VsM.V), H :- VsM.Heap,
   hp :- (VsM.ProgOk p), ht :- (VsM.HasType p G e t r), he :- (VsM.EnvTy H env G), hh :- (VsM.HeapOk H),
   hi :- (VsM.TallyInv H)]
  (forall [o VsM.Out]
    (=> (Eq (VsM.eval p g h s n env e H) (VsM.Ans.done o))
        (And (VsM.TallyInv (VsM.Out.heap o)) (And (VsM.NoFreeWhileHeld (VsM.Out.trace o)) (VsM.Balanced H o)))))
  (admit))

(theorem VsM.owned_update_unobservable
  [p :- VsM.Prog, G :- VsM.Ctx, e :- VsM.E, hp :- (VsM.ProgOk p), ha :- (VsM.RuleApplies p G VsM.Rule.reuse e)]
  (VsM.Equiv p G e (VsM.applyRule VsM.Rule.reuse e))
  (exact (VsM.rewrite_sound p G VsM.Rule.reuse e hp ha)))

;; 3. Rewrite soundness: every rule, where it applies, keeps the program's meaning.
(theorem VsM.rewrite_sound
  [p :- VsM.Prog, G :- VsM.Ctx, q :- VsM.Rule, e :- VsM.E, hp :- (VsM.ProgOk p), ha :- (VsM.RuleApplies p G q e)]
  (VsM.Equiv p G e (VsM.applyRule q e))
  (admit))

;; 4. Cost soundness: an L1 cost annotation bounds the cost of every run that returns, for every schedule
;;    (the coordinator's ruling, 2026-12-11 11:05 PM ET: unit 7's VsM.Bound, read by VsM.Within).
(theorem VsM.cost_sound
  [p :- VsM.Prog, g :- VsM.Grant, h :- VsM.Host, s :- VsM.Sched, n :- Nat, G :- VsM.Ctx, e :- VsM.E,
   t :- VsM.Ty, r :- VsM.Row, b :- VsM.Bound, env :- (List VsM.V), H :- VsM.Heap,
   hp :- (VsM.ProgOk p), ht :- (VsM.HasType p G e t r), hc :- (VsM.HasCost p G e b),
   he :- (VsM.EnvTy H env G), hh :- (VsM.HeapOk H)]
  (forall [o VsM.Out, v VsM.V]
    (=> (Eq (VsM.eval p g h s n env e H) (VsM.Ans.done o))
        (=> (Eq (VsM.Out.r o) (VsM.R.ok v))
            (VsM.Within (VsM.Out.cost o) b s (VsM.sizes H env)))))
  (admit))

;; 5. Capability safety: however the run ends (done, thrown, out of fuel), its trace stays inside the grant,
;;    through eval and by-name resolution included.
(theorem VsM.capability_safe
  [p :- VsM.Prog, g :- VsM.Grant, h :- VsM.Host, s :- VsM.Sched, n :- Nat, G :- VsM.Ctx, e :- VsM.E,
   t :- VsM.Ty, r :- VsM.Row, env :- (List VsM.V), H :- VsM.Heap,
   hp :- (VsM.ProgOk p), ht :- (VsM.HasType p G e t r), hw :- (VsM.RowWithin r g),
   he :- (VsM.EnvTy H env G), hh :- (VsM.HeapOk H)]
  (VsM.TraceWithin g (VsM.Ans.trace (VsM.eval p g h s n env e H)))
  (admit))
```

`VsM.Ans.trace` answers the `tr` of `timeout`, `noclaim` and `stuck`, and the `Out.trace` of `done`, so theorem 5
covers a run that never finishes. Theorem 4 is stated for every `VsM.Sched`, so a measured σ̂ table instantiates it
without re-proving it (§7 Q6). The proofs follow the definitional-interpreter method: induction on the fuel, where a
claim about `eval` at fuel n uses the claim at n − 1.

### 2.6 The translator and the differential check

- **The translator.** `(vs.vsm.translate/translate-form form)` and `(translate-def 'ns/name)` answer exactly one of
  `{:term <program> :source "<path>"}` and `{:refused {:reason <keyword> :form <form>}}`.
  - **Terms** are in the **short form**: one vector per VsM constructor, its head the constructor's name, as in
    `[:lit [:vlong 1]]`, `[:loc 0]`, `[:prim :add [[:loc 0] [:lit [:vlong 1]]]]`, `[:lam 7 1 [0]]`. A program is
    `{:code {7 <E> …} :vars {"ns/name" <V> …} :entry <E>}`. `vs.vsm.model/term` turns a short form into the kernel
    term, which the kernel types as `VsM.E` or `VsM.V`; the short form is a notation, not a second encoding beside the
    kernel's.
  - **Input.** It translates the analyzer's node for the form (`vs.analyzer/vs-analyze`, `analyzer.vs:16363`), before
    the optimization passes, so the forms it sees are the ones the compiler compiles. NOT VERIFIED: that a program
    under `vs test` can call `vs-analyze` before step 10 puts the translator in the corpus. If it cannot, steps 3–5 read
    the form with VS's reader and `clojure.walk/macroexpand-all` (`core.vs:16633`, served by the compiler's hook at
    `:16610`), and step 10 switches to the node.
  - **`translate-def`** finds the definition through its record: `source`, and the text whose sha256 and length equal
    the record's `span`.
  - **Refusal reasons:** CljM's where they mean the same (`:interop` `:regex` `:dispatch` `:unmodelled-fn`,
    `doc/clojure-model-contract.md:297-321`), plus `:spawn`. There is no reason for the marked model. The translator
    does not read the marker: every definition is translated with PLAN §3a's numbers. A marked definition's compiled
    code answers JavaScript's numbers until unit N moves it, and an unmarked definition's long overflow throws today
    where PLAN §3a wraps. So before unit N the differential agrees only on rows that stay off the wrap edges; the rows
    at the wrap and the corpus's definitions agree after unit N (§6).
- **The observer.** `(vs.vsm.observe/observe f args)` takes a fn value or a fully qualified symbol and calls it
  in-process, inside a try. It reads the arguments before its first lap and passes them as locals. An argument in
  flight is held by its call and released after it (`jit_wasm.vs` THE CALL-ARGUMENT HOLDS), the release keeps it in the
  frame's scope, and a scope's second distinct kept value promotes its keep to a class-5 block (`tally.vs`
  `tl_keep_in_d`). With `(nth args i)` passed in flight, the observer took that block whenever a non-permanent box
  argument and the answer, or two such arguments, were kept (measured 2026-12-12, probes 10-12; read before as the
  call's and as an answer's). With locals, class 5 reads the same on every row, nil included, and the baseline takes
  it off. It laps `vs.memstat/lap!` around the call and answers `{:result {:ok <value>} | {:thrown "<class>"
  :message "…"} :allocs [16 numbers] :c15 [grown shrunk] :tally {:holds n :drops n :freed n}}`. Both sides run in one
  `vs` process: no process per row and no `:proc`.
- **Rows.** A row is `{:fn <fn value> :form '<the same fn's source> :params [[x :long] …] :runs n :max-no-claim 0.0}`,
  which carries the compiled fn and its form, so no `eval` is needed. Alternatively `{:def "ns/name" …}` names a
  recorded definition. The kinds and edge values follow ansatz's (`clj_check.clj:546-617`), plus VS's: longs at the
  box-range edges (-1025, -1024, 65535, 65536, 2^31, 2^53) and at the wrap (2^63 − 1, −2^63), divisors 0 and −1, and strings past 10,216 bytes
  (`semantics.md:234`). `:inputs [[…] …]` gives fixed argument vectors in place of generated ones. `:mutant
  <keyword>` selects a deliberately wrong model.
- **The verdicts.** `(vs.vsm.check/check-rows rows)` classifies each call as ansatz does (`clj_check.clj:629-639`):
  - `:agree`: `done ok`, and `VsM.observe` equals the observed value;
  - `:throws`: the model says `thrown`, and VS throws the same class;
  - `:no-claim`: `timeout` or `noclaim`. The model runs first, and on a no-claim the compiled fn is not called. Once
    the model has timed out on a call of a row, the row's remaining calls are no-claims it does not run
    (`timeout-cutoff`; the inputs come edges first, small before large). A recorded definition's row runs the model
    at fuel 500 (`corpus-fuel`), not the default 10000: a call that runs out of fuel costs time that grows faster than
    the fuel. MEASURED 2026-12-17 on #20's pair: `vs.ir/-ir-wrap32` on 2^53, a loop over doubles, ran out of fuel 250
    in 26.6 s and of fuel 500 in 82.4 s; its row of 20 calls did not finish in 900 s at fuel 10000; vs.ir's part of
    rows 0–63 ran 22 minutes without answering. `VsM.mkDouble` allocates a block a double, and a free keeps the
    cell, marked freed, in the heap's list;
  - `:model-bug`: anything else, including `stuck` where VS answered;
  - `:resource`.

  Then, for an `:agree` call, the cost verdict: `:cost-bug` when a measured class count (classes 0–14 of `lap!`)
  exceeds the model's `Cost.allocs` plus the measured per-scope allowance, plus the call shape's box of a raw long
  answer (`shape-boxes`, class 3, unit 7's `vs.cost.pin/call-shape` row). The cost claim is an upper bound,
  one-directional as the values are, and only for a run that answers a value: `VsM.cost_sound`'s hypothesis is
  `R.ok`. A thrown run's cost is not claimed. MEASURED 2026-12-17 on the corpus: `vs.reader/inst-field` throws on
  `[[] -7 "a"]` and allocates the exception, over the model in classes 3, 4, 5 and 7 (class 4 at 31–34); the model
  stops at the throw. Holds and drops are reported, not gated, until step 5's first measurement shows how the
  kernel's counters line up with the model's.
- **The output.** `verdict-line` renders
  `VSM-DIFF: rows <n> agree <a> throws <t> no-claim <c> model-bug <m> cost-bug <k> resource <r>`. The check passes iff
  `model-bug` and `cost-bug` are 0, `agree` > 0, and every row is within its `:max-no-claim`. `vs prove --diff
  <rows.edn>` prints that line and exits 0 iff it passes. `scope-allowance` measures the 16 class counts one
  materialized scope allocates: a fn body that logs one block, lapped, minus the block.
- **Where the compiled side comes from.** A compiled program holds only the namespaces it links. Measured
  2026-12-11 on `ts/unit-6`: `(eval '(fn [x] (+ x 1)))` throws "eval needs the REPL: this artifact was compiled
  without it", and `(requiring-resolve 'eve.bin/varint-len)` answers nil in a program that does not require eve.bin
  (core.vs: "the require is the resolve's own lookup"). So a `:def` row is observed only in a program that requires
  its namespace. The test's ns requires `eve.bin` for its one `:def` row. `vs prove --diff` cannot compile rows read as
  data in its own process, so it writes a program (`vs.vsm.check/driver-source`): the program links `vs.vsm.check` and
  every `:def` row's namespace, and writes each `:form` row's fn as code beside its quoted form. It is written under
  `<cache home>/vs/prove/<sha256>/` and run with `<tree>/bin/vs run`. An `eve.*` `:def` row is refused there, by name:
  the front links `eve.*` only into a program under `src/`, `test/` or eve's own tree (`compose.vs`
  `eve-internal-requirer?`; measured: a program in the scratchpad requiring eve.bin exits 75, "no source for namespace
  eve.bin"), so such a row belongs in a test. `vs prove --census [<ns> …]` runs the translator over the recorded
  definitions of the namespaces named (every namespace under `records/` when none is). It reads `records/` and the
  sources they name under the tree, its first word (`vs.vsm.translate/set-tree!`): the native launcher opens only
  `/`, so a relative path read under `/`, and on 2026-12-14 the census listed 0 of `records/`'s 184 namespaces. It
  reads each namespace in parts of 256 record directories, a process a part (`--census-part <ns-dir> <from> <n>`,
  which prints `VSM-CENSUS-PART: <counts>`). A compiled program frees only what an atom's write replaces, and
  `translate-def` translates a definition with every definition it calls, so one process over `records/` ran out of
  slab (2026-12-14, 11:35-11:38 AM ET, rc 134). A part whose process gives no line is split in two, and one definition
  that still gives none is counted refused `no-answer`. Each namespace's line (`census: <ns> defs <n> translated <t>
  <reason> <k> …, <ms> ms`, on stderr) carries its refusals, so a run stopped part-way keeps them: the first run over
  `records/` (2026-12-14, 5:27-6:50 PM ET) printed them only in its last line and was stopped at 176 of 188 namespace
  directories. A kernel port's defn (its record's `link kernel`: WAT in the DSL, placed in its port module by the
  bake) is refused `kernel-port` before its span is sought. Its form is indented in its module's one top-level form,
  so the span search, which steps back to a `(` that opens a line, read every one `stale-record`, and scanned the whole
  module once per occurrence of a common name: one part of 128 `boot.vs` records ran past 12 minutes at 1.2 GB.
- **The corpus's rows: `vs prove --diff-corpus [<ns> …]`.** A recorded definition whose unit-1 type (its record's
  `type 1` line) gives every parameter an input kind is a `:def` row (`vs.vsm.check/def-row`; `:marked` when its
  source declares `{:vs/lang true}`, and `unit-n?` names that row's disagreements about numbers as waiting on unit N).
  A compiled program does not intern a definition the core carries as a var. Measured 2026-12-17 on main
  `f7957e9f391` with `bin/vs run` of a probe: `(resolve 'vs.compiler-utils/form-count)` and `(resolve 'vs.core/inc)`
  answer nil, `requiring-resolve` too, while a direct call answers 3 and `(resolve 'clojure.string/join)` answers its
  var. The first version filtered rows by `resolve` and read `VSM-ROWS: defs 32 rows 0 unmapped 6 unresolved 26` on
  `vs.compiler-utils` (12:25-12:31 PM ET). So a `:def` row's program calls its definition from a lambda
  (`call-text`, in `driver-source` too), and each namespace's rows are one program
  (`vs.vsm.check/corpus-driver-source`), compiled once by `<tree>/bin/vs compile`, built native once by
  `vs-aot --build`, and run by `vs-aot` in parts of 64 rows (`VSM-DIFF-PART: <part-summary>`), a process a part. A
  second probe the same day showed what that needs: a corpus fn as a value, in a map, a private definition
  (`vs.reader/ratio-integral`) and `*command-line-args*` under `vs-aot` all answer (compile 37 s, run 0 s). The
  second version's first run on `vs.compiler-utils` (12:43-12:50 PM ET, its program compiled and built in 142 s) read
  `VSM-DIFF: rows 26 agree 0 … no-claim 482`: every row refused, 262 calls `:unmodelled-fn` and 220 `:stale-record`.
  The stale ones were the translator's: a record's span length counts UTF-8 bytes, `subs` counts characters
  (`(count "a—b")` is 3), and the span search read that many characters, past any span holding a `—` or `…`. Every one
  of the namespace's spans matches its source byte for byte under `sha256sum`, and the kernel's sha256 hashes a
  string's UTF-8 bytes (its digest of `—` is `bda0…8d`, as `sha256sum`'s). `byte-span` now takes the characters whose
  encoding is the span's bytes. The 2026-12-14 census counted every such definition `stale-record` too.

### 2.7 The one foreign step: `vs recheck`

`vs recheck [--ansatz] [--keep <dir>]` is dispatched as `vs build` is. It compiles `toolchain/vs-recheck.vs` once per
key and runs it on the native launcher with the bridge on, because it spawns processes through `vs.host/proc-run`,
which `vs run` does not serve (`run.vs:875-881`). It runs in this order:

1. **Export.** `vs.vsm.export/write-ndjson!` writes the closure of the five groups' constants as lean4export NDJSON
   3.1.0, the format ansatz's writer and Lean's replay share (`kernel-validation.md:124-127`). It answers
   `{:declarations n :axioms #{…}}`. It then reads the file back with `vs.vsm.export/read-ndjson` and refuses to go on
   unless the environment it reads is the kernel's, declaration for declaration (ansatz's writer has the same
   fixed-point test, `kernel-validation.md:153-154`).
2. **Fetch, by the pins in `toolchain/recheck.pin`.** The file is written by the verb's `pin` word, never by hand, as
   `toolchain/release.pin` is. It has these lines:
   - `lean v4.33.1 <commit of the tag>`, with one `lean-archive <host> <sha256>` line per host;
   - `lean-replay 1611f9a4c1705ad8c74dc96625c74a683ed25a72 tools/lean-replay`: ansatz's commit and the directory
     whose Lake project is built;
   - `lean4export 15f6055e299ad5b89345e533cc2192f4cc00f659`, the rev `lake-manifest.json` pins.

   The verb fetches the Lean release archive for the host (`lean-4.33.1-<host>.zip`, with `curl`), checks its sha256
   and unpacks it with `unzip`. The hash is the host's own `sha256sum` (else `shasum -a 256`): the linux archive is
   896,280,645 bytes, past what one wasm memory holds, so `vs.toolchain.sha256`, which hashes a value in memory, is
   not used. It fetches ansatz at the pinned commit with `git` (a shallow fetch of that one commit), and checks out
   only `tools/lean-replay`; with `--ansatz` it also checks out `src`, `src-java`, `resources` and `deps.edn`.
   Everything goes into the cache home (`<cache home>/vs/recheck/<commit>/`), never into the source tree.
   It then runs `lake build` in `tools/lean-replay`, which fetches lean4export at its pinned rev. MEASURED 2026-12-11
   (step 2): the tag `v4.33.1` is commit `819816b2e0a3bf405af45ae5c7af2491d8f5bee6`, which the unpacked `lean
   --version` also prints; the four hosts' archives are `linux`, `linux_aarch64`, `darwin` and `darwin_aarch64`, their
   sha256s the `lean-archive` lines of the pin; `vs recheck pin` took 50.4 s with the linux archive already in the
   cache (three archives downloaded and four hashed), and the unpack and `lake build` 24.8 s. The release also has
   `.tar.zst` archives; the `.zip` is used because `unzip` is on the box measured and `zstd` is not.
3. **Lean's kernel.** `lean-replay <export>` must exit 0 and print `Accepted <n> declarations.`, where `<n>` is the
   export's count.
4. **ansatz's kernel, with `--ansatz`.** `ansatz.export.replay/replay-file` (`replay.clj:249`) is run over the same
   export through the Clojure CLI. This leg needs a JDK and the Clojure CLI on the box. It is optional and never runs
   by default. `vs.vsm.recheck/ansatz-build!` compiles ansatz's Java kernel (`src-java`, 22 files) once into the
   checkout's `classes/`, which `deps.edn`'s `:paths` name: the JDK's `javac -source 11 -target 11`, as `build.clj`'s
   `javac` task runs it, against `clojure -Spath`. `build.clj`'s `:build` alias is not used, because it also names a
   git dependency on a second repository. Both Clojure CLI runs download one file at a time (`-Sthreads 1`): MEASURED
   2026-12-11, Maven Central answered the parallel default `429 Too Many Requests` twice (a single request answered
   200), and the serial resolution fetched all 71 files in 7.6 s. `ansatz-replay!` runs `clojure -M -e` with a form
   that calls `replay-file` and prints `ANSATZ-STATS <ok> <errors> <total>`; ansatz accepts when errors is 0 and ok is
   the export's count.
5. **The line.** `VSM-RECHECK: declarations <n> axioms <list> lean accepted <n'> ansatz <accepted n'' | skipped>`. The
   verb exits 0 iff every checker that ran accepted every declaration and `axioms` holds no `sorryAx`.

Lean, lake, git, curl, unzip, the host's sha256 tool and, with `--ansatz`, the JVM run only inside this verb. They
are on no other VS path. No bash or Python runs any of it, nothing is vendored, and no tier runner gains a line.
`vs.vsm.recheck` is the one namespace that spawns (`vsm_vendor_test.vs` `only-the-recheck-spawns`), and it reads no
environment: the program `toolchain/vs-recheck.vs` reads the cache home (`XDG_CACHE_HOME`, else `~/.cache`) and hands
it over, because the analyzer gives a namespace named `vs.*` that carries no marker no host interop
(`analyzer.vs` `java-lowering?`), so `System/getenv` there is refused `No such namespace: System`. For the same
reason the two programs' namespaces are `vs-prove` and `vs-recheck`, not `vs.tool.*`.

### 2.8 The trust base

What a proved theorem rests on:

1. **`vs.vsm.kernel`**, the `.vs` CIC checker (§2.2).
2. **The VS compiler and runtime that run it.** The checker is compiled VS code, so the shipped pair and the kernel
   modules are in the base as well.
3. **The statements**, read by a person. The theorem tests rebuild each statement from its parts, so a change to one
   is a visible diff.

The independent re-check covers 1 and 2. Lean's kernel, an implementation that shares no code with VS, accepts the
same terms. Optionally ansatz's kernel, a third implementation, accepts them too. The re-check depends on the export
(§2.7 step 1). The export is a serialization with a read-back check, but that read-back runs in VS. A defect in the
writer that the reader mirrors could make Lean check something other than what the kernel checked. That defect would
have to keep every declaration well-typed in Lean, and the statements Lean sees can be printed from the export and read.
**Not in the base:** the surface elaborator, the tactics, the call-by-value runner (pinned against the kernel by `rfl`
tests), the translator and the observer (tested by the differential, which is a test, not a proof), and the 25k-line
analyzer (PLAN §6).

## 3. The work, in dependency order

Steps 0–9 add library namespaces outside the corpus and are built on the fast loop. Step 2's verbs change front sources
and move main only with packs (CLAUDE.md). Step 10 changes the analyzer: a probe pair, then a landing.

0. **Freeze the subset.** Read unit 0's census row for VsM (`docs/receipts/2026-12-11-type-system-phase0/`): the
   special forms and core operations the corpus's definitions reach. Write the initial `VsM.Op` list, and any kind §2.3
   left out of the model that the census puts in, as this unit's change list (rule 22). **Done 2026-12-11**: §2.3,
   "The op list" (113 constructors) and its change list.
1. **The checker.** `vs.vsm.kernel` and `vs.vsm.prelude`. Green: `vsm_kernel_test.vs` (TS-U6.12). **Done 2026-12-11**:
   `test/vs/vsm_kernel_test.vs` 40 passed, and `test/vs/vsm_kernel_lean_test.vs` 71 passed, which pins what Lean's replay
   compares: each recursor's level names, K flag and type, the iota rules, K, proof irrelevance and the Nat extension.
   The kernel has no eta for structures, so it refuses some terms Lean accepts. Whether Lean accepts every
   declaration it accepts is what step 9's replay measures.
2. **The verbs' frames.** `prove` and `recheck` in `main.vs` / `run.vs` / `help.vs`, `toolchain/vs-prove.vs`,
   `toolchain/vs-recheck.vs`, and `toolchain/recheck.pin` written by `vs recheck pin`. These land through the pack
   builder with a current front seed (CLAUDE.md, "Main moves only with its packs"). Green: `vsm_vendor_test.vs`
   (TS-U6.11), and `vsm_recheck_test.vs` `the-pin-names-the-commits`. **Done 2026-12-11** on `ts/unit-6`, the front
   not rebuilt: `test/vs/vsm_vendor_test.vs` 34 passed. The two programs were compiled and run directly on the native
   launcher (`bin/vs compile toolchain/vs-recheck.vs -o <wasm>`, then `src/engine/aot/out/vs-aot --host
   --inherit-env --dir /::/ <wasm> <tree> <words>`), because `bin/vs prove` and `bin/vs recheck` exist only once the
   front is rebuilt from the three changed front sources, which is the coordinator's landing. Measured:
   - `pin 1611f9a4…` wrote `toolchain/recheck.pin` (50.4 s); `fetch` unpacked Lean and built `lean-replay` (24.8 s);
   - the default word over the prelude printed `VSM-RECHECK: declarations 56 axioms none lean accepted 56 ansatz
     skipped`, exit 0 (0.37 s with the checkers in the cache): §7 Q2 is settled;
   - `vs-prove` printed `VSM-PROVE: declarations 56 groups 5 proved 0 theorems 6 stated 0 proved 0 other-axioms none`,
     exit 1: nothing is stated before step 8.

   `vsm_recheck_test.vs` stays in `test/xfail/` (it moved to `test/vs/` at step 9, 2026-12-12): its pin deftest's
   five assertions hold of the pin file as read, but the file is walled until step 9 by its export deftests
   (`vs.vsm.export: unknown constant VsM.capability_safe`).
   `--ansatz` and the export's read-back (`read-ndjson`) are step 9's. `test/vs/main_test.vs` lists the two verbs as
   front-only; that file was already walled at this pin before the change (`bin/vs test -v 'vs/main_test'`:
   `WALLED(run: form 1414 vs.main.read/core-publics)`), so the usage text is not checked by it here.
3. **The surface, the tactics and the universe.** `vs.vsm.surface`, `vs.vsm.tactic`, `vs.vsm.model`'s declarations.
   Green: `vsm_model_test.vs` `the-universe-is-checked` (TS-U6.1). **Done 2026-12-11** on `ts/unit-6`: the model is
   270 surface declarations, each checked by `vs.vsm.kernel` as it is added (`decls 270 failed 0`, 5.7 s), 642
   constants with the prelude's; `VsM.V` has 8 constructors, `VsM.B` 16 and `VsM.Op` 113. A proof the tactics build is
   a term the kernel checks like any other (`OK prove t.add0 #{}`; an `admit` is reported: `OK prove t.sorry
   #{"sorryAx"}`). Two defects the first run showed were fixed at their producers: the surface read a constructor's
   field group `[a b T]` as three fields, and `rw`'s motive lifted its body past the wrong binder, which the kernel
   refused (`type-mismatch: argument ?8 has type (((Eq Nat) ?5) ?7), expected Nat`). The tactics the step-8 proofs
   need are in and each is probed by a theorem the kernel accepts: `generalize` (with `:eq`), `discriminate` and
   `injection` (built from the recursor, as Lean's `noConfusion` is), `simp f …` (normal form with only the named
   definitions unfolded, over `vs.vsm.kernel/norm`, which no check uses), and `whnf :opaque [f …]`. A third defect
   was fixed: the surface named an arrow's binder `a`, which captured a statement's own `a`.
4. **The evaluator.** `VsM.eval` and the step-0 ops, with scopes, the tally's events, cells and CAS, host events,
   `evalf` / `resolve`, and the layout functions read from the kernel's code. Then `vs.vsm.run`. Green: the rest of
   `vsm_model_test.vs` (TS-U6.1). **Done 2026-12-11** on `ts/unit-6`: `test/vs/vsm_model_test.vs` 73 passed, 0 failed
   (`bin/vs test -v vsm_model_test`, 2 min 5 s with the compile). 64 of the 113 ops have a rule
   (`vs.vsm.model/ruled-ops`); the other 49, `evalf`, `resolve` and a `cast` to a named type answer `noclaim` with
   their name. A closed evaluation is a theorem by conversion (`Eq.refl`, 38 ms for the test's program). The runner
   evaluates by the kernel's own reduction, about 5 ms a loop iteration. Two of the skeleton's assertions were
   rewritten, with the reason beside each: a capture-free closure is a 24 B block (the skeleton had 0 B), and
   `Option`'s universe argument is written `Option.{0}`. The layouts other than a box (32 B) and a closure
   (24 B + 4 B a capture) are a first reading of the kernel's code, and the differential of step 6 is what pins them.
5. **The translator.** `vs.vsm.translate`. Green: `vsm_translate_test.vs` (TS-U6.2). **Done 2026-12-11** on
   `ts/unit-6`: `test/vs/vsm_translate_test.vs` 28 passed, 0 failed (`bin/vs test -v vsm_translate_test`, 1 min 53 s
   with the compile). Until step 10 the translator reads the FORM with VS's reader, not the analyzer's node, and
   takes a macro apart with `macroexpand-1`. `dotimes` is the exception: VS expands it in the compiler (`macros.vs`
   `dotimes-core`) and its `macroexpand-1` hands the form back unchanged, so the translator writes that expansion
   itself, form for form (2026-12-12; the atom row was refused `:unmodelled-fn` at it). A recorded definition is found by its record: `source`, then the text
   from the start of a line that opens a form naming the definition, `len` bytes long (`byte-span`; read as characters
   until 2026-12-17, which refused a span holding a multi-byte character `:stale-record`), whose sha256 is the
   span's (`eve.bin/varint-len` is a 95-character span of `vendor/eve/src/eve/bin.cljc`). A definition it reaches by
   name is translated once into the program's `vars`; a fn's value is compile data (`bfn`). Refused by name: `:interop`,
   `:spawn`, `:letfn`, `:dynamic-var`, `:dispatch`, `:regex`, `:multi-arity`, `:catch-class`, `:nested-def`,
   `:unmodelled-fn`, `:non-constant-def` (a `def` whose value is neither a fn nor a constant, such as
   `(def label-counter (atom 0))`: its state lives across calls; `:unmodelled-fn` until 2026-12-17), `:unmodelled-form`,
   `:no-record`, `:stale-record` (a record whose span is not in its source: the
   source changed after the record was minted; before 2026-12-14 these read as `:no-record`), `:unreadable`. Observed: a probe program that required
   `vs.crypto` printed nothing in 7 minutes (`timeout 420 bin/vs run <probe>`, exit 124, twice); with
   `vs.toolchain.sha256` in its place the same probe answered in 1 min 47 s with the compile.
   **Correction, 2026-12-12: not a hang.** Re-derived at `61cf47e78`, each run alone. A program of `(ns probe1
   (:require [vs.crypto :as c]))` and two `println`s answered right (`sha256-hex "abc"` → `ba7816bf…f20015ad`), exit 0,
   in 6 min 18 s (09:17:41-09:23:59 UTC); run again, 3 min 48 s, both lines printed in the last second. With
   `vs.base.crypto` in its place it took 44 s. `bin/vs compile --print-sources` lists 116 sources composed in front of
   it, 51 of them eve's (vs.crypto requires eve.crypto, which requires eve.net.ed25519, eve.net.edwards and
   eve.net.bigops). `vs run` serves a file by its definitions' records only when nothing is composed in front of it
   (`src/vs/main/run.vs:106-108`, `run-incremental`); such a program is compiled whole on every run. The 2026-12-11
   probe compiled a larger body of its own on top of that; that it passed 420 s for this reason is consistent with
   these times, not measured. The cost is the run path's, not this unit's, and is reported to the coordinator.
6. **The differential check.** `vs.vsm.observe`, `vs.vsm.check`, and `vs prove --diff` / `--census`. The first
   measurement is the per-scope allowance. Green: `vsm_differential_test.vs` (TS-U6.9, TS-U6.10). Its `VSM-DIFF` line
   is the unit's first measurement (§5). Its rows are this test's own forms and unmarked recorded definitions. The
   rows at the wrap edges and over the corpus's definitions agree only after unit N, because today's compiler throws
   on long overflow and the corpus answers JavaScript's numbers (§6).
   **The seed rows, 2026-12-12**, `bin/vs run test/xfail/type-system/u6/vsm_differential_test.vs` on this box, each
   line read off its own run:
   - Before the fixes below, the line was agree 119, no-claim 40, cost-bug 19.
   - 1:58-2:04 AM ET, with the observer reading its arguments before its first lap (§2.6) and the translator writing
     `dotimes` (step 5): `VSM-DIFF: rows 7 agree 139 throws 0 no-claim 20 model-bug 1 cost-bug 6 resource 0`.
   - 2:16-2:21 AM ET, with the carry (`(cast 4 loop)`, §2.3): cost-bug 0. The six had been `eve.bin/varint-len` past
     i32.
   - 2:26-2:32 AM ET, with the map rules (§2.3 Maps): `VSM-DIFF: rows 7 agree 159 throws 0 no-claim 0 model-bug 1
     cost-bug 0 resource 0`; 18 passed, 3 failed. The three failures are unit N's. `(+ 65536 Long/MAX)` throws
     `ArithmeticException` on the machine and wraps in the model (the model-bug), and `overflow-wraps` fails for the
     same reason.
   The model's key hash was checked first, 2:24-2:26 AM ET, against the kernel's own `rt-xxh3-128!` over the same
   canonical bytes: 18 keys of 3 to 16 bytes, equal byte for byte. `vsm_model_test`'s `a-keys-hash-is-the-kernels`
   pins it.
   **The one probe pair (rule 22), its change list frozen 2026-12-14 before the build.** The base
   `claude/brave-babbage-fnyrq0` `9fdefce30cc` (C, 10:57 AM ET: every lane on it), merged into `ts/unit-6`
   (`c8ac63fc6a1`), and unit N's L1 on that base (`ts/unit-n` `7bad44983`: its merge `30aef635f` and two ledger
   commits), which makes user code's long overflow wrap (PLAN §3a). Unit 6 adds nothing to the corpus here: its
   commits on this pair are the census fix (`vs.vsm.translate`, `toolchain/vs-prove.vs`) and this document, none of
   them a corpus file, so the pair is the base and L1. Step 10 (§3) is not on it: its consumer, unit 5's certificate
   (§6 row 5), is not on this base. The build: `bin/vs build --jobs 4 --link <work>`, alone, in the background, with a
   log, judged by its own lines (the harvest, the check's `stale 0 · doubled 0`, `linked …`). On the pair, each test
   alone with `VALUESCRIPT_PATH=<work>/link/byform.wasm`: `vsm_differential_test` (the three wrap assertions must pass),
   then `vsm_kernel_test`, `vsm_model_test`, `vsm_translate_test`, `vsm_theorems_test`, `vsm_recheck_test`.
   **The pairs, 2026-12-14.** The one pair became four. Each was rebuilt for a change that arrived after the one
   before it linked: two base moves (the coordinator's "merge it before your next pair") and the coordinator's
   2:47 PM ET assignment, the session cid fold below. Each pair was built alone with `bin/vs build --jobs 4 --link
   <work>`, and its records were committed after it linked:
   - pair 1 (`e7dd6e140`, from `d8d89bb5a`: the base `9fdefce30cc` and L1): stale set 658 records in 14 files,
     `RECORDS-CHECK: definitions 22990 · stale 0 · doubled 0`, linked `a97ad26c33840f1b` at 12:58:20 PM ET.
   - pair 2 (`f36c835d5`, the base `4a1a7c12c1e`): 3 records in 2 files, definitions 22991, stale 0, doubled 0,
     `98ba674453d81b6e` at 1:36:35 PM ET.
   - pair 3 (`f7d009820`, the base `697bfb3208f`, the three cut constants): 3 records in 1 file, definitions
     22991, stale 0, doubled 0, at 1:54:31 PM ET.
   - pair 4 (`5f74655bb`, from `0b4fa9a46`: the base `cb8901739ac` and the fold): 7 records in 3 files,
     `KERNEL-ENCODE-PARITY: 510/510 equal`, definitions 22992, stale 0, doubled 0, `998eb162ad9b1897` at
     3:35:34 PM ET.

   Lost time (rule 22): pair 4 first started at 3:14 PM ET without the base note of 3:10 and was stopped at 3:18. Its
   half-written kernel records were restored, and it was rebuilt from the merge. About 4 minutes, and foreseeable:
   the mailbox is read before a long build.

   **The coarse walk every vsm test took, and the fold.**
   - On pairs 1-3, and on the installed main pair, every `vs.vsm.*` test compiled with THE CORE's walk off its mint
     rule: E field 3 nonzero, the coarse fallback. The program was linked over the full template, and its source map
     ran out of slab.
   - The origin was not in the vsm sources. A per-namespace bisection on pair 3 read all five clean (`(ns bis (:require
     [vs.vsm.X])) (println 1)`, `E … 0 0`).
   - The walk's `O` line named one form of the Java prelude's served stream: `java/util/UUID.vs`'s
     `register-class!`. A test that quotes a Java class name in its data is served that stream.
   - That form's method fns are closures minted under THE SESSION's exec (`vs.wasm.backend` d-emit-mkclo). Their mint
     takes the operand `i32.const C · i32.const 65536 · i32.lt_u · if (result i32) · i32.const C · else · i32.const C
     · call <h.V> · i32.load offset=20 · end`.
   - THE LINK's rule (3) rewrote each `C` to its row `R`, below 65536. The walk read the `if` as unknown, so the mint's
     cid was unknown.
   - The fold (`c38894971`, `boot.vs` `$lk_sesscid`): rule (3) writes that whole operand as `i32.const R`.
   - `bin/vs compile <f> -o <out>` with `VALUESCRIPT_PATH=<pair>/link/byform.wasm`, each alone:

     | program | pair 3 | pair 4 |
     | --- | --- | --- |
     | `(ns uq) (println (count (str '(java.util.UUID/randomUUID))))` | `O 25234 0 2 0` · `E 1035 16306 34361921 0` · L 16,175,726 | `E 10518 406632 0 0` · L 4,433,946 |
     | `test/vs/vsm_translate_test.vs` | the same `O` · `E 1035 16306 34361921 0` · L 17,283,789 | `E 13137 532628 0 0` · L 5,359,350 |

     The installed pair (fallback on) read uq at `E 574 9490 33974913 0`, 4,211,718 B.
   - On pair 4 both compiles still end with "the source map was not attached: out of memory", rc 1, even though E
     field 3 is 0. That is a separate cause: the attach tool on a pair with no core (the coordinator's, 2:26 PM ET).
     So the tests below ran with `VS_SOURCEMAP=0`.

   **The tests on the pairs**, each alone, `VS_SOURCEMAP=0 VALUESCRIPT_PATH=<pair>/link/byform.wasm VS_TEST_DIR=<dir>
   bin/vs test -v <name>`:

   | test | pair 3 | pair 4 |
   | --- | --- | --- |
   | `vsm_differential_test` (xfail) | FAIL 20 passed, 1 failed | FAIL 20 passed, 1 failed |
   | `vsm_translate_test` | PASS 41 | PASS 41 |
   | `vsm_model_test` | PASS 120 | PASS 120 |
   | `vsm_kernel_test` | PASS 40 | PASS 40 |
   | `vsm_theorems_test` | PASS 14 | PASS 14 |
   | `vsm_recheck_test` | WALLED (`run trap: <wasm function 4927>`) | WALLED (`run trap: <wasm function 4928>`) |
   | `vsm_kernel_lean_test` | PASS 71 | PASS 71 |
   | `vsm_vendor_test` | PASS 62 | PASS 62 |
   | `vsm_node_test` (step 10a, new; xfail) | — | FAIL 28 passed, 1 failed at `9f181843a` (20 / 1 at `f0c35d4d2`, 12 / 9 before) |

   **What the reds are** (each read to its assertion: the test compiled, then run natively, as `vs test` runs it on
   an rc-70 module: `src/engine/aot/out/vs-aot --names <names> --dir "$PWD::/" <module>`):
   - `vsm_differential_test`'s one failure is `cost-bug 0`: `VSM-DIFF: rows 7 agree 160 throws 0 no-claim 0 model-bug 0
     cost-bug 40 resource 0`. The 40 are 20 runs each of `(fn [n] (loop [i 0 acc 0] …))` and `(fn [n] (let [a (atom
     0)] (dotimes [i n] (swap! a + i)) (deref a)))`: one class-5 block measured on every run, which the model does not
     charge. `vsm_node_test`'s one failure is the same row: `cost-bug 21` at `f0c35d4d2` (its 20 runs, and one run of
     `(+ x y)` at `[0 -7]` with an extra class-4 block, the check's own defect below), `cost-bug 20` at `9f181843a`,
     all 20 the loop row.
   - **The model is right; the rung no longer takes the frame.** The loop alone, `(defn lp [n] (loop [i 0 acc 0] (if (<
     i n) (recur (inc i) (+ acc i)) acc)))`, as `(def lpf (fn …))` and as a fn in a vector, measured with
     `vs.memstat/lap!` around `(lp 5)` against a do-nothing call:

     | pair | tree | class 5, row / baseline | the frame's code |
     | --- | --- | --- | --- |
     | installed `4be8653ef` | — | 3 / 3 | `lb2/lp` twice (the guard and the rung copy), 138 i64 instructions |
     | pair 1 | `9fdefce30cc` + unit N's L1 | 4 / 3 | boxed |
     | pair 4 | `cb8901739ac` + L1 + this unit | 4 / 3 | boxed: `num-lt` `num-inc` `num-add` calls, `i` and `acc` boxes kept by `r.cy` in a carry scope |

     The extra class-5 block is that carry's keep block (§2.3). `VS_RUNG=why` names no line for the frame (no RUNG-OFF,
     SCOPE-OPEN or T1-OFF: the frame scan found no `num-*` op), and `VS_T1=0` changes nothing. By elimination over the
     three pairs this unit first named unit N's L1 (`72b1ce67a` `433bd7cf3` `97df4962e` `515e062ac` `9f7892f39`): the
     bound edge and the hook fix are not in pair 1, which boxes too. **That attribution is withdrawn** (5:31 PM ET).
     The elimination had no pair built from `9fdefce30cc` without L1: the rows' agreement on `9fdefce30cc` was read
     with the installed front (`bin/vs test`, 4:00-4:15 PM ET), not on a pair of that tree. And the coordinator's
     landing pair, which has no L1, shows the same symptom: a definition without its own frame
     (`vs.toolchain.wasm/uleb`). The coordinator found the base defect (5:50 PM ET, `c57b3a62ceb`): a required
     `{:vs/lang true}` namespace's function read a number argument through `runtime.unbox-i32`, which took a float
     box's low word. The loop rows are re-measured on a pair with that fix. The model is not changed to follow it.
   - `--long-overflow throw` reached nothing on this path: the differential compiled with it is byte-identical (`cmp`)
     to the compile without it, on pair 4. Reported.
   - The differential's own compile is still coarse on pair 4: `E 1034 16295 1 0`, no `O` or `P` line (field 3 = 1:
     X+0 set with no reason, `boot.vs` 9732 or 9854).
   - `vsm_recheck_test`'s wall is the pair's, not the test's: on the installed pair it passed, 1072 passed, 0 failed
     (`bin/vs test -v vsm_recheck_test`, 5:09:59-5:19:48 PM ET). On pair 4 its native run trapped "out of memory …
     building a vector" under `vs.cljs.json/read-value` ↔ `read-object` (its `read-ndjson` of the export), with the
     test's own compile clean (`E 13213 555752 0 0`): the signature of the coordinator's base defect of 4:53 PM ET (a
     language namespace's position arithmetic read as a float box), which the coordinator owns.
   - One of `vsm_node_test`'s cost-bugs was this unit's check (`9f181843a`): `check-rows` measured its baseline lazily,
     after the first call, and the first observed call of a process pays the observer's first-use blocks (one class 3,
     one class 4; a do-nothing call read `[0 0 0 1 6 3 …]` first and `[0 0 0 0 5 3 …]` after, on the installed pair and
     pairs 1 and 4). The baseline and the scope allowance are now measured before the first row.
7. **The judgments.** `vs.vsm.typing` (§2.4), with the vocabularies units 1, 3, 4, 5 and 7 hand over (§6). No test turns
   green on this step alone. **Begun 2026-12-11** on `ts/unit-6`: `vs.vsm.typing` declares §2.4's vocabulary for
   group 1 (`VsM.Own`, `VsM.Row`, the `VsM.Ty`/`VsM.Tys` mutual block with P3 §5.2's names and PLAN §4's collections,
   `VsM.Ctx`, `VsM.ValTy`, `VsM.EnvTy`, `VsM.HeapOk`, `VsM.HeapLe`, `VsM.OutTy`, `VsM.ProgOk`, `VsM.HasType`), checked
   by the kernel over the model's environment. HasType grows rule by rule, and `vs.vsm.typing/coverage` counts what it
   covers (the `VSM-COVERAGE` line of `vs prove`). As of this commit: six rules (a literal of a typed kind, a local,
   `let`, `if`, `do`, and a binary op typed by `VsM.OpTy2`, which holds the long comparisons). `VsM.ValTy` gives a
   value to the scalar types and `any` only. `VsM.HeapOk` says only that no block sits at or past `next`, which is
   what these rules use. `VsM.ProgOk` is `True`, since no rule reads the program's code or vars yet. Each is a
   hypothesis of the theorems, so a stronger one is added in the commit that adds a rule needing it. Group 2's
   vocabulary (`TallyInv`, `NoFreeWhileHeld`, `Balanced`, `Rule`, `RuleApplies`, `applyRule`, `Equiv`), group 5's
   (`RowWithin`, `TraceWithin`) and group 4's (`Q`, `Lin`, `Bound`, `HasCost`, `sizes`, `Within`) come with their groups.

   **Unit 1's rules read (2026-12-14).** Unit 1 hands its inference rules over as data: `vs.analyzer/ty-rules`, 31
   rows `[id premises conclusion]` (U1 §2.7, §6 row 1 here). `vs.vsm.typing/unit1-rules` classes each, in the
   analyzer's order, against `VsM.HasType`: `:mirrored` (HasType's constructors type every form the rule types),
   `:partial` (some; the row names the rest), `:gap` (VsM has the form and HasType no rule for it), `:unmodelled` (the
   translator refuses the form by name) or `:algorithmic` (a step of inference, not a rule of the declarative
   judgment: unification, splitting, an instance lookup, generalization; `ground-call` and `gen-ambiguous` are this
   unit's obligations by U1 §2.7). Read on 2026-12-14: mirrored 2 (`do`, `let`), partial 3 (`lit`: no nil, string or
   regex literal; `if`: no join and no narrowing; `call-arity`: only the long comparisons, by `prim2`), gap 13,
   unmodelled 4, algorithmic 9. `coverage` carries the counts, and `VSM-COVERAGE` ends `unit1 mirrored <m> partial <p>
   gap <g> unmodelled <u> algorithmic <a> of <n>`. `test/vs/vsm_typing_test.vs` holds the table's ids equal to the
   analyzer's, in order, and every constructor it names to a rule of HasType, so a rule unit 1 adds is red there until
   it is classed. The gaps are step 7's remaining work, each a HasType rule with its case of theorem 1.

   **The var rule (2026-12-14).** `VsM.HasType.glob`: a var the program binds (`varAt (Prog.vars p) name = some v`)
   has any type `t` its value has in every heap (`∀ H, ValTy H v t`). The premises name the value itself, so
   `VsM.ProgOk` stays `True`. Its case is in each proof that takes HasType apart (`sound_ev`, `keeps_ev`,
   `ckeeps_ev`). Four of unit 1's rows move: `var-dynamic` and `var-unknown` conclude `any`, at which `glob` types
   every bound var, so they are mirrored. `var-mono` and `var-inst` are partial, since a defn's value is a closure
   (`vref`), which `ValTy` types only at `any` until `tfn` has a value. Counts now: mirrored 4, partial 5, gap 9,
   unmodelled 4, algorithmic 9.

   **Throw and eval (2026-12-14).** `VsM.HasType.throw1`: `(throw e)` has any type `t` when `e` is typed and the
   row throws (`Row.throws r = true`), since the model answers `thrown` and theorem 1's `Post` allows that only where
   the row throws. `VsM.HasType.evalf`: `(eval x)` has type `any` at any row; the model answers `noclaim`, of which
   `Post` claims nothing. Both cases are in `sound_ev`, `keeps_ev` and `ckeeps_ev` (`throw1` through `Post.bind`,
   `Keeps.bind` and `CKeeps.bind`; the last two take `sound_ev` for the operand). Two of unit 1's rows move to
   partial: `recur-throw` (its throw half; `recur1` has no rule until `loop1` has one) and `eval` (`(load-string s)`
   is no `evalf`). Counts now: mirrored 4, partial 7, gap 7, unmodelled 4, algorithmic 9. Measured at `9d146d390` on
   probe pair 4 (`998eb162ad9b1897`, `VS_SOURCEMAP=0`): `vsm_typing_test` 115 passed, 0 failed (8:31–8:34 PM ET);
   `vsm_theorems_test` 14 passed, 0 failed (8:34–8:42 PM ET); `vsm_kernel_lean_test` 71 passed, 0 failed (8:54 PM
   ET). `bin/vs recheck --keep <dir>`, 8:56:58–9:06:51 PM ET, exit 0: `declarations 1096 axioms none lean accepted
   1096 ansatz skipped export 1bd7f8bf…`; then
   `bin/vs test -v vsm_recheck_test` on the installed pair, 9:06:51–9:15:28 PM ET: 1075 passed, 0 failed.

   **Nil and narrowing (2026-12-14).** `VsM.ValTy` is now `VsM.ValTy0` (the scalar kinds and `any`) with `nilOr` over
   it: a value of `nilOr t` is nil or a value of `t`. `VsM.LitTy.vnil` types the nil literal at any `nilOr t` (the
   constructor is `vnil`: in a quoted declaration `(nil …)` reads as the nil value and names no constructor).
   `VsM.HasType.ifNil` types `(if x a b)` on a local `x` of type `nilOr t0`: `a` is typed with `x` at `t0`
   (`VsM.ctxSet`), `b` with the context as it is. Its proof is written once, over any post (`VsM.ifNil_step`: the test
   is the local's own value, so a truthy one is no nil and `VsM.ValTy.narrow` gives it `t0`; `VsM.EnvTy.set`), and used
   by `sound_ev`, `keeps_ev` and `ckeeps_ev`. `occ-nil` is partial (the tests `(nil? x)`, `(some? x)`, `(seq x)` and
   the else arm's narrowing have no rule). Counts now: mirrored 4, partial 8, gap 6, unmodelled 4, algorithmic 9.
   (2026-12-15: unit 1 added `pred-improve`, a step of inference, with its faster solver: 32 rows, algorithmic 10.
   Measured 2026-12-16 on landing #19's pair: `vsm_typing_test` with the new count, below the loop rule.)
   Measured on probe pair 4 (`VS_SOURCEMAP=0`): `vsm_typing_test` 120 passed, 0 failed, and `vsm_kernel_lean_test` 71
   passed, 0 failed, at `c224b3df0` (9:21:53–9:24:47 PM ET); `vsm_theorems_test` 14 passed, 0 failed, at `15d3d36b1`
   (9:25:30–9:34:10 PM ET). `bin/vs recheck --keep <dir>` at `15d3d36b1`, 9:34:10–9:44:10 PM ET, exit 0:
   `declarations 1105 axioms none lean accepted 1105 ansatz skipped export afa8fcfe…`; then
   `bin/vs test -v vsm_recheck_test` on the installed pair, 9:44:10–9:54:14 PM ET: 1088 passed, 0 failed.
8. **The proofs**, one group at a time, each its own commit: theorem 1, then 2, then 5, then 3 rule by rule, then 4
   once unit 7 fixes `VsM.Bound`. Green: `vsm_theorems_test.vs`, one deftest per group (TS-U6.3 … TS-U6.7).
   **Group 1 done 2026-12-11** on `ts/unit-6`, over HasType as it stands (step 7's note): `VsM.type_sound` is accepted
   by `vs.vsm.kernel` and rests on no axiom. Its statement is §2.5's, unchanged. The proof is by induction on the fuel:
   `VsM.sound_ev` proves `VsM.Post` (an `ok` answer has its type and a heap that is `HeapOk` and extends the input's;
   a `thrown` answer is allowed by the row; `recur` and `stuck` never happen; `timeout` and `noclaim` claim nothing)
   for every fuel, for every rule of HasType, through 15 lemmas (`VsM.Post.*`, `VsM.EnvTy.lookup`,
   `VsM.OpTy2.sound`). The other five statements are stated with `(admit)`. `vs prove` printed, after the compile, in
   21.2 s: `VSM-COVERAGE: hastype-rules 6 e-forms 6/17 ops 5/113 rules-applying 0/8 hascost-rules 0` and
   `VSM-PROVE: declarations 800 groups 5 proved 1 theorems 6 stated 6 proved 1 other-axioms sorryAx`.
   `VS_TEST_DIR=test/xfail/type-system/u6 bin/vs test -v vsm_theorems_test`: 9 passed, 5 failed. Every statement is
   definitionally the test's own, and the five failures are the five unproved theorems' `sorryAx`. VS's `deftest`
   runs at load (`macros.vs` M08), so the file read nothing at all until every group's vocabulary existed: a name a
   statement used and the environment lacked walled it (`WALLED(run: form 413 … unknown name VsM.TallyInv)`).
   The theorem holds for the programs HasType types, and today that is 6 of VsM.E's 17 forms: a literal, a local,
   `let`, `if`, `do`, and five of the 113 ops (`< <= > >= ==` on longs). Each rule added to HasType extends
   `VsM.sound_ev` with its case in the same commit.
   **`VsM.ownership_sound` (group 2) and group 5 done 2026-12-11** on `ts/unit-6`, over the same HasType: both are
   accepted and rest on no axiom, their statements §2.5's. Both follow from `VsM.keeps_ev`, by induction on the fuel:
   the relation `VsM.Keeps` between the state an evaluation is given and the state it ends in, whatever it answers,
   timeout included, which theorem 5 needs. No rule of HasType yet allocates, holds, drops or calls the host, so
   `Keeps` says the heap and the trace are unchanged. A rule that does any of these widens `Keeps` to what it does and
   proves that, in the commit that adds the rule. `vs prove` printed in 34.8 s:
   `VSM-PROVE: declarations 811 groups 5 proved 2 theorems 6 stated 6 proved 3 other-axioms sorryAx`. Group 2 is not
   proved: `VsM.owned_update_unobservable` is stated, as are `VsM.rewrite_sound` and `VsM.cost_sound`. They quantify
   over `VsM.RuleApplies` and `VsM.HasCost`, which have no rule yet (`rules-applying 0/8 hascost-rules 0`), so a proof
   of them now would be of nothing, and none is written. `vsm_theorems_test`: 11 passed, 3 failed (those three's
   `sorryAx`). Lean 4's kernel re-checked the same environment, proofs included: the recheck program, compiled and run
   on the native launcher as at step 2, printed `VSM-RECHECK: declarations 811 axioms sorryAx lean accepted 811 ansatz
   skipped` in 43.6 s, exit 1 because `sorryAx` is still among the axioms.
   **`Keeps` rebased (2026-12-14), ahead of the loop rule.** A loop opens a scope and closes it, keeping its values into
   the scope around it: it holds blocks and adds events, so "the heap and the trace are unchanged" cannot carry it.
   `VsM.Ext s0 s` is now what groups 2 and 5 read of it: no new cell (a location with no cell in `s0` has none in
   `s`), `TallyInv` kept, and every event added plain (`VsM.Ev.plain`: no `free`, no `host`, no `evalIn`;
   `VsM.allPlain` over the trace). From it `NoFreeWhileHeld` follows by `VsM.plain_nfwh` (a plain trace frees
   nothing), `TraceWithin` by `VsM.plain_within` (it calls no host), and `Balanced` because no cell is new. The
   statements of `ownership_sound` and `capability_safe` are unchanged. Measured on probe pair 4
   (`VS_SOURCEMAP=0`): at `29d9d97bb` `vsm_theorems_test` walled at form 424, `VsM.ownership_sound`, "injection: heq
   is not an equation". `revert hk` reverts every hypothesis stated after `hk`, so `hp0`, stated before it, came
   back as a premise. Fixed in `234aa7860` (`hp0` stated after the intro): 14 passed, 0 failed (10:01:20–10:09:25 PM
   ET). `bin/vs recheck --keep <dir>` at `234aa7860`, 10:09:25–10:19:17 PM ET, exit 0: `declarations 1114 axioms
   none lean accepted 1114 ansatz skipped export 5480b964…`; then `vsm_recheck_test` on the installed pair,
   10:19:17–10:29:19 PM ET: 1097 passed, 0 failed.
   **The tally, one location at a time (2026-12-14), what the loop's scope close reads.** A scope closes by keeping its
   values into the scope around it and flushing. `VsM.tally_keepPush` (a keep under an open scope: a hold, and the
   location on the innermost scope's keeps) and `VsM.tally_markKept` (a keep with no scope open) keep `TallyInv` when
   the kept cell has no children and a freed cell has no holders (`VsM.FreedZero`, new in `vs.vsm.typing`). A keep of
   a cell with children could bring a freed cell's children back into the count; the loop rule keeps only scalars,
   whose cells have none. `VsM.FreedZero.set` and `VsM.qz_setCell` carry `FreedZero` and `VsM.Flushed` (no queued
   block at count zero) through a set, and `VsM.flush_flushed` says the flush of a flushed heap changes nothing.
   Measured at `4f767a523` on probe pair 4 (`VS_SOURCEMAP=0`), one chain: `vsm_theorems_test` 14 passed, 0 failed
   (10:31:00–10:39:41 PM ET); `vsm_typing_test` 120 passed, 0 failed (10:39:41–10:41:42 PM ET); `bin/vs recheck
   --keep <dir>`, exit 0, `declarations 1142 axioms none lean accepted 1142 ansatz skipped export cab492f6…`
   (10:41:42–10:51:34 PM ET); `vsm_recheck_test` on the installed pair, 1097 passed, 0 failed (10:51:34–11:02:45 PM
   ET).
   **The loop rule (2026-12-14).** `VsM.HasType` is now one mutual block with `VsM.HasTypes` (expressions in order,
   at a list of types) and `VsM.HasTypeB` (a loop's body: an expression with no loop in it, or a `let`, `if` or `do`
   whose tail is one, or a `recur1` there whose arguments have no loop and are typed at the loop's binding types).
   `VsM.HasType.loop1` types `(loop [x i …] body)` at `t` when the inits are typed at `ts`, the body is typed by
   HasTypeB over the bindings (`VsM.ctxOf`: the last one is local 0, as `VsM.evLoop`'s `revAppend` puts it), every
   binding type and `t` are scalar (`VsM.allScalar`, `VsM.Ty.scalar`), and the row does not throw. Each premise is one
   the proof reads. A loop's pass opens a scope, and its close keeps the pass's values into the scope around it, a
   hold for each value that is a reference. Scalars are lone (`VsM.Lone`: no reference, or a box with no children),
   and a lone keep keeps `TallyInv`, while a kept value with children could bring a freed cell's children back into
   the count. A body with no loop leaves the heap as the scope opened it (`VsM.Still`), so the close finds its scope
   empty and its flush frees nothing (`VsM.close.out`, from `flush_flushed`). A thrown value would close the scope too,
   kept at any type, so a throwing loop has no rule. `VsM.HeapOk` is now `Fresh ∧ FreedZero ∧ Flushed`: the close
   needs the last two, and group 2's statement takes `HeapOk` as it stood in the spec. The proof is five walks at
   once, by induction on the fuel (`VsM.sound_walk`): A, a typed expression answers its type (`VsM.Post`); SA, one
   with no loop is still; B and SB, the same of a loop's body, whose recur answers values at the binding types
   (`VsM.PostB`); C, one pass of a loop over such values answers its type and keeps its state out (`VsM.KeepOut`: no
   new cell, cells only gain holders, `HeapOk`, `TallyInv` and a plain trace kept, the cost's blocks unchanged). A at
   j+1 reads A and C at j; C at j+1 reads B and SB at j+1, since the body runs at the loop's own fuel, and C at j for
   the recur, which re-enters the loop over literals (`VsM.evArgs_lits_cases`: they answer themselves, or time out at
   fuel 0). `VsM.sound_ev` is A, its statement unchanged; `keeps_ev` and `ckeeps_ev` take a loop's arguments by
   `VsM.args_rel` and its pass by C. `loop` is partial (a nested loop, a loop over any other type, a loop that throws,
   and a recur under an occurrence test have no rule), and `recur-throw` names `loop1` for its recur half. Counts then,
   of 31: mirrored 4, partial 9, gap 5, unmodelled 4, algorithmic 9. With unit 1's `pred-improve` (a step of
   inference, so algorithmic), counts now, of 32: mirrored 4, partial 9, gap 5, unmodelled 4, algorithmic 10.
   Checked 2026-12-14, 11:49:04–11:59:12 PM ET, on probe pair 4 (`VS_SOURCEMAP=0`) by a scratch harness that runs the
   declarations through `vs.vsm.surface/run-decl` with the tactics: the judgments, none refused, and 332 theorem
   declarations, none refused. Three script slips were fixed first, none a gap in the proof: a binder named `s`
   hidden by a constructor field named `s` (`VsM.keep.out`'s state is `s0`), a `subst` over a binder bound before the
   variables the equation's other side mentions (`VsM.close.top`'s binders reordered), and a misplaced closing
   parenthesis in the loop arm of `keeps_ev` and `ckeeps_ev`.
   Measured at `6736e753c` (`VS_SOURCEMAP=0`), one chain: on probe pair 4, `vsm_theorems_test` 14 passed, 0 failed
   (12:00:40–12:10:21 AM ET, 2026-12-15) and `vsm_typing_test` 124 passed, 0 failed (12:10:21–12:12:13 AM ET); `bin/vs
   recheck --keep <dir>`, exit 0, `declarations 1256 axioms none lean accepted 1256 ansatz skipped export eb72bf1c…`
   (12:12:13–12:22:29 AM ET); `vsm_recheck_test` on the installed pair, 1239 passed, 0 failed (12:22:29–12:32:56 AM
   ET).
   Measured 2026-12-16 at `8a26d0e5f3d` on landing #19's installed pair `a0388bd686e1352b` (`VS_SOURCEMAP=0`), one
   chain: `vsm_theorems_test` 14 passed, 0 failed (2:08:32–2:27:36 PM ET); `vsm_typing_test` 127 passed, 0 failed
   (2:27:36–2:30:57 PM ET), `the-counts` at 32 rows, algorithmic 10 (the 3 over pair 4's 124 are `pred-improve`'s
   three checks in `a-class-is-one-of-five-and-its-constructors-agree-with-it`); `bin/vs recheck --keep <dir>`, exit
   0, `declarations 1256 axioms none lean accepted 1256 ansatz skipped export eb72bf1c…`, pair 4's export byte for
   byte (2:30:57–2:43:14 PM ET); `vsm_recheck_test` 1239 passed, 0 failed (2:43:14–2:55:09 PM ET). Each step took
   longer than on pair 4 (theorems 19 m 4 s against 9 m 41 s); why was not measured.
   **Group 3, `VsM.rewrite_sound`, done 2026-12-11** on `ts/unit-6`, over `VsM.RuleApplies` as it stands: one rule,
   never-build (PLAN §5), so `rules-applying 1/8`. `VsM.RuleApplies.neverBuild` holds of `(count (vector a …))`
   whose arguments are each typed in G (`VsM.AllTyped`), and `VsM.applyRule` rewrites it by `VsM.rw.neverBuild` to
   the arguments in sequence, then their count as a literal (`VsM.seqAll`, `VsM.lenEs`). The proof, `VsM.nb.sound`:
   both sides evaluate the arguments alike (`VsM.evArgs`, call its answer R). The source then builds the vector and
   counts it; the target answers the count. Building allocates and holds, and neither is a host event, so the
   observations agree (`VsM.Quiet`, `VsM.vector_ok`, `VsM.count_vec`). Typed arguments are never stuck and never a
   stray `recur` (`VsM.typed_sane`, from group 1's `VsM.sound_ev`), so neither side is stuck. The fuel each side
   needs is named from fuel monotonicity: an evaluation that finished answers the same with more fuel
   (`VsM.ev_mono`, by induction through `VsM.step_mono` and the eight `…_mono` lemmas of its arms). The source's answer at fuel n+2 is the
   target's at n+1+len(es) (`VsM.nb.chain_up`), and the target's at any fuel N is the source's at N+2
   (`VsM.nb.chain_down`). `VsM.rewrite_sound` takes `RuleApplies` apart: one case, never-build, closed by
   `VsM.nb.sound`. A rule added to `RuleApplies` adds its case in the same commit.
   Checked 2026-12-11 9:46 PM ET by a scratch driver that runs the same declarations through `vs.vsm.surface/run-decl`
   with the tactics, as `vs.vsm.theorems/env` does: the judgments and groups 1 and 3, 136 declarations, none refused;
   `VsM.nb.sound` in 23.8 s and `VsM.rewrite_sound` in 0.2 s, both on no axiom; 139 s in all. Five script slips were
   fixed first, none a gap in the proof: an extra closing parenthesis, a field named `s` hiding the state in a catch-all case, `cases` given a term
   (it takes a hypothesis: the term is bound with `have` first), `revert h` taking the hypotheses after h along
   (`rw … :at h` instead), and `subst` on a variable older than its value's (`rw (<- ho)` instead).
   MEASURED over the tree at `1c8648d12`, 2026-12-11 9:46-10:03 PM ET, one chain: `bin/vs prove` printed
   `VSM-COVERAGE: hastype-rules 6 e-forms 6/17 ops 5/113 rules-applying 1/8 hascost-rules 0` and `VSM-PROVE: declarations
   873 groups 5 proved 3 theorems 6 stated 6 proved 4 other-axioms sorryAx` (the run 148.8 s; 3 min 41 s with its compile).
   `bin/vs recheck`: `VSM-RECHECK: declarations 873 axioms sorryAx lean accepted 873 ansatz skipped export 241ef687…5284b`
   (4 min 38 s with its compile, exit 1 for `sorryAx`; `sha256sum` of the kept export prints the same digest).
   `vsm_theorems_test`: 12 passed, 2 failed, the `sorryAx` of `VsM.owned_update_unobservable` and `VsM.cost_sound`.
   `vsm_recheck_test`: 857 passed, 3 failed, consistent with `sorryAx` alone as at step 9's first measurement.
   **Group 2's `VsM.owned_update_unobservable`, with the reuse rule, done 2026-12-12** on `ts/unit-6` (the coordinator's
   order, 2026-12-11 10:50 PM ET: "owned_update_unobservable's reuse rule (transient / conj! / persistent! in the
   model's dispatcher) is your unit's work").
   - The model's dispatcher gains a vector's transient (semantics.md §Transients):
     - `transient` answers a new builder block `btrans 0 true items`, holding the vector's items;
     - `conjT` (`conj!`) pushes onto the builder in place: `VsM.setBlk` rewrites its block, and the same reference
       is answered;
     - `persistent` (`persistent!`) answers a new vector of the builder's items.

     Maps' and sets' transients have no rule yet.
   - `VsM.RuleApplies` gains its second constructor, `reuse` (PLAN §4: an owned value used once is updated in place).
     It holds of `(conj (vector a …) x)` when:
     - each argument is typed with a scalar type (`VsM.AllScalar`, `VsM.Ty.scalar`: long, double, boolean, char,
       keyword);
     - x is a literal or a local (`VsM.Leaf`) typed the same way.

     `VsM.rw.reuse` rewrites it to `(persistent! (conj! (transient (vector a …)) x))`, so `rules-applying 2/8`.
   - The proof, `VsM.ru.sound`, 93 declarations under `VsM.ru.`:
     - Both sides evaluate the arguments by `VsM.evArgs` at the same fuel: the source answers at n+2 what the target
       answers at n+4. So no fuel chain is needed, and a stop of the arguments passes through both sides unchanged.
     - A scalar value is plain (`VsM.ru.Plain`): a scalar, or a reference to a box of one.
     - Plain values observe the same in any heap whose boxes are kept (`VsM.ru.BoxLe`). Allocating, holding, and
       rewriting a builder's block all keep every box (`VsM.ru.setBlk_ok`: the rewritten block was a builder, not a
       box).
     - The source conj's onto a new vector (`VsM.ru.conj`). The target makes the vector, its builder, pushes onto
       the builder and makes a vector of it (`VsM.ru.vector`, `.transient`, `.conjT`, `.persist`). Both answer a
       vector observing the items, then x, and neither makes a host call (`VsM.ru.srcF_ok`, `VsM.ru.tgtF_ok`).
     - Neither side is stuck: the stop of typed arguments is never `stuck` or a stray `recur` (`VsM.typed_sane`).
   - `VsM.rewrite_sound` takes the new case from `VsM.ru.sound`. `VsM.owned_update_unobservable` is
     `VsM.rewrite_sound` at the reuse rule.
   - Checked first by the scratch driver (`run-decl` with the tactics, as `vs.vsm.theorems/env` does), 2026-12-12
     00:02-00:06 AM ET: 93 declarations, none refused, every one on no axiom. `VsM.ru.sound` took 50.1 s,
     `VsM.ru.tgtF_ok` 25.0 s.
   - The first run refused two declarations, both from one script slip: `(revert h2)` took the hypotheses after `h2`
     along. `VsM.ru.args` was reordered so `h2` is reverted before the others exist; `VsM.ru.sound` had failed only
     because it uses `VsM.ru.args`.
   - Then `bin/vs prove` over the tree at `933473204`, 2026-12-12 00:06:30-00:12:54 AM ET (`prove: 258317 ms`, the
     tool's compile included):

     ```
     group 2 (ownership soundness) VsM.owned_update_unobservable: proved
     group 3 (rewrite soundness) VsM.rewrite_sound: proved
     group 4 (cost soundness) VsM.cost_sound: rests on sorryAx
     VSM-COVERAGE: hastype-rules 6 e-forms 6/17 ops 5/113 rules-applying 2/8 hascost-rules 0
     VSM-PROVE: declarations 978 groups 5 proved 4 theorems 6 stated 6 proved 5 other-axioms sorryAx
     ```

     The exit is 1, since a theorem is unproved: `VsM.cost_sound`, whose `VsM.HasCost` has no rule.
   **Group 4's statement, restated 2026-12-12** (the coordinator's ruling, 2026-12-11 11:05 PM ET, on unit 7's
   `VsM.Bound`, in/u7.md 10:53 PM ET):
   - The vocabulary is unit 7's: `VsM.Q`, `VsM.Lin`, `VsM.Bound` and `VsM.Lin.at` (the floor of c0 + Σᵢ coefs[i]·sizeᵢ).
   - `VsM.Within` reads a cost against a bound with no per-class split:
     - Σ_{c<15} allocs[c] ≤ `blocks`;
     - live ≤ `kept`, when present;
     - Σₖ weights[k]·ops[k] ≤ `sigma`, when present.

     `c15` stays outside, since `VsM.Cost` has no bytes.
   - `VsM.sizes` follows U7 §2.4: a counted value gives its count, a string's in UTF-16 units; a long max(0,i); a
     finite double or an exact number max(0,⌈x⌉); anything else 0.
   - The premise adds `Out.r o = ok v`: a bound is the cost of a call that returns.
   - The old `Bound.at`, `CostLe` and `countB` are gone.
   - Checked first in the scratch kernel, 00:15:38-00:17:22 AM ET: every definition and the statement were accepted.
     Values computed by `rfl`:
     - `Lin.at` of 1/2 + 3/2·|x| at |x| = 3 is 5;
     - the sizes of 1.5, 0.5, 3.0 and -1.0 are 2, 1, 3 and 0;
     - ⌈7/2⌉ is 4, and ⌈-7/2⌉ is sized 0.
   - Then `bin/vs prove` over the tree, 00:17:46-00:23:58 AM ET (`prove: 265007 ms`): `VSM-PROVE: declarations 999
     groups 5 proved 4 theorems 6 stated 6 proved 5 other-axioms sorryAx`. `VsM.cost_sound` rests on `sorryAx`, as
     before, and every other theorem is proved.
   **Group 4, `VsM.cost_sound`, done 2026-12-12** on `ts/unit-6`, over `VsM.HasCost` with unit 7's rules (U7 §2.4) over
   the forms HasType types:
   - R1, a literal or a local. R2, an `OpTy2` comparison of two longs, A = 0 (`vs.cost.axioms`: a boolean answer, no
     block). R3, a let, its body's bound under `VsM.Bound.under` (no coefficient on the let's own local), and a do.
     R4, an if, both arms.
   - Their sums are `vs.cost.check`'s arithmetic: `VsM.Q.le` (cross-multiplied), `VsM.Lin.add`, `VsM.Lin.le` (term by
     term, a missing coefficient 0), `VsM.Bound.add`, `VsM.Bound.le` (an absent component bounds nothing).
   - sigma is absent in every rule, until unit 7's step 9 gives σ's weights.
   - The proof. `VsM.ckeeps_ev` — keeps_ev's induction on the fuel, over the cost's blocks by class and its live count
     (`VsM.CExt`) — says no typed form allocates or frees. `VsM.HasCost.sigma` says every rule leaves sigma absent. So a
     run that returns has 0 blocks and 0 live, within any bound. The rules' sums become load-bearing in the commit that
     adds a typed rule that allocates.
   - A bound's coefficients pair with `VsM.sizes H env` in env order, index 0 the innermost local; a certificate's
     parameters in order are env indices n-1 … 0, so a translation from a certificate reverses them.
   - `bin/vs prove`, 1:32-1:39 AM ET (`prove: 282158 ms`): `VSM-COVERAGE: hastype-rules 6 e-forms 6/18 ops 5/113
     rules-applying 2/8 hascost-rules 6` and `VSM-PROVE: declarations 1053 groups 5 proved 5 theorems 6 stated 6
     proved 6 other-axioms none`, exit 0.
   **Green, 2026-12-12.** At `5f785fa89` (the carry and the map rules in the model), `bin/vs prove`, 2:32-2:39 AM ET
   (`prove: 291528 ms`), printed `VSM-PROVE: declarations 1093 groups 5 proved 5 theorems 6 stated 6 proved 6
   other-axioms none`, exit 0. `VS_TEST_DIR=test/xfail/type-system/u6 bin/vs test -v vsm_theorems_test`, 2:41-2:47
   AM ET, printed `PASS vsm_theorems_test.vs (14 passed, 0 failed)`. The test moved to `test/vs/` in that commit.
9. **The re-check.** `vs.vsm.export`, `vs.vsm.recheck`, and `vs recheck` end to end. Green: `vsm_recheck_test.vs`
   (TS-U6.8).
   Begun 2026-12-11. The export reads back: `vs.vsm.export/read-ndjson` parses lean4export NDJSON 3.1.0 into kernel
   declarations, and `same-env?` compares the file with the kernel's environment, declaration for declaration (types by
   `k/aeq?`). `vs recheck` refuses to call Lean unless the two agree ("the export does not read back to the kernel's
   environment …", exit 1). Its `VSM-RECHECK:` line names the export's sha256 (`export <hex>`), and the verb writes the
   line to `build/vsm/recheck.log` (gitignored) for `vs test` to read (§7 Q8). MEASURED 2026-12-11 9:15 PM ET, the
   recheck program on the native launcher as at step 2: `VSM-RECHECK: declarations 811 axioms sorryAx lean accepted
   811 ansatz skipped export 3c5cda9d…c7db8a` in 50.8 s, exit 1 (`sorryAx` is still an axiom). The digest is the file's:
   `sha256sum` of the kept export prints the same 64 hex digits. `vsm_recheck_test`: 796 passed, 3 failed, 2 min 41 s.
   That count is consistent with `sorryAx` alone: two assertions of `the-export-has-no-sorryax` and one of
   `lean-accepts-the-export`. The runner prints no assertion lines for a file that does not wall, so which three failed
   is inferred, not read. `bin/vs recheck` runs on this branch today: it printed the same line, with export `3c5cda9d…`.
   The committed front seed does not carry the verb (`grep -c recheck src/vs/main/front.names` prints 0), so the
   launcher ran a front built from the branch's `run.vs`. Main gets the verbs only with the coordinator's front seed and
   packs (step 2).
   **`--ansatz` written 2026-12-11** (§2.7 step 4): `vs.vsm.recheck/ansatz-build!` and `ansatz-replay!`, the flag in
   `toolchain/vs-recheck.vs` (in any order with `--keep`), the line's `ansatz accepted <n>`. MEASURED 10:06-10:14 PM
   ET, the tree of this commit, on this box (`/usr/bin/java` 21.0.13, `/usr/local/bin/clojure` 1.12.0.1530):
   `bin/vs recheck --ansatz --keep <dir>` printed `VSM-RECHECK: declarations 873 axioms sorryAx lean accepted 873
   ansatz accepted 873 export 241ef687…5284b`, exit 1 for `sorryAx` alone. It took 7 min 46 s, with the front's
   rebuild (this commit changes `help.vs` and `run.vs`), the recheck tool's compile and the first build of ansatz's
   Java kernel (`compiling ansatz's Java kernel, 22 files`). The digest is the kept export's `sha256sum`, and the one
   the group 3 chain printed: the same environment. By hand first, over that export: `javac` 1.4 s, then ansatz's
   `replay-file` printed `Done: {:ok 873, :errors 0, :total 873, :elapsed-ms 197}`. `bin/vs recheck --bogus` prints
   the usage and exits 2. `vsm_recheck_test`, which reads the logged line, then: 857 passed, 3 failed, as before
   (`sorryAx`).
   **Green end to end, 2026-12-12.** MEASURED 1:51-1:58 AM ET, the tree at `ced4a8e6d` (every group proved, §3 step
   8): `bin/vs recheck --keep <dir>` printed `VSM-RECHECK: declarations 1053 axioms none lean accepted 1053 ansatz
   skipped export ba5b6874…f45d47b3`, exit 0. Lean 4 accepts every declaration the kernel checked, and the export
   names no axiom.
   **Step 9 done 2026-12-12**, over the environment the map model grew (§3 step 6). MEASURED 2:48-2:55 AM ET, the tree
   at `1d84f965a`: `bin/vs recheck --keep <dir>` printed `VSM-RECHECK: declarations 1093 axioms none lean accepted
   1093 ansatz skipped export 90ff78fc…9b0ca62f`, exit 0. Then, alone, 2:55-3:03 AM ET:
   `VS_TEST_DIR=test/xfail/type-system/u6 bin/vs test -v vsm_recheck_test` printed `PASS vsm_recheck_test.vs (1072
   passed, 0 failed)`, its `lean-accepts-the-export` reading that line and finding its export's sha256 equal to the
   export this tree's kernel writes. The test moves to `test/vs/` in this commit.
10. **Into the analyzer.** `vs.analyzer` requires `vs.vsm.kernel` and `vs.vsm.translate`, which makes them corpus files
    and adds them to `docs/build.md:171-176`'s list. The translator then reads the analyzer's node directly. This is a
    probe pair, then a landing (`docs/procedure.md` §1 step 7, §3). It runs after unit N has moved the corpus off the
    marker; run before it, these would be the only unmarked corpus files (§7 Q3). Green: the test that the units
    checking certificates name (units 5 and 7). Each test moves out of `test/xfail/type-system/u6/` into `test/vs/`
    in the commit that turns it green (`test/xfail/type-system/README.md`).

    **10a. The analyzer's node as the translator's form** (`vs.vsm.node`, outside the corpus: no pair). `(node/form-of
    src nsname aliases defs)` analyzes the first form of `src` with `vs.analyzer/vs-analyze` in a namespace scope and
    writes its node back as the form `vs.vsm.translate` reads (`node-form`). What the analyzer writes in a user
    namespace, and what `node-form` makes of it (measured 2026-12-14 on pair 4, `998eb162ad9b1897`, the node probe's
    `FORM` lines):
    - `+ - * inc dec zero? pos? <` … are routed to their rows (`vs.core/num-add`, `num-lt`, …; `analyzer.vs`
      `num-name`), and `count` to `vs.core/char-count` (`text-full-name`). `node-form` writes each row back as its
      `clojure.core` name, over the names the translator reads (`translate.vs` `core-names`) and the analyzer's own
      routing functions: no copied table.
    - A last use is wrapped: `(let* [lu__retK v] (do (vs.core/rt-drop-own x) … lu__retK))`. The drops and the wrapper
      are removed: the model drops at its own frame points (`VsM.closeScopeL`, `VsM.freeCell`).
    - A `defn` is `(do (def q (fn* col …)) (vs.core/prog-h-def-meta! …))`, the var-metadata init form
      (`user-def-meta?`). The do is read as its def, and the def's own fn is written without its name: the fn node's
      name field reads `col`, not the def's name, and the self-call reads as the def's var, as on the source path.
    - A keyword literal's value is a reader keyword; it is written as a keyword.
    - `(str a b)` is the str door (`sd-str-form`): `(let* [r__sdK (vs.core/rt-str2-door a b)] …)`, bound first to
      `a__sdK` / `b__sdK` unless both operands are symbols. Both of the door's answers are str's, so it is written
      `(str a b)`.
    - A map or set literal is its row's call over the items (`lu-literal-form`: `(vs.core/rt-kvmap-own [k v …])`,
      `rt-setof-own`), written `(hash-map …)` / `(hash-set …)`.
    - `try` and `letfn` nodes have no form: refused by name (`:catch-class`, `:letfn`).

    `vsm_node_test.vs` (`test/xfail/type-system/u6/`) on pair 4: 28 passed, 1 failed at `9f181843a` (20 / 1 at
    `f0c35d4d2`, 12 / 9 before it). The one failure is `the-check-agrees-on-the-node`'s `cost-bug 0`, all 20 on the loop
    row of §3 step 6's finding (the rung off on the new pairs, re-measured on a pair with `c57b3a62ceb`), not the node's. A `defn`'s self-call under `translate-form` is
    refused (no namespace), as the source path refuses it.

**Read against the done bar, 2026-12-18, 11:30 AM ET (from the code at `97c8a4f76d7`; nothing here was built or run:
no `vs`, no Lean).** DISPATCH's bar for the row is "the theorems checked by `vs.vsm.kernel` under `vs`, re-checked by
Lean 4 (`vs recheck`)". Per piece, as the tree stands:

- **Steps 1–9, the sources:** in tree. `src/vs/vsm/` holds `kernel` (1,562 lines), `prelude` (135), `surface` (982),
  `tactic` (1,074), `model` (2,148), `run` (431), `typing` (696), `theorems` (5,352), `translate` (1,042), `observe`
  (83), `check` (545), `export` (337), `recheck` (293) and step 10a's `node` (195); `toolchain/vs-prove.vs` (444),
  `toolchain/vs-recheck.vs` (121), `toolchain/recheck.pin` (Lean `v4.33.1`, four host archives, `lean-replay`,
  `lean4export`). Their tests are the ten `test/vs/vsm_*` files, 111 deftests; none was run in this pass.
- **The verbs:** wired in the front. `src/vs/main.vs` has the `prove` and `recheck` arms (`{:do :prove}`,
  `{:do :recheck}`), `src/vs/main/run.vs` `prove-run` and `recheck-run` and their two dispatch rows, `src/vs/main/help.vs`
  both usage blocks, and `src/vs/main/front.names` rows for `vs.main.run/prove-run` and `recheck-run`.
- **The theorems** (`vs.vsm.theorems/groups`): `VsM.type_sound`, `VsM.ownership_sound`,
  `VsM.owned_update_unobservable`, `VsM.rewrite_sound`, `VsM.cost_sound`, `VsM.capability_safe`, each stated and
  proved in `vs.vsm.theorems/proofs`. As stated there: `VsM.rewrite_sound` is over `VsM.RuleApplies` as it stands, two
  constructors (`neverBuild`, `reuse`) of `VsM.Rule`'s eight, and `VsM.applyRule` leaves `unbox`, `fuseMapMap`,
  `fuseMapFilter`, `fuseCat`, `fuseTake` and `intoSink` as written, so the theorem says nothing of a fused pipeline or
  an unboxed local; `VsM.cost_sound` holds over typed forms none of which allocates or frees (the namespace's own
  docstring).
- **The Lean re-check: no theorem has a Lean file in the tree.** `git ls-files` holds no `.lean` file and no export.
  What Lean reads is the NDJSON export `vs recheck` writes when it runs, from the kernel's own environment
  (`vs.vsm.export/write-ndjson!`), into the cache home or `--keep <dir>`; `build/vsm/recheck.log` is under the ignored
  `build/` and is absent from this worktree. So for all six theorems the tree holds the `.vs` proof and the exporter,
  and Lean's verdict is §5's recorded line (1105 of 1105 declarations, 2026-12-14, at `15d3d36b1`), which this pass
  could not re-run. `vsm_recheck_test.vs` `lean-accepts-the-export` reads that log and compares its export's sha256
  with the export this tree's kernel writes, so with no log, or a log from another kernel environment, it fails until
  the verb runs again.
- **The corpus differential:** written. `vs prove --diff-corpus [<ns>[@<from>-<to>] …]` (`toolchain/vs-prove.vs`
  `diff-corpus`), `vs.vsm.check` `def-row`, `corpus-fuel`, `corpus-driver-source`, `part-summary`, `unit-n?`; and the
  census, `vs prove --census` (`census`, `census-part`). §5's census row still reads "unmeasured", and no whole-corpus
  `VSM-DIFF:` line is recorded in this document. `check.vs` `def-row` still takes a `marked?` for a `{:vs/lang true}` source; no
  `.vs` file under `src/` carries the marker now, so no row is `:marked` and `unit-n?` selects none.
- **Step 10, the analyzer hook: not in the tree, and not written in this pass.** `src/vs/analyzer.vs` names no
  `vs.vsm` namespace (its `ns` form is `(ns vs.analyzer)`, with no `:require`; it calls other namespaces by qualified
  name). Why it was not written:
  1. The step defines a `require` and no function. No document says what the analyzer hands the kernel: which term,
     in which environment. Theorem 3's instance for a rule lives in `vs.vsm.theorems/env`, which is built by `surface`
     and `tactic` over every declaration (`prove: 291528 ms`, step 8's 2026-12-12 note); step 10 makes only `kernel`
     and `translate` (and so `model`) corpus files, and no persisted checked environment is designed.
  2. Its consumer has nothing to cite. Unit 5's `pl-laws` writes `:law/…` names (`:law/cursor`, `:law/reduce-map`, …,
     U5 §2.8); §6 row 5 says they are the `VsM.Rule` constructors, and they are not, and no fusion rule has a
     `VsM.RuleApplies` constructor. Neither U5 nor U7 names the test step 10 says they name.
  3. §7 Q3 as reopened stands: whether THE CORE keeps an unmarked corpus file's def-meta init entries is "settled on
     step 10's probe pair". Unit N's lazy def root (`analyzer.vs` THE LAZY DEF ROOT) may have answered it; that is
     unmeasured.
  4. It adds three files, 4,752 lines, to the corpus: every corpus list `corpus_lists_agree_test.vs` holds, the
     manifest and `docs/build.md`, on a pair no one in this pass can build.
- **Step 10a:** in tree (`vs.vsm.node`; `vsm_node_test.vs` in `test/vs/`).
- **Stale lines found:** §1.2 gives `(ns vs.analyzer {:vs/lang true})` at `:27`; the form is `(ns vs.analyzer)`. §4's
  heading still names `test/xfail/type-system/u6/`; that folder is gone and the ten files are in `test/vs/`.

**Step 10's hook, second pass, 2026-12-18, 1:03 PM ET (written from the code; nothing here was built or run: no `vs`,
no Lean).**

- **The hook: written 2026-12-18, NOT BUILT, NOT TESTED** — `src/vs/vsm/typing.vs`: `rule-table`, `rule-of`,
  `description-rewrites`, `check-rewrites`, `rewrites-line` (and the private `rewrite-name`, `rule-facts`,
  `rewrite-verdict`), after `coverage-line` (`typing.vs` is 832 lines with it; the entry above counts 696).
  `check-rewrites` takes what the analyzer already writes of each rewrite it performs — a pipeline description's
  `:laws` (`vs.analyzer/pl-laws`; `(pipeline-explain FORM)`'s data, and the EDN of a record's `pipeline` line) — and
  hands each to the model under the model's own rule name. Its verdicts are
  `:instance-unchecked` (the rule has a constructor in `VsM.RuleApplies`), `:no-instance` (it has none:
  `VsM.rewrite_sound` says nothing of it), `:unmodelled` (no `VsM.Rule` constructor is named) and `:no-such-rule` (the
  table names a constructor `VsM.Rule` does not have). Its line is `VSM-REWRITES: …`.
- **Where it is, and why not in the analyzer.** The step's text puts a `require` in `vs.analyzer`; reasons 3 and 4
  above stand (THE CORE's keep of an unmarked corpus file's def-meta is unmeasured; three files join every corpus
  list), so nothing was added to `analyzer.vs` and no `vs.vsm` namespace became a corpus file. The analyzer's half is
  what it writes today, the certificate. The hook is beside `coverage` in `vs.vsm.typing`, which holds `VsM.Rule` and
  `VsM.RuleApplies` and already counts the rules with an instance; `vs.vsm.check` is the differential and holds no
  rule, and requiring `typing` from it would put `vs.vsm.surface` in every `vs prove --diff` program.
- **The table** (`rule-table`, the one place): 29 analyzer names, each row commented with the rule it names. `typed`,
  `typed-call` → `unbox`; `sink-count` → `neverBuild`; `owned-sink` → `reuse`; `reduce-map`, `reduce-map-indexed` →
  `fuseMapMap`; `reduce-filter`, `reduce-remove`, `reduce-keep` → `fuseMapFilter`; `reduce-mapcat` → `fuseCat`;
  `reduce-take`, `reduce-take-while`, `reduce-take-nth` → `fuseTake`; `into-transient` → `intoSink`; no rule for
  `cursor`, `thread-last`, `transduce`, `xf-comp`, `view-reduce`, `beta`, `reduced-tag`, `prealloc`, `entry-elide`,
  `sink-first`, `sink-some`, `sink-every`, `reduce2`, `sink-source`, `let-chain`. **The rows are a reading by name.**
  Six of the eight constructors have no statement in the model (`VsM.applyRule` answers their form as written), so
  nothing in the tree says what `fuseMapMap` is beyond its name; §6 row 5 still says the law names ARE the
  constructors, and they are not. The decision the table needs from whoever states those six rules: whether a
  certificate's law is one stage fused into its downstream step (unit 5's `:law/reduce-<kind>`, one a stage) or a
  pair of adjacent stages (what `fuseMapMap` / `fuseMapFilter` are named for); the table reads the first as the
  second's name.
- **What the hook does not do.** It does not check that a site is an instance of its rule. That takes the site's form
  as a `VsM.E`, a term of `VsM.RuleApplies p G q e` for it, and the checked environment at compile time; reason 1
  above stands (no document says how the analyzer writes either, and no persisted checked environment is designed).
  So no verdict reads "sound", and unit 3's rewrites (ZH's in-place accumulator, THE OWNED CELL, L21's supersede),
  which write no certificate, are handed nowhere; they would name `VsM.Rule.reuse`.
- **`VsM.rewrite_sound` covers 2 of 8 rules** (`neverBuild`, `reuse`: `VsM.RuleApplies`'s two constructors,
  `typing.vs`), unchanged by this pass. **No Lean proof was written or edited**, and **the re-check was not run**:
  there is no Lean toolchain on the box this was written on, and no `vs`.
- **Its parked test:** `test/xfail/type-system/u6/vsm_rewrite_rules_test.vs` (`the-table-names-vsm-rules`,
  `a-name-is-read-however-it-is-spelled`, `every-law-of-a-site-is-a-row`, `the-verdicts-are-the-models`,
  `a-refused-candidate-names-no-rewrite`), gap `TS-U6.5`. The folder is the one §4's heading names; it was gone (the
  ten landed files are in `test/vs/`) and holds this one file. `every-law-of-a-site-is-a-row` reads six sites through
  `pipeline-explain`, so it also waits on unit 5's planner being in the pair that runs it.

## 4. The tests (`test/xfail/type-system/u6/`, all `.vs`, red-first)

Run each with `bin/vs test test/xfail/type-system/u6/<file>` (`test/xfail/type-system/README.md`). None carries the
marker.

| file | gap ids | deftests: what each asserts | green at |
| --- | --- | --- | --- |
| `vsm_kernel_test.vs` | TS-U6.12 | `the-prelude-is-checked` (Nat, List, Eq …, no axioms); `identity-has-its-pi-type`; `beta-delta-iota-are-definitional`; `nat-literals-reduce`; `the-nat-recursor-is-generated`; `a-proof-of-1-plus-1-is-2-by-rfl`; `admit-is-reported-as-sorryax`; NEGATIVE `an-ill-typed-application-is-refused`, `a-non-positive-inductive-is-refused`, `a-nested-inductive-is-refused`, `a-theorem-whose-proof-has-another-type-is-refused`, `large-elimination-from-prop-is-refused`, `a-universe-inconsistency-is-refused` | step 1 |
| `vsm_vendor_test.vs` | TS-U6.11 | NEGATIVE, nothing of L3 is vendored or foreign: `ansatz-is-not-vendored` (`vendor/ansatz` absent, no ansatz entry in `deps.edn`); `no-clj-or-jvm-source-in-vsm` (`src/vs/vsm/` holds only `.vs`; `src/vsm/` absent); `no-vsm-file-carries-the-marker`; `no-bash-or-python-for-vsm` (a file in `scripts/`, `toolchain/` or `bin/` named for vsm, prove or recheck is `.vs` or `.pin`); `only-the-recheck-spawns` (no file in `src/vs/vsm/` but `recheck.vs` names `proc-run` or `proc-spawn`) | step 2 |
| `vsm_model_test.vs` | TS-U6.1 | `the-universe-is-checked` (constants, 8 slot and 16 block constructors, `E`/`Es` mutual); `a-small-long-add-allocates-nothing`; `a-long-past-the-box-range-is-charged-one-box`; `overflow-wraps` (2^63 − 1 plus 1 is −2^63, `done`, nothing thrown); `quot-by-zero-throws` (`ArithmeticException`, the `i64.div_s` trap); `long-division-is-a-ratio`; `promoting-add-is-a-bigint` (`+'`); `shifts-take-the-count-mod-64`; `double-to-long-saturates`; `equality-across-categories-is-false`; `there-is-no-mode` (`VsM.Prog` has no mode field); `a-dropped-literal-is-freed-at-its-scopes-toss`; `a-returned-literal-survives-the-toss`; `a-type-error-is-stuck-not-done`; NEGATIVE `unmodelled-is-noclaim-never-done` (the spawn op), `out-of-fuel-is-timeout`; `a-host-call-is-a-trace-event`; `the-kernel-agrees-with-the-runner` (a closed evaluation stated as an `Eq` of kernel terms, proved by `rfl` and accepted by the checker) | steps 3–4 |
| `vsm_translate_test.vs` | TS-U6.2 | `a-fn-translates-to-a-lam`; `a-kernel-port-defn-is-refused-by-name` (2026-12-14); `loop-recur-translates`; `atoms-and-swap-translate`; `eval-translates-to-evalf`; `try-translates`; `a-def-translates-from-its-record` (`eve.bin/varint-len`, `bin.cljc:172`); `a-term-is-a-kernel-term-of-type-E` (the checker infers `VsM.E`); `a-marked-def-carries-no-tag` (`vs.core/smoke-c`, core.vs:385: a term with no mode and no marker tag); NEGATIVE `interop-is-refused-by-name`, `spawn-is-refused-by-name`, `no-refusal-is-silent` | step 5 |
| `vsm_differential_test.vs` (in `test/vs/` since 2026-12-17) | TS-U6.9, TS-U6.10 | `the-observer-reports-value-and-allocations`; `the-observer-reports-a-throw-by-class` (`quot` by zero); `the-scope-allowance-is-measured` (prints `VSM-SCOPE-ALLOWANCE:`); `the-check-agrees-on-the-seed-rows`; NEGATIVE `a-mutant-model-is-caught`, `overflow-wraps-on-both-sides` (`:agree`, never `:throws`); `the-verdict-line-is-printed` | step 6; in `test/vs/` since 2026-12-17: 40 passed, 0 failed at `ac2e343b90` on main `f7957e9f391`'s front (pack `be37d8b3067`, `VS_SOURCEMAP=0`, 11:55:32 AM–12:19:02 PM ET), the wrap rows agreeing now that unit N's L1 is on main |
| `vsm_theorems_test.vs` (in `test/vs/` since 2026-12-12) | TS-U6.3 … TS-U6.7 | `t1-type-soundness` … `t5-capability-safety`, one per group (t2 also `VsM.owned_update_unobservable`; t3 also the `VsM.Rule` constructor list): the statement rebuilt, `defeq?` to the checked declaration's type, `axioms-of` empty; `every-statement-is-the-theorem-names-list` (the restated set equals `theorem-names`) | step 8 |
| `vsm_recheck_test.vs` (in `test/vs/` since 2026-12-12) | TS-U6.8 | `the-pin-names-the-commits` (`toolchain/recheck.pin`: ansatz `1611f9a…`, Lean `v4.33.1`, lean4export `15f6055e…`); `the-export-reads-back-to-the-kernels-environment`; `the-export-has-no-sorryax`; `lean-accepts-the-export` (reads the `VSM-RECHECK:` line `bin/vs recheck` wrote to `build/vsm/recheck.log`; its `export <sha256>` must be the export's the tree writes now) | step 9 (pin test: step 2) |
| `vsm_typing_test.vs` (in `test/vs/`, written 2026-12-14; measured 127/0 at `8a26d0e5f3d` on landing #19's installed pair `a0388bd686e1352b`, 2:27:36–2:30:57 PM ET 2026-12-16; 124/0 at `6736e753c` and 120/0 at `c224b3df0` on probe pair 4, `998eb162ad9b1897`, 115/0 at `9d146d390` and 101/0 at `957c121c8`; the installed pair of 2026-12-14 walled at `form 512 vs.analyzer/ty-rules`, which it predated) | TS-U6.3 | `every-rule-of-unit-1-is-classed-in-its-order` (`vs.vsm.typing/unit1-rules`' ids = `vs.analyzer/ty-rules`', in order); `a-class-is-one-of-five-and-its-constructors-agree-with-it`; `every-constructor-named-is-a-rule-of-hastype`; `a-var-the-program-binds-is-typed-by-glob` (the kernel accepts `HasType.glob` derivations at `long` and `any`, no axioms); `a-throw-and-an-eval-are-typed` (`HasType.throw1` at a row that throws, `HasType.evalf` at `any`); `a-nil-literal-and-a-narrowed-local-are-typed` (`LitTy.vnil` at `nilOr long`; `HasType.ifNil` types `(if x x 0)` at `long` for `x : nilOr long`); `the-counts` (mirrored 4, partial 9, gap 5, unmodelled 4, algorithmic 10 of 32, and `coverage` carries them) | step 7 |
| `vsm_node_test.vs` (in `test/vs/` since 2026-12-17) | TS-U6.2, TS-U6.9 | `a-macro-is-expanded-by-the-analyzer`; `a-name-is-resolved-by-the-analyzer`; `a-long-past-i32-is-its-literal`; `a-defs-self-call-is-its-var`; `the-node-translates`; `the-str-door-and-the-literal-rows-are-their-forms`; NEGATIVE `a-node-with-no-form-is-refused-by-name` (`try`, `letfn`); `the-check-agrees-on-the-node` (vs.vsm.check's rows with `:model-form`, the node's translation); NEGATIVE `a-mutant-model-of-the-node-is-caught` | step 10a; in `test/vs/` since 2026-12-17: 29 passed, 0 failed at `ac2e343b90` on main `f7957e9f391`'s front (12:19:02–12:22:52 PM ET), the loop row's cost-bug gone with the base's unbox fix (`c57b3a62ceb`) |
| `vsm_rewrite_rules_test.vs` (in `test/xfail/type-system/u6/`, written 2026-12-18, NOT BUILT, NOT TESTED) | TS-U6.5 | `the-table-names-vsm-rules` (`vs.vsm.typing/rule-table` names every `VsM.Rule` constructor and no other, no analyzer name twice); `a-name-is-read-however-it-is-spelled`; `every-law-of-a-site-is-a-row` (six sites through `pipeline-explain`); `the-verdicts-are-the-models` (`:instance-unchecked` for never-build and reuse, `:no-instance` for the six rules `VsM.RuleApplies` has no constructor for, `:unmodelled` where no rule is named; the `VSM-REWRITES:` line); `a-refused-candidate-names-no-rewrite` | not run |

Three notes. The op keywords in `vsm_model_test.vs` were placeholders until step 0 fixed the `VsM.Op` list (§2.3, "The
op list"). Four of them named no op of the list and are rewritten to it: `:shift-left` is `:bit-shift-left` (the
translate test already says `:bit-shift-right`), and `:long->double`, `:double->long`, `:mul-double` are `:double`,
`:long` and `:mul`: Clojure's `double`, `long` and `*`, which are the `f64.convert_i64_s`, `i64.trunc_sat_f64_s` and
`f64.mul` of the test's comments on those arguments. `lean-accepts-the-export` spawned `bin/vs recheck` through `vs.host/proc-run`; `vs test` does not serve `:proc` (§7 Q8,
measured 2026-12-11), so it reads the verb's logged line, bound to the export by its sha256. Every file carries `;; gaps:` in its first lines for `scripts/known-gaps`.

## 5. The measurements

The row moves nothing on the scoreboard (PLAN §8: "none: correctness"). What the unit measures and reports:

| measure | baseline | command |
| --- | --- | --- |
| theorem groups proved (`axioms-of` empty) | 0 of 5: nothing is stated in the tree (`grep -rl VsM src toolchain scripts` matches only three prebuilt `module.so` binaries under `src/engine/aot/prebuilt/`, no source) | `bin/vs prove` (the `VSM-PROVE:` line) |
| corpus definitions VsM translates / refuses, by reason | unmeasured: phase 0 receipt. Read over the corpus after unit N: before it, a marked definition translates, but its compiled numbers differ from the model's, so the corpus differential waits for unit N | `bin/vs prove --census` (`VSM-CENSUS: defs <n> translated <t> refused <reason> <k> …`) |
| the differential verdicts | the seed rows, 2026-12-12 2:32 AM ET: `rows 7 agree 159 throws 0 no-claim 0 model-bug 1 cost-bug 0 resource 0`. The model-bug is the wrap row, which waits on unit N (step 6) | `bin/vs prove --diff <rows.edn>` (`VSM-DIFF:`) |
| the per-scope allowance | `VSM-SCOPE-ALLOWANCE: 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0`, 2026-12-12 | `vsm_differential_test.vs` (`VSM-SCOPE-ALLOWANCE:`) |
| the price of `vs prove` and of `vs recheck` | unmeasured. Each becomes a `toolchain/prices.tsv` row with its receipt before it is quoted (CLAUDE.md, "Heavy jobs run alone") | the two verbs, timed, alone |
| Lean's verdict | 1105 of 1105 declarations accepted, no axiom, exit 0 (2026-12-14, at `15d3d36b1`, export `afa8fcfe…`). Before: 1096 of 1096 (2026-12-14, at `9d146d390`); 1093 of 1093 (2026-12-12, at `1d84f965a`); 1053 of 1053 (2026-12-12, at `ced4a8e6d`); 873 of 873 (2026-12-11, at `1c8648d12`; `sorryAx` still an axiom, exit 1) | `bin/vs recheck` (`VSM-RECHECK:`) |
| the checker's size | unmeasured: step 1. The reference is ansatz's Java kernel, 9,339 lines measured this session | `wc -l src/vs/vsm/kernel.vs` |

## 6. Dependencies on other units

| unit | what crosses | direction |
| --- | --- | --- |
| 0 | the VsM census row: the special forms and core ops the corpus reaches, per definition | 0 → 6 (step 0) |
| 1 | the type table's `:name` vocabulary and the inference rules, as data, one row per rule naming its premises. `VsM.Ty` and `VsM.HasType` mirror them; a rule unit 1 uses with no `VsM.HasType` constructor is a gap theorem 1 does not cover. Unit 1's `Arith` class and VsM's numbers both follow PLAN §3a | 1 → 6 |
| 3 | the effect labels and the ownership classes with their rules: `VsM.Row`, `VsM.Own`, theorem 2 | 3 → 6 |
| 4 | the capability labels, the constraint forms, and the ceiling semantics of `eval` and the resolvers: `VsM.evalf`, `VsM.rowOf`, theorem 5. Unit 4's runtime check and `VsM.rowOf` must agree on the differential rows that call `eval` | 4 ↔ 6 |
| 5 | the fusion law names in a certificate = the `VsM.Rule` constructors; theorem 3's instances are what a certificate cites, checked by `vs.vsm.kernel` from step 10 on | 6 → 5 |
| 7 | `VsM.Cost`, `VsM.Bound`, `VsM.HasCost`, `VsM.Sched`. Unit 7 fixes the bound's form (AARA's linear potentials) before theorem 4 is proved; its σ meter instantiates `VsM.Sched` | 6 ↔ 7 |
| 2, 8 | the unbox rule (`VsM.Rule.unbox`) and each retired shape pass's replacement rule are theorem 3 instances | 6 → 2, 8 |
| N | every namespace answering PLAN §3a's numbers, with the marker and the second model gone from the compiler (PLAN §8 row N). Before it, a marked definition's compiled code answers JavaScript's numbers, and an unmarked one throws on long overflow where §3a wraps; VsM models neither. So the differential's rows at the wrap edges, the differential and census over the corpus's definitions (step 6, §5), and the step-10 landing all wait for unit N | N → 6 |

## 7. Open questions, each with a recommendation

1. **Deep or shallow embedding?** CljM is shallow (`translate.clj:1-39`), so its theorems are about one function. The
   five groups quantify over every program and every rewrite, which needs syntax as data. **Recommend deep** (`VsM.E`,
   `VsM.eval`). The per-definition translation is then data in that syntax, and the differential tests the translator
   and the evaluator together.
2. **The prelude in Lean's replay.** The export carries its own `Nat`, `List`, `Eq` and the rest, with Lean's names and
   shapes. **Settled 2026-12-11 (step 2):** `lean-replay` starts from an empty environment and accepted the prelude's
   export as it stands: `Accepted 56 declarations.`, exit 0, Lean 4.33.1 at the pinned commit, the recursors the
   kernel generated equal to the ones Lean generates (`VSM-RECHECK: declarations 56 axioms none lean accepted 56
   ansatz skipped`). Before that run it was NOT VERIFIED that `lean-replay` accepts a prelude that is not Lean's
   Init, including the `Nat` literal extension keyed on those names. ansatz's export of the Init tier (6,322
   declarations, accepted, `kernel-validation.md:165-170`) shows that the replay takes a self-contained closure.
   **Recommend** settling it in step 1 with a ten-declaration export, before the prelude grows.
3. **Step 10 and unit N.** Step 10 makes `vs.vsm.kernel` and `vs.vsm.translate` corpus files, and they carry no
   marker. Every corpus file carries it today. **Recommend** landing step 10 after unit N, when no corpus file carries
   it. If step 10 must land first, then NOT VERIFIED: that the builder compiles an unmarked corpus file, and that a
   marked caller calls it correctly. That would be checked on the step-10 probe pair before anything else.
   **Settled 2026-12-14, by unit 7, measured.** Unit 7 put four unmarked files in the corpus (`b06e200c1`,
   `f04372b02`, `c54b324e6`: `toolchain/sha256`, `meter/schedule`, `cost/axioms`, `cost/infer`; none carries the
   marker), and the marked analyzer calls `vs.cost.infer/analyzer-certificate` (`analyzer.vs` `cost-def-cert`). The
   pair built from them held it: definitions 22927, stale 0, doubled 0, 0 UNRESOLVED (`c54b324e6`). The eleven
   corpus lists are held by `test/vs/corpus_lists_agree_test.vs`. So step 10 does not wait on unit N for this. It
   waits on its consumer: unit 5's certificate (§6 row 5), which lands after unit N in the coordinator's order. Step
   10's input side (§3 step 10a: the analyzer's node as the translator's form) needs neither, and goes first.
   **Reopened 2026-12-14, 3:37 PM ET (the coordinator's landing 4).** The settlement above held for the builder and the
   calls, but not for THE CORE. Outside a language namespace the analyzer gives every `defn` a var-metadata init form
   (`analyzer.vs` `user-def-meta?`), and that form makes the fn value by name; THE CORE keeps every init entry, so it
   kept every fn of `vs.cost.infer` (109 names) and `vs.cost.axioms` (9) and what they call, and the speed probe ran
   out of slab. The coordinator marked both files (`d7e82a1d8f5`, with `620b5f09a51` routing infer's exact arithmetic
   through `vs.core/num-*` by name). VsM files cannot take the marker (`no-vsm-file-carries-the-marker`; PLAN §3a has
   one semantics), so step 10's two corpus files meet the same keep. Step 10 therefore needs THE CORE to leave an
   unmarked corpus file's def-meta init entries out of its roots, or the analyzer not to write that form in a
   corpus file. NOT VERIFIED which; it is settled on step 10's probe pair, before anything else on it.
4. **Strings.** VsM's strings are lists of UTF-16 code units. PLAN §3a has `count` count chars, the units the JVM's
   `String.length` counts; the marked model counts bytes (`docs/semantics.md:6-20`). NOT VERIFIED: what an unmarked VS
   namespace's `count` counts today for text outside ASCII. **Recommend** that the differential pin it with string rows
   past U+007F and past U+FFFF. A disagreement there is a compiler defect against PLAN §3a, so it goes to unit N,
   not into the model.
5. **Doubles.** A CIC model of IEEE 754 is large. **Recommend** doubles as 64-bit patterns, with each double op a
   `noclaim` until it is defined at the bit level. The claim stays one-way; the census says which double ops the corpus
   reaches. **Step 0** (§2.3, the change list): `add sub mul div`, the compares, `long` and `double` are defined at the
   bit level; printing a double and every other double function stay `noclaim`.
6. **The time component.** σ is defined per wasm operator (`metering.md:14-24`) and no instrument in the tree meters a
   run. **Recommend**: VsM counts model steps per `VsM.Op` (`Cost.ops`), and theorem 4 is stated for every `VsM.Sched`,
   so unit 7's σ̂ instantiates it later. The components the differential gates now are the ones `vs.memstat` measures
   (blocks per class).
7. **Concurrency.** `future`, `spawn`, `pmap` and the mesh are `noclaim`. **Recommend** keeping them out until a later
   unit. Theorem 2 then covers single-threaded runs only, which must be said wherever it is cited.
8. **`:proc` under `vs test`.** `run.vs:875-881` says `vs run` does not serve the proc family; what `vs test` serves is
   NOT VERIFIED. **Recommend**: only `vsm_recheck_test.vs` `lean-accepts-the-export` spawns. If `vs test` does not serve
   `:proc`, that deftest reads a `VSM-RECHECK:` line from a log that `bin/vs recheck` wrote, instead of spawning it.
   **Answered (measured 2026-12-11 9:07 PM ET): it does not.** `test-one` (`src/vs/main/test.vs`) runs a test's module
   with no `--host`, and vs-load.c sets `VS_HOST_OPS=proc,net,fetch,timer,sql` only under `--host`; the skeleton's
   `h/proc-run` walled the file (`WALLED(run: form 953 … no host serves op family :proc)`), and no file in `test/vs`
   spawns. As recommended, the deftest reads the line the verb writes to `build/vsm/recheck.log` (gitignored); the line
   carries `export <sha256>`, and the deftest writes the tree's export itself and requires the same digest.
9. **Peak live.** `vs.memstat` has no high-water counter (`memstat.vs:57-65`), and adding one is a kernel port change.
   **Recommend** not adding it in this unit: `Cost.peak` is proved about, and not gated until an instrument exists.
10. **How large the checker is.** The size is unknown until step 1 measures it. The reference is ansatz's 9,339 lines
    of Java (measured), which also hold what the subset leaves out: nested inductives, quotients, and the elaborator's
    support. **Recommend** keeping the kernel to §2.2's subset and putting everything else above it, untrusted.
11. **`quot` of −2^63 by −1.** PLAN §3a makes `quot` `i64.div_s` and says the divide-by-zero trap surfaces as Clojure's
    exception. `i64.div_s` also traps on −2^63 / −1, where JVM Clojure answers −2^63 (Java's `Long.MIN_VALUE / -1`).
    §3a does not say which answer VS gives there. **Decided** (coordinator, 2026-12-11, `UN-one-number-system.md`
    §2.1): −2^63, by a `b == -1` arm before the instruction. VsM answers −2^63 (§2.3), and the differential's row for
    that input expects agreement, no longer `noclaim`.

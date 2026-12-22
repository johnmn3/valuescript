# Static types, fused pipelines and verified performance — the scoping plan

Scoped 2026-12-11, 10–11 AM ET, from valuescript main `0b3ad8fd4e0` and replikativ/ansatz `1611f9a` (cloned at
`/home/user/ext/ansatz`). Every number below is either measured this session (named so) or cited with its source
document. No time estimates are given: none has a basis yet (rule 19); §8 names what to measure first.

## 0. The ask (John, 2026-12-11, verbatim)

> "We want the analyzer to be able to do whole form and whole program analysis, to know when we can escape things, and
> prevent allocation and reclamation. We need a better way. We need to add a better type system to our analyzer that
> allows us to statically determine at compile time everything about the program."
>
> "Scope out a plan to build automatic, hindly-milner automation of type flows, to automatically create transducer
> pipelines that allocate only on the sink value being targeted, without all the intermediate allocations. Similar to
> goose-lang, but using clojure idioms."
>
> "And, all of our other perf efforts, they can also lean into this formal verification system. So, we'll formally
> verify not just correctness but perf."

## 1. Where we are (read from the tree this session)

**The analyzer proves things by matching shapes.** `src/vs/analyzer.vs` is 23,850 lines (`analyzer_scope.vs` 1,464
more). Its performance passes each carry their own idea of what a value is and where it can go, and each recognises
one shape:

| pass | what it proves | by matching |
| --- | --- | --- |
| ZH, OWNED LOOP ACCUMULATOR | an accumulator is owned and linear → transient | a reduce / loop seeded with an empty literal |
| zh-sp, THE LAZY SPINE | a lazy chain is consumed once → release as it goes | a terminal walk over a pipeline |
| F6 LIN, C9, DIRECT, DEFER | a reduction is linear / splittable | the fold walk's arms |
| KSR | keyed state is scalars | a literal init + a step template |
| L21 last-use (A1–A3, C2–C4) | a binding's last use; a defn returns fresh values | per-binding use lists |
| THE IN-FRAME VIEW, THE VIEW IN FLIGHT | a literal / record read only → never built | a let whose uses are reads |
| THE UNSHARED ATOM, THE COUNTED RANGE | a cell / range is frame-local → locals | `(let [a (atom …)] …)`, `(range …)` |
| ESC (2026-12-06) | LOCAL / READ-SINK / SHARED | a let plus seen-callee inlining to depth 4 |
| `f1-purity` (`analyzer.vs:7346`; `purity-infer`, defined at `analyzer.vs:8837` and named in `macros.vs:86`, is called by nothing but itself, U3 §1, U1 §1) | a form has no effects | the form's head names |
| the rung (`jit_wasm.vs`) | a slot is a long or a double | class codes 0xF2 / 0xF3 (158 lines there, 71 in `wasm/backend.vs`, re-counted at 73cc31ba0f2; U2 §1.1) |

Why this stalls, from the ledgers:

- **A shape one step away falls off.** modi's state is volatiles inside a map passed to helpers; no pass sees it
  (`docs/escape-analysis-ARCHAEOLOGY.md`, row 14: "a WHOLE-FORM escape classifier … interprocedural summaries for
  user defns … NEVER BUILT"). The document's second miss, a cell holding a collection, is fixed in the shipped pair
  (`analyzer.vs:6618-6645`; `escape_analysis_test.vs` `a-collection-cell-is-a-transient`; 869cd8364c7). The miss that
  remains is modi's: its state comes from a constructor, through 34 helpers (U3 §1).
- **The passes do not compose.** Each re-derives what the others know. The wave-8 plan saw it and specified one
  shared type table (`docs/wave8-perf/P3-immediates.md` §5, "U1 — THE TYPE TABLE"). It is "Not built past this page",
  and four other units wait on it (`docs/wave8-perf/PLAN.md` §0.1).
- **Nothing proves a rewrite keeps the program's meaning** except the tests that pin it.

What it costs, cited:

- A two-stage pipeline over a million elements: 9–14 µs and 1.2–2.1 KB allocated per element, against a 1 ns,
  zero-allocation loop (`docs/transducers-from-the-ground-up.md` §0 item 3).
- The perf scoreboard: native ×17.2 against the JVM, target ×0.81 (`docs/perf-research/GEOMEAN-LEVERS.md` §0). Compiled
  typed loops are already ×0.6–×1.0. What is slow is boxed numbers, the scope and tally on every trip, generic paths,
  and building values nobody keeps (same document, "Three facts").

What we already have to build on:

- **Every record lists what it calls.** MEASURED: `records/` holds 19,432 record files, with 142,761 caller → callee
  edges between them (`leaf fn` and `inline` lines). That is the whole-program call graph, and the by-form build
  already recompiles a caller when a definition it was built against changes.
- **A formal cost model exists.** `docs/metering.md`: the cost schedule σ, written as an amendment to WebAssembly's
  execution semantics (the finite-wasm style), with per-operator, per-call and per-host-import charges.
- **A memory model with counts.** THE TALLY (`docs/memory-model.md`): the writer holds what it stores and drops what it
  lets go. Ownership types are a static account of those same holds and drops.
- **A capability system checked everywhere but the analyzer** (`docs/release-model-PLAN.md` §11, read this session).
  There is one registry (`src/vs/cap.vs`, 36 WASI 0.2 and `vsx:` names, `cap.vs:14`). It is enforced at three points:
  - a built module's import section is proven against it (`build_proof.vs`);
  - lockfiles and budgets hold each target to its set;
  - an opt-in `check-world!` refuses a missing grant at startup.
  
  That document's own gap list (G1–G9) shows why this is not enough:
  - records are proven only by name, at release cut and hydrate (`src/vs/toolchain/release.vs` `host-names`, reach and
    verdict, written after the G1/G2 list), and that name table misses `slurp`, `spit`, `sleep`, `Thread/sleep`,
    `wasi/pread!`, `wasi/fd-ready?`, `mmap/*` and stdout's `rt-write`; `records/vs.wasm.encode/emit%21` names `slurp` and
    passes. A record's import proof is still empty, and nothing proves a definition while it compiles (U4 §1);
  - the VS leg's inferred set is a fixed baseline "until a VS analyzer tagger is on integration" (G4);
  - `eval`, `resolve` and `ns-resolve` reach any Var by a runtime string (G5);
  - a delta that redefines a Var widens every caller's reach with no re-check (G6);
  - a dependency's set is trusted as a leaf fact (G8);
  - the runtime grant is opt-in (G9).
  
  Every one of these is an effect the analyzer does not track.

## 2. What ansatz gives us, and what it does not

MEASURED, ansatz `1611f9a`: Apache-2.0. A Lean 4 kernel (the Calculus of Inductive Constructions) in Java, 8,960 lines
(`src-java/ansatz/kernel`). Proofs it checks can be exported in Lean's format and re-checked by Lean 4's own kernel. It
checks Mathlib (739k declarations).

What it has that we take:

1. **A trusted checker.** A small kernel accepts or rejects a proof; everything else, the elaborators and tactics
   included, is outside the trust base. Ours needs the same: the analyzer is 25k lines and may be wrong; the checker
   must be small.
2. **A model of Clojure, `CljM`** (`src/ansatz/clj_model/`, 3,895 lines; `doc/clojure-semantics.md`). Every Clojure
   value is one inductive type with 15 constructors. Every operation has type `V → … → Option V`, and its claims go
   one way: `some v` claims clojure.core returns `v`; `none` claims nothing. A model may miss answers but never invent
   one. Recursion runs on fuel. Interop, mutation and `eval` are refused with a named reason.
3. **The trust ladder and the differential check.** A function is translated from its source into the model. Then
   the compiled runtime is checked against the model's evaluation on generated inputs, to catch a translation that is
   well typed but unfaithful. Then properties are proved for all inputs. Then they are re-checked in Lean 4.
4. **Proof automation that exists**: `omega` (linear arithmetic), `simp`, `grind`, and termination measures guessed
   automatically.

What it is not:

- **Not an inference engine for a compiler.** Full dependent typing cannot infer types in general, and it costs far
  too much for a fast loop whose edit is priced at 0.556 s (`toolchain/prices.tsv`, `t-edit`). Inference must be
  Hindley–Milner-class, which is decidable and close to linear time. The kernel checks; it does not infer.
- **Not VS's semantics.** CljM models clojure.core on the JVM, refuses mutable state, `try` and `eval`, and builds
  one model function per Clojure function, so it cannot state a theorem over all programs: VsM carries its own heap
  and program syntax. It models the one number semantics of §3a only (wasm's instruction where there is one, then Clojure's,
  then ClojureScript's; John, 2026-12-11; §9 point 8). We need the same thing for VS: its values, the tally,
  scopes and allocation events. That is how Goose works for Go: it translates real Go into a model language inside a
  proof assistant (Coq, Perennial), and proofs are about that model. Ours is **VsM**, built in ansatz's style.

## 3. The design in one page

Three layers. Only the first runs on every compile.

```
  source forms ──► L1 INFERENCE (.vs, in the analyzer, every compile)
                     types · effects and capabilities · ownership · cost bounds,
                     per definition, stored in its record beside its code
                         │
                         ▼
                   L2 TYPE-DIRECTED OPTIMIZATION (.vs, the analyzer and emitter)
                     unboxing · never-build · in-place reuse · fused pipelines
                     each rewrite emits a CERTIFICATE naming the rule it used
                         │
                         ▼
                   L3 VERIFICATION (.vs, in the analyzer, run by `vs`; not the launch path)
                     a small .vs CHECKER re-checks every certificate;
                     the rules themselves are theorems over VsM, proved once
                     by the .vs kernel (vs.vsm.kernel) and re-checked by Lean 4
```

The rule throughout: **a fact is a type, a rewrite is a rule with a proof, and a perf claim is a theorem with a
measured pin.** No pass recognises a shape on its own.

## 3a. One number system, at full speed (unit N)

John, 2026-12-11, verbatim: "Yeah, we need to add a phase to unfuck VS wrt the whole dual number system. We need one
number system that allows us to go at maximum speed. Now is the time to make a number system that goes a maximum
velocity." · "We want Clojure/JVM number semantics though." · "No, we're not going to have a language where
`{:vs/lang true}` is in some place somewhere."

**What exists.** Two number models share the compiler, chosen per namespace (§9 point 8): Clojure's for a user
namespace, JavaScript's (left over from VSv1's JavaScript base) for one marked `{:vs/lang true}`, which is 709 source files,
the whole compiler among them. The same marker also makes `count` and `subs` count bytes. A number is a wasm local only
where the rung or an inlined call types it; elsewhere it is a 32-byte block (P3-immediates §1, B1–B10: a long ≥ 65,536
crossing a call, every return, every fn-value argument, every element read, untyped arithmetic at 775–838 ns an add
against 1.5 ns typed). B10 is the dual system itself: an integer from a marked namespace's arithmetic is a second
representation of the same value.

**The semantics: wasm first, then Clojure, then ClojureScript.** John, 2026-12-11, verbatim: "To be clear, we'll want
to default to the maximum speed that wasm allows, for our number system. We compile wasm to native code, so perhaps we
want the number system to be most amenable to whatever happens at that nativization stage, but in general we'll default
to wasm number semantics, then clojure number semantics, then cljs semantics." The rule, applied op by op:
- **Where the operation is one wasm instruction, its answer is that instruction's.** `+ - * inc dec` on longs are
  `i64.add` / `i64.sub` / `i64.mul`: they wrap, as Clojure's `unchecked-*` do, and throw nothing. Doubles are `f64`
  (IEEE binary64, as the JVM). `quot` / `rem` are `i64.div_s` / `i64.rem_s`; bit operations and shifts are the `i64`
  ones (the shift count taken mod 64, as Java). Comparisons are the `i64` / `f64` compares. Long ↔ double conversion is
  `f64.convert_i64_s` and the saturating `i64.trunc_sat_f64_s` (Java's `(long)` cast saturates the same way). Where the
  instruction traps (`i64.div_s` by zero), the trap surfaces as Clojure's exception. The one other trap,
  `Long/MIN_VALUE` `quot` -1, answers as the JVM does (MIN, and `rem` 0): a `b == -1` compare before `i64.div_s`, one
  predictable branch (U2 §7 Q6, U6 §7 Q11, UN).
- **Where wasm has no answer, Clojure's** (JVM Clojure 1.12 the oracle): `/` on integers answers a Ratio unless exact
  (wasm has no rational division; `quot` is the integer one); `+' -' *'` promote to BigInt; Ratio, BigInt and BigDecimal;
  `=` is false across categories (`(= 1 1.0)`), `==` numeric; `compare`, `hash` and printing are Clojure's. Strings count
  chars, and code that wants bytes calls a byte function by name.
- **Where neither answers, ClojureScript's.**
- **Overflow-checked arithmetic is asked for by name**, never the default: the checked forms (Java's `addExact`
  family) are named functions, and `+'` promotes.
- **The overflow mode is a compile-time option** (John, 2026-12-11: "Let's make this a compile time flag option, so we
  can test the perf, later down the road, of both options."). `--long-overflow wrap` (the default) emits `+ - * inc dec`
  on longs as the bare instruction; `--long-overflow throw` emits the add with its overflow test and throws
  `ArithmeticException` "long overflow" as the JVM does. It is a compile option, never an environment switch the
  guest may not see (U8 §1 measured `VS_ZH`, `VS_SBV`, `VS_KSR`, `VS_PAR` never reaching the compiler; `build.vs`
  `guest-env-args`). The mode is part of every compiled definition's key, so code built under one mode is never
  served under the other (CLAUDE.md, "Compiled code is keyed by definition"); a program, its records and its packs
  carry one mode. The per-operation rows and the scoreboard run under both, side by side. The mode reaches the program's own
  code; the shipped core is compiled once, in the default mode, so under `throw` a core function's own arithmetic still
  wraps (UN §7 Q7). The comparison therefore measures the program's arithmetic; a `throw` core is a second build per
  host, made only if that comparison calls for it. Casts (`long`, `int`, `short`, `byte`) take the wasm instruction's
  answer, wrap or saturate, by this order (UN §7 Q5).

This is the answer that costs least after nativization: vs-aot turns each module into C and then native code
(`src/engine/aot/vs-aot.c`), where a wrapping add, sub or mul is one machine instruction with no branch, and a
comparison or shift is one more. An overflow test would add a branch and an out-of-line throw to every operation.

**The speed: a number is a machine word wherever its type is known, and a block only where it is stored.** Under the
rulings that hold (no tagged word, P3 §3; no persistent layout change, P3 §4):
- a long is an `i64` local, a double an `f64` local, through loops, lets, calls (typed entries, unit 2), returns and
  closures (unit 2, B7);
- `+ - *` are the bare wasm instruction, one machine instruction after nativization; nothing calls a runtime function on
  the fast path, and nothing tests for overflow unless the program names a checked function;
- comparisons, `quot`/`rem`, bit operations and conversions are single wasm instructions or short inline sequences;
- a block is built only at the B9 boundary (into a persistent collection, an atom or a record), and read back by the
  view straight into the consumer's type;
- the type table (unit 1) is what says a value is a long or a double. Until it lands the rung's own typing serves, so
  unit N does not wait for it.

**The marker decides more than numbers** (UN §1, §7): def metadata (`analyzer.vs:1976`), `declare` (2055,
`vs-declare-lang`), the arity refusal (2715) and the Java string arms (4966, 5228, 20495–20514). Each gets one rule,
Clojure's, and the marker goes with all of them.

**Done bar.** Both overflow modes compile, are keyed apart, and are measured on the per-operation rows and the
scoreboard. The per-operation rows answer as §3a's order says (wasm's instruction where there is one, JVM Clojure
1.12's otherwise), and no source file carries the marker (`git grep -l ':vs/lang'` finds none outside `docs/type-system/` and
`docs/receipts/`, which describe the removal), and the compiler has one number path (`num-ns?`'s marker test,
`text-chars-ns?` and the two-model section of `docs/semantics.md` are gone). Every number row of the scoreboard is at or
under the JVM. A new row set, one per operation (checked and unchecked add, mul, `quot`, `/` to Ratio, bit ops, `=` /
`==`, double math, long ↔ double), runs against the JVM with agreeing answers. The suite passes, and every answer that
changed because it depended on the old model is named in the landing.

## 4. L1 — the type system

Hindley–Milner (Damas–Milner, Algorithm W) is the core: types inferred with no annotations, let-polymorphism, and a
principal type for every definition. Plain HM does not fit Clojure, so it is extended along known, decidable lines
(HM(X), Odersky–Sulzmann–Wehr). Each extension says which Clojure idiom it serves.

| extension | Clojure idiom it types | prior art |
| --- | --- | --- |
| type classes, resolved at compile time | `+ count seq first conj reduce` across longs, doubles, vectors, maps, strings, ranges: a class per protocol (`Num`, `Seqable`, `Reducible`, `Counted`, `Associative`), the instance picked statically, so the call is direct | qualified types (Mark Jones) |
| row polymorphism | keyword maps and records: `(:x p)` works on any map with an `:x` field. Rows make a literal map a named tuple (the wave-8 U1 table's `named`), and `assoc` / `dissoc` extend or remove a row | Rémy; Leijen's scoped labels |
| occurrence typing | nil-punning: in `(if x A B)`, `x` is not nil in `A`; `(when-let [y (f)] …)`; `(seq xs)` as a test | Typed Clojure (Bonnaire-Sergeant): the Clojure prior art |
| small unions with a tag | T-or-nil, and the value-dependent results P3 §5.1 measured: integer `/` is `Long ∪ Ratio`, `max` of a long and a double is `Long ∪ Double` | Julia's small unions |
| `Any`, the gradual boundary | whatever cannot be typed: `eval`, a var redefined in the session, `apply` over an unknown seq, a protocol extended later, multimethods. `Any` is never an error. A value crosses into `Any` boxed, once (Julia's rule 5: "a box only at `Any`") | gradual typing |
| effect rows | pure / allocates / reads a cell / writes a cell / throws / does I/O / spawns. Replaces `purity-infer`, and it is what makes a fusion legal | Koka |
| ownership: owned / borrowed / shared | ESC's LOCAL / READ-SINK / SHARED become types. An owned value used once is updated in place: transients with no `transient` call, ZH in general. A borrowed parameter costs no hold or drop. Drops land at last use (L21, in general). This is a static account of the tally's holds and drops | Perceus and FBIP (Koka: precise reference counting with reuse); Clean's uniqueness types |
| resource annotations | cost bounds per definition, in σ units and in allocated blocks per size class (§6) | AARA / RaML (Hoffmann) |

### 4.1 Capabilities and constraints are effects, and they flow through `eval`

John, 2026-12-11: "our capabilities system needs to be integrated into the analyzer's compile time checks, as
capabilities and constraints should flow through eval."

**Capabilities are effect labels.** Every name in `vs.cap/capabilities` is a label in the effect row. A host-bound Var
(`System/getenv`, `wasi/path-read`, a `vs.host` op family) has its label in its declared type, taken from the
registry. Inference propagates labels through the call graph like any other effect, so every definition's summary
names the capabilities it can reach. Consequences:

- It is the VS analyzer tagger the build has waited for (G4). A library's inferred set is the union of its
  definitions' rows, not the fixed baseline, so a pure library is pure.
- Records are proven (G1, G2). A record's capability row is in its summary, and the provenance rule keeps the summary
  valid for exactly as long as the code it describes.
- A delta cannot widen silently (G6). A redefinition whose row is not within the Var's published row is refused. One
  that is within it needs no re-check of the callers.
- A dependency's set is re-checked, not trusted (G8). Its jar carries per-definition certificates that the checker
  re-checks.

**Constraints are the same mechanism.** The type of a capability can carry a constraint as a refinement: a filesystem
root under a path prefix, a network grant limited to named hosts, a clock without wall time. These are the capability plan's
attenuation wrappers ("a later library", `docs/bazel-plan/cap-p1/PHASE1-STATUS.md`), made types. Performance claims (§6) are constraints of the
same kind: `^:no-alloc`, an allocation bound, a σ budget. A definition, namespace or library can declare a ceiling. A
body whose inferred row exceeds its ceiling is a compile error that names the capability or constraint, and where it
was reached.

**Through `eval` and dynamic reach** (G5). `eval`, `load-string`, `resolve`, `ns-resolve`, `requiring-resolve`,
`find-var`, `intern` and `alter-var-root` are where static knowledge ends. The rule is that **the ceiling of the call
site travels with the call**:

- Statically, `eval` has the type `Form → ⟨ceiling⟩ Any`: it is effect-polymorphic in its caller's ceiling. A call of
  `eval` adds `vsx:eval` and the caller's ceiling to the caller's row, and nothing wider.
- At run time the ceiling is a value passed with the call. `eval` runs only in a program built with the runtime compiler
  (`src/vs/repl/session.vs`: "static artifacts don't eval; REPL artifacts do"), and that compiler infers the evaluated
  form's row with the same inference before running it. A form whose row exceeds the ceiling is refused by name,
  before it runs. The same holds for its constraints: an `eval` inside a `^:no-alloc` definition can only run a
  form that is itself proved not to allocate.
- A Var resolved by a string answers only if its published row is within the ceiling. This uses the summary in the
  record the Var was loaded from. Otherwise it refuses by name.
- `alter-var-root` and session redefinitions are held to the Var's published row, as deltas are.
- So `eval` cannot give code more authority than the code that called it. Authority narrows through every `eval`,
  and never widens.

**The runtime grant becomes mandatory** (G9). A program's root ceiling is its grant. The image checks the grant
against the program's inferred row at startup, before `main`: the check `check-world!` makes today when a program
calls it. The embedder still only moves bytes. The check is the image's own, in `.vs`, which keeps the operator's rule
of 2026-11-09 that the embedder stays minimal.

**Capability values.** The capability plan's object-capability half (the `Roots` record, the carriers whose
constructors are private) meets ownership here: a capability value stored into a global atom, or captured by a closure
that escapes, is ambient authority. Ownership types see the escape. The rule: a carrier can be passed and attenuated,
but stored only where its type says.

**Whole-program, at by-form cost.** The call graph is already in the records (§1). Inference runs per strongly
connected group of definitions. Each definition's result goes into its record, valid under the record's existing
provenance rule (its source span, its dependencies, its layout family, its minter): type scheme, effect row, ownership
of parameters and result, and cost bound. A caller reads its callees' summaries instead of inlining them to depth 4.
An edit re-infers the edited group and whatever depended on it, which is the set the by-form build already
recompiles. No whole-program pass is run on every compile.

**Specialization, keyed by definition.** Where a call site proves concrete types, it calls an instance of the callee
compiled for those types (Julia's rule 3, `PLAN.md` §0.1). An instance is keyed by the definition's content plus the
type arguments, never by the expression text (CLAUDE.md, "Compiled code is keyed by definition"). Every other call
takes the generic entry.

**Never refuse a program.** Clojure programs must keep compiling. Inference falls back to `Any` with a recorded
reason; the reason list is the work list. An opt-in `^:static` on a namespace turns `Any` into a compile error, for
code that wants the guarantee.

## 5. L2 — fused pipelines that allocate only at the sink

The target: `(into [] (comp (map f) (filter p)) xs)`, `(->> xs (map f) (filter p) (reduce +))`, `(transduce …)`,
`(sequence …)` consumed once, and a lazy chain read by one terminal in the same form all compile to **one loop**:

- **The source** is read by a cursor for its representation: a vector's leaves, a range as a counter, a map's entries
  in place (`reduce` / `reduce-kv` already walk the kernel cursor, `core.vs:7507-7513`; the cursor's mode 1 still
  builds one MapEntry a step, and the other consumers still copy: U5 §1), a
  string's characters, a flat value's columns. The source type picks the cursor at compile time.
- **The stages** are inlined, with no reducing-fn calls. The step functions are known at compile time: the type of
  `(map f)` carries `f`'s identity, the defunctionalized form. Element values stay in wasm locals with their own types
  (L1 unboxing), and `reduced` is a tag in a local.
- **The sink is the only allocation.** A scalar terminal (`reduce +`, `count`, `some`) allocates nothing. `into []`
  builds its result once, in place: it is owned, so it is a transient with no call to `transient`, preallocated when
  the source is `Counted` and every stage keeps the count (`map` does). `into {}` and `frequencies` build their one map.
  A sink whose consumer only reads it may not be built at all (the in-frame view).
- **When fusion is legal** is read from the types, not the shapes: every stage's effect row is pure, or its effects
  are ones that fusion cannot reorder. Pure stages are what make Clojure's observable 32-element chunking unobservable.
  Early termination is preserved by `reduced`. A lazy seq that escapes stays lazy, as a cached view over a cursor and a
  transducer run (the transducers doc's recommendation, its §0 item 4).
- **Why it is the same as the program written**: each fusion law (`map` ∘ `map`, `map` then `filter`, `cat`, `take`
  with early termination, `into` as a sink) is a theorem over VsM, proved once (§6). Each fused pipeline's certificate
  is the list of laws applied, with their instantiations. The checker replays the list.
- **Its perf claim**: for a fused pipeline, allocations(pipeline, n) = allocations(sink, n) + the stage fns' own
  allocations (a `mapcat` or `partition-all` stage builds values in its own body; U5 §4). Zero intermediate
  allocation is stated, proved from the cost semantics, and pinned by a measured allocation count (§6).

This subsumes zh-sp, the `->>` rewrite (which checks the steps' head names, not their purity: transducers doc §0
item 2 and §5.5), and the linear-accumulator half of ZH.

## 6. L3 — verifying correctness and performance

**VsM, the model.** A VS value universe in ansatz's style, plus what VS has that Clojure does not: the slab block, its
holder count, the scope, the epoch. Its evaluation relation gives a value and a **cost vector**: σ units (the metering
schedule, `docs/metering.md`), blocks allocated per size class, holds, drops, and peak live blocks. Claims are one-way,
as in CljM: the model may decline to answer, never answer wrong. The model is checked against the compiled runtime by
ansatz's differential method: the model's evaluation against the compiled runtime, in-process, on generated inputs;
over the corpus's definitions only once unit N has moved them to Clojure's numbers (U6 §3).

**The theorems, proved once by the `.vs` kernel** (the meta-theory; a few, each re-checked by Lean 4):

1. **Type soundness:** a well-typed program in L1's system does not get stuck. Values crossing `Any` are checked at the
   boundary.
2. **Ownership soundness:** an owned value updated in place is not observable by anyone else. The holds and drops the
   types place balance: nothing leaks, nothing is freed while held. This is the tally's invariant, stated as a theorem
   for the first time.
3. **Rewrite soundness:** each optimization rule (unbox, never-build, reuse, each fusion law) preserves the meaning
   in VsM.
4. **Cost soundness:** the bound an L1 cost annotation gives is an upper bound on the cost vector VsM's evaluation
   produces.
5. **Capability safety:** every host call a well-typed program makes, through `eval` and by-name resolution
   included, carries a label in its definition's row, and the row is within the ceiling in force at the call. A
   constraint on a capability (a path prefix, a host set) holds at every use. In VsM, host calls are trace events,
   and the theorem is that the trace stays inside the grant.

**The certificates, checked on every landing** (the per-definition part, cheap):

- Each record carries its typing summary and, for a cost claim, its resource annotation plus the solution of the
  linear program that produced it (AARA infers bounds by solving one). The checker re-checks the typing, and checks the
  linear program's solution by substitution, which is arithmetic and not a search.
- The checker is `.vs` and small. The trust base is the `.vs` kernel (`vs.vsm.kernel`, a small CIC kernel whose terms are Lean's) and the compiled VS
  runtime it runs on, with Lean 4 as the independent re-check (`vs recheck`, U6); the 25k-line analyzer is not.

**The perf claims a definition can carry:**

| claim | meaning | today's evidence it is needed |
| --- | --- | --- |
| `^:no-alloc` | allocates no block | the loop floor is 1 ns at zero allocation; pipelines pay 1.2–2.1 KB per element |
| `^{:alloc '(<= (* 2 n))}` | a bound on blocks allocated, n the input's count (quoted: a name's metadata is evaluated, `analyzer.vs:1965`) | the `vec-conj` / `vec-assoc` rows (×124, ×466) |
| sink-only | a pipeline allocates only its sink | §5 |
| `^:unboxed` | no number on this path is a block | T1, the first lever by measured share (GEOMEAN-LEVERS §0) |
| balanced | everything allocated and not escaping is freed by scope close | the tally; L21; the retention the transducers doc measured but could not attribute (151 B per element, its §0 item 3) |

**Every claim has a measured pin.** The allocation counters the escape tests already use, and a metered σ count,
are run on the same definition. (The σ meter, `vs.toolchain.meter`, is named but not in this tree and no host reads
wasmtime fuel: U7 §9 builds it. memstat counts class 15 in bytes only, so its bound is in bytes: U7 §2.) A measurement over the proved bound is a soundness bug in the model or the checker,
and it fails the gate.

**The other perf work leans in.** Each wave-8 lever is restated as a typed rule with a proof obligation and a claim,
instead of a shape match:

- T1 is the unboxing rule.
- T2 is a scope whose ownership summary holds nothing, and so costs nothing.
- T5 is equality on `Long`.
- The family paths P2–P10 are instances chosen by type.
- ESC, ZH, L21 and the views are ownership.
- The unshared atom is a cell whose effect row stays in its frame.

As each lever moves onto types, its shape pass is retired in a commit that says why, and its tests stay as pins.

## 7. Where each piece runs, and the language rules it keeps

- **Inference, optimization and the checker are `.vs`**, in the compiler. Product code and tooling are `.vs` (CLAUDE.md,
  "The CLI is the artifact"). Nothing is added to the user's launch path: the first `vs -e` stays at ≤ 50 ms with no
  build (CLAUDE.md), and inference runs where compiling already runs.
- **L3 is built in VS, inside the analyzer** (John, 2026-12-11: "Why isn't it built into vs? I asked that this be
  part of the analyzer." · "This is to be built in VS. I'm okay with using lean and foreign bits for that check step.
  But otherwise all of our stuff is built in VS."). VsM, the translator from analyzed forms into VsM, the typing and
  cost judgments, the theorem statements, the proof terms and the proof checker that the compiler runs are `.vs`, in
  the analyzer, run by `vs` itself (a compile checks what it claims; a `vs` verb checks the meta-theorems). ansatz
  is the design reference: its CIC kernel's rules, CljM's shape, the differential method. Its Java kernel is not on
  any VS path, and nothing of L3 is a `.clj` file or a JVM program.
- **The one foreign step is the independent re-check**: the proof terms export to Lean 4, and `lean` (with ansatz's
  kernel as a second checker if wanted) re-checks them. That step is a `vs` verb that writes the export and runs the
  pinned checker; it is the only place Lean or Java runs. No bash and no Python runs any of it, and no tier runner
  gains a line.
- **ansatz and Lean are pinned by commit**, fetched by the VS re-check verb itself; ansatz is Apache-2.0. Nothing is
  vendored through `scripts/vendor.py`.
- **The memory model is not touched.** Ownership types describe the tally's holds and drops. They add no reclamation
  beside it: no scan, no collector, no arena (rule 12; `docs/memory-model.md`). CORRECTION 2026-12-22: the arena for
  temporaries ESC proves local was ALLOWED by John on 2026-12-06 7:13 PM ET (memory-model.md, beside the zero-heap
  ruling); this plan, written on 12-11, missed it. It is not built.

## 8. The units, in dependency order

Each unit starts by measuring its rows (rule 18) and states its expected delta from a measured hand gate. A unit whose
hand gate does not move its rows is reported as such and dropped.

| # | unit | done when | rows it must move (cited baselines) |
| --- | --- | --- | --- |
| 0 | **Measure.** The scoreboard rows and the pipeline rows on the current pair. A census of which shape passes fire on the corpus and on the test suite. The VsM subset the corpus needs (the cost of the model is unknown until this census) | the census is a receipt under `docs/receipts/` | none: it sets the baselines |
| N | **One number system, at full speed** (§3a): wasm's number semantics first, then Clojure's, then ClojureScript's, in every namespace; a number a machine word wherever its type is known, `+ - *` the bare instruction, then the marker and the second model removed. Measured first: per-operation rows under both models and the JVM, and the sites whose answer differs between the models, file by file | §3a's done bar | the number rows at or under the JVM; the compiler off the marked model (receipt §6: `quot` ×121, `=` ×1,300 slower there today); untyped `(+ acc x)` from 775–838 ns toward the typed 1.5 ns as units 1–2 type it |
| 1 | **Types as facts.** The U1 type table (P3 §5.2's shape) and HM with classes, rows, occurrence typing, unions and `Any`, over every definition. Summaries are written into records. Nothing reads them yet | every corpus definition has a type, or `Any` with a reason. The pair built with the facts is byte-identical in code to the pair without them | none, by design: correctness only. Measure the compile-time cost against `t-edit` |
| 2 | **Unboxing from types** (T1, and wave-8 U1–U3) | the rung reads the table, and no 0xF2 / 0xF3 test remains outside it | restated at step 0 from fresh hand gates. The first draft's figures (vec-nth 720 → 131–158 ns, protocol call 1,345 → 440, double-add ×14.8, closure-call ×137) were already met by 2026-12-07: vec-nth 99.7 ns, protocol-mono 313 ns, double-add ×0.978, closure-call ×0.037 (`docs/receipts/scoreboard-2026-12-07.txt`). T1 is built and on by default (`jit_wasm.vs:2189`). U2 §0 |
| 3 | **Effects and ownership.** The effect rows replace `f1-purity` (and the dead `purity-infer`). Ownership replaces ESC's classes, ZH's linearity and L21's last uses, interprocedurally, from summaries | modi's state, built by a constructor, takes the in-place path (the archaeology's miss that remains) | q-vol 9.94 → 1.84 s, cell map 17.48 → 0.81 s (archaeology, probe-pair hand results); `v1` / `mb7` modi rows, which did not move |
| 4 | **Capabilities and constraints, through `eval`** (§4.1). The registry's names as effect labels. Rows in record summaries. Declared ceilings. The ceiling passed with `eval`, `load-string` and the by-name resolvers, and checked by the runtime compiler. Redefinitions and deltas held to the published row. The startup grant check made the image's own | the release-model gap list's G1, G2, G4, G5, G6, G8 and G9 (`docs/release-model-PLAN.md` §11.2) each closed by a test that refuses the case by name; `docs/examples/caps` refused at compile time, not only at startup | none: a security property. Measure the runtime compiler's added cost per `eval` |
| 5 | **Fused pipelines** (§5) | the pipeline table of the transducers doc re-measured | the loop floor plus the sink's own cost, from the baseline step 0 re-measures (the first draft's 9–14 µs / 1.2–2.1 KB band is from pair e000a1ff8, 2026-11-05, before F1 fused transduce and `into`; U5 §1). Needs unit 2's unboxing too |
| 6 | **VsM and the meta-theorems**, in VS, in the analyzer: type, ownership, rewrite and capability soundness. The differential check, over the corpus after unit N. New corpus files (`vs.vsm.kernel`, `vs.vsm.translate`) mean a landing; the `prove` / `recheck` verbs are front sources and land with packs (U6 §3) | the theorem groups of §6 checked by the `.vs` checker under `vs`, and re-checked by Lean 4 | none: correctness |
| 7 | **Cost types and certificates.** AARA bounds, the checker, the claims of §6 on the scoreboard rows | every scoreboard row's definition carries a checked claim and its pin agrees | the claims make the board's numbers guarantees |
| 8 | **Retire the shape passes** that units 2, 3 and 5 subsume, one commit each, saying why. The §1 table is partial: U8 §1.2 holds the full map (29 rows; SBV, the small vector, the cursors, PAR, AGG and the kernel walks included, and F6's DIRECT / C9 / DEFER stay). Loop-carried linearity goes with unit 3, the reduce-site sink with unit 5. No switch today turns off one pass (VS_ZH turns off seven; `build.vs` `guest-env-args` passes neither VS_ZH, VS_SBV, VS_KSR nor VS_PAR to the compiler, and the compile cache does not key on them), so step 1 adds `VS_SHAPE_OFF` | `analyzer.vs` no longer holds the retired passes; their tests pass on the typed rules | none: the board must not move |

Units 1–5 are compiler work through the fast loop. Analyzer rewrites need a probe pair: THE SESSION does not reach the
analyzer's own compile (archaeology, "Notes from building on it", VERIFIED 2026-12-06). So each unit's change list is
frozen before its probe pair is linked (rule 22). Unit 4 needs unit 3's effect rows. Unit 1 types the corpus only once unit N has moved it off the marker; unit 1's
syntax, table, prelude and inference steps do not wait for it. Units 6 and 7 can start beside
unit 1: VsM's value universe and cost vector do not depend on the inference (for unit 7, steps 1–4 only: its inference
needs unit 1's representation and units 3 and 5; U7 §4).

## 9. Open points, with a recommendation each

1. **Ownership by reference counting with reuse (Perceus) or by regions (Tofte–Talpin)?** Recommend Perceus. It is the
   tally's own model, counts written by the holder. Regions would bring scoped lifetimes that the memory model forbids
   as arenas. (CORRECTION 2026-12-22: the arena for temporaries ESC proves local was allowed on 2026-12-06 7:13 PM
   ET — memory-model.md; regions for non-escaping temporaries are therefore not forbidden.)
2. **Kernel on the JVM now, or ported to `.vs` first?** DECIDED (John, 2026-12-11, quoted in §7): the checker is
   `.vs`, in the analyzer; Lean 4 (and ansatz's kernel) only re-check the exported proofs.
3. **`^:static` namespaces, where `Any` is an error:** recommend yes, opt-in, for the corpus first. The compiler is the
   first consumer that wants every guarantee.
4. **Value-dependent results.** DECIDED by §3a's order (John, 2026-12-11): `+ - *` wrap as wasm does, so their result
   type is the operands' type and never a union. Integer `/` keeps Clojure's Ratio (wasm has none) and is the one
   value-dependent result left: typed as a tagged union, never changed to make a type simpler.
5. **The dynamic edges** (`:redef` in the session, `with-redefs`, protocols extended later): these call the generic
   entry and retire instances with their definition, as the by-form build already recompiles callers. The ABI's rule
   that a redefinition reaches every caller holds through the generic entry. Note the developer image does not keep
   it today for calls of four to eight arguments (`boot.vs` `lk_dredef`'s "D10-19 F2" guard; John, 2026-12-11:
   "Sounds like a bug"). That fix is a prerequisite here, not part of this plan.
6. **An `eval` over its ceiling: refuse the form, or throw at the first host call?** Recommend refusing before it
   runs. The capability example already refuses by name before anything runs (`docs/examples/caps`), and a form that
   ran halfway has already had effects.
7. **Code with no declared ceiling:** recommend that its ceiling be the program's grant, so nothing narrows by default
   and existing programs keep compiling. A library declares its ceiling in its caps file (`docs/release-model-PLAN.md`
   §11.3's per-library caps), and that becomes the compile-time check G4 lacks.

8. **One number semantics, in §3a's order (wasm, then Clojure, then ClojureScript). The `{:vs/lang true}` marker is
   removed, everywhere.** DECIDED
   (John, 2026-12-11, verbatim: "That was an accident." · "No, we're not going to have a language where `{:vs/lang
   true}` is in some place somewhere. We'll never be doing that ever, despite that we're accidentally doing it now." ·
   "VSv1 was built on JS. We ported it to wasm. We want Clojure/JVM number semantics though." · later the same day:
   "we'll default to wasm number semantics, then clojure number semantics, then cljs semantics"). Today two models share
   the compiler (`docs/semantics.md` §"Which namespaces get the language's model"): a user namespace gets Clojure's
   numbers, and a namespace marked `{:vs/lang true}` gets JavaScript's (a division is a double, 32-bit bit operations,
   `count` in bytes), left over from VSv1's JavaScript base. MEASURED 2026-12-11: 709 `.vs` / `.clj` / `.cljc` /
   `.cljs` files carry the marker (738 tracked files with docs and scripts; src/vs 213, src/java 184, toolchain 81,
   src/edit 45, bazel/rules_vs 28, src/veil 27, src/clojure 24, src/js 18, src/goog 10, src/engine 6, tests the rest),
   all thirteen corpus files among them. The marker is not a mode the types describe or a reason they carry: the type
   system knows the one semantics of §3a only, and unit N (§8) removes the marker and the second model from the compiler.

## 10. Prior art, by name

- Hindley–Milner and Algorithm W (Damas–Milner); HM(X) (Odersky, Sulzmann, Wehr); qualified types (Jones); row
  polymorphism (Rémy; Leijen).
- Typed Clojure and its occurrence typing (Bonnaire-Sergeant).
- Julia's type-specialized compilation, the model PLAN §0.1 adopted.
- Stream fusion (Coutts, Leshchinskiy, Stewart); shortcut fusion (foldr/build; Gill, Launchbury, Peyton Jones);
  Hickey on transducers as the bottom layer (the transducers doc §1.2).
- Perceus and FBIP (Reinking, Xie, de Moura, Leijen; Lorenzen, Leijen); Clean's uniqueness types; region inference
  (Tofte, Talpin).
- Automatic amortized resource analysis and RaML (Hoffmann et al.).
- Goose and Perennial: Go translated into a model in Coq (Chajed et al.).
- finite-wasm, the cost-semantics form `docs/metering.md` follows; ansatz and Lean 4 (§2).

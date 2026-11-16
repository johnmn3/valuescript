# Critique: technical feasibility of TEAVM-COMPILER-PLAN.md on the wasm target

Independent critic, feasibility lens. Written 2026-11-10, about 11:20 AM ET, on `lane-m/cohost-on-eve-0931`
(`/home/user/mb931`). Reviewed: [`../TEAVM-COMPILER-PLAN.md`](../TEAVM-COMPILER-PLAN.md) (all 1,098 lines), research
reports 02, 03 and 06 in full where they touch run-time mechanics, and 05 for the fib rows.

Provenance tags: **[ran it]** (an experiment of mine, below), **[read in source: path:line]**, **[read in doc: path]**,
**[cited: URL]**, **[inference]**.

## 0. Experiments I ran

All on this box, 11:11–11:15 AM ET, load average 0.11–0.16. Node 22.23.4 (`node`) and Node 24.22.1
(`/opt/node24/bin/node`). Sources in
`/tmp/claude-0/-home-user/1afe056b-56b2-5888-9bbe-8281a1634c53/scratchpad/crit/`. Each timing is best of 5 after warm-up
unless noted. They are small WAT probes, not Clojure. They test engine mechanics, not our compiler.

| ID | Probe | Result |
|---|---|---|
| X1 | `swap.mjs`. A base loop calls a `(mut (ref $fn))` global through `call_ref`, 1e7 iterations. A second instance stores its own function into the slot (the plan's §3.7.4 "not-entrant" / §3.6 region install). | Node 22: 7.05 → 23.49 ms, and 23.53 after 20 more calls. Node 24 default: 5.16 → 22.23 → 21.49. Node 24 `--wasm-deopt`: 2.74 → 17.11 → 21.67. Node 24 with `--wasm-deopt --wasm-inlining-call-indirect`: 2.74 → 21.78 → 17.49. **No configuration recovers.** |
| X2 | `swap2.mjs` V1. The cross-instance target is installed **before** any warm-up. | Node 22: 19.53 ms. Node 24: 14.22. Node 24 `--wasm-deopt`: 16.18. The cross-instance callee itself costs 2.0–5.9× the inlined same-instance call. Stale speculation is not the whole story. |
| X3 | `swap3.mjs`. A same-instance slot swap in a clean process, then the same after another instance **of the same Module** warmed the loop with a cross-instance target. | Clean: Node 22 7.32 → 22.61; Node 24 5.04 → 22.29; Node 24 `--wasm-deopt` 2.73 → 5.16 (recovers, now polymorphic). **Polluted:** the second, never-swapped instance starts at 18.74 (Node 22), 11.19 (Node 24) and 14.97 (`--wasm-deopt`) ms. That is 2.2–5.5× its clean figure. |
| X4 | `xworker.mjs`. One `Module` posted to two `worker_threads`. Worker A installs a cross-instance target and runs. Worker B (clean slot) runs after it. | Node 22: B alone 7.67 ms; B after A 18.75 ms. Node 24 `--wasm-deopt`: 3.49 → 14.30 ms. **Optimized code, and the speculation baked into it, is shared across workers for a posted Module.** The first worker to tier up decides it for all. |
| X5 | `osr.mjs` / `osrB.mjs`. A fresh module runs 2e8 loop iterations in **one call**, against 200 calls × 1e6 in a fresh process. | One call: Node 22 1,049.9 ms, Node 24 857.9, Node 24 `--wasm-deopt` 804.9. `--liftoff-only`, one call: 1,241.2. Chunked: Node 22 159.2, Node 24 122.4. **A long-running call stays at about Liftoff speed, 6.6–7.0× slower.** V8 has no wasm OSR. Tier-up only takes effect on the next call. |
| X6 | `jspi2.mjs`, Node 24. A wasm `promising` export parks through a `Suspending` import, directly and with a JS frame in between (wasm → JS import → wasm export → park). | `WebAssembly.Suspending`/`promising` are both functions, so JSPI is on by default on 24.22.1. Direct park → 7. **Park under a JS frame → `SuspendError: trying to suspend JS frames`.** |
| X7 | `sw.mjs`, Node 24. 1e5 JSPI park/resume round trips through `Promise.resolve`. | 113 ns per round trip. |
| X8 | `/opt/node24/bin/node --v8-options` | `--wasm-deopt` default **off**; `--wasm-inlining-call-indirect` off; `--experimental-wasm-jspi` on; `--experimental-wasm-wasmfx` off; `--wasm-dynamic-tiering` on; budget 13,000,000. This confirms plan §2.4. |
| X9 | `wasm-tools print /home/user/w/tvm1/out/bench/classes.wasm`, imports and VT types | Host imports include `teavmJso.createFunction0/1`, `callFunction0/1`, `callMethod0–2`, `teavmAsync.offer`, `teavm.createWeakRef`. These are paths through JS frames. `$VT<clojure.lang.RestFn>` has 158 fields, every one `(mut …)`. |

---

## 1. Required changes, ranked

### R-1. The plan has no model for Clojure state shared across instances. Its §11 ruling on `LazySeq`/`Delay` is circular, and the C10 battery gate cannot pass as written.

**What is wrong.** The plan correctly puts every Wasm GC object in one instance (§3.8, "No shared GC objects").
It never follows through on what that means for Clojure's shared mutable state:

- **Var roots, namespaces, protocol tables, multimethod tables and the class-by-name table** are GC objects on each
  instance. A `defn`, `alter-var-root`, `extend` or `defmethod` on worker k writes k's objects only. Worker j's Var is
  writable only by code running on j [inference from §3.8].
- On the JVM, a running loop on another thread sees a new non-direct-linked root at its next call. The plan's own gate
  G7.1 demands that ("loops already running observed at the next back-edge").
- C7 deliverable 2 puts the epoch hooks "at the only writers: `Var.bindRoot`…", which are writers on k. The epoch is a
  "wasm global per instance" (§10 row "Dependency epochs"). A wasm global on j cannot see a write made on k.
- §11 rules that `LazySeq`/`Delay` keep "stock once-only semantics" *because* they are "thread-confined GC objects
  [that] never cross instances". In Clojure they cross threads all the time: a `delay` or a lazy seq captured by a
  `future` or a `pmap` fn is the ordinary case.
  - C10's carriers send "captured values as Eve values". So the receiving worker gets a **copy**, and runs the delay's
    body or realizes the seq a second time. That is exactly the double side effect "run-at-most-once" forbids.
  - Captured `java.util.ArrayList`s, `volatile!`s, transients, promises and mutable arrays lose identity the same way.
  - Some captured values cannot be Eve values at all: infinite lazy seqs, Java objects, functions closing over those.
- C1 deliverable 9 shadows **every** `clojure.lang.Atom` onto Eve. Clojure atoms hold arbitrary values: functions,
  Java objects, infinite lazy seqs. 06 itself lists an `:eve-value?` predicate in cohost's seat factory [read in doc:
  06 §1, line 47], which implies a fallback the plan does not mention.
  - **Cost.** An Eve `swap!` on a 100-entry map root costs 139–185 µs on HotSpot [read in doc: 06 §4.3, citing
    jvm-heap-grade REPORT §1]. The bench's `atom swap! 1e5` row is 1.8 ms on TeaVM today. Moving every atom onto Eve
    would make that row a regression whose size is unknown until measured. No gate watches it.

**Evidence.** §3.8, §10 (dependency-epoch row), §11 (`LazySeq`/`Delay` bullet), C1 item 9, C7 item 2, C10 items 1 and
6, G7.1, G10.1 [read in doc: TEAVM-COMPILER-PLAN.md]. 03 §3.5: "every Wasm GC object is thread-confined" until
shared-everything threads ships. It is at Phase 1 [cited: github.com/WebAssembly/proposals].

**Change to make.**
1. Add a section, before C1, called **"The instance model of Clojure state"**. For each kind of state, say where it
   lives and how other instances observe it:
   - Var root;
   - thread binding;
   - namespace map;
   - protocol and multimethod tables;
   - class table;
   - `Atom`, `Delay`, `LazySeq`, `promise`, `volatile`, `Agent`.
2. Default `future`/`agent`/`pmap` work to **virtual threads on the submitting instance** (C10's continuations). That
   keeps stock identity and once-only semantics. Fork to another worker only for closures whose captures are all Eve
   values, and only when explicitly marked parallel (a `pmap` over Eve data). State this as a semantic difference from
   the `:jvm` reference and test it.
3. Make cross-instance invalidation real:
   - The dependency epoch becomes an `i32.atomic.load` of a word in **memory 1**, not a wasm global.
   - When the epoch changes, the instance runs an "apply pending registry deltas" slow path. That path re-reads the
     registry atom, rebinds its own Var objects, and late-links any new class (C2 registry).
   - Gate it: **G7.1 must include a redefinition made on worker k while a loop runs on worker j.**
4. Make `Atom` two-tier:
   - instance-local GC atom by default;
   - Eve-backed when the value is an Eve value **and** the atom is shared (cohost's `:eve-value?` seat factory);
   - a run-time error, not a silent copy, when a non-Eve value would cross.

   Add `atom swap! 1e5` to the C1 gate list with a ceiling.

### R-2. V8 has no wasm OSR, and the plan's OSR target (O20, C8) itself starts in Liftoff. Long-running loops in every tier run at Liftoff speed.

**What is wrong.**
- §3.7.5 and O20 build OSR as "a one-way call from a T0/T1 loop counter into an optimized entry at the loop header". The
  entry is a function in a freshly instantiated module. V8 compiles new modules lazily with Liftoff, and tier-up applies
  only to the *next* call [cited: 02 line 52, v8.dev/docs/wasm-compilation-pipeline].
- So a one-way OSR call whose callee then runs the rest of the loop **also runs in Liftoff**. Our OSR buys only what our
  own optimizer added, executed by a baseline compiler.
- The same limit hits T1. A long loop in an AOT function that is entered once, such as a server loop, a `-main`
  `dotimes`, or a `reduce` over 1e8 items, never reaches TurboFan.
- Measured (X5): one 2e8-iteration call took 805–1,050 ms, close to `--liftoff-only` (1,241 ms). The same work split
  into 200 calls took 122–159 ms, which is 6.6–7.0× faster.
- G8.4 compares an OSR'd loop with "the same loop compiled ahead of time". If both are entered once, both run in
  Liftoff, so the gate can pass while both are 7× slow.

**Evidence.** X5 [ran it]. 02 lines 52 and 112 [read in doc]. G8.4 and G3.3 (`--no-liftoff` never reached `main` in
170 s [ran it: 07 §7, via plan]). That last point rules out forcing eager TurboFan process-wide.

**Change to make.**
1. Replace O20's design with **loop chunking ("trampolined loops") as a code-shape rule for T1, 3a and T2.**
   - A loop whose trip count is not provably small is emitted as an outer driver that calls a separate
     `run_chunk(state…)` function every N iterations.
   - The chunk function is called repeatedly, so V8's dynamic tiering promotes it on a later call.
   - Our OSR then becomes "the next chunk call goes through a swappable slot" and needs no frame transfer.
2. Measure the chunk size N and its cost before committing (a new M-row: chunked vs unchunked on a short loop).
3. Rewrite G8.4: "a 1e8-iteration loop entered **once** in T0 and in T1 runs within the noise floor of the same work
   driven by many calls."
4. Add a T1 row with the same condition to C4 or C5, since it is a T1 problem first.
5. Track `metadata.code.compilation_priority` (compilation hints, Phase 2, flagged [cited: 03 §3.8]) as the standards
   route to eager top-tier compile of OSR targets. Do not depend on it.

### R-3. V8's optimized code, and its speculation, is shared by every instance of a Module, across workers. Per-instance slot swaps poison it. The plan's "one Module, one instance per thread" plus "per-instance install" design ignores this.

**What is wrong.**
- §3.6, §3.7.4, §3.10 and C8 items 3–4 install code **per instance**, at different times, by `struct.set`/`global.set`.
  The plan treats instances as independent.
- They are not. TurboFan code is compiled once per Module, and the call-target speculation inside it comes from
  whichever instance's feedback tiered it up first. Measured:
  - X3: within one isolate, an instance that never swapped ran 2.2–5.5× slower because another instance of the same
    Module had tiered the loop with a cross-instance target.
  - X4: across `worker_threads` sharing a posted Module, the clean worker ran 2.4–4.1× slower after the polluting worker
    ran first.
  - Without engine deopt (Node 22, and Node 24 by default, X8), nothing recovers. With `--wasm-deopt` it did not recover
    in X4 either: the polluted site was never inlined, so no guard exists to fail.
- Separately, the **callers outside a region** of a swapped root slot pay the stale-guard cost forever on V8 without
  deopt: 3.0–4.4× in X1, no recovery after 20 more calls.
  - Even a cross-instance target installed before warm-up costs 2.0–5.9× the inlined call (X2), because V8 never
    inlines across instances [cited: v8.dev/blog/wasm-speculative-optimizations].
  - §3.6 makes regions the answer for code *inside* the region. It says nothing about the call edges into a region,
    which every AOT caller of a hot run-time fn crosses (`reduce` calling a user fn defined by `eval`).
- §4's claim "V8 already inlines 99% of observed sites as monomorphic" [ran it: 07 §4.2] was measured on one instance
  with no late-linked code. In the cohost topology, with N workers and per-instance installs, it is not a stable fact.

**Evidence.** X1–X4 [ran it]. §3.8 "Parallel threads are instances" and §3.10 "Installing code is per instance"
[read in doc].

**Change to make.**
1. Add a design rule to §3.12: **"Engine speculation is per Module, process-wide. Never leave to V8 a site whose target
   can differ between instances, or change after warm-up."** Such sites are slot calls into late-linked code, Var-root
   calls, and protocol dispatch over run-time extenders. At them, our compiler either:
   - inlines statically (regions); or
   - dispatches through a site V8 does not speculate on. Pick that form by measurement: 34 ms `call_indirect` (not
     inlined on Node 22) vs a stale `call_ref` at 23 ms, from 03 §4.3 and X1.
2. **Make installs uniform.** Every instance of a Module applies the same code-table version, keyed by an epoch word in
   memory 1. An instance does not run code past a newer table version without applying it first (R-1 item 3 gives the
   mechanism). Divergent slot contents across workers are a defect.
3. Add **M16**: X1–X4 repeated on the Stage-1 image, with one hot `reduce` site calling a late-linked fn, 1 and 4
   workers, Node 22 and Node 24 (± `--wasm-deopt`). It settles how much of the "engine does it" column of §3.12
   survives the cohost topology. Run it before C5. C5's no-deopt guarded inlining is how we would compensate.
4. Re-state G2.5 and G8.1 as **multi-worker** runs (≥ 2 workers, install on one, measure on another).

### R-4. Stage order: four stages depend on things a later stage builds.

**What is wrong, item by item** [read in doc: plan §6; inference for the dependencies]:

1. **C5 needs C6's IR.**
   - C5's numeric two-version split (O2) and keyword pre-seeding (O11) are the §3.3 item 6 recognisers: "a
     `Numbers.add(Object,Object)` site becomes a numeric operation". C6 delivers those, along with the type lattice
     and the `Guard` instruction.
   - Profile annotations on IR (§3.3 item 4) appear in no stage's deliverables.
   - **G5.1** (boxed/prim ≤ 2.2) cannot be met without box elimination across calls. In `fib-boxed`, `Long::valueOf`
     is 9.7% of self time on the result path [read in doc: 05 line 105]. C2 closes the gap with inlining plus escape
     analysis [read in doc: 05 line 248], and escape analysis is C6 (O4).
2. **C2's 3a needs a run-time compiler host and the analysis state at run time.**
   - C2 item 4 compiles one class "against the frozen base's resumable analysis state". That raises three questions the
     plan leaves until C8 / M9: where the compiler runs at run time (wasm compiler body or JVM sidecar); how large the
     shipped analysis state is (precise analysis needed more than 7 GB at build time [ran it: 01, via plan §2.3]); and
     whether TeaVM (ASM-based parsing, reflection, `ServiceLoader`) compiles to Wasm GC at all.
3. **C7's resume deopt into T0 needs T0 to interpret AOT methods.**
   - C2 scopes T0 to "run-time-defined classes".
   - Resume targets for speculated **T1** code are AOT methods. T0 must then hold their IR (or bytecode plus parser) in
     the image, and a (class, method) → funcref and (class, field) → accessor table for every method it may call or
     field it may touch. That works against TeaVM's dead-code elimination and module size.
   - The plan names no stage, gate or size budget for this.
4. **G7.1 tests "running AOT, T0 and T2 code"**, but T2 arrives in C8. G8.1 likewise depends on C7 invalidation being
   right for T2.

**Change to make.**
- Split C6:
  - **C6a (IR)**: lattice, effects, recognisers, `Guard` with frame states, profile annotations. It goes before C5.
  - **C6b (PEA, O4/O14/O15)**: after C5.
- Move G5.1 to C6b. Give C5 a gate it can meet alone: `Numbers::ops`+`Numbers::minus`+`Numbers::add_1` absent from
  self time in `fib-boxed`.
- Move **M9** into C1's measurement list and decide the 3a host before C2. Add a C2 gate on the **size of the shipped
  analysis state**, plus the image-size delta of carrying the compiler.
- Add a C2 (or C6a) deliverable, **"T0 runs AOT methods"**, with a gate (resume an AOT `clojure.core` method mid-body
  under T0) and an image-size ceiling. Or choose the alternative in R-6 item 1 and say so.
- Move T2 out of G7.1 into a G8.x row.

### R-5. T0 has no representation for instances of run-time classes. Wasm cannot create struct types at run time without a module. Nothing in the plan bounds module growth or unloads classes.

**What is wrong.**
- §3.6 T0 "interprets run-time-defined classes" with no module per class. But AOT code must treat their instances as
  real objects:
  - field reads and `ref.cast`s against the superclass struct (`AFunction`, `RestFn`);
  - a VT whose `$invoke_*` slots are real funcrefs, since AOT `reduce` calls them through `call_ref`;
  - interface tests.
- A wasm struct type with new fields exists only if some module declares it [inference from the Wasm GC type system;
  the E1/E2 toys declared the late class's types in the late module: read in doc: TEAVM-E1-E2.md].
- If T0 needs a module per class anyway, there is no cheap tier. Every `eval` costs a module, and the plan has no
  unloading story. Wasm has no API to unload a module or instance, only reachability through GC [inference].
  - The run-time class registry (C2 item 5) and the class-by-name table keep every class reachable forever.
  - On the JVM, Clojure gives each top-level `eval` a fresh `DynamicClassLoader`, so those classes can be collected
    [inference from Clojure's loader design].
  - A mailbox body that evals per message grows without bound. v86 reports a ceiling "in the thousands" of modules
    [cited: v86 how-it-works.md, via 03 §6]. G2.1 alone evals 2,000 forms.

**Change to make.**
1. Specify T0's object model in C2:
   - for each non-final base class C that run-time classes may extend, the base pre-declares a generic subtype
     `$Interp<C>` (C's fields, an extra-field `anyref` array, and a run-time class descriptor);
   - its VT slots point at pre-compiled interpreter trampolines, one per signature;
   - casts to the run-time class itself are descriptor compares, not `ref.cast`.

   That gives "T0 needs no module" as a provable property. Add a gate: G2.1's 2,000 forms create **zero** modules
   under T0.
2. Add **class lifetime** as a C2 deliverable:
   - registry entries for top-level `eval` classes are weak, or keyed to the evaluating form;
   - 3a promotion happens only on hotness;
   - gate: a 1e5-form eval loop holds instance memory flat after warm-up (`--trace-gc`, `process.memoryUsage`), and the
     module count stays under the M10 ceiling.

### R-6. The deopt design (§3.7) has mechanical gaps that the R8 prototype must cover. As written, two of them cannot work.

**What is wrong** [inference from wasm semantics unless tagged]:

1. **Choose the resume target.**
   - §3.7.2 says the resume entry is "the baseline (T0) code for that method, with a dispatch on resume-point id at the
     top". T0 is an interpreter, so it has no compiled code to dispatch in.
   - The two real options are: (a) build T0 interpreter frames from the frame state, which needs R-4 item 3; or (b) a
     second, unspeculated compiled version of each speculated method with a resume dispatch. Option (b) roughly doubles
     the code of speculated methods [inference].
   - The plan must pick one per tier.
2. **"Inlined frames are resumed innermost first" with `return_call_ref` cannot be done.** A tail call discards the
   frame that would continue the outer frames. The deopt stub must make an ordinary `call` to each inner resume entry,
   then `return_call_ref` the outermost with the inner result.
3. **Exceptions and monitors in inlined frames.**
   - If the deopt fires inside an inlined callee that sits within an outer inlined frame's `try`/`finally` or
     `locking`, an exception thrown by the resumed inner frame must reach the outer frame's handler.
   - The stub therefore wraps each inner resume `call` in a `try_table` that routes to the outer frame's handler resume
     point, and the frame state carries held monitors.
   - The same applies to OSR via `return_call`: it drops the current frame's handlers, so the target must re-establish
     them.
4. **Frame-state coordinates.** §3.3 item 3 records "bytecode index, locals and stack per inlined frame". T0 interprets
   TeaVM **IR**, which is SSA after parsing and has no 1:1 mapping to JVM locals. Frame states must be in the
   coordinates the resume target reads.
5. **Frame states must honour locals clearing (O1).**
   - A frame state that captures a local Clojure has already nulled retains the lazy-seq head. That reintroduces the
     very leak O1 removes, and the leak is the largest measured cost: GC is 42–72% of CPU [ran it: 07, via plan §2.3].
   - Cleared locals must be recorded as null and never kept live by deopt metadata.
6. **Post-call epoch checks are unmeasured.**
   - §3.7.3 puts checks "after calls that can break an assumption". In Clojure that is nearly every non-inlined `IFn`
     call, since any callee may `eval`, `defn` or `extend`.
   - M11 measures only back-edges. Extend M11 to post-call checks at the call density of `reduce`/transducer loops.
   - Under R-1 the check is an atomic load from shared memory 1, not a `global.get`, so its cost must be measured in
     that form.

**Change to make.** Amend §3.7 with items 1–6. Extend R8's prototype to cover them: one region with an inlined callee
inside an outer `try`/`finally`, a lazy-seq local cleared before the guard, and a guard failing in the inner frame.
Also extend M11 as described in item 6.

### R-7. JSPI cannot park under a JS frame, and the Stage-1 image has JS-frame paths. C10's continuation plan needs a rule and a check.

**What is wrong.**
- C10 item 2 and D1 adopt JSPI for parking `future`, `promise`, `locking` and agent `await`.
- JSPI raises `SuspendError: trying to suspend JS frames` when the stack between the `promising` entry and the
  `Suspending` import contains a JS frame [ran it: X6].
- The Stage-1 module imports JSO callback machinery (`teavmJso.createFunction0/1`, `callFunction0/1`, `callMethod*`,
  `teavmAsync.offer`, `teavm.createWeakRef`) [ran it: X9]. Report 07 names JS `WeakRef` in the keyword/map path
  [read in doc: plan §4 O17].
- Any park reached through a wasm → JS → wasm callback (comparators, iterators, JS-invoked Clojure fns, the cohost pump
  calling into Clojure) traps. Worse, it traps only at run time and only when contention actually parks.
- Each virtual thread also needs its own `promising` entry, so the cohost pump that resumes them is JS
  [inference from the API].

The 113 ns round trip (X7) is not a blocker.

**Change to make.**
1. Add to C10:
   - **"No park point is reachable under a JS frame."** Enforce it statically: the compiler marks JSO-callback entry
     methods, and any park reachable from them is a build error; or the park falls back to a blocking `atomic.wait` on a
     worker.
   - Remove JS-frame paths from the core: O17's JS-free keyword intern table already moves this way.
2. Add a gate: a `locking`-contention park inside a `sort` comparator and inside a JSO callback, on Node 24. The
   expected outcome is a defined result or a compile-time error, never a `SuspendError`.

### R-8. The closed-world Binaryen pipeline (O18) conflicts with the open-world base (C2). Its 1.9× figure does not transfer.

**What is wrong.**
- O18/C4 adopt the J2Wasm `--closed-world` recipe (GUFA, TypeSSA/TypeMerging, TypeRefining).
- C2 makes the base **open**: it exports its type/slot contract so late modules can subclass, cast and call into it.
- Binaryen's closed-world passes may only rewrite types that are not visible outside the module [inference from the
  closed-world contract in the Binaryen GC guidebook, cited by the plan]. A base that exports its whole class hierarchy
  for late linking makes most of those types public, which removes most of the optimization room.
- J2Wasm's 1.9× [cited: v8.dev/blog/wasm-gc-porting] comes from a truly closed program. R4/M6 asks only "does late
  linking still work". It does not ask "what is left of the gain once the contract is public".
- Related tensions:
  - O16 marks "`final` leaf types". Closed-world leaves are not final in an open world, where `proxy` and run-time
    classes subclass any non-final class.
  - Every VT field is `(mut …)` (158 of 158 in `$VT<RestFn>`) [ran it: X9]. That blocks constant-field propagation by
    Binaryen and V8, but §3.7.4 needs mutability for not-entrant stores.

**Change to make.**
1. Re-scope O18: run closed-world passes only on types the contract does not export. Measure the gain **with the C2
   contract exported** (extend M6). Mark O18's speed-up "unknown until M6" and drop the 1.9× from its basis column.
2. O16: mark `final` **only** classes with `ACC_FINAL` (Clojure's own fn/deftype classes and final JDK classes), never
   closed-world leaves.
3. Choose VT mutability per slot. Slots that are never swapped (JDK, `final` classes) are immutable. Only slots of
   swappable roots are `mut`. Add that to C4.

### R-9. Parts of C5/O3 repeat what V8 already does. Scope them to what V8 cannot do.

**What is wrong.**
- O3 ("PGO guarded inlining and inline caches at `IFn.invoke`, keyword and protocol sites") and C5 item 4 are justified
  by HotSpot's no-type-profile ablation. On V8, the engine already holds a per-site type profile and inlines up to 4
  targets of ≤ 500 wire bytes [read in doc: 03 §4.2].
- §4 already concedes "duplicating V8's per-site `call_ref` speculation on V8 hosts" is not a priority. But O3's and
  C5's text do not carry that limit.
- Our static inlining also enlarges functions. That works against V8's own inliner (`wasm_inlining_budget=5000` TF
  nodes) and against TurboFan compile time [read in doc: 03 §4.2]. The effect is unknown until measured.

**Change to make.**
- Restrict O3/C5 guarded inlining to three cases: callees over 500 wire bytes; sites where inlining enables our own
  passes (numeric split, PEA, Var/protocol constants); and sites that cross instances or slots (R-3).
- Add a C5 gate: `--trace-wasm-inlining` counts before and after C5 on bench2. V8's own inlined-site count must not fall
  by more than our added static inlines, i.e. no net loss.
- Run M8 (Node 24 `--wasm-deopt`) before C5 rather than in parallel with C1, so C5's targets exclude what the engine
  already provides.

### R-10. The heap snapshot (O8, C3 item 2) leaves unsaid which heap it walks and what must re-run at start-up.

**What is wrong.**
- "At the end of a training ns-init it walks reachable static state". The plan does not say on which runtime.
  - On the build JVM, the objects are HotSpot objects that must be mapped onto TeaVM's struct layouts.
  - Inside the TeaVM image, a heap walker needs per-class generated field readers, because Wasm GC has no reflection
    [inference].
- 06 §4.4 states "the GC heap cannot be snapshotted in wasm" and proposes restoring from the registry atom instead
  [read in doc: 06 lines 430–436]. The plan does not reconcile the two.
- Some `<clinit>` state must not be frozen: `System.getProperty`, time, random seeds, the console streams bound to
  `*out*` (the println defect lives on that path), JS `WeakRef`-backed intern tables (X9's `createWeakRef` import),
  identity hash codes.

**Change to make.**
1. C3 names the walker: build-JVM mapping or in-image generated walker.
2. Add a "re-run at start-up" list, with the rule for adding to it (Leyden's class-init safety analysis is the model
   [cited: openjdk.org/jeps/483]).
3. Add a gate: println, `System.getProperty`, `*clojure-version*` and keyword identity after snapshot load are equal to
   a cold-init run.

---

## 2. Claims in the plan I checked and found sound

- **§2.4 Node 24 flag defaults:** wasm deopt off, `call_indirect` inlining off, JSPI on [ran it: X6, X8]. Report 03's
  "JSPI from Node 26" (features.json) is superseded on this box by the measured 24.22.1 behaviour.
- **§3.7 items 3 and 4 as mechanisms** (epoch check as a guard; not-entrant by `struct.set`): VT fields are mutable, so
  the store is possible [ran it: X9]. The performance side is R-3.
- **§3.7 item 1, restart deopt via `return_call_ref`:** tail calls ship on Node 20+ [cited: 03 §3.1]. It is valid at
  region entry, where no handler is active.
- **"No shared GC objects":** correct today [cited: proposals README, Phase 1].
- **The JIT-in-wasm shape** (module per unit, late-linked, swapped at a slot) has prior art [cited: 03 §6]. The plan's
  "novel engineering" caveat for user-space deopt is honest.

## 3. Optional improvements

1. **Stack traces.** Inlining, regions and deopt change visible frames. TeaVM takes traces from JS `Error.stack`
   (`teavm.takeStackTrace` import [ran it: X9]). Record inlined-frame tables so `.getStackTrace` and `clojure.test`
   reports match the `:jvm` reference. Add one differential-test row.
2. **T2 in production profiling.** §3.5 profiles only instrumented training builds, but T2 (C8) consumes "published
   profiles" from live instances. Name the live collection mechanism and its overhead bound (sampling at chunk
   boundaries, per R-2, is a natural place).
3. **D1 wording.** Make D1's recommendation explicit that Node 24 is chosen for JSPI, not for deopt. Add a re-check of
   `--wasm-deopt` defaults per Node minor version to W9's routine, since V8 enabled it in 13.7 [cited: v8.dev blog].
4. **Compilation-hint probe.** Whether Node 24 reads `metadata.code.call_targets` is untested (03 §3.8 tested Node 22
   only). One probe module with the section, run with `--experimental-wasm-compilation-hints`, settles O21's value.
5. **X3/X4 on the real image.** My probes are tiny WAT loops. The pollution and no-OSR effects on the Stage-1 image are
   unknown until M16 (R-3 item 3) runs. Until then, treat the 2.2–5.5× and 6.6–7.0× figures as mechanism evidence, not
   Clojure workload numbers.

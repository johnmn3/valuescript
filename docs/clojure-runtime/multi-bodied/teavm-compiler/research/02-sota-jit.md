# 02 — State of the art: HotSpot C2, Graal, V8, JSC, Cranelift, and what survives on a WebAssembly target

Research report for the TeaVM-based `:clj` compiler scope. Written 2026-11-10, 09:55 ET, on lane-m/cohost-on-eve-0931. Load average at the time of the local probes: 1.77 / 0.96 / 0.88 [ran it]. Nothing in this report was benchmarked; every local fact is a source read or a version print.

## Summary

The techniques behind "on par with HotSpot" and "TurboFan-style auto type optimization" come down to one loop. The runtime collects type and branch feedback, the optimizer speculates on it behind cheap guards, and a guard that fails hands the frame back to a slower tier through deoptimization. Class-hierarchy and constant-value assumptions are added as recorded dependencies that throw away code when they break. Every production engine surveyed runs that loop: HotSpot C1/C2, Graal, V8 Maglev/TurboFan, and JSC DFG/FTL. All of them depend on three runtime powers that WebAssembly does not give us: patching code in place, walking and rewriting native stack frames, and jumping into the middle of a running frame (OSR). None of the three is fatal. A guard can branch to an explicit exit that materializes its own frame state and calls a baseline continuation or an interpreter. Code replacement becomes a `table.set` or a funcref-field swap that new calls see. Lazy invalidation of frames already on the stack becomes a post-call epoch check. OSR becomes a one-way call from a loop poll into an optimized function that takes the loop's live state as arguments. The host engine also does part of the job for us. V8 already inlines WasmGC `call_ref` targets speculatively from its own feedback [cited: v8.dev/blog/wasm-gc-porting], and since Chrome M137 it does real deopts for Wasm [cited: v8.dev/blog/wasm-speculative-optimizations]. The Node 22 we run carries V8 12.4, which predates that deopt work [ran it]. For the IR I recommend an SSA control-flow graph: frame-state-carrying `Check` guards in the style of B3, feedback-annotated call sites, and Graal-style partial escape analysis. Not a sea of nodes, and not a full e-graph. V8 left the sea of nodes in 2025 and halved compile time [cited: v8.dev/blog/leaving-the-sea-of-nodes]. Cranelift's aegraph keeps a CFG skeleton and bought about 2% runtime for 7–8% more compile time [cited: cfallin.org/blog/2026/04/09/aegraph]. TeaVM's own IR is already an SSA CFG with phis [read in source]. For tiers I recommend: (T0) an interpreter or template baseline for run-time classes, which is also the universal deopt target. (T1) An AOT, profile-guided, closed-world boot image in the style of Leyden's JEP 515, which is the "pre-compile / pre-cache" step. (T2) A background speculative optimizing JIT that emits late-linked Wasm modules. (T3) The host engine's own Liftoff→TurboFan tiering underneath all of it.

---

## 1. Framing: two compilers stacked on each other

Our output is not machine code. It is a Wasm GC module, which V8 then compiles again with its own baseline (Liftoff) and optimizing (TurboFan/Turboshaft) tiers [cited: v8.dev/docs/wasm-compilation-pipeline]. So "a HotSpot-class compiler" here means two layers.

| Layer | Who | What it can know |
|---|---|---|
| L1: our compiler | TeaVM fork, later our own JIT | Java/Clojure semantics: class hierarchy, Var roots, boxed `Long`, protocol caches, `IFn` arities, which classes exist right now, profile data we collect |
| L2: host engine | V8 in Node (or another Wasm GC engine) | Wasm-level facts only: struct types, `call_ref` targets it has seen, branch frequencies it observes. It does not know what a Clojure Var, a protocol or a boxed `Long` is. |

[inference] Anything that needs Clojure or Java meaning (unboxing, protocol dispatch, Var-root constancy, `instance?` folding, CHA) must happen in L1. L2 gives us register allocation, instruction selection, and speculative inlining of monomorphic `call_ref` sites "for free" — if L1 emits shapes L2 can work with.

## 2. The technique catalogue

### 2.1 HotSpot (C1/C2, tiered)

- **Tiered compilation and profiling.** Code starts in the interpreter, moves to C1 (which can profile), then to C2 for hot code. Profiles (MDOs: invocation and backedge counters, branch counts, receiver-type rows at call sites and casts) feed C2's speculation. [inference: established HotSpot design; the OpenJDK wiki page "PerformanceTechniques" returned HTTP 403 to my fetch, so I could not quote it]
- **Inline caches and type-profile inlining.** C2 inlines the one or two receiver types the profile saw, behind a class-word compare. The fallback is an uncommon trap or a dispatch stub. Megamorphic sites go through vtable stubs (`invokevirtual`) or itable stubs (`invokeinterface`, which first searches the interface table and is slower). [cited: shipilev.net/blog/2015/black-magic-method-dispatch] Measured there: C2 monomorphic about 3.0 ns/call. C2 bimorphic interface at 50/50 about 9.5 ns/call. Interpreter about 114 ns/call. [cited: same; per-call figures are the article's µs/op ÷ 10,000]
- **Class-hierarchy analysis (CHA) with dependencies.** If an abstract class has only one loaded subclass, C2 calls it directly with no type check. When a later class load breaks the assumption, the runtime "can detect when the conditions under which the code was compiled are invalidated" and discards the code. Interfaces get no CHA benefit, because they typically have many implementors. [cited: shipilev.net black-magic-method-dispatch]
- **Uncommon traps and deoptimization.** Cold or unprofiled paths compile to a call back into the VM. HotSpot's `DeoptAction` enum ranges from `Action_none` through `Action_reinterpret` and `Action_make_not_entrant` to `Action_make_not_compilable`. A pc maps to a `ScopeDesc` that describes the inlined Java frames at that instruction. Dependent nmethods are marked, made not entrant, and their return pcs are patched so live frames deoptimize when control returns to them. [cited: deoptimization.hpp / compiledMethod.hpp excerpts, android.googlesource.com and cr.openjdk.java.net, see Sources]
- **OSR.** The interpreter's backedge counter triggers compilation of a version that is entered at a loop header, mid-activation. [inference: established design]
- **Escape analysis / scalar replacement, loop optimizations, range-check elimination, implicit null checks (signal-based), intrinsics.** [inference: established C2 features; not re-sourced in this report]
- **Sea of nodes.** C2's IR is Click's sea of nodes. [inference: established; V8's post traces SoN to this lineage, cited: v8.dev/blog/leaving-the-sea-of-nodes]

### 2.2 Graal and Truffle

- **Partial escape analysis (PEA).** Flow-sensitive: an allocation is scalar-replaced on the branches where it does not escape and materialized only on the branches where it does. [cited: Stadler, Würthinger, Mössenböck, CGO 2014, DOI 10.1145/2544137.2544157] The thesis reports up to 58.5% less allocated memory and up to 33% better run time. [cited: Stadler PhD thesis abstract, via search summary; I did not read the figures in the paper itself]
- **Deopt with virtual objects.** PEA composes with deoptimization because the frame state can name *virtual* objects, which the deoptimizer materializes. [inference: follows from PEA plus deopt; I did not fetch Graal's `VirtualObjectState` source]
- **Speculation log.** Graal records which speculations have failed, so that a recompile does not repeat a speculation that already deoptimized. [inference: Graal design knowledge; not sourced here]
- **Truffle partial evaluation.** The language is defined only by a self-specializing AST interpreter. Partial evaluation of that interpreter against a hot AST yields compiled code. A failed speculation falls back to the interpreter, which re-specializes, and recompiles. [cited: Würthinger et al., PLDI 2017, DOI 10.1145/3062341.3062381] Secondary sources report 0.83x of V8, 3.8x JRuby and 5x GNU R. [cited secondhand; not verified against the paper]
- Graal kept a graph IR with fixed and floating nodes. [inference]

### 2.3 V8

- **Tier ladder.** Ignition (bytecode interpreter) → Sparkplug (baseline JIT) → Maglev (mid-tier optimizer) → TurboFan. [cited: v8.dev/blog/maglev, 2023-12-05]
- **Sparkplug** compiles from bytecode in a single linear pass, with no IR. It keeps interpreter-compatible frames, so OSR and deopt need little change, and calls shared builtins for most operations. [cited: v8.dev/blog/sparkplug, 2021-05-27] On JetStream it gave +45% over Ignition alone, and +8% when TurboFan is also on. [cited: v8.dev/blog/maglev]
- **Maglev** compiles about 10x slower than Sparkplug and 10x faster than TurboFan. Its IR is SSA over a CFG, not a sea of nodes. A bytecode prepass finds loops, loop-assigned variables and liveness, so graph building is one forward pass. It speculates from feedback while building the graph: one shape check, then a plain `LoadField`, with the known shape remembered so it is not checked again. It registers dependencies on *de-facto constant globals*, inlining their values and deoptimizing if they change. Each deopt-capable node carries an abstract interpreter frame state (interpreter registers mapped to SSA values). [cited: v8.dev/blog/maglev]
- **TurboFan → Turboshaft.** In March 2025 V8 reported leaving the sea of nodes for Turboshaft, a CFG IR. The reasons: effect and control chains are error-prone; most JS nodes sit on those chains anyway, so SoN buys little; adding control flow during lowering, loop peeling and unrolling are hard; and visitation is slow ("nodes changing only once every 20 visits"). The results: compile time "divided by 2", CFG load elimination "up to 190 times faster", and SoN had about 3x more L1d misses. Status at the time: the whole JS backend and the whole Wasm pipeline were on Turboshaft; the JS frontend was moving to Maglev. The post's own verdict: "SoN is just CFG where pure nodes are floating". [cited: v8.dev/blog/leaving-the-sea-of-nodes, Darius Mercadier, 2025-03-25]
- **V8 for WasmGC (what L2 already does for us).**
  - Speculative inlining of indirect calls from runtime feedback was "the most significant individual optimization" V8 implemented for WasmGC, worth "about a 30% speedup" on the Google Sheets calc engine (Java via J2Wasm). [cited: v8.dev/blog/wasm-gc-porting, 2023-11-01]
  - Toolchain-side Binaryen `wasm-opt` made J2Wasm code on average 1.9x faster on Box2D, DeltaBlue, RayTrace and Richards. [cited: same]
  - Since M137, Liftoff keeps per-call-site feedback that moves through uninitialized → monomorphic → polymorphic (≤4) → megamorphic. TurboFan inlines up to four targets behind guards. Wasm *deopts* rebuild Liftoff frames from metadata Liftoff emitted. Dart microbenchmarks gained 1.19x from inlining alone and 1.59x with deopts; larger apps gained 1–8%. [cited: v8.dev/blog/wasm-speculative-optimizations, 2025-06-24]
  - V8 does no OSR for Wasm. Tier-up applies to new calls, so a long loop already running in Liftoff stays in Liftoff. [cited: v8.dev/docs/wasm-compilation-pipeline; v8.dev/blog/wasm-dynamic-tiering]
  - **Our Node:** v22.23.4 with V8 12.4.254.21 [ran it: `node -e 'console.log(process.versions.v8)'`]. M137 corresponds to V8 13.7 [inference: Chrome milestone M and V8 major.minor track as 13.7 ↔ M137], so the Wasm-deopt and call_indirect-inlining work is **not** in our Node. Whether the 2023-era call_ref inlining is on by default in 12.4 is unknown until we run the bench with `--trace-wasm-inlining` on this Node.

### 2.4 JavaScriptCore

- Tiers: a baseline JIT, the DFG (latency-focused, high-level optimizations), and the FTL (more optimizations). LLVM was replaced in the FTL by B3 because LLVM took about three quarters of FTL compile time. On JetStream hot functions LLVM took 4.7x longer to compile than B3, and B3's code was roughly comparable to LLVM's. [cited: webkit.org/blog/5852, Pizlo, 2016-02-15]
- **B3 IR** is a compact SSA CFG whose values do not track users. **Air** is the machine-level IR.
- **`Check` opcode.** A failed check jumps to an out-of-line OSR exit *without splitting the basic block*. With LLVM, every check had split the block and weakened optimization.
- **Patchpoints, invalidation points, and `ValueRep`s** record where OSR state lives. [cited: same]
- **Object allocation sinking and integer range analysis** in the FTL's high-level tier do much of the work. [cited: same]

The `Check`-without-block-split design is the one to copy for guards in our IR [inference].

### 2.5 Cranelift and e-graphs

- In 2022 Cranelift rebuilt its mid-end around an *acyclic e-graph* (aegraph). Side-effecting instructions stay in a CFG skeleton, and pure operators float, are hash-consed and rewritten by ISLE rules. GVN, DCE, LICM and rematerialization fall out during elaboration. Rewrites are applied eagerly and nodes are never updated afterward, so there is no fixpoint loop and no rebuild step. [cited: cfallin.org/blog/2026/04/09/aegraph]
- Measured results:
  - About 2% better code than the classical pipeline, at 7–8% more compile time.
  - The multi-representation (true union extraction) part gained "~0.1%", and its author says it "may not (yet?) be pulling its weight".
  - The average e-class size is 1.13.
  - Equality saturation was rejected for blowup and compile-time reasons.
  [cited: same]
- **Lesson** [inference from the above]: the valuable part of e-graphs for a JIT is "CFG skeleton + floating, hash-consed pure ops + rule-driven rewriting". That is the same conclusion V8 reached from the other direction ("SoN is just CFG where pure nodes are floating").

### 2.6 MLIR-style multi-level IR

Not surveyed from primary sources in this report. My [inference] is that MLIR's value — progressive lowering between dialects — is real but heavy for a JIT that must itself run inside Wasm. Two levels (a Java/Clojure-aware high level and a Wasm-shaped low level) serve the same purpose. Treat this as an unsourced opinion.

### 2.7 Specialization without deopt: block versioning and deoptless

- **Lazy basic block versioning.** Blocks are cloned lazily, one per incoming type context, while code is generated, which removes type tests without a separate analysis. It removed on average 71% of type tests, with speedups up to 50%, in the Higgs JS JIT. [cited: Chevalier-Boisvert & Feeley, ECOOP 2015, LIPIcs vol. 37]
- **Deoptless.** A failed speculation dispatches to a *specialized continuation* compiled for the observed context, instead of dropping to a slow tier. Implemented in the Ř VM for R. [cited: Flückiger et al., PLDI 2022, arXiv 2203.02340]

[inference] Both matter for us more than for native JITs, because on Wasm a "deopt" cannot rewrite a native frame. It *is* a call into a continuation. Deoptless says that continuation may itself be optimized code.

### 2.8 Whole-program (closed-world) Wasm optimization

Binaryen's GUFA infers which values can reach each location. It needs `--closed-world`, can devirtualize (for example, a vtable field written with only one value), and has type-refining variants. J2Wasm reportedly runs the pipeline about six times. [cited: github.com/WebAssembly/binaryen/wiki/GC-Optimization-Guidebook] [inference] This is the AOT half of what CHA gives HotSpot, and it applies directly to our T1 boot image, which really is closed-world at build time.

### 2.9 "New JVM goodies" relevant to our version

| Feature | Status | What it means for us |
|---|---|---|
| Leyden AOT cache (JEP 483, JDK 24); one-step cache creation (JEP 514) and AOT method profiling from training runs (JEP 515), both JDK 25 | delivered [cited: openjdk.org/jeps/515 and search summary] | The direct model for our "pre-compile / pre-cache" step: a training run writes profiles that the next start uses at once [inference] |
| Valhalla value classes (JEP 401) | reported as preview in JDK 28, March 2027 [cited: secondary press, not the JEP page] | Flattened, identity-free objects. Analog for us: scalar replacement plus WasmGC immutable structs [inference] |
| Loom virtual threads (JEP 444, final in JDK 21) | [inference: well known; not re-fetched] | The operator rules that threads come from cohost and Eve. Wasm stack switching is Phase 3 and JSPI Phase 5 [cited: WebAssembly/proposals README] |
| Vector API (incubating) | [inference] | Wasm SIMD128 exists. Low priority for Clojure workloads [inference] |

## 3. What each technique needs from the runtime, and how it maps onto Wasm

Wasm gives us: no self-modifying code and no stack introspection. It does give us: run-time module instantiation and late linking (measured in this repo: a late class module compiles and instantiates in 0.26–0.50 ms and passes `ref.test`/interface dispatch [read in source: docs/clojure-runtime/multi-bodied/TEAVM-E1-E2.md:132]), mutable tables, funcref fields, `call_ref`, exceptions (`exnref`), and structured control flow.

| Technique | Needs on a native VM | Expressible on Wasm? | Our mechanism [inference unless tagged] |
|---|---|---|---|
| Profiling counters / MDO | Mutable per-method data the code writes | Yes | Per-function feedback structs (WasmGC) or counters, written by T0/T1 code. Cost: an extra load/store per site, unknown until measured. Storage rules: §6 |
| Inline cache (mono/bi/poly) | Patchable call site | Not by patching | (a) Compile-time guarded inlining from profile: `ref.test`/class-id compare → inlined body, else slow path. (b) A per-site mutable cache struct (cached class id + funcref) read by the site: a "data IC" instead of a code IC |
| Megamorphic dispatch | vtable/itable stubs | Yes | What TeaVM emits now: `struct.get` vtable → `ref.cast` → `struct.get` fn → `call_ref` [read in source: srcjar/core/org/teavm/backend/wasm/generate/methods/WasmGCVirtualCallGenerator.java:58-71] |
| CHA + dependencies | Code list per assumption; make not-entrant; patch return pcs | Partly | Make not-entrant = swap the function's table slot or funcref back to the baseline (`table.set`). Frames already on the stack: no pc patching, so either (i) keep a type guard even with CHA (no unguarded assumption crosses a call), or (ii) after each call that could load classes or `alter-var-root`, check a global dependency epoch (`global.get` + `br_if` → exit). (i) is the default; (ii) only where profiles show it pays. Cost of (ii): unknown until measured |
| Uncommon trap / eager deopt at a guard | Map pc → frame state; rebuild interpreter frames; resume mid-method | Yes, in explicit form | The guard branches to an out-of-line exit block (B3 `Check` style) that already holds the live SSA values. It builds a frame-state record (including PEA-virtual objects, materialized there) and *calls* the deopt target: the T0 interpreter resuming at a bytecode index, or a compiled continuation (deoptless). The optimized function then returns that call's result. Inlined frames are a chain of records, innermost resumed first. No stack walking is needed, because the exit code itself knows its state |
| Lazy deopt (frames below the top) | Return-pc patching | No direct form | Epoch-check-after-call (above), or forbid: never let an unguarded speculation span a call that can break it |
| OSR entry | Jump into an optimized frame mid-loop | Not as a jump; yes as a call | The T0/T1 loop backedge counter calls `osr_f(live_state…)`, an optimized function whose entry is the loop header. Its return is the method's return. One-way only. V8 itself does not do OSR for Wasm [cited: v8.dev/docs/wasm-compilation-pipeline], so this must be ours |
| Code replacement / tier-up | Patch entry or a code pointer | Yes | Calls go through a table slot or `(ref func)` global; tier-up is `table.set`. The indirection is a `call_indirect`/`call_ref`, which V8 can then speculatively inline when monomorphic [cited: v8.dev/blog/wasm-gc-porting]. Direct calls inside one compiled module stay direct |
| Escape analysis / PEA | Nothing special; deopt must materialize | Yes | At our IR level. TeaVM already has `ScalarReplacement` (ADVANCED only) [read in source: org/teavm/vm/TeaVM.java:842]. Binaryen has heap2local-class escape analysis [cited: v8.dev/blog/wasm-gc-porting] |
| Intrinsics | Hand-written machine code per method | Yes | IR-level replacement with Wasm ops (TeaVM has an intrinsics tree [read in source: org/teavm/backend/wasm/intrinsics/]). Overflow-checked `long` math (Clojure `+`) could use the wide-arithmetic proposal's 128-bit ops, Phase 4 [cited: proposals README]; else an `i64` sign-trick check |
| Implicit null checks via SIGSEGV | Signal handling | No | Explicit checks. Wasm GC traps on null `struct.get`, but a trap is not a catchable Java NPE [inference]. RedundantNullCheckElimination exists in TeaVM [read in source: TeaVM.java:850] |
| Safepoints / GC maps | Stack maps for a precise GC | Not ours | WasmGC's collector is the engine's. Eve-memory values are not on the WasmGC heap [inference] |
| Branch-frequency layout | Profile + block layout | Partly | Wasm branch hinting custom section `metadata.code.branch_hint` (phase unconfirmed; LLVM implementation in review in 2025) [cited: LLVM cfe-commits PR #146230]. Compilation Hints is Phase 2 [cited: proposals README] |
| Threads in compiled code | Shared code cache, shared heap | Partly | WasmGC objects cannot be shared across threads until shared-everything-threads, Phase 1 [cited: proposals README]. Compiled modules can be instantiated per worker. Shared data lives in Eve's linear memory |

## 4. TeaVM today, read from source

- **IR.** TeaVM's `Program` is an SSA CFG: `BasicBlock`, `Phi`, `Incoming`, `TryCatchBlock`, about 50 instruction classes including `InvokeInstruction`, `IsInstanceInstruction`, `CastInstruction`, `NullCheckInstruction` and `BoundCheckInstruction` [read in source: srcjar/core/org/teavm/model/, model/instructions/].
- **Wasm emission.** The Wasm GC backend decompiles the optimized `Program` back to a structured AST (`org.teavm.ast.decompilation.Decompiler`) and emits Wasm from that [read in source: backend/wasm/generate/methods/WasmGCMethodGenerator.java:32,343-350]. Our structuring (relooper/stackifier) step already exists. Ramsey's "Beyond Relooper" (ICFP 2022) is the reference algorithm if we ever replace it [cited].
- **Method optimizations** (`getOptimizations`): RedundantJumpElimination and ArrayUnwrapMotion. At ADVANCED and above they add ScalarReplacement, LoopInvariantMotion, RepeatedFieldReadElimination, ConstantConditionElimination and UnusedVariableElimination. Then GlobalValueNumbering, RedundantNullCheckElimination, ClassInitElimination, UnreachableBasicBlockElimination, SystemArrayCopyOptimization and RedundantPhiElimination. LoopInversion is commented out. [read in source: org/teavm/vm/TeaVM.java:837-863]
- **Devirtualization** runs once, from the dependency analyzer's class hierarchy [read in source: TeaVM.java:657-686; model/optimization/Devirtualization.java]. Under the fast (class-hierarchy) analysis our build uses (`-Dteavm.spike.optWithFast=true` [read in source: multi-bodied/teavm/build.sh:71]) it can only prove single-implementation sites. That is consistent with the measured "ADVANCED barely faster than SIMPLE" in the brief [inference].
- **Inlining.** ADVANCED uses `DefaultInliningStrategy(100, 7, 300, true)` and FULL uses `(20, 7, 3000, false)` [read in source: TeaVM.java:692-699]. Inlining is static only, with no profile input [inference from the code read].
- **Virtual call shape.** Every virtual call does `struct.get` of the vtable from the object, a `ref.cast` to the expected vtable struct, a `struct.get` of the function, and a `call_ref` [read in source: WasmGCVirtualCallGenerator.java:58-71]. Clojure's hot paths are interface calls (`IFn.invoke`, `ISeq.first/next`, `Counted.count`, `Indexed.nth`) [inference]. How TeaVM lowers *interface* dispatch, and what that `ref.cast` costs per call, is unknown until measured with a microbench that isolates one interface call site.
- **No profiling, no guards, no deopt** anywhere in TeaVM [inference: no such classes in model/optimization or vm; a grep for a deopt or speculation subsystem found none — absence of evidence, not proof].

## 5. Where Clojure's "auto type" opportunities are

[inference throughout this section — this is the design hypothesis the measurements in §9 must test]

| Clojure hot spot | JVM/HotSpot answer | V8 analog | Our speculation + guard | Fallback |
|---|---|---|---|---|
| `IFn.invoke` on a fn value | Profile receiver class → inline | Call-site feedback → inline | Class-id compare → inlined `invoke` body | Megamorphic `call_ref` |
| Var deref (non-direct-linked code, everything defined at run time) | `Var.getRawRoot` is a volatile load; no folding | Maglev "de-facto constant globals" dependency | Treat the Var root as constant, with a dependency; `alter-var-root`/`def` bumps the epoch → not-entrant swap + post-call epoch check | Plain load |
| Boxed `Long`/`Double` arithmetic (`clojure.lang.Numbers`) | Escape analysis + intrinsics; boxing elimination is partial | Smi/heap-number speculation | Speculate "arg is Long" from the profile → unbox to `i64`, overflow-checked add, re-box only at escapes (PEA) | Generic `Numbers.add` |
| Protocol dispatch (`MethodImplCache`) | Profile + inline | Polymorphic IC | Per-site class-id → impl cache (data IC); inline the top 1–4 | Cache miss → runtime lookup |
| `instance?`, `satisfies?`, `seq?` on known shapes | Type-profile folding | Map checks folded after the first check | Fold after a dominating guard (Maglev's "remember the shape") | — |
| Keyword invoke / `get` on maps | Inline `ILookup` | — | Guard on `PersistentArrayMap`/`PersistentHashMap` class → inline lookup | Interface call |
| `nth`/`count` on vectors | Inline `Indexed`/`Counted` | Elements-kind feedback | Guard on `PersistentVector` → inline the trie walk | Interface call |
| Lazy seq chains (`map`/`filter`) | Inlining + EA of the seq objects | — | PEA across `LazySeq` realization; probably limited [inference] | — |

The bench rows in the brief (reduce+map+range 6.3x slower than the JVM, hash-map assoc 3.7x, str+interpose 5.6x) are the ones most likely to move with call-site inlining plus unboxing [inference]. Which factor dominates is unknown until a per-workload profile (Node `--cpu-prof` on the Wasm, or V8 `--trace-wasm-inlining`) attributes the time.

## 6. Constraints from cohost and Eve

- **Where feedback lives.** HotSpot updates MDOs racily, without atomics [inference]. Under Eve's law ("atoms all the way down", rule 12), profile data that is shared or persisted would have to be Eve-resident. A per-thread feedback vector on the WasmGC heap of that worker is not Eve memory at all. Whether it holds "values" in the sense of rule 12's ThreadUnsafe exception is an operator question (§10). For the Leyden-style persisted profile (T1's input), the natural home is an Eve atom keyed by the boot-image hash [inference].
- **Code sharing across threads.** One cohost program per thread is the ruling. WasmGC heaps are per-worker today (shared-everything threads, Phase 1 [cited: proposals README]). So compiled modules are shared as compiled code (a `WebAssembly.Module` can be posted between workers [inference: standard structured-clone behavior; not re-sourced]) and instantiated per worker. A tier-up in one worker must be announced to the others: a broadcast of "module M replaces function F" that each worker applies with its own `table.set` [inference].
- **The JIT's own memory.** The optimizer's IR is ordinary WasmGC or JVM heap data inside the compiler, not Eve memory. Rule 12's ban on arenas applies to Eve allocators. A compiler's per-compile node pool is not an Eve structure, but anything handed to or stored in Eve must follow the law [inference; worth an explicit operator nod, §10].
- **Background compile threads.** These come from cohost. The JIT runs as a Wasm program in a sibling worker, the TeaVM-in-TeaVM shape that E1 measured at 0.67 s per class warm [read in source: TEAVM-E1-E2.md:13]. That is far too slow for per-fn T0 but tolerable for T2 of a hot method [inference]. T2 compile latency is unknown until we time a single-method optimizing compile of a hot `clojure.core` fn in that worker.

## 7. IR recommendation

**Recommended: SSA CFG with block-local floating-free semantics, plus four additions.** It evolves TeaVM's existing `Program`; it is not a new IR.

1. **`Guard`/`Check` instruction with a frame-state operand, without splitting the block** (B3 [cited: webkit.org/blog/5852]). The frame state maps the bytecode index and locals/stack of every inlined frame to SSA values or virtual objects. This is Maglev's abstract interpreter frame state [cited: v8.dev/blog/maglev] plus Graal's virtual-object entries for PEA [inference].
2. **Feedback-annotated call sites and type checks.** Each `InvokeInstruction`/`IsInstanceInstruction` can carry a profile: class-id histogram, counts.
3. **Dependency set per compiled unit.** CHA facts, Var-root constancy and protocol-extension facts, each with the epoch it was taken at. This is HotSpot's dependencies [cited: deoptimization.hpp excerpts] and Maglev's constant-global dependencies [cited: v8.dev/blog/maglev].
4. **Optional, later: an aegraph mid-end for pure ops only.** Cranelift measured ~2% runtime for 7–8% compile time [cited: cfallin.org aegraph]. Build it only if a profile shows GVN/LICM misses matter.

Why not a sea of nodes:
- V8 measured a 2x compile-time cost and correctness trouble with effect chains, for JS and Wasm workloads [cited: v8.dev/blog/leaving-the-sea-of-nodes].
- Clojure-on-JVM code is call- and field-load-heavy, so most nodes would sit on effect chains, the same situation V8 described for JS [inference].
- Our T2 compiler itself runs inside Wasm, where compile speed is at a premium [inference].
- Graal and C2 show SoN can reach top Java performance [inference]. The argument against it is cost and complexity, not peak quality.

Why not a full e-graph: equality saturation was rejected even by the e-graph-based Cranelift for compile-time reasons [cited: cfallin.org aegraph].

**Output structuring.** Keep TeaVM's Decompiler → structured AST → Wasm for now [read in source]. Guard exits become out-of-line `block`/`br_if` targets at function end, so they do not perturb the main loop structure [inference].

## 8. Tier recommendation

| Tier | What | Analog | Compile cost | Purpose |
|---|---|---|---|---|
| **L2 (always)** | V8 Liftoff → TurboFan on our Wasm, with call_ref speculative inlining; Wasm deopts on V8 ≥ 13.7 | — | engine's | Register allocation, isel, engine-level inlining [cited: v8.dev wasm posts] |
| **T0** | Interpreter for run-time-defined classes (Stage 3b), *or* a Sparkplug-style template compiler from bytecode with no IR and interpreter-compatible frame records | Ignition / Sparkplug [cited] | Interpreter: none; template: unknown until prototyped | Run-time classes; **the universal deopt target** (HotSpot deopts to the interpreter [cited: deoptimization.hpp `Action_reinterpret`]) |
| **T1** | AOT boot image: TeaVM whole-program, closed-world, with the profile from a training run (receiver histograms → guarded inlining, unboxing, Var-root constancy) and Binaryen GUFA | Leyden JEP 483/515 [cited]; J2Wasm + Binaryen [cited] | Build time (TeaVM ≈34 s today per the brief, before PGO) | The "pre-compile / pre-cache" step. Most of the gain for code known at build time, at zero run-time compile cost [inference] |
| **T2** | Background speculative optimizing JIT: per hot method or hot run-time class, emits a late-linked module and swaps it in via a table | C2 / TurboFan / Maglev | Unknown until measured (E1's 0.67 s/class is TeaVM unoptimized-for-JIT) | Run-time classes and profile drift after start |

Order of building [inference, to be reconciled with the impl plan]:
1. T1 PGO, because it needs no deopt machinery if every speculation is guarded with a slow-path *call* rather than a deopt.
2. Guards with deopt to T0.
3. T2.

Note: a guarded speculation whose slow path is just "call the generic version and continue" needs **no deopt at all**. It gives up only the downstream facts (the post-guard code must merge both paths). V8 measured the value of real deopts over guarded inlining alone at 1.19x → 1.59x on Dart microbenchmarks [cited: v8.dev/blog/wasm-speculative-optimizations]. That is the size of the prize for building the deopt path, on that workload.

## 9. Unknowns, each with the measurement that settles it

| Unknown | Measurement |
|---|---|
| How much of the 2–6x gap is dispatch vs boxing vs allocation | `node --cpu-prof` (or `--prof`) on each bench row of the Wasm build; attribute to `call_ref`/`ref.cast`, `Numbers`, allocation |
| Whether V8 12.4 already inlines our `call_ref` sites | `node --trace-wasm-inlining` on the bench, this Node |
| What a newer V8 (≥13.7, with Wasm deopts) gives for free | Same bench under a Node release carrying V8 ≥ 13.7 (identify the release, then run it) |
| Cost of a post-call dependency-epoch check | Microbench: hot loop with and without `global.get`+`br_if` after each call |
| Cost of TeaVM's per-call `ref.cast` on vtable dispatch | Microbench of one monomorphic interface/virtual site, with the cast removed by hand in WAT |
| T2 single-method optimizing compile latency | Time one ADVANCED-level compile of a hot clojure.core fn inside the Wasm-hosted TeaVM |
| Gain of PGO-only T1 | Hand-annotate the top call sites of one bench row with profile-guarded inlining; compare |

## 10. Open questions for the operator

(Only questions I could not answer from CLAUDE.md rules 12/16/26 or the brief.)

1. **Profile storage under the Eve law.** Is a per-worker, racily updated feedback vector (receiver class-ids and counters on that worker's WasmGC heap, never published, merged only when a compile reads it) acceptable? Or must run-time feedback be Eve atoms from the start? The persisted training profile for T1 would be an Eve atom either way.
2. **The deopt target.** Is the Stage-3b interpreter (for run-time classes) also acceptable as the general deopt/resume target for optimized code? That would make it a permanent tier, not just a fallback for run-time-defined classes.
3. **Host engine floor.** May we require a Node whose V8 has Wasm deopts and call_indirect inlining (V8 ≥ 13.7, newer than our Node 22 / V8 12.4)? Our design would then lean on L2 for engine-level inlining instead of duplicating it.

## Sources

Primary engine and spec sources:
- V8, "Land ahoy: leaving the Sea of Nodes", D. Mercadier, 2025-03-25 — https://v8.dev/blog/leaving-the-sea-of-nodes
- V8, "Maglev — V8's fastest optimizing JIT", 2023-12-05 — https://v8.dev/blog/maglev
- V8, "Sparkplug — a non-optimizing JavaScript compiler", 2021-05-27 — https://v8.dev/blog/sparkplug
- V8, "Speculative optimizations for WebAssembly using deopts and inlining", 2025-06-24 — https://v8.dev/blog/wasm-speculative-optimizations
- V8, "A new way to bring garbage collected programming languages efficiently to WebAssembly", A. Zakai, 2023-11-01 — https://v8.dev/blog/wasm-gc-porting
- V8, WebAssembly compilation pipeline — https://v8.dev/docs/wasm-compilation-pipeline
- V8, "WebAssembly Dynamic Tiering" — https://v8.dev/blog/wasm-dynamic-tiering
- WebKit, "Introducing the B3 JIT Compiler", F. Pizlo, 2016-02-15 — https://webkit.org/blog/5852/introducing-the-b3-jit-compiler/
- C. Fallin, "The acyclic e-graph", 2026-04-09 — https://cfallin.org/blog/2026/04/09/aegraph/
- Binaryen GC Optimization Guidebook — https://github.com/WebAssembly/binaryen/wiki/GC-Optimization-Guidebook
- WebAssembly proposals README (phases as of fetch, 2026-11-10) — https://github.com/WebAssembly/proposals/blob/main/README.md
- LLVM branch-hinting PR #146230 (mailing-list thread) — https://lists.llvm.org/pipermail/cfe-commits/Week-of-Mon-20250630/726324.html
- HotSpot deoptimization source excerpts — https://android.googlesource.com/platform/libcore/+/b0933034e00/src/hotspot/share/runtime/deoptimization.hpp ; https://cr.openjdk.java.net/~phh/8219586/webrev.11u.04/src/hotspot/share/code/compiledMethod.hpp.sdiff.html
- A. Shipilëv, "The Black Magic of (Java) Method Dispatch", 2015 — https://shipilev.net/blog/2015/black-magic-method-dispatch/
- JEP 515: Ahead-of-Time Method Profiling — https://openjdk.org/jeps/515

Papers:
- Stadler, Würthinger, Mössenböck, "Partial Escape Analysis and Scalar Replacement for Java", CGO 2014 — https://oberon.ssw.jku.at/Research/Papers/Stadler14/Stadler2014-CGO-PEA.pdf
- Würthinger et al., "Practical partial evaluation for high-performance dynamic language runtimes", PLDI 2017 — https://research.jku.at/en/publications/practical-partial-evaluation-for-high-performance-dynamic-languag/
- Chevalier-Boisvert & Feeley, "Simple and Effective Type Check Removal through Lazy Basic Block Versioning", ECOOP 2015 — https://arxiv.org/abs/1411.0352
- Flückiger, Ječmen, Krynski, Vitek, "Deoptless", PLDI 2022 — https://arxiv.org/abs/2203.02340
- N. Ramsey, "Beyond Relooper", ICFP 2022 — https://icfp22.sigplan.org/details/icfp-2022-papers/1/Beyond-Relooper-Recursive-Translation-of-Unstructured-Control-Flow-to-Structured-Con

Secondary (flagged where used):
- JEP 401 / Valhalla JDK 28 preview reporting — https://inside.java/2025/10/27/try-jep-401-value-classes/ ; https://infoq.com/news/2026/08/jep401-value-objects-preview

Local:
- TeaVM 0.14.1 sources, /home/user/w/teavm-spike/smoke/srcjar/core/org/teavm/ (vm/TeaVM.java, model/, model/optimization/, backend/wasm/generate/methods/)
- /home/user/mb931/multi-bodied/teavm/build.sh
- /home/user/mb931/docs/clojure-runtime/multi-bodied/TEAVM-E1-E2.md
- `node -e 'console.log(process.versions.v8, process.version)'` → `12.4.254.21-node.57 v22.23.4`

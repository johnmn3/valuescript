# TeaVM 0.14.1 compiler internals: what to keep, what to replace

Research report 01 for the TeaVM `:clj`-leg compiler scoping. Written 2026-11-10, about 10:05 ET. Source read is the TeaVM 0.14.1 sources jar unpacked at `/home/user/w/teavm-spike/smoke/srcjar/core` (all `path:line` references below are relative to `.../srcjar/core/org/teavm/` unless they start with `/`). All runs were on this 4-core / 15 GB box with load average between 0.8 and 2.5.

## Summary

TeaVM is a closed-world, whole-program, ahead-of-time Java compiler. Its middle is good, reusable engineering: an SSA IR (`model.Program`, phis, optional sigma nodes), a bytecode front end, and a per-method optimizer with about a dozen passes. But its optimizer is shallow by HotSpot or TurboFan standards. It inlines only methods that are called once (or are trivial) at ADVANCED. It devirtualizes only call sites where analysis finds exactly one implementation. Escape analysis is intraprocedural and treats every call argument as escaping. There is no profile, no speculation, no guards and no deoptimization. On the real Clojure build, fast (class-hierarchy) analysis devirtualized 9,009 call sites and left 9,961 virtual. The commonest virtual site, `IFn.invoke(Object)`, has 917 possible targets, and only 2 of 17,977 checked casts were eliminated [ran it]. Precise (points-to) analysis runs out of memory on clojure.core because of its propagation worklist, not its type sets. At 7 GB, 2.99 M `Transition` edges held 0.5–0.8 M queued pending-type sets, which are 4.9 GB of `int[]` out of a ~5.3 GB live heap; the OOM is thrown inside `IntHashSet.ensureCapacity` [ran it]. Upstream changed that structure on 2026-11-09 [cited]. I applied the same idea as a class shadow on 0.14.1. The OOM moved from about 210 s to about 300 s but did not go away: 2.08 M queued transitions each held a BitSet, 4.9 GB [ran it]. So the fix is algorithmic (saturation or shared deltas), not a better set. The Wasm GC backend lowers a virtual or interface call to `struct.get vt; ref.cast VT<C>; struct.get slot; call_ref`. It has no itables: interface methods are folded into class vtables by a whole-program pass. Class `instanceof` uses native `ref.test`; interface `instanceof` uses closed-world tag ranges baked in as constants. Every one of those is a closed-world assumption that blocks run-time classes. **Verdict:** keep the bytecode front end, the IR, the Wasm GC emitter's low layers (module model, binary writer, type/rec-group builder), the classlib and the runtime glue. Replace the analysis (with a saturating, incremental points-to analysis), the optimizer's top tier (a speculative, profile-driven tier with deopt, which TeaVM has no concept of) and the dispatch/type-test design in the Wasm GC backend (open-world itables or hashed dispatch, open type ids). TeaVM is Apache-2.0, has had very frequent commits this month, and is driven essentially by one maintainer. That maintainer has written that cross-module dynamic linking is "not possible, and I hope will never been" [cited]. So a long-lived fork is the realistic model, and upstream changes in exactly the areas we would rewrite (the analysis was touched 2026-11-09) make rebases expensive.

---

## 1. The IR (`org.teavm.model`)

### 1.1 Shape

| Element | What it is | Provenance |
|---|---|---|
| `Program` | List of `BasicBlock`s plus a flat list of `Variable`s; `createVariable`, `pack`, `rearrangeBasicBlocks` | [read in source: model/Program.java:21-155] |
| `BasicBlock` | Doubly-linked instruction list, list of `Phi`s, list of `TryCatchBlock`s, an `exceptionVariable` | [read in source: model/BasicBlock.java:27-33] |
| `Instruction` | Abstract; ~45 concrete kinds in `model/instructions/` (Assign, Binary, Branching, BinaryBranching, Switch, Jump, Exit, Raise, Invoke, InvokeDynamic, Construct, ConstructArray, ConstructMultiArray, Get/PutField, Get/PutElement, UnwrapArray, ArrayLength, CloneArray, Cast, CastNumber, CastInteger, IsInstance, NullCheck, BoundCheck, InitClass, MonitorEnter/Exit, constants, …) | [read in source: model/instructions/ listing] |
| `Phi` / `Incoming` | Phi with a receiver variable and incomings (value, source block) | [read in source: model/Phi.java:23-26, model/Incoming.java:18-21] |
| `Sigma` / `Outgoing` | e-SSA split nodes, produced on demand by `PhiUpdater` when a sigma predicate is set (used for nullness facts) | [read in source: model/Sigma.java; model/util/PhiUpdater.java:101-185] |
| `InvocationType` | `SPECIAL` (direct) vs `VIRTUAL` | [read in source: model/instructions/InvocationType.java] |

### 1.2 Is it SSA?

Yes. The parser builds a non-SSA program from ASM's tree, splits irreducible control flow by node splitting (`GraphUtils.splitIrreducibleGraph`), then runs `PhiUpdater.updatePhis` to put it in SSA form [read in source: parsing/Parser.java:90-121]. Every pass in `model/optimization` assumes SSA. At the end, `RegisterAllocator` coalesces variables into registers (graph colouring, `model/util/GraphColorer.java`, `InterferenceGraphBuilder.java`) before code generation [read in source: vm/TeaVM.java:798-803].

### 1.3 Types

- **Variables carry no type.** `Variable` has `index`, `register`, `debugName`, `label`, and nothing else [read in source: model/Variable.java:18-23].
- **Types live on instructions.** A field access carries `FieldReference` + `fieldType`; an invoke carries a `MethodReference` (full descriptor); a cast carries `targetType`; arithmetic carries `NumericOperandType` [read in source: model/instructions/*].
- **Types are `ValueType`:** `Primitive(kind)`, `Object(className)`, `Array(itemType)`, `Void`, plus method-handle/descriptor forms [read in source: model/ValueType.java].
- **Per-variable types are recomputed by analyses when needed:**
  - `TypeInferer` gives a coarse `VariableType` (INT, LONG, FLOAT, DOUBLE, OBJECT and seven array categories) [read in source: model/util/VariableType.java:18-33]. Used by register allocation, the decompiler, the lowlevel/C backend.
  - `BaseTypeInference<T>` is a generic forward (optionally backward) dataflow over `ValueType`s [read in source: model/analysis/BaseTypeInference.java:64-85]. The Wasm GC backend subclasses it as `PreciseTypeInference` to pick wasm local types; its merge of two distinct classes walks the hierarchy for a common supertype [read in source: backend/wasm/types/PreciseTypeInference.java].
  - `ClassInference` is an intraprocedural set-of-classes inference seeded by the dependency analysis and capped at a size (30 when used by inlining) [read in source: model/optimization/Inlining.java:428; model/analysis/ClassInference.java].
  - `NullnessInformation` builds nullness facts over the e-SSA form [read in source: model/analysis/NullnessInformation.java].
- **No speculative or profile types exist anywhere.** There is no notion of "observed type at this site" [inference from reading the full `model/analysis` and `model/optimization` packages].

### 1.4 How code reaches wasm

The Wasm GC backend does not translate the IR directly. It decompiles each method's optimized IR into a structured AST (`ast/decompilation/Decompiler.decompileRegular`), then generates wasm from that AST [read in source: backend/wasm/generate/methods/WasmGCMethodGenerator.java:340-352]. So structured control flow comes from the decompiler, which needs reducible CFGs (hence the node splitting at parse time). There is no wasm-level optimizer in TeaVM: `backend/wasm/optimization/` holds only `WasmUsageCounter` (index ordering) [read in source: backend/wasm/optimization/; WasmGCTarget.java:539,601]. Binaryen `wasm-opt` does the wasm-level work outside TeaVM; Stage 1 took the module from 13.0 MB to 3.8 MB that way [read in TEAVM-STAGE1.md].

### 1.5 Fitness for an optimizing compiler

- **Good:** SSA, phis, e-SSA support, dominator utilities (`common/DominatorTree`, `model/util/DominatorWalker`), loop graph (`common/LoopGraph`), a liveness analyzer, an interpreter for the IR (`model/Interpreter.java`), text listing (`model/text/ListingBuilder`), and serialization for caching (`cache/ProgramIO.java`) [read in source].
- **Missing for a TurboFan/C2-class tier** [inference]:
  - typed SSA values (a lattice per value);
  - frame states / deopt points attached to instructions;
  - an effect/control chain or memory SSA. Side effects are implicit in instruction order inside a block, so passes such as GVN and LIM hard-code which instructions are pure;
  - guards (speculative checks with a deopt target);
  - a "uncommon trap" instruction;
  - a sea-of-nodes or similar scheduling freedom.

  These can be added to a block-based SSA IR (Graal's IR and V8's Maglev/Turboshaft graph are CFG-based with explicit effects) [inference], so the IR is extendable rather than disqualifying.
- **String-keyed GVN:** GVN hashes values by building strings such as `"@" + a + "+@" + b` [read in source: model/optimization/GlobalValueNumbering.java:282-341, 537-790]. It works but is slow and allocation-heavy at scale [inference].

## 2. The optimizer: every pass, what it does, its limits, its level

TeaVM has three levels, `SIMPLE`, `ADVANCED`, `FULL` (`vm/TeaVMOptimizationLevel.java`). The default inside `TeaVM` is SIMPLE [read in source: vm/TeaVM.java:155]. Stage 1 builds use ADVANCED with fast analysis via the fork's `TeaVMTool` shadow [read in TEAVM-STAGE1.md].

### 2.1 Pipelines

- **SIMPLE = "lazy pipeline":** no devirtualization, no class-init analysis, no inlining. Each class is linked and each method optimized on demand, when the backend asks for it (`PostProcessingClassHolderSource`) [read in source: vm/TeaVM.java:442-451, 544-548, 1018-1075].
- **ADVANCED and FULL = "eager pipeline"** [read in source: vm/TeaVM.java:482-542]:
  1. link;
  2. `devirtualize`;
  3. `ClassInitializerAnalysis` + insert/eliminate `InitClass`;
  4. `inline` (FULL also devirtualizes inside the inliner with `ClassInference`);
  5. the per-method fixed-point loop (`optimize` → `optimizeMethodCacheMiss`, which repeats `getOptimizations()` until nothing changes) [read in source: vm/TeaVM.java:770-797];
  6. register allocation.

### 2.2 Whole-program passes

| Pass | What it does | Limits | Level | Provenance |
|---|---|---|---|---|
| `Devirtualization` | For each `VIRTUAL` invoke, asks the dependency analysis for the receiver variable's type set, maps it to implementations; if exactly one, rewrites to `SPECIAL` with a weak cast. Also marks casts "weak" (unchecked) when no type in the set can fail | Monomorphic only: no bimorphic or polymorphic inline cache, no guarded devirtualization, no type profile. Under fast analysis every variable's type set is "all instantiated types", so it degrades to class-hierarchy analysis | ADVANCED, FULL | [read in source: model/optimization/Devirtualization.java:96-125, 156-219; vm/TeaVM.java:497-499] |
| `ClassInitializerAnalysis` | Classifies each class's `<clinit>` as STATIC (run once at start in a computed order; no lazy checks) or DYNAMIC (lazy, guarded) by analysing the initializer's effects to a depth bound | SIMPLE treats every class as dynamic (`ClassInitializerInfo.EMPTY`) | ADVANCED, FULL | [read in source: model/analysis/ClassInitializerAnalysis.java:60-140; vm/TeaVM.java:502-512, 564-588] |
| `Inlining` + `DefaultInliningStrategy` | Bottom-up order over the call graph; inlines `SPECIAL` calls under a complexity budget. ADVANCED: `(complexity 100, depth 7, total 300, onceUsedOnly=true)`. FULL: `(20, 7, 3000, false)`. Methods with no remaining users are deleted | **ADVANCED inlines only methods with a single call site, or trivial ones (score ≤ 1).** FULL inlines small methods (score ≤ 20) anywhere. No call-site frequency, no profile, no polymorphic inlining | ADVANCED, FULL | [read in source: vm/TeaVM.java:689-737; model/optimization/DefaultInliningStrategy.java:30-118] |
| Inliner devirtualization (`Inlining.devirtualize`) | Intraprocedural `ClassInference` (sets capped at 30 classes) before inlining; monomorphic rewrite | FULL only | FULL | [read in source: model/optimization/Inlining.java:161-176, 426-485; vm/TeaVM.java:701-703] |

### 2.3 Per-method passes (`TeaVM.getOptimizations`, run to a fixed point)

Order as registered [read in source: vm/TeaVM.java:837-864]:

| # | Pass | What it does | Limits | Level |
|---|---|---|---|---|
| 1 | `RedundantJumpElimination` | Merges a block into its single-predecessor jump target | — | all |
| 2 | `ArrayUnwrapMotion` | Moves `UnwrapArray` (array struct → data) next to its producer so it is shared | local | all |
| 3 | `ScalarReplacement` | Replaces non-escaping allocations' fields with SSA variables, splitting phis | Intraprocedural `EscapeAnalysis` in which **any invoke argument, receiver, return, cast, store or array element escapes** [read in source: model/analysis/EscapeAnalysis.java:325-388]. A `new` is followed by an `<init>` invoke, so the object escapes unless the constructor was inlined, and ADVANCED inlines only once-used methods [inference] | ADVANCED+ |
| 4 | `LoopInvariantMotion` | Hoists pure instructions (constants, arithmetic, assign, casts, array length, unwrap, instanceof, null check) to a loop preheader | No field or array loads (they are not "movable"), no calls [read in source: model/optimization/LoopInvariantAnalyzer.java:57-150] | ADVANCED+ |
| — | `LoopInversion` | Exists (`LoopInversionImpl.java`, 418 lines) | **Commented out** in the pipeline [read in source: vm/TeaVM.java:843] | none |
| 5 | `RepeatedFieldReadElimination` | Forwards repeated field reads along the dominator tree; invalidates on writes per `AliasAnalysis` and on calls | Calls invalidate everything; intraprocedural [read in source: model/optimization/RepeatedFieldReadElimination.java:41-60] | ADVANCED+ |
| 6 | `GlobalValueNumbering` | Dominator-tree GVN over pure expressions plus constant folding; in SIMPLE mode it preserves debug names | Pure ops only (no loads); string keys | all |
| 7 | `RedundantNullCheckElimination` | Removes `NullCheck`s on proven non-null values; cuts blocks after proven null | intraprocedural nullness | all |
| 8 | `ConstantConditionElimination` | Folds branches on constants or known nullness | — | ADVANCED+ |
| 9 | `RedundantJumpElimination`, `UnusedVariableElimination` | cleanup | — | ADVANCED+ |
| 10 | `ClassInitElimination` | Deletes an `InitClass` dominated by another for the same class, or by any invoke on that class | dominance only | all |
| 11 | `UnreachableBasicBlockElimination`, `UnusedVariableElimination` | DCE | — | all |
| 12 | `SystemArrayCopyOptimization` | Rewrites `System.arraycopy` to `fastArraycopy` when static types prove compatibility | only if the target asks | all (wasm: yes) |
| 13 | `RedundantPhiElimination` | Removes trivial phis | — | all |

All rows are [read in source: model/optimization/<Pass>.java and vm/TeaVM.java:837-864].

### 2.4 Before/after-optimization target hooks

- In strict mode the Wasm GC target inserts `NullCheck` and `BoundCheck` instructions before optimization, so the passes above can remove them [read in source: backend/wasm/WasmGCTarget.java:105-106, 212, 264-280].
- `strict` also emits checked casts (`ref.cast` vs. a supertype function) [read in source: backend/wasm/generate/methods/WasmGCGenerationVisitor.java:606-641].

### 2.5 What the passes buy on Clojure (measured)

Fast-analysis ADVANCED build of the Stage-1 bench program, logging devirtualization (`-Dorg.teavm.logDevirtualization=true`) [ran it, 2026-11-10 09:56:57–09:57:25 ET, load 1.73; build 27.7 s, 3,447 classes; log at `/tmp/claude-0/-home-user/1afe056b-56b2-5888-9bbe-8281a1634c53/scratchpad/devirt/build.log`]:

| Measure | Value |
|---|---|
| Virtual call sites left virtual | 9,961 |
| Call sites made direct | 9,009 |
| Casts proven safe ("ELIMINATED") | 2 |
| Casts left checked ("REMAINING") | 17,975 |
| Implementations per remaining virtual site | min 1, median 59, max 917 |
| Remaining sites with exactly 2 implementations (bimorphic) | 813 |

The heaviest remaining virtual sites:

| Call | Remaining sites |
|---|---|
| `IFn.invoke(Object)` (917 implementations) | 2,240 |
| `IFn.invoke(Object, Object)` | 903 |
| `ISeq.first()` (33 implementations) | 588 |
| `ISeq.next()` | 583 |
| `IObj.withMeta` | 510 |
| `IFn.invoke(Object, Object, Object)` | 355 |
| `ILookupThunk.get` | 320 |
| `IFn.invoke()` | 302 |

Reading of these numbers [inference]: Clojure's hot paths (`IFn.invoke`, `ISeq.first/next`, `count`) are megamorphic under any static analysis of the whole program, precise or not. A static points-to analysis can split some sites by caller (a precise analysis with context would see `(map f xs)` call sites differently), but HotSpot's advantage on this code is profile-driven: per-site type feedback, guarded inlining of the 1–2 observed receivers, and deopt. TeaVM has no machinery for any of that. This supports the unmeasured Stage-1 attribution of the remaining gap to dynamic dispatch. It does not measure it; that needs a profile of the bench under Node (`--cpu-prof`) to split time between `call_ref` dispatch, casts, allocation and the rest. Unknown until that measurement.

### 2.6 Known optimizer defect

At ADVANCED, a devirtualized interface call deleted `A::f` from `VT<A>`, and a later real virtual call through that slot trapped on null [read in TEAVM-E1-E2.md §E2.2]. That is a bug in how the Wasm GC vtable builder consumes `TeaVM.virtualMethods` after devirtualization [inference]. Not checked against HEAD.

## 3. Dependency analysis: precise vs fast, and why precise ran out of memory

### 3.1 What it is

`DependencyAnalyzer` (965 lines) is reachability analysis plus a flow-insensitive, context-insensitive points-to analysis over *types* (not allocation sites) [read in source: dependency/DependencyAnalyzer.java]:

- Each method, field, parameter, return value, array-item slot and class-value slot gets a `DependencyNode` [read in source: dependency/PreciseDependencyAnalyzer.java:43-107].
- Each node holds a `TypeSet` of `DependencyType` indices (one per class or array type seen) [read in source: dependency/TypeSet.java:28-60].
- Assignments become `Transition` edges (source, destination, optional type filter) [read in source: dependency/Transition.java:24-34].
- Virtual calls are resolved as receiver types arrive (`VirtualCallConsumer`), which links new methods. So reachability and points-to are solved together, Andersen-style on types [read in source].

**Two subclasses** (factory chosen by `TeaVMBuilder`; precise is the default [read in source: vm/TeaVMBuilder.java:34]):

| | `PreciseDependencyAnalyzer` | `FastDependencyAnalyzer` |
|---|---|---|
| Nodes per variable | One per SSA variable after `DataFlowGraphBuilder` merges assignment chains [read in source: dependency/DependencyGraphBuilder.java:76; DataFlowGraphBuilder.java:58-91] | Every variable, parameter, result, field and array item is the single `instancesNode` [read in source: dependency/FastDependencyAnalyzer.java:61-64, 85-112] |
| Type filtering | Per-node `typeFilter` from the declared type | Per-class "subtype nodes" fed from `instancesNode`; virtual calls subscribe to the subtype node of the declaring class [read in source: FastDependencyAnalyzer.java:114-159] |
| Domain optimization | On: nodes whose sets must be equal share one `TypeSet` ("domains", up to 100 nodes per merge walk) [read in source: dependency/DependencyNode.java:455-517] | Off |
| Array items | Nested per degree up to 2, then one global "any array item" node [read in source: PreciseDependencyAnalyzer.java:69-92] | `instancesNode` |
| Result | Per-variable type sets → real devirtualization and cast elimination | Rapid-type-analysis precision: "any instantiated subtype of the declared class" [inference from the code above] |

### 3.2 Measurement: what fills the heap

**Stock 0.14.1, precise analysis.** Stage-1 bench program, `-Xmx7g -XX:+UseParallelGC`, SIMPLE level, class histograms every 20–30 s via `jcmd GC.class_histogram`. Run 09:52:55–09:56:30 ET, load 1.45–2.5. Logs: `/tmp/claude-0/-home-user/1afe056b-56b2-5888-9bbe-8281a1634c53/scratchpad/precise/` [ran it].

| t (s) | live after full GC | `int[]` count / bytes | `Transition` | `IntHashSet` | `DependencyNode` | `BitSet`'s `long[]` |
|---|---|---|---|---|---|---|
| 60 | 1.10 GB (GC at 64 s) | 168,744 / 773 MB | 1.17 M | — | 210,864 | ~7 MB |
| 90 | — | 169,040 / 3.40 GB | 2.17 M | 65,525 | 218,322 | 22 MB |
| 150 | 5.26 GB (GC at 158 s) | 650,865 / 4.86 GB | 2.99 M | 524,772 | — | 62 MB |
| 180 | — | 824,571 / 5.31 GB | 3.11 M | 700,023 | 284,266 | 56 MB |

- **The OOM** ("GC overhead limit exceeded") was thrown at about 213 s, inside `org.teavm.hppc.IntHashSet.ensureCapacity ← IntHashSet.allocateBuffers` [ran it: build.log]. The only `ensureCapacity` call on an `IntHashSet` in the analyzer is `DependencyAnalyzer.schedulePropagation(Transition, DependencyType[])`, which pre-sizes a transition's `pendingTypes` to `max(50, types.length) + size` [read in source: dependency/DependencyAnalyzer.java:345-369].
- **Universe:** 8,748 distinct `DependencyType`s [ran it: histo-150/180].
- **Who owns the `int[]`s:** HPPC's `IntHashSet` stores its keys in an `int[]`, and the `IntHashSet` count tracks the `int[]` count. So the `int[]` mass is the transitions' pending-type sets [inference from the histograms plus the source; a heap dump would make it certain]. They are created at `DependencyAnalyzer.java:339` (`new IntHashSet(50)`) and `:362`.
- **Not the type sets themselves:** the per-node `TypeSet`s are BitSets after 3 types (`TypeSet.java:44-60`) and stayed under 65 MB [ran it].

**Mechanism** [read in source + inference]:

1. Propagation is a worklist of transitions (`pendingTransitions`, an `ArrayDeque`) [read in source: DependencyAnalyzer.java:92]. When the recursion depth passes 50, or the destination is not a domain origin, or it has already been propagated 20 times, a transition is queued with its own private copy of the pending types instead of being consumed [read in source: DependencyAnalyzer.java:331-341, 354-367].
2. Clojure moves almost everything through `Object`-typed parameters, fields and returns (`IFn.invoke(Object…)`, `ISeq.first()`, `RT.get`). So most nodes have no useful type filter, and most type sets grow towards the whole universe of about 8.7 K types [inference].
3. Millions of edges × near-universal pending sets × one private copy per queued edge exhausts memory. The worklist holds the *same* information many times over, once per edge, instead of once per source node.

**Upstream fix (2026-11-09).** Commit 00c0c9b "Reduce memory consumption by pending types in transitions during points-to analysis" replaces the `IntHashSet` with a `PendingTypes` class: a small `int[]`, then a `BitSet` [cited: github.com/konsoletyper/teavm/commit/00c0c9b6…]. Commit 7c35d97, the same day, stores only a class's ancestor set in `ClassHierarchy` instead of pairwise relations [cited: commit 7c35d97…]. This is the same culprit, reached independently by the maintainer one day earlier.

**My test of that idea on 0.14.1.** I wrote a `PendingTypes` shadow (small sorted `int[]` up to 16, then `BitSet`), patched `DependencyAnalyzer` and `Transition`, verified the shadow has the same member count as the jar's class, and re-ran under the same 7 GB cap. Run 09:58:52 ET, load 1.0–1.3. Files: `/tmp/claude-0/-home-user/1afe056b-56b2-5888-9bbe-8281a1634c53/scratchpad/pt/` [ran it].

| t (s) | live after full GC | dominant |
|---|---|---|
| 60 | ~1.2 GB | `long[]` 552 MB |
| 120 | 1.48 GB | `long[]` 904 MB (502 K BitSets) |
| 150–185 | 1.4–2.0 GB, then 0.84 GB | — |
| 240 | — | 6.36 M `Transition`s, 305 K nodes |
| ~265–300 | 5.5–5.6 GB (full-GC thrash) | `long[]` 4.89 GB in 2.08 M BitSets; 2.06 M `PendingTypes` |

It OOMed again at about 300 s, in `PendingTypes.add ← schedulePropagation ← DependencyNode.scheduleMultipleTypes` [ran it].

So a cheaper set representation delays the failure (≈210 s → ≈300 s, and it got through a first propagation wave at under 2 GB) but does not remove it. A second wave queues more than 2 M transitions, each holding a ~2.3 KB near-universal BitSet [ran it + inference]. Whether upstream HEAD (with 00c0c9b, 7c35d97 and the 2026-11-09 domain-merging fix) fits clojure.core in 11–12 GB is **unknown until** HEAD is built (Gradle) and run precise on the same program.

### 3.3 How precise analysis could be made to scale (proposals, [inference] unless cited)

1. **Saturation.**
   - The idea: once a node's type set exceeds a threshold, mark it "saturated = any subtype of its declared type" and stop propagating individual types through it. Consumers of a saturated node subscribe to the declared type's subtype node, which is what `FastDependencyAnalyzer.getSubtypeNode` already does.
   - Prior art: GraalVM Native Image ships exactly this. It reports analysis of applications with hundreds of thousands of methods in under two minutes, with most of points-to precision kept [cited: Wimmer, Stancu, Kozák, Würthinger, "Scaling Type-Based Points-to Analysis with Saturation", PLDI 2024, doi 10.1145/3656417].
   - Fit: TeaVM already has both halves (precise nodes and fast subtype nodes), so this is a hybrid of the two existing analyzers, not a rewrite.
   - Clojure: the `Object` plumbing saturates quickly, and the precision that remains is where it pays: `final` classes, locals after `instanceof`, constructors.
2. **Pull-based deltas instead of per-edge copies.** Each node keeps an append-only log of the type indices it has gained, and a transition keeps an integer cursor into its source's log. A queued transition then costs 4 bytes, not a set. This removes the duplication the histograms show; the source `TypeSet` already holds the information.
3. **Cycle/SCC collapse.** Merge strongly connected node groups into one set (the domain mechanism does a bounded version: 100 nodes, only when the destination is a subset). Online cycle detection (Hardekopf & Lin's lazy cycle detection / wave propagation is the standard reference; I did not fetch it) would collapse the `Object` plumbing.
4. **Filter by declared type on every node.** Fast analysis already keys on declared class. Precise nodes for `Object`-typed values have no filter by construction, so this helps only with 1.
5. **Context only where it pays.** A k=1 call-site context for small `static` helpers (clojure.lang.RT, Numbers) gives the precision that matters for inlining decisions. Never apply it globally: it multiplies node counts.
6. **Make it incremental for run-time classes (§5):** a points-to state that can accept a new class and propagate only the delta. Saturated nodes make this cheap, because a new subclass of a saturated declared type needs no propagation at all.

Memory budget target: unknown until 1 + 2 are implemented and measured on clojure.core. The Graal paper's numbers are for JVM workloads, not this one.

## 4. The Wasm GC backend

Files: `backend/wasm/` (43,773 lines including runtime and intrinsics [ran it: wc]).

### 4.1 Object layout and vtables

- **Objects** [read in source: backend/wasm/generate/classes/WasmGCClassGenerator.java; earlier spike report, TEAVM-SPIKE-REPORTS.md §(a)4]:
  - A Java object is a wasm `struct`: field 0 = vtable ref, field 1 = monitor/identity-hash slot, then instance fields.
  - A subclass is a wasm struct subtype.
  - Arrays are a struct `{vt, monitor, data: (array T)}`; `UnwrapArray` is the `struct.get` of `data`.
- **Vtables** are one GC struct type per class, `VT<C>`: field 0 = ClassInfo ref, then one typed funcref per virtual slot. They are filled at start by the module initializer (`fillVirtualTableMethods`) [read in source: WasmGCClassGenerator.java:600-616, 730-756].
- **Slots exist only for methods seen at some virtual call site** (`methodsAtCallSites`) [read in source: backend/wasm/vtable/WasmGCVirtualTableBuilder.java:41, 287-293]. A method that is never called virtually anywhere in the closed world has no slot.

### 4.2 Interface dispatch: no itables

`WasmGCVirtualTableBuilder.build()` runs `initTables → buildLCA → initInterfaceTables → fillInterfaceImplementors → mergeTrivialInterfaces → liftInterfaces → buildInterfacesHierarchy → groupMethodsFromCallSites → moveClassesToMergedTables → fillTables` [read in source: WasmGCVirtualTableBuilder.java:49-61]:

1. **Common implementor.** For each interface, find the lowest common ancestor class of all its implementors (`commonImplementor`, an LCA tree over the class tree) [read in source: :84-143].
2. **Merge marker interfaces.** Empty marker interfaces are merged into that class [read in source: :145-155].
3. **Insert into the vtable chain.** Interfaces are inserted into the single-inheritance vtable-struct chain at the common implementor. Several interfaces at the same depth are merged into one table [read in source: :157-285].

**Consequences:**

- An interface call is lowered exactly like a class virtual call [read in source: backend/wasm/generate/methods/WasmGCVirtualCallGenerator.java `generate`]:

  ```
  (call_ref $sig
    receiver(cast to closest non-interface ancestor struct if needed)
    args…
    (struct.get $VT<I> slot
      (ref.cast (ref $VT<I>) (struct.get $Object 0 receiver))))
  ```

  That is one load, one cast, one load and an indirect call: constant time and fast [inference].
- **The layout is a whole-program fact.** Where an interface's slots sit depends on every class that implements it. Clojure's `IFn` is implemented by `AFn` and by unrelated classes, so its slots are lifted high in the chain: `VT<AFn>` has 73 fields, shared by AFunction and RestFn [read in TEAVM-E1-E2.md §5].
- A class added later that implements a new combination of interfaces (`deftype`, `reify`, `proxy`) may need slots at positions that do not exist [read in TEAVM-SPIKE-REPORTS.md §(b); inference].

### 4.3 instanceof and checkcast

- **Class targets and all arrays** use native `ref.test` / `ref.cast` (`canCastNatively`: arrays → true; non-interface class → true) [read in source: backend/wasm/generate/methods/WasmGCGenerationVisitor.java:547-560, 649-659]. In 0.14.1 *all* array types cast natively. The earlier spike's reading of HEAD says reference arrays other than `Object[]` go through a function there [read in TEAVM-E1-E2.md §E2.2]; that is a version difference, not checked further.
- **Interface targets** call `<I>@isSupertypes(classInfo)`, which tests the ClassInfo's integer tag against hard-coded ranges [read in source: WasmGCGenerationVisitor.java:530-545, 606-641].
- **Tags** come from `TagRegistry`: DFS pre-order numbering of the class tree, a range per class, and for an interface the sorted list of its topmost implementors' ranges [read in source: model/classes/TagRegistry.java:24-125]. The tag is written into ClassInfo at start (`fillRegularClass(..., tag, flags)`) [read in source: WasmGCClassGenerator.java:541-549].
- **Counts in the Stage-1 bench module** [ran it: `wasm-tools print`]:

  | Construct | Count |
  |---|---|
  | `call_ref` | 17,779 |
  | `ref.test` | 553 |
  | `call …@isSupertypes` | 356 |
  | `ref.cast` | 81,113 |
  | functions | 85,396 |

  `ref.cast` is everywhere: one per vtable access plus checked casts.

### 4.4 Rec groups and type identity

- **Nominal grouping.** Struct types that are structurally identical are forced into a shared rec group so that they stay distinct types ("nominal" structures, `WasmStructure.setNominal`, `WasmTypeGraphBuilder.addNominalStructures/mergeNominalStructures`) [read in source: backend/wasm/model/WasmTypeGraphBuilder.java:36-59; model/WasmStructure.java:28-66]. Other groups are SCCs of the type graph.
- **Measured** [read in TEAVM-E1-E2.md §A]: 4,529 types in 4,129 rec groups; the largest group has 122 members; Object's group has 37. Group layout depends on the whole program, so it is not stable across builds.

### 4.5 Exceptions

- **One wasm tag** for all Java throwables, `(tag (param (ref null $java.lang.Throwable)))`, exported as `teavm.javaException` [ran it: bench module; read in source: generate/WasmGCDeclarationsGenerator.java:217].
- **0.14.1 emits legacy EH** (`try` 0x06 / `catch` 0x07) [read in source: backend/wasm/render/WasmBinaryRenderingVisitor.java:1138-1148]; the bench module has 496 `try` blocks [ran it]. TeaVM 0.15.0 (2026-06-14) switched to `try_table` [cited: github.com/konsoletyper/teavm/releases].
- **Catch filtering** by type is done in the catch body with type tests (`checkExceptionType`) [read in source: WasmGCGenerationVisitor.java:680ff].
- **Stack traces** come from JS (`teavm.takeStackTrace`, `decorateException` imports) [ran it: bench imports].

### 4.6 Strings

- **The String constant pool** is one global per literal, filled at start from a data segment by `initStrings`/`initNextString` [read in source: backend/wasm/generate/strings/WasmGCStringPool.java].
- **With JS string builtins:** the bench module imports 7 functions from `wasm:js-string` (`fromCharCodeArray`, `intoCharCodeArray`, `concat`, `substring`, `length`, `charCodeAt`, `fromCharCode`), plus `teavm.createStringWeakRef`/`stringDeref` for interning [ran it]. So strings cross to the JS engine for some operations; a wasmtime host would need a replacement [inference].

### 4.7 Class initialization

- **DYNAMIC classes** get a nullable funcref global `<C>@initializer`, initialized to `<clinit>` [read in source: WasmGCClassGenerator.java:531-539, 620-629]:
  - every `InitClass` site lowers to `call_ref (global.get <C>@initializer)` [read in source: WasmGCGenerationVisitor.java:661-676];
  - `<clinit>` first overwrites the global with a dummy no-op [read in source: backend/wasm/generate/methods/WasmGCMethodGenerator.java:569-585].

  So each check costs a global load plus an indirect call, every time [inference].
- **STATIC classes** (ADVANCED+) run in a precomputed order at start [read in source: vm/TeaVM.java:564-612].

### 4.8 Other module facts (Stage-1 bench, [ran it])

- **51 imports:** `teavmJso` 26, `wasm:js-string` 7, `teavm` 6, `teavmMemory` 3, `teavmMath` 3, `teavmConsole` 2, `teavmDate` 2, `teavmAsync` 1, and `env.memory` (a linear memory, 40 pages initial). The `org.teavm.runtime.heap.Heap` imports (`heapOffset`, `maxSize`, `notifyHeapResized`) indicate that linear memory backs a native heap used alongside the GC heap [inference: by the import names; not traced].
- **No tables:** dispatch is purely `call_ref`.
- **Coroutines:** TeaVM's async support is a CPS-style coroutine transformation (`backend/wasm/transformation/CoroutineTransformation.java`). Stage 1 desynchronized it [read in TEAVM-STAGE1.md]. Upstream disabled asyncs by default on 2026-11-07 (commit 3d8ed09) [cited], so our desync patch is now upstream's default direction.

## 5. Closed-world assumptions that block run-time classes

| Assumption | Where | Effect on a class defined at run time | Provenance |
|---|---|---|---|
| Reachability/DCE: only reachable members emitted; no off switch | `vm/TeaVM.java:618-655` (`link`), `dependency/Linker.java` | The base lacks methods/fields a later class would call; the base must pin "everything callable" | [read in source; TEAVM-SPIKE-REPORTS.md §(b)] |
| Vtable slots only for methods at existing call sites | `WasmGCVirtualTableBuilder.java:41,287` | A new class's override of a method never called virtually in the base has no slot; a new virtual call to an unslotted method cannot dispatch | [read in source] |
| Interface slots placed by whole-program LCA/merging | `WasmGCVirtualTableBuilder.java:84-285` | A new class implementing a new interface combination has no valid vtable struct | [read in source] |
| Tag ranges hard-coded as constants in `@isSupertypes` | `model/classes/TagRegistry.java`; `WasmGCSupertypeFunctionGenerator` | A new class is invisible to interface `instanceof` and reflective `isInstance`, unless it aliases its parent's tag (works for plain fns, measured) | [read in TEAVM-E1-E2.md §E2.4] |
| Devirtualization/inlining (ADVANCED+) bake monomorphism | `Devirtualization.java:96-125`; `Inlining.java` | A later subclass is never called at a devirtualized site; E2 measured `callF` folded to the constant 10 | [read in TEAVM-E1-E2.md §E2.4] |
| Static vs dynamic class-init classification | `ClassInitializerAnalysis` | A STATIC class's `InitClass` checks are deleted everywhere; a later class that relies on lazy init of a base class is fine (the base already initialized it), but a late class's own statics need the dynamic path | [read in source + inference] |
| Rec-group layout is a whole-program fact | `WasmTypeGraphBuilder.java:36-59` | A late module must reproduce the base's groups byte for byte; nothing in TeaVM exports them | [read in TEAVM-E1-E2.md §A] |
| Module emits a whole program (own classlib copy, own string pool) | `vm/TeaVM.build`; bootstrap compiler | Per-class compile costs about 0.67 s median regardless of class size | [read in TEAVM-E1-E2.md §B] |
| Maintainer policy | issue #926 | "No, it's not possible, and I hope will never been"; also "it's not possible to assign type ids in TeaVM, and it does not make sense" | [cited: github.com/konsoletyper/teavm/issues/926, 2024-06-06 and 06-10] |

What would make the Wasm GC backend open-world [inference, building on the measured facts above]:

1. **Freeze the base's slot map and add spare slots.**
   - Emit a slot for every virtual method of every pinned class (`addVirtualMethods(m -> true)` already forces this [read in source: vm/TeaVM.java:206]).
   - Reserve itable-style interface dispatch for interfaces whose implementor set is open (all Clojure protocol/interface types).
   - Options:
     - per-class itable arrays searched by interface id (HotSpot style);
     - a hashed `(interface id, method)` → funcref table per class;
     - the C backend's per-class method-id hash (§6).
   - Keep the folded vtable path for interfaces the compiler can prove closed (JDK-internal ones).
2. **Replace tag ranges for open types** by a per-class supertype display / interface bitset in ClassInfo (class: `ref.test` already works; interface: test the interface id in the class's interface set). This costs a few loads instead of two compares [inference]; whether it matters is unknown until the bench is rerun with it.
3. **Export the base's type section and imports contract** (ClassInfo, VT structs, the exception tag, the string pool accessors, class-init pointers) so a late module can be generated against it. E2 showed the mechanism works by hand [read in TEAVM-E1-E2.md §E2.3].
4. **A one-class compile mode** that skips whole-program analysis and emits only the new class against the frozen base's analysis state (requires §3.3 item 6).

## 6. The C backend's incremental mode as a template

When `CTarget.setIncremental(true)` [read in source: backend/c/CTarget.java:189-210, 383-394, 446-457]:

- **No vtables, no tags.** It builds no `VirtualTableProvider` and no `TagRegistry` (`!incremental ? … : null`).
- **Virtual calls by method id.** Every virtual call becomes `TEAVM_VC_METHOD(receiver, methodId, ret, params)`, which calls `teavm_vc_lookupMethod((TeaVM_DynamicClass*) CLASS_OF(obj), id)`. Each class carries a growable hash of `{method*, id}` entries, with `teavm_vc_registerMethod` / `teavm_vc_copyMethods` to inherit from the parent [read in source: backend/c/virtcall.h:1-40; backend/c/generate/CodeGenerationVisitor.java:661-690]. Method ids come from a global name → id registry (`teavm_vc_getMethodId(name)`).
- **instanceof by walking.** The supertype test walks `cls == C`, then the superclass recursively, then `superinterfaces[]` recursively (`generateIncrementalSuperclassFunction`) [read in source: backend/c/generate/ClassGenerator.java:1395-1443].
- **One file per class.** Each class is written to its own `.c/.h`, and the string pool is reset per class [read in source: CTarget.java:550-575]. `IncrementalDirectoryBuildTarget` rewrites only changed files, and the disk caches (`cache/DiskCachedClassReaderSource`, `DiskProgramCache`) skip re-parsing and re-optimizing unchanged classes by timestamp [read in source: vm/IncrementalDirectoryBuildTarget.java; cache/DiskCachedClassReaderSource.java:61-67].

What this template gives us and what it does not [inference]:

- **It gives** the open-world dispatch and type-test designs. They are already in TeaVM's code base and author style, so a Wasm GC port of them (a `struct` per class holding a method-id → funcref hash or array; interface lists in ClassInfo) is a well-scoped change to `WasmGCVirtualCallGenerator`, `WasmGCClassGenerator` and `WasmGCGenerationVisitor`.
- **It does not give** separate *analysis*. Incremental C still runs the whole dependency analysis every build and still forces SIMPLE. It is incremental emission plus caching, not separate compilation. The run-time class problem needs the analysis to be resumable (§3.3 item 6).
- **It costs** a hashed lookup on every virtual call. That is the slow path a profile-guided tier must avoid on hot sites; the design should be "folded vtable / guarded direct call on the fast path, hash on the open path".

## 7. Project health and the cost of a long-lived fork

| Fact | Provenance |
|---|---|
| License Apache-2.0; README: does not rely on OpenJDK or (L)GPL code | [cited: github.com/konsoletyper/teavm] |
| 3.1 K stars, 358 forks, 4,013 commits on master, 182 open issues, 19 open PRs (as fetched 2026-11-10) | [cited: github.com/konsoletyper/teavm] |
| Releases: 0.10.0 2024-04-30 … 0.11.0 2024-12-14 (Wasm GC backend introduced, experimental) · 0.12.0 2025-05-04 · 0.13.0 2025-11-03 (coroutines) · 0.13.1 2026-02-21 · 0.14.0 2026-05-02 (old Wasm and WASI backends removed) · 0.14.1 2026-05-25 · 0.15.0 2026-06-14 (`try_table`, flat instruction encoding) · 0.16.0 2026-10-02 | [cited: repo1.maven.org/maven2/org/teavm/teavm-core/ and github.com/konsoletyper/teavm/releases] |
| HEAD is 0.17.0-SNAPSHOT at bbc601c (2026-11-09) | [read in TEAVM-SPIKE-REPORTS.md] |
| Commit activity 2026-11-04 → 11-10: about 35 commits; all but a handful by konsoletyper (Alexey Andreev), a few by abanchev, Allsimon, one co-authored "ethanresnick and claude" | [cited: github.com/konsoletyper/teavm/commits/master] |
| Those commits touch exactly the code we would own: points-to memory (00c0c9b), ClassHierarchy (7c35d97), domain merging fix, lazy-pipeline performance (c6a6cea), checked division instructions, SSA debug names, e-SSA passes "in one shot", DominatorWalker, asyncs off by default (3d8ed09), RepeatedFieldReadElimination cache-invalidation fix | [cited: same page] |
| Maintainer stance on multi-module / dynamic linking: no, and on fixed type ids: no; asks for donations | [cited: issue #926] |
| README: embedding APIs "still unstable and may change between versions" | [cited: github.com/konsoletyper/teavm] |

How hard a long-lived fork is [inference from the above]:

- **Bus factor is one.** Upstream is effectively one expert author working fast on the middle of the compiler.
- **Upstream will not take our direction.** It is a closed-world AOT compiler for the browser, and the maintainer has rejected open-world linking and stable type ids. Our core changes (open-world dispatch, resumable analysis, a speculative tier) will never be upstreamed.
- **Rebasing over the areas we rewrite costs more than the rewrite.** Upstream touches `dependency/`, `model/optimization/` and `backend/wasm/` weekly. The workable model is a hard fork at a chosen release, with periodic *cherry-picks* of upstream bug fixes in files we have not replaced (classlib, parser, Wasm binary writer), never full rebases.
- **The current shadow approach does not scale beyond a handful of files.** Stage 1 compiles 7 modified TeaVM classes ahead of the jar [read in TEAVM-STAGE1.md], and this report's experiment added 2 more. A real fork should be a source tree built with its own Gradle/Maven build.
- **Upgrade decision.** 0.14.1 is two releases behind: 0.15.0 has `try_table`, which current engines prefer, and 0.16.0 has invalid-module fixes [cited: releases]. Whether to fork at 0.16.0 or HEAD is a measurable question: build both, rerun the Stage-1 bench and the precise analysis. Unknown until then.

## 8. Verdict per component

| Component | Verdict | Reasons |
|---|---|---|
| **Front end / bytecode parser** (`parsing/`, ASM relocated; 4,103 lines) | **Keep** | Correct on all of clojure.core plus spec (Stage 1 runs it). It produces SSA with irreducible-graph splitting. Nothing about it is closed-world. It also accepts in-memory class bytes, which run-time `defineClass` needs [read in TEAVM-SPIKE-REPORTS.md §(e)] |
| **IR** (`model/`; 33,364 lines including passes) | **Keep and extend** | SSA, phis, e-SSA, dominators, loops, interpreter, serialization. Add: per-value type lattice; frame states / deopt points on instructions that can fail a speculation; guard instructions; explicit effect ordering for loads/stores so GVN and LICM can move loads; profile annotations. None of these needs a different IR family [inference] |
| **Dependency / points-to analysis** (`dependency/`; 6,665 lines) | **Replace the solver, keep the interfaces** | Precise OOMs on clojure.core because of worklist duplication. A cheaper pending-set representation (our shadow) only delayed the OOM: 2.08 M queued sets at 300 s. Fast gives RTA precision only: 2 of 17,977 casts eliminated. Build a saturating, delta-propagating, *resumable* solver behind the same `DependencyInfo` / `DependencyAgent` API, so plugins (our NsTable plugin, JSO, reflection) keep working [ran it + read in source + inference] |
| **Optimizer** (`model/optimization/`, `model/analysis/`) | **Keep the passes as the baseline tier; build a new top tier** | The existing passes are sound utilities (GVN, LICM, null checks, scalar replacement, field-read elimination) and should run in every tier. The top tier the operator asks for needs things TeaVM has no concept of: type feedback, polymorphic inline caches, guarded inlining by observed receivers, deopt, and interprocedural escape analysis. These are new code, not a tuning of `DefaultInliningStrategy`. Its ADVANCED once-used-only rule and monomorphic-only devirtualization explain why ADVANCED ≈ SIMPLE on Clojure [ran it + inference] |
| **Decompiler to AST** (`ast/`; 7,478 lines) | **Keep for the baseline; reconsider for the top tier** | It is how structured wasm control flow is recovered. A speculative tier with deopt exits needs control over block structure (exit blocks per guard), which may be easier to emit from the CFG directly with a Relooper/stackifier-style pass [inference] |
| **Wasm GC backend, low layers** (`backend/wasm/model`, `render`, `binary`, `WasmTypeGraphBuilder`, `generate/strings`, intrinsics) | **Keep** | A working Wasm GC module model and binary writer, rec-group construction, DWARF/debug info. Cherry-pick 0.15's `try_table` [cited] |
| **Wasm GC backend, dispatch and type tests** (`vtable/`, `TagRegistry`, `WasmGCSupertypeFunctionGenerator`, `WasmGCVirtualCallGenerator`, class-init pointers) | **Replace** | Every piece is a closed-world fact (§5). Redesign: frozen and exported base layout; itables or a hashed method-id table for open interfaces (the C incremental design, §6); per-class interface sets for open `instanceof`; keep the folded vtable as the fast path where the hierarchy is provably closed |
| **Classlib** (`teavm-classlib`, 1,053 files / 175,503 lines of source) | **Keep, grow by our stubs** | Apache-2.0 reimplementation of the JDK subset. Stage 1 needed 41 extra stub classes and 3 shadow fixes [read in TEAVM-STAGE1.md]. Threading/locks there are single-threaded by design; cohost/Eve provide threads, so our stubs stay "would block forever" style |
| **Runtime glue** (`wasm-gc-runtime.js`, JSO, `teavm*` imports) | **Keep for Node; plan a host-neutral import surface** | The module needs 51 JS imports today, including `wasm:js-string` [ran it]. That is fine for Node per the operator ("Node is fine"). The Eve data backend binding will go through these imports (Stage 1's next half) |
| **Coroutine/async transform** | **Drop** (already desynced; upstream now defaults off) | Threads come from cohost/Eve [read in TEAVM-STAGE1.md; cited 3d8ed09] |
| **Caches / incremental build** (`cache/`, 5,213 lines) | **Keep as the pre-compile cache** | `ProgramIO`/`ClassIO` serialization and stale-by-timestamp logic are the start of the operator's "pre-compile / pre-cache step" for fast start-up [read in source + inference] |

## 9. Open items this report could not settle (each with the measurement that would)

1. **Does upstream HEAD's precise analysis fit clojure.core, and in how much memory?** Build TeaVM HEAD with Gradle and run `spike.Build bench … false 1` with histograms, as in §3.2.
2. **Where does TeaVM's time go on the bench?** Run Node `--cpu-prof` on `node run-gc.js classes.wasm` and attribute time to `call_ref` dispatch, `ref.cast`, allocation, class-init `call_ref`, and `wasm:js-string` crossings. This settles how much a speculative tier could recover versus cheaper fixes (e.g. STATIC class init everywhere it is legal).
3. **What do open-world dispatch and type tests cost?** Prototype a hashed method-id `call_ref` and an interface-set `instanceof` in a small module and time them against folded vtables under V8.
4. **Is ADVANCED's vtable-slot-dropping defect fixed at HEAD?** Rerun the E2 program on a HEAD build.

## Sources

Local source and artifacts
- TeaVM 0.14.1 sources: `/home/user/w/teavm-spike/smoke/srcjar/core/org/teavm/` (files cited inline).
- Stage-1 bench module: `/home/user/w/tvm-fresh/out/classes.wasm` (11,828,259 B), built 2026-11-10 by `multi-bodied/teavm/build.sh`; work dir `/home/user/w/tvm-fresh/work`.
- Measurement logs (this report):
  - `/tmp/claude-0/-home-user/1afe056b-56b2-5888-9bbe-8281a1634c53/scratchpad/precise/` — stock precise run, histograms, gc.log, OOM trace;
  - `/tmp/claude-0/-home-user/1afe056b-56b2-5888-9bbe-8281a1634c53/scratchpad/pt/` — `PendingTypes` shadow source, `run1/` histograms and OOM trace;
  - `/tmp/claude-0/-home-user/1afe056b-56b2-5888-9bbe-8281a1634c53/scratchpad/devirt/build.log` — devirtualization log.
- Team docs: `docs/clojure-runtime/multi-bodied/TEAVM-STAGE1.md`, `TEAVM-E1-E2.md`, `TEAVM-SPIKE-REPORTS.md`, `TEAVM-PLAN.md`.

Web
- TeaVM repository: https://github.com/konsoletyper/teavm
- Commit history (2026-11-04 → 11-10): https://github.com/konsoletyper/teavm/commits/master
- Commit 00c0c9b, pending types: https://github.com/konsoletyper/teavm/commit/00c0c9b6d8d8ddc230d97d396cc0b4a2367b6464
- Commit 7c35d97, ClassHierarchy ancestors: https://github.com/konsoletyper/teavm/commit/7c35d97ecfd2006a329132b93545db566f2f0765
- Commit c6a6cea, lazy pipeline performance: https://github.com/konsoletyper/teavm/commit/c6a6cea070c85342adcfe4cce8d5be012e689f9d
- Commit 3d8ed09, asyncs off by default: https://github.com/konsoletyper/teavm/commit/3d8ed09744f90355eb4abcc27085dc28c435ab1a
- Releases: https://github.com/konsoletyper/teavm/releases
- Maven Central release dates: https://repo1.maven.org/maven2/org/teavm/teavm-core/
- Issue #926, dynamic linking: https://github.com/konsoletyper/teavm/issues/926
- Wimmer, Stancu, Kozák, Würthinger, "Scaling Type-Based Points-to Analysis with Saturation", PLDI 2024, PACMPL 8, 990–1013, doi 10.1145/3656417: https://www.fit.vut.cz/research/publication/13203

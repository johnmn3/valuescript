# 04 — Modern JVM features: which ones our VM implements, and how on Wasm

Research report, 2026-11-10 (written 10:15–11:00 AM ET). Worktree `/home/user/mb931`, branch
`lane-m/cohost-on-eve-0931`. Box load average 0.8–1.0 during the measurements below.

## Summary

The JDK features we need are mostly *mechanisms*, not *APIs*. I measured what Clojure 1.12.0 actually emits: in
3,669 class files, the AOT-compiled `clojure.core` has **zero** `invokedynamic` sites. The jar's only 9 `indy` sites
are javac lambdas inside the compiler and `Reflector`. Clojure emits `invokedynamic` + `LambdaMetafactory` at
user-compile time in exactly one place: functional-interface (FI) adaptation (`Compiler$FISupport.emitInvokeDynamicAdapter`).
TeaVM already rewrites that bootstrap at build time [ran it; read in source]. Clojure has no records, sealed types,
pattern switches, `condy`, hidden classes, Vector API or FFM. Its bytecode is class-file version 52 (Java 8) [ran it].

So the JDK features that pay off are the ones that are runtime *techniques*. In priority order:

1. **Leyden's AOT cache** (JEPs 483/514/515/516/544): a training run, an archived post-init heap, and cached profiles. It is the closest
   existing design to our pre-compile/pre-cache model. It directly addresses the measured ~230 ms namespace init and
   the measured inability to prove call sites monomorphic.
2. **The invokedynamic *idea***: mutable call sites, SwitchPoint and lazy/stable constants. It applies to Clojure's own
   call-site caches (1,032 `IFn.invoke` interface sites, 494 `Var.getRawRoot` sites, 244 keyword-lookup thunks, 16
   protocol caches counted in the jar) [ran it].
3. **Loom's continuation model** maps onto JSPI now and WasmFX stack switching later, scheduled by cohost. JSPI runs
   **unflagged on the Node 24.22.1 on this box**; on Node 22 it exists only as the old flagged `Suspender` API [ran it].
4. **Valhalla's value objects** go into our compiler as box elimination and scalar replacement, not as a class-file
   feature. The equivalent for Eve-backed data is in-place views.
5. **Panama's MemorySegment model, without its Arenas**, gives direct in-wasm loads and atomics on Eve's shared
   linear memory through multi-memory. Arenas are forbidden by the Eve memory law.

Compact headers, JFR-style sampling, the Vector API→SIMD path and the Amber language features are lower priority. The
JDK's GC work (generational ZGC, Shenandoah, adaptive heap sizing) does not apply: the engine owns the Wasm GC heap
and Eve owns its RCU retire walk.

---

## 0. Method and provenance

- **Clojure:** `/root/.m2/repository/org/clojure/clojure/1.12.0/clojure-1.12.0.jar`, unpacked to the scratchpad, then
  disassembled with one `javap -c -p` over every `clojure/core$*.class` and `clojure/lang/*.class` (260,477 lines,
  run in the background). I also grepped the constant pools for referenced classes [ran it]. No Clojure source jar is
  in `.m2` (only the binary jar) [ran it: `ls`], so all Clojure claims come from bytecode.
- **TeaVM 0.14.1:** read in source at `/home/user/w/teavm-spike/smoke/srcjar/{core,classlib}`.
- **Our fork:** `multi-bodied/teavm/{fix,stubs,plugin}`, plus `docs/clojure-runtime/multi-bodied/TEAVM-STAGE1.md` and
  `TOPOLOGY.md`.
- **JDK:** JEP pages fetched with curl from openjdk.org on 2026-11-10 (WebFetch got 403, curl got 200), and the release
  pages for JDK 25, 26, 27 and 28.
- **Wasm:** the WebAssembly proposals tracker, the Wasm 3.0 announcement, the explainers, and local probes on Node
  22.23.4 (V8 12.4.254.21) and Node 24.22.1 (V8 13.6.233.17), both installed here [ran it].
- **Sibling reports:** `02-sota-jit.md` (JIT techniques) and `03-wasm-platform.md` (Wasm features and engine
  matrix). This report cross-references them instead of repeating them.

### 0.1 Release landscape as of today (2026-11-10) [cited: openjdk.org/projects/jdk/{25,26,27,28}]

| Release | GA | JEPs relevant here |
|---|---|---|
| JDK 24 | (delivered) | 483 AOT class loading & linking; 491 synchronize virtual threads without pinning; 450 compact headers (experimental); 484 Class-File API |
| JDK 25 (LTS) | 2025-09-16 | 502 Stable Values (preview); 505 Structured Concurrency (5th preview); **506 Scoped Values (final)**; 507 primitive patterns (3rd preview); 508 Vector API (10th incubator); 509/518/520 JFR; **514 AOT ergonomics**; **515 AOT method profiling**; **519 compact headers (product)** |
| JDK 26 | 2026-03-17 | 500 Prepare to make final mean final; **516 AOT object caching with any GC**; 525 SC (6th preview); 526 Lazy Constants (2nd preview); 529 Vector (11th incubator); 530 primitive patterns (4th preview) |
| JDK 27 | 2026-09-15 | 531 Lazy Constants (3rd preview); 533 SC (7th preview); **534 compact headers by default**; 537 Vector (12th incubator) |
| JDK 28 (in development) | page does not give it yet | **401 Value Objects (Preview)**; **539 Strict Field Initialization in the JVM (Preview)**; **543 Structured Concurrency (final)**; **544 Ahead-of-Time Code Compilation**; 545 faster startup/warmup with ZGC |

JEP 401's own page reads "Status Integrated, Release 28", and JEP 543 reads "Integrated, Release 28"
[cited: openjdk.org/jeps/401, /543]. Treat both as *integrated in mainline, not shipped GA*.

---

## 1. What Clojure 1.12.0 actually emits and uses (measured)

| Fact | Evidence |
|---|---|
| Class-file major version 52 (Java 8) for both runtime and AOT `core` classes; manifest `Build-Jdk-Spec: 1.8` | [ran it: `javap -v clojure/lang/RT.class`, `core$map.class`] |
| 3,669 class files in the jar | [ran it] |
| Classes carrying a `BootstrapMethods` attribute: 6. Four are Clojure's shaded ASM (`clojure/asm/*`, which only *mentions* the string). The other two are `clojure/lang/Reflector` and `Compiler$QualifiedMethodExpr` | [ran it: grep over class files] |
| Total `invokedynamic` instructions across all `core$*` and `clojure/lang/*` classes: **9**. There are 3 in `Reflector` and 6 in `Compiler$QualifiedMethodExpr`. All 9 are javac lambdas (`Predicate`, `Function`, `InvocationHandler`) over `LambdaMetafactory.metafactory`, used *inside the compiler*. None is in AOT `clojure.core` | [ran it: javap; `Reflector` lines 1070, 1072, 3233 of its `-v` output] |
| The only emitter of `invokedynamic` into user code is `Compiler$FISupport.emitInvokeDynamicAdapter`. It builds a `LambdaMetafactory.metafactory` handle (`LMF_HANDLE`) whose implementation is a static `clojure/lang/FnInvokers.invokeXX(IFn, …)`. The emitted shape is `x instanceof FI ? checkcast FI : indy-adapt(x)` | [ran it: `javap -c -p 'Compiler$FISupport'`, offsets 147–215 of `maybeEmitFIAdapter`] |
| FI adaptation is skipped for `Callable`, `Runnable`, `Comparator` (the set `AFN_FIS`), because `AFn` already implements them | [ran it: `<clinit>` ldc of those three classes into `AFN_FIS`] |
| `FnInvokers` has 100 static invoker methods (one per primitive-signature encoding) | [ran it: `javap -p` count] |
| Method values, qualified methods (`Class/.m`, `Class/new`) and `:param-tags` are resolved at compile time by `QualifiedMethodExpr` with reflection. Its indy sites are javac lambdas in the compiler, not emitted code | [ran it] plus [cited: clojure.org 1.12.0 release notes §2.4–2.6] |
| `lazy-seq` and `delay` switched from `synchronized` to `java.util.concurrent.locks.ReentrantLock` "so they don't pin virtual threads". There are exactly 2 `new ReentrantLock` sites (LazySeq, Delay) | [ran it: javap grep] plus [cited: 1.12.0 notes §1.2] |
| Remaining `synchronized` methods: Var (`bindRoot`, `swapRoot`, `unbindRoot`, `commuteRoot`), ARef (`addWatch`, `removeWatch`), `meta`/`alterMeta`/`resetMeta`, `DynamicClassLoader.loadClass`, and others. `monitorenter` blocks appear in 5 classes: `Compiler`, `EnumerationSeq`, `IteratorSeq`, `LockingTransaction`, `core$serialized_require` | [ran it: javap grep for `synchronized` and `monitorenter`] |
| `ThreadLocal` is referenced by `Var` (dynamic binding frames), `RT`, `Agent`, `LockingTransaction`. `Executor*` only by `Agent`. In core fns, `future-call`, `send`, `send-off`, `send-via` and the `set-agent-send-*-executor!` fns reference executors or `Thread` | [ran it: constant-pool grep] |
| Clojure's own call-site machinery, counted over `core$*` + `clojure/lang/*`: 1,032 `invokeinterface IFn.invoke` sites; 494 `Var.getRawRoot` plus 158 `Var.get` sites (Vars not direct-linked: dynamic, or `^:redef`); 8,846 direct `invokestatic …invokeStatic` sites (direct linking); 244 `ILookupThunk.get` sites (keyword-lookup inline caches); 16 `__cached_class__` protocol call-site caches; 6,507 `checkcast`; 700 `instanceof`; 214 `Long.valueOf` plus 75 `Numbers.num` boxing sites; 3,141 `invokestatic RT.*` | [ran it: grep counts over the javap dump] |

**Reading [inference]:** Clojure already ships a hand-rolled, pre-indy dynamic-dispatch system: keyword-lookup thunks,
protocol caches, Var-root indirection, and `instanceof` ladders in `RT`. The JVM features that help Clojure are
therefore the ones HotSpot uses to optimize *that* system (inline caching, speculation on Var roots, class-hierarchy
analysis, box elimination), not new bytecode features. A Clojure 1.12 program needs `invokedynamic` support only for
FI adaptation, plus whatever JDK classlib code TeaVM compiles.

---

## 2. Feature-by-feature

Each section says what the feature is, what Clojure and our stack gain, how it maps onto Wasm GC plus cohost/Eve, and
what it depends on.

### 2.1 Project Loom — virtual threads, continuations, structured concurrency, scoped values

**What it is.**
- Virtual threads are final in JDK 21 (JEP 444) [cited].
- JDK 24 removed pinning on `synchronized` (JEP 491: "arranging for virtual threads that block in such constructs to
  release their underlying platform threads") [cited: openjdk.org/jeps/491].
- Scoped values are final in JDK 25 (JEP 506) [cited].
- Structured concurrency is integrated as final for JDK 28 (JEP 543) [cited].
- The engine underneath is `jdk.internal.vm.Continuation`, a one-shot delimited continuation with yield and run
  [inference from general knowledge of the Loom design; not read in source here].

**What our stack has today.** A TeaVM body has one thread. Stage 1 turned TeaVM's coroutine transform off. A
contended monitor or a `wait` now throws "would block forever", `sleep` is a timed wait, and thread switching is a no-op
[read in source: TEAVM-STAGE1.md:86–96]. The coroutine transform had touched 11,500 of 92,000 functions and grown the
module from 13.0 to 18.2 MB [read in source: TEAVM-STAGE1.md:88–92]. TOPOLOGY's D-T1 rule is that in the one-thread
binding every wait must yield to the pump [read in source: TOPOLOGY.md:45–78]. The operator rule is that threads come
from cohost and Eve.

**What Clojure gains.**
- Blocking Clojure code (`deref` of a future or promise, `locking`, `LazySeq`/`Delay` lock contention, agent
  `await`, `Thread/sleep`) can *park* instead of throwing or deadlocking. That is what D-T1 requires.
- `future`/`pmap`/agents become cheap tasks on a cohost scheduler.
- Binding conveyance (`binding-conveyor-fn`) gets a well-defined carrier.

**Wasm mapping, three options:**

| Option | Status | Fit |
|---|---|---|
| **JSPI** (`WebAssembly.Suspending` / `WebAssembly.promising`) | Phase 5 [cited: github.com/WebAssembly/proposals]. **Works unflagged on Node 24.22.1 / V8 13.6:** my 3-line probe (`run` calls an async import that awaits a 10 ms timer and returns 41; `run` returns 42) printed `jspi result: 42` with and without `--experimental-wasm-jspi` [ran it]. On Node 22.23.4 / V8 12.4, `WebAssembly.Suspending` does not exist even with the flag; only the older `WebAssembly.Suspender` API is present [ran it] | Suspends the whole wasm stack back to the promising export when an import returns a Promise. One virtual thread is one promising entry; the scheduler is JS microtasks. It covers "block → yield to the pump" (D-T1) **today**, at the cost of a JS round trip per switch. Wasm cannot switch directly between two wasm stacks |
| **Stack switching (WasmFX):** `cont.new`, `cont.bind`, `resume`, `suspend`, `switch`, `resume_throw` | Phase 3 [cited: proposals tracker]. Behind `--experimental-wasm-stack-switching` on both Node 22 and 24 (the flag exists) [ran it: `--v8-options`]. Continuations are one-shot; reuse traps [cited: stack-switching Explainer] | **Matches Loom's model exactly:** one-shot delimited continuations, a handler, and `switch` for symmetric thread-to-thread transfer. This is the long-term carrier. A cohost scheduler written in-wasm (or in core.clj over a small intrinsic) would own the run queue |
| TeaVM coroutine transform (CPS-style) | Exists. Stage 1 removed it | Rejected: its bloat was measured above, and it was invalid wasm in one place [read in source: TEAVM-STAGE1.md:90–92] |

**Recommendation [inference]:**
- Make `Continuation` (yield/run) a compiler intrinsic with two back ends: JSPI now (Node 24), stack switching later.
- Make monitor slow paths, `LockSupport.park`, `Object.wait`, and the `ReentrantLock` slow path park the current
  continuation to the cohost scheduler (JEP 491 semantics) instead of throwing.
- Real parallelism stays across bodies, through Eve (§2.6). Wasm GC objects cannot be shared across agents until
  shared-everything threads lands, and that proposal is at Phase 1 [cited: proposals tracker; explainer: "Shared and
  unshared types are never subtypes of each other"].

**Scoped values (JEP 506) → Clojure dynamic Vars.** Clojure's thread-binding frame (`Var.dvals`, a `ThreadLocal` of an
immutable `Frame`) is already scoped-value-shaped: immutable, pushed and popped lexically, conveyed to child tasks
[inference from the ThreadLocal reference in `Var` (ran it) and Clojure's documented `binding` semantics]. Implement the
frame as a slot of the *continuation* rather than a ThreadLocal map. Lookups stay O(1), and conveying the frame into a
`future` or `pmap` task is a pointer copy. No JDK API is needed; this is the implementation technique JEP 506 argues
for ("lower space and time costs, especially when used together with virtual threads") [cited: JEP 506 summary].

**Structured concurrency (JEP 543).** Clojure 1.12 does not use it [ran it: no `StructuredTaskScope` reference].
Eve's thread library already provides `future`, `promise`, `pmap`, `pcalls`, pools and `fold`, including domain-shared
pools [read in source: eve/README.md "Threads (eve.thread)"]. This is a library question for later, not a VM feature.

**Dependencies:** the continuation intrinsic needs the compiler (01/02 reports) and JSPI or WasmFX in the target
engine. Moving the floor to Node 24 is an operator question (§5).

### 2.2 Project Valhalla — value objects, null-restriction, flattening, strict init

**What it is.** JEP 401 "Value Objects (Preview)" is integrated for JDK 28. Value objects are "immutable and lack object
identity". The JDK plans to "migrate suitable existing classes in the Java Platform API, such as Integer and LocalDate";
"30 classes are now declared as value classes". JVMs may "flatten and scalarize" them [cited: openjdk.org/jeps/401].
JEP 539 "Strict Field Initialization in the JVM (Preview)", JDK 28: fields "must be initialized before they are read,
thus default values such as 0 or null are never observed" [cited: openjdk.org/jeps/539]. The Vector API "will incubate
until necessary features of Project Valhalla become available as preview features" [cited: JEP 537].

**What Clojure gains.** Clojure emits Java-8 bytecode and will not declare value classes [ran it: major 52]. The gain is
in what *our compiler may assume*:

- **Boxes.** `Long`, `Double`, `Boolean` and friends: JEP 401 itself makes their identity unobservable. That licenses
  us to treat boxes as values (no identity), which unlocks box elimination and scalar replacement across calls and
  through `Object`-typed fields. The jar has 214 `Long.valueOf` plus 75 `Numbers.num` boxing sites [ran it]. The
  benchmark gap on `reduce+map+range` (192.7 vs 30.8 ms) and `hash-map assoc` (246.2 vs 67.3 ms) is *plausibly*
  allocation-heavy. **How much of it is box allocation is unknown until a per-benchmark allocation count is taken from
  a heap profile of the TeaVM build.**
- **Small immutable tuples:** `MapEntry`, `Ratio`, `BigInt`, keyword/symbol pairs inside the reader. Keywords and
  symbols are compared by identity (`identical?`), so *they* are not value candidates [inference].
- **Strict init ↔ Eve's builder law.** JEP 539's "default values never observed" is the same invariant as Eve rule 12:
  "never zero reused memory; the builder fully overwrites every live field". An Eve-backed `deftype` whose
  constructor our compiler proves fully writes every field is the Valhalla discipline applied to Eve blocks
  [inference].

**Wasm mapping [inference unless tagged].**
- Wasm GC has immutable struct fields and `i31ref`, but **no inline/flattened structs in structs or arrays**. This
  follows from the Wasm 3.0 feature list, which names struct/array types and typed references and nothing flattened
  [cited: webassembly.org Wasm 3.0 news]. Detail is in sibling `03-wasm-platform.md` §3.1.
- So "flattening" must be done by our compiler:
  - **Scalar replacement:** escape analysis, then keep fields in wasm locals.
  - **Field inlining:** copy a value object's fields into the holder's struct.
  - **Primitive arrays:** `array i64` / `array f64` for vectors of known-primitive values.
- **Tagged small Longs as `i31ref`** under `anyref` is a further representation option. It changes TeaVM's
  `java.lang.Long` representation everywhere it flows as `Object`. Its gain is unknown until the box-count measurement
  above. Its cost is large: every `instanceof Long` and every `Long` field read becomes a two-way test.
- **Eve side:** an Eve block is already flat bytes with value semantics. A value-class *view* (offset plus domain)
  over an Eve block is the cohost analogue of a flattened value object. It must never be published as a mutable cell
  (Eve law) [inference].

**Dependencies:** escape analysis and inlining in our compiler (02 report). The box-count measurement decides priority
between scalar replacement and i31 tagging.

### 2.3 Project Leyden — AOT cache, training runs, profile-guided AOT (the closest match to our model)

**What it is** [cited: openjdk.org/jeps/483, 514, 515, 516, 544]:

- **JEP 483 (JDK 24): AOT class loading & linking.** Three steps:
  1. A *training run* records the configuration.
  2. An *assembly* step writes an AOT cache of classes "in a loaded and linked state".
  3. *Production* runs map that cache.

  Measured in the JEP: HelloStream 0.031 → 0.018 s (42%); Spring PetClinic 4.486 → 3.008 s with the cache but no
  loading or linking, and → 2.604 s with loading and linking (42%).

  Restrictions, quoted: "All runs must use the same JDK release and be on the same hardware architecture"; "All runs
  must have consistent class paths"; "Class paths must contain only JAR files"; "Only classes loaded from the class
  path, the module path, and the JDK itself, by the JDK's built-in class loaders, can be cached". The `-XX:AOT*`
  options "are, for the most part at this time, macros for existing CDS options".
- **JEP 514 (JDK 25): ergonomics.** A one-step `-XX:AOTCacheOutput` workflow.
- **JEP 515 (JDK 25): AOT method profiling.** Method-execution profiles from the training run are stored in the cache
  and available "instantly" to the JIT. Example: 90 → 73 ms (19%) on a small program. The JEP says: "A partial AOT
  solution, where reasonable AOT code is gradually replaced by better-optimized JIT code, seems likely to be the best
  solution in the end."
- **JEP 516 (JDK 26): AOT object caching with any GC.** Cached Java *objects* are loaded "sequentially into memory
  from a neutral, GC-agnostic format, rather than map[ped] directly into memory in a GC-specific format".
- **JEP 544 (JDK 28): AOT code compilation.** Native code compiled in the training run is stored in the cache: "If
  the workload changes in production, regenerate native code dynamically". Measured in the JEP, on a 2-core box:
  startup reduction ~50–70% without AOT code and ~65–80% with it; javac first iteration ~30% better without AOT code,
  ~75% better with it.

**How it maps to us.** This is the most important section of the report.

| Leyden piece | Our analogue | Status |
|---|---|---|
| Training run | Run the TeaVM build of a program under a representative workload with an *instrumented* build: call-site receiver-class counters, Var-redefinition counters, branch counts | Missing [inference] |
| AOT cache of loaded+linked classes (483) | Already ours by construction. TeaVM compiles the whole program ahead of time; nothing is "loaded" at run time | Done (Stage 1) [read in source: TEAVM-STAGE1.md] |
| Archived heap objects (483/516) | **Snapshot of the post-`ns`-init Clojure heap**: namespaces, Var roots, interned keywords and symbols, `const__N` statics, metadata maps. Replay it at start-up instead of running ~230 ms of namespace init [measured figure from the task brief]. JEP 516's *GC-neutral sequential load* format is the right model for us: we cannot map into V8's GC heap, so we must deserialize into Wasm GC objects. It can be encoded as wasm data segments plus a generated loader (`array.new_data`, `struct.new`) | Missing [inference] |
| Cached profiles (515) | Feed the training profile into the *next TeaVM build* as devirtualization and inlining facts. Our measured problem is exactly this: fast analysis "can't prove calls monomorphic", so ADVANCED barely beats SIMPLE [task brief]. Profiles supply what precise analysis could not afford (11–12 GB) | Missing [inference] |
| AOT code plus JIT regeneration (544) | Our AOT module is the "AOT code". The "regenerate if workload changes" half is the tier-up and run-time-class story (Stage 3 and sibling 02) | Open |
| Consistency rules (same JDK, same class path, built-in loaders only) | Cache key = content hash of (Clojure jars, app jars, TeaVM fork commit, build options, engine family). Classes from Clojure's `DynamicClassLoader` (eval, run-time `fn`/`deftype`) are *excluded*, exactly as Leyden excludes custom-loader classes | Design [inference] |
| CDS shared-archive mapping across processes | Two layers. (a) A compiled `WebAssembly.Module` can be sent to other workers so every isolate on a thread or process shares one compiled program; this matches the "one cohost program per thread" ruling. Whether V8 then shares machine code across isolates is unknown until probed. (b) Snapshot *values* that are plain data (metadata, docstrings, constant collections) can live in a read-only Eve domain that processes mmap together | [inference]; (a) not probed here |

**Eve law check on the heap snapshot [inference].** A snapshot loaded into the Wasm GC heap is engine-managed memory,
not Eve memory, so the arena and free-list rules do not touch it. Snapshot data kept in an Eve domain must be ordinary
atoms and blocks written by builders (atoms all the way down). There is no side journal and no separate snapshot
allocator.

**Dependencies:**
- A heap serializer in our TeaVM fork that walks reachable static state at the end of a training `ns` init. This is a
  build-time walk of the *TeaVM* heap. It is not a liveness scan of Eve memory, so it does not collide with rule 12.
- A profile format.
- A build that consumes the profile.

**Priority: P0.** This is the start-up story the operator asked for ("a pre-compile / pre-cache step"), and it attacks
the main measured performance blocker (monomorphism).

### 2.4 invokedynamic, MethodHandles, LambdaMetafactory, string-concat indy, hidden classes, condy, lazy constants

**What Clojure needs.** Section 1 shows Clojure emits only FI-adapter indy. TeaVM substitutes these bootstraps at build
time: `LambdaMetafactory.metafactory` and `altMetafactory`, `StringConcatFactory.makeConcat` and
`makeConcatWithConstants`, `ObjectMethods.bootstrap` (records), and `SwitchBootstraps.typeSwitch` and `enumSwitch`
[read in source: `classlib/org/teavm/classlib/impl/JCLPlugin.java:103–148`]. `LambdaMetafactorySubstitutor`
synthesizes a class named `…$lambda$_<id>_<sub>` per call site [read in source:
`impl/lambda/LambdaMetafactorySubstitutor.java:57–80`]. TeaVM has **no run-time MethodHandle machinery**: upstream
`TMethodHandles.Lookup` is an empty class [read in source: `classlib/.../java/lang/invoke/TMethodHandles.java`], and our
stub `TMethodHandle.invoke` throws `UnsupportedOperationException` [read in source:
`multi-bodied/teavm/stubs/.../TMethodHandle.java:2`].

**Consequences [inference]:**

1. **AOT code needs nothing new.** FI adaptation in AOT-compiled user code is rewritten at build time.
2. **Stage 3 run-time classes must run the same substitutors.** A one-class compile of an `eval`'d form that passes a
   fn where a `java.util.function.*` is expected contains a `metafactory` indy site. The one-class compiler (option 3a)
   must run `LambdaMetafactorySubstitutor` on it. An interpreter (option 3b) must implement the adapter directly: it is
   `FnInvokers.invokeXX(fn, args)` behind the FI method.
3. **A general MethodHandle runtime is not needed for Clojure.** It is needed only if user libraries call
   `MethodHandles.lookup().findVirtual(…)` at run time. **Defer it, and record which libraries hit the stub.**
4. **Hidden classes (JEP 371) are the right *semantic model* for run-time Clojure classes.** They are not nameable by
   other classes, are unloadable, and are owned by a defining class. Clojure itself uses `DynamicClassLoader.defineClass`
   with real names and caches them by name [ran it: `DynamicClassLoader.loadClass` is synchronized]. Adopting
   hidden-class semantics would let us skip the class-by-name table for eval'd fns, except where Clojure looks them up
   by name.
5. **`condy` (JEP 309) is unused.** Class file 52 cannot carry it. Clojure constants are `static final const__N` fields
   set in `<clinit>` [inference from the javap dump structure].

**The part that matters: indy's *idea* applied to Clojure's own call sites.** HotSpot optimizes indy through
`MutableCallSite` and `SwitchPoint`: the JIT treats the current target as a constant and deoptimizes when it changes.
JDK 25–27 exposes the same idea as an API: Stable Values, renamed Lazy Constants, "treated as true constants by the JVM"
(JEP 502 → 526 → 531, preview). JEP 500 (JDK 26) moves toward "final means final", so the JIT can trust `final` fields
[cited: openjdk.org/jeps/531, /500]. For Clojure [inference]:

| Clojure site (count from §1) | JVM-style treatment | Wasm mapping |
|---|---|---|
| `Var.getRawRoot` (494) and `Var.get` (158) | Treat the root as a lazy constant per Var. On `bindRoot`/`alter-var-root`/`def`, bump that Var's epoch (a SwitchPoint) | Compile the constant-folded or inlined path behind a guard on a wasm `global` epoch (`global.get` + `br_if`). Invalidation is a `global.set`, with no frame rewriting: the guard falls into the generic path in the same function. A function-reference `table.set` is the MutableCallSite analogue for retargeting a whole site |
| `IFn.invoke` interface calls (1,032) | Inline cache keyed on receiver class (monomorphic or polymorphic), seeded by Leyden-style profiles (§2.3) | `ref.test` / `br_on_cast` on the expected struct type, then a direct `call` (inlinable by our compiler and by V8). Otherwise `call_ref` through the vtable |
| `ILookupThunk` keyword sites (244) and protocol `__cached_class__` (16) | Clojure's own inline caches. Recognize them as such: specialize on the cached class at build time from the profile | Same guard plus direct-call shape |
| `final` fields in fn closures and `deftype` | Trust them (JEP 500's direction). Clojure's mutable fields are explicitly marked `^:volatile-mutable` / `^:unsynchronized-mutable` [ran it: strings present in the compiler] | Immutable wasm struct fields (`(field $x i64)` without `mut`) let V8 and binaryen fold loads |

**Priority:** FI-adapter support in Stage 3 is P1, because it is a correctness requirement. Var-root speculation and
inline caches are P0, as the performance core. They belong to the optimizing-compiler design in report 02 and are
listed here so their JDK lineage is explicit. A general `MethodHandle` runtime is P3.

### 2.5 Amber language features: records, sealed classes, pattern-matching switch, primitive patterns, flexible constructors

**Clojure use:** none. Class file 52 cannot carry records (`Record` attribute), sealed classes (`PermittedSubclasses`)
or `SwitchBootstraps` indy [ran it: major 52; no `ObjectMethods`/`SwitchBootstraps` references found in the indy scan].

**Our use:**
- TeaVM must still compile JDK classlib code and third-party Java libraries that use them. TeaVM already substitutes
  `ObjectMethods.bootstrap` and `SwitchBootstraps.typeSwitch`/`enumSwitch` [read in source: JCLPlugin.java:115–148].
- JEP 513 "Flexible Constructor Bodies" (JDK 25) allows statements before `super(…)`. This is a bytecode-ordering
  matter for TeaVM's parser. **Whether TeaVM 0.14.1 accepts it is unknown until a JDK-25-compiled class using it is fed
  to the build.**
- **Sealed as an *optimization fact*:** a closed hierarchy is what class-hierarchy analysis (CHA) proves. TeaVM's
  whole-program build is closed-world. Stage 3 run-time classes break that, so CHA facts must become *assumptions
  with invalidation*: HotSpot's dependency-based deopt, with the same epoch-guard mechanism as §2.4 [inference].

**Priority:** P3. Classlib compatibility is handled as it comes up.

### 2.6 Panama FFM (MemorySegment, Arena, VarHandles) → Eve shared memory

**What it is.** JEP 454 (JDK 22, final): `MemorySegment` (bounds-checked views of off-heap memory), `Arena` (lifetime
scopes: confined, shared, auto, global), `ValueLayout` and `VarHandle` access including atomics, and a linker for
native calls [cited: openjdk.org/jeps/454; API shape from general knowledge, not re-read here].

**What our stack gains.** The hot path of "Clojure on an Eve data backend" is TeaVM-compiled code reading and CASing
Eve blocks in the shared region. Today the region is reached through the `eve.region` import group [read in source:
TOPOLOGY.md:30]. In Panama terms that is "every access is a native call". The Panama-style design is a segment-typed
view whose loads and stores compile to *in-wasm* memory instructions.

**Wasm mapping [inference unless tagged]:**
- **Multi-memory** is in Wasm 3.0 [cited: webassembly.org Wasm 3.0 news]. A TeaVM Wasm GC module can *import* Eve's
  shared `WebAssembly.Memory` (SharedArrayBuffer-backed) as a second memory. A `MemorySegment.get(JAVA_LONG, off)` then
  compiles to `i64.load (memory $eve)`, and a CAS compiles to `i64.atomic.rmw.cmpxchg (memory $eve)`. The threads
  proposal provides those atomics on shared linear memory [cited: proposals tracker, Threads Phase 4].
- **Bounds checks:** wasm already traps out of bounds of the whole memory. Per-segment bounds are a compare our
  compiler can hoist [inference].
- **Arenas: do not implement them over Eve memory.** Eve rule 12 forbids arenas and scratch buffers, and requires
  out-of-band free lists and reclamation only by the RCU retire walk. So:
  - `Arena.ofConfined/ofShared` over Eve is not offered.
  - Eve segments are *views* whose lifetime is the reader's epoch pin.
  - Allocation goes through Eve's builders and atoms only.
  - `Arena.ofAuto()` over *non-Eve* linear memory (pure scratch for, e.g., a codec) would be legal only as a
    `ThreadUnsafe…` per-thread scratch meeting rule 12's four conditions. Default is to not provide it.
- The **FFM Linker (downcalls)** maps to wasm imports. That is what TeaVM's `@Import`/JSBody already do. No JDK API
  is needed.

**Priority:** P1. It is on the critical path of the "eve data backend" half of the ask. The speed difference between
import-call access and in-wasm access is **unknown until a microbenchmark** (a 1e6-iteration read of Eve block fields
through the `eve.region` import vs a multi-memory `i64.load`) is run. The design does not depend on that number,
because both paths have to exist.

**Dependency:** confirm that TeaVM's Wasm GC backend can declare an imported second memory. TeaVM uses linear memory
for some runtime data; whether it emits a memory at all in Wasm GC mode is in sibling 01's scope.

### 2.7 Vector API → wasm SIMD

**What it is.** It is still incubating: 10th incubator in 25, 11th in 26, 12th in 27, and it "will incubate until
necessary features of Project Valhalla become available" [cited: JEP 508, 529, 537].

**Wasm:** SIMD128 runs in Node 22 (`i32x4.add` probe returned 33) [ran it]. Relaxed SIMD is in Wasm 3.0 [cited].

**Clojure gain:** none in `clojure.core` (no vector types referenced [ran it: no `jdk/incubator/vector` in the
constant-pool greps; inference that none exist since the jar targets Java 8]). Possible gains are in `amap`/`areduce`
over primitive arrays and Eve's columnar and tensor namespaces (`eve.alpha.ds`, `eve.alpha.tensor`) [read in source:
eve/README.md].

**Recommendation [inference]:** do not implement the incubator API, which changes every release. Do auto-vectorize
primitive-array loops in our compiler later (that is HotSpot's SuperWord equivalent), emitting `v128` ops.

**Priority:** P3.

### 2.8 Compact object headers (Lilliput)

**What it is.** JEP 450 (experimental, 24) → 519 (product, 25) → 534 (default, 27). It reduces headers "from 96 bits
down to 64 bits", "reducing heap size, improving deployment density, and increasing data locality" [cited: JEP 534].

**Our layout.**
- The engine owns the Wasm GC object header; we cannot shrink it.
- TeaVM adds **two fields to every object**: field 0 is the vtable/class reference, field 1 is the monitor
  [read in source: `core/.../wasm/generate/classes/WasmGCClassInfoProvider.java:26–30`].
- The monitor slot also carries the identity hash, lazily: `o.monitor.id = hashCode` [read in source:
  `classlib/.../java/lang/TObject.java:113–119`].

**Lilliput-style move [inference]:**
- Drop field 1 from every object.
- Keep identity hash and monitor in a side table (a weak map), or only in classes that need them. Clojure's
  `synchronized` users are few (§1). Identity hashes are needed for `System.identityHashCode`, `Object.hashCode` on
  types without `hasheq`, and `IdentityHashMap`.
- Whether this pays off is **unknown until a heap snapshot of the `hash-map assoc` and `vector conj` benchmarks** gives
  object counts and V8's reference field size for Wasm GC structs. **I have not measured whether V8 compresses Wasm GC
  references.**

**Priority:** P2. A density win is likely but unmeasured.

### 2.9 JFR, CPU-time profiling, method timing

**What it is.** JDK 25 brought JEP 509 (CPU-time profiling, experimental), 518 (cooperative sampling) and 520 (method
timing and tracing). JDK 27 adds 536 (in-process data redaction) [cited: JDK 25/27 pages].

**Our analogue [inference]:**
1. **A training-run profiler.** This is the instrumented build of §2.3, emitting receiver-class histograms per call
   site, Var-redefinition events and branch counts. This is the part with real product value: it feeds the PGO build.
2. **Sampling.** V8's CPU profiler can attribute wasm frames by the module's name section. Mapping wasm functions back
   to Clojure fns needs TeaVM to emit names, which it does for its own functions; whether names survive `wasm-opt -O2`
   is unknown until checked.
3. **Cooperative sampling (JEP 518) is the right mechanism for us**, because wasm has no async signal-safe stack walk
   from inside the module. Sample at safepoint-like places our compiler already has, such as loop back-edges and
   calls.

**Priority:** P1 for the training-run profiler (it is part of Leyden-style PGO). P3 for a JFR-like event system.

### 2.10 CDS / AppCDS

**What it is.** Since JDK 24, CDS is subsumed by the AOT cache: the `-XX:AOT*` options "are, for the most part at this
time, macros for existing CDS options such as -Xshare, -XX:DumpLoadedClassList, and -XX:SharedArchiveFile" [cited: JEP
483].

**Our analogue:** covered under §2.3. The one piece of CDS not covered there is **sharing one mapped archive across
processes**. For us that is:
- (a) one compiled `WebAssembly.Module` shared by all isolates on a thread or process;
- (b) read-only Eve domain files mmap'd by many processes, which Eve already supports for disk domains [read in source:
  eve/README.md "Atom domains"].

**Priority:** P1, folded into the Leyden work.

### 2.11 GraalVM: polyglot, Truffle, Espresso

**What it is.**
- Truffle is the self-specializing AST-interpreter framework. Its partial evaluation turns specialized interpreters
  into compiled code [cited: Würthinger et al., PLDI 2017, doi.org/10.1145/3062341.3062381].
- Espresso is "a Java bytecode interpreter, implemented with the Truffle framework" that supports running different
  Java versions side by side [cited: docs.oracle.com/en/graalvm/jdk/25/docs/reference-manual/espresso].
- GraalVM is moving to monthly feature releases from 25.1 (May 2026) [cited: Medium "Accelerating the GraalVM Release
  Train", read via a search summary only].

**Relevance [inference]:**
1. **Stage 3, option 3b.** Interpreting only run-time-defined classes is Espresso's problem in miniature.
   Truffle's lesson is that an interpreter that *self-specializes* (node rewriting on observed types) and is later
   compiled is far better than a plain bytecode interpreter. JavaBox, the plain interpreter, ran 40–170x slower than
   TeaVM on the brief's benchmarks [measured figures from the task brief: e.g. 5364.5 vs 192.7 ms]. The fair comparison
   is a specializing interpreter, and its speed is unknown until built.
2. **Polyglot interop.** Truffle's `InteropLibrary` (message-based cross-language object protocol) is prior art for
   cohost's multi-body value exchange. Eve's "same values, byte for byte" across hosts [read in source: eve/README.md]
   is a stronger contract than Truffle's, which shares objects within one process. Study it; do not adopt it.

**Priority:** P2, as a design input to Stage 3 (3b) only.

### 2.12 Not applicable: the JDK's GC work

Generational ZGC and Shenandoah (JEP 521, 535), G1 throughput (JEP 522), ZGC adaptive heap sizing and faster start-up
(JEP 545, 546) [cited: JDK 25/26/28 pages] are all HotSpot collector work. For us the Wasm GC heap is the engine's
(V8's) collector, and Eve memory is reclaimed only by the RCU retire walk (rule 12). There is nothing to implement. The
one GC-adjacent item that does transfer is JEP 516's "GC-neutral object archive" format (§2.3).

### 2.13 Class-File API (JEP 484, JDK 24, final)

The JDK now has a standard API for parsing and writing class files [cited: openjdk.org/jeps/484]. TeaVM has its own
parser, and Clojure embeds ASM. **Relevance:** only if our fork's Stage-3 one-class compiler wants a maintained
class-file reader for run-time-generated bytes. That would run in the *build* JVM, not in the body. P3.

---

## 3. Prioritized table

Priorities: **P0** = core of the optimizing-compiler plan; **P1** = needed for correctness or the Eve/cohost
integration; **P2** = measurable win, do after P0/P1; **P3** = defer or not needed.

| Feature | What Clojure / our stack gains | Wasm mapping | Dependency | Priority |
|---|---|---|---|---|
| **Leyden heap snapshot** (JEP 483/516) | Removes ~230 ms namespace init at start-up [figure from brief]. JDK reference: 42% start-up on PetClinic [cited JEP 483] | Wasm data segments plus a generated loader (`array.new_data`, `struct.new`). Pure-data parts can be a read-only Eve domain | TeaVM fork: a build-time heap serializer after a training `ns` init. Cache key = content hash of jars, fork commit and options | **P0** |
| **Leyden training profiles → PGO build** (JEP 515/544) | Supplies the monomorphism facts fast analysis cannot prove (measured: ADVANCED ≈ SIMPLE) [brief]. JDK reference: 19% warmup on a small program; 65–80% start-up with AOT code [cited JEP 515/544] | Devirtualized direct `call` behind `ref.test` guards; inlining by our compiler and binaryen | Instrumented build mode, profile format, compiler consuming it (report 02) | **P0** |
| **Var-root speculation** (indy MutableCallSite/SwitchPoint; Lazy Constants JEP 502→531; JEP 500) | Constant-folds and inlines non-direct-linked Var derefs (652 sites) and `def` redefinition stays correct | Wasm `global` epoch guard per Var or group; generic path in the same function; `table.set` for whole-site retarget | Compiler (02); invalidation hook in `Var.bindRoot`/`swapRoot` | **P0** |
| **Inline caches on IFn / keyword / protocol sites** (indy lineage) | 1,032 `IFn.invoke`, 244 keyword thunks, 16 protocol caches become direct calls when monomorphic | `br_on_cast` + direct `call`; `call_ref` fallback | Profiles (above); Stage 3 adds classes, so guards must stay valid | **P0** |
| **Value-object semantics for boxes** (Valhalla JEP 401) | Box elimination and scalar replacement of `Long`/`Double` (289 boxing sites in the jar); share of the bench gap unknown until allocation counts are taken | Escape analysis → wasm locals; `array i64/f64` for primitive vectors; i31ref tagging as an option | Compiler escape analysis and inlining (02); an allocation profile | **P0** (scalar replacement), **P2** (i31 tagging) |
| **Loom continuations** (JEP 444/491) | Blocking Clojure ops park instead of throwing "would block forever"; D-T1 yield rule satisfied; cheap `future`/agents | **JSPI** now (unflagged on Node 24.22.1 [ran it]); **WasmFX** `cont.new/resume/suspend/switch` later (Phase 3, flagged) | Continuation intrinsic in the fork; cohost scheduler; engine floor at Node 24 (operator) | **P1** |
| **JEP 491 semantics for monitors and locks** | `synchronized` in Var/ARef/`DynamicClassLoader` and the 2 `ReentrantLock`s (LazySeq, Delay) park on contention | Slow path → `suspend` to the scheduler | Continuations (above) | **P1** |
| **Scoped values** (JEP 506) | Clojure `binding` frames carried per continuation; O(1) conveyance into `future`/`pmap` | A field of the continuation or task record; no ThreadLocal map | Continuations | **P1** |
| **Panama MemorySegment-style Eve access** (JEP 454, *without* Arenas) | TeaVM code reads and CASes Eve blocks in-wasm instead of through imports | Multi-memory import of Eve's shared memory; `i64.load`, `i64.atomic.rmw.cmpxchg` | Fork: imported second memory in the Wasm GC backend; Eve region layout; rule 12 (no Arenas) | **P1** |
| **FI adapter (indy + LambdaMetafactory) in Stage 3** | Run-time `eval` of interop code that passes fns to `java.util.function.*` works | Same substitutor as the AOT build, or a direct `FnInvokers` adapter in an interpreter | Stage 3 choice (3a/3b) | **P1** |
| **CDS-style sharing** | One compiled program per thread/process (operator ruling); shared read-only data | Share one `WebAssembly.Module` across workers; read-only Eve domain files | Leyden snapshot (above); probe whether V8 shares code across isolates | **P1** |
| **Training-run profiler** (JFR lineage, JEP 518/520) | The input to PGO; later, production observability | Counters in an instrumented build; cooperative sampling at back-edges and calls | Compiler instrumentation mode | **P1** |
| **Compact headers** (JEP 450/519/534) | One reference field fewer per object (TeaVM's monitor/hash slot) | Side table for identity hash and monitors | Heap measurement first | **P2** |
| **Truffle/Espresso design** | Model for a *specializing* interpreter for run-time classes (3b) | Self-specializing interpreter compiled by our fork | Stage 3 decision | **P2** |
| **Hidden-class semantics for run-time classes** (JEP 371) | Eval'd classes need no global name entry; unloadable | Late-linked module per class (Stage 2 shows late linking works [read in source: TEAVM-STAGE1.md "Stage 2"]) | Stage 3 | **P2** |
| **CHA with invalidation** (sealed-classes lineage) | Closed-world devirtualization survives Stage 3 additions | Epoch guards (as Var speculation) | Stage 3 + compiler | **P2** |
| **Vector API → SIMD** (JEP 508/529/537) | Faster `amap`/`areduce`, Eve tensors and columns; nothing in `clojure.core` | `v128` ops (SIMD works on Node 22 [ran it]); relaxed SIMD | Auto-vectorizer; do not track the incubator API | **P3** |
| **Records / sealed / pattern switch / primitive patterns** (JEP 395/409/441/507/530) | Nothing for Clojure 1.12 (class file 52). Classlib and third-party Java only | TeaVM already substitutes `ObjectMethods` and `SwitchBootstraps` | None | **P3** |
| **Flexible constructor bodies** (JEP 513) | Third-party Java 25 classes compile | Parser acceptance | Test with a JDK-25 class | **P3** |
| **General MethodHandle / `Lookup` runtime** | Only for libraries that build handles at run time | Would need a reflective invoker | Record which libraries hit the stub | **P3** |
| **condy** (JEP 309) | Unused by Clojure (class file 52) | None | None | **P3** |
| **Structured concurrency** (JEP 543) | Library-level; Eve's `eve.thread` covers task groups | None | Continuations | **P3** |
| **Class-File API** (JEP 484) | Build-side parsing for the Stage-3 compiler | None (build JVM) | Stage 3a | **P3** |
| **JDK GC work** (ZGC, Shenandoah, G1, heap sizing) | Not applicable: the engine owns Wasm GC, Eve owns retire | None | None | N/A |

---

## 4. Recommendations and sequencing [inference]

1. **Adopt Leyden's three-phase model as the build's shape:** training run → assembly → production. Assembly emits a
   wasm module, an archived heap (data segments plus loader), and the profile-guided devirtualization that produced
   the module. The cache key is a content hash, and run-time-defined classes are excluded, exactly as Leyden excludes
   custom-loader classes. This is the pre-compile/pre-cache step, with a cited 20-year lineage of design decisions to
   copy. JEP 544's "AOT code, regenerated when the workload changes" is the long-term frame for our AOT module plus
   tier-up.
2. **Treat indy as a compiler technique, not a bytecode feature.** Clojure emits almost none. Spend the effort on
   epoch-guarded Var-root constants and profile-seeded inline caches at Clojure's own dispatch sites. Those are the
   counted 652 Var derefs, 1,032 interface invokes and 260 Clojure-native caches.
3. **Valhalla's value semantics enter as box elimination first.** Take the allocation profile of the 8 benchmarks
   before choosing between scalar replacement only and i31 tagging.
4. **Implement Loom as a continuation intrinsic with two back ends:** JSPI today and WasmFX later. Monitors, locks and
   parks suspend to a cohost scheduler (JEP 491 semantics), and binding frames ride the continuation (scoped values).
   Real parallelism stays cross-body through Eve until shared-everything threads matures (Phase 1).
5. **Implement Panama's segment model over Eve, without Arenas.** Multi-memory import, in-wasm loads and atomics,
   lifetime by epoch pin, allocation only through Eve builders.
6. **Do not chase the API surface** (Vector incubator, StructuredTaskScope, MethodHandles, Amber). Clojure 1.12 uses
   none of it, and TeaVM already covers the bootstraps classlib needs.

---

## 5. Open questions for the operator

Only questions no standing ruling answers.

1. **Engine floor: Node 22 or Node 24?** JSPI with the standard API runs unflagged on Node 24.22.1 here. On Node 22 it
   exists only as the older, flagged `Suspender` API [ran it]. "Node is fine" does not say which major. Making
   continuations (Loom semantics, D-T1 yielding) work without the TeaVM coroutine transform needs JSPI, so the floor
   decides whether the continuation intrinsic ships now or waits for WasmFX.
2. **Is a heap snapshot allowed to bake Var roots that user code may later redefine?** Leyden's answer is "yes, plus
   invalidation". Our §2.4 epoch guards provide the invalidation. Confirm that `def`/`alter-var-root` after start-up
   must remain fully dynamic in production builds, as opposed to a "closed" production mode like direct linking.

---

## Sources

Local (read or run 2026-11-10):
- `/root/.m2/repository/org/clojure/clojure/1.12.0/clojure-1.12.0.jar`: class files `clojure/lang/Compiler$FISupport`,
  `Compiler$QualifiedMethodExpr`, `Reflector`, `LazySeq`, `Delay`, `Var`, `FnInvokers`, `clojure/core$*`.
- `/home/user/w/teavm-spike/smoke/srcjar/classlib/org/teavm/classlib/impl/JCLPlugin.java:95–148`
- `/home/user/w/teavm-spike/smoke/srcjar/classlib/org/teavm/classlib/impl/lambda/LambdaMetafactorySubstitutor.java:48–80`
- `/home/user/w/teavm-spike/smoke/srcjar/classlib/org/teavm/classlib/java/lang/invoke/TMethodHandles.java`
- `/home/user/w/teavm-spike/smoke/srcjar/core/org/teavm/backend/wasm/generate/classes/WasmGCClassInfoProvider.java:26–33`
- `/home/user/w/teavm-spike/smoke/srcjar/classlib/org/teavm/classlib/java/lang/TObject.java:113–119, 265–276`
- `/home/user/mb931/multi-bodied/teavm/stubs/org/teavm/classlib/java/lang/invoke/{TMethodHandle,TMethodHandles}.java`
- `/home/user/mb931/docs/clojure-runtime/multi-bodied/TEAVM-STAGE1.md`, `TOPOLOGY.md`
- `/home/user/mb931/eve/README.md`
- Probes: Node 22.23.4 / V8 12.4.254.21 and Node 24.22.1 / V8 13.6.233.17 (JSPI, SIMD, `--v8-options`).

Cited:
- Clojure 1.12.0 release notes: https://clojure.org/news/2024/09/05/clojure-1-12-0
- JDK release pages: https://openjdk.org/projects/jdk/25/, /26/, /27/, /28/
- JEPs: https://openjdk.org/jeps/280, 309, 371, 395, 401, 409, 441, 444, 450, 454, 483, 484, 491, 500, 502, 505, 506,
  507, 508, 509, 513, 514, 515, 516, 518, 519, 520, 525, 526, 529, 530, 531, 533, 534, 537, 539, 543, 544
- WebAssembly proposals tracker: https://github.com/WebAssembly/proposals
- Wasm 3.0 announcement: https://webassembly.org/news/2025-09-17-wasm-3.0/
- Stack switching explainer: https://github.com/WebAssembly/stack-switching/blob/main/proposals/stack-switching/Explainer.md
- Shared-everything threads overview: https://github.com/WebAssembly/shared-everything-threads/blob/main/proposals/shared-everything-threads/Overview.md
- Espresso: https://docs.oracle.com/en/graalvm/jdk/25/docs/reference-manual/espresso
- GraalVM release train: https://medium.com/graalvm/accelerating-the-graalvm-release-train-26b0d7cff2ab (via search summary only)
- Würthinger et al., "Practical partial evaluation for high-performance dynamic language runtimes", PLDI 2017:
  https://doi.org/10.1145/3062341.3062381

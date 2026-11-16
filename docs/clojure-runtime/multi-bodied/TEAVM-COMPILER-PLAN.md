# TeaVM compiler plan: an owned, optimizing compiler for the `:clj` body

Scope and implementation plan. Drafted 2026-11-10, about 11:05 AM ET; **revised the same day, about 11:25 AM–12:30 PM
ET**, after three independent critiques (feasibility, alignment, strategy) in
[`teavm-compiler/`](teavm-compiler/). Branch `lane-m/cohost-on-eve-0931`, worktree `/home/user/mb931`. Built from the
eight research reports in [`teavm-compiler/research/`](teavm-compiler/research/) (01–08), the three critiques, and
checks run while writing. Appendix A gives the disposition of every required change the critics raised. The index of
all research is [`teavm-compiler/README.md`](teavm-compiler/README.md).

**Note added at commit (2026-11-10, ~12:55 ET).** While this plan was being written, the operator ruled "Javabox is
part of a spike and should not be in the cohost release branch", and the JavaBox spike was removed from this branch
(commit `9292f0e81`; REBASE-REPORT.md addendum). The plan's references to the Route 2 rig
(`multi-bodied/route2-javabox/`, its region table, the JavaBox region adapters, the JAVABOX probe docs) now name files
that are not on this branch. Read them on `lane-m/multi-bodied-cohost`, or here at `9292f0e81^`. Where the plan says
"reuse Route 2's region table" or "the Route 2 Phase-0 exchange with TeaVM bodies in place of JavaBox", C1 brings the
needed shape back as TeaVM-body code and a TeaVM rig. It does not restore the JavaBox files. Both Phase-0 gates still
pass on this branch without JavaBox (REBASE-REPORT addendum, `b65bb1575`).

**Provenance tags.** Every factual claim carries one:
- **[ran it: plan]**: measured by the plan's author while writing or revising it, with time (ET) and load;
- **[ran it: NN]** / **[ran it: X#]**: measured by the author of research report NN, or by the feasibility critic in
  probe X1–X9 ([critique-feasibility.md §0](teavm-compiler/critique-feasibility.md)), on 2026-11-10;
- **[read in source: path:line]**: read by the plan's author in the source;
- **[read in doc: NN]** / **[read in doc: path]**: a teammate's reading or result as reported in their document (the
  plan's author did not re-read the source);
- **[cited: URL or doc]**: an outside source;
- **[computed]**: arithmetic on numbers already measured and cited in the same row;
- **[inference]**: reasoning, not fact.

**Gate thresholds are acceptance criteria, not predictions.** Each one names the measured reference it is drawn from.
Effort and speed-up figures appear only with a basis; otherwise the text says "unknown until <measurement>".

---

## 1. Purpose, in the operator's words

The ask, 2026-11-10, verbatim:

> "We need this teavm setup fully fleshed out... Long term, we're going to own this and turn it into an optimizing
> compiler on par with hot spot. I want that scoped out. We're not going to go half ass here. I want modern auto type
> optimizations turbo fan style and all the new JVM goodies in our version. And we want it to be built to take
> advantage of our cohost architecture, with eve data backend and clojure core.clj frontend. ... This teavm setup will
> be the core of our :clj leg in our multi-body cohost setup."

Earlier rulings that bind this design (verbatim where quoted):

- "Clojure core.clj is the head. That's the thing about cohost. You could say VS is the neck in this version, hosting
  the cohost itself. But the head is core.clj".
- "the JVM impl in the jolt sister backend will be the `:clj` branch of the cljc flow from the head." The `:clj` leg is
  now this TeaVM-based body.
- "Node is fine, and I'm willing to fork teavm if necessary".
- Threads come from cohost and Eve: "we can provide the threading. That's what cohost and eve do".
- One cohost, isomorphic across threads, processes and nodes. Runtimes sharing a thread share one cohost program, not
  separate copies. "the code between all those runtime's could be the same cohost version and code" [read in doc:
  RULING-DEFAULT-FLOW.md, 2026-11-09].
- "We want both options implemented. Single shared host and multiple hosts sharing common memory between them." and
  "It needs to be in wasm." [read in source: RULING-V.md:13, :85].
- Full-WASM directive (2026-06-10): modules run "under wasmtime and our local wasm runtimes, with no permanent JS legs";
  host imports "must stay optional / WASI-shapeable" [read in source: /home/user/mb931/CLAUDE.md, "Session-specific
  notes"]. Operator 2026-10-12: "We have a wasmtime host. And we have a node host. For node, we can use JS." A wrapper
  "supplies imports and moves bytes; it decides nothing a program means" [read in source: vs/CLAUDE.md:64-69].
- Start-up must be fast, through a pre-compile / pre-cache step.
- The Eve memory law: [`/home/user/mb931/CLAUDE.md`](../../../CLAUDE.md) rule 12 and
  [`vs/docs/memory-model.md`](../../../vs/docs/memory-model.md). The operator's 2026-10-29 carve-out for per-thread memo
  state is **not** in this worktree's CLAUDE.md; it is at `/home/user/atom.broker/CLAUDE.md:399-405` [read in source].
  It reads, verbatim: "I'm okay with using some memo tricks that are kept safe per thread. I just don't want complicated
  arenas created with semantics that must bleed into the memory model of eve ... we need hard rules about not violating
  thread safety with these things." The "values, never a side directory" rule (operator 2026-10-23, "No json allowed for
  stand-ins for eve functionality") is rule 26 of the same file. §10 checks every structure in this plan against both.

What this plan commits to:
1. We own a hard fork of TeaVM.
2. We turn it into a tiered compiler: an AOT, profile-guided boot image; a baseline tier for classes created at run time;
   and a speculative optimizing tier with guards and deoptimization.
3. It speculates on Clojure semantics: Var roots, boxed numbers, protocol and multimethod tables, keyword sites, class
   hierarchy.
4. It runs as cohost's `:clj` body on both cohost hosts (Node and wasmtime), with Eve as the only shared data and the
   cohost-booted stock `clojure/core.clj` as the head.
5. **Speed first.** The first stage (C0) is the measured, cheap wins and the measuring instrument, not infrastructure.

The finish line is the operator's: on par with HotSpot, measured against warm HotSpot on this box (§6.0 scoreboard,
C11).

---

## 2. Where we start (measured)

### 2.1 Stage 1, as built

- **What runs.** Stock Clojure 1.12.0 `clojure.core` (AOT, direct linking) compiles with a forked TeaVM 0.14.1 to Wasm
  GC and runs under Node 22 [read in doc: [TEAVM-STAGE1.md](TEAVM-STAGE1.md)].
- **The pipeline** is `multi-bodied/teavm/build.sh`: 7 TeaVM class shadows (`fix/`), a class-by-name plugin, the
  coroutine transform desynced, and 41 JDK stubs [read in doc: TEAVM-STAGE1.md].
- **Build and size.** A build takes 27.7–37.6 s [ran it: 05, 07]. The module is 11.8–13.0 MB raw and 3.8 MB after
  `wasm-opt -O2` [read in doc: TEAVM-STAGE1.md; ran it: 07].
- **Start-up.** Load is 249–396 ms [ran it: 07], plus about 230 ms of namespace init [read in doc: TEAVM-STAGE1.md].
- **Late linking works.** A late-linked class module links into a running Wasm GC program, and a small module installs
  in 0.26–0.50 ms [read in doc: TEAVM-E1-E2.md]. TeaVM itself needs 0.67 s to compile one class, whatever its size
  [read in doc: TEAVM-STAGE1.md]. Where that time goes is unknown until one single-class build is profiled (M21).

### 2.2 The Stage-1 bench (ms, best of 3)

| workload | stock JVM warm | TeaVM Wasm GC + wasm-opt | native jolt (Chez) | JavaBox |
|---|---|---|---|---|
| reduce+map+range 1e6 | 30.8 | 192.7 | 26.8 | 5364.5 |
| vector conj 1e6 | 49.1 | 131.5 | 99.2 | 3187.1 |
| hash-map assoc 1e5 | 67.3 | 246.2 | 141.1 | 5264.0 |
| fib 25 | 7.6 | 16.4 | 0.9 | 1413.0 |
| str+interpose 1e5 | 11.6 | 65.5 | 46.9 | 1304.7 |
| sort 1e5 | 20.1 | 69.6 | 28.3 | 4817.1 |
| lazy filter 1e6 | 15.9 | 27.2 | 23.5 | 1416.0 |
| atom swap! 1e5 | 1.4 | 1.8 | 3.0 | 620.1 |

[read in doc: TEAVM-STAGE1.md, task brief]

Geomean ratios over these 8 rows: TeaVM/JVM **2.947×**, jolt/JVM **1.294×** [computed: from the table above, ran it:
plan, 11:24 AM ET; the alignment critic got the same figures]. Over report 05's 32 completed hp rows (TeaVM raw, no
wasm-opt), TeaVM/JVM is **4.56×** geomean, worst row 20.2× [computed: from 05 §2.1's TeaVM/JVM column, ran it: plan,
11:24 AM ET]; the 33rd row (`reflective-call`) crashes.

### 2.3 Measured headroom (report 07, report 05)

| Finding | Number | Provenance |
|---|---|---|
| **Noise floor on this box.** Same config rerun moved by 20–46% | under 25% is noise (45% for lazy-filter, atom-swap) — **a property of today's harness, fixed in C0** | [ran it: 07 §1] |
| **GC is the largest cost.** Share of CPU in reduce / str-join / vector-conj | 70.2% / 63.8% / 42.6% | [ran it: 07 §2.1] |
| **Dispatch is small.** Thunks + interface `instanceof` + class-init checks, any workload | ≤ 11% | [ran it: 07 §2.3] |
| **Root cause: a lazy-seq leak.** TeaVM drops Clojure's locals-clearing `aconst_null; astore`. The JVM runs the same class files in `-Xmx16m` | live heap 20.7 → 88.4 MB within one rep | [ran it: 07 §5.1] |
| **The leak's upper-bound cost.** A bigger young generation (`--max-semi-space-size=128`) | reduce 168.5 → 94.0 ms; str-join 59.3 → 23.1 ms | [ran it: 07 §4.3] |
| **Binaryen gives nothing yet.** -O3 / -tnh / inlining budgets / tiering flags | within noise; closed-world **traps at entry**; GUFA alone 473.6 s | [ran it: 07 §4.1–4.2] |
| **V8 inlines our dispatch, on one instance.** `--trace-wasm-inlining` on two workloads (fib, lazy-filter), Node 22, no late-linked code | 16,807 monomorphic vs 194 polymorphic sites | [ran it: 07 §4.2; read in doc: 07-measure.md:162] |
| **Casts cost no CPU.** Removing every cast check (unsafe flag) | within noise | [ran it: 07 §4.2] |
| **Module shape.** `@caller` vtable thunks; per-static-call init `call_ref`s; types marked final | 76% of functions; 7,879 sites; 0 | [ran it: 07 §3] |
| **33-workload bench (report 05): TeaVM raw vs HotSpot.** Worst rows: `fib-boxed` 20.2×, `redef-var-call` 14.8×, `str-build` 10.7×, `call-restfn` 9.2×, transducers 8.0× | 1.7×–20.2× | [ran it: 05 §2.1] |
| **Boxing is not removed.** Boxed vs primitive fib gap | 2.2× on C2, 18× on TeaVM | [ran it: 05 §3.9] |
| **What HotSpot actually relies on.** Slowdown with the type profile off; with escape analysis off; C1 only | up to 6.7×; up to 2.9×; up to 28× | [ran it: 05 §2.1] |
| **Static analysis cannot prove monomorphism.** Fast analysis on the real build: `IFn.invoke(Object)` targets; casts proven safe | 917 targets; 2 of 17,977 | [ran it: 01 §2.5] |
| **Precise analysis runs out of memory.** Cause: the propagation worklist, not the type sets. Upstream's `PendingTypes` idea, tried as a shadow, only delays it | OOM at 7 GB, ~139–213 s; with the shadow ~300 s | [ran it: 01 §3.2; 07 §6] |
| **Reflection is broken.** `Reflector.<clinit>` crashes (null `System.getProperty`) | every unhinted interop call fails | [ran it: 05 §2.1] |
| **`println` is garbled** through `*out*`; `System.out` is clean | — | [read in doc: TEAVM-STAGE1.md] |
| **AOT-compiled cohost fails one battery case** on a stock JVM: `clojure.core.Eduction cannot be cast to clojure.lang.IReduce`; cohost from source passes 221/221 | 220/221 | [read in source: STATUS.md:1046] |

**What this means for the plan** [inference from the rows above]:
- Stage 1's explanation, "the gap is mostly dynamic dispatch", is contradicted by measurement. The large terms are
  allocation/GC (part of it a leak we cause), boxing with generic numerics, classlib hot spots, and missing escape
  analysis.
- Profile-guided inlining matters mainly because it enables unboxing and escape analysis. Removing a `call_ref` on its
  own buys little.
- The cheapest large terms (the leak, classlib, type tests, array lowering) need no points-to analysis, deopt or
  run-time tier. They go first (C0).

### 2.4 Engines on this box

| Node | V8 | Wasm deopt default | `call_indirect` inlining default | JSPI | Installed |
|---|---|---|---|---|---|
| 22.23.4 (`/opt/node22`, on PATH) | 12.4.254.21 | flag absent | flag absent | absent [ran it: 03] | yes |
| 24.22.1 (`/opt/node24`) | 13.6.233.17 | **off** (`--no-wasm-deopt`), cap 50 per function | **off** | **on** [ran it: X6, X8] | yes |
| 26.x | 14.6.202.33 [cited: via critique-strategy.md S-3] | unknown until `node26 --v8-options` is printed (M18) | unknown (M18) | unknown (M18) | **no** [ran it: plan, `ls /opt`, 11:21 AM ET] |

[ran it: plan, `/opt/node24/bin/node --v8-options`, 11:01 and 11:26 AM ET, load 0.03–0.63]

Node 24 also carries, default off: `--experimental-wasm-custom-descriptors`, `--experimental-wasm-wasmfx`,
`--experimental-wasm-shared`, `--experimental-wasm-compilation-hints`, `--experimental-wasm-branch-hinting`,
`--experimental-wasm-stack-switching` [ran it: plan, 11:26 AM ET]. So every engine feature this plan wants to try has a
flag we can gate on today.

V8 enabled wasm deopt by default in Chrome M137, i.e. V8 13.7 [cited: v8.dev/blog/wasm-speculative-optimizations], one
minor after Node 24's 13.6. **Wasmtime, bb and the Clojure CLI are not installed** [ran it: plan, `which wasmtime bb
clojure`, 11:21 AM ET]; installing them is a C0 step, not a risk.

### 2.5 Engine mechanics that shape the design (feasibility probes X1–X7)

Small hand-written wasm probes, not Clojure workloads; their size on the Stage-1 image is unknown until M16.

| Probe | Result | Provenance |
|---|---|---|
| Slot swap from another instance, caller loop | 3.0–4.4× slower (6.2× with `--wasm-deopt`); no recovery after 20 more calls, on any Node config | [ran it: X1] |
| Cross-instance target installed before warm-up | the cross-instance callee alone costs 2.0–5.9× the inlined same-instance call | [ran it: X2] |
| Optimized code shared per Module | a never-swapped instance ran 2.2–5.5× slower after another instance of the same Module tiered up with a cross-instance target; across `worker_threads` sharing a posted Module, 2.4–4.1× | [ran it: X3, X4] |
| No wasm OSR | one call running 2e8 iterations: 805–1,050 ms; `--liftoff-only` 1,241 ms; the same work as 200 calls: 122–159 ms (6.6–7.0× faster) | [ran it: X5] |
| JSPI under a JS frame | `SuspendError: trying to suspend JS frames` | [ran it: X6] |
| JSPI round trip | 113 ns | [ran it: X7] |

### 2.6 The image's host surface

- 51 imports: `teavmJso` 26, `wasm:js-string` 7, `teavm` 6, `teavmMath` 3, `teavmMemory` 3, `teavmConsole` 2,
  `teavmDate` 2, `teavmAsync` 1, `env` 1 [read in doc: critique-alignment.md §2, `wasm-tools print`]. TeaVM's JS glue
  `wasm-gc-runtime.js` is 1,174 lines [read in doc: same].
- Several imports do program computation, not byte moving: keyword interning through JS `WeakRef` (15.2% of hash-map
  [ran it: 07 §5.3]), math through `teavmMath`, console encoding through `teavmConsole` (where the `println` defect sits).
- **TeaVM's memory-0 allocator is reached only from the JS glue.** In the bench image, `Heap::alloc`, `Heap::release` and
  `Heap::realloc` have no wasm callers outside `Heap` itself; they are exported as `teavm.malloc`, `teavm.free`,
  `teavm.realloc` [ran it: plan, `wasm-tools print /home/user/w/tvm1/out/bench/classes.wasm` + call-graph grep, 11:23 AM
  ET, load 0.63]. `Heap::init` is called once at start. So deleting it (C1) touches the glue, not Clojure code paths.

---

## 3. Target architecture

### 3.1 Diagram

```
                         BUILD MACHINE (stock JVM, Java 21)                                   per process / node
 ┌──────────────────────────────────────────────────────────────────────────────┐
 │ stock clojure/core.clj ─► Clojure compiler (AOT, direct link) ─► .class      │
 │ cohost facilities + Eve deftypes + app .cljc (:clj branches) ─► .class        │
 │                                  │                                             │
 │                                  ▼                                             │
 │  OWNED TEAVM FORK                                                              │
 │  bytecode parser (kept) ─► SSA IR + types, guards, frame states, effects,      │
 │                            Clojure-semantic recognisers (C6a)                  │
 │      analysis: fast class-hierarchy (today); saturating resumable solver       │
 │      only if 3a names a fact it needs (C2)                                     │
 │                                  ▼                                             │
 │   T1 optimizer: TeaVM passes + PGO guarded inlining (where V8 cannot),         │
 │   numeric specialization, PEA/box elimination, Clojure-semantic speculation    │
 │                                  ▼                                             │
 │   Wasm GC backend: open-world dispatch & type tests, locals clearing kept,     │
 │   try_table, loop chunking, memory 1 + atomics, no memory-0 allocator,         │
 │   host-neutral import surface (Node and wasmtime)                              │
 │                                  ▼                                             │
 │   wasm-opt (closed-world only over sealed types, if M5/M6 show a gain)         │
 │                                  ▼                                             │
 │   cohost boot over the AOT core, run on the image at build time ─► heap        │
 │   snapshot (data segments + generated loader) = the HEAD                       │
 │                                  ▼                                             │
 │   BASE IMAGE (wasm bytes + type/slot contract) ──────────► Eve code domain (CID-keyed atom)
 └──────────────────────────────────────────────────────────────────────────────┘
          ▲ training runs (instrumented T1) ─► profile values ─► Eve profile atom
 ═════════╪══════════ RUN TIME: one :clj body = one Module per process, one instance per worker ═════════
  worker k                                     worker j                     COMPILER BODY (wasm)
 ┌──────────────────────────────────────┐   ┌──────────────────────┐   ┌───────────────────────────┐
 │ instance of BASE Module              │   │ instance of BASE     │   │ TeaVM fork compiled to     │
 │  GC heap: Clojure objects (confined),│   │ ...                  │   │ Wasm GC; serves {:compile} │
 │   per-instance caches of shared      │   └──────────────────────┘   │ from a mailbox atom; writes│
 │   tables (Vars, protocols, classes)  │                              │ module CIDs to the index   │
 │  T1 code ─guard fail─► restart/T0    │◄── late-linked modules ──────┴───────────────────────────┘
 │  T0: interpreter, $Interp<C> objects │    (3a classes, T2 regions; same code-table version
 │  T2 regions at chunk/slot boundaries │     on every worker, keyed by an epoch word)
 │  ThreadUnsafeProfileEvents           │──publish immutable profile value──► Eve profile atom
 │  virtual threads on this instance    │
 │   (JSPI on Node; stack switching or  │
 │    selective coroutines on wasmtime) │
 │  memory 1 = Eve region (shared): ◄───┼── epoch words (code table, Var/protocol/class registries),
 │   loads, atomics, wait/notify        │   Eve atoms; same bytes in every instance, process, node
 └──────────────────────────────────────┘
          ▲ cohost: registry atom, mailbox atoms, thread table — all Eve atoms
          │ head = cohost-booted stock clojure.core (snapshotted); VS = the neck; #?(:vs)/#?(:lpy) reach other bodies
 ═════════╧══════════════════════════════════════════════════════════════════════════════════════════
  UNDER EVERYTHING: the engine. On V8: Liftoff → TurboFan, small-site call_ref speculation, optimized code shared
  per Module (§2.5). On wasmtime: Cranelift, no profile-guided speculation [read in doc: 03 §4.5].
```

### 3.2 Front end: bytecode → IR

- **What we keep.** TeaVM's bytecode parser and SSA construction stay as they are. They are correct on all of
  `clojure.core` plus spec, they split irreducible graphs, and they accept in-memory class bytes, which run-time
  `defineClass` needs [read in doc: 01 §8, citing parsing/Parser.java:90-121].
- **Why not another front end.** J2CL, Kotlin, Dart and Scala.js read source or their own IR, not JVM bytecode, which
  is what Clojure's compiler emits [read in doc: 08 §2].
- **Classes the front end must handle.** Clojure 1.12 emits class-file version 52. AOT `clojure.core` contains no
  `invokedynamic`. The only indy Clojure emits into user code is functional-interface adaptation, which TeaVM's
  `LambdaMetafactorySubstitutor` already rewrites [ran it: 04 §1; read in doc: 04, citing JCLPlugin.java:103-148].

### 3.3 IR: evolve TeaVM's SSA CFG (stage C6a, before C5)

We keep TeaVM's `Program`, an SSA control-flow graph with phis and e-SSA sigma nodes [read in doc: 01, citing
model/Program.java, model/util/PhiUpdater.java]. We add six things [inference, following 02 §7]:

1. **A per-value type lattice.** Today variables carry no type [read in doc: 01, citing model/Variable.java:18-23].
2. **Explicit effect ordering for loads and stores.** This lets GVN and LICM move loads; today neither moves any load
   [read in doc: 01, citing LoopInvariantAnalyzer.java:57-150].
3. **A `Guard` instruction that does not split the block** (the B3 `Check` design). It carries a frame state **in the
   coordinates its resume target reads** (TeaVM IR variables for T0, §3.7), per inlined frame, with Graal-style
   virtual-object entries for partially escape-analysed allocations, held monitors, and the enclosing handler of each
   inlined frame [cited: webkit.org/blog/5852; v8.dev/blog/maglev; read in doc: critique-feasibility.md R-6].
   **Cleared locals are recorded as null**; a frame state never keeps a value alive that Clojure's locals clearing
   dropped (otherwise deopt metadata reintroduces the lazy-seq leak).
4. **Profile annotations** on invokes, type checks and `Numbers` sites.
5. **A dependency set per compiled unit.** Each entry is a dependency kind (Var root, Var-not-thread-bound, protocol
   table, multimethod table, class-hierarchy leaf) and the epoch at which it was taken.
6. **A Clojure-semantic layer.** Recognisers lift bytecode idioms into IR operations: `Var.getRawRoot` + `checkcast IFn`
   + `invoke` becomes a var call; a `Numbers.add(Object,Object)` site becomes a numeric operation; a
   `KeywordLookupSite` thunk becomes a keyword lookup; a `__cached_class__` protocol site becomes a protocol call. jank
   built a Clojure-level SSA IR in about six weeks with one author [cited: jank-lang.org 2026-05-08]; jank's IR is
   built from source forms, ours from bytecode, so that figure does not transfer. Our effort is unknown until the C6a
   sizing prototype (§6, C6a) names the op set and times two or three passes [read in doc: 08:352]. Jolt's compiled
   Clojure semantics (1.29× geomean) are a source of recognisers to study [read in doc: critique-strategy.md, optional 1].

What we do not build:
- **A sea of nodes.** V8 left it in 2025 and halved compile time [cited: v8.dev/blog/leaving-the-sea-of-nodes].
- **A full e-graph.** Cranelift's aegraph bought about 2% runtime for 7–8% more compile time [cited:
  cfallin.org/blog/2026/04/09/aegraph]. An aegraph pass over pure operations is built in C11 only when a profile shows
  GVN/LICM misses (gate G11.4).

**Output structuring.** We keep TeaVM's decompiler from SSA to an AST to structured wasm for T1. Guard exits go in
out-of-line blocks at the end of the function [read in doc: 01, citing WasmGCMethodGenerator.java:340-352]. For T2 we
decide between that path and a stackifier emitted straight from the CFG once T2 exists (Ramsey, "Beyond Relooper", ICFP
2022) [cited: 02 §4].

### 3.4 The AOT optimizer (tier T1, the boot image)

T1 is the closed-world-plus-profile, whole-program build: the Leyden shape [cited: openjdk.org/jeps/483, /515, /544].

- **Analysis.** T1 runs on TeaVM's fast (class-hierarchy) analysis, as Stage 1 does. Profile-guided inlining gets
  receiver types from the profile, not from points-to analysis; that is HotSpot's design, and HotSpot has no
  whole-program points-to analysis [inference]. Closed-world devirtualization of `IFn` buys little: `IFn.invoke(Object)`
  has 917 targets [ran it: 01].
- **The saturating, resumable points-to solver** (GraalVM Native Image's saturation [cited: Wimmer et al., PLDI 2024,
  doi 10.1145/3656417]) moves to C2, where its consumer is resumable one-class compilation (3a). It is built only if
  (1) M17, the GraalVM Web Image spike, does not open a decision (§9), and (2) the 3a design names a fact fast analysis
  cannot give (gate G2.7). Why it would fit: TeaVM already has both halves, precise nodes and fast subtype nodes [read in
  doc: 01, citing FastDependencyAnalyzer.java:114-159].
- **Passes.** TeaVM's existing per-method passes stay, as the baseline every tier runs [read in doc: 01, citing
  vm/TeaVM.java:837-864]. On top of them:
  - profile-guided inlining with guards, **only where V8 cannot do it** (§3.12): callees over V8's 500-wire-byte limit;
    sites where inlining enables our own passes (numeric split, PEA, Var/protocol constants); sites whose target can
    differ between instances or change after warm-up (late-linked code, Var roots, protocol dispatch over run-time
    extenders) [read in doc: critique-feasibility.md R-3, R-9];
  - polymorphic inline caches from the profile at those sites;
  - numeric specialization (§4);
  - interprocedural partial escape analysis. Today's escape analysis treats every call argument as escaping [read in
    doc: 01, citing EscapeAnalysis.java:380-388].
  - **loop chunking** (§3.7 item 5) for every loop whose trip count is not provably small.
- **Speculation without deopt first.** Every T1 speculation is a guard whose failure edge calls the generic code and
  merges back. V8 measured guarded inlining alone at 1.19× and with deopt at 1.59× on Dart **micro**-benchmarks; on
  larger apps the same post reports about 1–8% (richards ~2%, SQLite ~1%, Flute ~8%, Sheets up to 7%) [cited:
  v8.dev/blog/wasm-speculative-optimizations, via critique-strategy.md S-6]. What resume deopt adds for Clojure is
  unknown until the residual row named in C7 is measured.
- **Post-link.** `wasm-opt`. The closed-world recipe (GUFA, TypeSSA/TypeMerging) assumes no new subtypes or writers
  [cited: Binaryen GC guidebook]. The base is open (C2), so closed-world passes may only touch types the base contract
  does not export (sealed: `clojure.lang` internals, JDK, Eve internals), never types a run-time class may extend
  (`IFn`, `ILookup`, `Counted`, protocol interfaces). The gain is unknown until M5 (bisect the trap) and M6 (measure the
  gain **with the C2 contract exported**). J2Wasm's 1.9× comes from truly closed programs [cited:
  v8.dev/blog/wasm-gc-porting] and is not a basis here.

### 3.5 Profile collection

- **Where the profile comes from.** An instrumented T1 build, run on a training workload: the cohost battery, the
  Clojure test suite, the application-scale benches (§6.0), plus representative mailbox traffic.
- **What it records:** receiver type-id per call site; operand classes per `Numbers` site; receiver class per `RT.*`
  site; keyword-site hit classes; Var-redefinition events; branch outcomes.
- **Context.** Profiles are keyed by calling context, i.e. the inlining path, not by bytecode alone. That is how the hot
  `reduce` and transducer loops become monomorphic: on HotSpot only the caller-cloned sites were profitable [ran it: 05
  §3.1].
- **Shape.** A per-instance `ThreadUnsafeProfileEvents` buffer with an append cursor, plus per-instance counters
  (tier-up, chunk, deopt). Both are per-thread mutable GC-heap state, never published, never in Eve memory — the
  operator's "memo tricks that are kept safe per thread" (§10). The buffer is folded into a fresh immutable value,
  published with `swap!` (`merge-with +`) into the Eve profile atom for the base CID, then dropped.
- **Live profiles for T2.** Live instances publish the same value shape, sampled at chunk boundaries (§3.7 item 5).
  Its overhead is recorded by gate G8.6.
- **Consumption.** A build or T2 compile consumes a profile snapshot by CID, so a build is reproducible from its inputs.
- **Shipping the profile to the engine.** The same profile is emitted as `metadata.code.call_targets` and
  `metadata.code.branch_hint` custom sections [cited: compilation-hints Overview; 03 §3.8], only if probe M19 shows V8
  (Node 24 `--experimental-wasm-compilation-hints`, or Node 26) honours them. We do not ship V8's testing-only PGO
  flags [ran it: 03 §3.8].

### 3.6 Run-time tiers

| Tier | What | Unit | Purpose |
|---|---|---|---|
| **T0** | An interpreter over TeaVM IR (TeaVM already has an IR interpreter, `model/Interpreter.java` [read in doc: 01]). It specialises per site (Truffle's lesson [cited: PLDI 2017]) with per-instance site state, and records profile events. Instances of run-time classes are `$Interp<C>` objects (below), so T0 needs **no module** | one class | Every `fn`/`deftype`/`eval` at run time; resume target for deopt (§3.7) |
| **3a** | One-class compile against the frozen base, emitting a late-linked module. Today's cost is 0.67 s per class [read in doc: TEAVM-STAGE1.md] | one class | Warm run-time classes. Built only with an expected delta from M7 and M21 (C2) |
| **T1** | The AOT boot image (§3.4) | whole program | All code known at build time: core, cohost facilities, Eve deftypes, app `:clj` branches |
| **T2** | Speculative optimizing compiler in the wasm compiler body. Compiles a **region** (a hot root plus copies of its hot callees) into a late-linked module | region | Hot run-time code; profile drift after start-up. Starts when M7 and M16 name it (C8) |
| **Engine** | V8 Liftoff → TurboFan; Cranelift on wasmtime | wasm function | Machine code; on V8, small-site speculation |

**T0's object model** [read in doc: critique-feasibility.md R-5; inference from the Wasm GC type system]. Wasm cannot
create struct types at run time without a module. So for each non-final base class C that run-time classes may extend
(`AFunction`, `RestFn`, `AFn`, `Object`, the `clojure.lang` abstract collections), the base pre-declares a subtype
`$Interp<C>`: C's fields, an extra-field `anyref` array, and a run-time class descriptor. Its VT slots point at
pre-compiled interpreter trampolines, one per signature. Casts to the run-time class itself are descriptor compares, not
`ref.cast`. AOT code sees a real `AFunction` with real funcref slots.

**Class lifetime.** Wasm has no API to unload a module or instance; only GC reachability [inference]. On the JVM each
top-level `eval` gets a fresh `DynamicClassLoader`, so its classes can be collected [inference from Clojure's loader
design]. Here: registry entries for top-level `eval` classes are weak in the instance (GC-heap `WeakRef`-free form: the
entry is held by the form's result object, not by the registry) or keyed to the evaluating form; promotion to 3a happens
only on hotness. Gate G2.6 holds memory flat under an eval loop.

Why both an interpreter and module emission: CheerpX, the .NET jiterpreter and CheerpJ each pair an interpreter with
fresh modules for hot code [cited: 08 §4]. Pure JVM interpreters sit 24–42× behind a native JVM [cited: Doppio PLDI
2014], so T0 must tier up.

Why the swap unit is a region, and why installs are uniform: after a slot swap on Node 22, the base loop ran 3.7×
slower and never recovered; V8 does not inline across instances [ran it: 03 §4.3; X1–X4]. Regions fix the code
**inside** them. Call edges **into** a late-linked region (an AOT `reduce` calling a run-time fn) are sites whose target
can change after warm-up; §3.12's design rule governs them.

### 3.7 Deoptimization on wasm

Wasm has no code patching, no stack walking and no jump into the middle of a frame. Our mechanisms [inference, from 02
§3, 03 §6 and critique-feasibility.md R-2, R-6]:

1. **Restart deopt** (built first, C7). Guards sit before the region's first side effect. On failure the code does a
   `return_call_ref` to the generic entry with the original arguments. No frame state is needed. Valid at region entry,
   where no handler is active [read in doc: critique-feasibility.md §2].
2. **Resume deopt** (C7, built when its residual row is above the floor). The resume target is **T0 interpreting the
   method's IR**, rebuilt from the frame state. This needs T0 to interpret AOT methods, so the image carries the IR of
   every method that contains a resume-requiring guard (not all of AOT), plus (class, method) → funcref and
   (class, field) → accessor tables for what they touch. The alternative, a second unspeculated compiled version per
   speculated method with a resume dispatch, roughly doubles those methods' code [inference]. C7 picks the smaller of
   the two by measured image delta (G7.7).
   - **Inlined frames.** A tail call discards the frame that would continue the outer frames, so the deopt stub makes an
     ordinary `call` to each inner resume entry, innermost first, and `return_call_ref`s the outermost with the inner
     result.
   - **Handlers and monitors.** Each inner resume `call` is wrapped in a `try_table` that routes to the outer frame's
     handler resume point; frame states carry held monitors.
   - The Deoptless design says the continuation may itself be optimized code [cited: arXiv 2203.02340].
3. **Invalidation of running activations.** An epoch check — an `i32.atomic.load` of a word in **memory 1**, compared
   with the instance's last-applied value — at loop chunk boundaries and after calls that can break an assumption. It
   is a guard, not a scan, so it does not conflict with the memory law's ban on liveness scans [inference]. In Clojure
   nearly every non-inlined `IFn` call can `eval`, `defn` or `extend`, so the post-call form is measured (M11) at
   `reduce`/transducer call density.
4. **Not-entrant.** A `struct.set` on a VT slot, or a `global.set` on a funcref global, per instance [ran it: 03 §4.3,
   0.32 ms install]. Only slots of swappable roots are `mut`; all others are immutable (C4), so V8 and Binaryen can
   propagate them. Every instance of a Module applies the same code-table version (§3.10).
5. **No frame-transfer OSR: loop chunking instead.** V8 has no wasm OSR, and tier-up applies only to the next call
   [ran it: X5; cited: v8.dev/docs/wasm-compilation-pipeline]. A one-way call into a fresh module would run that module
   in Liftoff too. So every loop whose trip count is not provably small is emitted as a driver calling a separate
   `run_chunk(state…)` function every N iterations; the chunk function is called repeatedly, so V8 tiers it up. "OSR"
   becomes: the next chunk call goes through a swappable slot. N and the chunking cost are measured first (M20). We
   track `metadata.code.compilation_priority` (compilation hints, flagged [cited: 03 §3.8]) but do not depend on it.
6. **Deopt-loop cap per region.** After the cap, recompile without that speculation. The count is per instance; the
   recompile decision is published to the code index (an Eve atom value), so all instances converge. V8's cap is 10 in
   `main`'s flags [read in doc: 03, citing flag-definitions.h:2188] and 50 on Node 24 [ran it: plan].
7. **Deopt stress mode** (C7). A build flag fails every Nth guard and fires every epoch check; the conformance suite
   runs under it.

I found no published system that does guest-level speculation with user-space deopt on Wasm GC [read in doc: 03 §6.3].
This is novel engineering, not a known recipe; R8 prototypes it.

### 3.8 Runtime: GC, threads, memories, hosts

- **GC.** The engine's Wasm GC owns Clojure objects. Eve owns its slab and reclaims it only by its RCU retire walk. The
  JDK's collector work does not apply [read in doc: 04 §2.12].
- **Memories.**
  - **Memory 0 (TeaVM's private linear memory) and its `Heap` allocator are removed** (C1). The allocator has an
    intrusive free list [read in source: Heap.java:227-256 via critique-alignment.md §3; read in doc: 01], its frees are
    triggered by a JS finalization registry [read in doc: critique-alignment.md §3, citing TByteBuffer.java:52-61], and
    rule 12 covers every allocator in our tree. Its only Wasm GC user is `ByteBuffer.allocateDirect`; direct buffers are
    backed by GC byte arrays, or by Eve blocks built through Eve's builders.
  - Memory 1 is Eve's region: imported and shared [read in doc: 06 §1.2].
- **Threads.**
  - **Parallel threads are instances.** One compiled `WebAssembly.Module` is shared across workers, with one instance
    per worker. Loading from the shared Module takes 84–105 ms, against 254–270 ms from bytes [ran it: 06 §3.2]. V8
    shares optimized code and its speculation per Module across those workers [ran it: X4] — §3.12's design rule.
  - **Shared memory works.** Atomics, CAS and wait/notify on a shared memory 1 work across Wasm GC instances on Node 22
    [ran it: 06 M1].
  - **Virtual threads are continuations inside one instance**, parked on cohost's pump. On Node: JSPI (on by default in
    24.22.1 [ran it: X6]). JSPI cannot park under a JS frame [ran it: X6], so no park point may be reachable under a JS
    frame (C10 rule). On wasmtime: stack switching (Tier 3, x86_64 Linux [read in doc: 03 §3]) or a selective coroutine
    transform limited to park-reachable methods; M23 picks one.
  - **No shared GC objects.** WasmGC objects stay thread-confined until shared-everything threads ships (Phase 1
    [cited: WebAssembly/proposals README]; flag `--experimental-wasm-shared` on Node 24 [ran it: plan]). §3.13 is the
    state model this forces.
- **Hosts.** The body runs on Node (V8) and on wasmtime with a non-JS embedder (Python, per the 2026-10-12 ruling). The
  host surface is §3.14.

### 3.9 Eve as the data backend

- **How "eve data backend" is read.** Eve holds every piece of **shared** state: the runtime tables of §3.13, cohost's
  atoms, the code and profile stores, and every value that crosses an instance. Clojure values private to one instance
  stay GC-heap objects. Basis: Eve map get is 0.40–0.45 µs on HotSpot against 34 ns for a stock map [read in doc:
  eve/doc/jvm-heap-grade/STEP3-REPORT.md, via 06], and report 06 §3.1 argues the same split. The reading is revisited if
  G9.2 (Eve get ≤ 0.45 µs on the TeaVM body) is met **and** an Eve-resident workload row in the scoreboard comes within
  the noise floor of its GC-heap twin; then more state can live in Eve by default. CLAUDE.md rule 11 ("New data
  structures should be slab-resident if they need to be visible cross-thread") is honoured by §3.13: everything
  cross-thread is in Eve.
- **Eve collections are already Clojure collections.** `EveHashMap` and its siblings implement `clojure.lang`
  interfaces over slab blocks [read in doc: 06, citing eve/src/eve/map.cljc:1082-1248]. They are AOT-compiled into the
  image and treated by the compiler as first-class types.
- **Region access in two steps:**
  - **Stage A** is an `eve.region` import group. TeaVM honours `@Import` on Wasm GC [read in doc: 06, citing
    WasmGCMethodGenerator.java:557]. Cost: 9.8–11.5 ns per load [ran it: 06 M2].
  - **Stage B** is direct memory-1 loads and `0xFE` atomics. It needs a memory index and atomic expressions added to
    the fork's emitter [read in doc: 06, citing WasmLoadInt32.java:20-35; WasmBinaryRenderer.java:170-190]. Loads drop to
    0.6–1.4 ns [ran it: 06 M1].
- **Compiler intrinsics for Eve, E1–E6** (renamed from 06's C1–C6 to avoid colliding with stage names) [inference: 06
  §2.4]: E1 constant-offset reads; E2 inline decode of slab-qualified offsets; E3 compile-time hashing of literal keys;
  E4 type-id-byte guards used as hidden classes; E5 pin-region inference in place of deref materialization; E6 an
  inline `swap!` whose retire walk is VSv1's `collectRetireOffsets`, exactly.
- **The target** is Eve's own HotSpot numbers: map get at 0.40–0.45 µs [read in doc: STEP3-REPORT].

### 3.10 Code cache and profile store in Eve

- **The index.** A content-addressed index in an Eve `:disk`-tier code domain: `{cid {:kind … :inputs … :bytes <ref>}}`.
- **Keys.** Each key is SHA-256 over the artifact's inputs: the base image (jars, cohost/Eve pins, fork commit, flags,
  profile CID); a late-linked class module (base CID + class bytes); an optimized region module (base CID, root, profile
  snapshot CID, assumption set); a `:clj` branch fn (form + locals).
- **Where the bytes live.** Byte-array values in the domain on disk; net atoms across nodes, with blobs direct and
  SHA-256-checked [read in doc: 06 §4.1].
- **How bytes cross processes.** Node 22 cannot serialize compiled modules (`v8.serialize(Module)` gives 2 bytes), so
  the cache holds wasm bytes and each process compiles once [ran it: 06 §3.2].
- **Installing code is uniform across workers.** The code table has a version, held as an epoch word in memory 1. An
  instance that reads a newer version applies the whole table (instantiate new modules, swap its slots) before running
  further code past the check. Divergent slot contents across workers are a defect [read in doc: critique-feasibility.md
  R-3].
- **Eviction.** Dropping index entries is a `swap!` on the code domain; the retire walk reclaims the descriptors, and the
  freed blocks' space is reused (a free clears the bitmap bit; only the bytes are left unscrubbed [read in source:
  vs/docs/memory-model.md:51-53]). Gate G3.8 confirms reuse after the flush.

### 3.11 How core.clj and cohost sit on it

- **The head is cohost's booted stock `clojure.core`.** Stock `core.clj` is AOT-compiled by Clojure's own compiler, and
  cohost's boot (`cohost.core` evaluated over the host's core [read in doc: 05, citing cohost/boot.cljc:1-11]) **runs at
  build time on the image itself** (T0 handles the evals), and its result is captured in the heap snapshot (C3). The
  `:clj` body therefore runs the same cohost version and code as every other body, as the operator asked
  ("clojure/cohost/clojure/javabox/wasm, and just use the cohost reference jvm target" [read in doc:
  RULING-DEFAULT-FLOW.md]). Gate G3.6 holds the result equal to cohost-from-source on the stock JVM.
- **cohost's facilities are AOT-compiled into the image**: the atom layer, thread layer, `cohost.bodies` and the registry
  atom. The AOT `Eduction` defect (§2.3) is fixed in C1 first.
- **Atoms are two-tier (§3.13)**, wired to cohost's seat factory and its `:eve-value?` predicate [read in doc: 06 §1].
  This fixes bank 19's half-engaged atom seam [read in doc: 06 §1.2(g)].
- **`#?(:clj)` branches are compiled at build time** and addressed by content ID. The mailbox gains
  `{:cid … :args}`/`{:var sym :args}` requests beside `{:form …}`. Form-text `eval` goes through T0 (C2).
- **VS is the neck.** Co-resident bodies on one thread share cohost state (Eve atoms) and memory (memory 1). Sharing
  cohost **code** across languages on one thread (06 §3.4 level 3: one copy of the mailbox, scheduler and atom layer)
  is a C10 deliverable with gate G10.6 and measurement M22.

### 3.12 What the engine does vs what we do

**Design rule** [ran it: X1–X4; read in doc: critique-feasibility.md R-3]: *engine speculation is per Module and
process-wide. Never leave to V8 a call site whose target can differ between instances or change after warm-up.* Such
sites are slot calls into late-linked code, Var-root calls, and protocol dispatch over run-time extenders. At them our
compiler either inlines statically (regions, guarded inlining) or dispatches through a form V8 does not speculate on;
which form is picked by M16 (`call_indirect`, not inlined on Node 22, measured 34 ms vs a stale `call_ref` at 23 ms in
03 §4.3 and X1).

| Concern | Engine (V8) | Engine (wasmtime) | Us |
|---|---|---|---|
| Register allocation, instruction selection, loop unroll/peel | ✓ | ✓ | — |
| Small-callee inlining at monomorphic / ≤4-way `call_ref` sites (≤500 wire bytes), **stable targets only** | ✓ [read in doc: 03, citing flag-definitions.h:2245-2257] | ✗ [read in doc: 03 §4.5] | ✓ on wasmtime (C11); ✓ on V8 for unstable targets (rule above) |
| Cast cleanup after a dominating `ref.test`; GC-aware load elimination | ✓ [read in doc: 03 §4.2] | partly [read in doc: 03 §4.5] | — |
| Large-body inlining, cross-module/instance inlining | ✗ [cited: V8 blog] | ✗ | ✓ |
| Class-hierarchy / Var / protocol / multimethod devirtualization | ✗ (sees only `call_ref`s) | ✗ | ✓ |
| Scalar replacement, unboxing, Clojure numeric specialization | ✗ (wasm escape analysis only deletes write-only allocations [read in doc: 03, citing wasm-escape-analysis.cc:16-50]) | ✗ | ✓ |
| Speculation on Clojure semantics, with invalidation | ✗ | ✗ | ✓ |
| Tier-up of a long loop entered once | ✗ (no OSR [ran it: X5]) | n/a (AOT) | ✓ loop chunking |
| Wasm deopt | V8 ≥ 13.7 by default; flag on 13.6 | ✗ | our own guards and resume entries regardless |

### 3.13 The instance model of Clojure state (new)

Every Wasm GC object lives in one instance (§3.8). Clojure's shared mutable state therefore needs an explicit home.
[read in doc: critique-feasibility.md R-1; critique-alignment.md §1; inference for the design.]

| State | Where it lives | How other instances observe it |
|---|---|---|
| Namespace mappings, Var roots | An Eve registry atom, `{ns {sym entry}}`: a data root is an Eve value; a fn root is `{class-name/code CID, captured Eve values}` (06 §4.4's registry shape [read in doc: 06]). Each instance holds a cache: its own `Namespace`/`Var` objects | A redefinition `swap!`s the registry and bumps the registry epoch word in memory 1. Non-direct-linked var derefs (`Var.getRawRoot` path) check the word (one atomic load) and, when it moved, run "apply pending deltas": re-read the registry, rebind the instance's Var objects, late-link new classes. Direct-linked callers do not see redefinition, as on the JVM |
| Var root whose value is not Eve-representable (a closure over a Java object, an infinite lazy seq) | the defining instance only; the registry entry is marked instance-local | another instance calling it gets a defined error naming the Var (decision D3), never a silent copy |
| Thread bindings (`binding`) | the virtual thread's binding frame, in its instance | conveyed with the continuation; `future`/`pmap` on the same instance convey as on the JVM |
| Protocol impl tables, `MultiFn` method tables and hierarchy | Eve registry atom (class name / dispatch value → impl class name or code CID), instance caches | same epoch-word mechanism; `extend`/`defmethod` bump it |
| Run-time class table | Eve atom: class name → code CID (C2) | instances late-link on first use, or T0-interpret |
| Keyword/symbol intern table | per instance, GC heap, JS-free (O17); keywords cross instances by value (Eve encoding) | identity holds within an instance; equality across instances is by name [inference] |
| `Atom` | **two-tier**: an instance-local GC atom by default; Eve-backed when the atom is shared (created through cohost's API or captured by a cross-worker closure) **and** its value is an Eve value (`:eve-value?`) | Eve atoms by Eve's CAS; storing a non-Eve value into a shared atom is a defined error, not a copy |
| `Delay`, `LazySeq`, `promise`, `volatile!`, transients, Java mutable objects | the creating instance | they never cross. `future`/`agent`/`pmap` default to **virtual threads on the submitting instance**, which keeps identity and run-at-most-once. A closure goes to another worker only when every capture is an Eve value and the call is marked parallel (`pmap` over Eve data) — decision D3 |
| `Agent` | its actions run as virtual threads on the creating instance; the agent's state is an atom (two-tier rule) | as Atom |

Gates: G1.14 (define on worker A, observe on worker B), G1.15 (atom swap! cost), G7.1 (cross-worker redefinition
against running loops).

### 3.14 Host surface: Node and wasmtime

- **The body runs on both cohost hosts.** Applied from the standing rulings (§1); not an open decision.
- **Import inventory (C1).** Each of the 51 imports is classified as a byte mover (console bytes out, clock, file I/O)
  or computation. Computation moves into the module: the keyword intern table, math, console encoding, string
  operations on the non-`wasm:js-string` path. What remains is a named, WASI-shapeable import group per host
  capability, each with a defined failure where absent.
- **Strings.** `wasm:js-string` builtins stay the Node fast path; the module carries an in-module string path for
  wasmtime. Which is default per host is set by the C1 bench rows.
- **Continuations.** JSPI on Node; stack switching or selective coroutines on wasmtime (M23).
- **Speculation on wasmtime is ours** (Cranelift does none [read in doc: 03 §4.5]): a committed C11 deliverable.
- Gate G1.9: the image runs bench2 under wasmtime with a non-JS embedder.

---

## 4. Optimization catalogue

"Static" means AOT, closed world plus a training profile (Leyden-style), with guards whose slow path calls generic code.
"Speculative" means at run time, with dependencies and deopt. Priorities: P0 = core of the plan, P1 = needed for
correctness or integration, P2 = measured win after P0/P1, P3 = built in C11, behind an engine flag where the engine
feature has not shipped. Every row has a stage and a gate.

| # | Technique | Clojure cost it removes (measured basis) | Static / speculative | Priority | Stage (gate) |
|---|---|---|---|---|---|
| O1 | **Keep locals clearing** (emit the `ref.null` stores) | Lazy-seq head retention; GC 42–72%; reduce 168.5 → ≤ 94.0, str 59.3 → ≤ 23.1 ms upper bound [ran it: 07 §4.3, §5.1] | static | **P0** | C0 (G0.2) |
| O2 | **Box elimination + per-site `Numbers` specialization**: operand profile → `i64` fast path with overflow check; generic path out of line | `fib-boxed` 20.2×; boxing + `Numbers.ops` 26–60% of self time in numeric rows [ran it: 05 §2.2; 07 §2.1] | static split → speculative with deopt | **P0** | C5 (G5.1), C6b (G6.4) |
| O3 | **Profile-guided guarded inlining and inline caches**, restricted to callees > 500 wire bytes, sites that enable our own passes, and sites with unstable targets (§3.12); context-sensitive profiles; `reduce`/transducer loop cloning | HotSpot loses 1.3–6.7× without the type profile; TeaVM transducers 8.0×, slower than lazy seqs [ran it: 05] | static + speculative | **P0** | C5 (G5.2, G5.3, G5.5) |
| O4 | **Partial escape analysis** (interprocedural, virtual objects in frame states): varargs `ArraySeq`, boxes, closures, `MapEntry` | `call-restfn` 9.2×; HotSpot no-EA 2.9× [ran it: 05] | static, then speculative | **P0** | C6b (G6.1–G6.3) |
| O5 | **Var-root constant speculation** with a `bindRoot` dependency; "not thread-bound" for dynamic vars | `redef-var-call` 14.8× (TeaVM), 6.7× (HotSpot, no profile) [ran it: 05] | speculative | **P0** | C7 (G7.2) |
| O6 | **Cheap type tests**: interface `instanceof` inline (no call); `getClass()==C` as an exact `ref.test`, no `Class` object | `@isSupertypes`, `teavm@classObject`, `RT.longCast` 23% in 4 of 7 profiles [ran it: 05 §2.2] | static | **P0** | C0 (G0.6) |
| O7 | **Array lowering**: `clone`/`arraycopy` → `array.copy`; single-object arrays | `PersistentVector.cons` 41–69.5% self; `clone` 18–26% of hash-map [ran it: 05, 07] | static | **P0** | C0 (G0.7) |
| O8 | **Heap snapshot** of the post-boot head (core + cohost boot), loaded from data segments by a generated loader | ~230 ms ns init; 11,569 `RT.keyword` + 3,331 `RT.var` calls in core `<clinit>`s [ran it: 05 §3.15] | static | **P0** | C3 (G3.1, G3.5, G3.6) |
| O9 | **Class-hierarchy leaf facts with invalidation** (a run-time `deftype` implementing `Counted` breaks a closed-world fact) | correctness under run-time classes | speculative | **P1** | C7 (G7.1) |
| O10 | **Protocol and multimethod tables as speculated constants** (`extend`/`defmethod` dependencies); closed polymorphic inline cache over known extenders | protocol rows 3.7–4.6×; multimethod 2.6× [ran it: 05] | static + speculative | **P1** | C5, C7 (G7.8) |
| O11 | **Keyword-site constant folding**; shape speculation on literal maps | `kw-invoke` 3.7× [ran it: 05] | static + speculative | **P1** | C5, C7 (G7.8) |
| O12 | **`satisfies?` memo per (protocol, class)**: a per-instance GC-heap memo map, invalidated with the protocol epoch | ~4.7 µs/call, uncached upstream (CLJ-1814) [ran it: 05 §3.6] | static + invalidation | **P2** | C7 (G7.8) |
| O13 | **Reflection**: fix the `<clinit>` crash; then a reflection inline cache | ~130× on the JVM row; crash on TeaVM [ran it: 05 §3.14] | static + speculative | **P1** crash / **P2** IC | C0 (G0.4), C5 (G5.7) |
| O14 | **RestFn arity specialization** (fold `getRequiredArity()` per site) | `call-restfn`, `apply-restfn` [ran it: 05] | static | **P1** | C6b (G6.1) |
| O15 | **Transient ownership-check hoisting** out of loops | `transient-conj` 5.8× [ran it: 05] | static | **P2** | C6b (G6.5) |
| O16 | **Module shape**: fold `@caller` thunks; drop init checks for build-time-initialized classes; `final` only on `ACC_FINAL` classes (never on closed-world leaves, which run-time classes may extend); immutable VT slots except swappable roots; split `teavm@initializer` (309,300 WAT lines) | code size, compile time, eager pre-compile (`--no-liftoff` never reached `main`) [ran it: 07 §3, §7]; 158 of 158 `$VT<RestFn>` fields `mut` [ran it: X9] | static | **P1** (initializer split) / **P2** | C3 (G3.3), C4 (G4.7) |
| O17 | **Classlib fixes**: `Long` cache; JS-free keyword intern table; hash spreading in the concurrent map; sort without boxed compare | `Long.valueOf` 13–31%; CHM + `WeakRef` 34% of hash-map; `Arrays.sort` 32% [ran it: 07 §5.3] | static (library) | **P0** | C0 (G0.5) |
| O18 | **Binaryen closed-world passes over sealed types only** | gain unknown until M5 + M6 with the contract exported; 07's O3/-tnh within noise [ran it: 07] | static | **P1** if M6 shows a gain above the floor; else removed | C4 (G4.4) |
| O19 | **Eve intrinsics E1–E6** | Eve get 0.40–0.45 µs vs 34 ns stock; deref 54–65 µs [read in doc: STEP3-REPORT] | static + guard | **P1** | C9 (G9.1–G9.4) |
| O20 | **Loop chunking** (replaces OSR) for T1, 3a, T0-hot loops and T2 | a call entered once stays at Liftoff speed, 6.6–7.0× slow [ran it: X5] | static code shape | **P0** | C4 (G4.6), C8 (G8.4) |
| O21 | **Branch hints / `call_targets` sections** from the profile | feeds V8's own inliner [cited: compilation hints]; honoured or not is unknown until M19 | static | **P2** | C5 (G5.8) |
| O22 | **Custom descriptors** (vtable as descriptor, removes a field and a cast) | per-object field; casts measured ~0 CPU [ran it: 07] | static | **P3**, flag-gated (`--experimental-wasm-custom-descriptors` on Node 24 [ran it: plan]) | C11 (G11.2) |
| O23 | **`i31ref` small-Long tagging** | jank got 5× from pointer tagging [cited: 08 §5.1]; one-row probe M24 in C6b decides whether it moves earlier | static | **P2** | C6b probe (M24), C11 (G11.3) |
| O24 | **Auto-vectorization** of primitive-array loops → `v128`, and the Vector API mapped onto it | nothing in `clojure.core`; Eve tensors [read in doc: 04 §2.7] | static | **P3** | C11 (G11.5) |
| O25 | **aegraph mid-end** for pure operations | ~2% runtime for 7–8% compile time on Cranelift [cited] | static | **P3** | C11 (G11.4) |
| O26 | **Non-V8 call-target speculation layer** (per-site IC + guarded inlining driven by our profile) | wasmtime has none [read in doc: 03 §4.5] | static + speculative | **P1** for the wasmtime host | C11 (G11.6) |

What is deliberately not a priority:
- Closed-world class-hierarchy devirtualization of `IFn`. `IFn.invoke(Object)` has 917 targets [ran it: 01], and
  HotSpot's gain comes from the type profile [ran it: 05].
- Duplicating V8's per-site `call_ref` speculation at **stable** sites on V8. On one instance with no late-linked code,
  V8 inlined 16,807 sites as monomorphic against 194 polymorphic, on two workloads [ran it: 07 §4.2]. Whether that
  holds in the cohost topology is M16's question.

---

## 5. JVM feature roadmap (from report 04)

Every row has a stage and a gate. Where the engine feature has not shipped by default, the row is built behind the
engine flag (Node 24 or wasmtime) and measured, not parked.

| Feature (JEP lineage) | What it becomes here | Priority | Stage (gate) |
|---|---|---|---|
| Leyden heap archive (483/516) | Post-boot heap snapshot as data segments plus a generated loader; sequential-load shape (JEP 516) | **P0** | C3 (G3.1, G3.5) |
| Leyden training profiles / AOT code (515/544) | Instrumented T1 → profile atom → PGO T1; T2 regenerates when the workload changes | **P0** | C5 (G5.4), C8 (G8.6) |
| invokedynamic *idea* (MutableCallSite/SwitchPoint; Lazy Constants 502→526→531; "final means final" 500) | Var-root epochs, inline caches at Clojure's own sites, trusted `final` fields as immutable struct fields | **P0** | C5–C7 (G7.2, G4.7) |
| Valhalla value objects (401) | Boxes treated as identity-free → scalar replacement, box elimination; `i31` option | **P0** (EA) / **P2** (i31) | C6b (G6.4), C11 (G11.3) |
| Strict field init (539) | Same invariant as Eve's builder law; verify Eve deftype constructors write every field | **P1** | C9 (G9.5) |
| Loom continuations (444/491) | Continuation intrinsic: JSPI on Node; stack switching or selective coroutines on wasmtime. Monitors, `ReentrantLock` slow paths, `park`, `wait` suspend to cohost's pump | **P1** | C10 (G10.2, G10.4) |
| Scoped values (506) | Clojure binding frames ride the continuation; O(1) conveyance into `future`/`pmap` | **P1** | C10 (G10.1) |
| Panama MemorySegment (454), **without Arenas** | Memory-1 views of Eve blocks; lifetime = epoch pin; allocation only through Eve builders | **P1** | C9 (G9.6) |
| FI adapter (indy + LambdaMetafactory) in run-time classes | Same substitutor in 3a; `FnInvokers` adapter in T0 | **P1** | C2 (G2.4) |
| CDS-style sharing | One `Module` per process shared by workers; read-only Eve domains for snapshot data | **P1** | C3 (G3.2) |
| JFR-style training profiler (509/518/520) | Instrumented build + cooperative sampling at chunk boundaries and calls; profiling tools (wasm → Clojure fn/line map, inlining/deopt traces, IR dumps) | **P1** | C5 (G5.9) |
| Compact headers (450/519/534) | Drop TeaVM's per-object monitor field; side table for identity hash and monitors | **P2** | C4 (G4.8) |
| Hidden-class semantics (371) | Run-time classes without a global name entry unless looked up by name | **P2** | C2 (G2.6) |
| CHA with invalidation (sealed lineage) | Dependency kind (e) | **P2** | C7 (G7.1) |
| Truffle/Espresso design | Self-specializing T0 | **P2** | C2 (G2.2) |
| General MethodHandle runtime | `MethodHandles.Lookup`, `invoke`/`invokeExact`, `MethodType` over the class-by-name table. Named consumer: Java libraries called from `:clj` branches | **P2** | C2 (G2.8) |
| Amber (records, sealed, pattern switch), condy, flexible constructors (513) | Classlib + front-end support; TeaVM already substitutes `ObjectMethods`/`SwitchBootstraps` [read in doc: 04] | **P2** | C1 (G1.16) |
| Class-File API (484) | The reader 3a uses on run-time class bytes, if 3a is built; else T0's class reader | **P3** | C2 (G2.9) |
| Structured concurrency (543) | `StructuredTaskScope` over cohost virtual threads; Eve's `eve.thread` task groups | **P3** | C10 (G10.7) |
| Vector API → SIMD (508/529/537) | Incubator API calls lowered to `v128` where shapes fit; auto-vectorizer | **P3** | C11 (G11.5) |
| JDK GC work (ZGC, Shenandoah, G1, sizing) | Not applicable: the engine owns Wasm GC, Eve owns retire | N/A | — |

Facts behind the roadmap: Clojure 1.12.0 targets Java 8 class files (major version 52); there are 9 `invokedynamic`
sites in the whole jar, all javac lambdas inside the compiler; Clojure uses no records, sealed classes, condy, Vector API
or FFM [ran it: 04 §1]. Rows Clojure itself never uses (Amber, MethodHandles, Vector API) are reached by Java libraries
that `:clj` branches call.

---

## 6. Stages, in dependency order

Stage names are **C0–C11** (compiler stages), so they do not collide with Stage 1/2/3 of TEAVM-PLAN.

### 6.0 The scoreboard

The operator's scoreboard is the TeaVM/HotSpot ratio. It is published at the end of every stage, with the residual
profile that names the next stage (checkpoint, §6.3).

| After | 8-row bench2 geomean (worst row) | hp geomean (worst row) | Expected delta, with basis |
|---|---|---|---|
| today | **2.947×** (6.26× reduce on 07's baseline; 5.65× str) | **4.56×** over 32 rows (20.2× fib-boxed; reflective-call crashes) | — [computed: §2.2] |
| C0 | **5.06×** (worst fib-25 ~27.8×; PROVISIONAL, operator ruling 23:36 ET, bank 48) | **3.76×** over 32 rows (worst fib-boxed-30 ~27.1×; same ruling) | G0.8 provisional ballpark from existing runs (bench2 5.01–5.17× across #397 s1/s2; hp from #397 s1, 32 rows). The 2.02× upper bound previously stated here was computed on the old mixed baselines and is still to be recomputed on this JVM column after remaining C0 work (G0.2). |
| C1 | measured | measured | ~0 on speed by design (correctness, host surface); G1.15 holds atom swap! within the floor |
| C3 | start-up row | — | start-up: unknown until M13 |
| C4 | measured | measured | unknown until M3 (fresh profile after C0) names the remaining static terms |
| C5 | measured | measured | type-profile rows: HotSpot's no-type-profile column bounds what HotSpot gets from it, 1.3–6.7× [ran it: 05 §2.1]; ours unknown until C5 |
| C6b | measured | measured | EA rows: HotSpot's no-EA column, up to 2.9× [ran it: 05]; `fib-boxed` target boxed/prim ≤ 2.2 |
| C7 | measured | measured | `redef-var-call` 14.8× → ≤ 2.5× (G7.2) |
| C8 | run-time-defined rows | — | unknown until M7 (share of run-time code) and M16 |
| C11 | ≤ 1.0, no row > 2.0 | ≤ 1.0, no row > 2.0 | the operator's bar; the best managed-language Wasm backends sit about 1.4× of their native compilers [cited: Serrano & Findler, MPLR 2025] — context, not a ceiling |

**Re-baseline note, 2026-11-10 ~6:30 PM ET, confirmed PROVISIONAL-PASS 23:36 ET (operator ruling, bank 48):** the "today" row above (2.947× / 4.56×) was computed against §2.2's JVM column, which was JIT-cold (best-of-3, no warm-up). The new instrument (warmed, scaled JVM reps) ballpark is bench2 **5.06×** (5.01–5.17 across #397 s1/s2; s1 was 5.005× over 8 rows, worst fib-25 31.52× in s1 and ~27.8× across takes) and hp **3.76×** over 32 rows (#397 s1 3.755×, worst fib-boxed-30 27.14×). The move is the JVM column, not a TeaVM regression: per-kernel-unit TeaVM ms are equal or faster than §2.2 on all 8 rows, the JVM's are 1.1–17× faster [computed from session 1's scoreboard]. The C0 row of this table now holds that ballpark as G0.8 provisional. The 2.02× upper bound was computed on the old mixed baselines and is to be recomputed on the new JVM column after remaining C0 work. Formal three-session CI close is refinement only (#438 sessions pending). Session 1 itself failed the formal G0.1 CI bar on 7 row-seats (harness causes; fix at 0079feffd6 on lane-m/teavm-g01-harness).

Application-scale rows join the scoreboard in C0 and count in G11: the Clojure test suite's run time, a JSON/EDN
parse-and-transform workload, cohost's battery timed, and the Eve hotpath. Micro and app results diverge: V8's deopt
work gave 1.59× on micro-benchmarks and 1–8% on apps [cited: v8.dev/blog/wasm-speculative-optimizations].

### 6.1 Bench protocol and the instrument

- **C0 replaces today's instrument** (25–46% floor [ran it: 07 §1]) before any gate relies on it:
  - pinned CPUs (`taskset`), more processes, a reported 95% confidence interval (median of many runs, not best-of);
  - workloads lengthened until each row runs long enough to measure (atom-swap at 1.4–1.8 ms and fib at 7.6–16.4 ms are
    too short today [read in doc: critique-alignment.md §7]);
  - instruction-count and allocation-count metrics (M12) beside wall time;
  - a quiet-box requirement: a banked `load1` < 5 [read in doc: IMPL-PLAN.md §5].
- **The floor bar (G0.1):** every row's 95% CI half-width ≤ 10% of its median. Basis: the smallest HotSpot ablation
  report 05 treats as material is 1.3× [ran it: 05 §2.1], a 30% change, three times the bar [computed].
- **Every gate threshold below is stated against the C0 floor.** "Within the floor" means inside the row's CI.
- **HotSpot reference configuration (operator-approved 2026-11-10, 7:31 PM ET: "-XX:-BackgroundCompilation … OK"):** the G0.1 JVM seat is warm HotSpot (Java 21) with synchronous JIT, `-XX:-BackgroundCompilation`, set through the harness's `HARNESS_JVM_FLAGS` and recorded in the PIN line and every results.json. Basis: hp `boxed-double-+` on the JVM seat reads two JIT-outcome clusters per process (~8.3 vs ~11.5 ms) that no row length or process count removes [read in: #419 smoke, half_pct 15.91]. Conditional on #422's gates: the flag is adopted only if the control reproduces the split and both flagged runs read ≤ 10%, and it must not move `fib-25`'s JVM median by more than 10% against the default-flag control (17.46 ms); any other outcome returns to the operator. **#422 result (2026-11-10, 7:38 PM ET): ADOPTED.** Control A1/A2 showed the split (A2 half_pct 12.08), flagged B1 8.67 / B2 1.40, `fib-25` JVM 17.47 ms against 17.46 control (0.06% shift). G0.1 itself is not yet passed (see STATUS Bank 37).
- **Start-up and worker-start figures are cold medians of ≥ 3** [read in doc: IMPL-PLAN.md §5].
- Ratios are against warm HotSpot (Java 21) on this box, in the same session. Every result records tree (branch +
  commit), tool versions (Node, wasmtime, Java, binaryen) and load average.
- **One build per unit** (CLAUDE.md rule 22): any gate that needs a GUFA run (473.6 s) or a precise-analysis build
  (~300 s) [ran it: 07] writes its change list first.
- **Correctness instruments (all from C0 on):** the Clojure 1.12 test suite as a conformance gate, pass list banked and
  compared with the JVM's; differential fuzzing (random typed Clojure expressions: numeric contagion, nil, protocol
  extenders, redefs) against the JVM seat from C5; deopt stress mode from C7; a local regression gate run before every
  landing (conformance + bench2 + hp; refuses a correctness failure or a regression outside the floor). No GitHub CI
  (operator: "We're not using CI" [read in source: /home/user/mb931/CLAUDE.md rule 24]).

### 6.2 Dependency graph

```
C0 ─┬─► C1 ─┬─► C2 ─────────────┐
    │       ├─► C9              ├─► C7 ─► C8* ─► C11
    │       └─► C10             │    ▲
    ├─► C3 (G3.6 also needs C1's Eduction fix)
    ├─► C4                      │    │
    └─► C6a ─► C5 ─► C6b ───────┴────┘
                                  (* C8 starts when M7 and M16 name it)
```

- C0 has no predecessors. C3, C4 and C6a depend on C0 only.
- C5 depends on C6a (recognisers, lattice, guards, profile annotations) and on C0's instrumented build. It does **not**
  depend on any points-to analysis.
- C7 depends on C2 (run-time classes, registry), C1 (§3.13 state model and its epoch words) and C6b (frame states with
  virtual objects).
- C8 depends on C7, and starts when M7 shows run-time code is a material share of mailbox time and M16 has been re-run
  on the chosen Node (§6.3).

### 6.3 Checkpoints

At the end of every stage: publish the scoreboard row; take a fresh `--cpu-prof` (M3) and split the residual into
Clojure-semantic terms (Var, numeric, protocol, allocation) and terms the engine could reach; re-test the §9
"strongest counter-argument" against that split. C6b, C7's resume deopt, and C8 start only when that residual names
them. If a residual names none of them, the checkpoint reports the numbers to the operator; that is the one point where
the stage order is a question for him.

### 6.4 How the C-stages map onto the plans in force

| Existing plan item | Closed by | Gate | Status |
|---|---|---|---|
| TEAVM-PLAN Stage 1 (clojure.core on TeaVM) | done; its open defects close in C0/C1 | G0.3, G0.4, G1.13 | continued |
| TEAVM-PLAN Stage 2 (settle the run-time class question cheaply) | C2: T0 first, 3a by measurement | G2.1, G2.2, G2.6 | continued |
| TEAVM-PLAN Stage 3 (3a / 3b / 3c options) | C2: 3b = T0 (built), 3a by M7/M21/M17, 3c (SCI) not used (operator: "no sci yet") | G2.3, G2.7 | superseded by C2 |
| IMPL-PLAN §4 (a) Phase 0 | C1 | G1.7 | continued |
| IMPL-PLAN §4 (b) Route 1 (one host, body beside VS) | C1 | G1.17 | continued |
| IMPL-PLAN §4 (c) Route 2 (hosts sharing memory) | C1 (R14 probe as precondition), C9 | G1.7, G1.18 | continued |
| IMPL-PLAN §4 (d) | not touched by this plan [read in doc: critique-alignment.md §14 names only (a)–(c), (e)] | — | — |
| IMPL-PLAN §4 (e) Phase 3 resolver lowering; the default-flow demo (run on the default JVM flow, branch to `:vs` and `:lpy`, same domain, digests equal) | C1 | G1.8 | continued |
| IMPL-PLAN §5 law (journal, install-what's-missing, cold medians) | C0, C1 | G0.10, G1.7, §6.1 | applied |
| MULTI-BODY intent 3 (one cohost per thread) | C10 | G10.6 | new deliverable |

### C0 — Measured quick wins and the instrument (no predecessors)

**Goal.** Move the scoreboard with the cheap measured wins, close the Stage-1 defects that need no fork tree, fix the
instrument, install the missing tools, and run every measurement that reshapes later stages. Changes land as shadows on
today's pipeline (`multi-bodied/teavm/build.sh`); C1 folds them into the fork tree.

**Deliverables:**
1. **Instrument** (§6.1): lower-noise harness, longer rows, CI reporting, allocation/instruction counts; bench2, hp (33),
   the E7 eval bench and the application-scale rows banked under `multi-bodied/teavm/bench/`.
2. **Installs:** Clojure CLI and `bb`, wasmtime (current release), Node 26. "Not installed is a step, never a stop"
   [read in doc: IMPL-PLAN.md §5].
3. **O1 locals clearing kept** (the null stores treated as effects through SSA and decompilation).
4. **O17 classlib fixes**, **O6 cheap type tests**, **O7 array lowering**.
5. **`Reflector.<clinit>` crash** fixed (`System.getProperty("java.version")` returns a value).
6. **`println` defect**: root cause in the `*out*` → `OutputStreamWriter` → console-encoder path, fixed.
7. **Clojure test suite** run on the TeaVM body: pass list banked against the JVM's.
8. **Measurements banked, each with its provenance line:** M1 (fork base), M3 (fresh profile), M5 (bisect the
   closed-world trap) and its payoff on bench2, M7 (mailbox AOT vs run-time split), M8 and M18 (engine deopt on Node 24
   flags and on Node 26), M15 (cherry-pick cost), M16 (topology probe on the real image), M17 (GraalVM Web Image
   spike), M19 (compilation-hints probe), M20 (loop chunk size), M21 (profile the 0.67 s one-class build).

**Sizing measurement.** Each deliverable 3–6 is one patch with a before/after profile; their time is recorded as the
first effort data points of the fork.

**Gates:**

| Gate | Command | Condition | Reference |
|---|---|---|---|
| G0.1 instrument | the new harness on bench2 + hp, 3 sessions | every row's 95% CI half-width ≤ 10% of its median. **PROVISIONAL-PASS, 2026-11-10 23:36 ET (operator ruling, bank 48):** ballpark from existing runs; no longer gates C0; formal three-session CI close is refinement only. | 25–46% floor today [ran it: 07 §1]; bar basis §6.1. **Ruling, 2026-11-10 (coordinator): G0.1 is judged on the rows that complete; a row that crashes has no CI and is reported as a defect row attributed to its own gate (hp `reflective-call` on TeaVM → G0.4, c0-defects), which must still pass on its own.** |
| G0.2 leak gone | `reduce-map-range` on Node 22 and 24, default flags | median below 168.5 ms outside the CI, toward the 94.0 ms semi-space bound; completes under `--max-old-space-size=64` | 168.5 ms; 94.0 ms bound; JVM runs in 16 MB [ran it: 07] |
| G0.3 println | 10,000 `println` lines through `*out*` | byte-identical to the JVM run | — |
| G0.4 reflection | `hp reflective-call` | completes, value equal to the JVM's | crash today [ran it: 05] |
| G0.5 classlib | `--cpu-prof` of hash-map-assoc; fib; sort | CHM `getEntry` + JS `WeakRef` < 1%; `Long.valueOf` < 1% for in-cache values; `Arrays.sort` boxed compare gone | 34%; 13–31%; 32% [ran it: 07] |
| G0.6 type tests | `--cpu-prof` of lazy-filter and call-restfn | `@isSupertypes` and `teavm@classObject` absent from self time | 5.1–7.8% today [ran it: 05, 07] |
| G0.7 arrays | `--cpu-prof` of vector-conj and hash-map-assoc | `Array::clone` share below 1% | 3.2–18.5% today [ran it: 05, 07] |
| G0.8 scoreboard | bench2 + hp + app rows, new harness | C0 row of §6.0 published — **PROVISIONAL, 2026-11-10 23:36 ET (operator ruling, bank 48):** bench2 geomean 5.06× (5.01–5.17 across #397 s1/s2), hp geomean 3.76× (#397 s1, 32 rows); worst rows fib-25 ~27.8×, fib-boxed-30 ~27.1×, reduce-map-range-1e6 ~13.2×. App rows not in this ballpark. | — |
| G0.9 conformance baseline | Clojure 1.12 test suite on the TeaVM body and on the JVM | pass lists banked; every TeaVM-only failure is a named defect in C1's list | — |
| G0.10 measurements | M1, M3, M5, M7, M8, M15–M21 | each banked with tree, tool versions, load; D-decisions and stage starts updated from them | — |

**Unblocks:** C1, C3, C4, C6a.

### C1 — Close Stage 1 (fork, host surface, Eve seat, shared state)

**Goal.** An owned fork that builds `clojure.core` reproducibly, runs on both hosts, with Eve reachable from the TeaVM
body and Clojure's shared state placed per §3.13.

**Deliverables:**
1. **The fork as a source tree** with its own Gradle build, absorbing the 7 shadows and C0's patches. Base version from
   M1. Model: a hard fork plus cherry-picks of upstream fixes in files we have not replaced, at the cost M15 measured;
   the maintainer has rejected dynamic linking and fixed type ids [cited: issue #926].
2. **Exceptions as `try_table`/`exnref`** (cherry-pick 0.15.0's change [cited: TeaVM releases]).
3. **Host surface (§3.14):** import inventory; computation moved into the module; memory 0 and TeaVM's `Heap` deleted
   (§3.8; its only wasm callers are its own exports, §2.6); the image runs on wasmtime.
4. **An Eve `:teavm` host row:** the Stage-A `eve.region` import group, with request/reply buffers named
   `ThreadUnsafe…`; SHA-256 (TeaVM's classlib has no `MessageDigest` [read in doc: 06 §1.2e]); process and thread
   adapters; the memory-1 layout from Route 2's region table; **the EVJ1 journal adapter** ("a body demonstrated
   without its journal engaged is a probe result, not a product body" [read in doc: IMPL-PLAN.md §5]).
5. **Route 1 and Route 2** (RULING-V: both): the body co-resident with the VS host in one process over one memory; and
   the Route 2 exchange. R14's probe (can an mmap'd domain file back a `WebAssembly.Memory` across processes, through
   Eve's N-API addon) runs first, as Route 2's precondition.
6. **§3.13 state model:** the registry atoms, epoch words in memory 1, "apply pending deltas", two-tier Atom.
7. **AOT cohost `Eduction` defect** root-caused and fixed (STATUS.md:1046).
8. **Mailbox `{:var}`/`{:cid}` requests**, with `:clj` branches compiled at build time.
9. **Amber classlib/front-end support** (records, sealed, pattern switch through TeaVM's substitutors).
10. **Regression pins:** reflective call, transducers slower than lazy seqs [ran it: 05 §7].

**Sizing measurement.** The fork-tree conversion is timed (one clean build of the tree, M1's build). The state model is
sized by a one-Var prototype: define on worker A, observe on worker B, timed end to end before the full model.

**Gates:**

| Gate | Command | Condition | Reference |
|---|---|---|---|
| G1.1 reproducible fork | build the fork twice from a clean checkout, then `build.sh <work> bench2 <out> <src>` twice | identical `classes.wasm` SHA-256 | — |
| G1.5 EH | `wasm-tools print classes.wasm \| grep -c '^\s*try\b'` | 0 legacy `try`; module runs on Node 22, Node 24 and wasmtime | 487 legacy sites today [ran it: 03] |
| G1.7 Eve seat (Route 2) | the Route 2 Phase-0 exchange with TeaVM bodies in place of JavaBox | 8/8 checks, snapshot-join, contention exact, **EVJ1 journal engaged** | the gate STATUS bank 21 names [read in doc: TEAVM-STAGE1.md] |
| G1.8 no-eval demo | default flow on the TeaVM body; `#?(:vs)` and `#?(:lpy)` reached; `{:cid}` requests | digests equal across bodies, zero run-time `eval` calls | 06 §6 item 3; IMPL-PLAN (e) |
| G1.9 wasmtime | bench2 on wasmtime with the Python embedder | every row's value equals the JVM's; times recorded | — |
| G1.11 imports | the import inventory against `wasm-tools print` | every import is a byte mover or a named host capability; 0 computation imports | 51 imports today [read in doc: critique-alignment.md §2] |
| G1.12 no memory-0 allocator | `wasm-tools print classes.wasm \| grep -c 'runtime.heap.Heap'` | 0; `teavmMemory` imports 0 | `Heap::*` present today [ran it: plan] |
| G1.13 cohost AOT | cohost battery from the AOT jar on the stock JVM and on the TeaVM body | 221/221 on both | 220/221 today [read in source: STATUS.md:1046] |
| G1.14 shared state | `defn`/`alter-var-root`/`extend`/`defmethod`/`deftype` on worker A, observed on worker B at its next call through the Var | results equal to the JVM seat run with two threads | stock semantics |
| G1.15 atom cost | bench2 `atom swap!` (lengthened) | within the floor of C0's figure | 1.8 ms today (Stage-1); Eve `swap!` 139–185 µs on HotSpot would be a regression [read in doc: 06 §4.3] |
| G1.16 Amber | a Java test class with a record, a sealed hierarchy and a pattern `switch`, called from `:clj` | values equal to the JVM's | — |
| G1.17 Route 1 | TeaVM body co-resident with VS in one process, one memory; the G1.7 exchange | same checks as G1.7 | RULING-V |
| G1.18 R14 | map a domain file as memory 1 in two processes | both see each other's CAS; or the snapshot handshake is chosen with the reason recorded | [read in doc: 06 §1.2d] |

**Unblocks:** C2, C9, C10; the state model C7 builds on.

### C2 — Run-time classes: open-world base, T0, then 3a by measurement

**Goal.** Every `fn`, `deftype`, `reify` and `eval` created at run time runs on the TeaVM body, with no SCI (operator:
"no sci yet").

**Deliverables:**
1. **An open-world base.** Keep a vtable slot for every virtual method of pinned classes [read in doc: 01, citing
   TeaVM.java:206]; dispatch open interfaces through itables or a hashed method id, modelled on the C backend's
   incremental mode [read in doc: 01, citing backend/c/virtcall.h; ClassGenerator.java:1426-1443]; interface
   `instanceof` through a per-class interface set; the folded vtable stays the fast path for provably closed (JDK)
   interfaces. M4 measures the cost first.
2. **An exported base contract:** types and rec groups, ClassInfo, VT structs, the exception tag, string-pool access,
   class-init pointers, all keyed by the base CID [read in doc: TEAVM-E1-E2.md §A, §E2.3].
3. **T0 first:** the specialising interpreter over TeaVM IR, with the `$Interp<C>` object model and trampolines
   (§3.6), the `FnInvokers` FI adapter, and profile events. **T0 also interprets AOT methods whose IR the image carries**
   (§3.7 item 2), for deopt resume.
4. **Class lifetime** (§3.6): form-scoped registry entries; hotness-only promotion.
5. **The run-time class registry**, an Eve atom from class name to code CID (§3.13).
6. **3a, by measurement.** Built when M7 (run-time share of mailbox time) and M21 (where the 0.67 s goes) give it an
   expected delta, and M17 has not opened a Web Image decision. Its compiler host is the wasm compiler body (M9 measures
   whether the fork compiles to Wasm GC at all; no JVM sidecar, per "It needs to be in wasm"). The saturating solver is
   built here only if gate G2.7 names a fact it needs.
7. **The ADVANCED vtable-slot-dropping defect** [read in doc: TEAVM-E1-E2.md §E2.2]: rechecked at the M1 base, then
   fixed or the ADVANCED path retired.
8. **MethodHandle runtime** (§5) and the class reader (Class-File API row).

**Sizing measurement.** T0 on one form shape (the `{:a i}` literal) end to end, timed, before the other shapes; M9 for
3a's host.

**Gates:**

| Gate | Command | Condition | Reference |
|---|---|---|---|
| G2.1 eval works | E7 eval bench on the TeaVM body (6 form shapes, 2,000 forms) | all forms return the JVM's values; **zero modules created under T0** | today: impossible |
| G2.2 T0 latency | same, cold median of ≥ 3 | median µs per form ≤ the JVM's per-shape figure | JVM 187–924 µs per form, which includes the JVM's class generation and loading [ran it: 05 §5.3] |
| G2.3 3a latency (if built) | one-class compile + install of a 1-method `fn` class | recorded; below 0.67 s, and at or below the target M21 sets | 0.67 s [read in doc: TEAVM-STAGE1.md] |
| G2.4 open world | a run-time `deftype` implementing `IFn`, `ILookup`, `Counted` + a new protocol; a FI-adapted `fn` | `instance?`, `satisfies?`, `count`, `get`, invoke all correct from AOT call sites | E2 tag-aliasing limits [read in doc: TEAVM-E1-E2.md §E2.4] |
| G2.5 no regression | bench2 + hp on the open-world base, **2 workers** (install on one, measure on the other) | every row within the floor of C1's figures | — |
| G2.6 class lifetime | 1e5-form eval loop | instance memory flat after warm-up (`--trace-gc`, `process.memoryUsage`); module count under the M10 ceiling | v86: a ceiling in the thousands of modules [cited: 03 §6] |
| G2.7 solver consumer (if built) | 3a on the G2.4 class set with fast analysis vs with the solver | names the fact the solver supplies and the row it moves outside the floor; else the solver is not built | 917 `IFn` targets under fast analysis [ran it: 01] |
| G2.8 MethodHandles | `findVirtual`/`findStatic`/`invokeExact` test from a `:clj` branch | values equal to the JVM's | — |
| G2.9 class reader | read every `clojure.core` class's bytes at run time | round-trip equal to the build-time parse | — |
| G2.10 analysis-state size (if 3a built) | size of what 3a ships at run time; image-size delta of carrying the compiler | recorded; ceiling set from M9 | precise analysis needed > 7 GB at build time [ran it: 01] |

**Unblocks:** C7 (resume target, registry), C8 (T2 regions late-link the same way), C10 (closure transport).

### C3 — Pre-compile / pre-cache (Leyden for the `:clj` body)

**Goal.** Fast start-up: no namespace init and no cohost boot at run time, one compile per process, code shared by
every worker.

**Deliverables:**
1. **The walker is in the image** [inference; reconciles 06 §4.4]. Wasm GC has no reflection and the engine heap cannot
   be dumped, so the fork generates per-class field readers; at the end of a build-time run of ns-init **and cohost's
   boot on the image itself**, the walker visits static state and emits data segments plus a generated loader
   (`array.new_data`, `struct.new`), in JEP 516's sequential-load shape. This is a build-time walk of a TeaVM heap, not
   an Eve scan [read in doc: 04 §2.3]. 06 §4.4's registry-restore path is the fallback if M13 shows the walker loses.
2. **A "re-run at start-up" list** with the rule for adding to it (Leyden's class-init safety analysis is the model
   [cited: openjdk.org/jeps/483]): `System.getProperty`, time, random seeds, console streams bound to `*out*`, intern
   tables, identity hash codes.
3. **`teavm@initializer` split** (O16): vtable and class-metadata setup out of the one 309,300-line function into
   constant initializers and data segments.
4. **The code index atom** in an Eve `:disk` code domain (§3.10).
5. **Module sharing.** A process compiles once and posts the `Module` to its workers.

**Sizing measurement.** M13: snapshot-load time for core alone vs ~230 ms ns-init, on a prototype walker over one
namespace.

**Gates:**

| Gate | Command | Condition | Reference |
|---|---|---|---|
| G3.1 start-up | process start to first user form, main thread, cold median of ≥ 3 | ≤ the stock JVM's cold start of the same AOT jar to first form, same session | today: load 249–396 ms + ns-init ~230 ms + cohost boot; the operator's "on par with hot spot" |
| G3.2 worker start | first form in an extra worker, cold median of ≥ 3 | ≤ 105 ms | 84–105 ms Module-posted load [ran it: 06 §3.2] |
| G3.3 eager compile | `node --no-liftoff` on the image | reaches `main` | today: not within 170 s [ran it: 07 §7] |
| G3.4 cache reproducibility | two builds from the same inputs | same base CID; second build is a cache hit | — |
| G3.5 snapshot equivalence | println, `System.getProperty`, `*clojure-version*`, keyword identity, after snapshot load | equal to a cold-init run | — |
| G3.6 the head is cohost's | cohost battery on the snapshot image | 221/221, equal to cohost-from-source on the stock JVM | needs G1.13 |
| G3.8 code-domain reuse | drop index entries by `swap!`, flush, add new entries | the freed blocks' space is reused (domain file size does not grow past the high-water mark) | vs/docs/memory-model.md:51-53 |

**Unblocks:** fast tests for every later stage; the image every later tier links against.

### C4 — Backend static wins that remain

**Goal.** The non-speculative backend items not taken in C0, chosen by M3's fresh profile.

**Deliverables:** O16 module shape (`@caller` thunk folding, init-check removal, `final` only on `ACC_FINAL`, immutable
VT slots except swappable roots); O18 per M5/M6 (sealed types only, or removed); O20 loop chunking in T1 at the size
M20 chose; compact headers (P2, kept only if measured).

**Sizing measurement.** M3's profile ranks the items; the first one landed is timed.

**Gates:**

| Gate | Command | Condition | Reference |
|---|---|---|---|
| G4.4 closed world | M6: `wasm-opt` closed-world over sealed types, C2 contract exported; E1-style class module late-links; run-time `deftype` instances flow through optimized code | correct; bench2 gain outside the floor, or O18 is removed with the numbers banked | traps at entry today [ran it: 07] |
| G4.5 bench | bench2 + hp | §6.0 C4 row published; each targeted row moves outside its CI | — |
| G4.6 long loop, T1 | a 1e8-iteration loop entered **once** in T1 | within the floor of the same work driven by many calls | 6.6–7.0× today [ran it: X5] |
| G4.7 VT shape | `wasm-tools print`: `mut` fields in `$VT<…>` types | only slots of swappable roots are `mut` | 158/158 in `$VT<RestFn>` [ran it: X9] |
| G4.8 compact headers | hp allocation rows (M12) | kept only if allocation bytes fall and no row regresses outside the floor | — |

### C6a — The Clojure-semantic IR (before C5)

**Goal.** §3.3's additions: lattice, effects, recognisers, `Guard` with frame states, profile annotations.

**Deliverables:** the six IR items of §3.3; loop-invariant motion extended to loads; an IR verifier and a per-pass IR
dump (tooling, §6.1).

**Sizing measurement.** The op set written down, then two or three passes prototyped and timed [read in doc: 08:352].

**Gates:**

| Gate | Command | Condition | Reference |
|---|---|---|---|
| G6a.1 recognisers | recogniser counts over `clojure.core` (var calls, `Numbers` ops, keyword sites, protocol sites) | equal to a bytecode-pattern census from `javap` | 05 E6 `core-javap.txt` |
| G6a.2 no change in meaning | full conformance suite + bench2 values with C6a in the pipeline | identical to C0's; no row slower outside the floor | — |

### C5 — Profiles and the profile-guided T1

**Goal.** HotSpot's type-profile effect, built ahead of time, only where V8 cannot supply it.

**Deliverables:**
1. An instrumented build mode emitting `ThreadUnsafeProfileEvents` (§3.5).
2. The profile atom in Eve, keyed by base CID, holding immutable values. Builds consume a snapshot CID.
3. Context-sensitive profiles and cloning of `reduce`/transducer loops per calling context.
4. Guarded inlining with slow-path calls, no deopt, scoped by O3.
5. The numeric two-version split (O2, static form).
6. Closed polymorphic inline caches over known protocol extenders (O10, static part); keyword-site pre-seeding (O11).
7. A reflection inline cache (O13).
8. `call_targets`/`branch_hint` sections (O21), if M19 shows they are honoured.
9. Profiling tools: wasm function → Clojure fn/line map, inlining and invalidation trace logs.

**Sizing measurement.** One site class (the `Numbers.add` split) end to end, timed.

**Gates:**

| Gate | Command | Condition | Reference |
|---|---|---|---|
| G5.1 numeric split | `--cpu-prof` of hp `fib-boxed-30` | `Numbers::ops` + `Numbers::minus` + `Numbers::add_1` absent from self time | 14.2% `Numbers::ops` today [read in doc: 07 §2.2] |
| G5.2 transducers | hp `transducer-map-filter` vs `lazy-map-filter` | transducer ≤ lazy (the JVM's order) | 87.0 vs 80.6 ms today [ran it: 05] |
| G5.3 type-profile parity | hp rows HotSpot's `-XX:-UseTypeProfile` slows by ≥ 1.5× | each row's TeaVM/JVM ratio drops outside the floor from C4's | 05 §2.1 ablation column |
| G5.4 reproducible | rebuild with the same profile CID | identical base CID | — |
| G5.5 no lost engine inlining | `--trace-wasm-inlining` counts on bench2, before and after C5 | V8's inlined-site count does not fall by more than our added static inlines | 16,807 sites on two workloads [ran it: 07] |
| G5.6 unstable sites | M16's setup (a hot `reduce` calling a late-linked fn, 4 workers, install on one) | the clean worker within the floor of its single-worker time | 2.4–4.1× pollution today [ran it: X4] |
| G5.7 reflection IC | hp `reflective-call` | ratio to the JVM recorded; IC hit path has no `Reflector` lookup in self time | ~130× on the JVM row [ran it: 05 §3.14] |
| G5.8 hints | M19 module with and without the sections | kept only if a row moves outside the floor | — |
| G5.9 tools | a deopt/inlining trace and the fn/line map on one bench row | the top 10 self-time functions resolve to Clojure fn and line | — |

**Unblocks:** C6b (escape analysis needs inlined bodies), C8 (T2 consumes the same profile format).

### C6b — Escape analysis and box elimination

**Goal.** Interprocedural PEA with box elimination; RestFn arity; transient hoisting.

**Deliverables:** O4, O14, O15; the `i31` one-row probe (M24).

**Sizing measurement.** PEA on `call-restfn` alone, timed, before the interprocedural form.

**Gates:**

| Gate | Command | Condition | Reference |
|---|---|---|---|
| G6.1 varargs | `--cpu-prof` of hp `call-restfn` | `Array<Object>@new` + `ArraySeq::create` + `Integer::valueOf` absent | ~25% of self time today [ran it: 05 §3.2] |
| G6.2 allocation | M12 allocation counts for the 8 bench2 rows | recorded before and after; boxed-`Long` allocations in fib/atom-swap reduced to those that escape | — |
| G6.3 EA parity | hp rows HotSpot's `-XX:-DoEscapeAnalysis` slows by ≥ 1.5× | TeaVM/JVM ratio drops outside the floor | 05 §2.1 |
| G6.4 boxing | hp `fib-boxed-30` and `fib-prim-30` | boxed/prim ratio ≤ 2.2 | C2's gap is 2.2×; TeaVM's is 18× [ran it: 05 §3.9] |
| G6.5 transients | hp `transient-conj` | ratio drops outside the floor; ownership check out of the loop body | 5.8× [ran it: 05] |

### C7 — Dependencies, guards and deopt

**Goal.** Speculation that stays correct when the program changes at run time on any worker, with stock Clojure
semantics.

**Deliverables:**
1. **Dependency kinds (a)–(e)** [read in doc: 05 §5.5]: (a) Var root; (b) Var not thread-bound; (c) protocol impl
   table; (d) multimethod table and hierarchy; (e) class-hierarchy leaf.
2. **Epoch words in memory 1** (§3.13) bumped at the only writers: `Var.bindRoot/alterRoot/swapRoot/unbindRoot` [read
   in doc: 05, citing Var.java:278-316], `pushThreadBindings`, `-reset-methods`, `MultiFn` mutators, and run-time class
   definition — on whichever worker runs them.
3. **Restart deopt, invalidation (atomic epoch checks at chunk boundaries and after calls), not-entrant, uniform
   installs, deopt-loop cap** (§3.7 items 1, 3, 4, 6). Built first.
4. **Resume deopt** (§3.7 item 2): built when the residual row — `fib-boxed-30` and `redef-var-call` under guard-and-merge
   after C6b — sits above the floor by more than the restart-only design leaves. Resume target per G7.7.
5. **O5, O9, O10–O12 speculative parts.**
6. **Deopt stress mode** (§3.7 item 7).
7. **Semantics follow the `:jvm` reference exactly.** Direct-linked callers do not see a redefinition; non-direct-linked
   callers do.
8. **R8 prototype first:** one hand-written region (`fib-boxed` with a `Long` guard) with an inlined callee inside an
   outer `try`/`finally`, a lazy-seq local cleared before the guard, and a guard failing in the inner frame.

**Sizing measurement.** The R8 prototype, timed.

**Gates:**

| Gate | Command | Condition | Reference |
|---|---|---|---|
| G7.1 redef correctness | differential battery: mailbox `defn`/`alter-var-root`/`extend`/`defmethod`/run-time `deftype` against running AOT and T0 code, **including a redefinition on worker k while a loop runs on worker j** | results identical to the JVM seat, including loops already running (observed at the next call or chunk boundary) | stock semantics |
| G7.2 var speed | hp `redef-var-call` | TeaVM/JVM ≤ 2.5 | 14.8× today; 2.5× is TeaVM's own `fib-prim` ratio, the unboxed-call floor measured today [ran it: 05] |
| G7.3 deopt cost | microbench: forced guard failure rate 0%, 1%, 100% | numbers recorded; the cap is reached and the region is recompiled without the failing speculation, on every worker | — |
| G7.4 epoch-check cost (M11) | hot loop and a `reduce`/transducer call-dense loop, with and without back-edge and post-call checks, **as atomic loads from memory 1** | recorded; a check stays only where its cost is inside the floor or the speculation it guards pays more | — |
| G7.5 deopt stress | conformance suite with every Nth guard failing and every epoch check firing | same pass list as G0.9 | — |
| G7.6 no leak through frame states | G0.2's `reduce-map-range` under deopt stress | completes under `--max-old-space-size=64` | the leak O1 removed [ran it: 07] |
| G7.7 resume target (if built) | image-size delta of (a) carried IR for T0 resume vs (b) second compiled versions, on the speculated-method set | the smaller is built; both numbers banked | — |
| G7.8 protocol/keyword/satisfies? speculation | hp protocol, multimethod, `kw-invoke`, `satisfies?` rows | each ratio drops outside the floor from C6b's | 2.6–4.6× [ran it: 05] |

**Unblocks:** C8.

### C8 — T2: the run-time speculative optimizing tier

**Start condition (§6.3):** M7 shows run-time-defined code is a material share of time in cohost mailbox traffic, and
M16 has been re-run on the chosen Node floor. Until then, run-time code reaches speed through T0 → 3a (if built) and
the engine.

**Deliverables:**
1. **A compiler body in wasm**: the fork compiled to Wasm GC, serving `{:compile …}` from a mailbox atom and writing
   region-module CIDs into the code index (no JVM sidecar).
2. **Region selection** from published live profiles (§3.5): a hot root plus its inlined callees.
3. **Uniform install** across workers (§3.10).
4. **Chunk-slot tier-up** for long loops (O20).

**Sizing measurement.** M9: one hot `clojure.core`-sized region compiled by the fork running in wasm, timed.

**Gates:**

| Gate | Command | Condition | Reference |
|---|---|---|---|
| G8.1 run-time = AOT | hp `fib-prim-30` and `transducer-map-filter` defined by `eval` after warm-up, **≥ 2 workers, compiled on one, measured on another** | within the floor of the same code AOT-compiled in T1 | — |
| G8.2 compile latency (M9) | T2 compile of one hot region in the compiler body | recorded; installs without pausing mutator instances | — |
| G8.3 module overhead (M10) | N late-linked modules instantiated against the image | memory and time per module recorded; a ceiling is set from it | v86: thousands [cited] |
| G8.4 long loop, T0 | a 1e8-iteration loop entered **once** in T0 | within the floor of the same work driven by many calls in T1 | X5's 6.6–7.0× [ran it] |
| G8.5 redef vs T2 | G7.1's battery against running T2 code | identical to the JVM seat | — |
| G8.6 live profiling | live profile collection on, bench2 | overhead recorded; inside the floor or turned to sampling until it is | — |

**Unblocks:** C11.

### C9 — Eve direct: memory 1, atomics, intrinsics

**Goal.** Clojure code on the TeaVM body reads and CASes Eve blocks in-wasm.

**Deliverables:** Stage B in the emitter (a memory index on memory access; the `0xFE` atomic family; a second memory
import; a fix for the shared-memory max-size defect [read in doc: 06, citing WasmBinaryRenderer.java:179-182]);
intrinsic factories for `EveRegion.*` [read in doc: 06, citing TeaVMWasmGCHost.java:29-31]; Eve intrinsics E1–E4, then
E5 and E6 after C6b; strict-init checking of Eve deftype constructors (JEP 539 analogue); Panama-style memory-1 views
without arenas.

**Sizing measurement.** E1 alone on map get, timed.

**Gates:**

| Gate | Command | Condition | Reference |
|---|---|---|---|
| G9.1 load cost | 1e6-read microbench, import path vs memory-1 path | memory-1 ≤ 1.5 ns/load | 0.6–1.4 ns measured; import 9.8–11.5 ns [ran it: 06] |
| G9.2 Eve get | `eve/doc/jvm-heap-grade/bench/hotpath.clj` shapes on the TeaVM body | map get ≤ 0.45 µs | HotSpot Eve 0.40–0.45 µs [read in doc: STEP3-REPORT] |
| G9.3 deref | `(get @a k)` on a 100-map root | ≤ 0.85 µs | 0.68–0.85 µs guarded on HotSpot; 54–65 µs plain deref [read in doc: STEP3-REPORT] |
| G9.4 law | Eve's own test battery under churn on a TeaVM body; **differential retire sets**: the TeaVM body's retire set vs VSv1's `collectRetireOffsets` on the same (old, new) roots | green; retire sets identical | rule 12 |
| G9.5 strict init | every Eve deftype constructor in the image | the checker proves every field written; any miss is a build error | JEP 539 |
| G9.6 views | a memory-1 view of an Eve block read under an epoch pin, released on the same thread | no allocation outside Eve builders; pin never held across a park | rule 12 |

**Unblocks:** C11's parity numbers on Eve-backed workloads.

### C10 — Threads: carriers, continuations, scheduler, one cohost per thread

**Goal.** cohost threading on the TeaVM body, on both hosts.

**Deliverables:**
1. **`future`/`agent`/`pmap` as virtual threads on the submitting instance** (§3.13); cross-worker submission only for
   all-Eve-capture closures marked parallel, carrying `{fn-class, captured Eve values, binding frame}` with one
   capture/restore pair per fn class.
2. **A continuation intrinsic**: JSPI on Node; on wasmtime the M23 choice (stack switching or selective coroutines).
3. **"No park point reachable under a JS frame."** The compiler marks JSO-callback entry methods; a park reachable from
   them is a build error, or the park falls back to a blocking `atomic.wait` on a worker. JS-frame paths are removed
   from the core (C1's import work).
4. **JEP 491 semantics:** monitors, `ReentrantLock` slow paths, `park` and `wait` suspend to cohost's pump.
5. **Binding frames on the continuation** (scoped values).
6. **The yielding-wait rule** (TOPOLOGY D-T1/D-T2); pins never held across a park.
7. **`LazySeq`/`Delay` run-at-most-once** with a per-object wait word in the instance (they never cross, §3.13).
8. **One cohost per thread** (06 §3.4 level 3; M22): co-resident VS + TeaVM bodies on one thread share one copy of the
   mailbox, scheduler and atom layer.
9. **Structured concurrency** over cohost virtual threads.

**Sizing measurement.** M23 on one park/resume path per host; M22's prototype.

**Gates:**

| Gate | Command | Condition | Reference |
|---|---|---|---|
| G10.1 battery | cohost thread battery on the TeaVM body vs the `:jvm` reference, Node and wasmtime | equal results | — |
| G10.2 parking | `future`/`promise` deref, `locking` contention, agent `await` on a one-thread seat | park and resume; no "would block forever" | Stage 1 throws today [read in doc: TEAVM-STAGE1.md] |
| G10.3 cross-instance | 2 workers × 1e6 `swap!` on one Eve atom, from Clojure | exact count | [ran it: 06 M1] at the wasm level |
| G10.4 no park under JS | a `locking`-contention park inside a `sort` comparator and inside a JSO callback, Node 24 | a defined result or a compile-time error; never `SuspendError` | X6 [ran it] |
| G10.5 once-only | a `delay` and a side-effecting lazy seq captured by `future` and `pmap` | body runs once, identity preserved, as on the JVM | — |
| G10.6 one cohost per thread | co-resident VS + TeaVM pair on one thread | one copy of mailbox, scheduler and atom layer (count of mailbox loops = 1); resident size and cross-body call cost recorded | 06 §3.4; STATUS bank 20 "not started" |
| G10.7 structured concurrency | a `StructuredTaskScope` test from a `:clj` branch | values and cancellation equal to the JVM's | — |

### C11 — Parity campaign

**Goal.** "On par with HotSpot", on both hosts.

**Deliverables:** O26, the wasmtime speculation layer; custom descriptors behind `--experimental-wasm-custom-descriptors`
and unflagged once shipped (O22); `i31` tagging if M24/M12 show box allocations remain (O23); SIMD and the Vector API
(O24); the aegraph if a profile shows GVN/LICM misses (O25).

**Gates:**

| Gate | Command | Condition | Reference |
|---|---|---|---|
| G11 parity | hp (33) + bench2 (8) + Eve hotpath + application rows, TeaVM on the floor Node vs warm HotSpot (Java 21), same box, same session | geomean TeaVM/JVM ≤ 1.0 and no row above 2.0; start-up (G3.1) and time-to-steady-state rows recorded beside it | the operator's "on par with hot spot" |
| G11.1 wasmtime | the G11 suite on wasmtime | recorded against the same JVM run; the gap to Node reported | — |
| G11.2 custom descriptors | bench2 + hp with the flag | kept if any row moves outside the floor | — |
| G11.3 i31 | M12 allocation counts + bench2 | kept if allocations fall and no row regresses | — |
| G11.4 aegraph | M3 profile showing GVN/LICM misses; then bench2 + hp | built only on that profile; kept if a row moves outside the floor | ~2% on Cranelift [cited] |
| G11.5 SIMD | a primitive-array loop and a Vector API `FloatVector` loop | `v128` emitted; values equal to the JVM's | — |
| G11.6 wasmtime speculation | hp dispatch rows on wasmtime with and without O26 | rows move outside the floor | — |

Whether G11 is reachable on Wasm is **unknown**. The MPLR 2025 study found the best managed-language Wasm backends about
1.4× slower than their native compilers [cited: Serrano & Findler]. The plan measures the gap at every checkpoint
instead of predicting it.

---

## 7. Team: workstreams and ownership

| Workstream | Owns | First stage |
|---|---|---|
| **W1 Fork and build** | The fork tree, Gradle build, base-version choice (M1), cherry-pick policy and cost (M15), reproducible builds | C0, C1 |
| **W3 Wasm backend** | Locals clearing, `try_table`, open-world dispatch and type tests, base contract export, memory index + atomics, module shape, VT mutability, loop chunking, initializer split, memory-0 removal | C0, C1, C2, C4, C9 |
| **W4 IR, analysis and optimizer** | Type lattice, effects, `Guard` + frame states, recognisers, PGO inlining, numeric specialization, PEA; the saturating solver if G2.7 asks for it (W2 merged here: one owner for "facts the optimizer uses") | C6a, C5, C6b, C2 |
| **W5 Run-time tiers** | T0 and its object model, 3a, deopt (restart/resume), T2 regions, the wasm compiler body, uniform install | C2, C7, C8 |
| **W6 Profiles and pre-cache** | Instrumented build, profile atom, live profiling, heap walker and snapshot, code index in Eve, Module sharing | C3, C5 |
| **W7 cohost/Eve integration** | Eve `:teavm` row with EVJ1, Routes 1 and 2, §3.13 state model, region Stage A/B, mailbox `{:cid}`, carriers, continuations on both hosts, scheduler, one cohost per thread, Eve intrinsics | C1, C9, C10 |
| **W8 Clojure runtime, classlib and hosts** | `println`, `Reflector`, `Eduction`, `Long` cache, keyword intern, map hashing, sort, `satisfies?`, transients, FI adapters, MethodHandles, Amber, the import inventory and wasmtime embedder | C0, C1 |
| **W9 Measurement and correctness** | The instrument, scoreboard, checkpoints, conformance suite, differential fuzzing, deopt stress runs, local regression gate, provenance line on every result, phantom-defect re-derivation, `--wasm-deopt` default re-check per Node minor | all |

Two cross-cutting owners:
- **Memory-law review (W7 lead).** Every new structure is checked against §10 before it lands.
- **The upstream watch (W1).** A weekly read of upstream commits for cherry-pickable fixes in files we have not
  replaced.

---

## 8. Risks, each with the experiment that retires it early

| # | Risk | Early experiment | Stage |
|---|---|---|---|
| R1 | 3a needs a whole-program fact that fast analysis cannot give, and the saturating solver does not fit or loses precision | G2.7 names the fact first; M14 times a solver prototype only then | C2 |
| R2 | Locals clearing is not the whole GC story (Liftoff frames may hold references) | G0.2 with `--trace-gc` under `--max-old-space-size=64` (M2) | C0 |
| R3 | Open-world dispatch costs real CPU compared with folded vtables | M4 microbench under V8 and wasmtime | C2 |
| R4 | Closed-world binaryen gains nothing once the contract is public, or breaks correctness for run-time subclasses | M5 + M6 with the contract exported (G4.4) | C0, C4 |
| R5 | T0 is too slow for cohost's mailbox mix | M7 (after installing the Clojure CLI) + G2.2 | C0, C2 |
| R6 | Per-module overhead caps the number of late-linked modules | M10; T0's zero-module property (G2.1) | C2, C8 |
| R7 | Engine speculation is poisoned in the cohost topology: optimized code shared per Module across workers, stale after swaps | M16 on the real image (1 and 4 workers, Node 22/24/26, ± `--wasm-deopt`) [mechanism: ran it: X1–X4] | C0 |
| R8 | Resume deopt is novel; there is no published recipe on Wasm GC | the C7 R8 prototype covering inlined frames, handlers, cleared locals | C7 |
| R9 | Epoch checks (atomic loads, post-call) cost too much in call-dense loops | M11 extended (G7.4) | C1 (one-Var prototype), C7 |
| R10 | The fork cannot compile itself to Wasm GC (ASM parsing, reflection, `ServiceLoader`), so there is no in-wasm compiler body | M9 | C2 |
| R11 | Upstream moves in exactly the code we replace; the fork drifts | M15 over one upstream month, before any replacement lands | C0 |
| R12 | Parity is not reachable on Wasm | per-checkpoint scoreboard; M8/M18 show what the engine contributes; MPLR 2025 band ~1.4× [cited] | all |
| R13 | Two-tier atoms break direct-linked core call sites or cohost's seat | G1.13 + G1.15 | C1 |
| R14 | An mmap'd domain file cannot back a `WebAssembly.Memory` across processes in Node | G1.18, before Route 2 work | C1 |
| R15 | Node 22 or wasmtime rejects binaryen output with some feature sets (`stringview_wtf16`, import kind `0x7e`) | pin an explicit feature list; test on Node 22, 24, 26 and wasmtime [ran it: 07 §4.1] | C0 |
| R16 | Long loops entered once never leave Liftoff | M20, then G4.6/G8.4 | C0, C4 |
| R17 | A park reached under a JS frame traps at run time only under contention | the C10 build-time rule + G10.4 | C10 |
| R18 | wasmtime lacks a feature the image needs (exceptions, GC, stack switching only at Tier 3) | G1.9 early in C1; M23 | C1, C10 |
| R19 | GraalVM Web Image outperforms the fork for the base image, making C2's solver and C3's walker the wrong build | M17 before either starts | C0 |

---

## 9. Build vs adopt: decisions

| Component | Decision | Reason |
|---|---|---|
| Bytecode front end, SSA IR | **Adopt TeaVM's, in a hard fork** | The only open bytecode front end proven on all of `clojure.core` [read in doc: TEAVM-STAGE1.md]; Apache-2.0; upstream will not take open-world linking [cited: issue #926] |
| Wasm GC low layers (module model, binary writer, rec groups) | **Adopt** | They work; we cherry-pick 0.15's `try_table` |
| Dispatch, type tests, class-init design | **Replace** | Each is a closed-world fact that blocks run-time classes [read in doc: 01 §5] |
| Memory-0 allocator (`Heap`) | **Delete** | Intrusive free list, JS-finalizer frees; reached only from JS glue exports [ran it: plan, §2.6] |
| Points-to analysis | **Fast analysis for T1; build the saturating solver only if G2.7 names its consumer and M17 does not open a decision** | Precise analysis runs out of memory [ran it: 01, 07]; saturation is GraalVM's published answer [cited: PLDI 2024] |
| Clojure-semantic IR and speculation | **Build** | We found no system that recovers Clojure semantics from JVM bytecode for Wasm [read in doc: 08 §2–§5, which surveys the peers]; jank and jolt compile from source |
| Run-time class path | **Build T0; build 3a by measurement** | CheerpX, the .NET jiterpreter and CheerpJ pair an interpreter with module emission [cited: 08 §4] |
| Run-time compiler host | **The fork in wasm** | "It needs to be in wasm" [read in source: RULING-V.md:85]; M9 measures it |
| Post-link optimizer | **Adopt Binaryen**; closed-world passes over sealed types only, if M6 shows a gain | 07: O3/-tnh within noise; closed-world traps today [ran it: 07] |
| Engine speculation and machine code | **Adopt V8's where present, at stable sites only**; ours on wasmtime and at unstable sites | X1–X4 [ran it]; Cranelift has none [read in doc: 03 §4.5] |
| GC | **Adopt the engine's** for GC objects on both hosts; **Eve's retire walk** for shared data | memory law |
| Classlib | **Adopt TeaVM's + our stubs**; borrow J2CL's JRE emulation (Apache-2.0) when useful | [read in doc: 08] |
| GraalVM Web Image | **Spike it offline (M17) before building the solver or the heap walker** | It already has saturating analysis and heap snapshotting [read in doc: 08 §3.2]; Native Image handles Clojure (babashka) [read in doc: 08 §5.4]. Obstacles: Oracle GraalVM 25.1+, "early and experimental", no threads, no published numbers, `web-image/` is GPL 2 without the Classpath Exception [read in doc: 08 §3.2]. Decision rule: if it builds bench2 and beats TeaVM's geomean outside the floor, decision D2 opens; otherwise the result is banked and the plan stands |
| CheerpJ | **Not adoptable** | Proprietary; its JIT emits JS; one browser thread for every Java thread [cited: 08] |
| SCI | **Not used** | Operator: "no sci yet" |

**The strongest counter-argument** [read in doc: 08 §8]:

> On Wasm the engine **is** the optimizing tier. V8 already profiles call targets, inlines up to four with guards and
> (since M137) deopts. A HotSpot-class tier of our own pays a second time for profiling, guards and deopt, to close a
> gap (2.95× geomean) that is ordinary for managed languages on Wasm. The peers that reached about 2× JS did it with
> closed-world Binaryen, host strings and engine speculation, not their own JIT.

**How the plan answers it** [inference, with the measurements named]:
1. The engine does what it can and stops there. V8 inlines 16,807 monomorphic sites on one instance, yet boxing, generic
   numerics, allocation and the leak remain [ran it: 07]. V8 cannot see Clojure semantics: Var roots, `Numbers`
   contagion, protocol tables, keyword sites. Its wasm escape analysis does no scalar replacement [read in doc: 03].
2. In the cohost topology the engine's speculation is shared per Module across workers and goes stale after swaps
   [ran it: X1–X4]. On wasmtime there is no engine speculation at all [read in doc: 03 §4.5].
3. The plan does not duplicate V8's call-target speculation at stable sites. Our speculation is Clojure-semantic, and
   our deopt exists because the dependencies (Var redefinition, `extend`, run-time `deftype`) are ours to invalidate.
4. The order is speed-first by measured share, not by an effort estimate: C0 takes the terms report 07 measured as
   largest and needing no new infrastructure. Every checkpoint re-tests this counter-argument against a fresh profile
   (§6.3), so each layer's value is a number, not a belief.

---

## 10. Memory-law compliance

The law: [`/home/user/mb931/CLAUDE.md`](../../../CLAUDE.md) rule 12 (including the operator's 2026-10-17 quotes on the
retire walk); the operator's 2026-10-29 per-thread carve-out at `/home/user/atom.broker/CLAUDE.md:399-405` (quoted in
§1; not present in this worktree's CLAUDE.md); rule 26 of the same atom.broker file (no JSON or side directory standing
in for Eve); [`vs/docs/memory-model.md`](../../../vs/docs/memory-model.md).

Reading applied to per-instance counters and caches [inference]: rule 12 governs memory reuse — allocators, builders,
pools, scratch buffers, free lists. A mutable field of a live GC object in one instance (a counter, a cursor, an IC
cell) reuses no memory; it is the same kind of state as Clojure's own `__cached_class__` fields. Such state is named
`ThreadUnsafe…`, is never published or placed in Eve memory, and is covered by the operator's "memo tricks that are kept
safe per thread".

| VM data structure | Where it lives | Compliant shape | Verdict |
|---|---|---|---|
| TeaVM memory-0 `Heap` allocator | memory 0 | intrusive free list [read in source: Heap.java:227-256 via 01/critique]; JS finalizer frees | **Non-compliant; deleted in C1** (G1.12) |
| Direct `ByteBuffer`s | GC byte arrays, or Eve blocks through Eve builders | no private allocator | **Compliant** after C1 |
| Eve region | memory 1, imported, shared | Eve's slab allocator: bitmaps, out-of-band descriptors; Route 2 reserved windows grown in place | **Compliant** (Eve's own) |
| Stage-A request/reply buffers | per instance | `ThreadUnsafeRegionReq…`, fully overwritten before each read, never published | **Compliant** under the carve-out |
| Clojure objects, closures, lazy seqs, transients | instance GC heap (engine) | engine GC; never shared across instances (§3.13) | **Compliant**; not Eve memory |
| Shared runtime tables: namespaces, Var roots, protocol/multimethod tables, run-time class registry (§3.13) | Eve registry atoms; per-instance caches on the GC heap | values; writers `swap!`; caches refreshed on an epoch change | **Compliant** (atoms all the way down) |
| Registry versions (formerly "epoch words") | a version field inside each registry atom's immutable value (Var/protocol/multimethod/class registries, code table) | read through the atom's root under the reader's pin; writers `swap!` a new value with the version incremented; no bare shared word | **Compliant** (state lives in the atom) — operator decision D4, 2026-11-10 |
| Instance's last-applied epoch | per-instance wasm global / GC field | per-thread state, never published | **Compliant** (per-thread memo) |
| Two-tier Atom | GC atom (local) or Eve atom (shared) | Eve tier uses Eve's CAS and VSv1's walk; no copy of non-Eve values | **Compliant** |
| `Delay`/`LazySeq` wait word | a field of the object, in its instance | never crosses instances | **Compliant** (not Eve memory) |
| Keyword/symbol intern table | per instance, GC heap, JS-free | strong table, no weak-reference reclaim, no liveness question | **Compliant**; unbounded distinct-keyword growth is the stock-Clojure behaviour minus weak reclaim [inference], watched by G2.6's memory-flat run |
| Profile event buffer + append cursor | instance GC heap | `ThreadUnsafeProfileEvents`; slots written whole before read; cursor per instance; folded into a fresh value, then dropped | **Compliant** under the carve-out |
| Tier-up, chunk and deopt counters | instance GC heap | `ThreadUnsafe…` per-instance fields; never published; the recompile **decision** is published as an index value | **Compliant** (per-thread memo) |
| T0 per-site specialization state | instance GC heap | `ThreadUnsafeSiteState`, per instance, never published | **Compliant** (per-thread memo); differs from compiled-code ICs by being per instance |
| `satisfies?` memo | instance GC heap, per protocol | immutable map replaced on miss; dropped on protocol epoch | **Compliant** (per-thread memo) |
| Published profiles | Eve profile atom | immutable values merged by `swap!`; consumed as a snapshot CID | **Compliant** |
| Inline caches in compiled code | compiled code | "code is the IC": speculation compiled into immutable code versions; a transition is a new code CID | **Compliant** |
| Clojure's own call-site caches (`__thunk__`, `__cached_class__`) | static fields on the instance GC heap | per instance, never published | **Compliant** (not Eve memory) |
| Code cache index | Eve `:disk` code domain atom | `{cid → entry}` value; writers `swap!`; identical compiles converge | **Compliant** |
| Code bytes | Eve byte-array values (disk); blobs direct (net) | values; never a side directory (rule 26) | **Compliant** |
| Code-cache eviction | the index value | a `swap!` that drops entries; the retire walk reclaims descriptors; freed space is reused (G3.8) | **Compliant**; no domain-deletion lifetime (that would be an arena) |
| Deopt metadata, frame-state layouts, carried IR for T0 resume | inside immutable modules | constants | **Compliant** |
| Frame-state records at deopt time | instance GC heap | allocated per deopt, engine-collected; cleared locals recorded as null | **Compliant** |
| Class tables, base type/slot contract | base image (immutable) + base-CID value in Eve | immutable | **Compliant** |
| Per-instance vtables, ClassInfo, funcref slots | instance GC heap / wasm globals | engine state; swapped per instance to the shared code-table version | **Compliant** (not Eve memory) |
| Heap snapshot | data segments in the module | immutable; loaded into the GC heap by generated code | **Compliant** |
| Pin regions (Eve intrinsic E5) | Eve epoch pins | bounded; released on the taking thread; never held across a park | **Compliant** with those conditions |
| Inline `swap!` (E6) | Eve | inlines VSv1's `collectRetireOffsets` walk exactly; never substitutes it (G9.4 differential) | **Compliant only if** it is that walk exactly |
| Per-node KV position cache | Eve side block | write-once, CAS-latched, like the DGS1 digest cache | **Decision D1** |
| Continuation stacks | engine-managed (JSPI / stack switching) or GC-heap frames (selective coroutines) | engine or GC state | **Compliant** |
| Compiler IR during a compile | compiler body's GC heap | per compile; dropped | **Compliant** (not Eve memory) |
| Closure transport | Eve values + class name | values travel, references never | **Compliant** |
| Epoch minimum (256 worker slots + heartbeats) | Eve | inherited (Eve divergence D4) | **Not added by this plan** |
| Reduce dispatch-ladder splice pass (C0, G0.2) | compile time — a TeaVM model-optimization pass in the fork's `fix/` tree; emits code only, no runtime structure | pattern-matched rewrite at `clojure.core$reduce` entry points: dispatch ladder in stock protocol order (IReduceInit → stock `.reduce` call; IChunkedSeq → the chunk loop spliced into the caller's frame, its seq local overwritten per chunk; else the original protocol call byte-identical); holds no state, allocates no runtime data | **Compliant** — a code-shape transform only; no state outside atoms is created (row added 2026-11-10, campaign bank 47, on holder 10's scoped design; built by holder 11) |

---

## 11. Operator decisions

### 11.1 Already answered by standing rulings, and applied

- **Var redefinition semantics** (05 Q2, 04 Q2): "the head is core.clj" with the `:jvm` reference. Direct-linked callers
  ignore redefinition; others see it, on every worker (§3.13, C7).
- **Non-V8 hosts** (former D2): the body runs on Node and wasmtime ("We have a wasmtime host. And we have a node host";
  the full-WASM directive; "one cohost, isomorphic across … nodes"). §3.14.
- **Run-time compiler host**: in wasm ("It needs to be in wasm", RULING-V). No JVM sidecar.
- **Profile counters and per-instance memo state** (former D3): the operator's 2026-10-29 "memo tricks that are kept
  safe per thread". §10.
- **Both topologies**: "We want both options implemented" (RULING-V). C1 gates both.
- **The interpreter as a deopt target** (02 Q2): an engineering choice; "no sci yet" concerns SCI, not a bytecode
  interpreter.

### 11.2 Engineering choices, decided in the plan

- **Engine floor (former D1).** Node 24 now: installed, JSPI on by default, deopt available behind a flag [ran it:
  plan, X6, X8]. M18 decides whether Node 26 replaces it: if Node 26's defaults (deopt, `call_indirect` inlining) move
  bench2 + hp outside the floor and do not worsen M16, Node 26 becomes the floor. Node 22 stays a correctness host. The
  design relies on engine deopt nowhere.
- **Code-domain growth (former D5).** Withdrawn: it rested on a misreading. "Forget" means the bytes are not scrubbed;
  the freed space is reused [read in source: vs/docs/memory-model.md:51-53]. G3.8 confirms it.

### 11.0 Decided by the operator, 2026-11-10 (~13:05 ET)

The operator, verbatim, on D1–D4 below: "Go with the obvious answers. I think these will be fine." Each takes its
recommendation:
- **D1:** the write-once, CAS-latched key/value side block (no host format change).
- **D2:** GraalVM Web Image is permitted as an offline build tool for the base image, if M17 shows it beating TeaVM;
  the TeaVM fork stays for T0/3a/T2.
- **D3:** `future`/`agent`/`pmap` run concurrently on the submitting instance, and in parallel on other workers only
  over Eve values. Revisit when shared-everything threads ships.
- **D4:** no bare epoch word. Every "epoch word" in this plan (§3.13, C1 item 6, C7 item 2, the diagram) is built as a
  **version field inside the registry atom's value**, read through the root under the reader's pin. If M11 shows the
  pin cost is too high for per-call guards, the fallback is the root-reference comparison with the instance pinned
  for the life of its cache, which also keeps the state inside the atom. M11 measures it.

### 11.3 Genuine decisions

**D1 — Per-node key/value position side block in Eve** (Eve's step-3 wall, 33% of lookup samples [read in doc: 06]).
- The choice: a write-once, CAS-latched side block, the same form as the DGS1 digest cache; or an in-format offset
  table, which is a format change across every host. (DGS1's header says only "decided 2026-10-25", with no operator
  quote [read in doc: critique-alignment.md §5, citing eve/src/eve/digest.cljc:1-3], so it is cited as a precedent, not
  as a sanction.)
- **Recommendation:** the side block, because it changes no host's format; C9's G9.2 measures whether it is needed.

**D2 — GraalVM Web Image as an offline build tool** (asked only if M17 shows Web Image beating TeaVM's geomean outside
the floor).
- `web-image/` is GPL 2 without the Classpath Exception [read in doc: 08 §3.2]. Used as a build tool on our machines,
  the question is about the tool, not our output [inference; not legal advice].
- **Recommendation:** if M17 wins, permit offline use for the base image, with the TeaVM fork kept for T0/3a/T2 and
  late linking against Graal's layout as the first risk to retire; if M17 does not win, nothing is asked.

**D3 — Where `future`/`agent`/`pmap` run, and what crosses workers.**
- Wasm GC objects cannot be shared across workers today (§3.8). To keep stock identity and run-at-most-once semantics,
  `future`/`agent`/`pmap` run as virtual threads on the submitting instance (concurrent, not parallel). Parallel
  execution on other workers happens only for closures whose captures are all Eve values, marked parallel (`pmap` over
  Eve data). A Var root or shared atom value that cannot be an Eve value stays on its instance; other instances get a
  defined error naming it.
- Results equal the JVM's in every case the gates test; what differs is that CPU-bound `future`s over non-Eve data do
  not run in parallel.
- **Recommendation:** accept, and revisit when shared-everything threads ships (it is behind `--experimental-wasm-shared`
  on Node 24 [ran it: plan]); G10.5 and G1.14 hold the semantics.


**D4 — The epoch words (§3.13, C1 item 6, C7 item 2) against the memory law.** Added by the lead at commit time, after
the review.
- The design needs every worker to notice, in one load, that a shared registry (Var roots, protocol and multimethod
  tables, class registry, code table) has changed. As written, writers atomically bump a bare word in memory 1. That is
  shared state outside an atom. The law, verbatim: "MEMORY: atoms all the way down — state lives in atoms, temporaries
  in the scope's local atom; no journals, no liveness scans, no counters on headers, no arenas. If your design seems to
  need one, stop and report instead of bolting it on." [read in doc: IMPL-PLAN.md §5]. The word is not on a header and
  is not a journal or a scan. But it is a counter, and it lives outside the atom it describes. So it is reported here,
  not built.
- Candidates that keep the state inside the atom:
  - (a) The guard loads the registry atom's root reference and compares it with the root the instance last applied. A
    root changes on every `swap!`. Risk: a retired root's block can be reused at the same offset, so "unchanged" can be
    a false negative unless the instance holds a pin while it caches the root. Unknown until a pin-cost measurement
    (M11's shared-state check) is run.
  - (b) A version field inside the registry atom's immutable value, read through the root under the reader's pin.
    The state stays in the atom; a check costs two loads plus a pin.
- **Recommendation:** (b). If M11 shows its pin cost is too high for per-call guards, take (a) with the instance
  pinned for the lifetime of its cache. Either way the bare word is not built until this is answered.

---

## 12. Sizes and measurements

**What we take ownership of** (TeaVM 0.14.1 source, lines) [read in doc: 01 §8]:

| Component | Lines |
|---|---|
| parser | 4,103 |
| model + passes | 33,364 |
| dependency analysis | 6,665 |
| AST decompiler | 7,478 |
| `backend/wasm` (incl. runtime, intrinsics) | 43,773 |
| `cache/` | 5,213 |
| classlib | 175,503 |

**Measured costs that bound the work:** whole-program build 27.7–37.6 s [ran it: 05, 07]; GUFA pass 473.6 s [ran it:
07]; one class through today's TeaVM 0.67 s [read in doc: TEAVM-STAGE1.md]; small-module install 0.32 ms [ran it: 03];
worker load from a shared Module 84–105 ms [ran it: 06]; JSPI round trip 113 ns [ran it: X7].

**Comparable efforts with a cited basis:** jank's Clojure-level SSA IR took about six weeks for one author [cited:
jank-lang.org 2026-05-08], built from source forms, not bytecode, so it does not size C6a. Scala.js's incremental
optimizer: incremental runs 10–100× faster than batch [cited: OOPSLA 2016] — a speed figure, not effort.

**Effort for every stage is unknown until its sizing measurement runs** (each stage names one in §6). The measurements:

| ID | Measurement | Settles | Stage |
|---|---|---|---|
| M1 | Build TeaVM 0.16.0 and HEAD; precise run on bench2 with histograms; rerun bench2; rerun E2 | fork base; vtable-slot defect | C0 |
| M2 | `--trace-gc` + `--max-old-space-size=64` on the locals-clearing build | R2; G0.2 | C0 |
| M3 | `--cpu-prof` attribution, repeated at every checkpoint | next stage's targets | C0, all |
| M4 | Open-world dispatch / type-test microbench, V8 and wasmtime | R3 | C2 |
| M5 | Bisect the binaryen closed-world trap; payoff on bench2 | O18 | C0 |
| M6 | Late-link after closed-world rewriting **with the C2 contract exported**; gain and correctness | R4; G4.4 | C4 |
| M7 | AOT vs run-time time split of mailbox traffic on the JVM seat (Clojure CLI installed in C0) | R5; 3a; C8 start | C0 |
| M8 | bench2 + hp on Node 24 with `--wasm-deopt --wasm-inlining-call-indirect` | what engine deopt adds | C0 |
| M9 | The fork compiled to Wasm GC: does it build; one-class and one-region compile latency in wasm | R10; 3a host; G8.2 | C2 |
| M10 | Per-module overhead for N late modules | R6 | C2 |
| M11 | Epoch-check cost: back-edge and post-call, as atomic loads from memory 1, at `reduce`/transducer call density | R9; G7.4 | C1, C7 |
| M12 | Per-workload allocation counts (heap profile) | O2/O4/O23 priority | C0 |
| M13 | Heap-snapshot load time vs ~230 ms ns-init, one-namespace prototype walker | G3.1; walker vs registry restore | C3 |
| M14 | Saturating solver prototype: time and memory on clojure.core — only after G2.7 names a consumer | R1 | C2 |
| M15 | Cherry-pick cost over one upstream month (2026-11) | R11 | C0 |
| M16 | X1–X4 on the Stage-1 image: one hot `reduce` site calling a late-linked fn; 1 and 4 workers; Node 22/24/26 ± `--wasm-deopt`; `call_indirect` vs `call_ref` at unstable sites | R7; §3.12 site form; C5 targets; C8 start | C0 |
| M17 | GraalVM Web Image: build the bench2 AOT jar with `native-image --tool:svm-wasm`; build time, memory, size, bench2 times | R19; D2 | C0 |
| M18 | Install Node 26; print `--v8-options`; bench2 + hp with defaults and with deopt flags | engine floor (§11.2) | C0 |
| M19 | Compilation-hints probe: one module with `call_targets`/`branch_hint`, Node 24 flag and Node 26 | O21 | C0 |
| M20 | Loop chunking: chunk size N and cost, chunked vs unchunked on short and long loops | R16; O20 | C0 |
| M21 | Profile one 0.67 s single-class TeaVM build | 3a's expected delta | C0 |
| M22 | One cohost per thread: VS + TeaVM co-resident, one mailbox/scheduler/atom layer; resident size, call cost | G10.6 | C10 |
| M23 | Continuations on wasmtime: stack switching vs selective coroutine transform, one park/resume path | R18; C10 | C10 |
| M24 | `i31ref` small-`Long` path on `fib-boxed` only | whether O23 moves before C11 | C6b |

---

## 13. References

**Research and review** (index: [`teavm-compiler/README.md`](teavm-compiler/README.md)):
- [01-teavm-internals.md](teavm-compiler/research/01-teavm-internals.md): TeaVM IR, optimizer, analysis OOM, Wasm GC
  dispatch, keep/replace verdicts.
- [02-sota-jit.md](teavm-compiler/research/02-sota-jit.md): HotSpot, Graal, V8, JSC, Cranelift; mapping to Wasm.
- [03-wasm-platform.md](teavm-compiler/research/03-wasm-platform.md): Wasm 3.0 status, engine matrix, V8
  optimizations, swap test, deopt design.
- [04-jvm-goodies.md](teavm-compiler/research/04-jvm-goodies.md): Clojure's bytecode census, Leyden, Loom, Valhalla,
  Panama, priorities.
- [05-clojure-hotpaths.md](teavm-compiler/research/05-clojure-hotpaths.md): 33-workload bench, HotSpot ablations,
  TeaVM profiles, run-time code under cohost.
- [06-cohost-eve.md](teavm-compiler/research/06-cohost-eve.md): two-memory design, shared-memory probes, Eve
  intrinsics, threads, code/profile cache, law check.
- [07-measure.md](teavm-compiler/research/07-measure.md) and
  [07-measure-raw.txt](teavm-compiler/research/07-measure-raw.txt): headroom, the lazy-seq leak, binaryen and V8 flags.
  07's run times are labelled "3:26–4:05 PM ET", but this box's clock read 11:01 AM ET when the draft was written
  [ran it: plan, `date` = 16:01 UTC]; 07's times appear to be UTC labelled as ET.
- [08-prior-art.md](teavm-compiler/research/08-prior-art.md): J2CL, Web Image, CheerpJ, Kotlin/Dart/Scala.js, jank,
  run-time code on Wasm, build vs adopt.
- Critiques: [feasibility](teavm-compiler/critique-feasibility.md) (probes X1–X9, sources in the critic's scratchpad
  `/tmp/claude-0/-home-user/1afe056b-56b2-5888-9bbe-8281a1634c53/scratchpad/crit/`, session-local),
  [alignment](teavm-compiler/critique-alignment.md), [strategy](teavm-compiler/critique-strategy.md).

**Team docs:** [TEAVM-STAGE1.md](TEAVM-STAGE1.md), [TEAVM-PLAN.md](TEAVM-PLAN.md),
[TEAVM-SPIKE-REPORTS.md](TEAVM-SPIKE-REPORTS.md), [TEAVM-E1-E2.md](TEAVM-E1-E2.md), [IMPL-PLAN.md](IMPL-PLAN.md),
[TOPOLOGY.md](TOPOLOGY.md), [RULING-V.md](RULING-V.md), [RULING-DEFAULT-FLOW.md](RULING-DEFAULT-FLOW.md),
[STATUS.md](STATUS.md), [../MULTI-BODY-PLAN.md](../MULTI-BODY-PLAN.md), [JVM-BODY-SURVEY.md](JVM-BODY-SURVEY.md) (its
TeaVM-WASI claim is stale: TeaVM 0.14.0 removed WASI [read in doc: 08 §3.4]).

**Local sources:** TeaVM 0.14.1 `/home/user/w/teavm-spike/smoke/srcjar/{core,classlib}`; cohost `/home/user/cohost.cljc`;
Eve 0.9.3.1 `/home/user/mb931/eve`; Clojure 1.12.0 jars under `/root/.m2/repository/org/clojure/`; pipeline
`/home/user/mb931/multi-bodied/teavm/`; Stage-1 bench image `/home/user/w/tvm1/out/bench/classes.wasm`.

**External** (as cited by the reports and critiques):
- TeaVM: https://github.com/konsoletyper/teavm ; releases https://github.com/konsoletyper/teavm/releases ; issue #926
  https://github.com/konsoletyper/teavm/issues/926
- Wimmer et al., saturation, PLDI 2024, doi 10.1145/3656417
- V8: https://v8.dev/blog/wasm-speculative-optimizations ; https://v8.dev/blog/wasm-gc-porting ;
  https://v8.dev/blog/leaving-the-sea-of-nodes ; https://v8.dev/blog/maglev ; https://v8.dev/docs/wasm-compilation-pipeline
- Node 26 / V8 14.6 (via critique-strategy.md): https://nodejs.org/en/download/archive/v26.1.0
- WebKit B3: https://webkit.org/blog/5852/introducing-the-b3-jit-compiler/
- Cranelift aegraph: https://cfallin.org/blog/2026/04/09/aegraph/
- Binaryen GC guidebook: https://github.com/WebAssembly/binaryen/wiki/GC-Optimization-Guidebook
- Wasm proposals: https://github.com/WebAssembly/proposals ; custom descriptors
  https://github.com/WebAssembly/custom-descriptors ; compilation hints https://github.com/WebAssembly/compilation-hints ;
  shared-everything threads https://github.com/WebAssembly/shared-everything-threads ; stack switching
  https://github.com/WebAssembly/stack-switching
- Wasmtime: https://bytecodealliance.org/articles/wasmtime-gc ; https://docs.wasmtime.dev/stability-wasm-proposals.html
- JEPs: https://openjdk.org/jeps/401, /444, /454, /483, /491, /500, /502, /506, /515, /516, /531, /539, /543, /544
- Stadler et al., Partial Escape Analysis, CGO 2014; Würthinger et al., PLDI 2017, doi 10.1145/3062341.3062381;
  Deoptless, https://arxiv.org/abs/2203.02340 ; Ramsey, Beyond Relooper, ICFP 2022
- Serrano & Findler, MPLR 2025: https://users.cs.northwestern.edu/~robby/pubs/papers/mplr2025-sf.pdf
- Doeraene & Schlatter, OOPSLA 2016
- jank IR: https://jank-lang.org/blog/2026-05-08-optimization
- J2CL: https://github.com/google/j2cl ; GraalVM Web Image: https://www.graalvm.org/dev/reference-manual/web-image/ ;
  https://github.com/oracle/graal ; CheerpJ: https://cheerpj.com/docs/explanation/architecture ; .NET jiterpreter:
  https://github.com/dotnet/runtime/blob/main/docs/design/mono/jiterpreter.md ; v86:
  https://github.com/copy/v86/blob/master/docs/how-it-works.md
- Clojure compilation: https://clojure.org/reference/compilation ; CLJ-1814 https://ask.clojure.org/index.php/3304

---

## Appendix A. Review disposition

One line per required change. "Applied" names where.

**Feasibility critique** ([critique-feasibility.md](teavm-compiler/critique-feasibility.md)):
- R-1 shared Clojure state across workers — **applied**: §3.13 (instance model), epoch words in memory 1, two-tier Atom,
  `future`/`agent`/`pmap` on the submitting instance (D3), G1.14, G1.15, G7.1 cross-worker row, G10.5.
- R-2 no wasm OSR — **applied**: O20 is loop chunking (§3.7 item 5), M20, G4.6 (T1) and G8.4 rewritten (entered once vs
  many calls).
- R-3 engine speculation shared per Module — **applied**: §3.12 design rule, uniform installs (§3.10), M16 in C0 before
  C5, G2.5/G8.1 multi-worker, G5.6.
- R-4 stage order — **applied**: C6a before C5, C6b after; G5.1 replaced by a C5-reachable gate and boxing moved to
  G6.4; M9 in C2 as 3a's precondition with G2.10 size gate; T0 interprets AOT methods (C2 item 3, G7.7); T2 moved out of
  G7.1 into G8.5.
- R-5 T0 representation and class lifetime — **applied**: `$Interp<C>` model (§3.6), zero-modules condition in G2.1,
  G2.6 memory-flat eval loop.
- R-6 deopt gaps — **applied**: resume target chosen by G7.7; ordinary calls for inner frames; handlers and monitors;
  frame states in T0's IR coordinates; cleared locals null (§3.3, G7.6); M11 extended to post-call atomic loads (G7.4).
- R-7 JSPI under JS frames — **applied**: C10 deliverable 3 build-time rule, G10.4.
- R-8 closed-world vs open-world — **applied**: O18 over sealed types only, gain measured with the contract exported
  (M6, G4.4), `final` only on `ACC_FINAL`, per-slot VT mutability (G4.7).
- R-9 C5 repeating V8 — **applied**: O3 restricted, G5.5 inlined-site count, M8/M16 before C5.
- R-10 heap snapshot heap — **applied**: in-image generated walker named (C3 item 1) and reconciled with 06 §4.4,
  re-run list, G3.5 snapshot equivalence.

**Alignment critique** ([critique-alignment.md](teavm-compiler/critique-alignment.md)):
- 1 shared runtime state — **applied** (merged with R-1): §3.13, §10 rows, G1.14 (the critic's G7.5).
- 2 JVM sidecar, JS dependence, D2 — **applied**: sidecar removed; D2 moved to answered; §3.14 import inventory, G1.9,
  G1.11; wasmtime continuation path (M23); O26 committed.
- 3 memory-0 allocator verdict — **applied**: re-verdicted non-compliant, deleted in C1 (G1.12); the first step the
  critic asked for (who calls `Heap.alloc`) was run: only the JS-glue exports [ran it: plan, §2.6].
- 4 head and one cohost per thread — **applied**: §3.11 and C3 agree (cohost boot at build time on the image, snapshotted);
  G3.6; G10.6 with M22.
- 5 §11 decisions — **applied**: former D2 (hosts) and D3 (counters) moved to "answered" and applied; former D5
  withdrawn (memory-model.md:51-53), replaced by G3.8; former D1 (engine floor) decided as engineering by M18; the Eve
  side block (former D4) is the new D1, without "sanctioned". New D2 (Web Image licence, conditional on M17) and D3
  (cross-worker semantics) come from the strategy and feasibility critiques.
- 6 §10 missing rows and citations — **applied**: rows added for counters, cursor, T0 site state, `satisfies?` memo,
  intern table, wait word, epoch words and last-applied epoch, shared tables; carve-out and rule 26 cited at
  `/home/user/atom.broker/CLAUDE.md:399-405`.
- 7 scoreboard, expected deltas, noise floor — **applied**: §6.0 scoreboard (2.947× / 4.56×), per-stage expected delta
  and sizing measurement, instrument rebuilt in C0 with G0.1.
- 8 rule-19 quotes — **applied**: "size of the prize" replaced by the micro/app figures; universal "every shipped system"
  claims narrowed to the three cited; "comparable" jank claim qualified; "nobody has one" re-based on 08's survey;
  "cheapest first" replaced by measured-share order; "no extra cost" removed; "99%" restated with its two-workload,
  one-instance basis; G2.2 re-based on the JVM per-shape figure; G9.3 set to 0.85 µs; G3.1 re-based on the JVM's cold
  start in the same session; "nothing to build" removed.
- 9 JVM goodies without stages — **applied**: every §5 row has a stage and gate; engine-flag gating for custom
  descriptors and WasmFX-class features (flags confirmed on Node 24 [ran it: plan]).
- 10 IMPL-PLAN §5 law — **applied**: EVJ1 adapter in C1 (G1.7), installs in C0, cold medians (§6.1).
- 11 Route 1 gate, R14 placement — **applied**: G1.17, G1.18 in C1.
- 12 `Eduction` defect — **applied**: C1 item 7, G1.13.
- 13 provenance tags — **applied**: teammate readings retagged [read in doc: NN]; "[computed]" defined; line-84 figures
  re-run (2.947×/1.294×).
- 14 mapping to plans in force — **applied**: §6.4. IMPL-PLAN (d) is not covered by the critique or this plan; marked so.
- 15 "eve data backend" reading — **applied**: §3.9, with the revisit condition.

**Strategy critique** ([critique-strategy.md](teavm-compiler/critique-strategy.md)):
- S-1 C0 quick wins; solver out of C1 — **applied**: C0 with no predecessors; C4/C5 no longer behind any analysis; solver
  in C2 behind G2.7.
- S-2 start-up after C0 — **applied**: C3 depends on C0 (G3.6 alone also needs C1's `Eduction` fix).
- S-3 Node 26 — **applied**: M18 in C0; engine floor decided by it (§11.2).
- S-4 closed-world conflict — **applied** (merged with R-8): M5 + payoff in C0, sealed-only or removed (G4.4).
- S-5 Web Image spike — **applied**: M17 in C0 before the solver and the walker; D2 opens only if it wins.
- S-6 deopt prize and conditionality — **applied with one change**: restart deopt and invalidation first; resume deopt
  and T2 stay in scope (the operator asked for TurboFan-style tiers), but their start is triggered by named residual rows
  and M7/M16, and a checkpoint that finds no such residual reports to the operator rather than silently dropping them.
- S-7 T0 first, 3a by measurement — **applied**: C2 items 3 and 6; M7 and M21 in C0.
- S-8 checkpoints — **applied**: §6.3.
- S-9 instrument first — **applied** (merged with alignment 7): §6.1, G0.1.
- S-10 HotSpot-class VM pieces — **applied**: conformance suite (G0.9), differential fuzzing, deopt stress (G7.5),
  application rows (§6.0), tools (C5 item 9, G5.9), local regression gate (§6.1).
- S-11 fork base and cherry-pick cost first — **applied**: M1 and M15 in C0.

No required change was rejected.

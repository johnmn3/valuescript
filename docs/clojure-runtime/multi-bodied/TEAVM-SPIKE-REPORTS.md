# TeaVM-in-TeaVM — investigation reports (2026-11-10)

Four investigations and a skeptical critique, run for the plan in TEAVM-PLAN.md. Each claim is tagged by its author (ran it / read in / general knowledge). Working files: /home/user/w/teavm-spike/ on the box that ran them (not in the repo).

---

## teavm-internals

KEY: teavm-internals — report

Work dir: /home/user/w/teavm-spike/teavm-internals/ (clones `teavm/` @ bbc601c 2026-11-09, version 0.17.0-SNAPSHOT; `teavm-javac/` @ 0340fab 2026-11-09; playground artifacts in `dl/`; static wasm section parser `run/wasminfo.py`).

NOT DONE (blocked, not skipped by choice): I wrote a node script to actually run the playground's compiler.wasm (compile hello-world, time it, dump the generated module's imports/exports). The session's permission classifier refused to execute the downloaded module ("Code from External"). So every timing / "what does the generated module import" claim below is from source or static binary parsing, not from execution. That run is the cheapest next experiment and needs a permission grant.

## (a) Backends

1. HEAD has exactly three targets: JAVASCRIPT, WEBASSEMBLY_GC, C. The classic linear-memory WebAssembly backend and the WASI target no longer exist in the tree. — read in teavm/tools/core/src/main/java/org/teavm/tooling/TeaVMTargetType.java; `core/.../backend/` contains only c, javascript, lowlevel, wasm (all WasmGC*).
2. The playground uses Wasm GC only (`new WasmGCTarget()` hard-coded). — read in teavm/bootstrap-compiler/core/src/main/java/org/teavm/compiler/bootstrap/TeaVMBootstrapCompiler.java (doCompile).
3. The published compiler.wasm needs a JS host: 48 function imports from modules teavmJso(32), wasm:js-string(7), teavm(5), teavmConsole(2), teavmDate, teavmMath. No WASI imports. So "TeaVM-in-TeaVM under wasmtime" does not exist today; it is browser/node + JS glue. — ran it (static parse of dl/compiler.wasm with run/wasminfo.py).
4. Wasm GC object model (read in core/.../backend/wasm/generate/classes/WasmGCClassGenerator.java, WasmGCClassInfoProvider.java, generate/methods/WasmGCVirtualCallGenerator.java):
   - Object = GC struct, field 0 = ref to vtable struct, field 1 = monitor, then instance fields; Java subclass = wasm struct subtype (`setSupertype`).
   - VTable = separate GC struct per class ("VT<Class>"), field 0 = ref to class-info struct, then one funcref-typed field per virtual method; subclass vtable struct is a subtype of the parent's.
   - Virtual call = `struct.get obj.vt` → `ref.cast VT<declaring>` → `struct.get slot` → `call_ref`. No wasm table is used (compiler.wasm has no table section; one declarative elem segment).
   - Interface calls use the SAME mechanism: there are no itables. WasmGCVirtualTableBuilder folds interfaces into the single-inheritance vtable-struct chain ("liftInterfaces", "mergeTrivialInterfaces", merging unrelated interfaces at the same depth into one table). Slot positions for interface methods therefore depend on the whole set of classes and which interfaces they implement.
   - Arrays = struct {vt, monitor, data: wasm GC array}. Strings = Java String struct over a char array; constants are one immutable global per literal, filled at start from a data segment (WasmGCStringPool.java).
   - Static fields = one wasm global each. Class initialiser = a nullable funcref global "<Class>@initializer" (only when ClassInitializerAnalysis says init is dynamic), plus a module-level init function that fills class-info/vtable structs.
   - Exceptions = one wasm tag for all Java throwables, exported as `teavm.javaException`.
   - Types: struct types that are structurally identical get forced into a shared rec group to keep them distinct ("nominal", model/WasmTypeGraphBuilder.java addNominalStructures); other rec groups are the SCCs of the type graph (model/WasmModule.java). compiler.wasm has 14,367 types, 32,323 functions, 26,060 globals.

## (b) Whole-program assumptions vs. adding a class later

Each read in the named file under teavm/core/src/main/java/org/teavm/.

| Mechanism | What it assumes | Can it be switched off? |
|---|---|---|
| Dependency analysis / DCE (dependency/*, vm/TeaVM.java `link`) | Only classes, methods, fields reachable from the entry point are emitted; `Linker` cuts the rest. Always runs. | No off switch. Pinning exists: `ReflectionSupplier` (core/.../classlib/ReflectionSupplier.java), `ReflectionPolicy` SPI (extension/spi/.../reflection), `DependencyPlugin`/`linkMethod(..).use()`, `TeaVM.preserveType`, `@Export`. To keep the whole Clojure runtime callable from later classes you would have to pin essentially everything. |
| Devirtualisation, inlining, class-init elimination (vm/TeaVM.java eagerPipeline) | Closed class hierarchy. | Yes: `TeaVMOptimizationLevel.SIMPLE` skips devirtualize, inline and ClassInitializerAnalysis (lazy pipeline). Levels are SIMPLE / ADVANCED / FULL. |
| "strict" flag | Not an optimisation level. It only inserts null / bounds / division checks (backend/wasm/WasmGCTarget.java lines ~226-256). | n/a |
| "incremental" flag (tools/core/.../TeaVMTool.java) | Disk caches of parsed classes/programs, forces SIMPLE, and calls `vm.addVirtualMethods(m -> true)` so no method is treated as non-virtual. It still re-emits the whole output every build. It is not separate compilation for JS or Wasm. | — |
| VTable layout (backend/wasm/vtable/WasmGCVirtualTableBuilder.java) | A slot exists only for methods that appear at some virtual call site in the program (`methodsAtCallSites`); interface slots depend on the global implementor set. | Partial: `addVirtualMethods(m->true)` and WasmGCTarget's `additionalMethodsOnCallSites` hook can force slots. A new class that only SUBCLASSES an existing class and overrides existing slots fits the frozen layout. A new class implementing a new combination of interfaces does not. |
| instanceof / checkcast type ids (model/classes/TagRegistry.java, generate/classes/WasmGCSupertypeFunctionGenerator.java) | Each class gets a DFS-preorder integer tag; `x instanceof C` is a range test on tags, with the ranges hard-coded as constants in a generated function per type. Interface tests hard-code the list of implementor ranges. | No. A new class has no tag inside its parent's range and is invisible to existing interface checks. This is the hardest blocker for Clojure (`instanceof IFn`, `ISeq`, etc. on newly defined classes). Would need a different scheme (e.g. reserved tag gaps or `ref.test` everywhere; `ref.test` is already used when "canCastNatively"). |
| String constants | Per-module globals + data segment. A second module makes its own String objects; `==` identity across modules differs, `intern` pool is JS-side weak refs. | Tolerable. |
| Type identity across modules | Wasm has no type imports; equality is structural per rec group. The "nominal" trick makes a struct's identity depend on which structurally identical siblings exist in that module. A second module must re-emit byte-identical rec groups for every base type it touches. | Nothing in TeaVM does this. |
| Exceptions | Single tag; a second module must import the base's tag (base already exports it). | Easy. |

Precedent inside TeaVM for open-world codegen: the C backend's incremental mode builds NO vtable provider and NO TagRegistry (`!incremental ? ... : null`, backend/c/CTarget.java lines 446-448) and dispatches virtual calls by method id through a `TEAVM_VC_METHOD(receiver, methodId, ...)` runtime lookup (backend/c/generate/CodeGenerationVisitor.java generateIncrementalVirtualCall). So the author has built per-class separate compilation once — for C only. Nothing equivalent for Wasm GC.

## (c) How teavm-javac makes and loads the second module

1. The compiler module exports 11 things; the API is two functions, `createCompiler` and `installWorker`; the rest are runtime hooks (`teavm.javaException` tag, `teavm.memory`, JS exception helpers). — ran it (static parse).
2. Flow: `compile()` runs javac → class files in memory → `generateWebAssembly({mainClass,...})` → `TeaVMBootstrapCompiler.compile` → a full `TeaVMBuilder(...).build()` over [runtime-classlib-teavm.bin + the new classes], default level ADVANCED → bytes fetched with `getWebAssemblyOutputFile("app.wasm")`. — read in teavm-javac/compiler/src/main/java/org/teavm/javac/Compiler.java and TeaVMBootstrapCompiler.java.
3. The output is a complete standalone program: it contains its own copy of every classlib class it reaches, its own heap objects, own string pool, own type section. It imports only the JS runtime (same `compiler.wasm-runtime.js` `load()`), nothing from the compiler module. — read in TeaVMBootstrapCompiler.java (classlib source composed into every compile) and teavm-javac/README.md example.
4. The playground loads the output in a separate iframe (teavm-javac/ui/src/main/webapp/frame.js: `load(request.code)` then `module.exports.main([])`), communicating by postMessage. It shares nothing with the compiler module — not even a JS realm.
5. Sizes: compiler.wasm 4,126,432 bytes (javac + TeaVM in one module; code section 3.1 MB); runtime-classlib-teavm.bin 2,377,497 bytes; compile-classlib-teavm.bin 199,668 bytes; runtime JS 11,642 bytes. — ran it (downloaded from https://teavm.org/playground/).
6. Compile time: not stated anywhere in either repo. README says only that the parsed classlib is cached across compiles on a reused compiler instance (`PreOptimizingClassHolderSource` built once). — don't know the number; unmeasured because execution was blocked.
7. The bootstrap compiler is now an upstream published artifact, `org.teavm:teavm-bootstrap-compiler` (teavm/bootstrap-compiler/core, 665 lines), not a playground-only hack.

## (d) Dynamic linking / multi-module support

1. Issue #926 "[WASM] Dynamic linking" (2024-06): maintainer's answer, quoted by the fetch tool: "No, it's not possible, and I hope will never been." Reason given was the classic backend's separate heaps; he said he would rather invest in the GC spec so modules could communicate via JavaScript objects. Closed. — read in https://github.com/konsoletyper/teavm/issues/926 (via page summary; I could not read the comments through the API).
2. Issue #1021 "Split compilation" (2025-04, open): a third party's hack emitting one CommonJS file per class for the JS backend (stable identifiers, string interning disabled, `JavaScriptTarget.emit()` called per class). JS only; not merged. — read via GitHub search API body.
3. Issue #333 "Dead-for-now code splitting" (2018, open). — title only.
4. The one place TeaVM itself loads a second TeaVM-built wasm module at run time is the "extensions" module in the bootstrap compiler. It talks to the compiler module only through JSObject proxy interfaces (`BridgeGuestModule extends JSObject`, extension/bridge/...). Even the author's own two-module design shares no types, no objects, no heap structures — it goes through JS.
5. `ClassLoader` emulation is 79 lines: getParent, getSystemClassLoader, getResourceAsStream. No defineClass, no loadClass. — read in teavm/classlib/src/main/java/org/teavm/classlib/java/lang/TClassLoader.java.

## (e) Driving the compiler on in-memory class bytes

Easy and already done upstream. `ByteArrayResourceProvider.addResource(name, byte[])` → `ClasspathClassHolderSource` → `TeaVMBuilder(target).setClassSource(..).setResourceProvider(..).build()`, output through an in-memory `BuildTarget` (`MemoryBuildTarget`). About 40 lines of glue in TeaVMBootstrapCompiler.doCompile. The WasmModule model also already supports importing functions and globals from an arbitrary module name (`WasmFunction.setImportModule/Name`, `WasmGlobal` likewise; user-level `@Import(module=..)`), and exporting functions via `@Export`. What it lacks is any notion of "this class/type/vtable/global is defined in another module".

## Three facts that most help

1. TeaVM-in-TeaVM is real, maintained and small: a published `teavm-bootstrap-compiler` artifact, compiler.wasm = 4.1 MB including javac, in-memory class bytes in / wasm bytes out with an existing API.
2. Wasm GC puts every module's objects in the one engine-managed heap, and TeaVM's dispatch is `struct.get` + `call_ref` with no tables. A second module that declares identical struct types and receives base funcrefs/globals by import can, at the wasm level, hold base objects and install its own funcrefs in a vtable struct. For the commonest Clojure case — a fn class that subclasses an existing base class (AFunction/RestFn) and overrides existing slots — the frozen base vtable layout already has the slots.
3. `TeaVMOptimizationLevel.SIMPLE` plus `addVirtualMethods(m -> true)` already disables devirtualisation, inlining and class-init elimination, and the C backend's incremental mode shows the author has done open-world per-class codegen (dynamic method-id dispatch, no TagRegistry) once.

## Three facts that most threaten

1. The generated module today shares nothing with anything: it is a whole program with its own classlib copy, loaded in a separate iframe. "Link into the running program" is not a feature to enable; it is a new Wasm GC backend mode (import base types/globals/functions, reproduce base rec groups byte-for-byte including the "nominal" grouping, export essentially everything from the base). The maintainer's recorded position on dynamic linking is "not possible, and I hope will never been."
2. instanceof/checkcast use closed-world integer tag ranges baked as constants into base-module code, and interface dispatch slots come from a whole-program interface-merging pass. A class defined later is invisible to existing `instanceof Interface` checks, and deftype/reify/proxy with new interface combinations has no valid vtable position. Both need redesign in the base build, at a base-module speed cost.
3. DCE has no off switch and the compiler module needs a JS host (teavmJso, wasm:js-string imports; classic-wasm and WASI targets are deleted at HEAD). So the base must pin the entire Clojure runtime, and nothing here runs under wasmtime without JS.

## Single cheapest next experiment

Grant permission to run the already-downloaded playground module in node (script idea: load dl/compiler.wasm with dl/compiler.wasm-runtime.js, feed it class bytes via `addOutputClassFile`, call `generateWebAssembly`, repeat 3 times). It yields in minutes the three numbers the plan has none of: per-compile wall time warm and cold for a one-class input, the size of the emitted module, and its import/export list. If a warm compile of one tiny class costs seconds (it re-analyses and re-emits the reachable classlib every time), per-fn defineClass through this path is dead regardless of the linking work, and the design must change to emitting only the delta.

---

## wasm-linking

KEY: wasm-linking. Work dir: /home/user/w/teavm-spike/wasm-linking/ (a.wat, b.wat, b_badrec.wat, b_order.wat, b_final.wat, a2.wat, b2.wat, run.mjs, run2.mjs, bigrec.mjs, wt.py, cyc.wat, cyc.py, acyc.py; logs run2.log, bigrec.log).

VERDICT: the linking step works. A module compiled after the base is running can share the Wasm GC heap with it, in both Node 22 and wasmtime 50, with default settings. The threats are elsewhere: type-section identity with TeaVM's output, wasmtime's collector leaking cycles, and the fact that a guest cannot load code without a host import.

Tools: Node v22.23.4 (V8 12.4.254.21), binaryen and wabt from npm, wasmtime 50.0.1 from PyPI (wasmtime-py bundles the engine). No flags were passed anywhere.

## (a) Type identity across modules

- **ran it** — Types are canonicalised structurally across modules in one store. A and B each declare the same 3-type rec group (`$VT` struct, `$Obj` open struct, `$Meth` func). B imports A's `make : i32 -> (ref $Obj)` and reads a field of the A-allocated struct: `readA(42) = 42`.
- **ran it** — A late module can define a new subtype of a base type. B declares `$Sub (sub $Obj ...)` in its own rec group, allocates one with a vtable holding `ref.func` of B's code, and hands it to A. A's precompiled `invoke` does `call_ref` through the vtable and lands in B's code: result 12. This is the shape of defineClass for a new IFn or deftype.
- **ran it** — Three things break identity, each giving `LinkError: imported function does not match the expected type` at instantiation in Node:
  - an extra member in the rec group (b_badrec.wat);
  - the same members in a different order (b_order.wat);
  - `$Obj` declared final, i.e. without `sub` (b_final.wat).
- **ran it** — wasmtime 50.0.1 rejects b_badrec the same way: `incompatible import type for a::make`.
- **general knowledge, unverified** — Identity is the whole rec group plus the index within it, including declared supertypes, finality, field mutability and nullability. Type names do not matter.
- **ran it** — If the base uses one giant rec group, every late module must redeclare all of it. With 20,000 struct types in one group, the late module is 483,600 bytes, of which about 100 KB is a 20,000-global artefact of my generator, and costs 6.26 ms to compile and instantiate in Node. With 2,000 types it is 46 KB and 0.77 ms.
- **not established** — I could not confirm how TeaVM's Wasm GC backend groups its types; one search found nothing and I did not read the source.

## (b) What a late module can do to the base

- **ran it** — Import base functions and call them directly.
- **ran it** — Import a mutable global: B adds 100, A sees 103.
- **ran it** — Import the base's funcref table and append to it from wasm with `table.grow` + `ref.func`. A then reaches B via `call_indirect`, for both a plain `(i32)->i32` slot (result 42) and a GC-typed `$Meth` slot (result 1005).
- **ran it** — The host can do the same with `table.grow` / `table.set` from JS.
- **ran it** — Cleaner variant (a2/b2): the base exports `register(funcref) -> slot` and only the base touches the table.
- **general knowledge, unverified** — Linear memories are importable the same way; I did not test it.
- **general knowledge, unverified** — Base-to-new direct calls are impossible because a `call` targets the function index space fixed when the base was compiled, and imports bind once at instantiation. The base reaches new code only through a funcref: a vtable field, a table slot or a mutable global.
- Consequence: virtual and interface calls (every Clojure `IFn.invoke`) need no extra machinery. Only what TeaVM resolved statically at build time is closed to late code: devirtualised calls, removed methods, trimmed vtables.

Call cost in Node 22, 2e8 iterations (run2.log prints "ns/call" 1000x too high because of a unit slip in my script; these are the corrected values):

| Call | ns per call |
|---|---|
| A→A direct, same module (inlined) | 0.40 |
| A→A method, `call_ref` via vtable | 0.73 |
| A→B via `call_indirect` table slot | 3.0 |
| A→B method, `call_ref` via vtable | 3.7 |
| B→A imported function, including an allocation in A | 7.4 |

So a cross-instance call costs about 3 ns on this V8, against under 1 ns within a module. **general knowledge, unverified**: newer V8 is said to be cheaper here.

## (c) Host requirements

**Node / V8**
- **ran it** — Wasm GC, typed function references and `call_ref` work in Node 22.23.4 with no flags.
- **ran it** — One caveat with tooling: binaryen with `Features.All` emitted an import encoding Node 22 rejects (`unknown import kind 0x7f`). Restricting features to ReferenceTypes, GC, BulkMemory and MutableGlobals fixed it.
- **ran it** — Per-module cost for a 200-byte late module, synchronous `new WebAssembly.Module` + `Instance` + register through the base-owned table: 24.4 µs each across 20,000 modules. Instantiate-only is 17.8 µs. All 20,001 slots stayed callable; RSS was 281 MB, roughly 14 KB per live module.
- **ran it** — Trap: when every late instance imports the shared table and grows it by one, cost is quadratic. 5,000 instances hit the 2 GB heap limit and crashed, with the stack in `WasmDispatchTable::Grow`. Keep the table owned by the base, or grow it in large chunks.
- **general knowledge, unverified** — Chrome's main thread refuses synchronous `new WebAssembly.Module` above a small size limit; in a browser use async compile or a worker. Node has no such limit.

**wasmtime**
- **ran it** — GC is on with a default `Config()` in wasmtime 50.0.1. The same a.wasm / b.wasm test passes: second module instantiated into the same Store, struct shared, subclass dispatched from A, table grown from B, global shared.
- **ran it** — Compile + instantiate of the 323-byte late module costs about 2.3 ms each, roughly 100x Node's figure.
- **ran it** — The default collector leaks cycles. 30 million self-referencing 40-byte structs took RSS to 2,534 MB with nothing reclaimed; the same loop without the self-reference stayed at 32 MB.
- **read in https://docs.rs/wasmtime/latest/wasmtime/enum.Collector.html** — The deferred-reference-counting collector's cycles "will leak until the GC heap's store is dropped"; the copying collector, which does collect cycles, is described as "still under construction and is not yet functional".
- **read in https://docs.wasmtime.dev/stability-wasm-proposals.html** — gc, function-references, exception-handling and tail-call are Tier 1; Winch does not support them at Tier 1; stack-switching is Tier 3.
- **general knowledge, unverified** — Instances live as long as their Store, so late modules are never unloaded in wasmtime. In V8 an unreachable instance can be collected.

**A pure WASI command cannot load code into itself.**
- **general knowledge, unverified** — Core wasm has no instruction to create or instantiate a module, and WASI preview 1 and 2 have no such call. Stock `wasmtime run` therefore cannot host this design.
- The embedder must expose one host import, roughly `instantiate(bytes) -> ok`, which compiles the bytes and instantiates them into the same Store against the base's exports. In Node that is about 10 lines of JS; in wasmtime it is a custom Rust, C or Python embedder.

## (d) Prior art (all general knowledge, unverified — nothing fetched or run)

- **teavm-javac playground** — Emits a whole new, separate program module at run time. It proves the compiler runs inside wasm; it does not prove linking into a running heap.
- **CheerpJ** — A JVM in wasm whose JIT emits fresh wasm modules at run time and has the JS host instantiate them. This is the closest precedent to the proposal, though it uses linear memory, not Wasm GC.
- **.NET jiterpreter (Blazor / Mono wasm)** — Generates small wasm modules for hot interpreter traces at run time, instantiates them from JS and installs them in the shared function table. Shipping in production since .NET 8; it batches traces into modules to amortise per-module overhead.
- **Emscripten dynamic linking (MAIN_MODULE / SIDE_MODULE, dlopen)** — The standard pattern of a shared memory plus a shared, grown `__indirect_function_table`, with relocation through globals. Linear memory only; known for call overhead and size cost.
- **V8 and SpiderMonkey JITs compiled to wasm; weval** — weval specialises ahead of time (snapshot, then partial evaluation), precisely because a WASI guest cannot JIT. That is the precedent for the no-host-import limit.
- **Component model** — Static composition and shared-nothing between components. No run-time instantiation and no shared GC heap, so it does not help.
- **Module-count limits** — I know of no hard cap. I ran 20,000 instances and a 20,001-slot table in Node without trouble. V8's table size limit is about 10 million entries.

## Three facts that most help
1. A run-time-compiled module shares GC structs with the base, subclasses a base type, and is dispatched into by precompiled base code through the vtable — in Node 22 and wasmtime 50, no flags (ran it).
2. A small late module costs about 24 µs in Node, and 20,000 of them stayed live and callable (ran it).
3. Clojure's calls into new code are interface calls on IFn, which is exactly the path that needs no relinking of the base; CheerpJ and the .NET jiterpreter ship the same host-instantiated-module pattern (unverified).

## Three facts that most threaten
1. Identity is the exact rec group. A late module must reproduce the base's type groups byte-for-byte in membership and order, and TeaVM's closed-world output (devirtualised calls, removed methods, trimmed vtables, its rec-group layout) was not designed to be extended. Whether TeaVM can emit a module against a frozen base type section is unknown and is compiler work, not linking work.
2. wasmtime's working collector leaks cycles (2.5 GB in my test), needs a custom embedder for the instantiate import, never unloads modules, and compiles about 100x slower per module than V8. The non-browser target is weak today.
3. The 24 µs is link cost only. The real per-defineClass cost is running TeaVM-in-wasm on the class, plus up to about 6 ms and a few hundred KB per module if a 20,000-type rec group must be redeclared each time.

## Cheapest next experiment
Build a TeaVM Wasm GC hello-world containing one interface and one implementation, and dump its type section (`wasm-tools print` or binaryen). Then hand-write a ~30-line WAT late module that redeclares the needed rec groups, defines a second implementation, and is instantiated from Node against the TeaVM module's exports, with the base calling it through the interface. Either this links, or the dump shows exactly which TeaVM layout decision (rec grouping, vtable or itable shape, missing exports) blocks it. That is under an hour and needs no TeaVM changes.

---

## clojure-demands

KEY clojure-demands. What I checked: clojure-1.12.0.jar (3669 classes, all class-file version 52) and a shallow TeaVM clone at commit bbc601c (2026-11-09), JDK 21. Everything is under /home/user/w/teavm-spike/clojure-demands/ (scripts/, out/, aot/). This directory already held a previous attempt's scripts and outputs. I re-ran every script and number used here this session.

## (a) The class-definition funnel
- **One JDK call site** (ran it: cpscan.py constant-pool scan + `javap -c -p`): only `clojure.lang.DynamicClassLoader.defineClass(String, byte[], Object)` calls `ClassLoader.defineClass(String, byte[], int, int)` (inherited through `java.net.URLClassLoader`). After defining, it caches the class in a static `ConcurrentHashMap` as a `SoftReference` with a `ReferenceQueue`. `findInMemoryClass` and a synchronized `loadClass` read that cache.
- **No other define mechanisms**: zero uses of `MethodHandles.Lookup.defineClass`, `defineHiddenClass` or `Unsafe.defineAnonymousClass` (ran it).
- **Exactly 4 Clojure callers** of `DynamicClassLoader.defineClass` (ran it):
  - `Compiler$ObjExpr.getCompiledClass()` (synchronized): every fn, reify and eval wrapper.
  - `Compiler$NewInstanceExpr.compileStub`: a stub class defined at compile time for deftype/defrecord.
  - `clojure.core$get_proxy_class`
  - `clojure.core$gen_interface`
- **Defining is not enough.** `Compiler$ObjExpr.eval()` then calls `Class.getDeclaredConstructor` + `Constructor.newInstance` on the new class (ran it: javap). `FnLoaderThunk` does the same. A replacement must also give the new class working reflection on its constructor, or the Compiler must be patched.
- **Class bytes are found by name.** `RT.classForName` → `Class.forName(name, init, loader)` runs at 13 sites in clojure.lang and 645 sites in the AOT'd Clojure code (ran it).

## (b) What the jar asks of the JDK
- **Modules** (ran it: `jdeps -s`): java.base, java.desktop, java.sql, java.xml, jdk.unsupported, plus "not found" (spec.alpha).
- **Volume** (ran it):
  - Constant pool: 284 distinct JDK classes and 911 distinct members.
  - `jdeps -verbose:class`: 305 classes. The extra 21 are types that appear only in signatures, e.g. ObjectInput/OutputStream, `Function`, `Predicate`, `CharBuffer`.
  - Referenced from clojure.lang: 208 classes; from clojure.asm: 34; from AOT'd Clojure code: 173.
- **Reflection surface** (ran it):
  - `java.lang.reflect.*` is used by 53 classes (21 in clojure.lang), 49 distinct members. The busiest are `Method.getName` / `getParameterTypes` / `getReturnType` and `Modifier.*`.
  - Reflective queries on `Class` appear in 131 classes. Of those sites, 87 are `getClassLoader`; also `getMethods` ×10, `forName` ×8, `getConstructors` ×5, `getDeclaredMethods` ×4, `getField(s)`.
  - Invocation: `Method.invoke` 2 sites, `Constructor.newInstance` 4, `Field.get`/`set` 2. Owners: Reflector, Compiler$NewExpr, Compiler$ObjExpr, FnLoaderThunk.
  - `java.lang.invoke`: 3 classes (Compiler$FISupport, Compiler$QualifiedMethodExpr, Reflector). Uses `LambdaMetafactory.metafactory` ×2, `MethodHandles.lookup`, `findVirtual`, `MethodHandle.invoke`.
  - invokedynamic: 9 sites in the jar, only in Reflector and QualifiedMethodExpr, all lambdas for `Predicate` / `Function` / `InvocationHandler`.
  - `Proxy.newProxyInstance`: 1 site, in Reflector.
- **Threads and concurrency** (ran it):
  - `java.util.concurrent.**`: 61 classes, 64 members, including `ReentrantLock` (LazySeq, Delay), `ReentrantReadWriteLock` (Ref, MultiFn, LockingTransaction), `CountDownLatch`, Executors/`ExecutorService` (Agent), `ConcurrentHashMap`, atomics.
  - `ThreadLocal`: 8 classes (Var bindings, Agent, LockingTransaction). `Thread`: 19 classes.
  - `java.lang.ref`: 3 classes — DynamicClassLoader's soft class cache, Keyword's weak intern table, `Util.clearCache`.
  - 14 synchronized methods, all in clojure.lang (Var 5, AReference 3, ARef 2, Agent, ObjExpr, RT, DynamicClassLoader) and 8 `monitorenter` sites. No `wait`/`notify`.
- **I/O** (ran it):
  - `java.io`: 202 classes, mostly `Writer` for printing.
  - `java.nio`: 4 classes. `java.net`: 19 classes. RT.load uses `URL`, `JarURLConnection`, `URLConnection.getLastModified` to compare the timestamps of .class and .clj files.

## (c) Coverage in TeaVM's class library (bbc601c)
- **Method**: presence of `org/teavm/classlib/<pkg>/T<Name>.java`, searched across the whole repo.
- **Totals** (ran it): 205 of 284 present, 79 missing. The 21 signature-only types add 3 more missing: `ObjectInputStream`, `ObjectOutputStream`, `org.xml.sax.Locator`.

Missing, by package:

| Package | Missing |
|---|---|
| java.lang | 17 |
| java.util.concurrent | 9 (`CountDownLatch`, `ExecutorService`, `Executors`, `ForkJoinPool`/`ForkJoinTask`, `Future`, `LinkedBlockingQueue`, `ThreadFactory`, `TimeoutException`) |
| java.util.concurrent.locks | 5 (the whole package) |
| java.net | 6 (`URLClassLoader`, `JarURLConnection`, `Socket`, `ServerSocket`, `InetAddress`, `SocketException`) |
| java.io | 2 (`LineNumberReader`, `NotSerializableException`) |
| java.nio channels | 2 |
| java.time.Instant, java.sql (3) | 4 |
| java.awt / java.beans / javax.swing* | 5 / 4 / 16 |
| javax.xml / org.xml.sax | 2 / 5 |
| sun.misc.Signal | 2 |

- **Members** inside the 205 present classes: 571 found by name, 74 not found. This is a name grep, so the 74 is an upper bound; inherited members count as false misses.
- **Missing on the boot path** (ran it: `-Xlog:class+init` on `clojure.main -e nil`; all of these were initialized there):
  - RT.<clinit> has 117 class literals (its default imports); 16 are missing: `Process`, `ProcessBuilder`, `RuntimePermission`, `ThreadGroup`, `Thread$State`, and 11 Error/Exception types (`ClassFormatError`, `VerifyError`, `ExceptionInInitializerError`, …).
  - LazySeq, Delay → `ReentrantLock`.
  - MultiFn, Ref, LockingTransaction → `ReentrantReadWriteLock` (+`ReadLock`/`WriteLock`).
  - LispReader → LineNumberingPushbackReader → `java.io.LineNumberReader`.
  - DynamicClassLoader extends the missing `java.net.URLClassLoader`.
  - Var, Namespace, Keyword, Symbol, Compiler, LispReader, Reflector: zero missing JDK classes.
  - Agent's executors were not initialized at boot.
- **`TClassLoader`** (read in classlib/.../java/lang/TClassLoader.java): no `defineClass`, `loadClass` or `findClass`. `getResourceAsStream` serves only base64 resources embedded at build time.
- **`TClass.forName`** (read in TClass.java:579-605): looks the name up in a map built from the compiled classes' metadata. There is no fallback hook for classes added at run time.
- **Backends in this tree** (ran it: find/ls): core/backend has only wasm (WasmGC only), javascript and c. There is no classic `WasmTarget.java`, and `find -iname '*wasi*'` returns nothing. The classic wasm and WASI targets named in the proposal are not in current master.

## (d) A fully AOT'd program
- **Compiler and LispReader start even when nothing is eval'd.** `clojure.main -e nil` loads 2820 classes (1808 Clojure classes from the jar), defines 0, and never initializes Reflector. Compiler and LispReader are initialized anyway and 8 clojure.asm classes load (ran it). So the base module must contain Compiler + ASM whether or not you eval.
- **AOT-only demo** (ran it: aot/src/demo/core.clj, compiled with direct linking, run from classes only). It covers defprotocol, defrecord, deftype, defmulti/defmethod, reify inside a fn, proxy inside a fn, a type-hinted and an unhinted interop call, and a transducer. Result: correct output, 0 classes defined, 26 classes loaded from the AOT output. AOT already emitted the reify class (`demo/core$mk_reify$reify__188`) and the proxy class (`demo/core/proxy$java/lang/Object$ff19274a`).
- **Requiring AOT'd libraries defines nothing extra.** Requiring clojure.string/set/pprint/walk/edn and pprint'ing defined only 2 classes, `user$eval1` and `user$eval3`, the wrappers for the `-e` forms (ran it). So about one class per evaluated top-level form.
- **Source-only libraries are expensive.** `-e "(defn f …)(println (f 2))"` defined 56 classes (ran it):
  - 51 from clojure.core.specs.alpha, compiled from source. Its jar has 0 .class files, and the `defn` macro's spec check loads it.
  - 3 for the user's own forms.
  - 2 JDK dynamic proxies.
- **Inherently defines classes at run time even in an AOT'd program**:
  - `eval`, `load`, `load-string`, `load-file`, and `require` of any library shipped as source (core.specs.alpha must be AOT'd into the base) — ran it / javap.
  - `get-proxy-class` / `gen-interface` called with classes computed at run time (javap call sites).
  - deftype/defrecord/reify/proxy reached through `eval` — read in javap.
  - core.async `go`: expanded at macro time, so it should be AOT-clean — general knowledge, unverified.

## (e) How much the Reflector is used
- **Static count** (ran it): 60 Reflector call sites in the AOT'd Clojure code, in 40 classes. By kind: `invokeNoArgInstanceMember` 17, `invokeInstanceMethod` 16, `invokeStaticMethod` 16, `invokeConstructor` 9, `prepRet` 2.
- **Where**: clojure.core 37, clojure.main 6, clojure.repl 4, browse/junit/xml/javadoc/inspector the rest. In clojure.core they are the higher-order arities of `aget`/`aset*`/`alength`, the `bigint`/`bigdec`/`biginteger` constructors, and proxy, annotation and protocol emission helpers.
- **Lookup by string** (ran it): 645 `classForName` sites name 254 distinct classes — 134 Clojure, 72 JDK classes TeaVM has, 9 arrays. Of the rest, 39 do not match a TeaVM class; about 34 are real JDK classes (Swing, XML, Process, Socket, locks) and the others are format strings.
- **At run time**: Reflector is never initialized on the start-up path or in the pprint workload. In the AOT demo it was initialized only by the unhinted `(.length s)`; the hinted version compiled to a direct `String.length` (ran it).
- **What TeaVM would need** (read in core/.../ReflectionSupplier.java, which is deprecated, and extension/spi/.../ReflectionPolicy.java):
  - All reflection is decided at build time: `classAccessibleMembers`, `isClassFoundByName`, `getProxyInterfaces`.
  - `TMethod.invoke`, `TConstructor.newInstance` and `TProxy.newProxyInstance` exist, but only for members a policy listed when the base module was built.
  - The in-wasm Compiler would need that metadata for every base class an eval'd form touches.

## 3 facts that most help the idea
1. Exactly one JDK define site, fed by 4 Clojure callers (ObjExpr.getCompiledClass, NewInstanceExpr.compileStub, get-proxy-class, gen-interface). The hook point is tiny and clearly bounded.
2. A fully AOT'd program defines 0 classes, even with defrecord, deftype, reify, proxy and defmulti, and never calls the Reflector on hinted paths. The base module can carry all normal code; only eval'd or source-loaded code needs the in-wasm compiler.
3. Var, Namespace, Keyword, Symbol, Compiler, LispReader and Reflector have zero missing JDK classes in TeaVM's library. The boot gaps are a short, stub-able list: 16 RT import literals, the locks package, `LineNumberReader`, `URLClassLoader`.

## 3 facts that most threaten it
1. TeaVM master has no `defineClass`, its `Class.forName` only knows classes compiled into the build, and it no longer has the classic wasm or WASI backends (WasmGC only). The run-time linking path has no support today.
2. Clojure's eval path itself reflects:
   - `ObjExpr.eval` → `getDeclaredConstructor` / `newInstance` on each new class.
   - Compiling interop calls `Reflector.getMethods` / `Class.getField` on arbitrary base classes.
   TeaVM reflection is opt-in per member at build time, so supporting general eval means exposing reflection metadata for the whole base module.
3. Ordinary use triggers run-time compilation unexpectedly: one `defn` through eval pulled in 51 classes from core.specs.alpha's source. Each top-level form yields at least one class. Every library shipped as source must be AOT'd into the base, or each form costs a full in-wasm TeaVM compile and link.

## Cheapest next experiment
Run TeaVM (JS target or WasmGC) on a 5-line main that calls `clojure.lang.RT.var("clojure.core", "+").invoke(1, 2)` with clojure-1.12.0.jar plus spec.alpha and core.specs.alpha on the classpath. Collect TeaVM's dependency-analysis error list: it will give the exact missing-class and missing-method set for the boot path. Then stub `URLClassLoader`, the locks package and the 16 RT literals, and see whether RT starts. That costs roughly one Gradle/Maven build of TeaVM, and it tests the base-module half before anyone invests in the run-time linking half.


---

## smoke

SMOKE: how far a stock AOT Clojure hello-world gets through TeaVM today

Work dir: /home/user/w/teavm-spike/smoke/ (all logs named below are in that directory). An earlier attempt at this same task left files there from 05:25 (stubs/, pds/, clj/, rt/, out/, summarize.py, and a wasmtime 38.0.3 download). Everything below was rerun at 13:12–13:26 UTC unless it says otherwise. I reused only summarize.py, rt/run-gc.js and the wasmtime binary from that attempt.

Where it ended, in short:
- The JDK-library gaps that TeaVM reports for all of clojure.core are small and can be stubbed.
- Clojure's persistent data structures compile to Wasm GC and run correctly under node.
- Clojure hello compiles and runs. It fails at run time inside RT.<clinit>, because RT.load("clojure/core") cannot find clojure.core__init.
- When I force clojure.core__init into the build, the TeaVM compiler crashes with a NullPointerException in its reflection analysis. I stopped there.

1. TeaVM setup
- Latest release is 0.14.1 (from maven-metadata.xml). Ran it.
- Got the jars with /opt/maven dependency:copy-dependencies into lib/. Took under a minute (mvn.log). Ran it.
- teavm-cli has no Main-Class in its manifest. Run it as `java -cp "lib/*:<app classes>" org.teavm.cli.TeaVMRunner -t <js|wasm-gc|C> -d <out> <MainClass>`. Ran it.
- The app classes must go on the JVM -cp. Passing them with `-p` replaces the classpath, drops the TeaVM class library, and crashes TeaVM with a NullPointerException (`fiberClass` is null). Ran it.
- `--preserve-class` swallows the arguments after it, so the main class must come before it. Otherwise: NullPointerException, className is null. Ran it.
- Targets in 0.14.1 are only JAVASCRIPT, WEBASSEMBLY_GC and C (javap of org.teavm.tooling.TeaVMTargetType). There is no classic wasm target and no WASI target in this release. Ran it.

2. Sanity check with a trivial Java Hello (sums 1..1000)

| Target | Compile time | Output | Classes / methods | Run result |
|---|---|---|---|---|
| wasm-gc | 2.2 s | classes.wasm, 36,244 B | 80 / 884 | node v22: "Hello 500500"; load 94 ms, main 1.4 ms |
| js | 2.6 s | classes.js, 42 KB | 45 / 595 | node: correct output |
| C | 3.5 s | C sources | 116 / 1,245 | not built |

All ran it. Logs: logs-hello-*.log, run-hello-*-node.log. The node loader is rt2/run-gc.js together with wasm-gc-runtime.js taken from teavm-core.jar.

Under wasmtime 38.0.3 (all ran it):
- The Wasm GC module validates, but instantiation fails on `unknown import: env::memory` (run-hello-wasmtime.log).
- The module imports about 27 host functions: teavmJso.*, the wasm:js-string builtins, teavmConsole, teavmMemory and others (hello-wasm-gc-imports.txt). TeaVM's Wasm GC output is tied to a JS host.
- The larger Clojure module will not even compile in wasmtime: `legacy_exceptions feature required for try instruction` in clojure.lang.LispReader.read1. TeaVM 0.14.1 emits legacy exception handling, and wasmtime 38 has no flag for it (wasmtime-compile-pds2.log).

3. Clojure hello, stock jars (clojure 1.12.0, spec.alpha, core.specs.alpha), AOT with direct linking
- AOT compile took 1.3 s (aot.log). Ran it.
- TeaVM on main class `hello` produced 15 errors and no output: a 0-byte classes.js, and no wasm (logs-clj-wasm-gc.log, logs-clj-js.log, summary in logs-clj-wasm-gc.summary.txt). Ran it.
  - 6 distinct missing classes: java.lang.Process; java.util.concurrent.locks.Lock and ReentrantLock (from LazySeq); java.io.LineNumberReader (LineNumberingPushbackReader); java.net.URLClassLoader (DynamicClassLoader); java.lang.reflect.Proxy (Reflector).
  - 6 distinct missing methods: ClassLoader.getResource and getSystemResource (RT.getResource); MethodHandles.lookup and MethodHandle.invoke (Reflector); MethodType.methodType ×2 (Compiler$FISupport); Method.getExceptionTypes (Compiler$NewInstanceMethod).
- TeaVM reports some gaps one at a time; for example Process first, then ProcessBuilder on the next run. A static comparison of RT.<clinit>'s class constants (95 JDK classes) against teavm-classlib found 16 that classlib lacks: Process, ProcessBuilder, ThreadGroup, Thread$State, RuntimePermission and 11 Error/Exception types (rt-clinit-missing.txt). Ran it.
- The call paths show that clojure.lang.Compiler, LispReader and the bundled clojure.asm are all reachable from hello.main. Every number below already includes the whole compiler. Ran it.

4. Stubbing rounds
Stubbing method:
- Stand-ins named `java.*` on the classpath are ignored. They have to be named `org.teavm.classlib.java.X.TName` (stubs3/src); a nested class becomes a `TOuter$Inner` class. Ran it.
- Methods missing from existing classlib classes (ClassLoader, reflect.Method, reflect.Array) were added by a roughly 60-line TeaVM plugin. It is a ClassHolderTransformer using ProgramEmitter, registered through META-INF/services (plugin/src/spike/StubPlugin.java). Ran it.

Rounds 1 to 7 (logs-pds-wasm-gc-r2..r7.log):
- I added about 25 stubs.
- One of them is ClassLoader.defineClass(String,byte[],int,int), which throws UnsupportedOperationException. TeaVM's classlib lacks it, and it is reached from Compiler$ObjExpr.getCompiledClass. **That method is exactly where the proposal's run-time compiler would plug in.**
- Then Java mains that use clojure.lang compile cleanly: 985 classes, 8,200 methods, about 2.27 MB of wasm, 6–15 s. Ran it.

Java main using Clojure data structures, without RT (PDS2; logs-pds2-wasm-gc.log, run-pds2-wasm-gc-node.log). Ran it:
- It does 100k PersistentVector.cons, 1,000 PersistentHashMap.assoc on Keyword.intern keys, then nth and valAt.
- Output under Wasm GC in node: `sum=5000050000 vcount=100000 mcount=1000 get=500 ms=67`. This matches the JVM exactly; the JVM cold run printed ms=69. Module load took 104 ms.
- So the answer to the brief's question is yes: TeaVM can compile and run Clojure's persistent structures.

Java main using Numbers.add (PDS):
- It compiles. At run time Numbers.<clinit> → BigDecimalOps → RT.<clinit> → RT.load("clojure/core") fails with `Could not locate clojure/core__init.class` (run-pds-wasm-gc-node.log). Ran it.
- Anything that touches Numbers or RT runs Clojure's loading code, so you cannot avoid it in practice. Ran it.

Clojure hello with the stubs (logs-clj-wasm-gc-stubbed.log, run-clj-gc-stubbed-node.log). Ran it:
- Compiles in 11 s to 2.27 MB.
- Fails at run time with the same clojure/core__init error, from RT.<clinit> via Namespace.<init>.
- Cause: RT.load looks for the class file as a resource and loads it with Class.forName. TeaVM cannot see either the resource or the reflective load at build time, so clojure.core never gets compiled in.

Forcing all 51 `*__init` classes from the clojure and spec jars in with --preserve-class (logs-clj-hello-pres.log). Ran it:
- The compiler ran out of memory with a 6 GB heap after 3 min 21 s, still in the "Analyzing classes" step.

Forcing in only clojure.core__init, with an 11 GB heap (logs-clj-hello-core.log, summary in logs-clj-hello-core.summary.txt). Ran it:
- Analysis took 67 s. Only 15 distinct new gaps:
  - ReentrantReadWriteLock (53 call sites: MultiFn, LockingTransaction, Ref)
  - CountDownLatch (STM, promise)
  - LinkedBlockingQueue (seque)
  - Executors and ExecutorService (Agent)
  - Array.setX ×8 and Array.newInstance(Class,int[]) (aset-*, make-array)
  - ClassLoader.getResources (data-reader-urls)
- I stubbed all of them, using single-threaded stand-ins for the locks and executors. That left 2 more gaps (logs-clj-hello-core-r2.log), which I also stubbed.

The final attempt (logs-clj-hello-core-r3.log). Ran it:
- TeaVM itself crashed with a NullPointerException in org.teavm.reflection.ReflectionDependencyListener (line 327, `cls` is null, `getAnnotations`).
- Most likely cause, not checked: a stub I wrote, or a class whose metadata is missing, reaches TeaVM's reflection analysis.
- Here I hit the 25-minute time box. **I did not get clojure.core into a running wasm module.**

General points, not verified here:
- clojure.core__init's static init does `(load "core_proxy")`, core_print, genclass and similar through RT.load. Each of these needs the same preserve-class treatment, or a patched RT.load that maps namespace names to classes compiled in ahead of time.
- Any `eval` at run time ends at the defineClass stub.

Facts that most help the idea:
1. Clojure's whole Java runtime, including Compiler, LispReader and clojure.asm, is TeaVM-compilable today with a short gap list: 6 classes and 6 methods for hello; 15 more for all of clojure.core. Each gap was closed by a stub on the classpath, or by an approximately 60-line plugin that adds methods to classes in TeaVM's own library. Ran it.
2. Clojure's persistent vector, hash map and keyword code runs correctly in TeaVM Wasm GC under node, with JVM-matching output and comparable cold speed: 67 ms against 69 ms for 100k conses. Ran it.
3. The one structural seam is exactly the proposal's hook. ClassLoader.defineClass(String,byte[],int,int) is absent from TeaVM's library and is reached only from Compiler$ObjExpr.getCompiledClass, so one plugin-injected method is where an in-wasm TeaVM would plug in. Ran it.

Facts that most threaten it:
1. TeaVM's whole-program analysis of clojure.core is very expensive on the JVM: it ran out of memory at 6 GB with all 51 namespace init classes forced in, and took 67 s with 11 GB for clojure.core alone. Ran it. An in-wasm TeaVM re-analysing per defineClass would at least need a separately compiled mode that does not re-analyse the base program. That is my inference, not measured.
2. Loading Clojure namespaces depends on reflection and resource lookup at run time (getResource plus Class.forName on `*__init`). TeaVM cannot see either at build time, so it needs patching to load the ahead-of-time namespaces. When forced, it still crashed TeaVM's reflection analysis (an unresolved NullPointerException). Ran it.
3. TeaVM's Wasm GC output is tied to a JS host: about 27 teavmJso/js-string/console imports plus the legacy exception-handling `try`. Wasmtime 38 rejects it, and 0.14.1 has no WASI or classic wasm target. Ran it.
   - Separately, my general knowledge (unverified): Wasm GC types are fixed per module and are not shared between modules unless the type definitions match exactly (structural equivalence), and TeaVM has no separate-compilation or dynamic-linking mode. So "link a new class module into the same heap" is unsolved work, not a configuration flag.

Cheapest next experiment (about 30 min):
- Replace RT.load's lookup step with a plugin-injected method (or a small patched copy of RT on the classpath) that maps `"clojure.core"` → `clojure.core__init` through a static switch over the preserved init classes. Retry the clojure.core__init build with the 11 GB heap and TeaVM's `-g` (debug) output to locate the reflection-analysis NullPointerException.
- If hello then prints 501500, measure (reduce + (map inc (range 1e6))) against the JVM and JavaBox. That gives the base-module speed claim a number before anyone invests in linking a new module in at run time.


---

## critic

CRITIQUE: Clojure on TeaVM via TeaVM-in-TeaVM

Sources: the four reports. I ran one check myself: `find` under /home/user/w/teavm-spike/. It found TProxy.java in the HEAD clones (teavm-internals/teavm/classlib/.../reflect/TProxy.java and clojure-demands/teavm/...), a hand-written stub at smoke/stubs3/src/org/teavm/classlib/java/lang/reflect/TProxy.java, and an existing Clojure Wasm GC build at smoke/out2/clj-gc-stubbed/classes.wasm (larger than 1 MB).

## (1) Three most likely ways this fails outright

F1. There is no way to compile one new class against a frozen, already-running base. Each run-time define becomes a whole-program compile.
- teavm-internals (c): the playground output is a complete standalone program. It has its own classlib copy, its own type section and its own string pool, imports nothing from the compiler, and runs in a separate iframe.
- teavm-internals (b): DCE has no off switch. "incremental" still re-emits the whole output.
- teavm-internals (a): rec groups are the SCCs of the type graph, plus the "nominal" forcing of structurally identical structs into shared groups.
- wasm-linking (a): identity is the exact rec group. One extra member, a reordering, or a dropped `sub` causes a LinkError.
- smoke: whole-program analysis of clojure.core alone took 67 s and 11 GB on the JVM. With all 51 `*__init` classes forced in, it ran out of memory at 6 GB.
- So both options fail. Re-analysing per defineClass is far too slow. Emitting a delta needs a new Wasm GC backend mode, and the maintainer opposes dynamic linking (issue #926).
- My inference: Java's type graph (Object → vtable → class-info → String → char array → …) is heavily cyclic. The SCC containing Object is therefore probably thousands of types, and every late module must redeclare it byte for byte.

F2. Type tests and interface dispatch assume a closed world.
- teavm-internals (b), TagRegistry / WasmGCSupertypeFunctionGenerator: `instanceof` and checkcast are tag-range tests. The range constants are baked into base code, and interface tests hard-code the list of implementor ranges.
- teavm-internals (a): there are no itables. Interfaces are folded into the single-inheritance vtable chain by a whole-program merge, so slot positions depend on the global implementor set.
- Clojure runs `instanceof IFn / ISeq / IObj / IMeta / Sequential` constantly. A late class is invisible to all of these.
- deftype, reify and proxy with new interface combinations have no valid slot layout at all.

F3. The base module itself does not build, and eval makes it much worse. This also threatens the AOT-only variant.
- smoke: RT.load finds namespaces by getResource plus Class.forName on `*__init`. TeaVM cannot see that, so clojure.core is never compiled in.
- smoke: forcing clojure.core__init in crashed TeaVM with a NullPointerException in ReflectionDependencyListener.
- clojure-demands (d): Compiler, LispReader and ASM are initialized even for `-e nil`, so the base must carry them regardless.
- clojure-demands (b, e): general eval needs reflection metadata for every base class an eval'd form touches (`ObjExpr.eval` → getDeclaredConstructor/newInstance; Reflector.getMethods, Class.getField). In TeaVM that metadata is opt-in per member at build time. Pinning it all for every class defeats DCE and multiplies the analysis cost that already reaches 11 GB.

## (2) Cheapest settling experiment for each

E1, for F1, about 1–2 hours:
- Dump the type section of smoke/out2/clj-gc-stubbed/classes.wasm (wasm-tools or binaryen). Report the rec-group size histogram and the size of the group containing java.lang.Object and its vtable / class-info.
- Separately, get permission to run the playground compiler.wasm in node (the teavm-internals plan). Time a warm compile of a one-class input.
- Pass: Object's group is at most a few hundred types, AND a warm one-class compile takes under about 100 ms.
- Fail: Object's group is thousands of types (each late module carries hundreds of KB, per wasm-linking's 20k-type measurement), OR a warm compile takes seconds. Either one kills per-fn defineClass through this path. Only "fork TeaVM to emit deltas" would remain.

E2, for F2, about 1 hour:
- TeaVM Wasm GC build of: `interface I {int f();}`, `class A extends Base implements I`, plus `static boolean t(Object o){return o instanceof I;}` and `static int call(I i){return i.f();}`.
- Read the WAT for `t` and `call`.
- Hand-write a late module (the wasm-linking recipe) that defines `B extends A`, then pass a B to `t` and to `call`.
- Pass: `t(B)` is true and `call(B)` dispatches to B's override.
- Expected result: `call` works (existing slot), but `t` returns false because the tag is outside the range.
- Variant: give B's class-info A's tag. If `instanceof A/I` then passes, fn classes (which only subclass AFunction or RestFn) are rescued by tag aliasing. deftype and reify still are not.

E3, for F3, about half a day:
- Do smoke's next step: patch RT.load with a static map from namespace name to `__init` class, and fix the reflection NullPointerException.
- First suspect: smoke's own stubs3 TProxy stub, which shadows HEAD's real TProxy. The NPE is in reflection analysis, which is exactly where a stubbed reflect class would bite.
- Pass for AOT-only: hello prints its result and `(reduce + (map inc (range 1e6)))` runs in node.
- Then build a second base with a ReflectionPolicy exposing all members of clojure.lang and java.lang.
- Pass for eval: it builds in under about 12 GB and grows the module by less than 2x.

## (3) What is clearly sound

- Clojure needs very little from the JDK beyond what TeaVM has. The gap list is short and could be closed with stubs: 6 classes and 6 methods for hello, plus 15 more for clojure.core (smoke; clojure-demands).
- The persistent data structures run correctly on Wasm GC with JVM-level cold speed: 67 ms against 69 ms (smoke).
- Wasm-level linking works. A late module can share the GC heap, subclass a base struct, have base code dispatch into it via `call_ref`, and register through a base-owned table. This works in Node 22 and wasmtime 50 with no flags, at about 24 µs per module in Node (wasm-linking).
- The hook point is tiny: one JDK define site, four Clojure callers, and `ClassLoader.defineClass` already stubbed at exactly that spot (clojure-demands; smoke).
- A fully AOT'd program defines 0 classes, even with deftype, defrecord, reify, proxy and defmulti (clojure-demands).
- TeaVM-in-wasm exists and is published (`teavm-bootstrap-compiler`, 4.1 MB including javac).

## (4) Contradictions between the reports

- **Interface dispatch.** wasm-linking says "virtual and interface calls (every Clojure IFn.invoke) need no extra machinery." teavm-internals says interface slots come from a whole-program interface merge, and instanceof uses closed tag ranges. teavm-internals read TeaVM's code; wasm-linking tested hand-written WAT that has no TeaVM layout. Trust teavm-internals. This holds only for a subclass that overrides existing slots.
- **Rec grouping.** wasm-linking says "not established". teavm-internals says SCCs plus nominal forced groups. This is not a conflict, but it means wasm-linking's per-module cost figures (24 µs, 200 bytes) are a best case that probably does not apply.
- **java.lang.reflect.Proxy.**
  - smoke (TeaVM 0.14.1) lists Proxy as a missing class.
  - clojure-demands (HEAD bbc601c) does not list it as missing and says TProxy.newProxyInstance exists. TProxy.java is present in both HEAD clones (checked here).
  - The discriminator is the version: smoke used the 0.14.1 release; the other three used HEAD.
  - smoke's stubs3 TProxy stub may now be shadowing or conflicting. That makes it a candidate cause of the ReflectionDependencyListener NullPointerException. This is my inference, not verified.
- **Reflector's missing classes.** clojure-demands says Reflector has zero missing JDK classes. smoke found Reflector missing Proxy, MethodHandles.lookup and MethodHandle.invoke. Same discriminator: 0.14.1 against HEAD, and class level against member level.
- **wasmtime.**
  - smoke: TeaVM output fails in wasmtime 38 (`env::memory` import; legacy-exceptions `try`).
  - wasm-linking: wasmtime 50 runs hand-written GC modules, and exception handling is Tier 1 there.
  - Nobody has run HEAD TeaVM output on wasmtime 50.
  - All three agree the output needs JS imports (teavmJso, wasm:js-string), so "under wasmtime" is unsupported today either way. wasmtime's default collector also leaks cycles, and Clojure data structures are full of cycles.
- **Compile-time cost.** teavm-internals says it is unknown. smoke has the only figures: 2.2 s for a Java hello and 67 s / 11 GB for clojure.core, on the JVM. These are not in-wasm numbers, but they bound the whole-program path from below.
- **Smoke's two Clojure base runs.** smoke's run with the clojure.core init class forced in reached reflection analysis, but its earlier stubbed build compiled to 2.27 MB without clojure.core. Neither has produced a base with core loaded.

## (5) Overall odds

**AOT-only Clojure on TeaVM Wasm GC, no eval, JS host: about 65% working within weeks.**
- For it: the gaps are small, the data structures already run, and AOT defines 0 classes.
- Remaining risks, all engineering rather than research:
  - the RT.load patch;
  - the reflection-analysis crash;
  - analysis memory of 11 GB or more;
  - base size (Compiler and ASM are carried anyway, unless RT is patched to drop them);
  - single-threaded stand-ins for locks, agents and futures, which change concurrency semantics.
- Under wasmtime without JS: about 10% today. The output needs teavmJso / js-string imports and wasmtime's working collector leaks cycles.

**Full run-time class definition via in-wasm TeaVM linked into the running heap: about 5–10% within months, about 0% as upstream TeaVM.**
- It needs a new Wasm GC backend mode: frozen-base type import, byte-identical rec-group reproduction, an open-world tag scheme or `ref.test`-only casts, and stable interface slots.
- On top of that it needs a whole-base reflection policy and a delta compile that is fast inside wasm.
- Each piece alone is plausible. Together they amount to a TeaVM fork that the maintainer has said he opposes.
- The narrow subset of fn classes only (subclass AFunction or RestFn, no new interfaces, tag aliasing) might reach about 25% if E1 and E2 pass. That gives eval of defn and fn but not deftype, reify or proxy at run time.
- A cheaper route to "eval works" is probably an interpreter in the base for eval'd forms, rather than compiling new classes at run time. This is my opinion; none of the reports tested it.

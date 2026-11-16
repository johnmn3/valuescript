# TeaVM-in-TeaVM — a fast plan for compiled Clojure bodies in wasm

2026-11-10. Operator's ask: "Spike out a fast plan for teavm in teavm,
precompiled as such, for speed." Grounded in four investigations and a
skeptical critique (TEAVM-SPIKE-REPORTS.md); every fact below is cited
to the report that measured or read it. Nothing here is built yet.

## The idea

Compile Clojure's runtime, Eve, cohost and our code ahead of time with
TeaVM into one Wasm GC module, so they run as compiled code instead of
JavaBox's interpreter. For the code Clojure creates while running
(every `fn`, `deftype`, `eval`), ship TeaVM's own compiler — itself
compiled by TeaVM to wasm — and have it turn the new class bytes into a
small wasm module that is linked into the running program.

## What the investigations established

**Helps**

- **Clojure's runtime compiles under TeaVM with a short gap list.** 6
  missing JDK classes and 6 methods for hello-world, 15 more for all of
  `clojure.core`, each closed with a stub or a ~60-line TeaVM plugin
  (smoke, ran it). 205 of the 284 JDK classes Clojure references exist
  in TeaVM's library (clojure-demands, ran it).
- **The persistent data structures run at JVM speed.** 100k vector
  conses + 1,000 map assocs: identical output, 67 ms in Wasm GC under
  Node against 69 ms on a cold JVM (smoke, ran it). JavaBox runs the
  same kind of code ~20× slower than a JVM (STATUS bank 20).
- **There is exactly one seam to fill.** Only
  `DynamicClassLoader.defineClass` calls the JDK's `defineClass`, from
  four Clojure call sites; no hidden classes, no `Unsafe` (clojure-
  demands, ran it). TeaVM's library lacks that method, so one plugin-
  injected method is where a run-time compiler would plug in (smoke).
- **Linking a late module into a running Wasm GC program works.** A
  module built later shares GC structs with the base, defines a
  subtype of a base type, and base code dispatches into it through the
  vtable — in Node 22 and wasmtime 50, default settings. A cross-module
  call costs ~3 ns against <1 ns in-module; a small late module costs
  ~24 µs to compile and instantiate in Node, ~2.3 ms in wasmtime
  (wasm-linking, ran it).

**Threatens**

- **TeaVM assumes a closed world in three places a late class breaks**
  (teavm-internals, read in source):
  1. `instanceof` / casts are integer tag-range tests with the ranges
     baked into base code. A new class has no tag in its parent's
     range, so `(instance? IFn x)` is false for every new fn.
  2. Interfaces are folded into the single-inheritance vtable chain by
     a whole-program merge; a new class implementing a new combination
     of interfaces (`deftype`, `reify`) has no valid slot layout.
  3. Wasm GC types match across modules only if the late module
     re-declares the base's recursion groups byte for byte (wasm-
     linking, ran it). TeaVM groups types by the cycles in the type
     graph, and Java's graph is heavily cyclic, so the group holding
     `Object` is probably very large (critic's inference, unmeasured).
- **TeaVM can only compile whole programs.** No separate-compilation
  mode for Wasm GC; its "incremental" flag still re-emits everything.
  The playground's second module is a complete standalone program, not
  a linked delta (teavm-internals, read in source). The author built
  per-class compilation once, for the C backend only. The maintainer
  has argued against dynamic linking in TeaVM's issue tracker (critic,
  citing teavm-internals).
- **Analysing `clojure.core` is heavy.** 67 s and 11 GB on the JVM for
  `clojure.core` alone; out of memory at 6 GB with all 51 namespace
  init classes forced in (smoke, ran it). That cost recurs at every
  build of the base — and would recur per `defineClass` if the in-wasm
  compiler re-analysed the program.
- **The base does not build yet.** `RT.load` finds namespaces as
  resources plus `Class.forName`, which TeaVM cannot see, so
  `clojure.core` never gets compiled in; forcing it in crashed TeaVM's
  reflection analysis with a NullPointerException, possibly caused by
  one of the spike's own stubs (smoke, ran it).
- **TeaVM's wasm needs a JS host.** Current TeaVM has no WASI target;
  its Wasm GC output imports ~27–48 JS host functions, and the Clojure
  module uses an exception encoding wasmtime 38 rejects (smoke,
  teavm-internals, ran it). Node is fine; a minimal wasmtime embedder
  is not, today.

## The plan

Three stages, each ending in a measured gate. Stage 1 is useful on its
own and decides whether the rest is worth doing.

### Stage 1 — Clojure base on TeaVM, AOT only (no run-time classes)

Goal: a cohost-free Clojure program, everything compiled ahead of time,
running in Wasm GC under Node at compiled speed.

1. **Make namespace loading visible to TeaVM.** Patch `RT.load` (via a
   TeaVM class transformer, not by editing Clojure) to look namespaces
   up in a static map from name to `__init` class, generated at build
   time from the AOT output. TeaVM then sees every namespace as an
   ordinary reference.
2. **Fix the reflection-analysis crash.** First suspect: the spike's
   own `TProxy` stub shadowing TeaVM's real one (critic).
3. **Keep the analysis small.** AOT with direct linking; drop
   namespaces the body never uses; measure the analyser's peak heap.
4. **Gate:** hello-world and `(reduce + (map inc (range 1e6)))` print
   correct results under Node, with the run time compared against a
   stock JVM and against JavaBox on the same machine.

Then repeat with Eve's JVM seat and our body program: the gate is the
Route 2 Phase-0 exchange (two bodies, one domain, equal digests) with
TeaVM bodies instead of JavaBox bodies. The region adapter needs the
same host devices, reached through TeaVM's JS imports instead of
Emscripten's file system.

### Stage 2 — settle the run-time class question cheaply, before building it

Two experiments the critique sized at hours, not weeks:

- **E1, the type-group size.** Dump the type section of the Stage-1
  module; report the recursion-group sizes and the size of the group
  holding `Object`. Separately, run the playground's in-wasm compiler
  under Node and time a warm one-class compile (the investigation was
  blocked from executing the downloaded module; it needs that run
  approved). **Kill** per-fn TeaVM-in-TeaVM if `Object`'s group is
  thousands of types (every late module would carry it) or a warm
  compile takes seconds.
- **E2, the type test.** A TeaVM build with an interface `I` and a
  class `A implements I`; hand-write a late module defining
  `B extends A`; check whether `instanceof I` and an `I` call work on a
  `B`. Expected: dispatch works, `instanceof` fails. Variant: give `B`
  `A`'s tag. If that passes, plain `fn` classes (which only subclass
  `AFunction` / `RestFn`) can be rescued by tag aliasing; `deftype` and
  `reify` still cannot.

### Stage 3 — run-time code, by whichever route Stage 2 leaves standing

- **3a. TeaVM-in-TeaVM, as proposed.** Needs a TeaVM fork with an
  open-world Wasm GC mode: method-id dispatch instead of folded vtable
  slots for interface calls (the C backend's incremental mode is the
  template), native `ref.test` casts instead of tag ranges, the base's
  type groups exported and frozen so late modules can reproduce them,
  and a "compile one class against a frozen base" entry point. Then
  `defineClass` → in-wasm compiler → late module → instantiate through
  one host import → register in a base-owned table. This is compiler
  work on TeaVM's core; size unknown until E1 and E2 are in.
- **3b. Interpret only what is created at run time.** Everything AOT
  runs compiled; only classes defined after start go to a bytecode
  interpreter written in Java and compiled into the base. Slower for
  `eval`'d code, but no compiler fork.
- **3c. No run-time classes at all: evaluate forms with SCI.** SCI is
  a Clojure interpreter that needs no `defineClass`; babashka exists
  because GraalVM native-image has the same no-`defineClass` limit
  (general knowledge, unverified here). AOT the base with SCI inside;
  mailbox forms and other `eval`s go through SCI. The cohost body's
  `eval` would be SCI's, so its semantics are SCI's, not stock
  Clojure's compiler — a cohost question to settle, not assumed.

Recommendation: do Stage 1 first — it is what makes the bodies fast,
and nothing in Stage 3 matters without it. Run E1 and E2 alongside.
Take 3c if the bodies' run-time code is mostly mailbox forms and small
`eval`s; take 3a only if E1 and E2 pass and full JVM semantics for
run-time classes are required.

## Decisions that are not this plan's

- Whether a cohost body may evaluate with SCI (3c) instead of
  Clojure's own compiler.
- Whether a JS host (Node) is acceptable for these bodies, given that
  TeaVM no longer has a WASI target and the minimal embedder is
  wasmtime-class.
- Forking TeaVM (3a).

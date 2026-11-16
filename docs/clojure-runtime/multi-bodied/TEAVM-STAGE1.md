# TeaVM Stage 1 — Clojure compiled to Wasm GC, measured

2026-11-10, buildout lane. Stage 1 of TEAVM-PLAN.md (Clojure base on
TeaVM, ahead-of-time only), plus Stage 2's two experiments. Operator's
terms for this spike: no SCI yet; Node is fine as the host; forking
TeaVM is acceptable.

## Result

**Full `clojure.core` (and the 17 namespaces a program loads with it)
runs as compiled Wasm GC under Node 22,** built from stock Clojure
1.12.0 jars by TeaVM 0.14.1 plus the fixes below. One AOT-compiled
Clojure program; the same program on three runtimes, best of three
runs each, milliseconds, one 4-core box, nothing else running
(load1 < 2):

| workload | stock JVM (warm) | TeaVM Wasm GC | TeaVM + wasm-opt | JavaBox |
|---|---|---|---|---|
| reduce + map + range, 1e6 | 30.8 | 176.6 | 192.7 | 5364.5 |
| vector conj, 1e6 | 49.1 | 143.7 | 131.5 | 3187.1 |
| hash-map assoc, 1e5 keyword keys | 67.3 | 303.9 | 246.2 | 5264.0 |
| fib 25 | 7.6 | 19.7 | 16.4 | 1413.0 |
| str + interpose, 1e5 | 11.6 | 81.4 | 65.5 | 1304.7 |
| sort, 1e5 | 20.1 | 103.0 | 69.6 | 4817.1 |
| lazy filter, 1e6 | 15.9 | 34.1 | 27.2 | 1416.0 |
| atom swap!, 1e5 | 1.4 | 2.0 | 1.8 | 620.1 |

- **Against JavaBox: 15–300× faster** (wasm-opt column: 28× on reduce,
  24× on vectors, 21× on maps, 86× on fib, 69× on sort, 52× on lazy
  seqs, 340× on atoms).
- **Against a warm stock JVM: 1.3–5.6× slower** (wasm-opt column). The
  JVM numbers are in-process after its JIT has warmed up; a cold JVM
  start is not in the table.
- **Start-up:** the module loads in ~350 ms and `clojure.core` plus the
  program's namespaces initialise in ~230 ms. JavaBox's start to a
  ready body was 23.2 s at best (STATUS bank 20).
- **Size:** 13.0 MB of wasm as TeaVM emits it; 3.8 MB after
  `wasm-opt -O2` (binaryen, 46 s).
- **Build:** ~15 s for the TeaVM step (analysis 7 s), ~10 s more for the
  AOT compile and the generated tables.

Benchmark program: `multi-bodied/teavm/bench/src/bench.clj`. Columns:
"TeaVM Wasm GC" is TeaVM's ADVANCED level; its SIMPLE level was within
noise except `lazy-filter` (116.6 ms). Raw runs are in this lane's
STATUS bank 21.

## How (the pre-compile pipeline)

`multi-bodied/teavm/build.sh <work> <main-ns> <out> <src-root>…` does it
end to end:

1. Fetches TeaVM 0.14.1 and Clojure 1.12.0 from Maven Central.
2. AOT-compiles the program with direct linking.
3. Runs it once on a stock JVM to record which namespace `__init`
   classes it loads (18 for both test programs).
4. Generates `spike.NsTable`: every class name Clojure resolves by
   name (`RT.classForName`, and `Class.forName` in Clojure's own
   classes) mapped to a class literal TeaVM can see, with namespace
   `__init` classes initialised on request. 174 names.
5. Generates `spike.Resources`: class-path resources compiled in
   (`clojure/version.properties`).
6. Builds with TeaVM: **fast (class-hierarchy) dependency analysis**,
   names kept.

The precise analysis TeaVM uses by default ran out of 11–12 GB on
`clojure.core` (twice: the earlier spike and this one); fast analysis
takes 7 s.

## What was changed in TeaVM (the fork, as class shadows)

`multi-bodied/teavm/fix/` — each file is TeaVM 0.14.1's own source
with one marked change, compiled ahead of TeaVM on the class path:

| TeaVM file | defect | fix |
|---|---|---|
| `reflection/ReflectionDependencyListener` | NPE when `getAnnotations` meets a class known only by name | skip it |
| `classlib/java/lang/ClassGenerator` | NPE in `getEnumConstants` for an unknown class | skip it |
| `backend/wasm/vtable/WasmGCVirtualTableBuilder` | NPE when a class implements an interface the analysis left out | skip the interface |
| `backend/wasm/intrinsics/reflection/ReflectionMetadataGenerator` | `return null` where `continue` was meant; the caller NPEs | `continue` |
| `backend/wasm/generate/methods/WasmGCMethodGenerator` | a non-void method ending in an infinite loop (Clojure's `tap>` loop) emitted invalid wasm | end such a body with `unreachable` |
| `classlib/impl/console/JsConsolePrintStream` | `flush` clears its action before running it (NPE on every flush) | run the saved action |
| `tooling/TeaVMTool` | fast analysis forces the SIMPLE level | honour the requested level (opt-in property) |

The plugin (`multi-bodied/teavm/plugin/`) does the rest without
touching TeaVM's sources: routes Clojure's class-by-name lookups to
`NsTable`, routes `ClassLoader.getResourceAsStream` to `Resources`,
adds missing JDK methods that throw if called, and **turns TeaVM's
async primitives synchronous**. TeaVM compiles any caller of a
possibly-blocking method (contended monitor, `wait`, `sleep`, blocking
queues) through a coroutine transform; with Clojure's `synchronized`
use that was 11,500 of 92,000 functions, it bloated the module 18.2 →
13.0 MB, and its output was invalid in one place. A TeaVM body has one
thread, so a contended monitor or a wait can never be satisfied there:
those now throw "would block forever", `sleep` is a timed wait, and
thread switching is a no-op. Threads come from cohost and Eve across
bodies, not from inside one.

`multi-bodied/teavm/stubs/` fills 41 JDK classes TeaVM lacks (locks,
executors, sockets, `java.beans`, `FileChannel`, errors…); none is on
the path these programs run, and every method that would do real work
throws.

## Stage 2 — can classes be added at run time (TEAVM-E1-E2.md)

- **Linking works.** A module built later shares the heap, subclasses
  a base class, and base code dispatches into it; class `instanceof`
  is native wasm subtyping and passes; interface `instanceof` passes
  when the new class borrows its parent's tag, which covers plain `fn`
  classes (they implement nothing new). The type material a late
  module must repeat is ~2–5 KB.
- **TeaVM's compiler, as shipped, cannot be the run-time definer.** It
  only compiles whole programs: 0.67 s median per class even for a
  one-class input, independent of the class. Per-`fn` compilation needs
  a fork mode that compiles one class against a frozen base.

## Defects found, not fixed yet

- **Clojure's `println` output is garbled** on TeaVM (partial lines
  repeated): the path from `*out*` through `OutputStreamWriter` into
  TeaVM's console encoder. `System.out.println` is clean. The
  benchmark prints through `System.out` for that reason.
- **ADVANCED level is barely faster than SIMPLE** under class-hierarchy
  analysis (it cannot prove calls monomorphic). The remaining gap to
  the JVM is mostly dynamic dispatch; precise analysis would need its
  memory use fixed first.

## What remains of the plan

- **Stage 1, second half:** Eve's JVM seat and the Route 2 body on
  TeaVM, reaching the common memory through TeaVM's JS imports instead
  of Emscripten's file system; gate = the Route 2 Phase-0 exchange
  with TeaVM bodies. Eve now comes from `lane-m/cohost-on-eve-0931`
  (Eve 0.9.3.1).
- **Stage 3:** the fork mode for run-time classes (compile one class
  against the frozen base; base built with all virtual methods kept;
  tag aliasing for `fn` classes), or interpret only run-time-defined
  classes.

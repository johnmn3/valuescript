# TeaVM compiler scoping: index

Research, review and plan for turning the forked TeaVM pipeline into an owned, optimizing compiler for cohost's `:clj`
body. All written 2026-11-10 (ET) on `lane-m/cohost-on-eve-0931`.

## The plan

| Document | What it is |
|---|---|
| [`../TEAVM-COMPILER-PLAN.md`](../TEAVM-COMPILER-PLAN.md) | The implementation plan, revised after the three critiques: architecture, optimization catalogue, JVM feature roadmap, stages C0–C11 with gates, scoreboard, risks, build vs adopt, memory-law table, operator decisions, measurements M1–M24. Appendix A gives the disposition of every critique item |

## Research reports ([`research/`](research/))

| # | Title | One-line finding | Path |
|---|---|---|---|
| 01 | TeaVM 0.14.1 compiler internals: what to keep, what to replace | The parser and SSA IR are reusable; the optimizer is shallow, dispatch and class init are closed-world facts, and precise analysis runs out of memory on clojure.core (worklist, not type sets) | [`research/01-teavm-internals.md`](research/01-teavm-internals.md) |
| 02 | State of the art: HotSpot C2, Graal, V8, JSC, Cranelift on a wasm target | "On par with HotSpot" is profile → speculate behind guards → deopt; on wasm the deopt and OSR halves must be ours, and a CFG IR (not sea of nodes) is the current choice | [`research/02-sota-jit.md`](research/02-sota-jit.md) |
| 03 | The wasm target in November 2026 | Wasm 3.0 gives GC, tail calls, `exnref`, multi-memory; V8 already speculates on `call_ref` sites but does not inline across instances, and a slot swap leaves the caller 3.7× slower | [`research/03-wasm-platform.md`](research/03-wasm-platform.md) |
| 04 | Modern JVM features: which ones our VM implements, and how on Wasm | AOT `clojure.core` has zero `invokedynamic`; the JDK features we need are mechanisms (Leyden snapshot, Loom continuations, Valhalla-style box elimination), not APIs | [`research/04-jvm-goodies.md`](research/04-jvm-goodies.md) |
| 05 | Where Clojure spends its time, and which speculative optimizations pay off | HotSpot's Clojure wins come from type-profile inlining and escape analysis, not CHA; TeaVM is 1.7×–20× slower on 33 workloads, worst on boxing, `^:redef` calls, `str`, varargs, transducers; reflection crashes | [`research/05-clojure-hotpaths.md`](research/05-clojure-hotpaths.md) |
| 06 | Built for cohost: Eve as the data backend, threads, code and profile caches | Clojure objects on each instance's GC heap, shared state in Eve as a second imported shared memory; atomics and wait/notify work across Wasm GC instances; workers load from a shared Module in 84–105 ms | [`research/06-cohost-eve.md`](research/06-cohost-eve.md) |
| 07 | Measured headroom on the Stage-1 module | The biggest gap is GC (42–72% of CPU on three rows), caused largely by TeaVM dropping Clojure's locals clearing (a lazy-seq leak); dispatch ≤ 11%; Binaryen flags give nothing and closed-world traps | [`research/07-measure.md`](research/07-measure.md), raw: [`research/07-measure-raw.txt`](research/07-measure-raw.txt) |
| 08 | Prior art: JVM and managed languages on Wasm, and Clojure compilers | TeaVM is the only adoptable bytecode front end proven on clojure.core; Web Image is closed-world, experimental and GPL 2 without the Classpath Exception; peers that shipped pair an interpreter with module emission | [`research/08-prior-art.md`](research/08-prior-art.md) |

## Critiques of the first draft

| Lens | One-line finding | Path |
|---|---|---|
| Feasibility | Wasm probes on V8 show no OSR, optimized code shared per Module across workers, no recovery after slot swaps, and JSPI trapping under JS frames; the draft had no model for Clojure state shared across workers | [`critique-feasibility.md`](critique-feasibility.md) |
| Alignment | Shared runtime state unplaced; the JVM-sidecar option and JS dependence conflict with "It needs to be in wasm" and the full-WASM directive; the memory-0 allocator is not law-compliant; three of five "operator decisions" were already answered; no scoreboard | [`critique-alignment.md`](critique-alignment.md) |
| Strategy | The diagnosis is right but the schedule front-loads infrastructure; add a C0 of measured quick wins, put start-up right after it, spike GraalVM Web Image before building its equivalents, re-base on Node 26, and fix the benchmark instrument first | [`critique-strategy.md`](critique-strategy.md) |

## Related team docs

[`../TEAVM-STAGE1.md`](../TEAVM-STAGE1.md) (what runs today), [`../TEAVM-PLAN.md`](../TEAVM-PLAN.md),
[`../TEAVM-E1-E2.md`](../TEAVM-E1-E2.md) (late linking), [`../IMPL-PLAN.md`](../IMPL-PLAN.md),
[`../RULING-V.md`](../RULING-V.md), [`../RULING-DEFAULT-FLOW.md`](../RULING-DEFAULT-FLOW.md),
[`../STATUS.md`](../STATUS.md).

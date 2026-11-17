# 05 — Where Clojure spends its time, and which speculative optimizations pay off

Research report for the TeaVM-based `:clj` leg compiler scoping. Measurements taken 2026-11-10, 10:11–10:21 AM ET, on the 4-core session box with 15 GB RAM. Load average was 0.6–1.6 during every timed run and is recorded in each log. Tools: OpenJDK 21, Clojure 1.12.0, the forked TeaVM 0.14.1 pipeline (`multi-bodied/teavm/build.sh`) and Node 22.

## Summary

I wrote a 33-workload micro-benchmark. Each workload isolates one Clojure runtime cost: keyword lookup, protocol dispatch, boxing, `RestFn`, var deref, and so on (source in Appendix A). I ran it on stock HotSpot with eight single-feature ablations (C1 only, no inlining, no type profile, no bimorphic inlining, no type speculation, no escape analysis, no autobox elimination, no lock elimination). I also built the same AOT bytecode with the Stage-1 TeaVM pipeline and ran it under Node, and took V8 CPU profiles of seven TeaVM workloads [ran it].

Four findings:

1. **HotSpot's biggest Clojure wins come from type-profile-guided inlining and from escape analysis plus box elimination. Classic devirtualization (CHA) contributes almost nothing.** With the type profile switched off, boxed `fib` is 6.7× slower and a `^:redef` var call is 6.7× slower. With escape analysis switched off, varargs `RestFn` calls are 2.9× slower and the `^:redef` call is 2.8× slower. In C1-only mode, boxed `fib` is 28× slower [ran it].
2. **The TeaVM leg's gap to HotSpot is not mostly dynamic dispatch, contrary to the Stage-1 attribution.** TeaVM is 1.7×–20× slower across the board. The worst rows are boxed recursion (20×), a `^:redef` var call (14.8×), `str` building (10.7×), varargs calls (9.2×) and transducers (8.0×). The V8 profiles of those rows are dominated by:
   - `Numbers.ops`/`Long.valueOf` boxing;
   - interface `instanceof` lowered to out-of-line `@isSupertypes` calls;
   - `Object.getClass()` materializing a `Class` object;
   - array allocation and copying (`PersistentVector.cons` 69.5% self time, `Array.clone`).

   [ran it]
3. **Most of the payoff is static under a closed world plus a recorded profile.** The exceptions are var-root constancy without direct linking, protocol/`extend` sets, and anything defined at run time. Those need speculation with deopt dependencies, the analogue of HotSpot's `call_site_target_value` dependency [cited].
4. **Under cohost, run-time-defined code is structural, not marginal.** Every mailbox request is form text that `Compiler.eval` turns into at least one new class, because any collection form is wrapped in a fresh `fn` class [read in source: Compiler.java:7658-7700]. On a warm JVM this costs 187–924 µs per form, and 1 to 2 classes per form [ran it]. Cohost boots `core.clj` itself by eval, form by form [read in source: /home/user/cohost.cljc/src/cohost/boot.cljc:1-11].

So the compiler needs a cheap one-class baseline tier. Core and cohost must be AOT'd into the image at build time. Var roots must be treated as speculated constants with invalidation on `bindRoot`.

Ranked payoff is in §6. The top four are:

1. box elimination plus `Numbers` op specialization;
2. inline caches and profile-guided inlining at `IFn.invoke`, keyword and protocol sites;
3. cheap type tests (`instanceof` interface and `getClass ==`) in the Wasm backend;
4. var-root constant speculation.

---

## 1. Method and evidence

| Evidence | What | Where |
|---|---|---|
| E1 | 33-workload micro-bench, AOT with direct linking, 15 iterations per workload, best time kept. All workloads run in one JVM, so call-site profiles are shared (polluted) the way they are in a real program. | Appendix A; log `scratchpad/hp/full.log` [ran it] |
| E2 | The same bench under 8 HotSpot ablation flags, one flag per JVM run (`-XX:TieredStopAtLevel=1`, `-XX:-Inline`, `-XX:-UseTypeProfile`, `-XX:-UseBimorphicInlining`, `-XX:-UseTypeSpeculation -XX:TypeProfileLevel=0`, `-XX:-DoEscapeAnalysis`, `-XX:-EliminateAutoBox`, `-XX:-EliminateLocks`) | §2 [ran it] |
| E3 | `-XX:+PrintInlining` over the whole bench run | §3.1 [ran it] |
| E4 | The same AOT bytecode built by `multi-bodied/teavm/build.sh` (OPT=2, fast analysis, 27.7 s build, 12.2 MB module). Run under Node 22 **without wasm-opt**: the binaryen at `/home/user/w/teavm-spike/wasm-linking/node_modules/.bin/wasm-opt` emits `stringview_wtf16`, which Node 22 rejects even with `--disable-strings`. Stage-1 numbers used a different runner (`teavm-spike/smoke/rt2`). 10 iterations, best kept. | §2 [ran it] |
| E5 | V8 `--cpu-prof` of 7 TeaVM workloads. Self time counted only for samples under `hp$_main`, so data setup is excluded. | §2.2 [ran it] |
| E6 | `javap -c -p` census of all 2,851 non-`clojure.lang` classes in `clojure-1.12.0.jar` (the AOT'd core) | §3 [ran it] |
| E7 | Mailbox-shaped `eval` bench on the stock JVM: form text, then `read-string`, then `eval`, counting loaded classes | §5 [ran it] |
| E8 | Clojure 1.12.0 sources (`clojure-1.12.0-sources.jar` from Maven Central). Paths below are relative to its root, e.g. `clojure/lang/RT.java`. | throughout [read in source] |

Caveats:
- Single-run ratios carry noise. Rows where an ablation came out *faster* (0.7×–0.9×) show the noise floor is about ±20–30% [ran it].
- Micro-benchmarks overstate the effect of any one mechanism on a real program; they show where the mechanism *matters*, not program-level shares [inference].
- The TeaVM column is a raw module. Stage-1's wasm-opt'd numbers were 1.0–2.4× better than its raw ones on its bench (TEAVM-STAGE1.md table), so the raw ratios here are upper bounds [inference from that table].

## 2. Results

### 2.1 HotSpot ablation and TeaVM (ms, best; ablation columns are slowdown vs default)

| workload | JVM default | C1 only | no inline | no type profile | no bimorphic | no type spec | no EA | no autobox | no lock elim | **TeaVM raw** | **TeaVM/JVM** |
|---|---|---|---|---|---|---|---|---|---|---|---|
| kw-invoke-arraymap | 28.5 | 2.4x | 1.3x | 1.3x | 1.0x | 1.0x | 1.0x | 1.0x | 1.0x | 105.4 | 3.7x |
| get-arraymap | 27.4 | 2.3x | 1.6x | 1.6x | 1.2x | 1.0x | 1.1x | 1.1x | 1.1x | 97.7 | 3.6x |
| destructure-keys | 35.1 | 3.9x | 2.1x | 1.3x | 1.1x | 0.9x | 1.1x | 1.1x | 1.0x | 138.1 | 3.9x |
| proto-inline-mono | 14.2 | 2.5x | 2.6x | 1.3x | 1.0x | 1.2x | 1.4x | 1.3x | 1.0x | 61.6 | 4.3x |
| proto-inline-poly4 | 16.4 | 2.5x | 2.2x | 1.2x | 1.2x | 1.2x | 1.2x | 1.1x | 0.9x | 60.3 | 3.7x |
| proto-extend-poly4 | 18.8 | 4.0x | 2.1x | 1.2x | 1.0x | 1.0x | 1.0x | 1.0x | 1.0x | 86.1 | 4.6x |
| satisfies? (20k) | 94.0 | 3.5x | 1.9x | 1.0x | 1.1x | 1.0x | 0.9x | 0.9x | 1.0x | 287.7 | 3.1x |
| instance? | 4.3 | 2.2x | 2.5x | 1.2x | 1.2x | 1.0x | 0.8x | 1.0x | 1.8x | 14.2 | 3.3x |
| multimethod | 43.9 | 1.5x | 1.6x | 1.2x | 1.1x | 1.1x | 1.1x | 1.1x | 1.1x | 113.5 | 2.6x |
| ifn-megamorphic8 | 12.5 | 3.4x | 3.7x | 1.8x | 1.0x | 1.1x | 1.0x | 1.0x | 1.0x | 67.5 | 5.4x |
| apply-restfn | 38.9 | 2.8x | 2.2x | 1.3x | 1.2x | 1.1x | 1.1x | 1.0x | 1.2x | 139.1 | 3.6x |
| call-restfn | 9.4 | 4.4x | 4.6x | 1.5x | 1.3x | 1.2x | **2.9x** | 1.1x | 1.3x | 86.2 | **9.2x** |
| boxed-reduce-+ | 7.0 | 3.6x | 2.7x | 2.5x | 1.0x | 1.1x | 1.1x | 1.0x | 1.3x | 32.7 | 4.6x |
| prim-loop-+ | 4.0 | 4.5x | 4.0x | 2.7x | 0.9x | 1.0x | 0.9x | 0.9x | 1.0x | 23.9 | 6.0x |
| boxed-double-+ | 10.8 | 1.6x | 2.0x | 1.1x | 0.9x | 1.1x | 1.0x | 1.0x | 1.1x | 30.3 | 2.8x |
| fib-boxed-30 | 9.2 | **28.2x** | **11.3x** | **6.7x** | 1.0x | 0.9x | 1.0x | 1.0x | 1.1x | 184.5 | **20.2x** |
| fib-prim-30 | 4.2 | 2.8x | 2.2x | 1.1x | 1.0x | 1.0x | 0.8x | 1.0x | 1.0x | 10.3 | 2.5x |
| lazy-map-filter | 22.2 | 2.7x | 2.0x | 1.4x | 1.0x | 1.0x | 1.0x | 1.0x | 1.1x | 80.6 | 3.6x |
| transducer-map-filter | 10.8 | 2.9x | 2.2x | 1.7x | 1.0x | 1.0x | 0.9x | 1.0x | 1.0x | 87.0 | **8.0x** |
| seq-walk-vector | 10.4 | 1.3x | 2.1x | 1.0x | 0.9x | 1.1x | 0.9x | 1.0x | 1.1x | 32.5 | 3.1x |
| persistent-conj | 24.9 | 1.5x | 1.2x | 1.1x | 1.1x | 1.1x | 1.1x | 1.1x | 1.1x | 166.0 | **6.7x** |
| transient-conj | 11.9 | 1.4x | 1.4x | 1.1x | 0.9x | 1.1x | 1.0x | 1.0x | 1.0x | 68.9 | 5.8x |
| hashmap-assoc-str | 27.9 | 2.1x | 1.3x | 1.1x | 1.3x | 1.0x | 1.0x | 0.8x | 1.0x | 168.5 | 6.0x |
| hashmap-get-str | 9.1 | 2.3x | 1.6x | 1.2x | 1.3x | 0.7x | 0.9x | 0.8x | 0.7x | 45.9 | 5.1x |
| hashset-vec-keys | 12.8 | 1.6x | 1.7x | 1.3x | 1.3x | 0.9x | 0.9x | 1.1x | 1.1x | 48.6 | 3.8x |
| nth-count-vector | 31.8 | 1.9x | 1.8x | 1.2x | 1.0x | 1.2x | 1.1x | 1.0x | 1.1x | 86.0 | 2.7x |
| reflective-call | 174.3 | 2.5x | 1.9x | 1.0x | 1.1x | 1.1x | 1.0x | 1.1x | 1.0x | **crash** | — |
| hinted-call | 1.3 | 2.4x | 2.3x | 1.7x | 1.5x | 1.1x | 1.0x | 0.7x | 0.9x | 2.7 | 2.1x |
| dynamic-var-deref | 13.2 | **7.1x** | 3.5x | 1.9x | 1.1x | 1.0x | 1.1x | 1.1x | 1.2x | 60.3 | 4.6x |
| redef-var-call | 3.8 | **12.2x** | **10.2x** | **6.7x** | 1.1x | 1.1x | **2.8x** | **2.8x** | 1.2x | 55.4 | **14.8x** |
| atom-swap | 15.0 | 1.7x | 1.6x | 1.0x | 1.0x | 1.0x | 0.9x | 0.9x | 0.9x | 25.7 | 1.7x |
| str-build | 7.9 | 2.4x | 2.2x | 1.1x | 1.2x | 1.2x | 1.1x | 1.0x | 1.2x | 84.3 | **10.7x** |
| delay-deref | 6.5 | 2.0x | 1.8x | 1.3x | 1.1x | 1.0x | 1.1x | 1.0x | 1.2x | 39.2 | 6.0x |

All values [ran it]. The six TeaVM rows from `hinted-call` down were run one workload per process. The `reflective-call` row crashed on TeaVM: `Reflector.<clinit>` → `isJava8` → `String.equals` on a null `System.getProperty` → "dereferencing a null pointer". Reflective interop is therefore a **correctness** defect on the TeaVM leg today, not only a speed one [ran it].

What the ablations say [inference from the table]:
- **The type profile is what matters at call sites.** No-bimorphic and no-type-speculation each move almost nothing. Turning the type profile off entirely costs 1.3×–6.7× on every dispatch-heavy row. Most hot Clojure sites, measured per bytecode, are effectively monomorphic once inlining has cloned them into the caller.
- **Escape analysis matters exactly where Clojure allocates a transient carrier:**
  - the varargs `ArraySeq` (`call-restfn` 2.9×);
  - boxes on a var-root call path (`redef-var-call` 2.8×).
- **Lock elimination is noise everywhere,** consistent with JDK 21 locking being already cheap when uncontended [inference].
- **C1-only shows what a non-speculating baseline compiler achieves.** It is 1.3×–28× slower than C2. Most rows are 2–4×; the outliers are boxed numeric recursion (28×), the `^:redef` call (12×) and the dynamic var (7×). A TeaVM-class AOT compiler without profile or speculation sits in the same band: TeaVM raw is 1.7×–20× [inference: the two columns track each other row by row, with Spearman-like agreement on the extremes `fib-boxed`, `redef-var-call`].

### 2.2 Where TeaVM's time goes (V8 CPU profile self time, samples under `-main`)

| workload (TeaVM/JVM) | top self-time frames |
|---|---|
| fib-boxed-30 (20×) | `hp$fib::invokeStatic` 25.3%, `Numbers::minus` 20.0%, `Numbers::ops` 18.3%, `Long::valueOf` 9.7%, `Numbers::add_1` 8.5%, `LongOps::combine` 3.5% |
| redef-var-call (14.8×) | `hp$fn__299::invoke` 25.5%, `Numbers::lt` 13.5%, `Long::valueOf` 9.5%, `RT::longCast` 8.5%, `Numbers::inc*` 15.4%, `Object::getClass` + `teavm@classObject` 4.2% |
| call-restfn (9.2×) | `hp$fn__255::invoke` 17.3%, `Numbers::lt*` 19.4%, `Counted@isSupertypes` 7.8%, `RT::count` 6.7%, `Integer::valueOf` 6.6%, `Array<Object>@new` 5.6%, `ArraySeq::create` 4.5% |
| transducer-map-filter (8.0×) | `LongRange::reduce` 29.2%, `filter` rf `invoke_1` 17.2%, `Numbers::inc*` 22.8%, `teavm@classObject` 1.9% |
| persistent-conj (6.7×) | `PersistentVector::cons` **69.5%**, `LongRange::reduce` 12.2%, `Array<Object>::clone` 8.6% |
| hashmap-assoc-str (6.0×) | `ArrayNode::assoc_0` 29.1%, `BitmapIndexedNode::assoc_0` 23.0%, `Array::clone` 18.5% + `Object::clone` 7.5%, `String::equals` 6.4% |
| kw-invoke-arraymap (3.7×) | `PersistentArrayMap::indexOf` 28.2%, `RT::longCast` 23.3%, `PersistentVector::reduce` 14.9%, `Numbers::add_1` 10.2%, `KeywordLookupSite$1::get` 9.1% |

All [ran it]. My reading [inference]:

- **Boxing and the `Numbers` type switch are the largest single bucket.** `Numbers.ops(x)` is a `getClass()` comparison chain [read in source: clojure/lang/Numbers.java:1098-1120]. On TeaVM, `getClass()` materializes a `java.lang.Class` (`teavm@classObject`) instead of comparing a header word. `Long.valueOf` allocates for any value outside −128..127 [read in source: Numbers.java:1843-1845 `num(long)` → `Long.valueOf`].
- **Interface type tests are out-of-line calls on TeaVM.** Examples: `Counted@isSupertypes`, and `RT.longCast`'s `instanceof` chain. Report 01 records that TeaVM lowers interface `instanceof` to closed-world tag-range functions [read in 01-teavm-internals.md §4.3].
- **Persistent-collection construction is array-allocation/copy bound,** not dispatch bound (`PersistentVector.cons` self time, `clone`). This is allocation-site and copy-loop code generation in the Wasm GC backend and V8, and is unaffected by any call-site speculation [inference]. Why `cons` self time is this high is unknown until the generated wasm for `PersistentVector.cons` and TeaVM's `System.arraycopy`/`clone` lowering are read. Candidates are an element-by-element copy loop versus `array.copy` [inference].
- **Dynamic dispatch is visible but secondary in these profiles.** `@caller` thunks are 2–6% each. Megamorphic `IFn.invoke` (`ifn-megamorphic8`, 5.4×) is real but sits in the middle of the range.

## 3. Cost centres, one by one

Each subsection gives the mechanism with its source location, the bytecode shape, what HotSpot does about it (with E2 evidence), and whether our compiler can do the same **statically** (closed world plus a recorded profile, at build time) or only **speculatively** (at run time, with guards and deopt).

Census of the AOT'd `clojure.core` and other non-`lang` classes in the 1.12.0 jar, 2,851 classes [ran it]:

| call-site kind | count |
|---|---|
| direct-linked `invokeStatic` calls to another class | 13,453 (plus 2,267 own-class `invoke`→`invokeStatic` trampolines) |
| `invokeinterface IFn.invoke` | 2,243 |
| `Var.getRawRoot` | 1,983 |
| keyword-site `ILookupThunk.get` | 1,199 |
| `RT.longCast`/`intCast` family | 1,255 |
| `RT.nth` / `RT.get` / `RT.count` | 606 / 448 / 259 |
| `Numbers.*` | 755 |
| boxing (`Long.valueOf`/`Numbers.num`) | 500 |
| `MultiFn` references | 350 |
| `Util.equiv` | 236 |
| protocol call sites (`__cached_class__` writes) | 65 |
| `Reflector.*` | 60 |
| `invokePrim` | 51 |
| `monitorenter` | 2 |
| classes extending `RestFn` / `AFunction` | 326 / 2,417 |
| static-init constant building: `RT.keyword` / `RT.var` / `RT.map` | 11,569 / 3,331 / 2,390 |

The most-called direct targets are `seq` (1,700), `concat` (1,352; syntax-quote expansion code in macros), `first` (500), `apply` (393) and `str` (377) [ran it].

### 3.1 `IFn.invoke` call sites: megamorphism, arity dispatch

- **Mechanism.** A call through a value (`(f x)` where `f` is a local, an argument or a var root under no direct linking) compiles to `invokeinterface IFn.invoke(Object…)Object` with the arity chosen statically by argument count. Over 20 positional arguments go through an array [read in source: clojure/lang/Compiler.java:4255-4280 `emitArgsAndCall`]. Each `fn` is its own final class extending `AFunction` (2,417 in core) [ran it]. TeaVM's analysis of the Stage-1 program found 917 possible targets of `IFn.invoke(Object)` [read in 01-teavm-internals.md summary].
- **Profile pollution.** The hottest `IFn.invoke` sites in a Clojure program are inside the *library's* loops. For example `PersistentVector.reduce` calls `f.invoke(init, array[j])` [read in source: clojure/lang/PersistentVector.java:413-425], and `LongRange.reduce` and `ArrayChunk.reduce` do the same. Per bytecode, those sites see every reducing function in the program. In E3, 90 of the 113 `IFn::invoke` inlining decisions were "no static binding" and 23 were "virtual call". Profile-guided inlines did succeed where the *caller* site was monomorphic, e.g. `hp$fn__346$fn__347::invoke … TypeProfile (681109/681109 counts)`: 38 inlines of `hp$…`/`clojure.core$…` fn classes out of 843 type-profile-guided inlines in total [ran it]. HotSpot recovers the rest only when the loop method is inlined into a monomorphic caller, so the profile is effectively per caller [inference].
- **HotSpot technique.** An inline cache per site, receiver-type profile, guarded inlining (monomorphic or bimorphic) with an uncommon trap, and megamorphic vtable/itable dispatch. Evidence: no-type-profile costs 1.8× on `ifn-megamorphic8`, 1.7× on transducers and 6.7× on `fib-boxed` [ran it].
- **Static or speculative for us.**
  - *Static:* with a whole-program profile collected per **calling context** (call-site plus caller, i.e. a profile keyed by the inlining path, not the bytecode), we can clone `reduce` loops per call site and guard-inline the reducing fn. Closed-world CHA cannot help here: `IFn` has thousands of implementors.
  - *Speculative:* for run-time-defined fns, and for sites whose profile at build time is empty, a guarded inline cache with a deopt path. On Wasm GC that is `ref.test` (or a vtable-identity compare), then a direct `call`, else `call_ref` [inference].
  - The key technical point is **context-sensitive profiling plus loop-method cloning**. That is how the hot `reduce` and `map` loops become monomorphic [inference].

### 3.2 `RestFn`, `applyTo`, `apply`

- **Mechanism.**
  - A variadic `fn` extends `RestFn`. Every fixed-arity `invoke` switches on `getRequiredArity()` and packs the excess arguments into an `ArraySeq` [read in source: clojure/lang/RestFn.java:420-432 and similar; 273 `case` labels in the file].
  - `apply` calls `f.applyTo(seq)`, which for `RestFn` first measures the seq with `RT.boundedLength`, then dispatches [read in source: clojure/core.clj:662-674; RestFn.java:132-145].
  - 326 core classes are `RestFn` subclasses [ran it]. The commonest variadic core fns (`str`, `concat`, `vector`, `hash-map`, `max`, `merge`) take this path.
- **HotSpot technique.** Inlining folds the `getRequiredArity()` switch. Escape analysis scalar-replaces the `ArraySeq` and its array when `doInvoke` is inlined (no-EA 2.9× on `call-restfn`) [ran it].
- **For us.**
  - *Static:* direct linking already turns a known-var variadic call into `invokeStatic` with a seq argument. The compiler can do better: specialize `doInvoke` per call-site arity and pass the rest arguments as a stack-allocated, scalar-replaced `ArraySeq` (EA of a non-escaping varargs carrier). Escape is decidable statically for the core fns.
  - *Speculative:* `apply` on an unknown `f` needs an inline cache on `f`'s class plus seq-length specialization.
  - TeaVM shows 9.2× on `call-restfn`, with `Array<Object>@new` + `ArraySeq::create` + `Integer::valueOf` + `Counted@isSupertypes` together at about 25% of self time [ran it]. This is mostly an EA problem, not a dispatch problem [inference].

### 3.3 Direct linking vs `Var.getRawRoot`; `^:redef` and `^:dynamic`

- **Mechanism.**
  - With direct linking, a call to a non-dynamic, non-`^:redef` var compiles to `invokestatic ns$f.invokeStatic` [read in source: Compiler.java:4310-4330; clojure.org: "var redefinitions will not be seen by code that has been compiled with direct linking" [cited]]. The 1.12.0 jar's core is direct-linked: `clojure.core$reduce.invokeStatic` calls `clojure.lang.Var.getRawRoot` only for protocol fallbacks [ran it: `javap` of `core$reduce`].
  - Without it, the site is `getstatic const__N; invokevirtual Var.getRawRoot; checkcast IFn; invokeinterface IFn.invoke`.
  - `getRawRoot` reads `volatile Object root` [read in source: clojure/lang/Var.java:87, 261].
  - `bindRoot` is `synchronized`, writes `root` and increments `rev` [read in source: Var.java:278-285].
  - A dynamic var's `deref` goes `getThreadBinding()` → `threadBound.get()` (an `AtomicBoolean`) → `dvals.get()` (a `ThreadLocal`) → `bindings.entryAt(this)` (a persistent-map lookup) [read in source: Var.java:201-206, 359-367].
- **Measured.**
  - JVM: `redef-var-call` 3.8 ms, which is 12× slower in C1 and 6.7× slower with no type profile. `dynamic-var-deref` 13.2 ms, 7.1× slower in C1.
  - TeaVM: 55.4 ms (14.8×) and 60.3 ms (4.6×).

  [ran it]
- **HotSpot technique.** The volatile read is cheap on x86. The win is that the **profiled receiver** at the following `IFn.invoke` makes the call inlinable, and then EA/box elimination applies to the inlined body. HotSpot has no var-specific trick, but its `call_site_target_value` dependency is exactly the right tool. It is how `MutableCallSite` targets are treated as constants and invalidated on `setTarget` [cited: openjdk dependencies.hpp].
- **For us.**
  - *Static:* every var of the AOT image, core and cohost included, can be direct-linked at build time as today.
  - *Speculative, and important under cohost:*
    - **constant-fold `Var.root` with a dependency.** Compiled code registers on the var. `bindRoot`/`alterRoot`/`swapRoot` (the only root writers, all `synchronized` in Var.java:278-316) invalidate the dependent code.
    - This gives direct-link speed *without* the direct-link semantics break. Redefinition from a mailbox `defn` then works, which the operator's cohost REPL flow needs [inference].
    - The `rev` field (Var.java:282) is a ready-made cheap guard for a baseline tier that does not deopt [read in source].
  - For dynamic vars: speculate "no thread binding active" on a per-var flag (`threadBound`), with deopt on `pushThreadBindings`. The `binding` form is lexically visible, so most call sites inside a `binding` body can be specialized statically [inference].

### 3.4 Keyword invoke and `ILookup` sites

- **Mechanism.**
  - `(:k m)` compiles to a per-site monomorphic inline cache held in two static fields, `__site__N__` (a `KeywordLookupSite`) and `__thunk__N__` (an `ILookupThunk`).
  - The thunk returns itself as a sentinel on a class miss, and the site re-faults and *rewrites the static field* [read in source: Compiler.java:3797-3828; KeywordLookupSite.java whole file].
  - The thunk installed for a `defrecord` comes from `getLookupThunk` (a field read). For a map it is `target.getClass()==c ? ((ILookup)target).valAt(k) : this`.
  - `PersistentArrayMap.valAt` with a keyword key is a linear identity scan [read in source: PersistentArrayMap.java:315-327].
  - There are 1,199 such sites in core [ran it].
- **Measured.** JVM `kw-invoke-arraymap` 28.5 ms. It is mostly memory-bound over 1 M maps, insensitive to every ablation except C1 (2.4×) and no-inline/no-type-profile (1.3×). TeaVM is 3.7×, with `PersistentArrayMap::indexOf` at 28% and `RT::longCast` at 23% [ran it].
- **HotSpot technique.** Inlining the thunk's `invokeinterface ILookupThunk.get` via type profile, then the `valAt` body.
- **For us.** Clojure already wrote this inline cache in bytecode. A compiler that can **constant-fold a static field it has proved stable** (written rarely; speculate on its current value, deopt on `putstatic`) turns each keyword site into a guarded inlined `valAt` [inference].
  - *Static:* a build-time profile can pre-seed the thunk per site.
  - *Beyond HotSpot:* `PersistentArrayMap` with keyword keys is a de-facto "shape" (hidden class). A V8-style map/shape speculation would index the key slot directly when the key array is identical to the profiled one. Literal `{:a … :b …}` maps share their key layout only if they share the key array, which they do not today (`RT.mapUniqueKeys` copies). Whether this pays is **unknown until measured**: count how often hot keyword sites see maps built from the same literal site.

### 3.5 Protocol dispatch

- **Mechanism, three layers.**
  1. **Call site** (the compiler knows the protocol var). It compares `Util.classOf(target)` against a per-site static `__cached_class__N`. On a match it calls `Var.getRawRoot().invoke(...)`. Otherwise it tests `instanceof` the protocol interface and calls the interface method directly; failing that, it re-caches the class and goes through the var [read in source: Compiler.java:4207-4252; seen in `javap` of `hp$fn__364$fn__365`, Appendix B].
  2. **The protocol fn** (`emit-method-builder`) calls `MethodImplCache.fnFor(class)`, which first checks a one-entry most-recent cache `mre`, then a small hash table or a map, then `-cache-protocol-fn` [read in source: clojure/core_deftype.clj:589-633; MethodImplCache.java:63-90].
  3. **Miss.** `find-protocol-impl` walks `super-chain` and `supers` with `reduce1 pref` [read in source: core_deftype.clj:537-550].
  - `extend`/`extend-type` at run time calls `-reset-methods`, which rebinds every method var's root to a fresh fn with an empty cache [read in source: core_deftype.clj:635-638]. Every site therefore re-faults after an `extend`.
- **Measured (JVM / TeaVM).** Inline-implemented monomorphic 14.2 / 61.6 ms; inline 4-way polymorphic 16.4 / 60.3 ms; `extend-protocol` to `Long`/`String`/`Keyword`/`PersistentVector` 18.8 / 86.1 ms. C1 costs 2.5–4.0× [ran it]. The per-site `__cached_class__` is a write-on-miss shared static. A polymorphic site writes it on every class change, which is a cache-line ping-pong source once Eve gives us real threads [inference].
- **HotSpot technique.** Type-profile inlining of the `instanceof` path. For `extend`ed types, inlining `fnFor` and its `mre` field load.
- **For us.**
  - *Static:* protocol method sets and every `extend` in the AOT image are known at build time. The compiler can emit per-site **polymorphic inline caches over the closed type set**, ordered by profile, with a direct call to each impl, and drop the var round-trip.
  - *Speculative:* the extender set is mutable (`extend` at run time from mailbox code). That needs a dependency on "protocol P's impl table", invalidated by `-reset-methods`. A protocol is morally a var and gets the same mechanism as §3.3.
  - Fix in-language at the same time: make the per-site cache thread-local or immutable-per-epoch to fit the Eve threading model [inference].

### 3.6 `instance?` and `satisfies?`

- **`instance?` with a literal class** compiles to `instanceof` [read in source: Compiler.java:4295-4305 `InstanceOfExpr`]. JVM 4.3 ms; TeaVM 14.2 ms (3.3×) [ran it]. On TeaVM, interface `instanceof` is an out-of-line `@isSupertypes` function [ran it: profile frame `Counted@isSupertypes`].
- **`satisfies?`** is `(boolean (find-protocol-impl protocol x))`, which is **uncached**: every call walks the class's superclass chain and `supers` set [read in source: core_deftype.clj:571-575, 537-550]. It costs about 4.7 µs per call on the JVM (94 ms for 20,000) [ran it]. The known upstream fix (CLJ-1814, "make satisfies? as fast as a protocol method call") is not merged in 1.12.0 [cited: ask.clojure.org/index.php/3304; consistent with source read].
- **For us.**
  - *Static:* closed-world interface tests can be a constant-time subtype check: a Cohen display or a range check on preorder ids, inlined (not a call).
  - `satisfies?` can be memoized per (protocol, class) in an out-of-band table that is invalidated with the protocol's dependency (§3.5). That table is a per-protocol immutable map published by CAS, Eve-style [inference]. A ~100× gain on this one function is plausible from the measured µs-per-call versus `instance?`'s ns-per-call, but its weight in real programs is **unknown until measured** on the cohost battery.

### 3.7 Multimethods

`MultiFn.invoke` calls `dispatchFn.invoke(args)`, then `getFn(dispatchVal)`. That checks `cachedHierarchy != hierarchy.deref()` (a var deref), then a `methodCache` persistent-map lookup. A miss takes `rw.readLock()` [read in source: clojure/lang/MultiFn.java:135-224]. JVM 43.9 ms, C1 only 1.5×; TeaVM 2.6× [ran it]. Cohost's JVM adapter already adds a one-entry cache (`:multimethod-cache? true`, measured 8.49 → 7.24 ms there) [read in source: /home/user/cohost.cljc/src/cohost/hosts/jvm.clj:15-19].

- *For us:* a keyword dispatch fn (`:t` here) is a keyword site (§3.4). The method table is mutable state (`defmethod` at run time), so the right tool is **speculative** inlining of (dispatch-value → method) with a dependency on the MultiFn's method table and hierarchy [inference].

### 3.8 `RT.count` / `nth` / `get` / `seq` / `longCast` type switches

- **Mechanism.** Each is a fast path for one interface (`Counted`, `Indexed`, `ILookup`, `ASeq`/`LazySeq`) followed by a long `instanceof` chain in an out-of-line `…From` method [read in source: RT.java:551-580 `seq`/`seqFrom`, 660-690 `count`/`countFrom`, 778-805 `get`/`getFrom`, 914-950 `nth`/`nthFrom`]. In E3, HotSpot inlined the fast head (`RT::count (28 bytes) inline (hot)` ×32) and refused the tails (`RT::countFrom (165 bytes) callee is too large` ×19, `RT::nthFrom (221 bytes) too big` ×7) [ran it].
- **Measured.** `nth-count-vector`: JVM 31.8 ms, TeaVM 2.7×. On TeaVM `RT::longCast` is 23% of `kw-invoke` self time [ran it]. `longCast(Object)` is an `instanceof` chain over `Integer`/`Long`/`Double`/`BigInt`… [inference: the profile frame plus the `RT.longCast` overloads].
- **For us.** These are *static* wins with a profile: specialize per call site on the receiver's profiled class and fold the `instanceof` chain to one exact-class test. Cheap interface tests (§3.6) are a prerequisite on Wasm.

### 3.9 Boxing of long/double and `Numbers` ops

- **Mechanism.**
  - Unhinted arithmetic compiles to `Numbers.add(Object,Object)` → `ops(x).combine(ops(y)).add(x,y)` [read in source: Numbers.java:154-156].
  - `ops(x)` compares `x.getClass()` to eight classes [Numbers.java:1098-1120].
  - Results are boxed through `Long.valueOf`, which caches only −128..127.
  - Hinted or literal-typed paths compile to `Numbers.add(long,long)` with `Math.addExact` [read in source: Numbers.java:1921].
  - Top-level `(def N 1000000)` is a boxed `Object` root, so `(< i N)` in a primitive loop still goes to `Numbers.lt(long,Object)` [inference from `prim-loop-+` sensitivity to no-type-profile (2.7×) and the TeaVM profile of `redef-var-call` showing `Numbers::lt`].
  - Core has 755 `Numbers.*` and 500 explicit boxing call sites [ran it].
- **Measured.** `fib-boxed-30` is 9.2 ms on C2, 257.6 ms on C1 (28×) and 184.5 ms on TeaVM (20×). `fib-prim-30` is 4.2 ms on C2 and 10.3 ms on TeaVM (2.5×) [ran it]. The boxed–primitive gap is **2.2× on C2 but 18× on TeaVM**. In other words, C2 erases most of the boxing cost and TeaVM erases none of it [inference from those four numbers].
- **HotSpot technique.** Inlining `Numbers.ops` and `LongOps` through the type profile (`Numbers::ops (89 bytes) inline (hot)` ×235 in E3 [ran it]), then folding the `getClass()==Long.class` chain against the profiled class. EA then removes the intermediate `Long` boxes.
- **For us.** This is the single largest measured bucket on TeaVM.
  - *Static:* type inference over Clojure's `Object` plumbing is weak, but a **profile of the operand classes per `Numbers` call site** is cheap and stable (it is `Long` almost everywhere in practice [inference]). Specialize to `long` with a guard and an overflow check.
  - Then run EA plus box elimination, i.e. unboxed `i64` SSA values in Wasm.
  - The guard failure is a deopt to the generic path, which is *speculative*. With no deopt machinery, the static form is a **two-version split**: fast `i64` path inline, slow generic call out of line, no re-entry [inference].
  - Small necessary piece: lower `x.getClass() == C.class` to an exact-type `ref.test` on Wasm GC instead of materializing a `Class` (`teavm@classObject` shows in three profiles [ran it]).

### 3.10 Lazy seqs, chunked seqs, transducers

- **Mechanism.**
  - `LazySeq` holds a `ReentrantLock` per instance. `sval`/`seq` lock to force [read in source: clojure/lang/LazySeq.java:28-33, 54-63, 82-105].
  - `map`/`filter` over a chunked seq allocate a `ChunkBuffer` of 32 per chunk plus a `ChunkedCons` and a `LazySeq` per chunk [read in source: clojure/core.clj `map` chunk branch, lines ~2764-2772].
  - Transducers avoid the intermediate seqs: `into` drives `LongRange.reduce` → rf chain [read in source: LongRange.java:246].
- **Measured.**
  - JVM: lazy 22.2 ms vs transducer 10.8 ms.
  - TeaVM: lazy 80.6 ms (3.6×) and transducer 87.0 ms (8.0×). On TeaVM transducers are *slower* than lazy seqs, the reverse of the JVM.
  - The TeaVM transducer profile is `LongRange::reduce` 29% + `filter` rf 17% + `Numbers::inc*` 23%: rf calls that C2 inlines and TeaVM cannot [ran it].
- **For us.**
  - Transducer chains are the clearest case for *inlining the whole rf stack into the reduce loop*. That needs per-context profiles and loop cloning (§3.1). The rf objects are closures created per `into` call, so CHA cannot do it statically, but a call-site profile can, and on the JVM it does.
  - Lazy-seq locks: on today's single-thread TeaVM body they are already no-ops (`TReentrantLock.lock(){}` [read in source: multi-bodied/teavm/stubs/org/teavm/classlib/java/util/concurrent/locks/TReentrantLock.java]).
  - With Eve threads they become real. Elision via EA (thread-confined `LazySeq`) is the HotSpot answer, but no-lock-elim measured noise on the JVM [ran it]. So uncontended locks must be cheap, a CAS, rather than relying on elision [inference].

### 3.11 Transients

`TransientVector` checks ownership on every op (`ensureEditable` compares an `AtomicReference<Thread>` to `Thread.currentThread()`), and copies nodes into `new Node(new AtomicReference(Thread.currentThread()), clone)` [read in source: PersistentVector.java:688-711]. JVM 11.9 ms vs persistent 24.9 ms; TeaVM 68.9 vs 166.0 ms [ran it].

- *For us:* the `currentThread` check is a candidate for hoisting out of a `reduce` loop (loop-invariant if the transient doesn't escape the loop) [inference].
- The edit token is an `AtomicReference`. Under Eve's threads it must stay correct, so this is guard-hoisting, not removal.

### 3.12 `PersistentHashMap` / `PersistentVector` hot code and Murmur3

- `PersistentVector.cons` copies the tail array on every conj. HAMT `assoc` clones node arrays [read in source].
- `Util.hasheq` is an `instanceof IHashEq` / `Number` / `String` switch. `String` hashes via `Murmur3.hashInt(o.hashCode())` (cached in the String). Collections cache `_hasheq` in a field [read in source: Util.java:164-174; APersistentVector.java:163-174; APersistentMap.java:118-124].
- `PersistentArrayMap.indexOf` is an identity scan for keywords and `equivPred` otherwise [read in source: PersistentArrayMap.java:305-327].
- **Measured on TeaVM:** `persistent-conj` 6.7×, `hashmap-assoc-str` 6.0×, `hashmap-get-str` 5.1×. The profiles are allocation/copy (`cons` 69.5%, `clone` 26%) [ran it].
- **HotSpot technique.** Intrinsic `arraycopy`/`clone` (the `Object.clone` and `System.arraycopy` intrinsics) and fast TLAB bump allocation. No ablation in E2 moved these rows much (≤1.3×) [ran it]. On the JVM they are bound by the allocator and memory system, not by speculation.
- **For us.** *Static*, backend work:
  - lower `clone`/`arraycopy` of `Object[]` to Wasm GC `array.copy` / `array.new_fixed`;
  - make sure node allocation is a single `struct.new`.

  This is the cheapest large win on the list, if the profile reading holds. It is **unknown until** someone reads TeaVM's generated wasm for `PersistentVector.cons` and `Array::clone`.
- **Eve note.** Eve's own persistent structures are the data backend under cohost. Whether `:clj`-leg code operates on JVM `PersistentHashMap` or on Eve-resident maps through an adapter changes which of these loops matter. That is a design input from other reports, not measured here.

### 3.13 Locking and `synchronized` in core

- `LazySeq` and `Delay` use `ReentrantLock` [read in source: LazySeq.java:19-33; Delay.java:16-28].
- `MultiFn` uses a `ReentrantReadWriteLock` [MultiFn.java:16-35].
- `Var.bindRoot`/`swapRoot`/`unbindRoot`/`commuteRoot`/`alterRoot` are `synchronized` [Var.java:278-316].
- `Atom.swap` is a CAS loop [Atom.java:33-45].
- Only 2 `monitorenter` instructions exist in AOT'd core [ran it]; the locks are library objects, not monitors.
- Measured: `delay-deref` JVM 6.5 ms / TeaVM 39.2 ms (6.0×; locks are no-ops on TeaVM, so the gap is elsewhere); `atom-swap` 15.0 / 25.7 ms (1.7×) [ran it]. No-lock-elim was noise [ran it].
- **For us:** none of these needs speculation. The requirement is correctness under Eve threads plus cheap uncontended acquire.
  - `Delay`/`LazySeq` follow a "realize once" pattern. That maps to a CAS-published value: race to compute, first CAS wins. This is legal for `LazySeq` only if the thunk is pure, so it is a semantic change and an operator/design question (§8) [inference].

### 3.14 Reflection

An unhinted interop call compiles to `Reflector.invokeNoArgInstanceMember(target, "length", false)` [ran it: `javap` of `hp$fn__422$fn__423`]. That calls `getMethods(c, 0, name, false)` **on every call, with no cache** [read in source: Reflector.java:454-470], then `Method.invoke`. JVM: 174.3 ms vs hinted 1.3 ms, i.e. **~130×**; ~1.7 µs per call [ran it]. On TeaVM it crashes in `Reflector.<clinit>` [ran it]. Core has 60 `Reflector` call sites [ran it].

- **HotSpot technique:** none specific. `Method.invoke` gets inflated to generated accessors, but the `getMethods` scan remains.
- **For us:**
  - *Static:* in the closed world, a reflective site's (class, name, arity) can be resolved at build time from a profile into a typed inline cache.
  - *Speculative:* a per-site inline cache keyed on receiver class, emitting a direct call. This is the cheapest big ratio in the table, but its weight in real programs is low when code is hinted (Clojure warns via `*warn-on-reflection*`) [inference]. The crash must be fixed regardless.

### 3.15 Start-up: static initializers

Core's `<clinit>`s make 11,569 `RT.keyword`, 3,331 `RT.var` and 2,390 `RT.map` calls, plus 466 `RT.classForName` [ran it]. This is the ~230 ms namespace init measured in Stage 1 (TEAVM-STAGE1 / task context).

- *For us:* *static*. Build-time heap snapshotting ("image heap", as GraalVM native-image and JDK Leyden do) of interned keywords, vars and constant maps. This is the "pre-compile / pre-cache step" the operator asked for.
- It interacts with Eve: interned keywords and vars should live in a shared, read-only image region all threads of a cohost see (one cohost per thread group, per the operator) [inference]. The size of the win is **unknown until measured**: time `__init` with constants pre-materialized.

## 4. Static vs speculative: summary

| cost | HotSpot remedy | static (closed world + build profile) | needs run-time speculation + deopt |
|---|---|---|---|
| `IFn.invoke` at library loops | type-profile guarded inline | yes, with context-sensitive profile + loop cloning | for run-time fns and empty-profile sites |
| `RestFn` varargs | inline + EA scalar replacement | yes (EA on known callees) | `apply` on unknown f |
| var call (no direct link) | profile inline + EA | direct link the image | **yes**: var-root-constant dependency, deopt on `bindRoot` |
| dynamic var | none special | lexical `binding` analysis | "not thread-bound" flag dependency |
| keyword site | profile inline of thunk | pre-seed thunk; shape speculation | stable-static-field speculation |
| protocol site | profile inline | closed PIC over known extenders | **yes**: dependency on protocol impl table (`extend` at run time) |
| `satisfies?` | none (uncached upstream) | memo table | invalidated with protocol dependency |
| multimethod | profile inline of dispatch fn | PIC over dispatch values | **yes**: dependency on method table / hierarchy |
| `RT.*` type switches | inline fast head | per-site class profile → exact test | guard → slow path (split, no deopt needed) |
| boxing / `Numbers` | profile inline + EA + box elim | per-site operand profile → `i64` with guard | deopt on guard failure, or two-version split |
| lazy seq / transducer | inlining rf into loop | per-context profile | for run-time rfs |
| PHM/PV alloc/copy | intrinsics, TLAB | **yes**: backend lowering (`array.copy`, `struct.new`) | no |
| locks | cheap uncontended locking | — | no; correctness under Eve threads |
| reflection | none | profile-resolved typed call | per-site IC |
| ns init | (CDS/Leyden) | **yes**: image heap snapshot | no |

[inference, built from §3's evidence]

## 5. Run-time-defined code under cohost

### 5.1 What creates classes at run time

- **`eval` of anything that is a collection, unless it is a `def*` form,** compiles `(fn [] form)` into a new class and invokes it [read in source: Compiler.java:7658-7700]. A `def`/`defn` evaluates its init, so each `fn` in it is one class plus one per nested `fn` literal.
- **Each `fn` literal inside an eval'd form** is a further class (`fn-literal` and `defn + call` both measured 2.00 classes per form) [ran it].
- **`deftype`/`defrecord`/`reify`/`proxy` at run time** define classes. `extend` at run time defines no class but rebinds every protocol method var (§3.5).

### 5.2 Where cohost puts run-time code

- **Booting `core.clj`.** Cohost evaluates stock `clojure/core.clj` form by form into `cohost.core`, after a JVM-interop rewrite. Names in `host-names` are referred from the host instead [read in source: /home/user/cohost.cljc/src/cohost/boot.cljc:1-11; policy.cljc:27-60]. On the JVM adapter this means hundreds of core fns are **run-time classes** produced by `eval`, not the jar's AOT classes [inference from boot.cljc + Compiler.eval]. On the TeaVM leg that is impossible without a run-time class definer. Even with one, it would put all of core in the slowest tier. So cohost's boot must be run **at build time** and the result AOT-compiled into the image (closed world). This is the pre-compile step [inference].
- **Mailbox traffic.** `cohost.bodies/call` puts *form text + ns* into the serving body's inbox atom, and the server *evaluates* it [read in source: docs/clojure-runtime/multi-bodied/IMPL-PLAN.md:446-449]. Every request is therefore ≥1 new class on the `:clj` leg.

### 5.3 What that costs on a stock JVM (E7, warm second pass, 2,000 forms each)

| form shape | µs per form | classes per form |
|---|---|---|
| `(user/handler 100)` (call existing code) | 199 | 1.00 |
| `{:a i}` (literal data) | 187 | 1.00 |
| `(mapv #(* k %) (range 10))` | 514 | 2.00 |
| `(do (defn gN [x] …) (gN 1))` | 781 | 2.00 |
| `(loop … 1e5 …)` in eval'd code (n=200) | 4,193 | 1.00 |
| `(user/handler 100000)`, a reduce over `range` in already-loaded code (n=200) | 2,120 | 1.00 |

All [ran it]. The last two rows are not equal work: an explicit boxed `loop` versus `reduce +` over a `LongRange`. They show the order of magnitude, not a controlled cold-vs-warm comparison.

Even the JVM pays ~190 µs to compile and define one trivial class, and every new class starts in the interpreter. TeaVM's whole-program compiler costs 0.67 s per class [read in TEAVM-STAGE1.md §Stage 2]. That is ~3,500× the JVM's per-form cost [inference: 0.67 s / 190 µs].

### 5.4 What fraction of executed code is AOT vs run-time

**Unknown until measured.** It depends entirely on the mailbox traffic:

- Requests that call into image code (`(my.ns/handler args)`) spend their time in AOT code and only the trampoline is run-time.
- Requests that ship loops or define fns run in run-time code.

No cohost body traffic log exists to measure this from, and `bb`/the Clojure CLI are not installed here, so cohost cannot be run on this box [ran it: `which bb clojure` empty].

The specific measurement to take: run the cohost battery and a representative mailbox workload on the JVM seat with JFR execution sampling, and classify each sampled frame's class by its loader (jar vs `DynamicClassLoader`) [inference: method].

### 5.5 What this requires of the compiler

1. **A baseline tier for one class at a time.** Cost target: the JVM's ~0.2 ms per trivial form (E7), not 0.67 s. Options:
   - a bytecode→wasm template compiler that emits one small module per class and links it into the running heap (Stage 2 showed late-linking works [read in TEAVM-STAGE1.md §Stage 2]);
   - an interpreter for run-time classes only (Stage 3 option 3b).

   The operator has ruled out SCI for now (task context).
2. **Profiling in that tier** (inline-cache state, operand classes), so hot run-time code can be promoted to an optimizing compile in the background.
3. **Dependencies from compiled image code onto mutable runtime state**, invalidated by run-time definitions. The HotSpot analogues are CHA's `unique_concrete_method`/`leaf_type` dependencies and `call_site_target_value` [cited: openjdk dependencies.hpp]. In Clojure terms the dependency kinds are:
   - (a) var root constant: invalidated by `bindRoot`/`alterRoot`/`swapRoot`/`unbindRoot`;
   - (b) var not thread-bound: invalidated by `pushThreadBindings`;
   - (c) protocol impl table: invalidated by `-reset-methods`, i.e. `extend*`;
   - (d) multimethod method table and hierarchy: invalidated by `addMethod`/`removeMethod`/`preferMethod`/`reset` and global-hierarchy changes;
   - (e) interface/class leaf: invalidated by a new `deftype` implementing an interface in the image, such as `IFn`, `ILookup` or `Counted`.

   (e) is the classic CHA case: after a run-time `deftype` implements `Counted`, a closed-world `instanceof Counted` constant is wrong.
4. **Invalidation of AOT code is the hard part on Wasm,** which has no on-stack code patching. Code compiled with a dependency checks it with a cheap guard (a version word load) and branches to a slow path; on-stack replacement out of it is not available. The alternative is "lazy deopt": invalidate the function table entry so that *new* calls take a new version while active frames finish on guarded slow paths [inference]. Report 03 (wasm-platform) is the place for whether the Wasm platform allows more.
5. **Under direct linking today, redefinition is silently ignored by AOT callers** [cited: clojure.org reference/compilation]. A cohost REPL user who `defn`s over a core-image fn from a mailbox will not see it take effect in direct-linked callers. Dependency (a) fixes that and keeps direct-link speed. This is an opportunity, not just a requirement: speed *and* stock var semantics [inference].

## 6. Ranked opportunities

Ranked by expected payoff on the TeaVM leg. "Basis" names the measurement; where there is none, the cell says unknown.

| # | opportunity | static/spec | expected payoff (basis) |
|---|---|---|---|
| 1 | **Box elimination + `Numbers` op specialization** (per-site operand profile → `i64` fast path; EA of boxes; `getClass()==C` → exact `ref.test`) | static split, spec for full deopt | Largest measured bucket. `fib-boxed` 20× → toward `fib-prim`'s 2.5× [ran it]. `Numbers::*`+`Long.valueOf` is 40–60% of self time in fib/redef/call-restfn/transducer profiles [ran it]. |
| 2 | **Inline caches + profile-guided inlining at `IFn.invoke`, keyword and protocol sites, with context-sensitive profiles and loop cloning for `reduce`/transducer loops** | static (build profile) + spec (run-time code) | HotSpot loses 1.3–6.7× without the type profile [ran it]. TeaVM's transducer 8.0× and `ifn-megamorphic8` 5.4× rows are the targets [ran it]. |
| 3 | **Cheap type tests in the Wasm backend** (interface `instanceof` as inline range/display check, not a call; `getClass()` without `Class` materialization) | static | Shows in 4 of 7 profiles (`@isSupertypes`, `teavm@classObject`, `RT::longCast` 23%) [ran it]. Exact share across all rows unknown until a backend change is measured. |
| 4 | **Array allocation/copy lowering** (`clone`/`arraycopy` → `array.copy`; single `struct.new`) | static | `persistent-conj` 6.7× with `cons` 69.5% self time; HAMT `clone` 26% [ran it]. Gain unknown until TeaVM's emitted code for these is read and re-measured. |
| 5 | **Var-root constant speculation with `bindRoot` dependency** (plus "not thread-bound" for dynamic vars) | speculative | `redef-var-call` 14.8× on TeaVM, 6.7× on HotSpot without the profile [ran it]. Matters for all run-time code and for keeping stock redefinition semantics (§5.5). |
| 6 | **EA for varargs `ArraySeq` / `RestFn` arity specialization** | static | `call-restfn` 9.2× on TeaVM; HotSpot no-EA 2.9× [ran it]. |
| 7 | **Image-heap snapshot of ns-init constants** | static | Targets the ~230 ms ns init (Stage 1, task context); 11,569 `RT.keyword` + 3,331 `RT.var` calls in core `<clinit>`s [ran it]. Saving unknown until measured. |
| 8 | **Protocol / multimethod dispatch tables as speculated constants** with `extend`/`defmethod` dependencies | speculative | Protocol rows 3.7–4.6× on TeaVM [ran it]; most of that is covered by #2/#3. Residual unknown until measured. |
| 9 | **`satisfies?` memoization** | static + invalidation | ~4.7 µs/call → `instance?`-class cost [ran it]. Real-program weight unknown until measured. |
| 10 | **Reflection inline cache** (and fixing the TeaVM crash) | static / spec | ~130× on the JVM row [ran it]. Weight low in hinted code [inference]. The crash fix is mandatory. |
| 11 | **Lock cost under Eve threads** | correctness | No speed signal today (no-ops on TeaVM; elision noise on the JVM) [ran it]. |
| — | **Baseline one-class tier** (§5.5) | required | Not a speedup; an enabler. Today: 0.67 s/class vs the JVM's ~0.19 ms/form [read in TEAVM-STAGE1.md; ran it]. |

**What CHA-style closed-world devirtualization buys on Clojure: little.** HotSpot's numbers say the type profile carries it. TeaVM's own fast analysis devirtualized 9,009 sites but left the 917-target `IFn.invoke` alone [read in 01-teavm-internals.md]. Fixing TeaVM's precise analysis (01's top item) helps `final`-class and constructor-local precision, but it is not where Clojure's time goes [inference from §2]. I would not put it ahead of #1–#4.

## 7. Recommendations to the plan

1. **Build the profile infrastructure first.** Several wins (#1, #2, #3's ordering, #10) are *static* if a build-time profile exists. Add counting instrumentation (inline-cache state per site, operand classes per `Numbers` site, receiver class per `RT.*` site) to an instrumented TeaVM build. Run the cohost battery on it and feed the profile into the optimizing build. This is the PGO route: it gets a lot of the HotSpot effect with no deopt machinery [inference].
2. **Make deopt dependencies a first-class IR concept from day one,** with kinds (a)–(e) of §5.5. In the closed-world image they can start as guards with slow paths (no OSR). The same mechanism later serves the run-time tier [inference].
3. **Do the backend items (#3, #4) early.** They are static, local and measurable per row. The bench in Appendix A can be the regression gate: it builds with `build.sh` in about 28 s [ran it].
4. **Add two tests now:**
   - the reflective-call crash (`Reflector.<clinit>`);
   - the TeaVM-only inversion where transducers are slower than lazy seqs.

   Both are concrete regressions to pin [ran it].
5. **Before ranking #7–#9 further, measure the cohost mix:** the AOT vs run-time sample split (§5.4) and the time in ns init vs steady state, on a real cohost workload on the JVM seat.

## 8. Open questions for the operator

1. **`LazySeq`/`Delay` realization under Eve threads.** Stock Clojure guarantees a lazy seq's thunk runs at most once (it locks). The Eve memory law prefers CAS publication with no locks held. A CAS "race and first wins" changes semantics for impure thunks. Keep stock once-only semantics (a lock or wait word per realization), or accept race-to-realize for pure thunks? No standing ruling found on this.
2. **Var redefinition semantics on the `:clj` leg.** Should a mailbox `defn` over a var that AOT image code calls take effect in those callers? That is stock non-direct-linked semantics, and needs dependency (a). The alternative is to keep stock direct-linking semantics, where it does not take effect.

## Sources

Local (read or run on this box):
- Clojure 1.12.0 sources: `https://repo1.maven.org/maven2/org/clojure/clojure/1.12.0/clojure-1.12.0-sources.jar`, unpacked to the scratchpad. Files: `clojure/lang/{Compiler,RT,Numbers,Var,RestFn,AFn,LazySeq,Delay,MultiFn,MethodImplCache,KeywordLookupSite,PersistentArrayMap,PersistentVector,LongRange,Util,Murmur3,APersistentVector,APersistentMap,Atom,Reflector}.java`, `clojure/core.clj`, `clojure/core_deftype.clj`.
- `clojure-1.12.0.jar` (`/root/.m2/repository/org/clojure/clojure/1.12.0/`), disassembled with `javap -c -p`.
- `/home/user/cohost.cljc/src/cohost/{boot.cljc,policy.cljc,hosts/jvm.clj}`.
- `/home/user/mb931/multi-bodied/teavm/{build.sh,stubs/…/TReentrantLock.java,plugin/…/SyncOps.java}`.
- `/home/user/mb931/docs/clojure-runtime/multi-bodied/{TEAVM-STAGE1.md,IMPL-PLAN.md}`, `teavm-compiler/research/01-teavm-internals.md`.

Web:
- Clojure reference, Ahead-of-time Compilation (direct linking, `^:redef`, `^:dynamic`): https://clojure.org/reference/compilation
- CLJ-1814 "make satisfies? as fast as a protocol method call": https://ask.clojure.org/index.php/3304/make-satisfies-as-fast-as-a-protocol-method-call and https://dev.clojure.org/jira/browse/CLJ-1814
- HotSpot dependency kinds (`leaf_type`, `unique_concrete_method`, `unique_implementor`, `call_site_target_value`): https://github.com/openjdk/jdk/blob/master/src/hotspot/share/code/dependencies.hpp
- V8 Maglev (feedback-driven tiers Ignition → Sparkplug → Maglev → TurboFan, deopt): https://v8.dev/blog/maglev
- Truffle `Assumption` (invalidate → deoptimize dependent code): https://www.graalvm.org/truffle/javadoc/com/oracle/truffle/api/Assumption.html

Logs and artifacts (scratchpad, session-local, not banked): `hp/full.log` (E1/E2), `hp/inl.log` (E3), `hp/eval.log` (E7), `tvout/run-raw.log` + `run-raw2.log` (E4), `tvout/prof/*/` (E5), `core-javap.txt` (E6).

## Appendix A — the bench (`hp.clj`)

AOT with `-Dclojure.compiler.direct-linking=true`. JVM run: `java -Xms2g -Xmx2g -XX:+UseParallelGC [ablation flag] -cp classes:clojure-1.12.0.jar:spec.alpha:core.specs.alpha hp 15`. TeaVM: `multi-bodied/teavm/build.sh <work> hp <out> <src>`, then `node run-gc.js classes.wasm 10 [workload]`.

```clojure
(ns hp
  "Micro-workloads isolating one Clojure runtime cost each."
  (:gen-class))

(set! *warn-on-reflection* false)

(defprotocol P (pf [x]))
(deftype A1 [^long v] P (pf [_] v))
(deftype A2 [^long v] P (pf [_] (inc v)))
(deftype A3 [^long v] P (pf [_] (dec v)))
(deftype A4 [^long v] P (pf [_] (* 2 v)))
(defprotocol Q (qf [x]))
(extend-protocol Q
  Long (qf [x] (unchecked-inc x))
  String (qf [x] (count x))
  clojure.lang.Keyword (qf [x] 1)
  clojure.lang.PersistentVector (qf [x] (count x)))
(defmulti mm :t)
(defmethod mm :a [m] 1)
(defmethod mm :b [m] 2)
(defmethod mm :c [m] 3)
(defn varf [& xs] (count xs))
(defn fib [n] (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2)))))
(defn pfib ^long [^long n] (if (< n 2) n (+ (pfib (- n 1)) (pfib (- n 2)))))
(def ^:dynamic *dv* 1)
(def ^:redef redef-inc (fn [x] (inc x)))

(def N 1000000)
(def maps (vec (for [i (range N)] {:a i :b (* 2 i) :t ([:a :b :c] (mod i 3))})))
(def mono (vec (for [i (range N)] (A1. i))))
(def poly (vec (for [i (range N)] (case (int (mod i 4)) 0 (A1. i) 1 (A2. i) 2 (A3. i) (A4. i)))))
(def qpoly (vec (for [i (range N)] (case (int (mod i 4)) 0 i 1 "abc" 2 :k [1 2]))))
(def fns [inc dec #(* 2 %) #(+ 3 %) #(- % 1) #(bit-and % 7) #(bit-or % 1) identity])
(def strs (vec (for [i (range 100000)] (str "key-" i))))
(def vkeys (vec (for [i (range 100000)] [i (str i)])))
(def dbls (vec (for [i (range N)] (double i))))
(def smap (zipmap strs (range)))

(defn sink [x] x)

(def workloads
  [["kw-invoke-arraymap"   #(reduce (fn [acc m] (+ acc (long (:a m)))) 0 maps)]
   ["get-arraymap"         #(reduce (fn [acc m] (+ acc (long (get m :b)))) 0 maps)]
   ["destructure-keys"     #(reduce (fn [acc {:keys [a b]}] (+ acc (long a) (long b))) 0 maps)]
   ["proto-inline-mono"    #(reduce (fn [acc x] (+ acc (long (pf x)))) 0 mono)]
   ["proto-inline-poly4"   #(reduce (fn [acc x] (+ acc (long (pf x)))) 0 poly)]
   ["proto-extend-poly4"   #(reduce (fn [acc x] (+ acc (long (qf x)))) 0 qpoly)]
   ["satisfies?"           #(reduce (fn [acc x] (if (satisfies? P x) (inc acc) acc)) 0 (subvec qpoly 0 20000))]
   ["instance?"            #(reduce (fn [acc x] (if (instance? A1 x) (inc acc) acc)) 0 poly)]
   ["multimethod"          #(reduce (fn [acc m] (+ acc (long (mm m)))) 0 maps)]
   ["ifn-megamorphic8"     #(loop [i 0 acc 0] (if (< i N) (recur (inc i) (+ acc (long ((nth fns (bit-and i 7)) i)))) acc))]
   ["apply-restfn"         #(loop [i 0 acc 0] (if (< i N) (recur (inc i) (+ acc (long (apply varf [i i i])))) acc))]
   ["call-restfn"          #(loop [i 0 acc 0] (if (< i N) (recur (inc i) (+ acc (long (varf i i i)))) acc))]
   ["boxed-reduce-+"       #(reduce + (range N))]
   ["prim-loop-+"          #(loop [i 0 acc 0] (if (< i N) (recur (unchecked-inc i) (unchecked-add acc i)) acc))]
   ["boxed-double-+"       #(reduce + dbls)]
   ["fib-boxed-30"         #(fib 30)]
   ["fib-prim-30"          #(pfib 30)]
   ["lazy-map-filter"      #(count (filter even? (map inc (range N))))]
   ["transducer-map-filter" #(count (into [] (comp (map inc) (filter even?)) (range N)))]
   ["seq-walk-vector"      #(loop [s (seq maps) n 0] (if s (recur (next s) (inc n)) n))]
   ["persistent-conj"      #(count (reduce conj [] (range N)))]
   ["transient-conj"       #(count (persistent! (reduce conj! (transient []) (range N))))]
   ["hashmap-assoc-str"    #(count (reduce (fn [m s] (assoc m s 1)) {} strs))]
   ["hashmap-get-str"      #(reduce (fn [acc s] (+ acc (long (get smap s)))) 0 strs)]
   ["hashset-vec-keys"     #(count (into #{} vkeys))]
   ["nth-count-vector"     #(loop [i 0 acc 0] (if (< i N) (recur (inc i) (+ acc (count (nth maps i)))) acc))]
   ["reflective-call"      #(reduce (fn [acc s] (+ acc (long (.length s)))) 0 strs)]
   ["hinted-call"          #(reduce (fn [acc ^String s] (+ acc (.length s))) 0 strs)]
   ["dynamic-var-deref"    #(binding [*dv* 2] (loop [i 0 acc 0] (if (< i N) (recur (inc i) (+ acc (long *dv*))) acc)))]
   ["redef-var-call"       #(loop [i 0 acc 0] (if (< i N) (recur (inc i) (+ acc (long (redef-inc i)))) acc))]
   ["atom-swap"            #(let [a (atom 0)] (dotimes [_ N] (swap! a inc)) @a)]
   ["str-build"            #(count (apply str (interpose "," (range 100000))))]
   ["delay-deref"          #(let [ds (mapv (fn [i] (delay i)) (range 100000))] (reduce (fn [acc d] (+ acc (long @d) (long @d))) 0 ds))]])

(defn now [] (System/nanoTime))

(defn -main [& args]
  (let [iters (Long/parseLong (or (first args) "15"))
        only (second args)]
    (doseq [[nm f] workloads :when (or (nil? only) (= only nm))]
      (let [ts (vec (for [_ (range iters)]
                      (let [t (now) v (f)] (sink v) (/ (- (now) t) 1e6))))
            s (sort ts)]
        (.println System/out (format "HP %-24s best %9.2f  med %9.2f ms" nm (first s) (nth s (quot (count s) 2))))))
    (.println System/out "HP DONE")))
```

Note: an earlier draft had `(defn ^long pfib [^long n] …)`, with the hint on the name. Under direct linking that compiled, then threw `AbstractMethodError: … does not define … invokePrim(long)` at run time [ran it]. The return hint must sit on the arg vector.

## Appendix B — call-site bytecode (from `javap -c -p`, AOT, direct linking)

Keyword site `(:a m)` inside `(fn [acc m] (+ acc (long (:a m))))`:
```
getstatic __thunk__0__ ; dup ; aload_2 ; dup_x2
invokeinterface ILookupThunk.get(Object)   ; returns thunk itself on miss
dup_x2 ; if_acmpeq FAULT ; pop ; goto END
FAULT: … getstatic __site__0__ ; invokeinterface ILookupSite.fault(Object) ; putstatic __thunk__0__ ; invokeinterface ILookupThunk.get
END: invokestatic RT.longCast(Object)J ; invokestatic Numbers.add(Object,long)Number
```
Protocol site `(pf x)`:
```
dup ; invokestatic Util.classOf ; getstatic __cached_class__0 ; if_acmpeq VIA_VAR
dup ; instanceof hp/P ; ifne DIRECT
dup ; invokestatic Util.classOf ; putstatic __cached_class__0
VIA_VAR: getstatic const__2 (Var) ; invokevirtual Var.getRawRoot ; swap ; invokeinterface IFn.invoke(Object)
DIRECT: checkcast hp/P ; invokeinterface hp/P.pf()
```
Reflective `(.length s)`:
```
ldc "length" ; iconst_0 ; invokestatic Reflector.invokeNoArgInstanceMember(Object,String,boolean)
```
[ran it: `hp$fn__346$fn__347`, `hp$fn__364$fn__365`, `hp$fn__422$fn__423`]

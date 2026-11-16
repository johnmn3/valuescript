# 07 — Measured headroom on the Stage-1 module

Researcher 07, 2026-11-10, measured 3:26–4:05 PM ET on this box (4 cores, 15 GB; load average 1.0–3.0 during timings, recorded per run). Raw numbers: [`07-measure-raw.txt`](07-measure-raw.txt).

## Summary

The Stage-1 module's biggest measured gap to the JVM is **garbage collection, not dispatch**. In three of the eight workloads, between 42% and 72% of CPU time is the V8 garbage collector [ran it: §2]. For `reduce + map + range`, a trace shows *why*: each young-generation collection keeps about 4.4 MB alive and promotes it. The whole 1e6-element lazy seq is being retained. The same code runs in a 16 MB heap on the JVM. Clojure's bytecode clears its locals (`aconst_null; astore`) before tail calls; TeaVM's output does not keep those stores, so the seq head stays in a wasm local [ran it + read in source/WAT: §5.1]. Making V8's young generation big enough to hold the leak (`--max-semi-space-size=128`) cuts three workloads by 1.2–2.8x [ran it: §4.3]. That is the only knob in this study that beats the noise floor. Nothing in binaryen moved any workload beyond noise: -O3, -tnh, and closed-world all fall in that bucket, and closed-world *breaks the module* because of how TeaVM exports to JS [ran it: §4.1]. No V8 inlining or tiering flag did either [ran it: §4.2]. V8 12.4 already inlines call_ref sites speculatively by default. It traces 16,807 monomorphic sites against 194 polymorphic ones [ran it: §4.2]. Dispatch is still visible in the shape of the module, though: 76% of its functions are `@caller` vtable thunks, every static call does an indirect class-init `call_ref`, and interface `instanceof` is a call to a range-check function [read in WAT/source: §3]. The classlib also has hot spots that are not compiler problems: `ConcurrentHashMap.getEntry` plus JS `WeakRef` round-trips take 34% of the hash-map workload, `Long.valueOf` has no cache, and `Arrays.sort` takes 32% of sort [ran it: §2]. TeaVM's precise analysis ran out of memory (OOM) on the bench program at 7 GB after about 139 s. The heap is dominated by `int[]` pending-type sets (2.4 GB at 78 s) and a `Transition` count that doubled in 26 s [ran it: §6]. Start-up has a single 309,300-line function, `teavm@initializer`; with `--no-liftoff`, the module did not reach `main` within 170 s [ran it: §7].

## 1. Setup and method

| Item | Value | Provenance |
|---|---|---|
| Program | `bench2` = Stage-1 `bench.clj` workloads, but args choose reps and workloads (`/home/user/w/m07/src/bench2.clj`) | [ran it] |
| Build | `multi-bodied/teavm/build.sh /home/user/w/m07/work bench2 /home/user/w/m07/out-adv …`, OPT=2 (ADVANCED), fast analysis, names kept; 37.6 s wall | [ran it] |
| Module | `classes.wasm` 11,838,281 B (Stage-1 `bench`: 11,828,677 B) | [ran it] |
| Runtime | Node v22.23.4, V8 12.4.254.21-node.57 | [ran it] |
| binaryen | wasm-opt version 132 (npm `binaryen` under `/home/user/w/teavm-spike/wasm-linking/node_modules`) | [ran it] |
| Timing | Each config runs 3 Node processes × 5 in-process reps per workload; each cell is the **best of 15** | [ran it] |
| Profiling | `node --cpu-prof --cpu-prof-interval 100`, one workload per process with 10 reps. Self samples are counted in the window from the first to the last sample with a `bench2$fn__*` frame on the stack, plus GC/(program) samples inside that window (`/home/user/w/m07/tools/agg.py`) | [ran it] |

**Noise floor.** I ran the O2 baseline three times at different points (`o2`, `o2-repeat`, `o2-r2`; 9 processes in all). The best-of-15 per group moved by: reduce 168.5–202.1 (20%), sort 67.1–82.6 (23%), fib 13.2–17.0 (29%), lazy-filter 28.7–42.0 (46%), atom-swap 1.6–2.3 (44%) [ran it]. **A change under about 25% on one config run (45% for lazy-filter and atom-swap) is not distinguishable from noise here.** The load average was 1.1–3.0. A background wasm-opt (1 core) shared the box during the first half of the matrix [ran it: load recorded per row in raw §B].

The O2 baseline used below is the best across the three replicate groups: reduce 168.5, vector 139.8, hash-map 273.6, fib 13.2, str 59.3, sort 67.1, lazy 28.7, atom 1.6 ms [ran it]. This agrees with the Stage-1 table's TeaVM+wasm-opt column (192.7 / 131.5 / 246.2 / 16.4 / 65.5 / 69.6 / 27.2 / 1.8) within that noise [ran it vs. cited in brief].

## 2. Where the time goes (CPU profiles)

### 2.1 Raw module (no wasm-opt): self time by category

The raw module gives the cleanest attribution, because wasm-opt inlines callee bodies into the `@caller` thunks (§2.2). Columns are % of samples in the workload window.

| Category | reduce-map-range | vector-conj | hash-map-assoc | fib-25 | str-join | sort | lazy-filter | atom-swap |
|---|---|---|---|---|---|---|---|---|
| **GC (allocation pressure)** | **70.2** | **42.6** | 11.9 | 7.4 | **63.8** | 18.6 | 22.7 | 8.8 |
| Clojure runtime classes (`clojure.lang.*`) | 8.3 | 50.5 | 30.4 | 32.8 | 7.7 | 28.0 | 23.6 | 33.3 |
| clojure.core fn classes | 10.3 | 0.0 | 4.5 | — | 7.4 | 4.8 | 37.6 | 2.0 |
| Numeric type dispatch (`Numbers.ops`) | 2.7 | — | — | 16.4 | — | 5.9 | — | — |
| Boxing (`Long.valueOf` etc.) | 5.3 | 0.5 | 0.0 | 15.6 | 0.3 | 2.5 | 2.2 | 25.7 |
| `@caller` vtable thunks | 2.1 | 2.6 | 0.4 | 3.3 | 6.3 | 4.5 | 5.6 | 5.6 |
| Casts / `instanceof` (`@isSupertypes`) | 0.5 | — | — | — | 0.1 | 0.2 | 5.1 | — |
| Class-init checks | 0.4 | — | 0.3 | 0.5 | 0.1 | 0.2 | 0.4 | — |
| TeaVM classlib/runtime (`java.*`, `teavm@*`) | 0.3 | 0.3 | 19.7 | 1.8 | 0.2 | 34.0 | 1.7 | 12.9 |
| String ops (classlib) | — | — | 6.2 | — | 12.7 | — | — | — |
| JS boundary (WeakRef deref/create, wasm-to-js) | — | — | 15.2 | — | — | — | — | — |
| Array alloc/clone helpers | 0.0 | 3.5 | 11.3 | — | 1.3 | 1.1 | 0.1 | — |
| Bench code | — | — | 0.1 | 22.1 | 0.0 | 0.1 | 1.0 | 11.6 |

[ran it: raw §D, `prof/raw-all/*/agg.txt`]. A dash means under 0.05% or no samples. Sample counts per window run from 249 (atom-swap) to 21,573 (hash-map). The atom-swap row has too few samples to read much into.

### 2.2 Top self functions (raw module unless noted)

| Workload | Top self functions (% of window) | Provenance |
|---|---|---|
| reduce-map-range | GC 70.2 · `core$map$fn__5954::invoke` 7.5 · `ArrayChunk::reduce` 5.4 · `Numbers::ops` 2.7 · `Long::valueOf` 2.6 · `Numbers::num` 2.2 | [ran it] |
| vector-conj | GC 42.6 · `PersistentVector::cons` 41.3 · `LongRange::reduce` 6.5 · `Array<Object>::clone` 3.2 | [ran it] |
| hash-map-assoc | `ConcurrentHashMap::getEntry_0` 18.9 · `PersistentHashMap$ArrayNode::assoc_0` 13.7 · GC 11.9 · JS `deref` 11.5 · `Array<Object>::clone` 10.6 · `BitmapIndexedNode::assoc_0` 9.9 · JS `createWeakRef` 2.1 | [ran it] |
| fib-25 | `bench2$fib::invokeStatic` 24.5 · `Numbers::minus` 15.3 · `Numbers::ops` 14.2 · `Long::valueOf` 13.4 · GC 7.8 · `Numbers::add_1` 6.8 | [ran it, trial profile] |
| str-join | GC 63.8 · `AbstractStringBuilder::insert_8` 6.6 · `insert_1` 3.7 · `core$str$fn__5550::invoke` 2.5 | [ran it] |
| sort | `java.util.Arrays::sort` 32.4 · GC 18.6 · `Numbers::compare` 14.9 · `Numbers::ops` 5.9 · `AFunction::compare` 2.6 | [ran it] |
| lazy-filter | `core$filter$fn__5981::invoke` 29.4 · GC 22.7 · `ChunkedCons::next` 8.3 · `RT::count` 6.7 · `ArrayChunk::dropFirst` 5.7 · `filter$fn::invoke@caller` 5.3 · `Counted@isSupertypes` 5.1 | [ran it] |
| atom-swap (O2) | `Long::valueOf` 30.6 · `bench2$fn__27::invoke@caller` 21.2 · `ARef::notifyWatches` 12.2 · `swap_BANG_::invokeStatic` 6.9 | [ran it] |

**How to read the O2 profile.** After `wasm-opt -O2`, a `@caller` thunk absorbs the callee's body. For example, `filter$fn__5981::invoke@caller` is 40.9% under O2 but 5.3% raw, where the body is reported separately [ran it: raw §D, o2 vs raw-all]. So under O2, "`@caller` 46%" for lazy-filter is the filter body plus the thunk. It is not 46% dispatch overhead [inference from the two profiles]. The thunk itself costs 2–6% self time in the raw module [ran it].

### 2.3 What the profiles say about the "remaining gap is dispatch" hypothesis

The brief attributed the remaining gap, without measuring it, mostly to dynamic dispatch. The profiles do not support that as the *largest* term:
- Pure dispatch machinery is **≤ 11%** of any workload's self time in the raw module: thunks + `isSupertypes` + init checks. Lazy-filter is highest: 5.6 + 5.1 + 0.4 [ran it].
- GC is **42–72%** in reduce, vector-conj and str-join [ran it].
- In hash-map and sort, classlib code (CHM, WeakRef, `Arrays.sort`) is 34–50% [ran it].
- In fib and atom-swap, generic numerics (`Numbers.ops` dispatch + boxing) are 26–32% [ran it].

The profiles cannot see dispatch's *indirect* cost: optimizations V8 could not do because it could not see through a call. That part is measured only indirectly, by the inlining experiments in §4.2 [inference].

## 3. Static census of the module

### 3.1 Instruction mix (binaryen `--metrics`, Stage-1 artifact `tvm1/out/bench-adv`)

| Metric | raw `classes.wasm` | after `-O2` |
|---|---|---|
| Functions | 85,396 | 18,410 |
| `call` | 154,096 | 83,739 |
| `call_ref` | 17,779 | 19,039 |
| `call_indirect` / tables | 0 / 0 | 0 / 0 |
| `ref.cast` | 81,113 | 19,920 |
| `ref.test` | 553 | 541 |
| `br_on_cast` (BrOn) | 179 | 163 |
| `struct.new` (incl. global inits) | 39,673 | 39,081 |
| `ref.func` | 89,718 | 89,575 |
| `global.get` | 204,799 | 205,714 |
| Globals | 31,477 | 31,121 |
| Code section | 5.10 MB | 2.93 MB |
| Name section | 5.47 MB | stripped |

[ran it: raw §C]

### 3.2 What the dispatch shapes are (raw bench2 WAT)

| Shape | Count | What it is | Provenance |
|---|---|---|---|
| `@caller` thunk functions | **64,976 of 85,492 functions (76%)** | One per vtable slot whose implementor's class or signature differs from the slot's: cast the receiver (`ref.cast`), then direct-call the implementation | [ran it: census]; [read in source: `core/org/teavm/backend/wasm/generate/classes/WasmGCClassGenerator.java:1077-1112`] |
| `call_ref` for class-init checks | 7,879 sites | `global.get $C@initializer; call_ref 0` at the start of static methods. The global is later swapped to `teavm@dummyInitializer`, so every static call pays an indirect call | [ran it: census]; [read in source: `WasmGCClassGenerator.java:531-538,622-625`; `generate/methods/WasmGCMethodGenerator.java:626-632`] |
| `call_ref` for virtual/interface calls | 9,887 sites | `struct.get $vt; ref.cast (ref $VT<…>); struct.get $slot; call_ref`. Interfaces are merged into a common implementor's vtable (`interfaceMergedIntoClass`), so an interface call costs the same as a virtual call plus one vtable cast | [ran it]; [read in source: `generate/vtable/WasmGCVirtualTableBuilder.java:118-170`] |
| Interface `instanceof` | 356 call sites, 3,310 `@isSupertypes` functions | A call to a function that compares the class tag against the class's tag ranges, e.g. `clojure.lang.IReduce@isSupertypes` | [ran it]; [read in WAT: `classes.wat` func `$clojure.lang.IReduce@isSupertypes`] |
| Other `ref.cast` | 6,336 | Checkcasts and field narrowing | [ran it] |
| `Long.valueOf` call sites | 262 (Integer 2,866; Double 43) | TeaVM's `Long.valueOf` is `new TLong(value)`, with no small-value cache | [ran it]; [read in source: `classlib/org/teavm/classlib/java/lang/TLong.java:39-41`] |

### 3.3 Types

11,553 types in all: 2,752 in 154 rec groups (largest 1,352, 253, 186, 183) and 8,801 singletons. 3,392 subtype declarations, **none `final`**. 3,382 structs, 19 arrays, 8,215 function types, 180 `VT<…>` vtable types [ran it: raw §C].

Object layout: every object carries `$vt` and `$monitor (eqref)` fields. A Java array is a wrapper struct `{vt, monitor, @data}` pointing at a separate wasm `array` [read in WAT: types `$java.lang.Object`, `$Array<java.lang.Object>`]. So every Java array is **two** heap objects, and every object pays a monitor slot [inference from the type definitions].

### 3.4 One function, end to end

`bench2$fib::invokeStatic` [read in WAT, raw module, func 5670] does the following:
- an init-check `call_ref`;
- `Numbers::lt_2(Object,long)`;
- a self-call through `Var.root`, then vtable `ref.cast` and `call_ref` to `fib::invoke@caller`, which does `ref.cast` and calls `fib::invoke`, which calls `invokeStatic`;
- boxed `Numbers::minus_2` / `add_1` returning `Long` objects.

The Var hop on self-recursion comes from Clojure itself; direct linking does not cover a fn's reference to itself [inference]. Each recursive step costs three calls and two casts on top of the arithmetic.

## 4. Headroom experiments

All cells are in ms, best of 15 (3 processes × 5 reps). The ratio is against the O2 baseline in §1 (best of 9 processes). **Bold = outside the noise floor.**

### 4.1 binaryen

| Config | reduce | vector | hash-map | fib | str | sort | lazy | atom | wasm-opt wall / size |
|---|---|---|---|---|---|---|---|---|---|
| raw (no wasm-opt) | 175.9 | 160.4 | 254.7 | 15.4 | 67.3 | 72.3 | 54.4 | 3.6 | — / 11.8 MB |
| O2 (baseline) | 168.5 | 139.8 | 273.6 | 13.2 | 59.3 | 67.1 | 28.7 | 1.6 | 44.5 s / 6.1 MB with names |
| O3 | 179.7 | 154.8 | 262.6 | 13.7 | 58.0 | 82.7 | 37.7 | 1.7 | 57.0 s / 6.3 MB |
| O3 -tnh (traps-never-happen; measurement only) | 188.1 | 165.8 | 264.3 | 15.1 | 67.2 | 72.3 | 28.5 | 1.6 | 56 s / 6.2 MB |
| `--closed-world -O3` | **traps at entry** | | | | | | | | 57.4 s |
| `--closed-world --type-ssa --gufa -O3 --type-merging --type-refining --remove-unused-types -O3` | **traps at entry** | | | | | | | | 473.6 s |

[ran it: raw §A, §B]

Findings:
- **O3 and -tnh buy nothing measurable over O2 on any workload** [ran it]. Raw vs O2 differs only on lazy-filter (54.4 vs 28.7) and atom-swap (3.6 vs 1.6), and both of those are at the edge of the noise floor [ran it].
- **Closed-world optimization is not available today.** With `--closed-world`, binaryen reduces `bench2::main_$caller$exported$0` to a lone `unreachable` [ran it: read in `cw.wat`]. That function is reached from JS through a JSO-created function wrapper (`(export "main" (global $teavm.js.export.function@main))`). JS also builds the `String[]` arguments through imported `getProperty`/`unwrapInt` [read in WAT]. Which closed-world assumption fails (a global, a field, or a function reference only JS can produce) is **unknown until the trap is bisected**, running `--closed-world` with the type passes one at a time [inference on the cause; the trap is ran it]. GUFA's cost is measured: 473.6 s, 10.6x the O2 time [ran it].
- **Feature flags matter.** binaryen 132 run with `--all-features` writes a module Node 22 rejects: `stringview_wtf16` after -O2, and import kind `0x7e` on a plain round-trip [ran it]. Every run here used an explicit feature list. The Stage-1 `opt.wasm` built with `--all-features` does compile [ran it]. Why it differs is unknown.

### 4.2 V8 compilation flags (on O2)

| Config | reduce | vector | hash-map | fib | str | sort | lazy | atom |
|---|---|---|---|---|---|---|---|---|
| O2 baseline | 168.5 | 139.8 | 273.6 | 13.2 | 59.3 | 67.1 | 28.7 | 1.6 |
| `--experimental-wasm-inlining` | 225.8 | 157.6 | 294.1 | 14.1 | 56.8 | 77.9 | 43.4 | 2.4 |
| + budget 50000, max-size 2000, factor 10 | 195.7 | 159.2 | 292.6 | 15.9 | 60.3 | 62.3 | 36.6 | 1.5 |
| `--wasm-tiering-budget=100000` (tier up sooner) | 204.6 | 155.4 | 323.4 | 18.6 | 76.1 | 72.2 | 40.1 | 1.8 |
| `--turboshaft-wasm` | 182.4 | 155.9 | 280.5 | 18.6 | 60.1 | 63.8 | 33.3 | 2.0 |
| `--experimental-wasm-assume-ref-cast-succeeds` (unsafe; measurement only) | 200.7 | 131.2 | 281.9 | 13.4 | 58.6 | 62.7 | 27.6 | 1.5 |
| `--experimental-wasm-skip-null-checks` (unsafe; measurement only) | 203.4 | 173.0 | 299.3 | 17.0 | 67.2 | 85.5 | 30.6 | 1.9 |
| raw module + `--experimental-wasm-inlining` | 236.6 | 171.0 | 291.7 | 17.8 | 63.0 | 75.9 | 55.1 | 2.8 |
| `--no-liftoff` | **did not reach `main` in 170 s** (two attempts) | | | | | | | |

[ran it: raw §B]

Findings:
- **Wasm-into-wasm inlining is already on by default in this Node.** `--trace-wasm-inlining` prints inlining decisions with or without `--experimental-wasm-inlining` [ran it]. On fib + lazy-filter, V8 classed **16,807 call_ref sites monomorphic and 194 polymorphic** [ran it: raw §G]. So V8 is already speculatively inlining the vtable `call_ref`s from feedback. The flag and larger budgets changed nothing beyond noise [ran it].
- **Skipping casts entirely buys nothing measurable.** `assume-ref-cast-succeeds` removes every `ref.cast` check, and the result sits inside noise on all eight workloads [ran it]. Neither do null checks [ran it]. The 81k casts are a *code-size and compile-time* cost, not a measured steady-state CPU cost [inference from these two rows].
- **Tiering earlier hurts, or is neutral** [ran it]. Turboshaft for wasm is neutral [ran it].
- **This V8 has no wasm deopts.** V8 shipped deoptimization support and speculative `call_indirect` inlining for WebAssembly in Chrome M137, and reported 1.59x on Dart microbenchmarks and 1–8% on larger apps [cited: v8.dev/blog/wasm-speculative-optimizations]. Node 22's V8 12.4 predates that [inference from version numbers; V8 12.4 corresponds to Chrome 124 (inference)]. A newer Node may give some of it for free; **unknown until the bench is run on a Node with V8 ≥ 13.7**.

### 4.3 GC sizing: the one knob that moves

| Config | reduce | vector | hash-map | fib | str | sort | lazy | atom |
|---|---|---|---|---|---|---|---|---|
| O2 baseline | 168.5 | 139.8 | 273.6 | 13.2 | 59.3 | 67.1 | 28.7 | 1.6 |
| `--max-semi-space-size=32` | 188.1 | 155.5 | 257.1 | 15.0 | 62.0 | 70.6 | 45.5 | 2.0 |
| `=64` | 225.2 | 167.0 | 227.7 | 13.4 | **25.5** | 75.7 | 46.7 | 2.2 |
| `=128` (run 1) | **94.0** | 136.6 | **222.8** | 15.6 | **23.1** | 64.3 | 39.6 | 1.7 |
| `=128` (run 2) | **97.3** | 130.9 | **226.1** | 16.2 | **25.7** | 84.0 | 41.7 | 1.8 |
| `=256` | **100.7** | 112.6 | **222.0** | 16.1 | **27.0** | 75.4 | 45.2 | 2.0 |
| O3 + `=128` | **84.4** | 130.7 | 238.0 | 16.5 | **24.7** | 86.0 | 40.6 | 1.7 |
| O3 -tnh + `=128` | **90.8** | 130.9 | **194.6** | 13.8 | **22.8** | 84.5 | 41.1 | 1.7 |
| raw + `=128` | 133.5 | 136.7 | **222.5** | 15.1 | **24.3** | 72.3 | 42.5 | 2.1 |

[ran it: raw §B]

With a 128 MB semi-space:
- reduce-map-range: 168.5 → 94.0 (1.8x);
- str-join: 59.3 → 23.1 (2.6x);
- hash-map: 273.6 → 222.8 (1.2x; marginal against the floor).

All other workloads stay within noise [ran it]. Against the Stage-1 JVM column, the remaining ratios move from 5.5x to 3.1x (reduce), 5.1x to 2.0x (str) and 4.1x to 3.3x (hash-map) [arithmetic on ran-it numbers and the brief's JVM column]. On reduce, scavenges per three reps fall from 47 to 21 [ran it].

**This is a measurement, not a recommendation to ship the flag.** It works because the young generation becomes big enough to hold a leak (§5.1) until the leak dies. The fix is to stop the leak.

## 5. Root causes found

### 5.1 Lazy-seq head retention (the GC finding)

1. **Retention is real.** `--trace-gc`, O2, reduce-map-range: each scavenge goes from about 14 MB of young space to about 4.4 MB more heap. Live heap grows 20.7 → 88.4 MB inside one rep, until a mark-compact drops it to 37 MB. Directly after it, lazy-filter scavenges retain nothing (91.6 → 75.9 MB, flat) [ran it: raw §E].
2. **The JVM does not retain.** The same bench2 class files run reduce-map-range in `-Xmx16m`: 103.1 ms with C2, 1,338 ms with `-Xint` [ran it].
3. **The bytecode clears the local; the wasm does not.** `clojure.core$reduce.invokeStatic` contains `aload_1; aconst_null; astore_1` before each call that consumes `coll` [ran it: `javap -c`]. The TeaVM output for the same method reads `local.get $coll` and passes it on with no `ref.null` store, so `$coll` keeps the seq head for the whole call [read in WAT: `classes.wat` func 5671]. TeaVM's SSA conversion treats a null store that is never read as dead [inference].
4. **Why it matters in wasm.** A wasm local holds its reference until it is overwritten or the frame returns, and `reduce`/`coll-reduce`/`seq-reduce` frames are entered once per rep, so they likely never tier up out of Liftoff [inference]. **Unconfirmed:** whether V8's optimized tier would also drop the reference. A per-function eager tier-up probe (`--wasm-eager-tier-up-function=4000`) crashed Node silently [ran it]. The settling test is a TeaVM build that keeps the `ref.null` stores.

**Implication for our compiler** [inference]: Clojure's locals-clearing contract (clearing values the source still names, so lazy seqs can be consumed in bounded memory) must survive into the target. Keeping the clearing stores costs a few bytes per call site. That is a much smaller change than any GC tuning. It also matters beyond speed: the same leak will turn a streaming program into an out-of-memory crash.

### 5.2 Allocation inflation

- Every object carries a `$monitor eqref` field [read in WAT types].
- Every Java array is two objects (wrapper struct + wasm array) [read in WAT types].
- `Long.valueOf` always allocates [read in source: `TLong.java:39-41`]; it is 13–31% self time in fib and atom-swap [ran it].
- vector-conj spends 41% in `PersistentVector::cons` and 43% in GC. Each `cons` allocates a new tail array (two objects) and a vector [read in WAT, func 342; ran it].

How much each item costs on its own is **unknown until a build drops the monitor field / single-object arrays** — both are TeaVM-backend changes.

### 5.3 Classlib and host-boundary hot spots (not compiler work)

| Hot spot | Measured share | Cause | Provenance |
|---|---|---|---|
| `ConcurrentHashMap::getEntry_0` | 18.9% of hash-map (keyword interning) | TeaVM CHM indexes with `hash & (len-1)`, with no hash spreading [read in source: `classlib/.../TConcurrentHashMap.java:540-547`]. Why it is this hot is **unknown until chain lengths are measured** | [ran it] |
| JS `WeakRef` (`deref`, `createWeakRef`, wasm-to-js) | 15.2% of hash-map | `Keyword` table holds `WeakReference`; TeaVM implements it with a JS `WeakRef` through an import [read in source: `core/.../generators/WeakReferenceGenerator.java:118-129`; `wasm-gc-runtime.js:311-325`] | [ran it] |
| `java.util.Arrays::sort` | 32.4% of sort | TeaVM's sort, calling `AFunction.compare` → `Numbers.compare` (14.9%) | [ran it] |
| `ARef::notifyWatches` | 12.2% of atom-swap (O2, 288 samples) | small sample | [ran it] |

### 5.4 Generic numerics

In fib, `Numbers.ops` (type dispatch on boxed operands) takes 14–16% and boxing 13–16% [ran it]. The JVM's C2 removes these with inlining plus escape analysis [inference].

This is exactly where a type-feedback tier (unboxed long paths, guarded on observed `Long` operands) would pay. **How much is unknown until it is prototyped.** No experiment here isolates it: neither V8 flag removed it [ran it].

## 6. TeaVM precise analysis: what grows

Run: `fast=false`, SIMPLE, `bench2`, `-Xmx7g`, ParallelGC (`/home/user/w/m07/precise.sh`).

**Result: `OutOfMemoryError: Java heap space` at about 139 s.** The last full GCs ran at 5,576 MB → 5,575 MB of 6,372 MB committed [ran it: raw §F]. The stack sat in `DependencyAnalyzer.processNodeToNodeTransitionQueue` (`DependencyAnalyzer.java:701`) [ran it: thread dump in `precise/build.log`].

| Class | t≈52 s | t≈78 s | Growth |
|---|---|---|---|
| `int[]` | 156,510 / 1.46 GB | 304,388 / 2.38 GB | +94% count |
| `org.teavm.dependency.Transition` | 1,318,003 | 2,798,797 | +112% |
| `Object[]` | 89.5 MB | 123.0 MB | |
| `org.teavm.dependency.DependencyNode` | 218,084 | 218,687 | flat |
| `org.teavm.model.Variable` | 674,298 | 674,298 | flat |

[ran it: `precise/histo-manual-{1,2}.txt`]

Reading:
- **The graph is built** (nodes and variables are flat). **What explodes is propagation:** edges (`Transition`) and in-flight type sets [ran it].
- The `int[]` average is about 7.8 KB, roughly 2,000 ints. The only `int[]`-backed per-edge structure on that path is `Transition.pendingTypes`, an hppc `IntHashSet` filled at `DependencyAnalyzer.java:331-366` and drained at `:690-698` [read in source]. So the backlog is pending type sets carrying on the order of 1,000+ types each [inference].
- That fits Clojure's typing: every fn parameter is `Object` and every call goes through `IFn`, so every node's type set tends toward "every instantiated class" [inference].
- Dense sets also appear past three types: `TypeSet` switches to a `BitSet` of `2 × |all types|` bits (`TypeSet.java:30,55-62`) [read in source].

The exact allocation site of the `int[]` is **unknown until a JFR allocation profile** is taken; it would be one more bounded run.

## 7. Start-up observations

- Module compile is lazy: `WebAssembly.compile` of O2 takes 0.08–0.10 s under every tier flag [ran it]. The `load` phase (compile + instantiate + runtime glue) is 249–396 ms across all runs [ran it: raw §B2].
- The largest function in O2 is **`teavm@initializer`, at 309,300 WAT lines**. Next are `clojure.core__init::<clinit>` (84,490), `clojure.spec.alpha__init::<clinit>` (18,189) and `ClassWriter::toByteArray` (8,833). The median function is 14 lines, p99 387 [ran it].
- With `--no-liftoff`, the run printed nothing within 170 s, twice [ran it]. The likely cause is TurboFan on those giant initializer bodies [inference; unconfirmed per function].
- **Implication** [inference]: this artifact cannot be pre-compiled eagerly to optimized code as-is. Vtable and class-metadata setup belongs in constant global initializers or a data segment, not in one giant function. This bears directly on the operator's "pre-compile / pre-cache" start-up requirement.

## 8. Recommendations, ranked by measured or cited evidence

1. **Preserve Clojure's locals clearing through TeaVM** (emit `ref.null`/`local.set`, or mark the clearing stores as having an effect). Basis: §5.1. Up to 1.8–2.6x on the GC-bound workloads; the upper bound is taken from the semi-space experiment, which removes the same GC cost by another route [ran it]. It also restores bounded-memory streaming [inference]. This is the cheapest high-value change found.
2. **Do not count on binaryen or V8 flags for headroom on this module.** O3, -tnh, inlining budgets, turboshaft and tiering budgets are all within noise; closed-world is broken [ran it]. Fixing closed-world (§4.1) is a prerequisite for whole-program type optimizations, but its payoff is **unknown until it runs**.
3. **The "turbofan-style" work should target generic numerics and allocation before dispatch.** Measured shares: `Numbers.ops` + boxing 26–32% (fib, atom); allocation/GC 42–72% even before the leak fix (reduce, vector, str). Dispatch thunks + `instanceof` + init checks are ≤ 11% [ran it]. V8 already inlines 99% of the observed call_ref sites as monomorphic [ran it].
4. **Classlib fixes, separate from the compiler:**
   - a `Long` small-value cache;
   - a JS-free keyword/symbol intern table (no `WeakRef` boundary; the eve-backed intern table is a design option for the team [inference]);
   - CHM hash spreading or a dedicated intern map;
   - a sort that does not go through boxed `Numbers.compare`.

   Basis: §5.3 shares [ran it].
5. **Shrink the shape of the module:**
   - fold `@caller` thunks (76% of functions);
   - drop per-static-call `call_ref` init checks for classes initialized at build time;
   - mark leaf types `final`;
   - collapse the array wrapper and monitor field.

   Basis: §3 counts [ran it]. These mainly buy code size and compile time; the steady-state CPU gain is **unknown until measured**, because the cast-removal flag showed none [ran it].
6. **Move class/vtable initialization out of a single function** so optimized pre-compilation is possible. Basis: §7 [ran it].
7. **Re-run this bench on a Node with V8 ≥ 13.7** (wasm deopts) before building our own speculative tier. Basis: the M137 shipping note [cited].
8. **Precise analysis needs a different abstraction for Clojure**, not more heap: §6 shows type-set propagation through `Object`/`IFn` edges blowing up [ran it + inference]. A Clojure-aware pre-pass (known fn classes per Var under direct linking) could cut the edges; its size is **unknown until prototyped**.

## 9. Open questions for the operator

- Can the bench and the runtime use a newer Node (V8 ≥ 13.7, wasm deopts)? Node 22 is the only version measured, and the operator's statement "Node is fine" does not name a version.

## Sources

- Raw data: `docs/clojure-runtime/multi-bodied/teavm-compiler/research/07-measure-raw.txt`. Work dir `/home/user/w/m07/`:
  - `src/bench2.clj`
  - `opt.sh`, `timeit.sh`, `summ.py`, `prof.sh`, `tools/agg.py`, `precise.sh`
  - `times.txt`, `prof/{raw-all,o2}/*/agg.txt`, `precise/`, `classes.wat`, `o2.wat`, `cw.wat`
- TeaVM 0.14.1 sources, under `/home/user/w/teavm-spike/smoke/srcjar/`:
  - `core/org/teavm/backend/wasm/generate/classes/WasmGCClassGenerator.java` (531-538, 622-625, 1077-1112)
  - `core/org/teavm/backend/wasm/generate/methods/WasmGCMethodGenerator.java` (626-632)
  - `core/org/teavm/backend/wasm/generate/vtable/WasmGCVirtualTableBuilder.java` (118-170)
  - `core/org/teavm/backend/wasm/generators/WeakReferenceGenerator.java` (118-129)
  - `core/org/teavm/dependency/{DependencyAnalyzer.java (331-366, 690-701), TypeSet.java (30-62), Transition.java (27)}`
  - `classlib/org/teavm/classlib/java/lang/TLong.java` (39-41)
  - `classlib/org/teavm/classlib/java/util/concurrent/TConcurrentHashMap.java` (540-547)
- TeaVM JS runtime: `/home/user/w/m07/out-adv/wasm-gc-runtime.js` (311-325)
- Clojure 1.12.0 `clojure/core$reduce.class` (`javap -c`)
- V8 blog, "Speculative Optimizations for WebAssembly using Deopts and Inlining": https://v8.dev/blog/wasm-speculative-optimizations
- Mozilla bug 1910194 (speculative call_ref inlining in SpiderMonkey; background only): https://bugzilla.mozilla.org/show_bug.cgi?id=1910194

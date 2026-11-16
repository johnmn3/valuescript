# 03 — The wasm target in November 2026: features, engines, and what the engine already optimizes for us

Research report, teavm-compiler team. Written 2026-11-10, probes run 09:58–10:06 ET on this box
(load average 0.55–3.11 during timings, noted per measurement). Provenance tags: **[ran it]**,
**[read in source: path:line]**, **[cited: URL]**, **[inference]**.

## Summary

Our target in November 2026 is "Wasm 3.0 plus a few staged proposals". GC, typed function
references, tail calls, exception handling with `exnref`, memory64, multi-memory, branch hinting,
relaxed SIMD and JS string builtins are all finished proposals [cited: WebAssembly/proposals
finished-proposals.md]. GC and exceptions are on by default in V8/Chrome, SpiderMonkey, JSC and,
since Wasmtime 47 (July 2026), in wasmtime [cited: features.json; bytecodealliance.org/articles/wasmtime-gc].
JSPI is standardized (Phase 5) and on by default in Chrome 137 and Node 26. Core stack switching
(WasmFX) and custom descriptors are at Phase 3 and still behind flags. **Shared-everything
threads (shared GC structs, shared functions) is at Phase 1** [cited: WebAssembly/proposals README];
no engine ships it, although Node 22's V8 compiles and runs a shared struct behind
`--experimental-wasm-shared` [ran it]. So for years yet, objects shared across threads must live in
shared linear memory, which is where eve already keeps them. The GC heap stays per thread.

V8 already gives us much of what we would otherwise build. Liftoff collects call-target feedback.
Optimized code speculatively inlines monomorphic and polymorphic `call_ref` (up to 4 targets),
and since Chrome 137 also `call_indirect`, with real deoptimization back to Liftoff. A typed reducer
removes casts that are already proven, and there is GC-aware load elimination. V8 does **not**
inline across instances, inline large functions (the default max size is 500 wire bytes), or do
real escape analysis on wasm structs. The wasm "escape analysis" only deletes allocations that are
stored to and never read [read in source]. Node 22 (V8 12.4), the version on this box, inlines
monomorphic `call_ref` but has **no wasm deopt and no `call_indirect` inlining** [ran it]. Swapping
a function slot after V8 has tiered up leaves the old speculation in place and the call path gets
3.7x slower [ran it].

The division of labour that follows:
- **Our compiler does** whole-program and Clojure-semantic work the engine cannot see:
  devirtualization through class-hierarchy knowledge and Clojure var/protocol knowledge, inlining
  of large bodies, scalar replacement, unboxing, and type specialization.
- **V8 does** register allocation, instruction selection, residual call-site speculation and
  the cast cleanup.
- **Run-time tiering we build ourselves** at region granularity: a hot root plus its callees,
  compiled together into one late-linked module and swapped in at the root's slot. Deopt is our
  own guard that hands frame state to a resumable baseline entry.

## 1. Method

- Local engine: `node --version` → `v22.23.4`, `process.versions.v8` → `12.4.254.21-node.57` [ran it].
- Feature probes: eight small WAT modules, assembled with `wasm-tools 1.241.2` and run under Node 22.
  They live in the scratchpad at `/tmp/claude-0/-home-user/1afe056b-56b2-5888-9bbe-8281a1634c53/scratchpad/probe/`
  (`gc.wat tail.wat exn.wat m64.wat rsimd.wat str.wat shared.wat cont.wat`, plus `inl.wat`,
  `base.wat`/`opt.wat`, `nf.wat`/`f.wat` for the optimizer probes) [ran it].
- Newer Node versions: I downloaded the npm packages `node-linux-x64@24.22.2` (V8 13.6) and `@25.9.0`
  (V8 14.1) and read their headers and flag-name strings statically. Executing those binaries was
  refused by the session's permission classifier, so **nothing about Node 24/25 here was run**. Only
  strings were read [read in source: `include/node/v8-version.h` in each package; `strings` over `bin/node`].
- V8 `main` sources were fetched raw from github.com/v8/v8 on 2026-11-10: `src/flags/flag-definitions.h`,
  `src/compiler/wasm-escape-analysis.cc`, and `src/compiler/turboshaft/wasm-gc-typed-optimization-reducer.h`
  and `wasm-load-elimination-reducer.h` [read in source]. Line numbers below refer to those copies.
- Engine support data comes from the WebAssembly website's `features.json` (raw, fetched 2026-11-10),
  which drives webassembly.org/features [cited].
- Our own Stage-1 output, `/home/user/w/tvm1/out/bench/classes.wasm` (13.0 MB), was disassembled
  with `wasm-tools print` (2,166,959 lines) and its opcodes counted [ran it].

## 2. Feature status, November 2026

### 2.1 Standardization phase

| Feature | Phase | Provenance |
|---|---|---|
| GC (struct/array, subtyping, `final`, casts) | Finished, Wasm 3.0 (WG 2024-07-10) | [cited: finished-proposals.md] |
| Typed function references (`call_ref`, `return_call_ref`) | Finished, Wasm 3.0 (2024-07-10) | [cited: same] |
| Tail calls | Finished, Wasm 3.0 (2024-07-10) | [cited: same] |
| Multi-memory | Finished, Wasm 3.0 (2024-07-10) | [cited: same] |
| Relaxed SIMD | Finished, Wasm 3.0 (2024-07-10) | [cited: same] |
| Branch hinting | Finished, Wasm 3.0 (2024-07-10) | [cited: same] |
| Exception handling (final, `exnref`) | Finished, Wasm 3.0 (2025-07-23) | [cited: same] |
| Memory64 | Finished, Wasm 3.0 (2025-07-23) | [cited: same] |
| JS String Builtins | Finished, Wasm 3.0 (2025-07-23) | [cited: same] |
| JS Promise Integration (JSPI) | Phase 5 | [cited: WebAssembly/proposals README] |
| Stack switching (WasmFX: `cont.new`, `resume`, `suspend`, `switch`, …) | Phase 3 | [cited: same] |
| Custom Descriptors and JS Interop | Phase 3 | [cited: same] |
| Compilation hints (priority, instruction frequency, **call targets**) | Phase 2 | [cited: same] |
| Shared-everything threads | **Phase 1** | [cited: same] |
| JIT Interface (`func.new` from bytes in memory) | **Phase 1** | [cited: same; jit-interface Explainer] |
| Reference-typed strings (stringref) | Phase 1 | [cited: same] |

The README lists shared-everything threads at Phase 1. One third-party aggregator claims Phase 3
[cited: awesome.ecosyste.ms]. I trust the primary repo, fetched today.

### 2.2 Engine support matrix

Versions are from `features.json` [cited] unless tagged otherwise. "flag" means off by default.

| Feature | Chrome (V8) | Node.js | Firefox (SM) | Safari (JSC) | Wasmtime | WAMR |
|---|---|---|---|---|---|---|
| GC | 119 | 22.0 | 120 | 18.2 | 47 (default on, July 2026) | build option `WAMR_BUILD_GC`, off in default builds [cited: search result on WAMR build docs; unverified in source] |
| Typed func refs | 119 | 22.0 | 120 | 18 | 47 | not in features.json; unknown |
| Tail calls | 112 | 20.0 | 121 | 18.2 | 22 (Cranelift) | not in features.json; unknown |
| Exceptions (final/exnref) | 137 | 24.15 | 131 | 18.4 | 47 | not in features.json; unknown |
| Legacy exceptions | 95 | 17.0 | 100 | 15.2 | — | — |
| Memory64 | 133 | 24.0 | 134 | flag (STP 251) | 30 | unknown |
| Multi-memory | 120 | 22.0 | 125 | — | 15 | unknown |
| JSPI | 137 | 26.0 | 153 | 27 | n/a (JS API) | n/a |
| Stack switching | flag | — | — | — | Tier 3, x86_64 Linux only [cited: docs.wasmtime.dev stability] | unknown |
| Custom descriptors | origin trial M141–147 [cited: blink-dev Intent to Experiment] | flag string present in 24/25 [read in binary] | — | — | — | — |
| Shared-everything | flag (`--experimental-wasm-shared`) [ran it on Node 22] | flag | — | — | off by default [cited: wasmtime stability] | — |
| Branch hinting | 137 | flag | Nightly | 16 | flag (Tier 3) | — |
| Compilation hints | flag | flag | — | — | — | — |
| Relaxed SIMD | 114 | 21.0 | 145 | flag | 15 | — |
| JS string builtins | 130 | flag per features.json; **works by default on Node 22.23.4** [ran it] | 134 | 26.2 | n/a | n/a |

Wasmtime 47 runs GC with a Cheney-style semi-space copying collector, "no read or write barriers",
and the team says throughput and latency "won't match" V8 or SpiderMonkey yet [cited:
bytecodealliance.org/articles/wasmtime-gc]. Release notes for 45.0.0 say the copying collector
was added because DRC cannot collect cycles [cited: newreleases.io v45.0.0].

### 2.3 Local probe results (Node 22.23.4 / V8 12.4) [ran it]

| Probe | Default | With flag |
|---|---|---|
| GC: sub/final types, `br_on_cast_fail`, `ref.test`, arrays, `call_ref` | OK (11) | — |
| `return_call` 1e6 deep | OK (42) | — |
| `try_table` / `catch_ref` / `exnref` | OK (5) | — |
| memory64 + multi-memory in one module | OK (10) | — |
| relaxed SIMD `i32x4.relaxed_trunc_f32x4_s` | OK (3) | — |
| `wasm:js-string` `length` builtin (`{builtins:['js-string']}`) | OK (5) | — |
| `shared` struct type | FAIL: "unknown type form: 101, enable with --experimental-wasm-shared" | **OK (3)** with `--experimental-wasm-shared` |
| WasmFX `cont`/`resume`/`suspend` (binary form 0x5d) | FAIL: "unknown type form: 93" | still FAIL with `--experimental-wasm-stack-switching` (12.4's flag is the older JSPI-era design) |
| `WebAssembly.Suspending` / `promising` (current JSPI API) | undefined | undefined even with `--experimental-wasm-jspi` (12.4 has the older API) |

V8 flag-name strings, read statically from the binaries:
- **Node 24/25 only:** `wasm_deopt_data_size`, `wasm_deopts_per_function_limit`,
  `wasm_inlining_call_indirect`, `experimental_wasm_custom_descriptors`, `experimental_wasm_wasmfx`,
  `experimental_wasm_imported_strings_utf8`, `experimental_wasm_fp16`.
- **Node 25 only:** `experimental_wasm_js_interop`.
- **Node 22:** has none of these.

[read in binary: `strings` over each `bin/node`] Whether these flags default to on in 24/25 is
**unknown until `node24 --v8-options` is run**, which this session was not allowed to do. Chrome M137
(V8 13.7) shipped wasm deopt [cited: v8.dev/blog/wasm-speculative-optimizations]. That puts Node 25
(V8 14.1) after the ship point [inference]. Node 24's V8 13.6 is one minor version before it, so
for Node 24 the default is unknown.

## 3. Per-feature notes, read against our design

### 3.1 Wasm GC: what our Stage-1 output actually uses

Opcode counts in `/home/user/w/tvm1/out/bench/classes.wasm` (TeaVM 0.14.1 fork, fast analysis) [ran it]:

| op | count | op | count |
|---|---|---|---|
| `call` | 159,884 | `ref.cast` | 93,544 |
| `call_ref` | 27,011 | `ref.test` | 553 |
| `call_indirect` | **0** | `br_on_cast` | 171 |
| `return_call*` | **0** | `struct.new` | 30,620 |
| legacy `try`/`catch` | **487 / 487** | `struct.get` / `struct.set` | 66,143 / 117,159 |
| `try_table` / `throw_ref` | **0 / 0** | `global.get` | 206,650 |
| `sub final` types | **0** | `ref.func` | 99,954 |

A virtual call looks like this [ran it: disassembly excerpt]:

```
local.get $this
struct.get $java.lang.Object $vt
ref.cast (ref $VT<clojure.lang.RestFn>)
struct.get $VT<clojure.lang.RestFn> $doInvoke_14
call_ref 1667
```

Interface vtables are folded into the same single-inheritance struct chain: `$VT<clojure.lang.IFn>` is
declared `(sub $VT<java.util.Iterator> …)`. So interface calls are also field load + cast + `call_ref`.
`instanceof` goes through helper calls such as `$clojure.lang.IEditableCollection@isSupertypes`.
The most-dispatched slots are `$invoke_8` (2,240 sites) and `$invoke_13` (905).

What this means for us:
- **`call_ref` is the right dispatch op for V8 on every Node in use.** V8 inlines `call_ref` from
  feedback since the WasmGC launch, while `call_indirect` inlining arrived only in M137
  [cited: V8 speculative-optimizations blog]. SpiderMonkey profiles only `call_ref` and calls
  `call_indirect` "rarely used in Wasm-GC code" [cited: bugzilla 1914423]. TeaVM already emits no
  `call_indirect` [ran it]. Keep it that way.
- **Every virtual call pays a vtable `ref.cast`.** Almost all of the 93,544 casts are this pattern
  or checkcasts [inference from the excerpt and counts]. V8's typed reducer can remove a cast only
  when the input type is already known to be a subtype [read in source:
  `wasm-gc-typed-optimization-reducer.h:28-47`]. A `$vt` field typed as `VT<Object>` is never known
  to be more specific, so these casts survive [inference]. **Custom descriptors** (§3.7) would
  remove both the `$vt` field and the cast. Without them, our compiler can remove the cast when it
  knows the receiver's exact class.
- **Final types:** TeaVM declares none. On this box, a cast to a final type versus a non-final type
  at depth 6 measured 27.5 vs 34.9 ms per 5e7 casts on run 1, and 27.8 vs 28.4 on run 2 (load 0.55)
  [ran it]. That difference is within noise in this microbench. Marking leaf classes `final` costs
  nothing and lets engines use an exact compare, but its measured value here is ~0. Do it as
  hygiene, not as a performance item.
- **Legacy exception handling.** TeaVM emits the deprecated `try`/`catch` form. The finished standard
  uses `try_table`/`exnref`. The features.json schema tracks the two separately: V8 and SpiderMonkey
  still run the legacy form, and Node 22 accepts both (`--experimental-wasm-legacy-eh` defaults on)
  [ran it: `--v8-options`]. Wasmtime's support entry is the final proposal only. So **wasmtime
  cannot run our current output** [inference from features.json "exceptionsFinal: 47" with no
  legacy entry; unverified by running wasmtime, which is not installed here]. Retargeting TeaVM's
  EH emitter to `try_table` is a prerequisite for any non-V8 host.
- **Tail calls.** TeaVM emits none. Clojure `recur` already compiles to a loop. Tail calls matter
  to us for the deopt/tiering trampolines in §6 (`return_call_ref` into a baseline resume entry)
  and for mutual recursion in CPS-transformed code. They have been available everywhere since
  Node 20, Chrome 112, Firefox 121 and Safari 18.2 [cited: features.json].

### 3.2 Typed function references

`call_ref` takes a typed `(ref $sig)`, so it needs no signature check. That is cheaper than
`call_indirect`, which does a table bounds check plus a signature check [cited: V8 blog, which
lists "table-bounds, Wasm-instance, and target checks" for inlined indirect calls]. On Node 22,
1e7 monomorphic calls took **9.8 ms via `call_ref` and 34.1 ms via `call_indirect`** (load 1.17)
[ran it]. The trace shows V8 inlining the `call_ref` site ("call_ref #0 inlineable (monomorphic)")
and never inlining the `call_indirect` site [ran it: `--trace-wasm-inlining`].

### 3.3 Exception handling (`exnref`)

Exceptions are finished in Wasm 3.0 and supported by Chrome 137, Firefox 131, Safari 18.4,
Node 24.15 and Wasmtime 47 [cited: features.json]. Wasmtime's unwinding "imposes zero overhead to
the common, normal-return call paths" [cited: wasmtime-gc article]. For Clojure, exceptions are
ordinary control flow (`throw`, `try`/`finally`, and `ex-info` everywhere), so we want `try_table`.
`throw_ref` also gives us cheap rethrow for `finally`. A secondary use is a deopt-by-exception
bailout: throwing a tag that carries the frame state up to a handler that resumes in baseline code.
This is viable but slower than a direct branch to a deopt stub [inference].

### 3.4 Stack switching (WasmFX) and JSPI: continuations and virtual threads

- **JSPI** (Phase 5; Chrome 137, Firefox 153, Safari 27, Node 26 [cited: features.json]) suspends
  the whole wasm stack between a `WebAssembly.promising` export and a `WebAssembly.Suspending`
  import. It is a JS-boundary async bridge. It cannot implement a wasm-side scheduler of many green
  threads, because the suspension point is always a JS promise [inference from the API shape].
  Node 22's 12.4 exposes neither API [ran it].
- **Core stack switching** (Phase 3) adds `cont.new`, `cont.bind`, `resume`, `resume_throw`,
  `resume_throw_ref`, `suspend` and symmetric `switch`, with one-shot continuations [read in source:
  stack-switching Explainer.md §"Instruction set extension", lines 492–700]. That is exactly the
  primitive for Loom-style virtual threads and for `core.async` without the state-machine rewrite.
  V8 has it behind `--experimental-wasm-wasmfx` [cited: bugzilla 2043013; read in binary: the flag
  string exists in Node 24/25]. SpiderMonkey implements `cont.new`, `resume` and `suspend` but not
  yet `switch` or `cont.bind` [cited: same bug]. Wasmtime has it at Tier 3 on x86_64 Linux only
  [cited: wasmtime stability].
- The shared-everything overview says its validation of shared functions is "intended to be
  future-compatible with shared continuation references" [read in source: se.md:1006-1013]. Nobody
  ships continuations that migrate between threads.

Design implication: virtual threads cannot depend on WasmFX yet. Today they need TeaVM's own
coroutine transform, which Stage 1 currently de-syncs (TEAVM-STAGE1.md). That transform already
builds resumable functions with saved state, and it is also the shape the deopt "resume entry"
needs (§6.3) [inference]. Plan to emit WasmFX when V8 ships it unflagged, and keep the coroutine
transform as the fallback.

### 3.5 Shared-everything threads: status and what it means for eve and cohost

- **Phase 1** [cited: proposals README]. The proposal adds:
  - `shared` on memories, tables, globals, functions and heap types;
  - `thread_local` globals;
  - atomic accessors with an ordering immediate (`struct.atomic.get/set/rmw.*/cmpxchg`,
    `array.atomic.*`, `global.atomic.*`, `table.atomic.*`);
  - `ref.i31_shared`;
  - managed waiter queues;
  - thread spawning that is not a core instruction but component-model builtins
    (`thread.spawn_ref`, `thread.spawn_indirect`, `thread.available_parallelism`).

  [read in source: se.md:185-200, 321-433, 794-906]
- Shared objects may not point to unshared ones (only limited, weak or GC-visible exceptions are
  discussed). The FAQ suggests a separate shared heap layered on per-thread heaps as an
  intermediate engine architecture [read in source: se.md:914-944].
- A TC39 note from 2023 records V8 prototyping shared structs in a per-process shared cage
  [cited: tc39/notes 2023-03]. On Node 22, `--experimental-wasm-shared` validates and runs
  `(shared (struct (field (mut i32))))` [ran it].
- **Implication.** Until this ships unflagged in V8 (no date is cited anywhere I found; unknown),
  **every Wasm GC object is thread-confined**: one isolate or worker, one heap. Cross-thread state
  must be bytes in a shared `WebAssembly.Memory`/SAB. That is eve's model already: eve backs atoms
  with a SharedArrayBuffer or `WebAssembly.Memory` [read in source:
  `eve/src/eve/mem.cljc:18`, `eve/src/eve/shared_atom.cljs:2497-2529`].

  The `:clj` body therefore splits in two:
  - the Clojure object graph per thread, in the wasm GC heap;
  - shared values (atoms, persistent collections that cross threads) in eve's slab, through
    `i32`/`i64` loads and atomics on an imported shared memory.

  The operator's "threads come from cohost and eve" ruling fits this split.

  "One cohost program shared by runtimes on a thread" maps to **one compiled
  `WebAssembly.Module`** shared across workers (modules are postMessage-able), **one instance per
  worker** [inference]. The JIT tier below therefore has to install code per instance, or per
  module plus per instance.
- Eve's memory law is unaffected by the GC heap. The engine's collector owns GC objects, and eve's
  rules govern eve's slab. TeaVM's own linear memory (`(import "env" "memory" (memory 40 32768))`
  [ran it]) is a separate memory. Multi-memory (finished; Node 22.0+) lets a module import eve's
  shared slab as a second memory alongside it, with no copying [inference from the multi-memory
  probe OK].

### 3.6 Memory64 and multi-memory

- **Both are finished and on by default in Node 24 and later** (memory64 since Node 24.0;
  multi-memory since 22.0) [cited: features.json]. Both run on Node 22.23.4 [ran it].
- **Memory64:** relevant only if an eve slab mapped into one process exceeds 4 GiB. Its cost on
  V8 is unmeasured here: unknown until we benchmark i64-indexed loads against i32 on our slab
  access paths.
- **Multi-memory:** the clean way to keep TeaVM's private memory and eve's shared slab apart (§3.5).

### 3.7 Custom descriptors and JS prototypes

- **Status:** Phase 3, with an origin trial in Chrome M141–147, scoped without the JS-interop part
  at first [cited: blink-dev Intent to Experiment]. Edge later lists a "V2" origin trial that
  expired 2026-11-03 [cited: Edge origin-trials page].
- **What it adds:** a descriptor struct attached to the RTT. Static data, vtables and itables live
  "alongside the engine-managed runtime type information … rather than using a user-controlled
  reference field" [read in source: cd.md:1-14]. It also adds:
  - exact reference types;
  - `struct.new_desc`, `ref.get_desc`, `ref.cast_desc_eq`, `br_on_cast_desc_eq[_fail]`;
  - JS prototypes attached to the descriptors.

  [read in source: cd.md:344-375, 514-588]
- **For us:** TeaVM's `$vt` header field becomes the descriptor. The vtable load followed by
  `ref.cast` becomes one `ref.get_desc` whose result type is already precise, which removes one
  field per object and one cast per virtual call [inference].
- **Toolchain:** J2CL was the first toolchain to target it [cited: blink-dev thread msg14405].
- **Recommendation:** design our object layout so this is a mechanical switch, and do not depend
  on it until it ships.

### 3.8 Branch hinting and compilation hints

- **Branch hinting** (`metadata.code.branch_hint`): finished; on by default in Chrome 137 and
  Safari 16, behind a flag on Node 22 [ran it: flag present, default off] and in wasmtime
  [cited: features.json]. It is cheap to emit from our profile data and harmless where ignored.
- **Compilation hints** (Phase 2) defines three custom sections [read in source: compilation-hints
  Overview.md:35-160]:
  - `metadata.code.compilation_priority`: compile order plus an "optimization priority";
  - `metadata.code.instr_freq`;
  - `metadata.code.call_targets`, for example `(target $func1 0.73) (target $func2 0.21)`.

  `call_targets` is **ahead-of-time PGO input for V8's speculative inliner**. It is the standards
  route for our "pre-compile / pre-cache" step to ship call feedback with the module.

  Node 22 has `--experimental-wasm-compilation-hints` [ran it: flag listed]. Whether its 12.4
  implementation reads the new `call_targets` format is unknown until a probe module carrying the
  section is run with the flag.
- **V8's test-only PGO flags.** Node 22 also has `--experimental-wasm-pgo-to-file` and
  `-from-file`, marked "for testing" [ran it]. A run with `-to-file` wrote a 22-byte
  `profile-wasm-<hash>`. Re-running with `-from-file` cut the first 1e7-iteration call from
  54–67 ms to 11–12 ms (load 0.79) [ran it]. The trace showed no inlining decisions in that run,
  so the gain probably comes from eager tier-up of known-hot functions rather than from call-target
  data [inference]. This shows the engine can be pre-warmed from a file. Because these are testing
  flags, do not ship them.

### 3.9 Relaxed SIMD and JS string builtins

- **Relaxed SIMD:** finished; Node 21.0+ [cited]; runs on Node 22 [ran it]. Relevant to bulk
  operations on primitive arrays and hashing. It is not on Clojure's core path [inference].
- **JS string builtins:** `wasm:js-string` (length, charCodeAt, concat, equals, …) lets
  `java.lang.String` wrap a JS string without copying. That bears on the garbled `println` issue
  and on interop with VS/JS bodies. It works by default on Node 22.23.4 [ran it]. TeaVM 0.14.1 has
  its own JS string mode. Whether our build uses it is not checked here (open item).

## 4. What the engines already optimize for Wasm GC

### 4.1 V8 tiers

- **Liftoff** is the baseline compiler. It emits feedback-updating code at every call site:
  one feedback vector per function, one entry per call instruction, with states uninitialized,
  monomorphic, polymorphic (≤4) and megamorphic [cited: V8 speculative-optimizations blog].
- **Dynamic tiering:** a function tiers up after a budget. On Node 22 that is
  `--wasm-tiering-budget=13000000`, "rough approximation of bytes executed" [ran it: `--v8-options`].
  Compilation is lazy by default (`--wasm-lazy-compilation`) [ran it].
- **TurboFan / Turboshaft** is the optimizing tier. Node 22's 12.4 still compiles wasm with TurboFan
  plus "Turboshaft phases" under a flag (`--turboshaft-wasm` default off) [ran it]. `main` runs the
  Turboshaft reducers listed below [read in source].

### 4.2 What the optimizing tier does

| Optimization | Status | Provenance |
|---|---|---|
| Speculative inlining of `call_ref`, up to 4 targets per site, guarded by target checks | Since the WasmGC launch | [cited: V8 blog]; seen on Node 22 [ran it] |
| Speculative inlining of `call_indirect` (+ `return_call_indirect`) | Chrome M137 | [cited: V8 blog]; `wasm_inlining_call_indirect` default true in `main` [read in source: flag-definitions.h:2263] |
| **Deoptimization** back to Liftoff (frame translation, Liftoff recompile of inlined callees, resume mid-function, feedback refresh) | Chrome M137; `wasm_deopt` default true in `main` except PPC64/s390x/MIPS64-BE; max 10 deopts per function | [cited: V8 blog]; [read in source: flag-definitions.h:2174-2190] |
| Inlining heuristics | `wasm_inlining_max_size=500` wire bytes, `wasm_inlining_budget=5000` TF nodes, `wasm_inlining_factor=3`, `min_budget=50` | [read in source: flag-definitions.h:2245-2257]; same defaults on Node 22 [ran it] |
| Cross-instance inlining | **Not supported** | [cited: V8 blog] |
| JS→wasm inlining | The blog says not supported; `main` now has `wasm_in_js_inlining_body/wrapper` defaulting to true (Turbolev-based) | [cited]; [read in source: flag-definitions.h:1730-1743] |
| Cast elimination by type inference (`ref.test` then `ref.cast` folds; casts become null checks) | Shipped | [read in source: wasm-gc-typed-optimization-reducer.h:28-47]; [cited: V8 wasm-gc-porting blog] |
| GC-aware load elimination (struct fields, array length, alias by wasm type) | On (`turboshaft_wasm_load_elimination` true) | [read in source: wasm-load-elimination-reducer.h:28-47; flag-definitions.h:1727]; more planned on top of deopts [cited: V8 blog] |
| "Escape analysis" for wasm structs | **Only removes allocations whose uses are stores into them** (or dead phis); no scalar replacement of objects that are read | [read in source: wasm-escape-analysis.cc:16-50] |
| Loop unrolling and peeling | On | [ran it: `--wasm-loop-unrolling`, `--wasm-loop-peeling` default on] |
| Bounds-check elimination on GC arrays | Future work | [cited: V8 blog] |

V8's measured gains:
- Speculative inlining alone gave the Google Sheets calc engine "about a 30% speedup"
  [cited: V8 wasm-gc-porting blog].
- `call_indirect` inlining plus deopt: 1.59x on average over Dart microbenchmarks; real apps
  1–8%, and Sheets up to 7% [cited: V8 speculative-optimizations blog].

### 4.3 Node 22 measurements on this box [ran it]

Each test is 1e7 iterations, best of 5 after 3 warm-ups. Load average was 1.17 at start.

| Test | default (tiered) | `--liftoff-only` |
|---|---|---|
| `call_ref`, monomorphic | 9.80 ms | 57.55 ms |
| `call_indirect`, monomorphic | 34.09 ms | 29.96 ms |
| `call_ref`, 3 targets rotating (+ cast + table.get per iteration) | 42.27 ms | 129.82 ms |
| `call_indirect`, 3 targets rotating | 22.90 ms | 58.09 ms |
| `ref.cast` + `struct.get` loop | 2.56 ms | 12.25 ms |

The polymorphic `call_ref` row is not a clean comparison. It also pays a `table.get` and a cast per
iteration to rotate the target.

**Late-linked swap test** [ran it] (`base.wat`, `opt.wat`, `swap.mjs`; load 2.35):
- A base module calls through an exported `(mut (ref $fn))` global. A second module, compiled and
  instantiated later, is given the global, declares the same rec group (iso-recursive types
  canonicalize across modules), and stores its own function into the slot.
- Compile + instantiate + install of the small module took **0.32 ms**.
- The base loop ran in **6.58 ms before the swap and 24.35 ms after (3.7x slower)**.
- `--trace-wasm-inlining` shows V8 had inlined the original target. On 12.4, with no deopt, the
  stale guard fails on every call and falls to the generic call. A cross-instance target can never
  be inlined anyway [cited: V8 blog].

### 4.4 Stage-1 compile cost on Node 22 [ran it]

`new WebAssembly.Module` on the 11.8 MB `bench-adv/classes.wasm` took 62 ms with lazy compilation
(the default), 304 ms eager, and 257 ms eager Liftoff-only. The 3.8 MB `opt.wasm` took 32 / 212 /
154 ms (load 3.11). Most of the documented ~350 ms "load" is therefore not V8 compilation. It is
instantiation, start functions and JS glue [inference]. Breaking that down is unknown until the
loader is timed in phases. The second, async compile of identical bytes in the same process took
12–22 ms because V8's native-module cache hit. That is in-process only.

### 4.5 Other engines

- **SpiderMonkey:** lazy tiering to Ion, direct-call inlining (Firefox 130), and `call_ref`
  profiling with speculative monomorphic inlining (Firefox 131). No `call_indirect` profiling.
  [cited: bugzilla 1868521, 1910194, 1914423, 1875862]
- **JSC:** IPInt and BBQ collect polymorphic callee counts through a shared thunk. OMG uses them
  only to sort and pick inline candidates, "not leveraging this information so much yet". OMG code
  is never reclaimed. `return_call_ref` exists in all tiers. [cited: webkit-changes Oct 2025,
  Oct 2024, Aug 2024]
- **Wasmtime:** an AOT and JIT compiler (Cranelift, Winch) with no profile-guided speculation found
  in its docs or article. Its stated future work is GC-type-aware alias analysis (store-to-load
  forwarding, redundant-load elimination) [cited: wasmtime-gc article]. On wasmtime, therefore,
  **all devirtualization and inlining must come from our compiler** [inference].
- **WAMR:** GC exists as a build option. I found no primary statement on GC under AOT, so status is
  unknown until it is checked in the WAMR repo.

## 5. Division of labour: our compiler and the engine

| Concern | Who | Why |
|---|---|---|
| Register allocation, instruction selection, scheduling, loop unroll/peel | Engine | [inference: these are below the wasm abstraction] |
| Small-callee inlining at monomorphic or ≤4-way `call_ref` sites with feedback | **Engine (V8, SM)**, as long as we use `call_ref` and keep bodies under ~500 bytes | §4.2 |
| Cast cleanup after a dominating `ref.test`, redundant field loads | Engine | §4.2 |
| Inlining large bodies (most `invokeStatic`, `PersistentHashMap` internals exceed 500 wire bytes) | **Us** | V8 cap 500 bytes [read in source] |
| Devirtualization from class-hierarchy, Clojure var, protocol and `definterface` knowledge; removing the vtable cast when the class is exact | **Us** | the engine sees only `$vt` typed as a supertype [inference]; Binaryen GUFA/`ConstantFieldPropagation` do part of this closed-world [cited: V8 wasm-gc-porting] |
| Scalar replacement and allocation sinking (boxed numbers, seqs, closures, `MapEntry`) | **Us** (+ Binaryen `Heap2Local`) | V8 wasm escape analysis only removes write-only allocations [read in source] |
| Unboxing and type specialization of `Object` paths (`Numbers.add`, `RT.nth`), speculative primitive paths with guards | **Us** | not a wasm-level fact [inference] |
| Anything across module or instance boundaries (late-linked tiers, other bodies) | **Us** | no cross-instance inlining [cited] |
| Run-time call-target speculation in the baseline | Engine on V8/SM/JSC; **us** on wasmtime | §4.5 |
| Shipping profile data with the module | Us, through `metadata.code.call_targets` + `branch_hint` once supported | §3.8 |

**Practical rule:**
- Emit code V8's inliner can digest: `call_ref`, small dispatch stubs, `final` types where true,
  `ref.test`-dominated casts.
- Do the semantic, large-scale work ahead of time or in our own tier, where the engine cannot see
  through it.
- Do not duplicate per-site monomorphic speculation that Liftoff feedback already provides on V8,
  except where we need it for wasmtime or for cross-instance code.

## 6. Run-time tiering and deoptimization on wasm

Wasm code is immutable once compiled, and there is no portable on-stack replacement. JIT Interface
`func.new` is only Phase 1 [cited: jit-interface Explainer]. So "tier up" means **compile a new
module, instantiate it against the running program's types, tables, globals and memories, and
redirect calls**. TEAVM-E1-E2.md already showed that late-linking into a running Wasm GC program
works. Prior art for the module-per-unit JIT pattern:
- wingolog's JIT-in-wasm demo, which exports a growable table that generated modules import and
  patch [cited: wingolog 2022-08-18];
- v86, which notes "no patching", that module generation "is fairly slow, but at least it's
  asynchronous", and that per-module overhead limits it to "a few thousand" modules
  [cited: v86 how-it-works.md];
- CheerpX, which generates wasm modules for hot x86 code [cited: leaningtech].

### 6.1 Where to swap: slots

| Slot | Swap op | Engine view | Notes |
|---|---|---|---|
| Field of a vtable/descriptor struct (TeaVM's `$VT<…>.$invoke_8`) | `struct.set` on the shared VT object | `call_ref` with feedback; V8 inlines the observed target | Already our dispatch shape. Swapping a class's method is one store. Feedback sees a new target and, on V8 ≥ M137, deopts and re-learns [cited] |
| Mutable `(ref $sig)` global per hot root | `global.set` (exported) | same | Measured: 0.32 ms install; stale speculation on 12.4 [ran it] |
| Funcref table entry | `table.set` | `call_indirect` (inlined only on V8 ≥ M137) | Avoid on Node 22 [ran it] |
| Clojure var root (`Var.root` → fn object whose class has `invoke*`) | Var re-binding | Already indirect via the fn object's vtable | Natural for Clojure: redefining a fn already goes through this path |

**Swap granularity is a region, not a leaf.** V8 will not inline across instances [cited], and
Node 22 never re-speculates after a swap [ran it]. Swapping a leaf callee therefore makes its
already-optimized callers slower. The optimized module must carry **the hot root and copies of its
hot callees**, inlined by us. Only the root's entry slot is swapped. Callers outside the region
enter through the slot. Calls leaving the region go through the original slots.

### 6.2 Guards

Our optimized code guards its assumptions in-line:
- `br_on_cast` / `ref.test` on receiver classes;
- `ref.eq` on the expected fn object;
- `i31`/range checks for unboxing;
- a load of an assumptions epoch global.

The engine does not know these are speculative and treats them as ordinary branches [inference].
Branch hints can mark the failure edge cold [cited: branch hinting finished].

### 6.3 Deopt: failure falls back to baseline with explicit frame state

Wasm cannot inspect or rewrite its own frames, so the transfer has to be explicit.

1. **Restart deopt (cheap, preferred).** Place guards before the first side effect of the region,
   or at points where all live state can be recomputed. On failure, `return_call_ref` the baseline
   function with the original arguments. This needs no frame state. Most Clojure fn-entry type
   guards fit this case [inference].
2. **Resume deopt.** On failure after side effects:
   - Pack the live values into a frame-state struct, one GC struct type per deopt point, or
     multi-value returns.
   - `return_call_ref` the baseline function's **resume entry**: a variant of the baseline function
     compiled with a dispatch on a resume-point id at the top. It jumps to the matching block with
     its locals restored.

   For inlined frames, the deopt stub calls the inner baseline frames' resume entries innermost
   first and continues the outer frame with the result. This is the same shape as V8's
   multi-output-frame deopt [cited: V8 blog], done in user space.

   TeaVM's coroutine transform already generates exactly this kind of state-machine function for
   suspend/resume [inference from TEAVM-STAGE1.md, which de-syncs it]. Reusing it for resume
   entries means one mechanism serves green threads and deopt.
3. **Invalidation of running activations.** A swap only redirects future calls. Activations already
   inside optimized code continue. When an assumption is invalidated by class loading, a var
   redefinition or a protocol extension, those activations must notice. Optimized loops check an
   epoch global at back-edges and take path 2 when it changes. This is a guard, not a scan, so it
   does not conflict with eve's "no liveness/reachability scans" rule [inference].
4. **Deopt-loop protection.** Count failures per region. Past a limit, recompile without that
   speculation or pin baseline. V8 uses a limit of 10 [read in source: flag-definitions.h:2188].
5. **Threads.** Instances are per worker. Compile the optimized module once with
   `WebAssembly.compile`, post the module, and let each worker instantiate and swap its own slots.
   Feedback can be aggregated through eve, which is shared bytes [inference]. Under shared-everything
   a shared table or global slot would make one swap global, but that is Phase 1.

Prior work on in-engine deopt: Wizard deoptimizes individual frames by rewriting them in place into
its in-place interpreter, and re-tiers them if they stay hot [cited: arXiv 2403.07973]. V8 does
frame translation to Liftoff [cited]. I found no published system doing guest-level speculative
optimization with user-space deopt on top of Wasm GC. The closest are the module-per-unit JITs
above. Treat this design as novel engineering, not a known recipe [inference; the search was
bounded and is not exhaustive].

### 6.4 Costs to measure before committing

- **Per-module overhead** at our scale (v86 reports a ceiling in the thousands [cited]). Unknown
  until we instantiate N late modules against the Stage-1 program and measure memory and time.
- **Whether V8 inlines our in-module region well** once the region exceeds `wasm_inlining_budget`.
  Unknown until a real Clojure region is traced with `--trace-wasm-inlining`.
- **Cost of the frame-state struct allocation on the deopt path.** It should be rare by design.

## 7. Recommendations

1. **Target V8 first, at Node 24 LTS or later as the floor for performance work.** Node 22 lacks
   wasm deopt and `call_indirect` inlining [read in binary + ran it]. Keep Node 22 as a
   correctness host. Re-run `node24 --v8-options | grep deopt` before fixing the floor; this
   session could not execute it.
2. **Keep `call_ref` as the only dispatch op.** Make dispatch stubs small, and declare `final` on
   leaf classes and VT types (hygiene, measured ~0 gain) [ran it].
3. **Move TeaVM's EH emitter from legacy `try`/`catch` (487 sites) to `try_table`/`exnref`.**
   Required for wasmtime and for the finished standard [ran it + cited].
4. **Our optimizer owns large inlining, devirtualization, scalar replacement and unboxing.** V8
   owns small-site speculation and machine code [§5]. Run Binaryen's GC passes (GUFA, Heap2Local,
   TypeRefining, OptimizeCasts) on the closed-world base; they gave J2Wasm 1.9x [cited].
5. **Thread-shared state lives in eve's shared linear memory**, imported as a second memory. GC
   objects are per thread until shared-everything ships (Phase 1, unflagged nowhere) [cited + ran it].
6. **Run-time tier = region modules, late-linked, swapped at a root slot (VT field or var root).**
   Guards in-line, restart deopt first, and resume deopt through baseline resume entries built from
   the coroutine transform [§6].
7. **Pre-cache step:**
   - ship profile data inside the module as `metadata.code.call_targets` and `branch_hint` sections
     (standards route);
   - cache compiled modules;
   - do not ship V8's testing PGO flags.
8. **Design the object header for custom descriptors** (vtable as descriptor) so the switch is
   mechanical once it ships. Do not depend on it before then.
9. **Plan continuations for WasmFX** (Phase 3, flagged), with the coroutine transform as the
   fallback. JSPI covers only the JS async boundary.

## 8. Open questions (not answered by any standing ruling)

1. **Node floor.** Node 22 has no wasm deopt. Is a Node 24/26 requirement for the `:clj` body
   acceptable, or must performance work target Node 22? This decides whether our tiering must avoid
   relying on V8 deopt after slot swaps.
2. **Non-V8 hosts.** Must the `:clj` body run under wasmtime or WAMR (cohost "nodes"), or is
   V8 (Node, browser) enough? On wasmtime, all speculation is ours (§4.5), which roughly doubles the
   optimizer's scope.
3. **Downloaded binaries.** May agents execute downloaded Node binaries (from the npm registry) on
   this box to probe newer V8 defaults? This session's classifier refused it.

## Sources

- WebAssembly proposals, active list: https://github.com/WebAssembly/proposals
- Finished proposals: https://github.com/WebAssembly/proposals/blob/main/finished-proposals.md
- Engine support data (drives webassembly.org/features): https://raw.githubusercontent.com/WebAssembly/website/main/features.json ; https://webassembly.org/features/
- V8, Speculative Optimizations for WebAssembly using Deopts and Inlining: https://v8.dev/blog/wasm-speculative-optimizations
- V8, A new way to bring garbage collected programming languages efficiently to WebAssembly: https://v8.dev/blog/wasm-gc-porting
- V8 source (main, fetched 2026-11-10): https://github.com/v8/v8/blob/main/src/flags/flag-definitions.h ; https://github.com/v8/v8/blob/main/src/compiler/wasm-escape-analysis.cc ; https://github.com/v8/v8/blob/main/src/compiler/turboshaft/wasm-gc-typed-optimization-reducer.h ; https://github.com/v8/v8/blob/main/src/compiler/turboshaft/wasm-load-elimination-reducer.h
- Shared-everything threads overview: https://github.com/WebAssembly/shared-everything-threads/blob/main/proposals/shared-everything-threads/Overview.md
- Custom descriptors overview: https://github.com/WebAssembly/custom-descriptors/blob/main/proposals/custom-descriptors/Overview.md
- Stack switching explainer: https://github.com/WebAssembly/stack-switching/blob/main/proposals/stack-switching/Explainer.md
- Compilation hints overview: https://github.com/WebAssembly/compilation-hints/blob/main/proposals/compilation-hints/Overview.md
- JIT interface: https://github.com/WebAssembly/jit-interface (Explainer at proposals/jit-interface/Explainer.md)
- Blink-dev Intent to Experiment, Custom Descriptors: https://groups.google.com/a/chromium.org/g/blink-dev/c/_uPKlWwz_Lw ; J2CL note: https://go.mail-archive.com/blink-dev@chromium.org/msg14405.html
- Edge origin trial, Custom Descriptors V2: https://developer.microsoft.com/microsoft-edge/origin-trials/trials/9c75e7f3-49cb-43de-9745-7458ff9c3689
- TC39 notes 2023-03-23 (V8 shared structs prototype): https://github.com/tc39/notes/blob/main/meetings/2023-03/mar-23.md
- Wasmtime GC article (Wasmtime 47): https://bytecodealliance.org/articles/wasmtime-gc
- Wasmtime 45.0.0 release notes: https://newreleases.io/project/github/bytecodealliance/wasmtime/release/v45.0.0
- Wasmtime proposal stability: https://docs.wasmtime.dev/stability-wasm-proposals.html
- Mozilla bugs: https://bugzilla.mozilla.org/show_bug.cgi?id=1910194 , https://bugzilla.mozilla.org/show_bug.cgi?id=1914423 , https://bugzilla.mozilla.org/show_bug.cgi?id=1868521 , https://bugzilla.mozilla.org/show_bug.cgi?id=1875862 , https://bugzilla.mozilla.org/show_bug.cgi?id=2043013
- WebKit changes: https://mail-archive.com/webkit-changes@lists.webkit.org/msg238224.html ; https://lists.webkit.org/pipermail/webkit-changes/2024-October/308187.html ; https://lists.webkit.org/pipermail/webkit-changes/2024-August/306060.html
- Titzer et al., Flexible Non-intrusive Dynamic Instrumentation for WebAssembly: https://arxiv.org/abs/2403.07973
- Wingo, Just-in-time code generation within WebAssembly: https://wingolog.org/archives/2022/08/18/just-in-time-code-generation-within-webassembly
- v86 how it works: https://github.com/copy/v86/blob/master/docs/how-it-works.md
- Leaning Technologies (CheerpX JIT to wasm): https://labs.leaningtech.com/blog/extreme-webassembly-2-the-sad-state-of-webassembly-tail-calls
- Local: `/home/user/w/tvm1/out/bench/classes.wasm`, `/home/user/w/tvm1/out/bench-adv/{classes,opt}.wasm`; `/home/user/mb931/eve/src/eve/mem.cljc`; `/home/user/mb931/eve/src/eve/shared_atom.cljs`; `/home/user/mb931/docs/clojure-runtime/multi-bodied/TEAVM-STAGE1.md`

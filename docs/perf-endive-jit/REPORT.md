# endive JIT speed — lane cohost, branch `claude/perf-endive-jit` (cut from 3bfc095ecd)

Redirect: John, 2026-11-30 9:57 AM ET ("make JIT go fast"); 9:59 ("We have a JVM"); 10:06 (JVM only
bootstraps; long-term target is a wasm-emitting JIT backend for endive).

## Where endive lives

- Maven Central `run.endive:{wasm,runtime,compiler,wasi,log}` 1.2.0 (pinned; 1.3.0 is the latest release).
  The POM's scm is `github.com/bytecodealliance/endive` (Apache-2.0), "a fork of Chicory by Dylibso".
- In this repo: patch overlays of endive sources already exist under `src/engine/endive-patches*`
  (runtime Instance/OpcodeImpl/MemoryDefaults, wasm Parser/WasmModule/Encoding, compiler Shaded) — the W0-C
  spike's. No endive fork branch exists in johnmn3/valuescript. This lane changes NO endive code: the
  speedup below is a host-side choice of endive's own public API.
- The JVM point code (`src/hosts/jvm/src/vs/host/endive_{jit,point,bench}.clj`) was not on integration; 54e4c7dee0
  carries it unchanged from claude/bazel-w7-invs-runner @ a6b4f236b5.

## Machine / posture

Box `grok-bot-vm-524857728`, 8 vCPU Intel Xeon, OpenJDK 21.0.13.1, Clojure 1.12.0, endive 1.2.0. The bench
alias pins `-XX:ActiveProcessorCount=1 -XX:+UseSerialGC -Xss64m`. Box load was 15–60 from other lanes
throughout (each receipt line logs it). Command (cwd `src/hosts/jvm`):
`clojure -M:endive-bench <leg.wasm> --mode jit --reps N --memory bytebuffer|bytearray --out <f>.edn`, three
processes per variant, run interleaved; summary `clojure -M:endive-bench summary <f>…`.
Rep 0 = COLD (parse + endive compile + instantiate + `_start`); reps 1.. = WARM (instantiate + `_start`).

## Profile (JFR, fib, 30 reps, ExecutionSample, 654 samples)

Hot frames: generated guest functions (`CompiledMachineFuncGroup_0.func_767` 129, `func_2208` 69, `func_926` 45 …),
**`ByteBufferMemory.readInt` 67**, **`Instance.global(int)` 24 + `CompiledMachineShaded.readGlobal` 19**,
`Validator.validateFunction` 13 (cold), `Memory.atomicReadInt` 6. Warm reps settle at ~180–200 ms only after
~10 reps (HotSpot C2 on one CPU). Cold is dominated by endive's compile (2.0–4.9 s) and parse (0.8–1.2 s);
an endive-point JIT-cache HIT still costs ~4.0 s wall (JVM + Clojure start + parse), a MISS ~6.0 s.

## Speedup 1 — guest memory on `byte[]` (ByteArrayMemory) instead of ByteBufferMemory

c0921d6947 adds `--memory` to the bench; the runners (`endive_jit.clj`, `endive_point.clj`) now build every
instance with `withMemoryFactory` → `ByteArrayMemory` (commit below).

| leg | variant | warm median | warm min | warm max | n | cold median | compile median |
|---|---|---|---|---|---|---|---|
| fib | ByteBufferMemory (baseline) | **379.2 ms** | 174.1 | 817.4 | 57 | 5,339 ms | 3,237 ms |
| fib | ByteArrayMemory | **196.7 ms** | 116.5 | 617.4 | 57 | 6,827 ms | 4,231 ms |
| mini.core | ByteBufferMemory | 238.3 ms | 105.4 | 585.8 | 27 | 4,723 ms | 3,027 ms |
| mini.core | ByteArrayMemory | 220.2 ms | 100.0 | 462.6 | 27 | 5,344 ms | 3,250 ms |

fib: warm median −48 %, warm min −33 % (receipts/fib-*-[123].edn, fib.log: 10:04:54–10:05:54 AM ET, load
19–23). Output `196418\n` / `:mini.core/ok\n`, exit 0 on every rep. Cold and compile are unchanged by this
(their spread is load). The earlier round (receipts/fib-jit-*.edn, default memory, 9:58 AM ET, load ~13):
warm 175–1,628 ms, cold 4.1–6.3 s. For reference W7-B's numbers: JIT warm 339 ms, interpreter 12,720 ms.

Checks: `clojure -M:endive-jit-test` 3 tests / 15 assertions / 0 failures; endive-point on
`mini-core-compiled.jar` → `:mini.core/ok` exit 0, miss 5,956 ms then hit 3,999 ms.

## Next speedups (from the profile)

1. Globals: `Instance.global(int)` + `readGlobal` per access → emit generated code that caches the
   GlobalInstance / uses a field (an endive compiler change — in-repo overlay, or upstream; see QUESTION).
2. Cold: the JIT cache already removes compile; the remaining ~4 s HIT is JVM/Clojure start + parse —
   AppCDS / a persistent JVM / caching the parsed module.
3. Warm-up: C2 on one CPU — measure with `ActiveProcessorCount` > 1 for the real runner.

## Design note — a wasm-emitting JIT backend for endive (John 10:06 AM ET)

- **Where codegen sits.** `MachineFactoryCompiler` → `internal.Compiler`: `WasmAnalyzer.analyze(func)` lowers
  each wasm function to a FLAT IR — a list of `CompilerInstruction` (a `CompilerOpCode`, 313 ops, plus long
  operands): typed stack ops (I32_LOAD, LOCAL_GET, CALL, CALL_INDIRECT …) and flat control
  (LABEL / GOTO / IFEQ / IFNE / SWITCH / RETURN / DROP_KEEP). `Emitters`/`EmitterMap` then turn each IR op
  into JVM bytecode with ASM (`TypeStack`, `TempSlotCalculators` for JVM locals), grouped into
  `CompiledMachineFuncGroup_N` classes; `Shaded` holds the runtime helpers the bytecode calls
  (memory/global access); `Cache` stores the class bytes.
- **Can the IR lower to wasm?** The value ops: yes, nearly 1:1 (they came from wasm). The control: the IR
  has already lost wasm's structure (GOTO/LABEL), so a wasm backend needs a stackifier/relooper
  (LABEL/GOTO → block/loop/br) — or, better, a backend that hooks in before `WasmAnalyzer` flattens, and
  re-emits structured wasm with the specialisations a JIT adds (inlined globals, bounds-check elision,
  devirtualised call_indirect, constant memory base). Under TeaVM the ASM/bytecode backend is dead weight
  (no class loading in wasm), which is why endive-in-TeaVM can only interpret today.
- **How generated modules get instantiated.** A wasm program cannot make new code executable by itself:
  the HOST must compile + instantiate the emitted module and link it to the running instance (shared
  memory import, funcref table import, the import functions). On wasmtime that is a host op
  (`wasmtime_module_new` + `wasmtime_instance_new` with the caller's memory/table as imports) — the same
  shape as `vs.host.jvm`'s existing "session delta" op, which installs a delta module against a running
  instance by table growth + export imports. So the backend needs: (1) an emitter IR→wasm in endive,
  (2) one host capability "instantiate these bytes linked to me" in every VS host (wasmtime CLI leg,
  vs-embed, vs.host.jvm, browser `WebAssembly.instantiate`), (3) a cache keyed like today's JIT cache.

## Track A — first working wasm-emitting backend (John 10:09 AM ET)

`src/hosts/jvm/src/vs/host/endive_wasm.clj` (alias `:endive-wasm`): endive's frontend (`run.endive.wasm.Parser`)
parses the leg; the backend emits a wasm module from endive's model — non-code sections pass through, the CODE
section is re-encoded function by function from `FunctionBody.localTypes` and each instruction's `OpCode` +
operands (per `OpCode/signature`: VARUINT, VARSINT32/64, FLOAT32/64, BYTE, BLOCK_TYPE, MEMARG, VEC_VARUINT,
VEC_CATCH; 0xFC/0xFE prefixes). An immediate it cannot encode fails by name; nothing is copied from the input's
code bytes. The host (wasmtime) compiles and instantiates the emitted module.

Correctness: fib 9,994 functions / 738,519 instructions and mini.core 9,996 / 739,258 emitted;
`wasm-validate --enable-all` OK; `wasm2wat` of emitted vs input is **byte-identical** for both legs (the binary
is 1,008 B smaller: the VS legs carry non-minimal LEBs, the backend writes minimal ones); emitted fib prints
`196418` exit 0, emitted mini.core `:mini.core/ok` exit 0.

Receipts (receipts/track-a/, box grok-bot-vm-524857728, load 25–26, 10:14 AM ET, commit below), fib:

| stage | command | 3 processes | median | spread |
|---|---|---|---|---|
| endive parse | `clojure -M:endive-wasm fib.wasm -o fib.emitted.wasm` | 1,516 / 1,474 / 1,565 ms | 1,516 ms | 1,474–1,565 |
| backend emit | same | 1,156 / 716 / 731 ms | 731 ms | 716–1,156 |
| host compile | `wasmtime compile -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 fib.emitted.wasm` | 1,247 / 1,061 / 1,066 ms | 1,066 ms | 1,061–1,247 |
| RUN (warm: precompiled, whole process) | `wasmtime run … --allow-precompiled fib.emitted.cwasm` x3 per process | 122 119 106 · 125 116 112 · 112 108 129 ms | **116 ms** | 106–129 |
| control: input module, same way | | 115 156 133 ms | 133 ms | |

Next to endive's JVM JIT on the same leg: warm **116 ms** (wasm backend, incl. process start) vs **197 ms**
(JIT + ByteArrayMemory) vs 379 ms (JIT, endive default) vs W7-B's 339 ms / interpreter 12,720 ms. Cold
(parse + emit + host compile + run ≈ 3.4 s) vs JIT cold median 5.3 s. The backend is the IDENTITY today: the
speed is the host's compiler (Cranelift) running wasm instead of HotSpot running endive's bytecode; the
JIT passes (global caching, bounds-check elision, devirtualised call_indirect, specialisation) go into
`encode!`'s stream next.

Not done / found:
- Instantiation inside the JVM (`clojure -M:run`, vs.host.jvm → wasmtime C API via FFM) fails on this box's
  JDK 21: `vs.host.wasmtime/cstr` calls `Arena.allocateFrom` (JDK 22+) — "No matching method allocateFrom".
  Pre-existing on integration, not this lane's file; receipts above use the wasmtime CLI as the host.
- Shared with Track B (claude/perf-endive-jit-teavm, not touched): endive's BLOCK_TYPE operand is
  `Long.MIN_VALUE` for the empty type and `2^62 | valtype byte` otherwise; MEMARG operands are
  [align offset memidx]; VEC_CATCH is flat [count, kind, (tag), label …]; the parse of a 1.8 MB VS leg costs
  ~1.5 s on the JVM, so an in-module JIT pays it too unless the parsed model is cached.

## Track A — first JIT passes (-O), 10:52 AM ET

`clojure -M:endive-wasm <leg> -o <out> -O` runs `optimize` over each function's instruction stream before encoding:
tail-rewriting peephole rules (a rewrite that exposes another is taken at once), every rule stack-neutral and free of
side effects — constant folding (i32/i64 add sub mul and or xor shl shr; eqz; extend), `x op 0` / `x * 1` identities,
`(x + a) + b` reassociation, `local.set x; local.get x` → `local.tee x`, `local.tee; drop` → `local.set`, a pure push
then `drop` removed, `c 0; eq` → `eqz`, a condition's `eqz eqz` / `!= 0` before `br_if`/`if` removed, `br_if` on 0
removed, `nop` removed. Never folded: div/rem, loads, calls, anything that traps.

Receipts (receipts/track-a/passes-O.txt; box grok-bot-vm-524857728, load 20.8–22.1, 10:52 AM ET, interleaved):

| leg | instructions in → out | bytes in → out | wasmtime compile (3) median, spread | precompiled run (9) median, spread |
|---|---|---|---|---|
| fib identity | 738,519 | 1,840,167 | 1,188 ms, 1,151–1,398 | 120 ms, 68–169 |
| fib -O | 709,368 (−3.9 %) | 1,791,911 (−2.6 %) | 1,218 ms, 1,176–1,277 | 117 ms, 105–164 |
| mini.core identity | 739,258 | 1,842,479 | 1,230 ms, 1,009–1,233 | 71 ms, 59–164 |
| mini.core -O | 710,087 (−3.9 %) | 1,794,188 (−2.6 %) | 1,220 ms, 1,107–1,342 | 73 ms, 64–141 |

Both -O modules validate (`wasm-validate --enable-all`) and give the same output (196418 / :mini.core/ok, exit 0).
Honest result: **no runtime change within noise.** Cranelift already performs these rewrites, so the machine code is the
same (cwasm sizes differ by 88 B). The passes shrink what the host has to compile, not what it runs. What the data
points at for the next pass, which Cranelift cannot do: fib carries 9,594 `memory.size` sites (VS's explicit bounds
checks; on a shared memory wasmtime reloads the size from the shared definition at each one) against only 22 `call_indirect` (9 with a
constant index; the module never mutates its table), so caching the memory size per function/loop is the candidate
with leverage; devirtualising call_indirect is not.

## The in-VS point on endive (John 10:18 AM ET: "Yes, add the src/hosts/jvm endive op"), commit 46cdb8745d

- JDK: Temurin 25.0.5.1+2 at `~/.jdks/jdk-25.0.5.1+2` (user-writable; the system OpenJDK 21.0.13.1 is untouched).
  Only these runs use it: `export JAVA_HOME=~/.jdks/jdk-25.0.5.1+2 PATH=~/.jdks/jdk-25.0.5.1+2/bin:$PATH`.
  `clojure -M:run test/fixtures/build/jit/bench/fib.wasm` → `196418`, exit 0 (it failed on JDK 21: `Arena.allocateFrom`).
- Host op: `clojure -M:run-endive --serve endive --dir <root>::/ <program.wasm>`. vs.host.jvm's plain posture gains the
  vs.host bridge (fd_write / fd_read / poll_oneoff shadowed by host functions: fd 1 cut into frames, fd 0 answers ahead of
  stdin, every other descriptor WASI's own through `bridge_shim.wat`) and serves
  `[endive run <jar> <leg> <capmap> <cache>]` with `vs.host.endive-point/run-point` (endive 1.2.0 JIT, endive's WASI,
  the tier-2 JIT cache, its grant check against the map). VS_HOST_OPS=endive is announced.
- In-VS point: `src/vs/toolchain/invs_endive.vs` (`run-jar!`): the jar is read and admitted in VS (build-jar's reader;
  build-proof's reach must sit inside the caps.edn grant, else refused naming the capability; the capability map is
  written to the cache) and the leg is handed to endive over the bridge. No wasm executes in-guest.
- Test: `cd src/hosts/jvm && clojure -M:invs-endive-test` (compiles `test/hosts/jvm/invs_endive_point.vs` with `bin/vs
  compile`, or takes INVS_ENDIVE_WASM). 10:37 AM ET, load 27: 1 test, 8 assertions, 0 failures; fib `196418\n` exit 0
  (miss 9,724 ms, hit 3,653 ms), mini.core `:mini.core/ok\n` exit 0 (miss 4,941 ms, hit 2,335 ms), both
  `run.endive.$gen.CompiledMachine`; a narrow grant refused in VS. Receipt: receipts/invs-endive/invs-endive-test.txt.

## Track A — -O2: memory.size caching (11:00 AM ET) — correct, no win

`-O2` = `-O`, then `cache-memory-size`: within a region, the first `memory.size` becomes `memory.size; local.tee $c`
(a fresh i32 local) and later ones `local.get $c`. Correct on a shared memory: reusing a read is the interleaving in
which no other thread ran between the two reads, which is legal only if this thread does nothing in between that
synchronises or grows. So the cache dies at memory.grow, at every 0xFE atomic, and at every call that may grow or
synchronise. Those are call_indirect, call_ref, imports, and defined functions not proven `sync-free` (an interprocedural
greatest fixpoint: no grow, no atomics, no indirect calls, no imports, only sync-free callees). Loops are entered with
the cache dead (nothing is carried round a back edge, so a wait on growth still sees it). Reuse needs dominance:
arms start from the state at entry, `else` restarts from the if's entry, and after `end` the cache lives only if it
lived at entry and nothing inside killed it.

Result (receipts/track-a/passes-O2.txt, load 18.9–19.6, n=9 alternating id/-O/-O2):
- Static reach is tiny: **94 of 9,594 sites** reused (fib and mini.core alike). Nearly every call reaches the
  allocator's memory.grow or an import, so in practice the bounds checks are separated by cache-killing calls.
- Precompiled whole-process run, median (spread): fib id 130 (62–169) · -O 131 (66–163) · -O2 143 (97–185) ms;
  mini.core id 72 (42–102) · -O 72 (49–265) · -O2 80 (34–105) ms. **No win; the differences are noise.** An empty
  module's process costs 17–39 ms on this box, so fib's own compute is about 60 ms and whole-process timing cannot
  resolve a change of a few ms.
- wasmtime compile median: fib 1,190 / 1,206 / 1,032 ms, mini 1,340 / 1,142 / 1,168 ms (id / -O / -O2), within noise.
- Both -O2 modules validate and give identical output (196418 / :mini.core/ok, exit 0).

Next target: the COLD path. One fib execution through this backend costs parse ≈1.5 s plus emit 2–5 s (-O2 adds
≈1–2 s for the analysis) plus host compile ≈1.2 s, against ≈0.1 s of run. Run-time passes cannot move the total; cutting
emit (one pass over primitive arrays instead of persistent vectors of [op operands]) and caching the emitted module
by input sha256 (as the JIT's tier-2 cache does) can. The guest profiler (`wasmtime run --profile=guest`) writes no
profile for these legs: they end in proc_exit before it is written, and `perf` is not on the box. So any later
run-time pass needs an in-process harness first.

## Startup pre-cache (regression found and restored, 2026-11-30 ~11:20 AM ET)

John, 11:04 AM ET: "We're supposed to be precompiling and pre caching endive for super fast start up … Running should always cause a pre-cache event too."

What regressed on this branch, with evidence:
- **54e4c7dee0** (the carry of the endive point from claude/bazel-w7-invs-runner @ a6b4f236b5): a6b4f236b5 predates **f619db71d9** (normalize-artifact: the endive JIT artifact made byte-deterministic before it is stored), so the carry dropped it; `git merge-base --is-ancestor f619db71d9 b9b93df0b1` is false and `normalize-artifact` is absent at b9b93df0b1. The tier-2 cache itself (miss compiles + records, hit loads) was intact: W7 42bd003124 hits 2109/1658 ms, b9b93df0b1 hits 1556/1780 ms (mini.core, same box, 11:10 AM ET). Restored in 538b6f8efe: two misses into separate caches give cas digest 1be9ca46…, the digest f619db71d9 recorded.
- **a94585e6ba** (Track A backend): introduced the wasm path with no cache at all — every run re-parsed, re-emitted and re-compiled (~4-14 s). Restored in 95e3ae11ac: vs.host.endive-wasm-run keys `<sha256>.wasm`/`.cwasm` by input sha256 + backend-version + level + wasmtime version/flags, default-on ($VS_ENDIVE_WASM_CACHE, else XDG cache); the first run populates, later runs deserialize.
- Every host alias also compiled its Clojure namespaces from source at every start (2.1-3.1 s for the Track A runner). Now each launches through vs.host.boot: the first run compiles them into src/hosts/jvm/.work/classes (the pre-cache event), later runs load the class files.

| fib -O, wall median per run, n=9 alternating | round 1 (load 13.7-15.7) | round 2 (load ~15-17) | round 3, final code |
|---|---|---|---|
| before (source + no module cache) | 4101 ms | 9796 ms | 7856 ms |
| module cache hit, source ns | 1799 ms | 4320 ms | 3595 ms |
| after (class pre-cache + module cache hit) | 1275 ms | 2924 ms | 2035 ms |
| floor: `clojure -M -e` (nothing of ours) | — | 1449 ms | 1104 ms |

The box got busier between rounds (concurrent cc1 builds), so compare within a column; after is 3.2-3.9x faster than before and ~0.6-1.5 s above the bare JVM+Clojure floor.

Receipts: receipts/track-a/startup-precache.txt. The remaining ~1.1 s is JVM + Clojure runtime start (`clojure -M -e nil` 0.55 s) plus the 0.2 s run; AppCDS needs the host classes in a jar (it refuses non-empty classpath directories) — the next startup target.

## Host jar + JDK 25 AOT cache (2026-11-30 ~11:55 AM ET)

vs.host.boot now fills three caches, each on the first run that finds it missing or stale: classes (.work/classes),
the host jar (.work/host/host.jar, first on the classpath) and a JDK AOT cache per alias (.work/host/<alias>.aot,
trained by a child JVM with -XX:AOTCacheOutput over the classpath's leading run of jars, stamped with the JVM
version, classpath, jar size/time and options). The JVM refuses a non-empty directory inside the archived classpath,
so src/ became the local dep vs/host-src (src/deps.edn), which tools.deps places after the Maven jars; spec.alpha,
core.specs.alpha and run.endive/log are named so they land inside the archived run.

| wall median, n=9 alternating, load 9-34 | before (a80e7d2254, class dir) | after (25830c70fe, jar + AOT) |
|---|---|---|
| fib -O via endive-wasm-run (module cache hit) | 813 ms | 591 ms |
| mini.core via endive-jit (JIT cache hit) | 702 ms | 405 ms |
| floor: `clojure -M -e` (no AOT) | 508 ms | 508 ms |

A cached run is now at or below the bare JVM + Clojure floor (the AOT cache also covers clojure.core's own loading).
Cost: first-run training 1.8-2.2 s; 25-27 MB per alias cache. Repacking host.jar (any alias compiling a namespace)
makes the other aliases retrain once on their next run. Receipts: receipts/track-a/startup-aot.txt.

## Endive parse (2026-11-30 ~12:55 PM ET)

Endive's public API (run.endive.wasm.Parser/builder) gives two knobs: withValidation and includeSectionId.
Validation is ~70% of a warm parse. Section filtering only works with validation off (with it on, a parse of
sections 1,2,3,10 fails "unknown global 58"), and even unvalidated endive checks the function and code counts
agree. There is no lazy body decoding in the API, so "parse only the code section" is done by framing: parse-chunked
reads the function section itself and decodes the code section in k byte-balanced pieces, each wrapped as a tiny
module and parsed in parallel with validation off. Every variant's -O1 bytes equal the default parse's (checked
per run by the harness).

| fib.wasm (1.84 MB), in-process harness, 10 runs rotated | default | novalidate | fast (1,2,3,10, novalidate) | chunked (k=8) |
|---|---|---|---|---|
| warm median of run medians | 817 ms | 254 ms | 228 ms | 123 ms |
| cold, first in the process | 1604-2023 ms | 862-1083 ms | 956-1314 ms | 896-1016 ms |

Cold, the first parse is mostly class loading and interpretation of endive's decoder, so the win there is ~2x, not
6x. A parsed module is reused across levels by emit-parsed (the harness emits O0/O1/O2 from one parse). The cached
path never parses: a hit maps the .cwasm (key = sha256 of the input, now found via a size+mtime index).

endive-wasm-run's miss path now uses emit-fast (parse-chunked over the processors, falling back to the whole
validated parse; wasmtime validates the emitted module at compile). Bytes are identical at O0/O1/O2 on fib and
mini-core. n=9 alternating, load 17-19: parse 1140 -> 672 ms, but emit 515 -> 624 and compile 797 -> 946 (the
JIT and allocator pay later what the single-threaded parse warmed), so wall median 3328 -> 3296 ms (mean 3832 -> 3398).
Receipts: receipts/track-a/cold/parse-variants.txt, receipts/track-a/cold/miss-path.txt.

## Cached-run gap (2026-11-30 ~12:45 PM ET)

Trace of a hit (VS_BOOT_TRACE=1): ~0.6-0.8 s is process start (clojure script + JVM) before boot's main; then boot's
cache checks, the input's sha256 (54 ms cold), libwasmtime load + engine (~90-125 ms cold), read + deserialize and
the run. Changes: boot takes a fast path when the jar, classes and AOT stamp are fresh (cheap stamp, no
ManagementFactory; the AOT path comes from -Dvs.host.aot); the input's sha is found by a size+mtime index; the
.cwasm is mapped by wasmtime_module_deserialize_file; the engine is made on a future while the key is found.

| fib -O module-cache hit, wall, n=9 alternating B A N, load 16-20 | median |
|---|---|
| B before (083dd75d04) | 1431 ms |
| A after (59fd86af66 + 2ddac23252) | 1240 ms |
| N floor: `clojure -M -e` (no AOT, nothing of ours) | 1244 ms |

A cached run is now at the bare `clojure -M -e` floor under the same load. What remains is the JVM + clojure CLI
start itself; the next lever is launching java directly from a cached classpath file instead of the clojure script.
Receipts: receipts/track-a/startup-gap.txt.

## Launch file, workload-trained AOT cache, C1 only (2026-11-30 ~1:35 PM ET)

Three changes on the cached path. (1) Each alias gets a launch file, .work/host/<alias>.args: the JVM's own command
(options, classpath, `clojure.main -m vs.host.boot <target>`) written by any run through the clojure script that
finds it missing or stale, stamped with deps.edn's and src/deps.edn's size and time. `java @.work/host/<alias>.args
[args]` (from src/hosts/jvm) starts the alias without the script. A run launched from a stale file goes back through the
clojure script, which writes a new one. (2) AOT training runs the target's `aot-train` workload when it has one;
endive-wasm-run's does a miss and then a hit over a minimal module in a temporary directory. Classes loaded outside
the cache on a fib hit drop from 740 to ~300, ~200 of them FFM's generated downcall classes. (3) :endive-wasm-run runs
C1 only (-XX:TieredStopAtLevel=1): the program runs in wasmtime, and the JVM's part is one short burst.

| fib -O cache hit, wall, n=9 alternating, load 15-16 | median |
|---|---|
| B: db23085538 via `clojure -M:endive-wasm-run` | 1164 ms |
| J: `java @.work/host/endive-wasm-run.args` | 787 ms |
| C: new tree via `clojure -M:endive-wasm-run` | 816 ms |
| N: floor, `clojure -M -e` | 1239 ms |

The launch file itself is worth ~30 ms (J vs C); most of the gain is the workload-trained cache and C1. Receipts:
receipts/track-a/startup-launch.txt.

## Why emit and compile slowed after the parallel parse

Diagnosed with n=7 alternating runs of whole vs chunked parse under four JVM settings (receipts/track-a/cold/jit-diag.txt).
GC is not the cause: both modes make 4 young pauses totaling ~140 ms. A bigger young gen does not help, and fewer
compiler threads hurt. C1 only fixes it (chunked parse 515 -> 241 ms median, emit 532 -> 374), which points at
tiered compilation: likely the tier-3 profiling counters the 8 parse threads share, and the C2 queue they fill
while emit and compile run. Not isolated further.

| fib -O cache miss, n=9 alternating, load 15-28, medians | parse | emit | compile | wall |
|---|---|---|---|---|
| B: db23085538 (emit-fast, tiered) | 865 | 1048 | 1481 | 4908 ms |
| J: launch file, C1 only | 464 | 844 | 1228 | 3920 ms |
| C: clojure script, C1 only | 447 | 787 | 1276 | 3810 ms |

The cache-miss wall drops by about 1 s (20%). Receipts: receipts/track-a/cold/miss-path-c1.txt.

## FFM classes per start, wasmtime compile settings (2026-11-30 ~2:10 PM ET)

Each C signature had its own FFM downcall handle, and invokeWithArguments built an adapter for each. Together they
made the JVM generate ~200 classes per start (189 LambdaForms and 12 downcall stubs) that the AOT cache does not
hold, even after training on a real run. Every binding now goes through one handle, (fn address, long x 10) -> long.
That is sound on the SysV x86-64 ABI (and AAPCS64): the callee reads only the registers and stack slots it declares,
and the caller pops the stack. Generated classes drop to 57 LambdaForms and 1 stub.

| fib -O cache hit via the launch file, n=9 alternating, load ~18, medians | B 1f80babd3b | A 19d787eab4 |
|---|---|---|
| wall | 428 ms | 331 ms |
| prepare (key, engine, deserialize) | 62 | 36 |
| run (instantiate + fib) | 82 | 50 |

Receipts: receipts/track-a/ffm-classes.txt.

wasmtime compile on a miss (fib -O, --no-cache, n=9 alternating over five settings, load 15-26). The settings come
from -Dvs.wasmtime.compile and join the cache key when set:

| setting | compile | run | wall |
|---|---|---|---|
| default (Cranelift, opt speed, parallel) | 820 | 63 | 2645 |
| opt=none | 700 | 97 | 2656 |
| regalloc=single-pass | 660 | 160 | 3099 |
| opt=none + single-pass | 586 | 181 | 2934 |
| parallel=n | 965 | 133 | 3349 |

Winch can't run these legs: wasmtime refuses it with exceptions on, and the emitted modules use exception handling.
The pooling allocator refuses their shared memory. The defaults stay. The cheaper Cranelift settings save 120-230 ms
of compile, but the code runs 1.5-3x slower, and a cached run runs that code every time. Receipts:
receipts/track-a/cold/wasmtime-settings.txt.

## Emit and parse on a miss; FFM guard; JDK paths in training (2026-11-30 ~2:35 PM ET)

Emit. A JFR profile of a cold miss put most of the emitter's time in the -O rules: a Clojure set lookup per
instruction (hasheq of the OpCode enum), closures allocated on every rewrite call, and boxing. emit-parsed also
took two SHA-256 digests of the 1.8 MB module per miss (~35 of 434 samples). Fixes:
- an op-class bit table by ordinal, with an early exit when no rule can end on the op
- macros instead of the closures
- no digests in emit-parsed (the endive-wasm CLI receipt keeps them)
- function bodies emitted in parallel runs balanced by instruction count, each with its own scratch streams, then
  concatenated (vs.endive.emit.threads, default the processor count; fewer than 256 functions stay on one thread)

Bytes are identical at O0/O1/O2 on fib and mini-core with 1 and 8 threads.

Parse. The type/import parse now runs alongside the code pieces. Piece counts from 4 to 32 measure the same under C1.
What remains is endive's decoder running cold, which JDK 25's AOT cache does not precompile.

| fib -O cache miss via the launch file, n=9 alternating, load 16-17, medians | parse | emit | compile | wall |
|---|---|---|---|---|
| B 55433d5422 | 167 | 320 | 512 | 1391 ms |
| A | 163 | 101 | 448 | 1153 ms |

FFM guard. The shared downcall handle refuses at first use any platform other than SysV x86-64 or AAPCS64
(Linux/macOS on x86-64 or aarch64). defc refuses at compile time:
- float, double or struct parameters and results
- narrow parameters that would be passed on the stack (Apple arm64 packs them)

bool and byte parameters are passed zero-extended. Checked with -Dos.arch=riscv64, -Dos.name=Windows and four defc
forms (receipts/track-a/ffm-guard.txt).

JDK paths in training. Two things every run does were missing from the AOT training: Clojure's load reads a
source's time through a file: URL connection (MIME table and date formats, ~50 classes), and System/exit logs
through System.Logger (~20). Training now takes both paths. Classes loaded outside the cache on a hit drop from 168
to 97; the 57 FFM LambdaForms left are hidden classes JDK 25 cannot archive. fib hit via the launch file, n=9
alternating, load ~24: 910 -> 792 ms median (receipts/track-a/hit-jdk-paths.txt). Receipts:
receipts/track-a/cold/miss-emit-parallel.txt.

## wasmtime compile on a miss: incremental cache, wasmtime's module cache, splitting (2026-11-30 ~2:25 PM ET)

- **Cranelift incremental cache (per function):** in wasmtime 45 it is `Config::enable_incremental_compilation(CacheStore)`,
  Rust only. The C API has only `wasmtime_config_cache_config_load` (whole-module), and the CLI has no switch for it.
  Using it needs our own libwasmtime build with a small Rust shim exporting a file-backed CacheStore. That is a QUESTION, not done.
  The payoff, measured with `vs.host.endive-wasm-split` (receipts/track-a/cold/split-probe.txt):
  - fib and mini-core emit 9994/9996 bodies, and 9971 are byte-identical at the same index. The toolchain keeps a fixed
    function index space and stubs unused functions.
  - A per-function cache would recompile 23-25 bodies (2.5% of the bytes): 236-261 ms vs 593-670 ms whole, at load 26-30.
    That is about 2.5x on a different program and about 2.7-2.9x on a one-function edit.
  - Floor: 67-133 ms of per-module cost.
- **wasmtime's module cache vs ours** (new opt-in `-Dvs.wasmtime.compile=cache=<toml>`; receipts/track-a/cold/wasmtime-cache.txt):
  - Its key is the emitted bytes, so its hit still reads, parses and emits the leg: 1348 ms median vs our hit 638 ms.
  - On a miss it only writes a second, 3.3 MB zstd copy (2638 vs 2240 ms, within noise at load 9-21).
  - It stays off. Ours covers it, with no double work.
- **Splitting cold bulk out:** static reach (exports, start, direct calls, ref.func, element functions once call_indirect is
  reached) covers 4083 of 9994 functions but 98.5% of the code bytes. The unreached functions are 4-byte stubs.
  `:reached-only` compiles in 90-100% of the whole module's time, so a static hot/cold split buys nothing.
  A dynamic (profiled) split would need:
  - a prior run's profile;
  - a cross-module call scheme (cold functions behind patched table slots, plus shared memory, globals, tags and tables
    imported);
  - a backend-version bump.

  Its only win is the same case the per-function cache covers better (a changed module with a known hot set), so it was
  not prototyped.

## Runner-neutral only: wasmtime-only tuning removed (2026-11-30 ~2:50 PM ET)

John (2:31 and 2:32 PM): wasmtime is one of many runners we target, including our own, so speed work stays runner-neutral.
This commit removes:
- the `-Dvs.wasmtime.compile` switch: `compile-settings`, `engine-key`, the strategy, opt, regalloc, parallel and pooling
  settings, the `cache=<toml>` option and the Winch guard;
- the wasmtime C bindings that only it used.

The module cache key is the one an unset switch always gave (engine-flags), so existing cache entries stay valid.
The wasmtime runner path, the shared FFM handle and its guard, and our module cache stay.
`vs.host.endive-wasm-split` keeps only its runner-neutral analysis (static reach, and bodies shared with another module
via `--changed-vs`); its wasmtime compile timings are gone. The receipts cold/wasmtime-settings.txt, cold/wasmtime-cache.txt
and cold/split-probe.txt record what those switches measured, as history.
The custom libwasmtime build (Cranelift incremental cache) was declined and never started.

## Per-function compile cache on endive's JIT: QUESTION (2026-11-30 ~2:45 PM ET)

`vs.host.endive-jit-reuse` (receipts/track-a/cold/endive-jit-reuse.txt) checks what endive 1.2.0's public API allows.
- **Reuse is there.** fib and mini-core share 9971 of 9996 leg bodies. With one function per class, 10058 of 10109
  generated class files are byte-identical.
- **endive can't compile part of a module.** Its Cache is whole-module, keyed by the module digest, and stores a
  private jar. The only partial-compile knob, withInterpretedFunctions, saves little: 1000 or 3000 functions
  interpreted still take 1.6-1.7 s against a 1.1-2.4 s full compile. With the 9971 shared functions marked it fails,
  because CompiledMachine.<init> grows past the JVM's 64 KB method limit.
- **Today:** n=9 medians at load 15-17 are fib cold 1898 ms vs hit 288 ms, and mini-core cold 2066 ms vs hit 257 ms.
  A different program or an edited one is a full cold compile.
- **What a per-function cache needs:** either splicing cached class files into endive's private blob, relying on its
  internal generated-class layout, or a change in endive. Both are outside the public API, so this is a QUESTION and
  nothing was built. The real one-function VS edit measurement waits on the answer: with no per-function cache an
  edit is a full miss (the cold numbers above).

## Our endive build: a per-function compile cache in endive's JIT (2026-11-30 ~3:25 PM ET)

This answers the QUESTION above. John (2:52 PM): "Patch endive in our own build".

**The build.** `src/hosts/jvm/endive-patch/` holds a one-patch series over endive's `compiler` module at tag 1.2.0
(9e7aee0e). It also holds the built `compiler-1.2.0-vs-fncache.1.jar` and a README on how to rebuild it.

- `clojure -M:endive-patch prepare|build|check <dir>` (`vs.host.endive-patch`) does the build. It uses git, plus javac
  in process against the Maven Central runtime, wasm and asm jars. No Maven and no new toolchain.
- The jar is reproducible: `check` on a fresh `prepare` is byte-identical.
- runtime, wasm, wasi and log stay 1.2.0 from Maven Central.
- The §3.7 runtime identity (`{:id "endive" :version "1.2.0"}`) is unchanged.
- It is endive's own JIT and runner-neutral.

**The patch.** It adds `FunctionCache` and `Builder.withFunctionCache`. With a function cache, each FuncGroup class is
assembled from per-function units (one function's methods as a class file). Cached units are copied as they are;
the other functions are compiled and stored.

- A unit's key is a SHA-256 over:
  - the patch version;
  - the module context (types, imports, tables, tags, tail-call and object-ref facts);
  - the class layout;
  - the function's index, signature and method name;
  - its body;
  - the signatures of the functions it calls or references, and the types of the globals it touches.
- On top of the units:
  - A FuncGroup class is cached under its units' keys.
  - The body-free classes (main, MachineCall, dispatch, bridges, Shaded) are one layout bundle keyed by every
    function's signature. An edit that keeps every signature reuses it.
- `-Dendive.functionCache.verify=true` rebuilds everything and fails on any byte difference. It passed on fib, on
  fib's one-function edit and on mini-core after fib.

**Wiring.** `src/hosts/jvm/deps.edn` uses the patched jar for every endive alias. `vs.host.endive-jit/compile-factory`
keeps endive's whole-module Cache in front and puts the function cache (`vs.host.endive-fncache`) under it. That
cache is `~/.cache/vs-hosts/endive-fn` by default, `-Dvs.endive.fncache=<dir>|off` to change it, and writes on a
background thread. `:endive-jit`, `:endive-point` and `:run-endive` all use `compile-factory`.

Tests:
- invs-endive-test: 8/8.
- endive-jit-test: 15/15.
- build_jit_test.vs: pass.
- fib prints 196418.

**Numbers.** Compile ms, n=9 per cell, fresh JVM each run, stock and patched alternating. Load 6.6–12.3. Receipt:
[endive-fncache.txt](receipts/track-a/cold/endive-fncache.txt).

| cell | stock 1.2.0 | patched | delta |
|---|---|---|---|
| cold fib (nothing cached) | 1840 | 2518 | +36% |
| mini-core after fib (9971/9996 bodies shared) | 1776 | 2014 | +13% |
| fib after a one-function VS edit | 1930 | 1432 | −25% |
| fib again, whole-module cache missing, function cache full | 1769 | 938 | −46% |
| whole-module hit | 206 | 201 | same |

**What this says.**
- Emitting function bodies is not most of endive's compile time. The rest is:
  - building the body-free classes, about 350–800 ms for the main class;
  - defining and verifying about 10k methods' classes.
- So the function cache wins when the layout bundle is reused: an edit that keeps signatures (−25%), or a module seen
  before whose blob is gone (−46%).
- It loses on a new function set: cold (+36%) and mini after fib (+13%). Those runs pay the unit-per-function path
  (per-function class writers, keys, reads and copies) and still rebuild the layout classes.
- Disk: one fib fills 9996 files, 18.5 MB of bytes and 52 MB on disk.

**Next.**
- Pack a group's units into one file. That cuts the file count and the disk size about 3×.
- Build units for a fully missed group in one pass instead of one class writer per function.
- Profile the mini-after-fib path.

**Default off (2026-11-30 3:30 PM ET).** The function cache is now opt-in: `-Dvs.endive.fncache=on` (for
`~/.cache/vs-hosts/endive-fn`) or `=<dir>`. It stays off until it is at most stock on cold and on a new program, and
better on an edit and on a module seen before. The patched compiler jar stays wired; with no function cache it runs
endive's stock compile path.

## Function cache v3: packed records, one-pass misses, lineage edits, manifests (2026-11-30 ~5:05 PM ET)

The endive build is now 1.2.0-vs-fncache.3, patches 0001–0003. See endive-patch/README.md.

- **0002** defines each FuncGroup class once. Stock defines it in a temporary loader and then again. It also memoizes
  the call_indirect type matches. Neither changes a generated byte: fib's and mini's blobs are identical to stock's,
  except the Shaded class, which is copied from the compiler jar's own classes.
- **0003** stores one deflated record per FuncGroup class instead of one file per function.
  - A missed group compiles in one pass, as stock does.
  - A group whose lineage record shares at least half its function keys is that class with only the changed
    functions recompiled. ASM's constant-pool copy keeps the unchanged methods as bytes.
  - The body-less classes are a layout bundle, keyed by signatures.
  - A module seen before reads a manifest (by module digest) and computes no keys.
  - Storing runs after the compile, on the host's writer thread.
- **Host.** The cache is LRU-pruned to 64 MB and still off by default.

**Disk.** One fib compile stores 4 files, 2.1 MB. fib, fib_edit and mini together store 9 files, 5.3 MB. Before
this, one fib took 9996 files and 52 MB.

**Numbers** (compile ms, n=9 alternating, load 4.5–95 because other agents' builds were running). Receipt:
[endive-fncache-v3.txt](receipts/track-a/cold/endive-fncache-v3.txt).

| cell | stock 1.2.0 | patched (cache on) | delta |
|---|---|---|---|
| cold fib | 4779 | 4078 | −14% |
| mini-core after fib (new program) | 5784 | 2975 | −48% |
| fib after a one-function edit | 4318 | 1987 | −53% |
| fib seen before, whole-module cache missing | 5491 | 1036 | −81% |
| whole-module hit | 619 | 592 | −4% |

In the two quiet rounds (load 4.5–7.7), stock → patched:

| cell | stock | patched |
|---|---|---|
| cold | 1866, 2177 | 2124, 1845 |
| mini | 1973, 2359 | 1317, 1796 |
| edit | 2156, 1917 | 944, 1130 |
| seen | 1944, 2200 | 502, 507 |

Cold is the one cell that is not clearly settled: a quiet re-measure follows before the default flips.

## Function cache v4: parallel emission, body-less classes off the critical path; default ON (2026-11-30 ~6:25 PM ET)

The endive build is now 1.2.0-vs-fncache.4, patches 0001–0004 (endive-patch/README.md).

**Profile** (cold fib, `-Dendive.compile.trace=true`, JDK 21, load 15–25): FuncGroup emission 1.7–2.6 s; the main
class 0.6–1.1 s, nearly all call_indirect dispatch; the whole-module blob jar 0.27–0.49 s (deflate); defining and
verifying the classes 0.34–0.45 s; analyzer and Shaded ~0.1 s each.

**0004** (real work removed or overlapped, no change to what runs):
- FuncGroup classes are emitted on up to availableProcessors threads into their own collectors and then put in
  chunk order. With this on, the default is 2048 functions per class (fib: 5 FuncGroups instead of 1). An explicit
  `withMaxFunctionsPerClass` is kept. At the same functions per class, the classes are byte-identical to one-thread
  emission (checked on fib). vs stock 1.2.0, only Shaded differs, as before.
- MachineCall and the main class (with their dispatch chunks) are emitted on a second thread during the FuncGroups.
  The result is used only if the layout (functions per class, interpreted set, bridges) did not change; otherwise
  it is emitted again, serially.
- call_indirect targets are computed once per type, testing each function type index once.
- The blob is deflated at BEST_SPEED: about 4x faster, 1.86 MB either way.
- Switches: `-Dendive.compiler.parallel=false` turns all of this off; `-Dendive.compile.trace=true` prints the phases.

**Numbers** (compile ms, n=9 alternating, fresh JVM, JDK 25.0.5.1, load 18–104 from other lanes). Receipt:
[endive-fncache-v4.txt](receipts/track-a/cold/endive-fncache-v4.txt).

| cell | stock 1.2.0 | patched | delta | CPU ms stock / patched |
|---|---|---|---|---|
| cold fib (cache on, empty) | 2855 | 1803 | −37% | 6290 / 5330 |
| cold fib, function cache off | 3141 | 1656 | −47% | 6140 / 4690 |
| mini-core after fib (new program) | 3042 | 1364 | −55% | 5820 / 3660 |
| fib after a one-function edit | 3343 | 1167 | −65% | 6020 / 2310 |
| fib seen before, whole-module cache missing | 3238 | 518 | −84% | 5790 / 680 |
| whole-module hit | 427 | 334 | −22% | 460 / 420 |

Patched is ahead in every round of every cell except the blob hit (5 of 9). Disk: one fib compile stores 12 files,
2.1 MB. run-ms is about the same (the cold run with the cache on and the mini run are ~70–115 ms slower: the
deferred store's key hashing runs on the writer thread during the run).

**Gate held → default ON.** `vs.host.endive-fncache/default-on?` is true: `~/.cache/vs-hosts/endive-fn`, pruned
to 64 MB; `-Dvs.endive.fncache=off` turns it off. Checks at fncache.4:
- endive-jit-test 15/15: cache off, on, and default.
- invs-endive-test 8/8: off, on (empty and warm dir), and default. One cache-on run at load 88–150 had 5
  failures that did not reproduce at load 16.
- build_jit_test.vs pass: off, on, and default.
- Verify mode passed on fib cold, fib cached, fib_edit after fib and mini after fib.
- `endive-patch check` PASS on a fresh prepare.

**Gaps.**
- Class define/verify (~0.4 s) is still serial on the compile thread.
- Cold with the cache on is ~150 ms behind cold with it off: lookups plus the store thread.
- The deferred store competes with the run.
- Parallel emission gives nothing on a 1-CPU host; there it is serial, at the same cost as before.

## Round 2: fncache.5 (Nov 30, 2026)

What changed:
- **libwasmtime without VS_WASMTIME_LIB** (2c66fec407). The jvm host looks in VS_WASMTIME_LIB, then `$WASMTIME_C_API/lib`,
  then `~/.cache/vs-hosts/wasmtime-v45.0.1-x86_64-linux-c-api`, then the old `.work/jvm-host` copy. If none has it, the
  host downloads the pinned C API once (sha256 checked) into the cache. invs-endive-test passes again with no env setting.
- **invs-endive-test failures at high load: no race found.** See `receipts/track-a/cold/invs-load-investigation.txt`.
  These all passed: a CPU burner, six concurrent writers to one cache dir, and stores that land late and out of order with
  verify mode on. The test has no timeouts of its own. The one early stop we captured was the kernel OOM killer
  (box 16 GB, no swap, other lanes' cc1 builds). The 5:41 PM failure itself predates the kernel log, so its cause is unproven.
- **Class verification off the compile path** (patch 0005, lazy linking). Generated classes are defined at compile time
  but verified on first use. `-Dendive.compiler.lazyLink=false` restores eager verification.
  - Tried and dropped: defining FuncGroup classes in parallel with a parallel-capable loader. Total verify CPU went up
    and the critical path did not shrink.
- **Cache store off the critical path.** The store already ran on the host writer thread after the compile. In 0005 its
  key hashing runs on that thread alone instead of a parallel stream, so it takes at most one core from the program.
  - We did not lower the thread's priority, because Java thread priorities are ignored on Linux.

n=9 vs stock, alternating, fresh JVMs, load 13-78
(`receipts/track-a/cold/endive-fncache-v5.txt`):

| case | compile-ms stock | compile-ms patched | change | compile+run stock | compile+run patched | change | won (compile / total) |
|---|---|---|---|---|---|---|---|
| cold | 2817 | 1765 | -37% | 3588 | 2710 | -24% | 9/9, 9/9 |
| cold, cache off | 2774 | 1587 | -43% | 3647 | 2484 | -32% | 9/9, 9/9 |
| mini after fib | 2706 | 1249 | -54% | 3291 | 1894 | -42% | 9/9, 9/9 |
| one-function edit | 3303 | 1032 | -69% | 3986 | 1865 | -53% | 9/9, 8/9 |
| seen, blob gone | 2956 | 471 | -84% | 3734 | 1432 | -62% | 9/9, 9/9 |
| blob hit | 401 | 194 | -52% | 1245 | 961 | -23% | 9/9, 9/9 |

Blob hit went from 5/9 wins in v4 to 9/9 in v5, because lazy linking skips verifying classes the run never touches.

Tests, with defaults (cache on, lazy on):
- endive-jit-test: 15/15
- invs-endive-test: 8/8
- build_jit_test.vs: pass
- verify mode: fib cold, fib cached, fib_edit and mini all pass

Gaps:
- Cold with the cache on is still slower than with it off (1765 vs 1587 ms), because of the store and key hashing.
- Part of the compile win moves into run-ms, which is why the compile+run column is shown.
- Parallel emission gives nothing on a 1-CPU machine.

**Default OFF again (Nov 30, 2026, ~8:05 PM ET).** The coordinator ruled that the cache stays off by default until a cold
compile with it on is within 5% of one with it off at n=9. With fncache.5 the gap is 1765 vs 1587 ms (+11%).
`-Dvs.endive.fncache=on` (or a directory) still turns it on.

## Round 3: cold with the cache on vs off; fncache.6 and fncache.7 (Nov 30, 2026)

- **fncache.6** (patch 0006):
  - Function keys hash the same fields as varints, with operands read in place and one SHA-256 reused per thread. On
    fib the store's key hashing went from about 350 ms to about 210 ms.
  - The host holds the cache's work (store, pruning, LRU touches) until the compile returns (`compiled!`), so none of
    it runs beside the compile. `-Dvs.endive.fncache.store=exit|now` are the other modes.
  - Holding the store until exit (`=exit`) was measured: compile+run+flush was about 0.5 s worse than storing beside
    the program, so it is not the default.
- **The gap was mostly noise.** The trace shows the cache's own compile-time work on cold fib is 5-20 ms. Across three
  n=9 runs, fncache.6's cache-on vs cache-off cold went +25% (fixed cell order), -12% and +6.6%. The rounds driver
  now runs the cells in reverse order on even rounds, so cold no longer always runs before cold-off.
- **fncache.7** (patch 0007): 1024 functions per FuncGroup class instead of 2048, so fib makes 10 classes on 8 cores
  instead of 5. Cold compile is 9% faster and compile+run 8% faster (`receipts/track-a/cold/group-size.txt`).
- **Gate held for fncache.7** at n=9 (`receipts/track-a/cold/endive-fncache-v7.txt`, load 19-99): cache-on cold
  1971 ms vs cache-off 2355 ms. **Default ON again** under the coordinator's 5% rule.

| case | compile-ms stock | compile-ms fncache.7 | change | compile+run stock | compile+run fncache.7 | change |
|---|---|---|---|---|---|---|
| cold | 4950 | 1971 | -60% | 5979 | 3172 | -47% |
| cold, cache off | 5043 | 2355 | -53% | 6371 | 3798 | -40% |
| mini after fib | 5431 | 2200 | -59% | 6455 | 3354 | -48% |
| one-function edit | 5483 | 1331 | -76% | 6722 | 2919 | -57% |
| seen, blob gone | 5741 | 799 | -86% | 7002 | 2450 | -65% |
| blob hit | 592 | 440 | -26% | 2342 | 2154 | -8% |

The box was busier than in round 2 (stock cold 4950 ms vs 2817 ms then), so compare the columns within this table.

Named tests: endive-fncache-test (new, 23 assertions) and endive-jit-test 15/15, both with the cache on and off.
invs-endive-test 8/8 and build_jit_test.vs pass.

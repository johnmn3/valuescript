# endive JIT speed — lane cohost, branch `claude/perf-endive-jit` (cut from 3bfc095ecd)

Redirect: John, 2026-11-30 9:57 AM ET ("make JIT go fast"); 9:59 ("We have a JVM"); 10:06 (JVM only
bootstraps; long-term target is a wasm-emitting JIT backend for endive).

## Where endive lives

- Maven Central `run.endive:{wasm,runtime,compiler,wasi,log}` 1.2.0 (pinned; 1.3.0 is the latest release).
  The POM's scm is `github.com/bytecodealliance/endive` (Apache-2.0), "a fork of Chicory by Dylibso".
- In this repo: patch overlays of endive sources already exist under `spike/chicory-selfhost/endive-patches*`
  (runtime Instance/OpcodeImpl/MemoryDefaults, wasm Parser/WasmModule/Encoding, compiler Shaded) — the W0-C
  spike's. No endive fork branch exists in johnmn3/valuescript. This lane changes NO endive code: the
  speedup below is a host-side choice of endive's own public API.
- The JVM point code (`hosts/jvm/src/vs/host/endive_{jit,point,bench}.clj`) was not on integration; 54e4c7dee0
  carries it unchanged from claude/bazel-w7-invs-runner @ a6b4f236b5.

## Machine / posture

Box `grok-bot-vm-524857728`, 8 vCPU Intel Xeon, OpenJDK 21.0.13.1, Clojure 1.12.0, endive 1.2.0. The bench
alias pins `-XX:ActiveProcessorCount=1 -XX:+UseSerialGC -Xss64m`. Box load was 15–60 from other lanes
throughout (each receipt line logs it). Command (cwd `hosts/jvm`):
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

`hosts/jvm/src/vs/host/endive_wasm.clj` (alias `:endive-wasm`): endive's frontend (`run.endive.wasm.Parser`)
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

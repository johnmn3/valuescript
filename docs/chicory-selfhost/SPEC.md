# Chicory self-hosting spike — Stage 2: SPEC

Lane: `spike/chicory-selfhost` (valuescript). Banked 2026-11-23. Builds on `SCOPE.md` (commit `c6c21b639`): every
"R<n>" below is a row of SCOPE §1(c), and every "§0.4" is the contract program.

Each decision below is made from evidence. A choice the evidence cannot settle goes to **Forks for the operator** at
the end; the spike does not build past those.

## D1 — Interpreter only

The runner is Chicory's `InterpreterMachine` (`runtime` + `wasm` 1.7.5) and nothing else.

Chicory's compilers can't be used:

- The runtime compiler generates JVM bytecode with ASM and defines it through a class loader at run time (the
  `compiler` module).
- A TeaVM image has no JVM, no bytecode loader and no dynamic class definition. cohost.cljc's adapter states it for
  this very fork: "TeaVM AOT has no dynamic class loading" (`src/cohost/hosts/teavm.clj`, ns docstring).
- The build-time compiler turns a known `.wasm` into Java classes before the build. That makes a compiled program,
  not a runner that loads programs, so it is outside this mission.

Moving on.

## D2 — Host functions through the programmatic API only

Every import is bound as a `com.dylibso.chicory.runtime.HostFunction(module, name, FunctionType, WasmFunctionHandle)`
inside an `ImportValues` builder. The following are excluded:

- The `annotations/*` modules (`@HostModule` + annotation processor).
- Chicory's `wasi` module: it imports `java.nio.file.*` / `java.nio.channels.*` (SCOPE §1(b)).
- Any reflection path.

The import check is structural (`Instance.java:570-602`: `functionType().equals(expectedType)`). Each binding
therefore states its exact `FunctionType`, copied from `p.wasm`'s import section (SCOPE §1(d)).

## D3 — WASI: what instantiation forces, nothing more

Instantiation forces all 21 `wasi_snapshot_preview1` imports to be bound with exact types
(`Instance.java:919-921`). The run of §0.4 calls five of them, and those five get behavior:

| import                                   | behavior                                                                                                                                             | parity with the contract run                           |
| ---------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------ |
| `fd_write(fd, iovs, iovs_len, nwritten)` | fd 1 and 2: gather the iovecs from guest memory, append the bytes to that fd's buffer, store the count; other fds → errno 8 (`EBADF`)                | wasmtime writes the bytes to the real fds              |
| `proc_exit(code)`                        | throw the runner's own `ProcExit(code)` (a plain `RuntimeException`, never a `WasmException`); it unwinds past every guest `try_table` (SCOPE §1(d)) | wasmtime ends the instance; guest code cannot catch it |
| `environ_sizes_get(count, size)`         | store 0, 0                                                                                                                                           | `wasmtime run` with no `--env` passes no variables     |
| `environ_get(env, buf)`                  | return 0, write nothing                                                                                                                              | same                                                   |
| `random_get(buf, len)`                   | fill from `java.security.SecureRandom` (`TSecureRandom` is in the fork classlib)                                                                     | random bytes                                           |

The other 16 are bound with their exact types. Each throws
`UnsupportedOperationException("wasi <name>: not provided by the spike runner")`. A program that needs one fails
loudly and by name; none returns a plausible errno that would steer the guest down a different path.

Two consequences:

- There are **no preopens**. The contract's `--dir "$PWD::/"` grants a directory the §0.4 program never opens. A
  program that probes preopens (`fd_prestat_get`) stops, named. See fork F5.
- Stdout is captured, not streamed. After `_start` returns or `ProcExit` unwinds, the runner prints fd 1's bytes, then
  fd 2's, then the exit line. This keeps the check exact and needs no console-encoding assumptions from the TeaVM host.

## D4 — Guest memory under TeaVM, and what "shared" means there

**Where the guest's bytes live.** The guest memory is Chicory's default `ByteBufferMemory` (`Instance.java:1005`):
an array of 64 KiB `ByteBuffer.allocate(PAGE_SIZE)` pages (`ByteBufferMemory.java:52-59`). In the TeaVM image those are
Java `byte[]`-backed buffers, i.e. WasmGC arrays in the host engine's GC heap. They are **not** in the runner's own
linear memory — the `env.memory` that TeaVM's WasmGC output imports (`WasmGCTarget.java:304-305`). The runner's linear
memory is not the guest's substrate at all.

**The default memory is not swapped.** `ByteArrayMemory` is unreachable unless named (R9), and naming it pulls in
`MethodHandles.byteArrayViewVarHandle`, which `TMethodHandles` lacks. A runner-written `Memory` would be a
reimplementation of Chicory's memory, not Chicory.

**What guest shared memory means here.** `p.wasm` declares `(memory 263 32768 shared)`. Chicory honors the flag by
creating a wait-state map (`ByteBufferMemory.java:63-67`) and implementing atomics over the pages. A TeaVM body has
exactly one thread (`plugin/spike/SyncOps.java:2-4`). So there is exactly one agent on the guest memory, and:

- every atomic RMW is trivially atomic;
- `atomic.fence` orders nothing that another agent could observe;
- the bytes cannot be shared with any other wasm thread or process — a WasmGC array is not a `SharedArrayBuffer`.

That is exact for a program that spawns no threads, which §0.4 does not: there is no thread-spawn import, and it runs 0
`memory.atomic.wait`/`notify` (SCOPE §1(d)). A `memory.atomic.wait` with no other agent could never be woken. It would
reach the plugin's async-kept `Object.waitImpl` (`StubPlugin.java:365-370`) and park forever. That is a documented
limit, not a spike target (fork F6).

**Fence (R1).** Chicory's fence implementation is `VarHandle.fullFence()`, resolved in static initializers
(`OpcodeImpl.java:906-939`, `ByteBufferMemory.java:33`). On a one-agent memory a no-op fence would be exact. Supplying
one, though, is a change to the sister's JDK surface or to Chicory, so the spike does not supply it (F1).

## D5 — How program bytes reach the runner: compiled-in resources

The runner reads `add.wasm` and `p.wasm` as class-path resources (`Runner.class.getResourceAsStream`). Those resources
are compiled into the image by the sister's own mechanism:

- `gen/spike/GenResources.java` → `spike.Resources`, chunked at 8,192 chars per literal (`:34`);
- answered at run time through `plugin/spike/ResourceHandler` / `ResourceUrls`.

This avoids a filesystem path whose existence inside a WasmGC body is unproven. A loaded module is parsed with
`Parser.parse(byte[])` (`Parser.java:235`), never `parse(Path)` (R10).

## D6 — Build route: a Java entry through the sister's TeaVM steps, unchanged

**The runner entry is Java.** `spike/chicory-selfhost/src/spike/chicory/Runner.java`, a `main(String[])` over
Chicory's API. It is not Clojure:

- The sister's `build.sh` wraps its TeaVM step in Clojure-only steps (AOT-compile a Clojure main, `:118-121`; record its
  `__init` loads on a stock JVM, step 4). A Clojure entry would pull the whole Clojure runtime into the image only to
  call a Java API. The sister's own Clojure images run to 27.4 MB (`driver/spike/Build.java`, comment on names: "12.3 MB
  of 27.4 MB").
- The thing under test — TeaVM compiling Chicory's classes against the fork classlib + stubs + plugin — is the same
  either way.
- With no Clojure in the image, every severe problem the build reports belongs to Chicory or the runner. Attribution
  needs no control build.

Java is the sister's input language. It is not JavaScript, and it is spike code, not VS product code.

**The build script.** `spike/chicory-selfhost/build-runner.sh` (bash) runs the sister's steps verbatim, reading the
sister from an atom.broker checkout at `8023e82ae`:

- 1b: the fork jars, the same `relocateJar` task list (`build.sh:84-95`) and `fork-classpath.sh`;
- 2: compile `stubs/` (including the `org/xml` legacy-mode pass) and `driver/` (`:102-114`);
- 5: `GenNsTable` → `spike.NsTable`, `GenResources` → `spike.Resources`, compile `plugin/` (`:185-190`);
- 6: `spike.Build <main> <out> true <OPT>` over the same `CP` order, with Chicory's two jars and the runner's classes
  in the app root (`:194`, `:238`), as `PREBUILT` places classes (`:123-131`);
- 7: copy `wasm-gc-runtime.js` and `run-gc.js` (`:242-243`).

It skips steps 3/4 (Clojure AOT, `INITS` recording): there is no Clojure. Defaults are kept: `OPT=2`, selective
desync, fast dependency analysis. GenNsTable's inits list is the runner's own `__init`-free entry (an empty namespace
set); if GenNsTable refuses that, the refusal is banked as a step-1 finding.

**Chicory is fetched, never vendored.** Maven Central `com/dylibso/chicory/{runtime,wasm}/1.7.5/*.jar`, checked
against sha256 values recorded on first fetch in `spike/chicory-selfhost/chicory.sha256`.

**Where it runs (level 0).** `node run-gc.js classes.wasm <mode>`, the sister's own run path (`run/run-gc.js:30,36`).
This is not the stock `wasmtime` CLI: per SCOPE §1(a) the sister's output cannot run there. That gap is fork F2, not a
spike step.

## D7 — The self-hosting proof, defined exactly

Artifacts:

- **R** — the runner image: `classes.wasm` (WasmGC) built by D6, plus the sister glue (`wasm-gc-runtime.js`,
  `run-gc.js`).
- **A** — `add.wasm`, assembled from `spike/chicory-selfhost/add.wat`:
  `(func (export "add") (param i32 i32) (result i32) local.get 0 local.get 1 i32.add)`.
- **P** — `p.wasm`, the §0.4 program, rebuilt from the source in SCOPE §0.4 by `bin/vs compile`.

Levels and their exact observable results:

| step        | who loads whom                                                                | invocation                              | counts as **ran** when                                                                                                                                                       |
| ----------- | ----------------------------------------------------------------------------- | --------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 1           | —                                                                             | `build-runner.sh`                       | `spike.Build` prints `severe 0` and exits 0, and `classes.wasm` exists                                                                                                       |
| 2           | host → R → A                                                                  | `node run-gc.js classes.wasm add`       | stdout line `add 42` (R calls A's `add(40, 2)`), exit 0                                                                                                                      |
| 3           | host → R → P                                                                  | `node run-gc.js classes.wasm vs p.wasm` | stdout exactly `add3 42\nkerr 7\n` then `exit 0`. That needs EH (`kerr` throws through `try_table`) and shared-memory atomics running in Chicory's interpreter, not stubbed. |
| 4 (stretch) | host → R → R′ → A, where R′ is R's own `classes.wasm` bytes loaded as a guest | `node run-gc.js classes.wasm nest`      | stdout `nest add 42`, produced by the outer R printing what the inner R′ wrote through its console import after R′ called A                                                  |

For step 4, the outer R must bind every import of R′ (`env.memory` plus the `teavmJso` / `wasm:js-string` / `teavm*`
surface, SCOPE R16) as Chicory host functions, in Java. Step 4 is attempted only if steps 1–3 are green.

## D8 — Performance expectation (a class, not a promise)

- **Level 1** (steps 2, 3): one interpretive layer. Chicory's interpreter is itself compiled code — TeaVM → WasmGC →
  the host engine's JIT — and it interprets the guest. Expect a large constant factor over `wasmtime run` (cranelift
  native code).
- **Level 2** (step 4): **interpreter-on-interpreter**. The inner Chicory's dispatch loop is itself interpreted by the
  outer one, so the two interpretive factors multiply, plus the cost of emulating the JS-object import surface in Java.

Numbers in `STATUS.md` are spike measurements on whatever box ran them, labelled as such, and are not extrapolated.

## D9 — Order, done-bars, kill rule

Steps 1 → 4 run in order; each must be green before the next is attempted.

**Step 1's build reports all its severe problems in one pass.** Each one is mapped to its SCOPE §1(c) row, or added as
a new row. If any severe problem remains, the census is banked in `STATUS.md` as the kill, with its discriminator, and
the spike stops. Nothing is stubbed, patched or configured around it (fork F1).

Defects tripped over in the sister or in Chicory are convicted with a miniature and a provenance line (tree, tool
versions, fresh repro), not fixed.

No VS emitter, link or program-shape change is made. The runner fits `p.wasm` as it stands.

## Forks for the operator

These cannot be decided from evidence, and the spike does not build past them.

- **F1 — JDK gaps on the interpreter's core path.** R1 (`VarHandle.fullFence`) and R3 (`DigestInputStream`) are
  reachable from any parse and any instantiation, and absent from the sister (SCOPE §1(c)). Supplying them is either:
  - a sister supplier change — two `stubs/` entries: a no-op `fullFence`, exact on a one-thread body; a pass-through
    `DigestInputStream` over the existing SHA-256 `TMessageDigest`; or
  - a Chicory change — a pluggable fence, and a digest-free parse.

  Neither is a spike step. Which owner takes them, if any, is the operator's call. If step 1 dies on these, this fork
  is what reopens it.
- **F2 — Where the runner runs.** The sister's output imports `teavmJso` / `wasm:js-string` / `teavm*` and is refused
  by the stock `wasmtime` CLI (`host/wasmtime_host.sh:8`). VS's shipped artifacts import WASI only and run under the
  stock CLI. The runner can therefore ship only with one of:
  - a JS host (Node + `wasm-gc-runtime.js`; allowed for the Node host by the 2026-10-12 ruling in valuescript
    `CLAUDE.md`);
  - the sister's C host over a custom-built wasmtime v50 C API (cargo feature `gc-copying`) — a Rust build, which the
    same ruling declines to pay for;
  - a sister mode that emits WASI-only output, which does not exist at `8023e82ae`.

  The spike uses Node (D6) and decides nothing about shipping.
- **F3 — Entry language.** D6 chooses a Java entry for the reasons given. A Clojure entry through `build.sh` unchanged
  is the alternative if the operator wants the sister's front door exercised end to end, at the cost of the Clojure
  runtime in R (and in R′ at level 2).
- **F4 — "A named form".** A linked VS program exports `_start` only, which runs every form in order
  (`scripts/vs-wasm-leg:107-109`). The spike checks a named form by its output under `_start`. A per-form entry would be
  a link change.
- **F5 — WASI beyond the minimum.** Preopens, file I/O, clocks and polling are bound-but-refusing (D3). A production
  runner needs them, backed by something a WasmGC body can reach — a filesystem the sister does not provide today, or
  more imports.
- **F6 — Threads.** VS programs that spawn wasm threads (`wasm-threads/`) cannot run in a one-thread TeaVM body (D4).

# Wave 7 PREP — JIT cache + JVM runner (close-out item 12)

Seat: teavm-driver. Branch `claude/bazel-w7-jvm-runner`, cut from integration `ae99ee3df7`.
PREP only: no wave gate is claimed; stream 1 lands.

Plan: docs/bazel-plan/IMPL-PLAN.md on toby/bazel-plan @ bd9325cd0a — §5 Wave 7 row W7-B, §3.7.

## Endive — where it comes from, how it runs

- **endive is `run.endive` 1.2.0 on Maven Central** (the Chicory successor; Bytecode Alliance). This tree already
  pins it: `spike/chicory-selfhost/build-runner.sh` fetches `run/endive/runtime/1.2.0` + `wasm/1.2.0`, and
  `spike/chicory-selfhost/pins.sha256` pins runtime `360c2eb1…` and wasm `3ec07534…` — the jars resolved here
  match those pins byte for byte. The JIT is `run.endive/compiler` 1.2.0 (sha256 `ee90979d…`), ASM 9.11.1.
- It is consumed the way it is normally consumed: as Maven deps, resolved by the Clojure CLI from
  `hosts/jvm/deps.edn` alias `:endive-jit` on Java 21. endive compiles each module to JVM bytecode on first use
  (`run.endive.compiler.MachineFactoryCompiler`) on whatever JVM it runs on — no per-platform build step.
  Never patched.

## What is here

- Merged `claude/bazel-w7-jar-caps @ 517c8f8e78` (1brc's packer + `META-INF/vs/caps.edn` reader), `--no-ff`.
  The caps manifest is consumed as packed; not rebuilt.
- `hosts/jvm/src/vs/host/endive_jit.clj` (`vs.host.endive-jit`) — the JVM runner:
  `clojure -M:endive-jit <jar> --cache <dir> [--leg s] [--policy caps] [--platform p] [--input s] [--receipt f]`.
  Reads the leg + its world from the jar's caps.edn; grant = world ∩ policy; an import outside the grant is
  refused naming the capability (exit 3); otherwise endive JIT-compiles through `MachineFactoryCompiler` with
  `withCache` — the runner's `run.endive.compiler.Cache` stores the compiled machine in the build-cas tier-2
  layout under the §3.7 key (module digest, runtime+version, platform, grant shape) as a §3.3 action key. A
  second run finds the key and endive loads the cached machine without compiling (`:hit`).
- `src/vs/toolchain/build_jit.vs` (`vs.toolchain.build-jit`) — the same key in VS (`jit-key`, `jit-action`,
  `grant-shape`, `endive-runtime`), `jar-leg` over 1brc's reader, `lookup` over build-cas, and `check-grant`
  (the runner's instantiation rule). No runtime of its own: the stand-in runtime is removed.
- Gate fixture `test-fixtures/build/jit/endive-gate/`: two separate JVM processes of the runner over
  `test-fixtures/build/jit/mini.core.jar` (1brc's pack of the miniature `//src/mini:mini.core`) and one cache:
  run 1 `:miss`, run 2 `:hit`, stdout byte-identical; the cache dir the runner wrote; the refusal run.
- Tests: `VS_ENGINE=wasmtime bin/vs test build_jit` (35/0) — the jar is 1brc's pack byte for byte; miss then hit,
  identical output; the runner's key equals VS's `jit-key`; the runner's cache re-keys under build-cas's own
  `get-manifest` and its artifact verifies; refusal message identical between VS `check-grant` and the runner.
  Live: `cd hosts/jvm && clojure -M:endive-jit-test` (3 tests, 15 assertions, 0 failures).

## Findings

- endive's JIT output is **not byte-deterministic**: three fresh compiles of the same module gave three artifact
  digests (same key, same machine class). Per plan §7 "Determinism admissions", the JIT cache is tier-2 only
  until this is understood; tier-3 writes of JIT artifacts are not admissible as-is.
- The miniature `:vs` leg has imports and no exports or function bodies, so the "output" is the instantiation
  transcript (imports bound under the grant, machine class); a leg with an exported entry point would be called.

## Not done here (W7-B remainder)

- The JIT-vs-interpreter bench on a real leg (no performance claim made).
- "Jar runs on a never-built machine from cache + JIT only" — needs a second machine / venue.

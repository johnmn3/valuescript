# W7-B PREP report — JIT cache + JVM runner on endive (teavm-driver, 2026-11-29)

Branch `claude/bazel-w7-jvm-runner`. PREP only — no wave gate claimed; stream 1 lands.
Runtime: endive `run.endive` 1.2.0 (Maven Central; runtime/wasm match `spike/chicory-selfhost/pins.sha256`),
compiler `run.endive/compiler` 1.2.0, wasi `run.endive/wasi` 1.2.0, on OpenJDK 21.0.13.1. Consumed, not patched.

## 1. JIT cache, miniature jar (from PREP-STATUS.md)

Same jar run twice by `clojure -M:endive-jit` in two JVM processes over one tier-2 cache: run 1 `:miss`, run 2
`:hit` (key `7b68c412…`), stdout byte-identical. Evidence: `test-fixtures/build/jit/endive-gate/`;
`VS_ENGINE=wasmtime bin/vs test build_jit` 35/0; `clojure -M:endive-jit-test` 15 assertions, 0 failures.

## 2. FINDING — endive JIT output is not byte-deterministic → tier-2 only (IMPL-PLAN §7)

Firsthand, 2026-11-29 21:02 ET: three fresh compiles of the same module (mini.core :vs leg, module digest
`5491006e…`) into three empty caches, all under the **same §3.7 key**
`7b68c41270644c1cfa50371da70beb9352f247665d8eaa72e2308c870d89a1ce` and the same endive key
`sha-256:VJEAbioi7gNUzAhIZxeQy7hwY+kTP2v7zXWAAAjQv08=`, all 18,553 bytes:

| compile | artifact sha256 |
|---|---|
| 1 | `1d6d44441467471859ffef948c416dc7fe50809c428eb0f0732aff1a1525dc5b` |
| 2 | `684bcf4fee912c72e41c2e8e2400c1c40e11fc40b077dd1e3dec7b8477fc7059` |
| 3 | `02ea4c1cd9a3bbe3fba0dc0a06a6411b6849ab781123683e8d05f43b2a2be617` |

(The 18:49 gate run and the 18:5x checks gave further distinct digests: `9bbc0ccf…`, `e850598f…`, `57c9b879…`,
`21607868…`, `af4017a7…`.) Receipts: `test-fixtures/build/jit/determinism/compile-{1,2,3}.edn`.

**Discriminator** (`test-fixtures/build/jit/determinism/artifact-diff.txt`): the artifact is a zip; every
generated class (`CompiledMachine*.class`) has the same size and CRC-32 across compiles. The differences (97 bytes)
are the zip entries' timestamps and the `#<date>` comment line `java.util.Properties` writes into
`wasm-module.properties`. So the compiled code is stable; the container is not.

**Ruling applied (plan §7, determinism admissions):** the endive JIT cache is **tier-2 only** — no tier-3 writes of
JIT artifacts as packaged today. A host-side normalization (zero entry mtimes, drop the Properties date line before
`putIfAbsent` stores the bytes; endive unchanged) is the candidate fix that would make it admissible; it is not
done in this PREP and needs a build-twice check before any tier-3 claim.

## 3. JIT-vs-interpreter bench (box, 2026-11-29 20:59–21:02 ET)

Leg: `test-fixtures/build/jit/bench/fib.vs` — naive recursive `(fib 27)` — compiled by `bin/vs compile` to a
1,840,167-byte VS wasm (VS runtime + program; sha256 in `fib.wasm.sha256`). Harness `vs.host.endive-bench`
(`clojure -M:endive-bench <wasm> --mode jit|interp --reps N`), alias pins `-XX:ActiveProcessorCount=1
-XX:+UseSerialGC -Xss64m`. One process at a time; 3 cold JVM processes per mode; jit 6 reps/process, interp 3.
Box load average 13–17 during the run (shared box; G0.1 session running) — treat spread accordingly.

**Reach (stated separately):** both endive modes run the VS-compiled program to exit 0 with output `196418`
in every rep (18/18 jit, 9/9 interp) — the VS wasm needs no patch to run on endive 1.2.0's interpreter or JIT.

**Performance (ms, wall clock; median [min–max]):**

| | JIT (endive compiler) | interpreter |
|---|---|---|
| cold total (parse + compile + first run), n=3 | 4,180 [3,879–4,373] | 13,817 [13,805–18,583] |
| of which compile | 2,418 [2,326–2,593] | — |
| first run | 755 [653–821] | 13,067 [13,025–16,684] |
| warm run (reps 1..), n=15 / n=6 | 339 [204–481] | 12,720 [11,400–15,317] |

Warm JIT ≈ 37× faster than warm interpreter on this leg (median 339 vs 12,720 ms); cold, JIT ≈ 3.3× (compile
cost included). Reference, same box: `wasmtime run` of the same wasm 79–99 ms wall (3 runs). Raw receipts:
`test-fixtures/build/jit/bench/{jit,interp}-{1,2,3}.edn`, `summary.edn`, `bench.log`.

## 4. Venue job (filed)

`never-built-machine` run: JOB W7B-1 — `docs/bazel-plan/w7-jvm/JOB-W7B-1.md` on this branch, JOB REQUEST
posted in bazel-grok/teavm-driver UPDATES.md. Venue: bilbo.

## 5. W7B-1 clean-sandbox reproduction (same host — NOT the separate-machine receipt)

2026-11-29 21:59 ET, on the box. Fresh shallow clone of `claude/bazel-w7-jvm-runner` @
`d5b6daf7b72beac1f5796d57f03a9857d1f87453` into `/tmp/w7b1-sandbox/repo`; fresh empty `HOME`
(`/tmp/w7b1-sandbox/home`: no `~/.m2`, `~/.gitlibs` or `~/.clojure`); `JAVA_TOOL_OPTIONS=-Duser.home=<sandbox home>
-Dmaven.repo.local=<sandbox home>/.m2/repository`, so all 13 jars (endive 1.2.0 compiler/runtime/wasm/wasi/log,
ASM 9.11.1, Clojure) were downloaded fresh from Maven Central; no `.cpcache` existed. Then the exact JOB-W7B-1 §1
command against a fresh copy of `endive-gate/cache`.

Result: exit 0; `endive-jit: hit 7b68c41270644c1cfa50371da70beb9352f247665d8eaa72e2308c870d89a1ce` (served artifact
`e850598f…`, the committed gate artifact; endive compiled nothing); stdout sha256 `0e286124…` — `cmp` with
`endive-gate/out1.txt` → `OUTPUT-IDENTICAL`. Elapsed 6 s including resolution. Receipt:
`test-fixtures/build/jit/sandbox-repro/` (run.edn, out.txt, err.txt, run.log).

Scope, stated plainly: this shows the jar runs from cache + JIT with nothing previously built or resolved **in the
sandbox**. It is the same host, the same JDK install and the same Clojure CLI install, so it does not replace a
separate-machine receipt. JOB W7B-1 (bilbo) stays filed as that receipt request.

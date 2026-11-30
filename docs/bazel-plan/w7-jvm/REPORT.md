# W7-B PREP report — JIT cache + JVM runner on endive (teavm-driver, 2026-11-29)

Branch `claude/bazel-w7-jvm-runner`. PREP only — no wave gate claimed; stream 1 lands.
Runtime: endive `run.endive` 1.2.0 (Maven Central; runtime/wasm match `spike/chicory-selfhost/pins.sha256`),
compiler `run.endive/compiler` 1.2.0, wasi `run.endive/wasi` 1.2.0, on OpenJDK 21.0.13.1. Consumed, not patched.

## 1. JIT cache, miniature jar (from PREP-STATUS.md)

Same jar run twice by `clojure -M:endive-jit` in two JVM processes over one tier-2 cache: run 1 `:miss`, run 2
`:hit` (key `7b68c412…`), stdout byte-identical. Evidence: `test-fixtures/build/jit/endive-gate/`;
`VS_ENGINE=wasmtime bin/vs test build_jit` 35/0; `clojure -M:endive-jit-test` 15 assertions, 0 failures.

## 2. FINDING — endive JIT output was not byte-deterministic → tier-2 only (IMPL-PLAN §7) — FIXED in §6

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

**Ruling applied until the §6 fix (plan §7, determinism admissions):** the endive JIT cache is **tier-2 only** — no tier-3 writes of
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

## 6. Determinism fixed at the producer (our host) → build-twice digests equal; JIT cache tier-3 admissible (§7)

Per the Coordinator reply of 2026-11-29 10:00 PM ET.

**Re-derived first** (2026-11-29 22:01 ET, unfixed host at `2148d134b7`): two fresh builds into caches in different
dirs (`/tmp/w7det/a`, `/tmp/w7det/deep/b`), 4 s apart → artifacts `1af946db…` (18,553 B) and `1255aa84…` (18,554 B).
Unzipped, the four `CompiledMachine*.class` entries are byte-identical, entry order is identical (5 entries), and
the only differing entry is `wasm-module.properties`, line 2: `#Sun Nov 29 22:01:14 EST 2026` vs `…22:01:18…`.
The varying bytes are therefore **timestamps only**: (1) the date comment `java.util.Properties.store` writes
(which also shifts the deflated size and so every later offset), and (2) each entry's DOS mtime in the local and
central headers (first differing byte: offset 11, the first local header's mod-time). No absolute paths, no map
iteration order, no randomized names. Evidence: `test-fixtures/build/jit/determinism-fixed/rederive-before-fix.txt`.

**Fix (host only; endive consumed, not patched):** `vs.host.endive-jit/normalize-artifact`, applied in the
runner's `Cache.putIfAbsent` before `record!` stores the bytes. It drops `#` comment lines from
`wasm-module.properties` (ignored by `Properties.load`), keeps endive's entry order, writes entries STORED (no
compressor version in the bytes), sets every mtime to 1980-02-01T00:00 DOS, and adds no extra fields and no zip
comment. 1980-01-01 was tried first and failed under TZ=Asia/Tokyo: the JDK wrote a zone-dependent UT extra field
(`b461c4ce…` vs `f0a9c9a0…`); 1980-02-01 is a month inside the DOS range in every zone. endive reads the
normalized jar back via `Cache.get` on a hit (`JarInputStream`).

**After the fix** (2026-11-29 22:03 ET): three fresh builds, each in a fresh cache in a different dir, the third
under TZ=Asia/Tokyo (`-Duser.timezone=Asia/Tokyo`), all under key `7b68c412…`:

| build | dir | artifact sha256 | size |
|---|---|---|---|
| a | /tmp/w7det3/a/cache | `1be9ca46ee26878464380d3481d1de5722cc1d4aa9f8baab7a090edb52d28cf5` | 53,380 |
| b | /tmp/w7det3/deep/er/b/cache | `1be9ca46ee26878464380d3481d1de5722cc1d4aa9f8baab7a090edb52d28cf5` | 53,380 |
| tz | /tmp/w7det3/tz/cache (Asia/Tokyo) | `1be9ca46ee26878464380d3481d1de5722cc1d4aa9f8baab7a090edb52d28cf5` | 53,380 |

A fourth run over cache `a` is a **hit** serving `1be9ca46…`, and its stdout is identical to `endive-gate/out1.txt`
(md5 `6ea8de6b…`). Receipts are in `test-fixtures/build/jit/determinism-fixed/`. The live test
`clojure -M:endive-jit-test` (4 tests, 20 assertions, 0 failures) now has `build-twice-digests-equal`. It runs two
fresh builds in different dirs more than 2 s apart and expects equal digests. It also checks that endive's raw
18:49 ET gate artifact (`e850598f…`) normalizes to the same `1be9ca46…` and that normalizing is idempotent.

**Ruling:** with build-twice digests equal, the JIT cache meets plan §7's determinism admission for tier 3, as
the Coordinator ruled. Scope and limits:
- Same host and same JDK (OpenJDK 21.0.13.1).
- Class bytes are endive's own, so a different endive version is a different key (runtime digest).
- Byte-equality under a different JDK is not claimed.
- Caches written before this fix hold raw artifacts under the same key. They still load (backward compatible),
  but they are not the canonical bytes. Tier-3 must only accept normalized writes: re-derive before publishing.

## 7. W7B-1 separate-machine receipt: bilbo RESULT #19 — a MODIFIED-run PASS; as filed, exit 9

Source: atom.broker `lane-m/bilbo-mailbox`, JOB #19 (filed 4eeb7fc80f, 2026-11-29 23:48 ET), ACK b8ddc30eec, and
RESULT #19 at commit `54f8875263` (2026-11-29 23:52 ET). Receipts are in `results/w7b1/` on that branch:
- run.edn, out.txt, err.txt;
- run1-as-filed.log and run2-modified.log;
- job-as-filed.sh, job-modified.sh and job.diff.

- **As filed: exit 9.** bilbo exports `JAVA_TOOL_OPTIONS`, for an egress proxy and truststore. The job's
  `java -version 2>&1 | head -1` therefore read the `Picked up JAVA_TOOL_OPTIONS: …` line, and the Java-21 check
  failed: `W7B1 NEED java 21 (found other)`. Java there is in fact OpenJDK 21.0.13.1. This is our defect at the
  producer, and it reproduces on the filing box under any `JAVA_TOOL_OPTIONS`.
- **Modified run: PASS.** bilbo made two edits: filter the `Picked up` lines out of the version check, and append
  to `JAVA_TOOL_OPTIONS` instead of overwriting it.
  - Setup on bilbo (host `vm`, load1 0.11): staged sha `48fc9b474d…` checked, fresh HOME, 13 jars resolved fresh,
    Clojure CLI 1.12.6.1673 installed privately.
  - Result: `endive-jit: hit 7b68c41270644c1cfa50371da70beb9352f247665d8eaa72e2308c870d89a1ce` and receipt
    `:cache :hit`. Served artifact `e850598f…` (18,554 B) is the committed gate artifact; nothing was compiled.
    Stdout sha256 `0e286124…` is identical to `endive-gate/out1.txt` (CMP=0), and the job exited 0.
- **What this establishes:** the jar runs from cache + JIT only on a separate, never-built machine, with the
  runner and cache unchanged. The PASS belongs to the modified command, not to a run of the filed command exactly.
- **Fix:** the corrected command is in JOB-W7B-1.md ("Correction at the producer"). It is not re-filed.

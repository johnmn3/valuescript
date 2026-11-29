# Wave 7 PREP — JIT cache + JVM runner (close-out item 12)

Seat: teavm-driver. Branch `claude/bazel-w7-jvm-runner`, cut from integration `ae99ee3df7`.
PREP only: no wave gate is claimed; stream 1 lands.

Plan: docs/bazel-plan/IMPL-PLAN.md on toby/bazel-plan @ bd9325cd0a — §5 Wave 7 row W7-B, §3.7.

Scope (coordinator, 2026-11-29 6:05 PM ET): a JVM runner that executes a VS jar's wasm through the
JIT cache, keyed by module digest (§3.7 key: module digest, runtime+version, target platform,
grant shape), so a second run hits the cache. The jar's caps manifest `META-INF/vs/caps.edn` is
1brc's (claude/bazel-w7-jar-caps); this lane consumes its shape and does not rebuild it.

## What is here (2026-11-29 evening ET)

- Merged `claude/bazel-w7-jar-caps @ 517c8f8e78` (1brc's packer + `META-INF/vs/caps.edn` reader),
  `--no-ff`, no conflicts. Consumed through `vs.toolchain.build-jar/jar-entries` and `jar-caps`; not rebuilt.
- `src/vs/toolchain/build_jit.vs` (`vs.toolchain.build-jit`):
  - JIT cache key = `bk/action-key` of a §3.3 action carrying the §3.7 tuple — `:inputs [module digest]`,
    `:tool {:id runtime :digest runtime+version}`, `:cmd ["jit" "--platform" p]`, `:grant` grant shape
    (manifest world ∩ local policy, sorted). Artifacts live in the build-cas tier-2 layout
    (`record-action!` / `get-manifest`), so the action log and corruption refusals are build-cas's.
  - `run-jar`: jar → leg wasm + world from caps.edn → key → hit (stored artifact) or miss (runtime `:jit`,
    publish) → runtime `:execute`. Instantiation refuses an import outside the grant, naming it.
  - Runtime seam `{:id :version :jit :execute}`; `stand-in-runtime` is pure .vs.
- `test/vs/build_jit_test.vs`: the miniature jar (`//src/mini:mini.core`, real 230-byte leg wasm, real
  lockfile caps) run twice over a fresh disk-tier handle: run 1 `:miss`, run 2 `:hit`, outputs identical,
  one JIT call, one action-log row. Key changes with each tuple component; grant-shape change misses;
  narrower policy refused naming `wasi:io/streams`.

## Not done here (W7-B remainder)

- The endive-on-JVM runtime behind the seam (no endive build on this box; Java side is not a .vs tool).
- The JIT-vs-interpreter bench on a real leg (W7-B evidence rule — no performance claim made).
- "Jar runs on a never-built machine from cache + JIT only" — needs a second machine / venue.

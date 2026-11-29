# Wave 7 PREP — JIT cache + JVM runner (close-out item 12)

Seat: teavm-driver. Branch `claude/bazel-w7-jvm-runner`, cut from integration `ae99ee3df7`.
PREP only: no wave gate is claimed; stream 1 lands.

Plan: docs/bazel-plan/IMPL-PLAN.md on toby/bazel-plan @ bd9325cd0a — §5 Wave 7 row W7-B, §3.7.

Scope (coordinator, 2026-11-29 6:05 PM ET): a JVM runner that executes a VS jar's wasm through the
JIT cache, keyed by module digest (§3.7 key: module digest, runtime+version, target platform,
grant shape), so a second run hits the cache. The jar's caps manifest `META-INF/vs/caps.edn` is
1brc's (claude/bazel-w7-jar-caps); this lane consumes its shape and does not rebuild it.

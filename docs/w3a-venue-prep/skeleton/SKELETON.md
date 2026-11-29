# Skeleton shape (W3-A PREP) — reconciled to IMPL-PLAN §4.2 / §3.5

Plan pin: `toby/bazel-plan` @ 5334ddf6b910b45c29213bf23860690287ab87de.
Static files only. Do not run Bazel against this tree on the grok box.

The miniature's source of truth in the VS tree will be `test-fixtures/build/` (§4.2).
This directory is the Bzlmod workspace that wraps it, staged outside the valuescript tree
until a Wave 3 landing puts a copy on the venue (and, later, beside the fixture).

```
.bazelversion        8.9.0 (Bazel 8.x per §3.5; pin verified as a stable release)
.bazelrc             bzlmod on, WORKSPACE off (§3.5), try-import .bazelrc.venue, --incompatible_strict_action_env (PATH must not leak into action keys; see DISK-CACHE-MISS.md)
MODULE.bazel         module vs_mini 0.0.0 (local name, not in the plan); bazel_dep bazel_skylib 1.9.2
BUILD.bazel          root package stub, no targets
bazel/gen/           W3-B's generated Starlark tree (§3.5: BUILD.bazel fragments + MODULE.bazel extension calls)
mini/                the //mini/... package the Wave 3 gate builds
mini/core/           mini.core — the one .cljc library (§4.2)
mini/java/           Java dep (tiny class using java.time + java.nio.file)
mini/python/         Python dep (tiny module using pathlib + time)
mini/go/             Go dep (tiny package using net/http)
mini/vs/             VS-only namespace
```

Each package carries only a `package(...)` BUILD.bazel stub so a future `bazel build //mini/...`
has packages to load and zero targets to build. No sources, no real targets.

Dropped from the pre-plan guess: `mini/{edn,rules,gen,src}`. Generated Starlark is `bazel/gen/`,
not `mini/gen/`. Fixture EDN lives in the VS tree at `test-fixtures/build/` (W2/W3-B), not in this skeleton.

The Wave 3 gate (`bazel build //mini/...` green on the venue) is NOT claimed here. The prep gate
(version + hello + output base + skeleton + runbook, all on the venue) is on hold until Toby
signals Wave 1 green, then is proven via a JOB-QUEUE job — not on this box.

Earlier measurements of `bazel mod graph` / `bazel query //...` on this box (21:10–21:12 ET) used
the pre-reconciliation shape and are void as venue proof.

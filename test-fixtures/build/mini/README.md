# Miniature fixture — Bazel side (plan §4.2)

VS/Clojure-like sources live under `src/mini/`. Java / Python / Go legs sit
beside them (`java/mini/TimeFiles.java`, `py/mini_paths.py`,
`go/minihttp/minihttp.go`) and are not walked by W1-C (extensions are
vs/cljc/clj/cljs only).

`bazel.vs.edn` is the input. The tree under `bazel/gen/` is emitted by
`toolchain/build-starlark.vs` (`vs.toolchain.build-starlark`). Do not
hand-edit generated files. Refresh with (from the valuescript repo root):

    VS_ENGINE=wasmtime bin/vs run toolchain/build-starlark.vs test-fixtures/build/mini

Check freshness:

    VS_ENGINE=wasmtime bin/vs test -v 'test/vs/build/w3_fixture_.*_test\.vs$'

## Venue build (W3-A / jolt-clj-body)

Use this directory as the Bazel workspace root so generated `srcs` labels
(`//:src/mini/core.cljc`, `//:src/mini/app.vs`) resolve. The generated
targets are:

    //bazel/gen/src/mini:mini.core
    //bazel/gen/src/mini:mini.app
    //bazel/gen/src/mini:mini.unused

The workspace skeleton (root `MODULE.bazel` / `BUILD.bazel` that exports
those source files and includes `bazel/gen/deps.MODULE.bazel`) is W3-A's.
`rules_vs` stays local/unpushed until John names its home; generated
BUILD files load `@rules_vs//vs:defs.bzl`. Never run Bazel on hatch.
A second `bazel build` of the same targets should be all cache hits.

## Engine B keys (real fixture files)

Computed through `vs.build-engine` + W1-B `action-key` over the real
`src/mini/` bytes: `unit-digest` of `bytes-digest(file)`, `:inputs` =
dependency unit digests in id-sort order then the unit's own digest, and
the VS-leg `set-action` fields (`:rule :vs.build/vs-leg-1`,
`:tool {:id "vs.toolchain.repl-build" :digest "vs-leg-1"}`,
`:cmd ["vs-leg" "<project-relative src>"]`, `:env {}`, `:grant nil`).
The project-relative path in `:cmd` is part of the key (an absolute or
repo-relative `test-fixtures/…` path hashes differently).

    //src/mini:mini.core    685f3ee93e39c5afc1dd612a283eaa9e1f8b16b269cb95e91090050a88f75379
    //src/mini:mini.app     4df24fa7c05c115bfcbe2e4c43bee7045960d3eaed3804dc088b3adde813d970
    //src/mini:mini.unused  afce5592e8478535124ccb5354025f298a39754f2bd05295861d8f607022ec2b

These match the published engine B table (Coordinator 12:20 ET). Do not
use the Wave-2 synthetic keys `54dd4395…` / `82f95ed6…` for the
three-way comparison — those came from placeholder digests `"core-1"` /
`"app-1"` with nil `:rule`/`:tool`/`:cmd` and will not match Bazel over
these files. Check:

    VS_ENGINE=wasmtime bin/vs test -v 'test/vs/build/w3_fixture_keys_test\\.vs$'

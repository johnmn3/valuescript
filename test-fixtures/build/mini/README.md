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

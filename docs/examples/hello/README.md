# docs/examples/hello — the simplest VS project

One namespace, `hello.core`, in `src/hello/core.vs`, and a `deps.edn` naming `src` as its source path. `vs run`
compiles the file and runs it; its command-line arguments are `*command-line-args*`.

```
docs/examples/hello/
├── deps.edn              {:paths ["src"]}
├── bazel.vs.edn          the program target //src/hello:hello.core and its :caps budget (read by rules_vs)
└── src/hello/core.vs     (ns hello.core) — prints a greeting
```

## Run it

From the root of a fresh clone of this repository, put its `vs` on your `PATH` and step into the project:

```console
$ export PATH=$PWD/bin:$PATH
$ cd docs/examples/hello
$ vs run src/hello/core.vs
Hello, world!
$ vs run src/hello/core.vs Ada
Hello, Ada!
```

The first run compiles the program (under a minute on wasmtime, once); a second run of the unchanged file is served
from the run cache.

## Proven

Every command in the `console` block above is run as written, and its output checked, by
`toolchain/check-examples.vs` (see `docs/examples/README.md`). A step that exits non-zero, prints anything else, or runs past
the 180 s cap fails the check.

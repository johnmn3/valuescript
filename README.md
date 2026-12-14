# ValueScript

A Clojure-dialect language compiled to WebAssembly by a compiler written in itself. The whole language — reader,
analyzer, IR, macros, the wasm emitter, `vs.core`, the runtime — is one WASI module, `valuescript.wasm`, that runs under
`wasmtime` with no host but WASI. Programs compile to standalone WASI modules linked over a minimal core.

```
vs -e '(println (+ 1 2))'      # 3
vs compile hello.vs            # hello.wasm, a standalone WASI module
vs test                        # the .vs suite
```

## Documentation

|                                                  |                                                                                                                                                                                                                                                                                      |
| ------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| [`docs/build.md`](./docs/build.md)               | prerequisites, the CLI, rebuilding the artifact (the by-form build), sizes                                                                                                                                                                                                           |
| [`docs/architecture.md`](./docs/architecture.md) | the corpus, the kernel, the template cut, the by-form build and THE LINK, the builder and the core, the slab                                                                                                                                                                         |
| [`docs/semantics.md`](./docs/semantics.md)       | where the language chooses between Clojure's hosts: the bit operations (32-bit words, every call shape alike), transients (in place for vectors, maps and sets), and what an atom's write releases with no garbage collector (the escape mark, statement `swap!`s, the write window) |
| [`docs/abi.md`](./docs/abi.md)                   | exports, imports and memory, the builder's verbs, the symbol table and the files beside each artifact, a program's files, bytes, the invariants                                                                                                                                      |
| [`docs/import-dag.md`](./docs/import-dag.md)     | the kernel's import layers (the memory ← `kernel.wasm` ← `runtime.wasm` ← the kernel WATs ← the corpus ← `boot.wat`, the driver) with their measured edges, the six corpus upcalls the tree keeps and why, the toolchain's feature floor                                             |
| [`docs/testing.md`](./docs/testing.md)           | the `.vs` suite, the gate battery, freshness, the CLI self-test, the toolchain checks, the self-hosting proof                                                                                                                                                                        |
| [`toolchain/README.md`](./toolchain/README.md)   | the build toolchain's `.vs` programs, the wasm reader and its fact format                                                                                                                                                                                                            |

## The records release

The shipped records are a release: base jar `0.9.4` plus a chain of delta jars, pinned in `release/RELEASE.edn`, with
blobs on `r8-artifacts/records-image`. `bin/vs hydrate` fetches and verifies it (it is the first step on a fresh clone), and `bin/vs upgrade` moves a tree
that has an older release installed to a newer pinned one; a launch never upgrades by itself. `bin/vs release cut <library>` ships a records change as a delta,
and `bin/vs release refreeze` folds the chain into the next base `a.b.(c+1)`. Every cut, refreeze and hydrate enforces
each library's capabilities (`release/caps/*.caps.edn`). See [`docs/release/RELEASE-MODEL.md`](./docs/release/RELEASE-MODEL.md)
(and its AGENTS quickstart) and `docs/procedure.md` §1a.

Work lands on `main`: start from `main`, push finished work to `main` (a normal fast-forward; see [`docs/procedure.md`](./docs/procedure.md)).

## Layout

```
valuescript/
  bin/vs                          the CLI (bash): the run cache's hand-off, else the native front when built, else scripts/vs-wasm-leg (docs/release/CLI.md)
  src/vs/*.vs                     the compiler and vs.core (the corpus files, docs/build.md), and the language's libraries
  src/vs/kernel/wasm/             the runtime: kernel .vs sources and the committed artifacts
                                  (valuescript.wasm, valuescript-core.wasm, their .symtab / .names / .manifest.json)
  src/vs/main/                    the front program the native launcher runs, and its committed seed front.wasm
  src/vs/toolchain/               the toolchain's libraries (wasm reader, bake, manifest, seal, sha256, …)
  src/engine/                     the native engine: aot/ builds bin/vs's launcher (out/vs), the self-host runner, its patches
  src/term/ src/repl/ src/edit/   the terminal and its hosts (wasmtime, Node, browser, C), the REPL and nREPL, the editor page
  src/inspect/                    vs inspect's programs
  src/hosts/                      the host embedders (Cloudflare, JVM, eve-mmap, lpy, TeaVM sister, cohost-boot)
  toolchain/                      the toolchain's programs: byform-link, byform-land, bake-cut, the records drivers, the
                                  engine prebuilts, the mesh transform (wasm-threads/), their fixtures
  scripts/                        the launcher, the checks by tier, the independent checkers (scripts/the-link/)
  test/                           the .vs suite (test/vs/, …) and, outside the default suite (test/.vs-test-fixtures):
                                  test/xfail/ (the known gaps), test/hosts/ (host acceptance), test/kernels/, test/fixtures/
  records/                        the records tree the pair is linked from, one record per definition
  vendor/                         vendored Eve, eve-text and libraries (deps.edn :cohost/vendor)
  build/ bazel/ bazel.*.edn       the build census and Bazel's rules_vs (bazel/rules_vs/) with their generated files
  docs/                           the documentation, docs/examples/ (programs check-examples runs), docs/receipts/
```

## The numbers

|                                |                                                              |
| ------------------------------ | ------------------------------------------------------------ |
| `valuescript.wasm` (builder)   | 2,152,212 B — the by-form build of the corpus at `4d1ff0ab4` |
| `valuescript-core.wasm` (core) | 759,322 B — 1.52× the ~0.5 MB floor of a runtime             |
| imports                        | 13, all `wasi_snapshot_preview1`                             |
| exports                        | `memory`, `_start`                                           |
| the suite                      | 812 files (`vs test --list`, 2026-11-30); the banked receipt `.vs-test-receipt.json` is files=117 pass=117 (2026-10-04) |
| JavaScript under `src/vs`      | 0 files, 0 bridges                                           |

## Dependencies

ValueScript vendors Eve from its `deps.edn` declaration, and develops against one sibling repository:

|                                                                                            |                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      |
| ------------------------------------------------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| [SeniorCareMarket/eve](https://github.com/SeniorCareMarket/eve), vendored at `vendor/eve/` | Eve — the slab, STM and host substrate VS builds on, VS's internal system (not a dependency). Pin: `37213957073ff5ed79b3063ca8cee8b941f9eefb` (version `0.9.3.2`), declared in `deps.edn` under `:cohost/vendor`, with `vendor/eve/PIN` as the committed copy's per-file base. Fixes are made in place (VS-only ones in `#?(:vs …)`) and sent upstream with `python3 scripts/vendor.py contribute`; a bump is `:git/sha` + `python3 scripts/vendor.py sync`, which carries the fixes over (docs/build.md). `VS_EVE_ROOT` reads another Eve tree instead |
| [johnmn3/cohost.cljc](https://github.com/johnmn3/cohost.cljc)                              | cohost — the multi-runtime host layer (stock Clojure on clj* hosts). Pin: `f0961074bd619a48c100f4aafa3d24801ab0b28a` (deps.edn `:deps`)                                                                                                                                                                                                                                                                                                                                                                                                                                 |

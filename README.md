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
blobs on `r8-artifacts/records-image`. `bin/vs hydrate` fetches and verifies it, and `bin/vs upgrade` moves to a newer
pinned release; a launch never upgrades by itself. `bin/vs release cut <library>` ships a records change as a delta,
and `bin/vs release refreeze` folds the chain into the next base `a.b.(c+1)`. Every cut, refreeze and hydrate enforces
each library's capabilities (`release/caps/*.caps.edn`). See [`docs/release/RELEASE-MODEL.md`](./docs/release/RELEASE-MODEL.md)
(and its AGENTS quickstart) and `docs/procedure.md` §1a.

Work lands on `main`: start from `main`, push finished work to `main` (a normal fast-forward; see [`docs/procedure.md`](./docs/procedure.md)).


## Install

A fresh clone starts with the records release installed, then a first evaluation, then (if you ship an app) its
installer. Every command below is run from the root of a clone; each one is checked against the source it names.

### 1. Hydrate the pinned release

```sh
git clone https://github.com/johnmn3/valuescript.git   # private
cd valuescript
bin/vs hydrate
```

`bin/vs hydrate` fetches and verifies the pinned records release (base plus its chain of deltas) into the release
store and lays it out; it replaces no engine. The first `bin/vs` call on a clone with no engine also fetches this
host's pinned engine pack (`toolchain/engine-prebuilt/pin.h`). `bin/vs upgrade` (the engine pack, then hydrate) is for a
tree that already has an older release installed. On main at `3298335813` a fresh clone's first launch says "this
tree pins a newer records release than the installed one; `vs upgrade` moves up"; 1brc's `640a0ac84d7`
(branch `1brc-release-prep`) changes that notice to name `vs hydrate`, and `release/install-path` (docs only there)
says the same.

**Cold hydrate is slow.** Measured by ds-lanes on this 8-core Intel Xeon box, fresh worktree of main `3298335813`,
own empty caches, under `flock /workspace/bigjob.lock`: **628.0 s** (14:05–14:20 ET, 2026-12-13, load not recorded),
and in another run it was still verifying delta 62 of 65 when the **900 s** warm-up cap killed it (14:29–14:53 ET,
load1 3.5–13); a third, queued behind other jobs, finished at 15:37 ET with the release verify alone at 561.9 s
(load1 2.6–5). So a cold hydrate takes **10–15+ minutes** on this box and depends on load. A warm repeat is not
measured here.

### 2. The first `vs -e`

```sh
bin/vs -e '(+ 1 2)'      # 3
```

The gate (`docs/release/vs-first-run-native.md:179`) is `vs -e` twice, the second ≤ 50 ms. 1brc measured, on the
same box (`docs/release/vs-first-run-native.md:266–267`, receipt `docs/receipts/first-run-2026-12-07.txt`): the first
`vs -e '(+ 1 2 3)'` after the prepare step **13 ms**, warm **8.7 ms** (hyperfine, 15 runs). 1brc's first-run
profile (in/release.md, 9:33 AM ET, 2026-12-13, fresh clone of main `3298335813a`) took **70.0 s** for a first
`vs -e` including the pack fetch (19.8 s) and unpack (13.8 s), with repeats **18.3 ± 2.5 ms** (hyperfine); its
fix `5b458ad7781` (`1brc-release-prep`, not on main) makes a fresh install's first launch prepare only what the
command runs on, and its unpacked-pack first `-e` fell from 26.1 s to **3.1 s** (11:26 AM ET, load1 6.7).

**Measured by ds-lanes, main `3298335813`, 2026-12-13, load1 2.56–2.66:** the first `-e` after a completed
`bin/vs hydrate` was **190 ms**, and over 20 fresh processes of that state the **median was 134 ms, p90 137 ms**
(range 131–140): above the 50 ms bar. The cause: hydrate rewrites `<cache>/vs/release/delta.forms`, whose stat is
part of the key of the `-e` snapshot that the install's prepare step built, so the prepared snapshot is orphaned.
`release/install-path` @ `d9a9e4970b` makes `vs hydrate` prepare the evaluator again; after that re-prepare
(0.66–1.0 s) the first `-e` measured **17–19 ms, median 18 ms** (8 samples, load1 3.55–3.83). That fix changes
the front (`src/vs/main/run.vs`) and reaches users only with a re-made front seed.

### 3. Install an app that runs with no C compiler

An app is shipped as an installer built by `toolchain/vs-install.vs` (docs/release/INSTALLERS.md). The example is
greet-app with `acme.greet.jar` from the private johnmn3/vs-lib-demo at `03f646b77a` (not in this repo):

```sh
VS=$PWD; A=$VS/src/engine/aot   # the pack's engine; INSTALLERS.md writes $VS/spike/chicory-selfhost/aot
cd <the app's directory>                       # deps.edn + src/app/main.vs
VS_ENGINE=wasmtime $VS/bin/vs compile $VS/toolchain/vs-install.vs -o build/vs-install.wasm
$A/out/vs-aot --host --inherit-env --dir /::/ build/vs-install.wasm build $VS src/app/main.vs $PWD/greet-app \
    --lib <gitlibs>/libs/acme/greet/03f646b77a.../jar/acme.greet.jar
$A/out/vs-aot --host --inherit-env --dir /::/ build/vs-install.wasm check $VS greet-app   # the ship gate
mkdir -p $I && tar -xzf greet-app.tar.gz -C $I --strip-components=1
$I/bin/greet-app
```

On main an installer's **first run needs a C compiler** on the user's machine (tier 2: the host's `cc` compiles the
shipped C). `ts/release-install-objs` @ `d9165943c7` makes `vs-install build` ship the module's native object at
`toolchain/aot/prebuilt/<key>/<host>/module.so`, which the launcher uses on the same host and toolchain with no
`cc`. Measured by ds-lanes, 2026-12-13, this box (load not recorded): an installer built by **main's** toolchain failed at first run
with no cc on PATH (exit 73, "compile failed (module.c)"); one built from the merged tree `8fb149e578` (main +
install-objs + 1brc-release-prep + install-path, local) carried `:native :prebuilt` in INSTALL.edn and ran with no
cc, gcc or clang on PATH: **exit 0, 35 ms** first run, **25 ms** second, output `Hello, VS!`; the acceptance tool's
5b row read **27 ms**. That build took **282 s** (16:15:35–16:20:17 ET, load1 2.3–3.3, under flock), of which 160 s
was the tool's own first-time compile in an empty cache. A run on another host or toolchain misses the shipped
object and compiles as before; that path is **not measured**.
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

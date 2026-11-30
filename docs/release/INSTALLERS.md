# Installers: ship wasm, compile native on the first run (Release R5)

An installer carries the app **precompiled to wasm**: the module, its capabilities, its libraries' jars and the
runtime. The native compile is the **last step before the app runs on the user's machine**. The first run compiles
the module to machine code and caches it. Every later run starts from the cached native code. A changed module, or
a changed engine or engine setting, is a new cache key, never a stale hit.

The example is R3's consumer (docs/release/LIBRARIES.md): the `app.main` project that depends on `acme/greet`
v0.1.0 from the private repo `johnmn3/vs-lib-demo` through a `deps.edn` git coordinate, and prints `Hello, VS!`.

## The commands

```sh
VS=<a valuescript checkout>          # the build machine's tree (bin/vs, toolchain/)
cd <the app's directory>              # deps.edn + src/app/main.vs

# build the installer
mkdir -p build
VS_CLJ_ROOTS="$(clojure -Spath)" $VS/bin/vs compile src/app/main.vs -o build/app.wasm   # 1. precompile to wasm
cp <gitlibs>/libs/acme/greet/<sha>/jar/acme.greet.jar build/                             # 2. the library's jar
$VS/bin/vs run $VS/toolchain/vs-install.vs build build/app.wasm greet-app build/acme.greet.jar   # 3. stage
cp "$(command -v wasmtime)" greet-app/runtime/wasmtime                                    # 4. the runtime
$VS/bin/vs run $VS/toolchain/vs-install.vs check greet-app                                # 5. the ship gate
tar -czf greet-app.tar.gz greet-app                                                       # 6. the archive

# install (the user's machine: no VS tree, no wasmtime on PATH)
mkdir -p $I && tar -xzf greet-app.tar.gz -C $I --strip-components=1

# run: the first run compiles native and caches it; later runs start native
$I/runtime/wasmtime run --config $I/app/run.toml $I/app/app.wasm
```

`vs-install.vs` runs under `vs run`, which makes the working directory the program's `/`. Run it from the app's
directory with paths below it (that is why the jar is copied into `build/` first).

## What the installer holds

```
greet-app/
  INSTALL.edn                  the manifest: module sha256 and size, proven caps, each lib jar's sha256 and caps,
                               the engine pin (wasmtime 45.0.1), the run argv, the native cache law
  app/app.wasm                 the app, precompiled to wasm (vs compile), 1.84 MB
  app/app.names                its names (for a named native build: vs-aot, below)
  app/run.toml                 the engine flags every `vs compile` module needs: threads, shared-memory, exceptions,
                               max-wasm-stack 64 MiB (the leg's own `wasmtime run` flags), read by `wasmtime run --config`
  app/META-INF/vs/caps.edn     the capabilities the module's imports prove (vs.toolchain.build-proof/prove-module!)
  lib/acme.greet.jar           the library's jar (R3), its META-INF/vs/caps.edn inside the app's proven set
  runtime/wasmtime             the runtime, 67.5 MB
```

The archive is 18.4 MB (gzip). Almost all of it is the runtime.

`vs-install build` refuses a module with an unknown import (build-proof's rule), a library whose caps are not within
the app's proven caps, and an output directory that already holds an installer. `vs-install check` is the ship gate:
the module's sha256 is INSTALL.edn's, its proven caps are caps.edn's and INSTALL.edn's, every jar's sha256 is the
recorded one, and the runtime and run.toml are present.

## The native step and its cache

The native compile is wasmtime's: Cranelift compiles the module at the first run, and wasmtime's code cache keeps
the machine code at

```
$XDG_CACHE_HOME/wasmtime/modules/wasmtime-<engine commit>/<hash of the module bytes and the engine configuration>
```

(on by default in wasmtime 45.0.1, `~/.cache/wasmtime` without `XDG_CACHE_HOME`). So the key is the wasm digest, the
engine version (its commit, 83166ba31 for 45.0.1), and the target and compiler settings. The second run loads that
entry and compiles nothing.

## The walkthrough (fresh clone, empty caches) — docs/release/r5-runs/

A fresh clone of this branch, a new `XDG_CACHE_HOME` and `GITLIBS` for the build, and for the user's side
`env -i HOME=<new> PATH=/usr/bin:/bin XDG_CACHE_HOME=<new>`: no VS tree and no wasmtime on PATH. The box was loaded
(load average 14 to 40, 8 cores), so the build times are pessimistic.

| Step | Wall | What happened |
|---|---|---|
| **Build installer** | **472.8 s** | `clojure -Spath` 3.5 s · `vs compile` 177.0 s (empty compile cache) · `vs-install build` 285.6 s (its first `vs run` compiles the tool) · runtime copy 0.3 s · `vs-install check` 0.5 s · tar 5.9 s. Warm (tool and deps compiled), the whole build is **30.4 s** (step 5's v2) |
| **Install** | **1.05 s** | untar to an empty directory |
| **First run** | **1.76 s** | native compile + run: `Hello, VS!`; one cache entry, 3.43 MB of machine code |
| **Second run** | **0.125 s** | from the cache: `Hello, VS!`; four more runs 0.107 to 0.129 s; still one entry |

Cache behaviour (05-cache-invalidation.txt):

- **The wasm changed** (`"VS"` → `"R5"` in main.vs, the installer rebuilt and installed beside v1): v2's first run
  compiled again, 2.28 s, `Hello, R5!`, and a **second entry** appeared. Its second run was cached, 0.22 s. v1 still
  ran from its own entry, 0.46 s. A changed module never gets the old module's code.
- **The engine configuration changed** (`-C inlining=y` on v1): a **third entry** (7.28 MB), a 12.7 s compile, then
  0.49 s cached. `-O opt-level=1` made no new entry: it is not a key input as this wasmtime spells it.
- A new wasmtime is a new `wasmtime-<commit>/` directory, so an engine upgrade compiles once again.

## Other native paths (measured, not chosen)

| Path | First run | Second run | Needs on the user's machine | Why not the default |
|---|---|---|---|---|
| wasmtime code cache (**chosen**) | 1.76 s | 0.125 s | the wasmtime binary (shipped) | — |
| `vs-aot` (wasm → C → cc → `module.so`, `vs-load`) | 277.3 s (528 C files, 4 jobs, empty object cache, load 40 to 167) · 16.1 s with 521 of 528 objects already cached | 0.119 s (0.038 s on a quiet box) | Java, the pinned Endive jar, a C compiler, and a VS checkout (vs-aot's sources path is compiled in) | far heavier first run and toolchain; the fastest steady start. Cache: `~/.cache/vs/aot/<sha256(toolchain id, module sha)>/<host>.<recipe8>/module.so`, 48 MB for this app |
| `wasmtime compile` → `.cwasm` (the leg's `vs compile --aot`) | same machine code as the cache | `--allow-precompiled` | wasmtime | the launcher has to choose the key and start `wasmtime compile`: a process-spawning launcher (gap 1) |
| C embedder `vs-embed` run cache (scripts/mesh-fast) | — | — | a VS checkout | its key names a tree and a `.vs` source, not a shipped module: a dev-loop cache |
| R4 `vs dist static|dynamic` (release/r4-dist) | — | native | nothing | native before shipping (R4). R5 ships wasm and compiles on the target; `vs dist` could be the "build native at install" path once a launcher can call it |

Survey note: 1brc reported `vs-aot` emit-c of `toolchain/link-latency.vs` failing on 3bfc095ecd. It does **not**
reproduce on this tree (0345be93d3 + R3): `vs compile toolchain/link-latency.vs` then `vs-aot --build` emitted the C in
6.5 s and linked `module.so`, rc 0 (r5-runs/link-latency-emit-c.txt).

## Gaps and proposals (for R1 / R4 / John)

1. **No one-word launcher.** The run is one `wasmtime run --config …` line, not `greet-app/bin/greet`. A launcher
   that is a `.vs` program cannot start `wasmtime` under `vs run` (WASI starts no process: R3's limit). It can on the
   native launcher with the bridge (`vs-aot --host`, as `vs build` and R4's `vs dist` run their tools), but that
   needs the VS native toolchain on the user's machine. Proposal for R1/R4: a native `vs install` / launcher stub
   (a small C executable beside the runtime, like vs-aot's, that reads INSTALL.edn's `:run` and execs it), and
   `vs install build` as one command over steps 1 to 6.
2. **Build is six commands, not one.** Same cause: the stage tool cannot run `vs compile`, copy the runtime, or tar.
   With a native verb these fold into one.
3. **Per-user cache, not per-install.** The native code lives in the user's wasmtime cache, so uninstalling the
   directory leaves it (wasmtime's own cache cleanup bounds it). A per-install cache needs an absolute
   `cache-config` path written at install time, which a plain untar cannot do.
4. **One target per archive.** The shipped runtime is linux-x86_64. Other targets need their own wasmtime binary in
   the archive (the wasm and caps are the same).
5. **Caps are the 12-capability VS runtime baseline** for every module until the W3-C tagger lands (as in R3).

## Quick checks (r5-runs/checks.txt, tools compiled from this tree @ 7358ae8da4, wasmtime 45.0.1)

check-build-gen-fresh PASS (absolute root) · check-caps-drift GREEN 379 · check-build-lock GREEN 2 lockfiles · records definitions 18745 stale 0 · doubled 0. Commits after 7358ae8da4 are docs only.

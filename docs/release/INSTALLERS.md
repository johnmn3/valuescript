# Installers: ship wasm and its universal C, compile native on the first run (Release R5)

An installer carries the app **precompiled**: its wasm module, the module's **universal C** (the C that vs-aot's
build system emits from it), its capabilities and its libraries' jars, plus **the universal C launcher**, vs-aot.
The native compile is the **last step before the app runs on the user's machine**. The first run of
`<I>/bin/<app>` compiles the shipped C with the host's C compiler and caches the native object in the install. Every
later run execs that object. A changed module is a new key. The old object is never served for it.

The example is R3's consumer (docs/release/LIBRARIES.md): the `app.main` project that depends on `acme/greet`
v0.1.0 from the private repo `johnmn3/vs-lib-demo` through a `deps.edn` git coordinate, and prints `Hello, VS!`.

## The launcher: vs-aot, the universal C launcher

- **Where:** `spike/chicory-selfhost/aot/vs-aot.c` (one portable C file, POSIX and Windows branches), with its loader
  `vs-load.c`. It is documented in docs/chicory-selfhost/STATUS.md, "The shape: one universal launcher, a build system
  that outputs universal AOT". It came in at e5030fd514 and bea248eec7. The operator's words on 2026-11-23 were "One
  universal launcher with a build system that outputs universal aot. That runs at native speed."
- **Built by:** `mkdir -p <aot>/out && cc -o <aot>/out/build <aot>/build.c && <aot>/out/build`, which writes vs-aot,
  vs-load, vs-interp, vs, vs-term, vs-embed-native and modc/ into `<aot>/out/` (16.8 to 43.6 s here). The sources'
  path is compiled in (`-DVS_AOT_DIR`).
- **What it reads:** the module and its `.names` beside it, and the toolchain id's inputs under its sources directory.
  Those inputs are `aot/vsmod.h`, `emit-c/spike/modc/ModC.java`,
  `endive-patches/wasm/src/main/java/run/endive/wasm/Encoding.java` and `pins.sha256`. Env: `VS_AOT_DIR`,
  `VS_AOT_CACHE` (else `$XDG_CACHE_HOME/vs/aot`, else `~/.cache/vs/aot`), `CC`, `VS_AOT_JOBS`, `VS_AOT_STORE`. It
  reads no other manifest or config.
- **How it picks the runtime and cache:** there is no separate wasm runtime. The module becomes native code and
  runs under `vs-load` beside the launcher. The key is `sha256("toolchain:<id>\nmodule:<sha>\nnames:<sha>\n")`, and the
  cheapest tier present wins:
  1. `<cache>/<key>/<host>.<recipe8>/module.so` is exec'd by vs-load.
  2. Otherwise, the universal C `<cache>/<key>/c/` is compiled by the host's `cc` (no JVM), each file's object kept
     in `<cache>/.objects/`.
  3. Otherwise, the C is emitted from the wasm (Endive + the ModC emitter, which needs Java and the pinned jar).

  A content-keyed `module.so` can also come from `VS_AOT_STORE` or `<aot>/prebuilt`.
- **What R5 added (vs-aot.c, THE INSTALLED APP; provenance: John, 12:48 PM ET):** copied into an installer as
  `<I>/bin/<app>`, i.e. any name but `vs-aot`, the launcher runs `<I>/app/<app>.wasm` with the arguments given. It
  takes its sources from `<I>/toolchain/aot` and uses `<I>/cache` as its cache, unless `VS_AOT_DIR` or
  `VS_AOT_CACHE` name others. A name with no `<I>/app/<name>.wasm` behaves as vs-aot always has. That is the whole
  change (34 lines). The tiers, the key and the cache law are untouched.

## The commands

```sh
VS=<a valuescript checkout>; A=$VS/spike/chicory-selfhost/aot
cd <the app's directory>                      # deps.edn + src/app/main.vs

# once per checkout: the native toolchain, and the installer tool compiled
mkdir -p $A/out && cc -o $A/out/build $A/build.c && $A/out/build
mkdir -p build && VS_ENGINE=wasmtime $VS/bin/vs compile $VS/toolchain/vs-install.vs -o build/vs-install.wasm

# build the installer: one command (clojure -Spath, vs compile, vs-aot --build, copy, caps, INSTALL.edn, tar)
$A/out/vs-aot --host --inherit-env --dir /::/ build/vs-install.wasm build $VS src/app/main.vs $PWD/greet-app \
    --lib <gitlibs>/libs/acme/greet/<sha>/jar/acme.greet.jar
$A/out/vs-aot --host --inherit-env --dir /::/ build/vs-install.wasm check $VS greet-app      # the ship gate

# install (the user's machine: a C compiler; no VS tree, no JVM, no wasmtime)
mkdir -p $I && tar -xzf greet-app.tar.gz -C $I --strip-components=1

# run
$I/bin/greet-app
```

`vs-install.vs` runs on the launcher with the bridge on (`--host`), the way `vs build` runs toolchain/vs-build.vs
and R4's `vs dist` runs toolchain/dist.vs, so it can start `clojure`, `vs compile`, `vs-aot --build`, `cp` and `tar`
itself. `VS_ENGINE=wasmtime` keeps the tool's compile on the leg, which is the path R3 measured.

## What the installer holds (greet-app.tar.gz, 3.77 MB; 36 MB unpacked)

```
greet-app/
  INSTALL.edn                  the manifest: :run ["bin/greet-app"], module and names sha256, proven caps, lib jars,
                               the launcher, the toolchain id, the key
  bin/greet-app                the universal C launcher (vs-aot, 44.5 KB), named for the app
  bin/vs-load                  its loader (104 KB; libc, libm, libsqlite3)
  app/greet-app.wasm, .names   the app, precompiled to wasm (vs compile), 1.84 MB
  app/META-INF/vs/caps.edn     the capabilities the module's imports prove (build-proof/prove-module!)
  cache/<key>/c/               the module's universal C (528 files, 32 MB), emitted at build time
  toolchain/                   the toolchain id's four inputs, in the spike's layout
  lib/acme.greet.jar           the library's jar (R3), its caps within the app's
```

`vs-install build` refuses an unknown import, a library whose caps are not within the app's, an output directory
that already holds an installer, and a key that disagrees with the one it recomputes from vs-aot's law. `check`
recomputes the toolchain id from the shipped inputs and the key from it and the module. It then requires the
shipped `cache/<key>/c`, the launcher, the loader, and each jar's sha256.

## The walkthrough (fresh clone, empty caches): docs/release/r5-runs/launcher/

Setup: `git clean -xdf` clone @ ddc1c673a8, a new `XDG_CACHE_HOME` and `GITLIBS` for the build, and
`env -i HOME=<new> PATH=/usr/bin:/bin JAVA=/nonexistent JAVAC=/nonexistent` for the user, which leaves no JVM for
vs-aot and no wasmtime on PATH. Box load average was 12 to 40 on 8 cores.

| Step | Wall | What happened |
|---|---|---|
| **Build installer** | **409.3 s** cold | native toolchain 43.6 s · tool compile 280.2 s · `vs-install build` 85.0 s (the tool's own native build 46 s, `clojure -Spath` 2.9 s, `vs compile` 6.1 s, `vs-aot --build` 27.8 s, tar 1.1 s) · check 0.4 s. A rebuild with everything warm takes **8.1 s** |
| **Install** | **0.24 s** | untar |
| **First run** | **25.0 s** | tier 2: 528 C files compiled by cc, 8 at a time, no JVM; `Hello, VS!`; module.so 4.8 MB + 12 MB object cache in `<I>/cache` |
| **Second run** | **0.028 s** | tier 1: `Hello, VS!` (then 0.031 / 0.037 / 0.048 s) |

Cache behaviour (05-cache-invalidation.txt, 06-compare-wasmtime-cache.txt):

- **The wasm changed under the launcher** (one byte appended to an installed copy's module): a new key
  (`a2dd71a3…`) with no shipped C for it. The launcher went to tier 3, which has no JVM on the target, and refused:
  exit 72, its log kept at `cache/<key>.failed/`. The old object was **not** run.
- **An upgrade in place** (v2 prints `Hello, R5!`; rebuilt warm in 13.6 s; untarred over v1): a second key beside
  the first. v2's first run compiled **3 of 528** C files, because the per-install object cache kept the other 525:
  **5.0 s**. Its second run took 0.020 s. Both keys' module.so stay in `<I>/cache` (4.8 MB each, objects 14 MB).
- **v2 into an empty directory:** the full 528-file compile, 16.3 s (the box was quieter than at 03), then 0.020 s.
- **A toolchain change** (any of the four `toolchain/` inputs) is a new toolchain id, hence a new key: `check`
  refuses an installer whose inputs give another id than INSTALL.edn's.
- **wasmtime's code cache on the same installed module** (06, same box minutes later): first 0.537 s, then 0.051 and
  0.050 s.


## Other native paths

| Path | First run | Later runs | Needs on the target | Note |
|---|---|---|---|---|
| **vs-aot, the universal C launcher (chosen)** | 25.0 s (tier 2 cc; 5.0 s for an upgrade in place) | 0.020 to 0.048 s | a C compiler | per-install cache; no runtime binary shipped |
| wasmtime's code cache (R5's first cut, docs/release/r5-runs/ top level) | 0.54 s (1.76 s under load) | 0.050 s (0.125 s under load) | the wasmtime binary (67.5 MB shipped, 18.4 MB archive) | per-user cache `$XDG_CACHE_HOME/wasmtime`; a `wasmtime run --config …` line, no launcher |
| vs-aot tier 3 on the target | 277 s (empty object cache, load 40 to 167) | 0.119 s | Java, the Endive jar, cc | what happens when no C is shipped |
| R4 `vs dist static|dynamic` (release/r4-dist) | none | native | nothing | native at build time: the same objects (`vs-aot --objects`) and `vs-load -DVS_LOAD_LINKED` |
| prebuilt `module.so` (`VS_AOT_STORE` / `<aot>/prebuilt`) | none on a matching host | native | the same host and recipe | could ship beside the C for a known target |

The trade: a first run 16 to 25 s longer, and a C compiler on the target (no JVM). In return the archive is
5x smaller (no 67.5 MB runtime), the cache is per install, one command runs the app, and later starts are 0.020 to
0.048 s against wasmtime's 0.050 s.

Survey note: 1brc reported vs-aot emit-c of `toolchain/link-latency.vs` failing on 3bfc095ecd. It does **not**
reproduce on this tree (r5-runs/link-latency-emit-c.txt: emit 6.5 s, module.so linked, rc 0).

## Gaps (corrected)

The first cut of this document proposed a new native launcher stub. **That was wrong.** The universal C launcher
(vs-aot) already exists for this purpose, and R5 now ships it. What remains:

1. **The target needs a C compiler for the first run** (tier 2). A target without one needs a prebuilt `module.so`
   for its host and recipe (`VS_AOT_STORE`, already in vs-aot) or R4's `vs dist`.
2. **The build is one command after a once-per-checkout setup of two** (the native toolchain, the tool's compile). A
   front verb (`vs install`, as R4 added `vs dist`) would fold the tool's compile in. That is R1's CLI surface.
3. **`<aot>/out` must exist before `cc -o <aot>/out/build`**: build.c's header omits the mkdir, and a fresh clone
   has no `out/`. Doc only; the commands above include it.
4. **The install directory must be writable** (the cache lives in it). For a read-only install, `VS_AOT_CACHE`
   points the cache elsewhere.
5. **One host per archive for the launcher and loader** (linux-x86_64 here). The universal C and the wasm are
   portable. Another host needs its own vs-aot and vs-load (the universal C is the same).
6. **Caps are the 12-capability VS runtime baseline** until the W3-C tagger lands (as in R3).

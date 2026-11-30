# ex/installer — an installer for one app (R5)

One namespace, `app.main` in `src/app/main.vs`, and a `deps.edn`. `vs-install build` stages an installer: the app
precompiled to wasm, its proven capabilities, its universal C, and the universal C launcher (`vs-aot`) renamed to the
app, all in one tarball. `vs-install check` is the ship gate. The installed app needs only a C compiler: no VS tree,
no JVM and no wasmtime. See [docs/release/INSTALLERS.md](../../docs/release/INSTALLERS.md).

## Before the first run (once per checkout)

The installer tool runs on the native launcher, which a fresh checkout does not have yet. Build it from the
repository root:

```sh
mkdir -p spike/chicory-selfhost/aot/out && cc -o spike/chicory-selfhost/aot/out/build spike/chicory-selfhost/aot/build.c && spike/chicory-selfhost/aot/out/build
```

The first installer build on a cold machine takes minutes (INSTALLERS.md records 409 s cold, 8.1 s warm). The steps
below assume `hello-app/`, `hello-app.tar.gz` and `inst/` do not exist yet, because `vs-install build` refuses an
output directory that already holds an installer.

## Build, check, install and run it

From the root of the repository:

```console
$ export PATH=$PWD/bin:$PATH
$ cd ex/installer
$ mkdir -p build inst
$ VS_ENGINE=wasmtime vs compile ../../toolchain/vs-install.vs -o build/vs-install.wasm
$ ../../spike/chicory-selfhost/aot/out/vs-aot --host --inherit-env --dir /::/ build/vs-install.wasm build $PWD/../.. src/app/main.vs $PWD/hello-app
$ ../../spike/chicory-selfhost/aot/out/vs-aot --host --inherit-env --dir /::/ build/vs-install.wasm check $PWD/../.. hello-app
$ tar -xzf hello-app.tar.gz -C inst --strip-components=1
$ inst/bin/hello-app
hello from ex/installer 499500
```

## Proven

Every command in the `console` block is run as written, and its output checked, by `toolchain/check-examples.vs`
(see `ex/README.md`), with each step under the 180 s cap. This example is proven on a venue
(job [JOB-R6-2](../../docs/release/r6/JOB-R6-2.md)), not on the development box: it needs R5, which lands in batch C,
and its cold build is one of the longest jobs.

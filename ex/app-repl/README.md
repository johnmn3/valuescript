# ex/app-repl — a dynamic executable with the REPL compiled in (R4, shape b)

One namespace, `app.main` in `src/app/main.vs`, and a `deps.edn`. `vs dist dynamic` compiles it with `--repl` and links it dynamically, so `eval`, `load-string` and `macroexpand` work at run time (`VS_REPL_ATTACH=1 ./hello-repl` also starts a REPL on stdin after the program's forms).

## Before the first run (once per checkout)

`vs dist` and the installer tool run on the native launcher, which a fresh checkout does not have yet. Build it from the
repository root, as [docs/release/DISTRIBUTION.md](../../docs/release/DISTRIBUTION.md) (R4) says:

```sh
mkdir -p spike/chicory-selfhost/aot/out && cc -o spike/chicory-selfhost/aot/out/build spike/chicory-selfhost/aot/build.c && spike/chicory-selfhost/aot/out/build
```

The first build of a shape compiles the whole toolchain's native objects once, which takes a long time on a cold machine
(DISTRIBUTION.md records 36 min at load 16–20). After that, the steps below are cache hits.

## Build and run it

From the root of the repository:

```console
$ export PATH=$PWD/bin:$PATH
$ cd ex/app-repl
$ vs dist dynamic src/app/main.vs -o hello-repl
$ ./hello-repl
hello from ex/app-repl 499500
eval at run time: 3
```

## Proven

Every command in the `console` block is run as written, and its output checked, by `toolchain/check-examples.vs`
(see `ex/README.md`), with each step under the 180 s cap. These examples are proven on a venue
(job [JOB-R6-2](../../docs/release/r6/JOB-R6-2.md)), not on the development box: they need R4/R5, which land in batch C, and their
cold builds are the longest jobs.

# ex/app-jvm — one runnable jar for the JVM (R4, shape c)

One namespace, `app.main` in `src/app/main.vs`, and a `deps.edn`. `vs dist jvm` compiles it, proves its capabilities, packs it as the jar's `vs` leg and writes a runnable jar with Endive's JIT and the W7 runner inside. Building needs the Clojure CLI; running needs only a JDK 21 (`java`).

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
$ cd ex/app-jvm
$ vs dist jvm src/app/main.vs -o hello.jar
$ java -jar hello.jar
hello from ex/app-jvm 499500
```

The first `java -jar` is a JIT-cache miss (about 5.6 s in DISTRIBUTION.md); later runs are hits.

## Proven

Every command in the `console` block is run as written, and its output checked, by `toolchain/check-examples.vs`
(see `ex/README.md`), with each step under the 180 s cap. These examples are proven on a venue
(job [JOB-R6-2](../../docs/release/r6/JOB-R6-2.md)), not on the development box: they need R4/R5, which land in batch C, and their
cold builds are the longest jobs.

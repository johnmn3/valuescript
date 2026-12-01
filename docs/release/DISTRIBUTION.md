# DISTRIBUTION: three shapes of one program (R4)

This doc covers one program (here [`hello.vs`](hello.vs)), one command and one artifact. The tool behind every
shape is `toolchain/dist.vs`, and the front runs it as `vs dist`. It runs on the native launcher with the vs.host
bridge, so it can spawn the compile, `vs-aot` and `cc`.

| Shape | One command | Size (B) | Startup, median of 3 processes (min–max), load1 | Deps |
|---|---|---|---|---|
| **(a) static**: one executable, minimal deps | `bin/vs dist static docs/release/hello.vs -o hello` | 7,837,424 | **57.9 ms** (52.9–78.1), load1 11.2 | none: `ldd` says "not a dynamic executable". libc, pthreads, libm and sqlite are linked in |
| **(b) dynamic + REPL**: the REPL compiled in | `bin/vs dist dynamic docs/release/hello.vs -o hello-repl` | 33,940,824 | **208.8 ms** (173.3–406.4), load1 11.2 | `libsqlite3.so.0`, `libm.so.6`, `libc.so.6`, `ld-linux-x86-64.so.2` (and `libcurl.so.4` through dlopen, only on the first fetch) |
| **(c) JVM for wasm**: one runnable jar, Endive's JIT and the W7 runner inside, with the tier-2 JIT cache | `bin/vs dist jvm docs/release/hello.vs -o hello.jar`, then `java -jar hello.jar` | 6,473,178 (jar), plus 9.5 MB of JIT cache after the first run | cache hit **5,066 ms** (4,620–5,276); cache miss **5,591 ms** (4,912–5,851); load1 13.2–14.4. The Clojure runtime's own start in that jar (`clojure.main -e 1`) took 2,790 ms at the same load | a JDK 21 (`java`) at run time, nothing else. To build it, the Clojure CLI, which fetches `run.endive/{compiler,runtime,wasm,wasi,log} 1.2.0`, `org.ow2.asm/asm* 9.11.1` and `org.clojure/clojure 1.12.0` from Maven Central into the jar |

Receipts are in [`receipts-2026-11-30/`](receipts-2026-11-30/):

- `machine.txt`: the machine (8 cores).
- `startup-hello*.txt`: `clojure -M:native-rows spawn 3 …`, with each rep's load1 at start and end, wall ms, exit
  code, thread peak and the program's line.
- `startup-app-direct.txt`: the JVM row. Three `java -jar hello.jar` misses, each on a new empty cache, then three
  hits, timed by the shell's `time`, with `VS_JIT_TRACE=1` printing `endive-app: miss|hit <key>`.
- `startup-app-miss.txt` and `startup-app-hit.txt`: the same through the spawn harness at load1 16.6–22.0. These
  were slower (miss median 16,639 ms, hit median 6,710 ms).
- `startup-jvm.txt`: the earlier JVM shape, a bare leg jar run by `clojure -M:endive-jit`, hit median 6,192 ms.
  The runnable jar replaced it.
- `deps.txt`: `ldd`, `file`, `clojure -Stree`, the JDK and the CLI.
- `jvm-warm.txt`: the first JVM run, a JIT-cache miss.

**The gate: walkthrough 6 passed** (14:46–15:08 ET, @fdc0270c51, fresh worktree and fresh cache, every command
below run as written, `walk-6.txt`). All three shapes built and ran, both tests passed, the freshness check said
PASS/PASS, and the records check said `definitions 18745 · stale 0 · doubled 0` (`records-walk-6.txt`).

Startup is the whole process, from spawn to exit. Every run printed `hello from valuescript [] 499500` and exited 0.
The box was shared with other builds, so load1 is given with each figure.

## What each command does

* **static**:
  1. `vs compile` builds the program. It is a named build: `<out>.wasm` and its `.names` are written beside `<out>`.
  2. `vs-aot --objects <wasm>` builds the native objects, or finds them in the object cache. It prints them in link
     order; for hello.vs that is 527 objects.
  3. They are linked with `cc -O2 -DVS_GUARD -DVS_LOAD_LINKED -static`, together with
     `spike/chicory-selfhost/aot/vs-load.c`.

  `-DVS_LOAD_LINKED` builds the loader without dlopen: `vsmod_describe` is resolved at link time. Its options are
  fixed: the process's environment, `/` preopened as `/` (the grant `vs run` gives a program), and the vs.host
  bridge. The executable's command line belongs to the program.
* **dynamic**: the same steps, except that the compile is `vs compile --repl` and the link is dynamic (`-ldl`).
  * `VS_REPL_ATTACH=1 ./hello-repl` starts a REPL on stdin after the program's own forms. Measured 11:13 ET:
    `(+ 1 2)` answered `3`, and `(str "a" (inc 41))` answered `"a42"`.
  * `eval`, `load-string`, `load-file` and `macroexpand` all work at run time.
* **jvm**:
  1. `vs compile` builds the program.
  2. `vs.toolchain.build-proof/prove-module!` works out the capabilities the module's imports prove. For hello.vs
     that is 12 `wasi:*` capabilities.
  3. `vs.toolchain.build-jar` packs a deterministic STORE zip, `META-INF/vs/caps.edn` plus the module as the `vs`
     leg. It is kept beside the output as `<stem>.leg.jar`.
  4. `clojure -M:endive-uber <stem>.leg.jar <out.jar>` (in `hosts/jvm`) writes the runnable jar: the leg jar's
     entries, `vs.host.endive-app` and the W7 runner AOT-compiled with direct linking, and every jar on the runner's
     classpath. The manifest's `Main-Class` is `vs.host.endive_app`.
  5. `java -jar <out.jar>` runs the jar's own leg through `vs.host.endive-jit/run-jar`. It grants world ∩ policy,
     JIT-compiles the module through Endive, and runs `_start` under Endive's WASI preview1. The artifact is kept
     in the tier-2 cache at `$VS_JIT_CACHE`, else `$XDG_CACHE_HOME/vs/jit`, else `~/.cache/vs/jit`: the first
     run is a miss, later runs are a hit. `VS_JIT_TRACE=1` prints which.

  The input can also be `app.wasm` instead of a `.vs` source. The leg jar still runs the old way:
  `clojure -M:endive-jit <abs>/hello.leg.jar --cache <dir> --run-export _start` from `hosts/jvm`.

## Requirements (fresh machine)

1. A C compiler with static libc and sqlite. On Debian, `libc6-dev` and `libsqlite3-dev`.
2. A JDK 21 or later, `javac` included, for the module compiler. Linux x86_64 or aarch64.
3. For building the JVM shape, the Clojure CLI. Running the jar needs only `java`.
4. Build the native front and its tools. A fresh checkout has no `out/` directory, so make it first: `mkdir -p spike/chicory-selfhost/aot/out && cc -o spike/chicory-selfhost/aot/out/build spike/chicory-selfhost/aot/build.c && spike/chicory-selfhost/aot/out/build`.
   This takes about 13 s. The Endive jar is fetched once and checked against its pin.

Without `out/vs`, `bin/vs` falls back to the wasmtime leg, which has no `dist` verb. Walkthrough 1 (11:52 ET, `walk-1-failed.txt`) found this: the `cc` step had no `out/`, and every `vs dist` then said `unknown verb 'dist'`.

The first `vs` adopts the committed seed front (`src/vs/main/front.wasm`, re-minted at aa977e574c) when the tree's
front sources match its `front.sources`. The first compile builds the builder's native object. Both are cache hits
afterwards. On a loaded machine the first `vs dist static` takes a long time (36 min at load1 16–20 in walk 3),
because it compiles the whole toolchain's native objects once.

## The front cache

The launcher keeps each tree's front at `<cache>/front/<the tree's realpath, each / as %>/` (THE FRONT IS THE TREE'S,
vs.c). A tree with no front adopts a sibling tree's when every front source, taken under this tree, is byte-identical
(sibling_adopt), else the committed seed when its `front.sources` still holds, else it rebuilds; a tree with other
sources never runs another tree's front. Batch C's content-digest `front_key()` (`vs-front-key-v1`) was left unused by
the batch C merge and is removed (coordinator 7:04 PM ET follow-up, 2026-11-30); sibling adoption, which never fired
before (an adopted front's manifest was absolute, a rebuilt one's relative, and each failed one check), now does.
`front.sources` is written relative to the tree. The test is `spike/chicory-selfhost/aot/test/front-key.c`:
`cc -Wno-format-truncation -o out/front-key-test test/front-key.c && out/front-key-test` in `spike/chicory-selfhost/aot`
(5/5 pass; 4/5 before, on 20bed3a361).

## Memory: a build the kernel kills

A cold first `vs dist` compiles about 1,300 C files, 8 at a time. Some of them take about 1.4 GB in `cc1`, and
ModC's `java` takes up to about 2.9 GB. On a machine whose memory is shared with other builds, the kernel's OOM
killer can take one (walks 4 and 5). Since fdc0270c51, `vs-aot` handles this:

* A `cc` that died, or whose `cc1` died (gcc's driver reports that as exit 1 with `Killed signal terminated
  program`), is compiled again alone, once, and the rest go on at half the parallelism.
* A `javac` or ModC step that was killed runs again once. A build killed twice exits 72 and is not kept as
  `<key>.failed`, so the next `vs` builds it again.
* An error, or a second kill of the same file, still fails.
* `VS_AOT_JOBS=2` lowers the parallelism up front.

The test is `spike/chicory-selfhost/aot/test/aot-retry.c`:
`cc -Wno-format-truncation -o out/aot-retry-test test/aot-retry.c && out/aot-retry-test` (9/9 pass).

## The records check

`toolchain/records.vs` reads absolute paths and needs `/` preopened as `/`. `bin/vs run` preopens the working
directory as `/` (the run contract), so under `bin/vs run` the tool sees no records and prints
`definitions 0 · stale 0 · doubled 0`, which proves nothing. `vs-run-preopen-probe.vs` shows this. Run it as a
static binary instead; its grant is `/` as `/`:

    bin/vs dist static toolchain/records.vs -o records-bin && ./records-bin check records

## Known limits (measured, not fixed here)

* **The static binary has two runtime catches:**
  * The bridge's `fetch` dlopens `libcurl.so.4`, and its net calls use `getaddrinfo`. In a static glibc both need
    the build machine's shared glibc at run time. The link warns about this; the warning goes to /dev/null.
  * Programs that don't fetch or resolve names don't need either.
* **The JVM shape passes no argv and no environment to the program.** `run-jar` runs `_start` with neither (W7-B).
  The JVM and Clojure runtime start is most of the JVM startup figure; a hit and a miss differ by about 0.5 s.
* **`vs compile --repl` once failed with `macro eve.host/defcore is not loaded`.** On this box's shared cache, at
  11:46 and 11:48 ET (front built from f51607f934) and 12:56 ET (walk 3's front, the bytes now committed as the
  seed), `bin/vs compile hello2.vs -o … --repl` with `VS_FRONT=<that front>` died with
  `X … macroexpand: the macro eve.host/defcore is not loaded`, exit 75. On a fresh cache (walk 3) it passed. At 13:33 and
  13:36 ET the same command with the same front and the same shared cache passed, the second with
  `VS_COMPILE_CACHE=0`, which minted the lib stream fresh (`repl-defcore-recheck.txt`). It hasn't reproduced since.
  The likely cause is a stale or half-written shared stream cache (`~/.cache/vs-hosts/{eve-stream,lib-stream}`)
  written by another tree's build. That isn't proven, and the owner is unknown.
* **The REPL answer missed once under load.** At load1 101 (walk 3, 12:53 ET) `printf "(+ 1 2)\n" | VS_REPL_ATTACH=1 ./hello-repl`
  printed no `3`. Three reruns printed `3`.

## Walkthrough

* **Walkthrough 1** (11:52 ET, @5f011b698d): the native build had no `out/`. Fixed in 912e5f5f95.
* **Walkthrough 2** (11:53–12:04 ET, @912e5f5f95): fresh worktree `/workspace/r4-walk`, fresh `XDG_CACHE_HOME`.
  Receipts: `walk-2-front-seed.txt` and `walk-2-front-build.txt`.
  * The native build passed in 22 s.
  * `vs dist static` exited 75. The first `vs` rebuilds the front from the committed seed, and the seed's compile
    died with `cannot write …/vs-tools/attach-sourcemap-….wasm`.
  * The cause is the cross-file-system rename that f51607f934 fixes. On this box `/tmp` is on one disk and `/home/box`
    (the cache) is on another. The fix lives in the front's sources, but the seed predated it.
  * Stopped after that failure (two failures the same way). Fixed by re-minting the seed (aa977e574c).
* **Walkthrough 3** (12:05–12:54 ET, @ce018c0827, `walk-3.txt`): fresh worktree, fresh cache,
  TMPDIR on the cache's disk. **Passed**: the native build (27 s), `dist static` (exit 0 at 12:42), `./hello`,
  `dist dynamic` (exit 0 at 12:53), the REPL step (see the known limit above), `dist jvm`, and the JIT miss then hit.
* **Seed proof** (12:59–13:26 ET, @aa977e574c, `seed-proof.txt`): fresh cache on `/home/box`, TMPDIR=`/tmp` on the
  other disk. The launcher adopted the committed seed (`cmp` equal) and `dist static` built `./hello`, which ran.
  The first try was killed by the kernel's OOM killer (cc1, load1 145). It passed on retry with `VS_AOT_JOBS=2`.
* **Walkthrough 4** (13:42–14:07 ET, @44b56be30d, fresh worktree and cache, TMPDIR unset, so `/tmp` was on the other
  disk; `walk-4.txt`):
  * Passed: the native build, `dist static`, `./hello`, `dist jvm`, the miss then the hit, and the front-key test.
  * `dist dynamic` failed at 13:57 ET (load1 143) with `the linked module does not validate: … the native engine's
    build exited 73`. Its `cc.log` said `cc: fatal error: Killed signal terminated program cc1`, and dmesg showed
    the OOM killer took that cc1 (1.45 GB RSS). So `./hello-repl` was missing (127).
  * The freshness check failed on `bazel/gen/{gen.manifest,keys.edn}`, which were stale after the vs.main edits.
    They were regenerated at d3bf20afd6 (`bin/vs run toolchain/build-starlark.vs .`).
  * The records check read 0 definitions (see the records check above).
* **Walkthrough 5** (14:21–14:24 ET, @d3bf20afd6, fresh; `walk-5.txt`): `dist static` exited 1. ModC's `java` for the
  kernel module died with no output (`emit-c refused or failed`, vs-aot exit 72), and the OOM killer killed a java
  of 2.9 GB RSS then. Neither the bazel/gen regeneration nor 677ca941e1 runs before emit-c, so neither is the
  cause. The cause is memory, and the fix is fdc0270c51 (see above).
* **Walkthrough 6** (14:46–15:08 ET, @fdc0270c51, fresh worktree and cache, TMPDIR unset; `walk-6.txt`): **passed.**
  * `dist static`: 7,837,424 B, `ldd`: not a dynamic executable. `./hello` printed its line.
  * `dist dynamic`: 33,940,824 B. `printf "(+ 1 2)\n" | VS_REPL_ATTACH=1 ./hello-repl` printed `3`.
  * `dist jvm`: `hello.jar` 6,473,156 B. `VS_JIT_TRACE=1 java -jar hello.jar` was a miss (15:01:40–46), then a hit
    (15:01:46–51).
  * front-key 5/5 and aot-retry 9/9.
  * `check-build-gen-fresh`: PASS and PASS.
  * Records (`records-walk-6.txt`, built from the same tree and cache): `definitions 18745 · stale 0 · doubled 0`.

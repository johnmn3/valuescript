# DISTRIBUTION: three shapes of one program (R4)

This doc covers one program (here [`hello.vs`](hello.vs)), one command and one artifact. The tool behind every
shape is `toolchain/dist.vs`, and the front runs it as `vs dist`. It runs on the native launcher with the vs.host
bridge, so it can spawn the compile, `vs-aot` and `cc`.

| Shape | One command | Size (B) | Startup, median of 3 processes (min–max), load1 | Deps |
|---|---|---|---|---|
| **(a) static**: one executable, minimal deps | `bin/vs dist static docs/release/hello.vs -o hello` | 7,837,424 | **57.9 ms** (52.9–78.1), load1 11.2 | none: `ldd` says "not a dynamic executable". libc, pthreads, libm and sqlite are linked in |
| **(b) dynamic + REPL**: the REPL compiled in | `bin/vs dist dynamic docs/release/hello.vs -o hello-repl` | 33,940,824 | **208.8 ms** (173.3–406.4), load1 11.2 | `libsqlite3.so.0`, `libm.so.6`, `libc.so.6`, `ld-linux-x86-64.so.2` (and `libcurl.so.4` through dlopen, only on the first fetch) |
| **(c) JVM for wasm**: a jar run on Endive's JIT, with the tier-2 JIT cache | `bin/vs dist jvm docs/release/hello.vs -o hello.jar`, then from `hosts/jvm`: `clojure -M:endive-jit <abs>/hello.jar --cache <dir> --run-export _start` | 1,987,634 (jar), plus 9,908,922 of JIT cache | **6,192.2 ms** (5,318.7–6,400.6), load1 13.3–13.9, with the cache warm (`endive-jit: hit`) | JDK 21 and the Clojure CLI. From Maven Central: `run.endive/{compiler,runtime,wasm,wasi,log} 1.2.0`, `org.ow2.asm/asm* 9.11.1`, `org.clojure/clojure 1.12.0` (`clojure -Stree -M:endive-jit`) |

Receipts are in [`receipts-2026-11-30/`](receipts-2026-11-30/):

- `machine.txt`: the machine (8 cores).
- `startup-*.txt`: `clojure -M:native-rows spawn 3 …`, with each rep's load1 at start and end, wall ms, exit code,
  thread peak and the program's line.
- `deps.txt`: `ldd`, `file`, `clojure -Stree`, the JDK and the CLI.
- `jvm-warm.txt`: the first JVM run, a JIT-cache miss.

Startup is the whole process, from spawn to exit. Every run printed `hello from valuescript [] 499500` and exited 0.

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
  3. `vs.toolchain.build-jar` packs a deterministic STORE zip: `META-INF/vs/caps.edn` plus the module as the `vs` leg.
  4. The W7 runner (`vs.host.endive-jit`) grants world ∩ policy and JIT-compiles the module through Endive. It keeps
     the artifact in the tier-2 cache under `--cache`: the first run is a `miss`, later runs are a `hit`.
  5. `--run-export _start` runs the program under Endive's WASI preview1. The runner passes the program no arguments
     and no environment.

  The input can also be `app.wasm` instead of a `.vs` source.

## Requirements (fresh machine)

1. A C compiler with static libc and sqlite. On Debian, `libc6-dev` and `libsqlite3-dev`.
2. A JDK 21 or later, `javac` included, for the module compiler. Linux x86_64 or aarch64.
3. For the JVM shape, the Clojure CLI.
4. Build the native front and its tools. A fresh checkout has no `out/` directory, so make it first: `mkdir -p spike/chicory-selfhost/aot/out && cc -o spike/chicory-selfhost/aot/out/build spike/chicory-selfhost/aot/build.c && spike/chicory-selfhost/aot/out/build`.
   This takes about 13 s. The Endive jar is fetched once and checked against its pin.

Without `out/vs`, `bin/vs` falls back to the wasmtime leg, which has no `dist` verb. Walkthrough 1 (11:52 ET, `walk-1-failed.txt`) found this: the `cc` step had no `out/`, and every `vs dist` then said `unknown verb 'dist'`.

The first `vs` builds its front from the committed seed, and the first compile builds the builder's native object.
Both are cache hits afterwards.

## Known limits (measured, not fixed here)

* **The static binary has two runtime catches:**
  * The bridge's `fetch` dlopens `libcurl.so.4`, and its net calls use `getaddrinfo`. In a static glibc both need
    the build machine's shared glibc at run time. The link warns about this; the warning goes to /dev/null.
  * Programs that don't fetch or resolve names don't need either.
* **The JVM shape passes no argv and no environment to the program.** That is what `endive-jit --run-export` does
  (W7-B). The clojure CLI's JVM start dominates the JVM startup figure.
* **`vs compile --repl` failed with this tree's own front.** On release/r4-dist (f51607f934, base 0345be93d3), at
  11:46 and 11:48 ET, the compile died with `X … macroexpand: the macro eve.host/defcore is not loaded`, exit 75.
  The same compile, run by the front cached on this box (built from /workspace/1brc-z at ae99ee3df7a), wrote
  15,841,357 B. The dynamic row above was built at 11:13 ET by that cached front. See the walkthrough for its state
  on a fresh cache.
* **A front cache shared between two trees runs the other tree's front.** `<cache>/front/front.sources` names
  another tree's paths, the launcher hashes those files, and they match. The fix for the walkthrough is a fresh
  cache, which is what a fresh machine has.

## Walkthrough

* **Walkthrough 1** (11:52 ET, @5f011b698d): the native build had no `out/`. Fixed in 912e5f5f95.
* **Walkthrough 2** (11:53–12:04 ET, @912e5f5f95): fresh worktree `/workspace/r4-walk`, fresh `XDG_CACHE_HOME`.
  Receipts: `walk-2-front-seed.txt` and `walk-2-front-build.txt`.
  * The native build passed in 22 s.
  * `vs dist static` exited 75. The first `vs` rebuilds the front from the committed seed, and the seed's compile
    died with `cannot write …/vs-tools/attach-sourcemap-….wasm`.
  * The cause is the cross-file-system rename that f51607f934 fixes. On this box `/tmp` is on one disk and `/home/box`
    (the cache) is on another. The fix lives in the front's sources, but the seed `src/vs/main/front.wasm` predates
    it, so the seed cannot bootstrap the fixed front there.
  * The dynamic step's front rebuild was about to fail the same way, so it was stopped (two failures the same way).
  * **Open: either re-mint the seed (front.wasm and front.sources), or, until then, set TMPDIR on the cache's file
    system for the first `vs`.**

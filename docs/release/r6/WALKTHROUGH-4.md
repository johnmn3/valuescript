# R6 walkthrough 4: the R4/R5 examples on the box, fresh clone of main 14ce15ef8e (2026-12-01 ET)

The box was reset at about 2:08 AM ET: no ~/.cache/vs, no aot/out, no earlier clone. The tree is a fresh clone of main =
release 14ce15ef8e (which contains release/r6-examples 7b355d978b), then this branch's commits. Box: 8 cores, load 12–30
from other seats during the runs, /workspace 59G free. The native front was built as the README says (`mkdir -p … && cc
-o …/build …/build.c && …/build`): 26 s, after reinstalling libsqlite3-dev, which the reset had dropped.

## docs/examples/app-static

| run                                                                         | result                                                                                                 |
| --------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------ |
| hand walk, attempt 1 (cold: no object cache), `nice timeout 900`            | **timeout, rc 124 at 900 s**. vs-aot compiled 1147 of 1336 C files in 498.6 s at load 27–30           |
| hand walk, attempt 2 (warm vs-aot objects), the README's commands verbatim  | `vs dist static` rc 0, 337 s, 7854968 B (527 objects); `./hello` → `hello from docs/examples/app-static 499500` |
| check-examples on 14ce15ef8e's checker, after `git clean` of docs/examples/app-static  | **2/4 FAIL**: `vs: unknown verb 'dist'` (the checker forced VS_ENGINE=wasmtime, sending `vs` to the leg) |
| check-examples after the fix (f1714a4fd4), after `git clean`                | **4/4 PASS**, 55 s total; the slowest step was `vs dist static` at 22 s, under the 180 s cap            |

`hello`: ELF 64-bit x86-64, statically linked (`ldd`: not a dynamic executable), sha256
e13c4fe295d962f8f059c5978927d6d6af41d48de9da32bf27b64301d211640f (attempt 2's build).

The checker fix: toolchain/check-examples.vs started every README with VS_ENGINE=wasmtime on top of the host's
environment. A reader sets no such variable, and bin/vs sends `vs` to scripts/vs-wasm-leg whenever VS_ENGINE=wasmtime,
and the leg has no `dist` verb. The checker now adds nothing to the host's environment. Logs (as .txt, since .gitignore drops *.log): [walkthrough-4/](walkthrough-4/).

Still open on a fresh machine: the first cold `vs dist static` takes longer than 900 s at load 30 (the 36 min
DISTRIBUTION.md records at load 16–20 still applies). The README says so and does not claim otherwise.

## Re-run on release tip 39b3267895 (merge a5d1a65ccb), 03:2x ET, fresh clone in ~/dsl

At 03:13–03:14 ET another session's `rm -rf` removed the first clone (all of /workspace/bazel-vs-impl). The checks were
redone from a fresh clone outside /workspace, tools compiled once each from this tree: check-build-gen-fresh PASS x2,
records 18850 · stale 0 · doubled 0, `bin/vs -e "(+ 1 2 3)"` 6 in 489 ms then 16 ms, and check-examples docs/examples/app-static
**4/4 PASS** (6 s) ([log](walkthrough-4/app-static-check-on-39b3267895.txt)).

## docs/examples/app-repl (tree a5d1a65ccb)

| run                                                            | result                                                                                                     |
| -------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------- |
| warm-up: `vs dist dynamic src/app/main.vs -o hello-repl`, `nice timeout 900` | rc 0, 360 s at load 8, 34843360 B (1385 objects); `./hello-repl` prints both README lines   |
| check-examples docs/examples/app-repl after `git clean`                   | **4/4 PASS**, 14 s total; `vs dist dynamic` 13 s                                                            |

`hello-repl`: ELF 64-bit PIE, dynamically linked, sha256 8bb3721f691971dab4efa1c76cc64d9d544f0fee0d4a257b68180df64d5a9d23.
Logs: [warm-up](walkthrough-4/app-repl-warm.txt), [check](walkthrough-4/app-repl-check.txt).

## docs/examples/app-jvm (tree 3245932ff1): RED, a regression on main, not in the example

The README's `vs dist jvm src/app/main.vs -o hello.jar` exits 1 after 26 s ([log](walkthrough-4/app-jvm-dist-red.txt)).
The leg jar builds; `clojure -M:endive-uber` fails with `Syntax error macroexpanding at (endive_fncache.clj:1:1)`.
src/hosts/jvm/deps.edn's :endive-uber pins Maven's stock run.endive/compiler 1.2.0, but the runner it AOT-compiles
(vs.host.endive-jit) now requires vs.host.endive-fncache, which imports run.endive.compiler.FunctionCache, a class that
only exists in endive-patch/compiler-1.2.0-vs-fncache.7.jar. A probe pointed :endive-uber at that jar
([patch](walkthrough-4/app-jvm-probe-deps.patch.txt), not committed). With it, `vs dist jvm` passes in 9 s, but
`java -jar hello.jar` dies in static init: `hello.jar names no version (no Implementation-Version, no pom.properties)`
from vs.host.endive-jit/compiler-version, which runs at load since 28d47e6737
([log](walkthrough-4/app-jvm-probe-patched-compiler.txt)). Owner: the perf-endive-jit/cohost seat (src/hosts/jvm endive build).

## docs/examples/installer (tree 3245932ff1)

| run                                                                                  | result                                         |
| ------------------------------------------------------------------------------------ | ---------------------------------------------- |
| warm-up: `VS_ENGINE=wasmtime vs compile ../../toolchain/vs-install.vs`, timeout 900  | rc 0, 153 s                                     |
| warm-up: `vs-install.wasm build …`                                                   | rc 0, 31 s; app/hello-app.wasm 1991526 B        |
| check-examples docs/examples/installer after `git clean`                                        | **8/8 PASS**, 25 s; slowest step `inst/bin/hello-app` at 15 s |

Logs: [compile](walkthrough-4/installer-warm-compile.txt), [build](walkthrough-4/installer-warm-build.txt),
[check](walkthrough-4/installer-check.txt).

## docs/examples/hello, docs/examples/lib, docs/examples/caps with the fixed checker (tree 3992fdf024; they now run on the native front)

| run                                                                    | result                                                                                                       |
| ---------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------ |
| check-examples hello, lib, caps; caches cold after the reset, load 9–20 | hello **4/4** (cold `vs run` 76 s), lib **6/6** (slowest 135 s), caps **7/13**: README:32 `vs compile src/caps/main.vs` over the 180 s cap; the other five FAILs need its caps.wasm |
| warm-up: `vs compile src/caps/main.vs -o caps.wasm`, `nice timeout 900` | rc 0, 144 s                                                                                                   |
| check-examples docs/examples/caps after `git clean`                               | **13/13 PASS**, 29 s; `vs compile src/caps/main.vs` 3 s                                                       |

The caps failure is the cold-cache effect of [HANG-CAPS-VS-RUN.md](HANG-CAPS-VS-RUN.md), not the checker. Logs:
[cold run](walkthrough-4/hello-lib-caps-check-cold.txt), [warm-up](walkthrough-4/caps-warm.txt), [caps](walkthrough-4/caps-check.txt).

# ex/ — example projects

Each directory is a small project with a README whose commands run as written from a fresh clone. The commands are
the test: `toolchain/check-examples.vs` reads every ` ```console ` block of a README (the reader is
`vs.toolchain.readme-cmds`, its suite `test/vs/readme_cmds_test.vs`), runs each `$ ` line word for word from the
repository root, and checks its exit code and its stdout against the lines under it.

| project                             | what it shows                                                                            | status                                                |
| ----------------------------------- | ---------------------------------------------------------------------------------------- | ----------------------------------------------------- |
| [hello](hello/)                     | the simplest project: `deps.edn`, one namespace, `vs run`                                | proven on the box                                     |
| [lib](lib/)                         | a library with `bazel.vs.edn` and its capability budget: built, consumed, budget checked | proven on the box; the Bazel build is a venue receipt |
| [app-static](app-static/)           | R4 shape (a): `vs dist static`, one static executable                                    | venue job JOB-R6-2 (needs R4, batch C)                |
| [app-repl](app-repl/)               | R4 shape (b): `vs dist dynamic`, the REPL compiled in, `eval` at run time                | venue job JOB-R6-2 (needs R4, batch C)                |
| [app-jvm](app-jvm/)                 | R4 shape (c): `vs dist jvm`, one runnable jar                                            | venue job JOB-R6-2 (needs R4, batch C)                |
| [installer](installer/)             | R5: `vs-install build/check`, install, run                                               | venue job JOB-R6-2 (needs R5, batch C)                |
| [caps](caps/)                       | a capability grant, a refused capability by name, the lockfile and the jar caps.edn      | proven on the box                                     |
| [reagami_counter](reagami_counter/) | cljs-thread's demo in the browser host                                                   | its own `check.vs`                                    |

## The README rules

- A step is a `$ ` line in a `console` block; the lines under it, up to the next `$ ` or the fence, are its exact
  stdout (a line `...` stands for any lines; no lines written means stdout is not compared).
- `cd <dir>` and `export NAME=value` change the directory and environment for the steps after them; `NAME=value`
  words before a command are its own environment; a trailing `# exit N` expects exit code N (default 0).
- Every step runs under `timeout 180`: a step over three minutes fails.

## Running the proof

The checker needs a host that runs programs (vs.host's `:proc` family): the native launcher `vs-aot --host`.
From the repository root:

```
mkdir -p spike/chicory-selfhost/aot/out
cc -O2 -Wall -Ispike/chicory-selfhost/aot -rdynamic -o spike/chicory-selfhost/aot/out/vs-load \
   spike/chicory-selfhost/aot/vs-load.c -ldl -lpthread -lm -lsqlite3
cc -O2 -Wall -Ispike/chicory-selfhost/aot -DVS_AOT_DIR="\"$PWD/spike/chicory-selfhost/aot\"" -Wno-format-truncation \
   -o spike/chicory-selfhost/aot/out/vs-aot spike/chicory-selfhost/aot/vs-aot.c -ldl -lpthread -lm -lsqlite3
VS_ENGINE=wasmtime bin/vs compile toolchain/check-examples.vs -o /tmp/check-examples.wasm
spike/chicory-selfhost/aot/out/vs-aot --host --inherit-env --dir /::/ /tmp/check-examples.wasm "$PWD" ex/hello ex/lib ex/caps
```

(the two `cc` lines are `spike/chicory-selfhost/aot/build.c`'s own steps for those two binaries; its full build
makes them too). The last line prints one line a step and `CHECK-EXAMPLES: n/n -> PASS`, and exits 1 on any failure.

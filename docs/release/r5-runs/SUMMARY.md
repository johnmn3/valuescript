# R5 walkthrough receipts (2026-11-30, ET)

Fresh clone of bazel-grok/jolt-clj-body-r5-installer @ 7358ae8da4 (/workspace/r5-walk/vs), the R3 consumer app
(deps.edn on johnmn3/vs-lib-demo v0.1.0 @ 03f646b77a), build side with a new XDG_CACHE_HOME and GITLIBS, user side
`env -i HOME=<new> PATH=/usr/bin:/bin XDG_CACHE_HOME=<new>`. Each file holds the command, its start time, its output,
its exit code and its wall. Box load average 14 to 167 on 8 cores during these runs.

| File | Step | Wall | Result |
|---|---|---|---|
| 01-build-installer.txt | build the installer (6 commands + `clojure -Spath`) | 472.8 s | BUILT, CHECK PASS, greet-app.tar.gz 18.4 MB |
| 02-install.txt | untar into an empty directory | 1.05 s | no wasmtime on the user's PATH |
| 03-first-run.txt | first run (native compile) | 1.76 s | `Hello, VS!`, one cache entry 3.43 MB |
| 04-second-run.txt | second run (cached) | 0.125 s (+3 more: 0.107 / 0.129 / 0.125 s) | `Hello, VS!`, still one entry |
| 05-cache-invalidation.txt | wasm changed (v2 "R5"), then an engine flag changed | rebuild 30.4 s warm · v2 first 2.28 s, second 0.22 s · inlining first 12.7 s, second 0.49 s | new entry per module and per codegen config; v1 keeps its own |
| 06-option-vs-aot.txt | the vs-aot path on the installed module, empty object cache | first 277.3 s, second 0.119 s | `Hello, VS!`; 48 MB cache |
| 06b-vs-aot-warm-objects.txt | vs-aot with 521/528 objects already cached (dev tree) | first 16.1 s, second 0.038 s | `Hello, VS!` |
| link-latency-emit-c.txt | 1brc's report: vs-aot emit-c of toolchain/link-latency.vs | compile 114.9 s, --build 8.5 s | rc 0: does not reproduce on 0345be93d3 + R3 |

Caveats: the clone built term/hosts/c/vs-embed against the box's cached wasmtime C API (~/.cache/vs-hosts), and the
Clojure CLI used the box's ~/.m2 jars; both are build-side tools, not in the installer. The vs-aot rows use the
native toolchain built in the dev tree (spike/chicory-selfhost/aot/out, `cc -o out/build build.c && out/build`).

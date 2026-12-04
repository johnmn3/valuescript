# R6 box walkthrough 1 — fresh clone of release/r6-examples, docs/examples/README.md 'Running the proof' commands as written

Box: the shared grok box (load 25–30 on 8 cores during the run), wasmtime 45.0.1, VS_ENGINE=wasmtime. The clone path
is new, so every run-cache entry is cold; the box-wide compile and library caches (~/.cache/vs, ~/.cache/vs-hosts) were
warm, which a new machine would not have. A Bazel walkthrough is filed separately (JOB-R6-BAZEL-1).

```
# fresh clone 448c275d001b2f3502c8ce7b723a234d1386ca02 at 2026-11-30 10:30:13 EST in /workspace/scratch-r6/fresh
 10:30:13 up 2 days,  9:18,  0 users,  load average: 22.03, 16.76, 18.87
+ date +%T
10:30:13
+ mkdir -p src/engine/aot/out
+ cc -O2 -Wall -Ispike/chicory-selfhost/aot -rdynamic -o src/engine/aot/out/vs-load src/engine/aot/vs-load.c -ldl -lpthread -lm -lsqlite3
+ cc -O2 -Wall -Ispike/chicory-selfhost/aot '-DVS_AOT_DIR="/workspace/scratch-r6/fresh/spike/chicory-selfhost/aot"' -Wno-format-truncation -o src/engine/aot/out/vs-aot src/engine/aot/vs-aot.c -ldl -lpthread -lm -lsqlite3
+ date +%T
10:30:18
+ VS_ENGINE=wasmtime
+ nice bin/vs compile toolchain/check-examples.vs -o /tmp/check-examples.wasm
+ tail -2
vs: compile: libraries served: /home/box/.cache/vs-hosts/lib-stream/ed12b680c49a9260f06f70ec (3 runs, 763 forms)
WINDOWED 2 forms=19 bytes=5295 peak=1633
S 0 0 0 0
E 2544 106569 0 0
Z 6116 2427781 8767 14883
I 1098 1567 1680 9031
B 978 1513 65 35065
L 5046830 4414 5 2741
L 0 0 0 3
N 1 3
LINK-TEMPLATE valuescript-core+rx+lib.wasm (the rx+lib module the core leaves out: rx:vs--regex lib:ex-info)
19
15692
+ date +%T
10:36:56
+ nice src/engine/aot/out/vs-aot --host --inherit-env --dir /::/ /tmp/check-examples.wasm /workspace/scratch-r6/fresh docs/examples/hello docs/examples/lib
EXAMPLE docs/examples/hello — 4 step(s) from docs/examples/hello/README.md
  PASS  README:18  $ export PATH=$PWD/bin:$PATH
  PASS  README:19  $ cd docs/examples/hello  (cwd /workspace/scratch-r6/fresh/ex/hello)
  PASS  README:20  $ vs run src/hello/core.vs  (125 s, exit 0)
  PASS  README:22  $ vs run src/hello/core.vs Ada  (0 s, exit 0)
EXAMPLE docs/examples/hello: 4/4 -> PASS
EXAMPLE docs/examples/lib — 6 step(s) from docs/examples/lib/README.md
  PASS  README:22  $ export PATH=$PWD/bin:$PATH
  PASS  README:23  $ cd docs/examples/lib  (cwd /workspace/scratch-r6/fresh/ex/lib)
  PASS  README:24  $ vs compile src/greet/core.vs -o greet.wasm  (7 s, exit 0)
  PASS  README:25  $ VS_CLJ_ROOTS=src vs run app/main.vs Ada  (15 s, exit 0)
  PASS  README:29  $ vs compile ../../toolchain/build-proof.vs -o build-proof.wasm  (15 s, exit 0)
  PASS  README:30  $ wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --env PWD=$PWD --dir /::/ build-proof.wasm --package .  (4 s, exit 0)
EXAMPLE docs/examples/lib: 6/6 -> PASS
CHECK-EXAMPLES: 2/2 -> PASS
+ echo exit=0
exit=0
+ date +%T
10:43:05
```

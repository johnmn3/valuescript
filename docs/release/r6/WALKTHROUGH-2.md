# R6 box walkthrough 2 — fresh clone of release/r6-examples d2aeb2c6e3 (Wave 7 merged), docs/examples/hello docs/examples/lib docs/examples/caps

The commands are docs/examples/README.md's "Running the proof", run as written. Box: the shared grok box (load 30–170 during the run), wasmtime 45.0.1, VS_ENGINE=wasmtime.
The clone path is new, so every run-cache entry is cold. The box-wide compile and library caches were warm.
The Bazel half is JOB-R6-BAZEL-1 (venue).

```
# fresh clone d2aeb2c6e368a0389b064b050fff1f4173ad93cf at 2026-11-30 12:35:09 EST in /workspace/bazel-vs-impl/lanes/go-jank-rules/fresh2
 12:35:09 up 2 days, 11:23,  0 users,  load average: 70.67, 121.57, 102.74
+ date +%T
12:35:09
+ mkdir -p src/engine/aot/out
+ cc -O2 -Wall -Ispike/chicory-selfhost/aot -rdynamic -o src/engine/aot/out/vs-load src/engine/aot/vs-load.c -ldl -lpthread -lm -lsqlite3
+ cc -O2 -Wall -Ispike/chicory-selfhost/aot '-DVS_AOT_DIR="/workspace/bazel-vs-impl/lanes/go-jank-rules/fresh2/spike/chicory-selfhost/aot"' -Wno-format-truncation -o src/engine/aot/out/vs-aot src/engine/aot/vs-aot.c -ldl -lpthread -lm -lsqlite3
+ VS_ENGINE=wasmtime
+ nice bin/vs compile toolchain/check-examples.vs -o /tmp/check-examples.wasm
+ tail -1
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
15692
+ date +%T
12:38:41
+ nice src/engine/aot/out/vs-aot --host --inherit-env --dir /::/ /tmp/check-examples.wasm /workspace/bazel-vs-impl/lanes/go-jank-rules/fresh2 docs/examples/hello docs/examples/lib docs/examples/caps
EXAMPLE docs/examples/hello — 4 step(s) from docs/examples/hello/README.md
  PASS  README:18  $ export PATH=$PWD/bin:$PATH
  PASS  README:19  $ cd docs/examples/hello  (cwd /workspace/bazel-vs-impl/lanes/go-jank-rules/fresh2/ex/hello)
  PASS  README:20  $ vs run src/hello/core.vs  (75 s, exit 0)
  PASS  README:22  $ vs run src/hello/core.vs Ada  (0 s, exit 0)
EXAMPLE docs/examples/hello: 4/4 -> PASS
EXAMPLE docs/examples/lib — 6 step(s) from docs/examples/lib/README.md
  PASS  README:22  $ export PATH=$PWD/bin:$PATH
  PASS  README:23  $ cd docs/examples/lib  (cwd /workspace/bazel-vs-impl/lanes/go-jank-rules/fresh2/ex/lib)
  PASS  README:24  $ vs compile src/greet/core.vs -o greet.wasm  (3 s, exit 0)
  PASS  README:25  $ VS_CLJ_ROOTS=src vs run app/main.vs Ada  (110 s, exit 0)
  PASS  README:29  $ vs compile ../../toolchain/build-proof.vs -o build-proof.wasm  (22 s, exit 0)
  PASS  README:30  $ wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --env PWD=$PWD --dir /::/ build-proof.wasm --package .  (1 s, exit 0)
EXAMPLE docs/examples/lib: 6/6 -> PASS
EXAMPLE docs/examples/caps — 13 step(s) from docs/examples/caps/README.md
  PASS  README:30  $ export PATH=$PWD/bin:$PATH
  PASS  README:31  $ cd docs/examples/caps  (cwd /workspace/bazel-vs-impl/lanes/go-jank-rules/fresh2/ex/caps)
  PASS  README:32  $ vs compile src/caps/main.vs -o caps.wasm  (35 s, exit 0)
  PASS  README:33  $ wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 caps.wasm   # exit 3  (4 s, exit 3)
  PASS  README:45  $ vs compile ../../toolchain/build-proof.vs -o build-proof.wasm  (33 s, exit 0)
  PASS  README:46  $ wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --env PWD=$PWD --dir /::/ build-proof.wasm --package .  (6 s, exit 0)
  PASS  README:49  $ vs compile ../../toolchain/build-lock.vs -o build-lock.wasm  (27 s, exit 0)
  PASS  README:50  $ wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --env PWD=$PWD --dir /::/ build-lock.wasm caps .  (2 s, exit 0)
  PASS  README:51  $ wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --env PWD=$PWD --dir /::/ build-lock.wasm verify .  (1 s, exit 0)
  PASS  README:52  $ git diff --exit-code bazel.lock.edn  (3 s, exit 0)
  PASS  README:53  $ vs compile ../../toolchain/build-jar.vs -o build-jar.wasm  (28 s, exit 0)
  PASS  README:54  $ wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --env PWD=$PWD --dir /::/ build-jar.wasm --lock bazel.lock.edn --label //src/caps:caps.main --ns caps.main -o caps.jar --leg vs caps.wasm  (68 s, exit 0)
  PASS  README:55  $ unzip -p caps.jar META-INF/vs/caps.edn  (0 s, exit 0)
EXAMPLE docs/examples/caps: 13/13 -> PASS
CHECK-EXAMPLES: 3/3 -> PASS
+ echo exit=0
exit=0
+ date +%T
12:46:35
```

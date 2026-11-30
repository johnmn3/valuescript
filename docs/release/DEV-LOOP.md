# DEV-LOOP: run from source in an IDE (release unit R2)

Branch `release/r2-dev-loop`, cut from integration `claude/zealous-lamport-t99phl` @ 3bfc095ecd. Every command below was
run on the box (`grok-bot-vm-524857728`, 8 CPUs, 16 GB RAM) on 2026-11-30, between 9:38 and 9:58 AM ET, from a clean
checkout of this branch. The output shown is what the commands printed. `$VS` is the checkout (here
`/workspace/1brc-z/w-r2`). Load average was 16–35 the whole time, because other lanes were working on the box.

Status: steps 1–5 are verified. Step 6 (the session's dynamic-linking reload, measured by `toolchain/link-latency.vs`)
is **not** verified on this tip: see "Open items".

## 0. Requirements

`wasmtime` 45+ on PATH, `cc`, Python 3 (for the existing `repl/vs-repl` and `repl/vs-nrepl` hosts). The first `bin/vs`
use builds the C embedder `term/hosts/c/vs-embed` against wasmtime's C API (~7 s); nothing else needs building to run
from source.

## 1. A project

```
hello/
  deps.edn               {:paths ["src"]}
  src/hello/core.vs      (ns hello.core) (defn greeting [who] (str "hello, " who))
  src/hello/app.vs       (ns hello.app (:require [hello.core :as core]))
                         (defn -main [& args] (println (core/greeting (or (first args) "world"))))
  src/hello/main.vs      (ns hello.main (:require [hello.app :as app])) (app/-main (first *command-line-args*))
```

Keep the program's top-level call in its own entry namespace (`hello.main`). The REPL does not bind
`*command-line-args*`, so a namespace that calls `(-main (first *command-line-args*))` at load time cannot be required at
the REPL (verified: `Unable to resolve symbol: hello.app/*command-line-args*`).

## 2. Run from source: `vs run`, no build step

```
$ cd hello
$ VS_LIB_ROOTS=src $VS/bin/vs run src/hello/main.vs dev
hello, dev                         # first run: compile + link, 99 s at load 27 (31 s at load 25 for 2 namespaces)
$ VS_LIB_ROOTS=src $VS/bin/vs run src/hello/main.vs dev
hello, dev                         # unchanged sources: served from cache, 0.4 s
```

`vs run` does **not** read the project's `deps.edn` `:paths`. Without `VS_LIB_ROOTS=src` it fails with
`Could not locate hello/core.vs … on the library roots` (exit 75). The REPL and nREPL do read `deps.edn`.

`vs run` after an edit recompiles and relinks the whole program: 35–39 s per edit at load 17–20 (3 edits of
`hello.core/greeting`, each answering the new string). That is the cold path, not the edit loop. Use step 3 or 4 for that.

## 3. The REPL in a terminal or a pipe

```
$ cd hello
$ printf "(require 'hello.app)\n(hello.app/-main \"repl\")\n" | $VS/repl/vs-repl
nil
hello, repl
nil
```

The project root is the classpath root (`deps.edn` `:paths`). The first run compiles the engine into `~/.cache/vs-term`
(121 s at load ~20 here; repl/README.md quotes ~8 s on an idle machine). After that, the pipe above took 0.59 s end to end.
In a terminal, run `$VS/repl/vs-repl` with no input to get the prompt.

## 4. The IDE: nREPL with reload on save

Start the server in the project root, watching the sources:

```
$ cd hello
$ $VS/repl/vs-nrepl --watch src
nREPL server started on port 7991 on host 127.0.0.1 - nrepl://127.0.0.1:7991
[watch] watching /…/hello/src
```

The first start compiles `repl/nrepl.vs` (about 4.5 min at load ~16–19; cached after that). The server writes
`.nrepl-port`. Editor setup for VS Code + Calva (`.vscode/settings.json`, the jack-in command line pointing at
`$VS/repl/vs-nrepl`) is in [`repl/CALVA.md`](../../repl/CALVA.md). VS Code itself does not run on the box, so the
client here was raw bencode over TCP, carrying the same `eval` op Calva sends:

```
→ d2:id1:12:op4:eval4:code20:(require 'hello.app)e
← d2:id1:12:ns4:user5:value3:niled2:id1:16:statusl4:donee                      145 ms
→ eval (hello.core/greeting "nrepl")
← value "hi-3, nrepl" … status done                                              39 ms
```

**Save → reload → answer.** Saving `src/hello/core.vs` makes the server print `[watch] reloaded …/src/hello/core.vs`.
The next eval answers the new body: 30 of 30 edits were right. The watcher ticks every 250 ms, and only while no request
is waiting, so an editor that polls the server non-stop delays the reload.

## 5. Edit-to-result latency vs the linker bar

The bar is p95 <= 250 ms and max < 1000 ms (`vs.toolchain.link-latency/bar`; John, 2026-11-29 5:32 PM ET).

**nREPL `--watch`, save → new answer (step 4)**

- Machine: `grok-bot-vm-524857728`.
- Load: 21.88 18.09 16.21 at the start, 19.89 18.04 16.27 at the end.
- Commit: d156fd4d06; the tree's sources are 3bfc095ecd.
- Times: 9:46:28–9:47:11 AM ET.
- Each edit: idle 1 s, rewrite `greeting`'s string, wait for `[watch] reloaded`, then eval `(hello.core/greeting "x")`
  and check the new string. The time runs from the file write to the eval's answer.

| run | n | min | median | p95 | max | right |
|---|---|---|---|---|---|---|
| 1 | 10 | 361 | 408.5 | 456 | 456 | 10/10 |
| 2 | 10 | 366 | 401.5 | 452 | 452 | 10/10 |
| 3 | 10 | 373 | 409.0 | 521 | 521 | 10/10 |
| all | 30 | 361 | **406.0** | **456** | **521** | 30/30 |

- Median of the three run medians: 408.5 ms. Spread of the run medians: 401.5–409.0 ms.
- Against the bar: **max passes** (521 < 1000), **p95 fails** (456 > 250).
- Of that time, the write → `[watch] reloaded` part has a median of 386 ms. The eval round trip is about 20 ms.
- The 250 ms watch tick alone adds up to 250 ms; the rest is the in-engine reload.
- This path re-evaluates the file in the REPL engine. It does **not** go through the session's dynamic linking.

**`vs run` after an edit (step 2):** 35–39 s, far over the bar. It is the cold path.

## 6. Open items (found while verifying this walkthrough)

1. **The IDE path does not reach the session's dynamic linking.** nREPL `--watch` reloads by evaluating the file in the
   REPL engine. The fast loop (THE SESSION in the dev image, records installed by the embedder, `vs.build-install` reload
   with `:wait-crossing`) is reachable only from `toolchain/link-latency.vs` and `toolchain/fast-loop`. Earlier receipts
   for it: reload-wait median 198 ms, p95 238 ms (docs/w6-reload/REPORT.md).
2. **link-latency does not run on this tip.** `bin/vs compile toolchain/link-latency.vs` exited 66 ("the linked module
   does not validate: … the native engine's build exited 72"). `vs-aot` then failed in the same way twice: first from
   its cache, then with `VS_AOT_RETRY=1` after 45 s, both times `emit-c refused or failed`. `wasmtime compile` accepts
   the same module. Under the two-failures rule the measurement stopped there.
3. `vs run` ignores `deps.edn` `:paths`, so `VS_LIB_ROOTS=src` is needed (step 2).
4. The REPL does not bind `*command-line-args*` (step 1).

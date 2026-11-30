# DEV-LOOP: run from source in an IDE (release unit R2)

Branch `release/r2-dev-loop`, cut from integration `claude/zealous-lamport-t99phl` @ 3bfc095ecd. Every command below was
run on the box (`grok-bot-vm-524857728`, 8 CPUs, 16 GB RAM) on 2026-11-30, between 9:38 and 9:58 AM ET, from a clean
checkout of this branch. The output shown is what the commands printed. `$VS_CHECKOUT` is the checkout (here
`/workspace/1brc-z/w-r2`). Load average was 16–35 the whole time, because other lanes were working on the box.

Status, updated 10:47 AM ET, branch tip after the fixes below: steps 1–5 are verified. Two gaps found while verifying
are fixed at their producers and tested, and the reload-on-save latency now meets the bar (step 5). The session's
dynamic-linking measurement (`toolchain/link-latency.vs`) went to Perf-C (Coordinator, 10:11 AM ET).

## 0. Requirements

`wasmtime` 45+ on PATH, `cc`, Java (vs-aot's native build), Python 3 (for the existing `repl/vs-repl` and
`repl/vs-nrepl` hosts). Build the native launcher once per checkout; its `out/` is not committed, and without it
`bin/vs` runs the `VS_ENGINE=wasmtime` fallback leg (step 2's extra step):

```sh
$ export VS_CHECKOUT=$PWD             # the checkout (not `VS`: repl/vs-repl and vs-nrepl read $VS as the vs command)
$ mkdir -p spike/chicory-selfhost/aot/out
$ cc -o spike/chicory-selfhost/aot/out/build spike/chicory-selfhost/aot/build.c && spike/chicory-selfhost/aot/out/build
```

Walked on a clean checkout of 02e91f6689 (11:39–11:41 AM ET, load 8–9), with `hello/` from step 1:
- No launcher built: `$VS_CHECKOUT/bin/vs run src/hello/main.vs dev` gave rc 75. That is the wasmtime leg, without `VS_LIB_ROOTS`.
- Launcher build: 13.9 s.
- First native run: `vs: the front's sources changed; rebuilding it with …/src/vs/main/front.wasm`, then `hello, dev`, rc 0,
  in 1m28s, which includes building this checkout's front from the seed.
- Second run: `hello, dev` in 0.11 s.
- After editing `greeting` to `"hi, "`, `VS_WORKERS=1` run: `hi, dev` in 4.6 s.
- No `VS_LIB_ROOTS` was set at any step.
- (`cc -o out/build` without the `mkdir` fails: `out/` is not in a clean checkout.)

The first `bin/vs` after that builds this checkout's front (`<cache>/front/<tree key>`, from the committed seed
`src/vs/main/front.wasm`), and the C embedder `term/hosts/c/vs-embed` against wasmtime's C API (~7 s).

## 1. A project

```
hello/
  deps.edn               {:paths ["src"]}
  src/hello/core.vs      (ns hello.core) (defn greeting [who] (str "hello, " who))
  src/hello/app.vs       (ns hello.app (:require [hello.core :as core]))
                         (defn -main [& args] (println (core/greeting (or (first args) "world"))))
  src/hello/main.vs      (ns hello.main (:require [hello.app :as app])) (app/-main (first *command-line-args*))
```

**Gap 2 — FIXED** (`vs.repl.eval`, test `repl/test/session_test.vs` `command-line-args-at-the-repl`). The REPL
now binds `*command-line-args*`: it is nil, as clojure.main's REPL binds it. Before the fix (3bfc095ecd), a namespace that
calls `(-main (first *command-line-args*))` at load time could not be required at the REPL:
`Unable to resolve symbol: hello.app/*command-line-args*`. After the fix, verified over nREPL, `(require 'hello.app)`
prints `hello, world` and `*command-line-args*` answers `nil`. session_test: 182 passed, 2 failed. It was 179 passed,
2 failed on 3bfc095ecd: the same 2 failures exist there, and the 3 new assertions pass.

## 2. Run from source: `vs run`, no build step

```
$ cd hello
$ $VS_CHECKOUT/bin/vs run src/hello/main.vs dev       # 3bfc095ecd needed VS_LIB_ROOTS=src (gap 1, fixed)
hello, dev                         # first run: compile + link, 99 s at load 27 (31 s at load 25 for 2 namespaces)
$ $VS_CHECKOUT/bin/vs run src/hello/main.vs dev       # 3bfc095ecd needed VS_LIB_ROOTS=src (gap 1, fixed)
hello, dev                         # unchanged sources: served from cache, 0.4 s
```

**Gap 1 — FIXED** (`vs.main.compose/project-paths`, test `test/vs/main_project_paths_test.vs`, 5 passed, 0 failed).
`vs run` now puts the working directory's `deps.edn` `:paths` on the library roots, right after the program's own
directory, as the REPL does. Clojure's default `["src"]` applies when the file names no `:paths`. Before the fix
(3bfc095ecd), `vs run` failed without `VS_LIB_ROOTS=src` with `Could not locate hello/core.vs … on the library roots`
(exit 75). After the fix, on the native front, `bin/vs run src/hello/main.vs dev` with no `VS_LIB_ROOTS` printed the
answer, exit 0.

- This is the front's path (`spike/chicory-selfhost/aot/out/vs`, built by `cc -o …/out/build …/build.c && …/out/build`).
  `toolchain/check-project-paths.vs` checks it from `test/vs/main/fixtures-proj`, whose `app/main.vs` reaches `src`
  and `extra` only through the `deps.edn`: `PASS native · exit 0 · out "project-paths 42 1"` (11:24 AM ET, load 18).
- **The `VS_ENGINE=wasmtime` fallback leg takes one extra step** (Coordinator, 11:34 AM ET: `scripts/vs-wasm-leg` stays
  frozen). It does not read `deps.edn`, so name the project's paths yourself, colon-separated:

  ```sh
  VS_ENGINE=wasmtime VS_LIB_ROOTS=src $VS_CHECKOUT/bin/vs run src/hello/main.vs dev
  ```

  Without it, the check's `wasmtime` leg reads `FAIL wasmtime · exit 75 · … Could not locate proj/core.vs`. The release
  dev loop runs on the default native front, which needs no variable.
- The front is cached per tree (`<cache>/front/<tree key>`, 16880c22c3). Before, one `~/.cache/vs/aot/front` served
  every tree on a box, and a tree whose sources the cached manifest did not name ran another tree's front unchanged.
- `vs compile -o` moves its module out of the scratch directory with a copy when a rename crosses file systems
  (`vs.main.fs/move-file`, c488e3f4bc; `test/vs/main_fs_move_test.vs` 10 passed, 0 failed). Before, with `TMPDIR` and
  `~/.cache` on different mounts, the REPL's and nREPL's engine compile ended `compile: cannot write
  ~/.cache/vs-term/repl-….wasm` (rc 1) on the native front. After, on this tree's front, `repl/vs-repl` started and
  answered (11:18 AM ET). The front's own rebuild compiles with its scratch in its build directory for the same reason:
  the committed seed predates move-file.
- The first `vs` after a front-source change rebuilds the front: 984 s at load 9–37 here. The committed seed
  `src/vs/main/front.wasm` is already stale on integration 3bfc095ecd (10 of its 21 sources changed since 2026-11-26), so
  a fresh machine pays this rebuild once in any case. Refreshing the seed is the landing's step.
- On a box shared by several worktrees, `~/.cache/vs/aot/front` is shared too, and it can hold another tree's current
  front. Set `VS_AOT_CACHE` per tree to get your own.

`vs run` after an edit recompiles and relinks the whole program: 35–39 s per edit at load 17–20 (3 edits of
`hello.core/greeting`, each answering the new string). That is the cold path, not the edit loop. Use step 3 or 4 for that.

## 3. The REPL in a terminal or a pipe

```
$ cd hello
$ printf "(require 'hello.app)\n(hello.app/-main \"repl\")\n" | $VS_CHECKOUT/repl/vs-repl
nil
hello, repl
nil
```

The project root is the classpath root (`deps.edn` `:paths`). The first run compiles the engine into `~/.cache/vs-term`
(121 s at load ~20 here; repl/README.md quotes ~8 s on an idle machine). After that, the pipe above took 0.59 s end to end.
In a terminal, run `$VS_CHECKOUT/repl/vs-repl` with no input to get the prompt.

## 4. The IDE: nREPL with reload on save

Start the server in the project root, watching the sources:

```
$ cd hello
$ $VS_CHECKOUT/repl/vs-nrepl --watch src
nREPL server started on port 7991 on host 127.0.0.1 - nrepl://127.0.0.1:7991
[watch] watching /…/hello/src
```

The first start compiles `repl/nrepl.vs` (about 4.5 min at load ~16–19; cached after that). The server writes
`.nrepl-port`. Editor setup for VS Code + Calva (`.vscode/settings.json`, the jack-in command line pointing at
`$VS_CHECKOUT/repl/vs-nrepl`) is in [`repl/CALVA.md`](../../repl/CALVA.md). VS Code itself does not run on the box, so the
client here was raw bencode over TCP, carrying the same `eval` op Calva sends:

```
→ d2:id1:12:op4:eval4:code20:(require 'hello.app)e
← d2:id1:12:ns4:user5:value3:niled2:id1:16:statusl4:donee                      145 ms
→ eval (hello.core/greeting "nrepl")
← value "hi-3, nrepl" … status done                                              39 ms
```

**Save → reload → answer.** Saving `src/hello/core.vs` makes the server print `[watch] reloaded …/src/hello/core.vs`.
The next eval answers the new body: 30 of 30 edits were right in every run.

- The watch ticks every `VS_NREPL_WATCH_MS`: default 50 ms, was 250 ms; set it with `vs-nrepl --env VS_NREPL_WATCH_MS=<n>`.
- While a change is pending, the watch waits only until the change's 50 ms debounce runs out (`vs.watcher/next-wait-ms`),
  not a whole tick.
- Each tick costs about 0.5 KB of slab per watched path (vs.watcher's MEMORY note). A slab that runs out makes the host
  rebuild the engine, which replays the journal.

## 5. Edit-to-result latency vs the linker bar

The bar is p95 <= 250 ms and max < 1000 ms (`vs.toolchain.link-latency/bar`; John, 2026-11-29 5:32 PM ET).

**nREPL `--watch`, save → new answer (step 4).** Every run is on the box `grok-bot-vm-524857728`. Each edit: idle 1 s,
rewrite `greeting`'s string, wait for `[watch] reloaded`, then eval `(hello.core/greeting "x")` and check the new string.
The time runs from the file write to the eval's answer. All times in ms.

| measure | commit | load (start → end) | run medians | median · spread | p95 (30 edits) | max | bar |
|---|---|---|---|---|---|---|---|
| before: 250 ms tick, 9:46 AM ET | d156fd4d06 | 21.9 → 19.9 | 408.5 · 401.5 · 409.0 | 408.5 · 401.5–409.0 | 456 | 521 | p95 **RED**, max ok |
| after: 50 ms tick + debounce wait, 10:18 AM ET | da27751268 (+ eval.vs, committed in daafd84948) | 14.9 → 13.6 | 112.5 · 114.0 · 107.0 | 112.5 · 107.0–114.0 | 148 | 151 | **GREEN** |
| after, re-measured on the tip, 10:45 AM ET | daafd84948 | 28.6 → 27.3 | 170.0 · 160.0 · 159.5 | 160.0 · 159.5–170.0 | 204 | 710 | **GREEN** |

In the 10:45 run, one edit took 710 ms at load ~28. It was an outlier: the other 29 were 129–188 ms.

This path re-evaluates the file in the REPL engine. It does not go through the session's dynamic linking; for that path,
see Open items.

**`vs run` after an edit (step 2):** 35–39 s, far over the bar. It is the cold path.

## 6. Open items

1. **The IDE path does not reach the session's dynamic linking.** nREPL `--watch` reloads by evaluating the file in the
   REPL engine. The fast loop (THE SESSION in the dev image, records installed by the embedder, `vs.build-install`
   reload with `:wait-crossing`) is reachable only from `toolchain/link-latency.vs` and `toolchain/fast-loop`. Wiring
   editor saves through it is an R2 design item.
2. **link-latency → Perf-C** (Coordinator, 10:11 AM ET; not retried here). The 9:50 AM ET native-build failures were the
   kernel OOM killer (dmesg: `Out of memory: Killed process … (java)` at 09:50:28 and 09:51:28 ET, load 56–76). By hand at
   load 15, ModC emitted the same module, RC 0. vs-aot now names a signal kill and does not cache it as `.failed`
   (dbec3aeba7; aot `test-run killed`: 4 passed, 0 failed; 1 passed, 3 failed on the old vs-aot).
3. Ruled (Coordinator, 11:34 AM ET): the `VS_ENGINE=wasmtime` leg keeps reading `VS_LIB_ROOTS` (step 2's one extra
   step); `scripts/vs-wasm-leg` stays frozen.
4. The `test/vs/main_test.vs` wall on wasmtime is fixed (6df3ea3a51). The wall was `integer overflow`, at form 1239 on
   3bfc095ecd and 1243 in a direct run. Under wasmtime, a filestat's ino is a 64-bit hash, and
   `vs.main.fs/u64` decoded it with checked arithmetic. It now keeps the bits (`test/vs/main_fs_u64_test.vs`: 9 passed,
   0 failed; 5 passed, 4 failed before).
   - Direct wasmtime run of the compiled main_test: before, two `print-sources … threw integer overflow`, then `RUN-TRIP
     form 1243`. After, `228 passed, 6 failed`, rc 0, the same as the native engine.
   - The 6 failures are expectations out of date with integration, not R2. They are posted to the mailbox as findings:
     help parity with the frozen leg (`vs build`, `vs edit`), alias-libs, and default-libs (U1 L2 renamed the default
     modules).
   - `repl/test/session_test.vs` has 2 failures that predate this branch: the `.indexOf` byte-view pin (abi.md vs the
     runtime: needs a ruling) and mangled frame names.

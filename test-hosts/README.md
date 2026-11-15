# vs/test-hosts — the host work's ledger (L18)

The acceptance drivers of the host bridge (`vs.host`, `vs/src/vs/host.vs`) and the work's record: for each constraint
C1–C12 the driver, the command, today's tally, and — where a constraint is
red — the measured red with the command that shows it. Every driver prints `HOST-TEST: <host> checks=N pass=P fail=F`
and exits 0 only at F = 0 and N > 0. The programs under test are `.vs` (`progs/`, `<host>/progs/`); the drivers are
Python (tooling) and, for the browser, Playwright `.cjs`. Tags: [verified here] = run in round 2, the output pasted in
the commit named; [by reading] = read, not run; times ET.

## Running

```
export PATH=/opt/node24/bin:$PATH                       # Node 24; wasmtime 45.0.1 and python3 on the PATH
cd vs
python3 test-hosts/<host>/<name>_test.py                # one driver at a time: four cores, and workerd is heavy
```

`XDG_CACHE_HOME` (default `~/.cache`) holds the compiled programs (`vs-hosts/<name>-<hash>.wasm`) and the `workerd`
binary (`workerd@1.20261012.1`, installed on first use by `hostlib.workerd_bin()`; never into the worktree). The browser
drivers: `NODE_PATH=<a node_modules with playwright> CHROMIUM=<chrome> node vs/test-browser/cljs/prevent_test.cjs`.
A Worker bundle is built by `vs/scripts/build-cf-worker` (`vs compile` + the wrappers + a generated `wrangler.toml`);
nothing here is ever deployed.

## The constraints

Tallies are the tip of round 2 [verified here] (box load 2-10: other agents share the four cores).

| C | gap | driver · command (from `vs/`) | tally | state |
|---|---|---|---|---|
| C1 | `vs.host` is one protocol, loud with no host | `bin/vs test host_bridge` (`test/vs/host_bridge_test.vs`; moved from `test-xfail/hosts/` in round 2) | `VS-TEST: files=1 pass=1 fail=0` | GREEN |
| C2 | `.vs` TCP under the wasmtime host | `python3 test-hosts/wasmtime/net_test.py`; timers: `…/wasmtime/timer_test.py` | net `checks=6 pass=6`; timer `checks=2 pass=2` | GREEN |
| C3 | Ring handler behind `node:http`, one instance | `python3 test-hosts/node/serve_test.py` | `checks=9 pass=9 fail=0` (twice) | GREEN (round 2: the lost wake-up of B2 fixed; binary POST added) |
| C4 | `vs.host/fetch` on Node and wasmtime | `python3 test-hosts/node/fetch_test.py`; `python3 test-hosts/wasmtime/fetch_test.py` | node `checks=4 pass=4`; wasmtime `checks=4 pass=4` | GREEN |
| C5 | Veil page, long session, bounded memory | `NODE_PATH=… CHROMIUM=… node vs/veil/test/edit_dom_test.cjs` (session 6 `long-session`) | `EDIT-DOM-TEST: checks=11 pass=10 fail=1` (the 10 existing checks pass on the JSPI-default page host) | **RED — standing**: see "Standing reds" |
| C6 | `(.preventDefault e)` with no declaration | `node vs/test-browser/cljs/prevent_test.cjs` | `PREVENT-TEST: checks=3 pass=3 fail=0` | GREEN; `browser_test.cjs` `prevent-undeclared` is not observable (its cljs-ajax page does not compile on the committed builder, 0f88387) |
| C7 | `future` on a second Web Worker | `node vs/test-browser/threads_test.cjs` | `Error: Cannot find module '…/vs/test-browser/threads_test.cjs'`, exit 1 | **NOT STARTED — standing**: see "Standing reds" |
| C8 | a Worker answers through a VSv2 program | `python3 test-hosts/workerd/worker_test.py` | `checks=16 pass=16 fail=0` (was 14/14: + a generic 500 body without VS_HOST_DEBUG, and recovery after it; before that 8/8) | GREEN |
| C9 | a Durable Object holds a live program | `DO_MEM_REQUESTS=1000 python3 test-hosts/workerd/do_test.py` | `checks=11 pass=10 fail=1` (was 6/7: + trap recovery, the DO alarm) | **RED on memory — standing**: see "Standing reds" |
| C11 | `fetch`, KV, DO calls suspend and resume | `python3 test-hosts/workerd/async_test.py` | `checks=6 pass=6 fail=0` (round 2 BLK-1: + connect's `list` through the facade; was 5/5, twice) | GREEN |
| L15 C24 | the core task loop's wait on every host (`js/setTimeout` & co.; `progs/timers_core.vs`): 9 order cases, the host's own `timer count` (≥ 8: the op served the waits, not `poll_oneoff`), the throw report (a Worker's log, the page's console), the exit hook's `exit-hook:drained` after `done` (not under a Worker) | `python3 test-hosts/{wasmtime,node,workerd,browser}/timers_core_test.py` (the wasmtime one also runs the stock CLI: no host, `poll_oneoff`, no count) | round 3, member link: wasmtime 26/28, node 13/14, workerd 15/15, browser 14/15 — every red the exit hook | needs a builder carrying core.vs THE TASK LOOP; the exit-hook rows a gen-1 carrying boot.vs `$lk_atexit` |
| C12 | census green, doctrine says what ships | `bash vs/scripts/js-census --check`; `grep -c 'exactly 13 functions' vs/docs/architecture.md` | `-> OK`; `0` | GREEN |

The terminal hosts share `worker.mjs` / `worker.js` with the bridge, so B2's edit is regression-checked on them [verified
here, round 2, `repl.wasm` compiled from `vs/term/demo/repl.vs`]: the browser host `PROGRAM=… node vs/term/test/browser_test.cjs`
-> `BROWSER-TEST: checks=8 pass=8 fail=0`; the Node host `PROGRAM=… HOST=…/vs-term-node.mjs python3 vs/term/test/pty_test.py`
-> `PTY-TEST: tests=28 pass=27 fail=1` — the one failure, `test_wasmtime_host_names_a_trap_on_a_terminal_and_restores_it`
(a wasmtime-host test; the repl prints `ClassCastException`), fails identically with the audited tip's `worker.mjs`
(27/28), so it is not this change's; it is not investigated here.

Decisions the wrappers do not make (rule 1 of the master plan): a wrapper "supplies imports, moves bytes and makes the
platform call an op names; it decides nothing about what a program means". In round 2 three decisions left the wrappers:
a KV listing's order, page cut and `list_complete` (now `vs.cf.kv/page`, tested by `test/vs/cf_kv_page_test.vs`); which
Durable Object serves a request (now the entry Worker *program*, which forwards with `host/do-fetch`: `progs/counter_do.vs`
shows the two roles told apart by `VS_HOST`); and, with the debug headers, what a deployed Worker adds to its responses
(`x-instantiations`, `x-memory-bytes` only under the binding `VS_HOST_DEBUG=1`, which the drivers bind; the same binding gates what a 500 from a trapped program tells its client — the trap's message with it, the generic `vs program failed` without it, the message staying in the Worker's log).

## L14 rows (persistence-tiers: the L14 plan)

| C | what | driver · command (from `vs/`) | state |
|---|---|---|---|
| C1/C2/C8 | `vs.net.blob-io` over `vs.host/fetch`: presigned PUT/GET straight to an object store (no `/blob/<sha>`), the SHA address checked on fetch, the SHA index, ciphertext at rest | `python3 test-hosts/node/blob_io_test.py`; `python3 test-hosts/wasmtime/blob_io_test.py` (the store: the VS program `workerd/progs/blob_store.vs` in its own workerd, its blobs files on disk, started by `test-hosts/vs_blobstore.py` and checked by its own row `python3 test-hosts/workerd/blob_store_test.py`, `BLOB-STORE-TEST: checks=13 pass=13`; it replaced the Python stand-in `blobstore.py`,; program: `progs/blob_io.vs`); `python3 test-hosts/workerd/blob_io_test.py` (`workerd/progs/blob_io_worker.vs`: the binary PUT through `hosts/cloudflare/wasi.mjs`'s `:body-as :b64`) | node `checks=10 pass=10`; wasmtime `checks=10 pass=10`; workerd `checks=11 pass=11` [verified here, 2026-10-13 12:12 / 12:26 ET]. Red first on the blob-io of `5b421ea93`: workerd `FAIL GET /run … RUN-TRIP form 117 host.construct-0`, `checks=11 pass=1 fail=10`; node: no output line within 180 s (rc 124) | GREEN |
| C3 | WASI `random_get` (the page-CID salt, drawn by `boot.vs` `start` / `boot-init`): a bare platform call in each WASI shim that is not a stock WASI — `hosts/cloudflare/wasi.mjs`, `term/hosts/browser/jspi.js`, `term/hosts/browser/worker.js` (`crypto.getRandomValues` into a fresh buffer, copied in: it refuses a view of shared memory). node:wasi (`term/hosts/node/worker.mjs`, `wasm-threads/mesh.mjs`) and wasmtime's WASI provide it already | reached only by a builder whose template imports it (after a chain) | waiting on the chain |
| C9/C10/C11/C12 | the program's own slab as per-page files under `vs-eve-host --cache-path DIR` (`vs/hosts/eve-mmap`, C — not a `test-hosts/<host>/` wrapper): adopt-or-format (C11), EVICT/RESIDENT and vs.tier's working-set policy (C9/C10), OP_PAGE's window over page files past 2 GiB (C12) | host-direct: `test-xfail/persistence-tiers/eve_mmap_host/run` (slab_probe.wat, c9_probe.wat), `eve_mmap_host/c12_window` (c12_probe.wat); program: `python3 test-xfail/persistence-tiers/eve_mmap_tiers.py [c11] [c9] [c10] [c12]` (build the host first: `hosts/eve-mmap/build`) | host-direct `EVE-MMAP-HOST: PASS` (C11 6/6, C9/C10 `c9 384 192 64 0`), `C12-WINDOW: PASS`; program c12 `checks=4 pass=4` on the committed builder [verified here, 2026-10-13 15:25-15:33 ET]. Program c9/c10/c11 need `rt-tier-policy!` / `runtime-atom` (program_runtime.vs) — waiting on the chain — **C12 GREEN; C9-C11 host GREEN, program waiting** |
| C16 | the browser page's storage ops (vs.host `opfs` / `idb`, served by `term/hosts/browser/dom.js`) and the page store over them (vs.tier browser-store) | `NODE_PATH=/opt/node-tools/node_modules CHROMIUM=/opt/pw-browsers/chromium-1194/chrome-linux/chrome node test-browser/persistence_test.cjs` (`storage_ops_page.vs`, `persistence_page.vs`) | ops 4/4 PASS on the committed builder (opfs and idb, each read back after a reload); red first on the integration's dom.js: `no host serves op family :idb`. The tier legs `RUN-TRIP … vs.core/rt-kstat-pages` — waiting on the chain; the 64-page bound: a plan-level gap (a wasm memory cannot drop a page; the bound needs per-page files) [verified here, 15:35 ET] — **ops GREEN; tier waiting; bound reported** |
| C17 | a Durable Object's page store in its SQLite (vs.host `sql`, vs.tier sql-store) | `python3 test-hosts/workerd/do_pages_test.py` (`workerd/progs/do_pages.vs`) | the store across a restart PASS (`/store-put`, `/store-get`: `checks=8 pass=4`); the slab's pages `RUN-TRIP … vs.core/rt-kstat-pages` — waiting on the chain; the bound as C16 [verified here, 15:36 ET] — **store GREEN; tier waiting; bound reported** |
| C18 | fetch-on-miss: run 2 starts from run 1's root and faults run 1's pages in from an object store by presigned GET | `python3 test-hosts/wasmtime/fetch_on_miss_test.py`; `python3 test-hosts/node/fetch_on_miss_test.py` (`progs/page_tier.vs`) | `checks=6 pass=0` on both: `RUN-TRIP … vs.core/rt-page-tier!` (the row is program_runtime.vs's) — the kernel half is kernel-direct (`kernel_direct_cid.py` c6x/r3 PASS) [verified here, 15:36 ET] — **waiting on the chain** |

## Standing reds (measured; none is relabelled)

**C5 — Veil long session** (RE-14, L04: memory no atom holds is reclaimed while a program runs). [verified here]
```
$ NODE_PATH=/opt/node-tools/node_modules CHROMIUM=/opt/pw-browsers/chromium-1194/chrome-linux/chrome node vs/veil/test/edit_dom_test.cjs
FAIL long-session: 1,000 keystrokes on the 118-line file, no trap; renderer memory after #1000 at most twice its value after #10: the page trapped at keystroke 40: out of memory: no memory left in the slab, building a vector. A compiled program frees only what an atom's write replaces (vs/docs/archi…
EDIT-DOM-TEST: checks=11 pass=10 fail=1                                                   (exit 1)
the memory wall (observed): the 5-line demo file — no stop within the 80 keystrokes the test types; the real file
  (src/veil/app/page.vs, now 141 lines, not the 118 the check's name says) — the first keystroke edits, the 40th traps
```

**C7 — `future` on a second Web Worker.** The constraint needs L05's mesh protocol (shared-memory import, the TCB sidecar,
ready/go on Web Workers; work plan §6, L05 C15), which has not landed in this base. Neither the driver nor the producer
exists. [verified here]
```
$ node vs/test-browser/threads_test.cjs
Error: Cannot find module '<worktree>/vs/test-browser/threads_test.cjs'      (exit 1)
$ ls vs/term/hosts/browser/mesh.js
ls: cannot access 'vs/term/hosts/browser/mesh.js': No such file or directory
```

**C9 — Durable Object memory** (RE-14, L04). [verified here, round 2]
```
$ DO_MEM_REQUESTS=1000 python3 test-hosts/workerd/do_test.py
  PASS  no request failed in 1000 requests
  FAIL  memory: after 1000 requests at most twice the memory after request 100 (122748928 -> 658571264 bytes)
HOST-TEST: workerd checks=11 pass=10 fail=1
```
(The audit measured 122,748,928 -> 683,737,088 at 1,000; the first-round commit 31aa9be recorded 1,800,470,528 bytes after
3,000 requests, at the 2 GiB ceiling [commit claims]. Since round 2 a program that traps is replaced and its request
answered 500, so the loop at the default 10,000 requests reports the first request that fails or sees a restart instead of
hanging; a restart can never read as a green bound.)

## Standing items

* A request body a program forwards through `host/do-fetch` is text (the response side carries `:as :b64`); binary bodies
  are lossless on the `http` event, not yet on that forwarding op.
* `vs-term-node.mjs` closes the ring's input (`ctl[2] = 1`) without bumping the write index `ctl[0]`, so a close landing
  between a guest's emptiness check and its wait is still a lost wake-up; that is the terminal host's stdin end, not the
  server path B2 fixed.

## Provenance — what was red first, and what was not

* **Round 1 (`b59b012` … `f7c9f32`, seven commits).** Tests landed together with their producers: the three commits
  `31aa9be`, `9142f67`, `0f88387` carry author times 16 s apart (06:56:23, 06:56:33, 06:56:39 ET) — one burst — so the
  history shows no test-then-producer sequence. The red-first evidence that exists is textual: `b59b012` records that
  `vs/src/vs/host.vs` did not exist before; `31aa9be` records the C9 memory FAIL with its numbers; `9142f67` the `js/`
  counts before and after. That is what the audit found, and it is stated here, not softened.
* **Round 2 (`b21ec16` …).** Each fix was run red first against the audited tip's behaviour, the output in the commit body:
  B2 (the ring wait: 10 and 12 lost wake-ups in 100,000 bytes against 0 for the fixed shape; the real server's 1,000-request
  loop did not fail here at load 2-8, so that is a mechanism measurement, not a reproduction of the audit's stall at 673),
  M3 (`GET /trap` then `GET /after-trap`: both `500 Internal Server Error` on the old wrappers, a black hole), B3
  (`apps_test.py` over the committed toml: `21/25`, `The storage.kv (synchronous KV) API is only available for
  SQLite-backed Durable Objects`), M2 (all 3 failures in 18 runs were in one cell — the audited wrappers against the HTTP/1.0 stand-in — and the other three cells of the 2x2 were 0 in 30 together; Fisher's exact p is about 0.25, so the measurement is suggestive, not significant; the stand-ins speak HTTP/1.1 as the real peers do whatever it showed).

## The Durable Object alarm (M5)

`do_test.py` exercises the alarm: `GET /alarm/31000` makes the program wait 31 s through the host's timer; a wait over 30 s
is not held in the request but recorded and armed with `ctx.storage.setAlarm`, and `alarm()` answers the program's timer
(`PASS a wait over 30 s is the object's alarm: answered 'alarmed 31000' after the wait`, then `PASS the object serves again
after the alarm`). `DO_SKIP_ALARM=1` skips only that 31 s check and its follow-up (for a quick loop) and says so: a `SKIP` line and `skipped=2` on the tally (`checks=9 … skipped=2`); the committed default runs both.

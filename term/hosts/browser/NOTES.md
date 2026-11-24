# The browser host

The host side of the byte-pump contract ([`../../ARCHITECTURE.md`](../../ARCHITECTURE.md)) in a web page, around the
unchanged linked program, with xterm.js as the terminal. JavaScript by necessity — a recorded, operator-authorized
exception to rule 16 ([`../../SCOPE-DECISIONS.md`](../../SCOPE-DECISIONS.md), decision 3).

```
python3 vs/term/hosts/browser/serve.py repl.wasm 8765      # then open http://127.0.0.1:8765/
```

**The server `vs edit --browser` / `--dom` run is `serve.vs`** (2026-11-23, BUILD-CUTOVER §5a group 6): serve.py's
routes, checks and file edges written in VS over `vs.http.net` (an HTTP/1.x server over the bridge's `net` family),
run on the native host — `vs-aot --host --inherit-env --dir /::/ serve.wasm <this directory> <program.wasm> [port]
[--file PATH | --project FILE [--css CSS] | --page FILE] [--open]`; the sockets are the host's
(`spike/chicory-selfhost/aot/vs-bridge-net.h`). Its differences from serve.py are named in its header. serve.py stays
for the drivers that start it by name.

## Design (wasi-sh's Session / ring / worker pattern)

- **The terminal is xterm.js 5.5.0** (`index.html`, from jsdelivr, SRI-pinned) — raw is its natural state: `onData`
  delivers exactly the bytes a terminal would send, a whole key sequence or a whole bracketed paste per call (so an
  injected event can never split one — the contract's key-boundary rule holds by construction). `convertEol: true`
  is the contract's ONLCR.
- **Main thread** (`host.js`) — `onData` → UTF-8 bytes → a `SharedArrayBuffer` ring + `Atomics.notify`; `onResize` →
  `ESC [ 8 ; rows ; cols t` into the same ring; the worker's output → `term.write`. The announcement is the guest's
  WASI env: `VS_TERM=raw`, `COLUMNS`, `LINES`.
- **Worker** (`worker.js`) — the program with a preview1 of the 19 functions every VS artifact imports: args/environ
  from the session, `fd_read(0)` from the ring (`Atomics.wait`), `fd_write(1|2)` → one `postMessage` per call (a
  redraw reaches xterm whole — no tearing), `fd_filestat_get` → 0 for fd 0, 2 for fd 1/2, `poll_oneoff` over the ring
  and a clock, clocks from `Date.now` / `performance.now`, no preopens (`fd_prestat_get` → EBADF, so `slurp` throws),
  `proc_exit` → a thrown exit the page shows as `[exit n]`.
- **The file edge** (`vs edit --browser`; [`../../SCOPE-DECISIONS.md`](../../SCOPE-DECISIONS.md), decision 7) — when
  `serve.py --file PATH` serves a file, `GET /file` names it (`X-Veil-File`) and the worker makes that one file the
  whole of a preopened `/` (fd 3) and the program's argument; each write to it is `PUT /file` before `fd_write` returns
  (a failed save is `EIO`, so the program's `spit` throws). Without `--file` the worker preopens nothing, as above.

```
python3 vs/term/hosts/browser/serve.py edit.wasm 0 --file notes.txt      # what `vs edit --browser notes.txt` runs
```

- **The page host** (`dom.html` + `dom.js`, the `vs.dom` bridge's page; [`../../SCOPE-DECISIONS.md`](../../SCOPE-DECISIONS.md),
  decision 8) runs a program that renders into the page's own DOM, beside the same `worker.js`. `serve.py --project
  FILE` serves it at `/` with the Veil page's file edge — `/api/init`, `/api/open`, `/api/save` over FILE's directory,
  JSON from the page's own origin only (decision 9). The page also serves `vs.host`'s `timer` op family (L15 C24): it
  announces `timer` among its `VS_HOST_OPS` (beside L14's `opfs,idb`; `VS_HOST=browser-page`) and answers `timer wait`
  with one `setTimeout` (`{"t":"ans","r":rid,"v":true}` on fd 0) — the core task loop's wait, while the page keeps
  delivering events. The terminal page announces no
  op family: there the loop's wait is a clock-only `poll_oneoff`, which `worker.js` serves with `Atomics.wait`.
  Driver: `python3 vs/test-hosts/browser/timers_core_test.py` (headless Chromium, `dom.html?worker=1`, `--file` edge):

```
python3 vs/term/hosts/browser/serve.py veil-page.wasm 0 --project notes.vs --css src/veil/app/veil.css
                                                    # what `vs edit --dom notes.vs` runs (vs/veil/README.md)
```

- **`fetch`** (the network atom on a page — the Clojurians mirror, eve's `doc/network-atoms/IMPL-PLAN.md` §4.7): the page
  announces `fetch` among `VS_HOST_OPS` and answers `fetch get` with one platform `fetch`, in the wasmtime host's shape
  (`{status, headers, body}`, base64 both ways when asked). A cross-origin target answers CORS (the broker's
  `broker.middleware/wrap-cors`; an object store's bucket CORS).
- **`worker`, `random` and module families** (an app's page).
  `worker spawn url mode` runs a wasm program in a Web Worker (`worker.js`, its own fd 0 ring and its own frame cutter on
  this thread) and answers its id; host.vs's parent-side calls drive it (`worker-spawn!`, `worker-send!`, `worker-next!`,
  `worker-close!`). Mode `host` is the child side host.vs already declared (`VS_WORKER=1`: a send arrives as
  `{"t":"worker","text":…}`, the child's `worker post` frames come back as `{"t":"wkr","r":wid,"text":…}`); mode `stdio`
  is a plain program (a send is its fd 0's bytes, its output comes back as `{"t":"wkr","r":wid,"out":…}`). Either's
  exit is `{"t":"wkr","r":wid,"exit":code}`; a child's other vs.host frames are served here like the page program's
  (announced to it: `timer`, `random` and the module families). `random bytes n` answers n bytes of
  `crypto.getRandomValues` as hex (host.vs `random-hex`: a compiled program has no random_get). A page names further
  families served by ES modules before `dom.js` loads — `window.vsHostModules = {family: url}` — each imported on its
  first op, a verb being the module's export of the family's name: an app's page names its own
  (a proving library, for example).
- **Cross-origin isolation** — `SharedArrayBuffer` and the program's shared memory need it: `serve.py` sends
  `Cross-Origin-Opener-Policy: same-origin` and `Cross-Origin-Embedder-Policy: require-corp` (jsdelivr answers with
  `Access-Control-Allow-Origin: *` and `Cross-Origin-Resource-Policy: cross-origin`, so the CDN script loads).

## Measured (2026-10-03, headless Chromium 1194 via Playwright)

`PROGRAM=<repl.wasm> NODE_PATH=<node_modules with playwright> CHROMIUM=/opt/pw-browsers/chromium
XTERM_DIR=<@xterm/xterm 5.5.0> node vs/term/test/browser_test.cjs` → `crossOriginIsolated true`, **`BROWSER-TEST:
checks=8 pass=8 fail=0`**, no page errors — on the same `repl.wasm` (sha256 `72aa6bc2…`) the wasmtime and Node hosts
pass 25/25 on: the prompt; `abc ← ← X` Enter → `echo: "aXbc"`; `(pri` Tab → `(println`; C-c → `oops^C` and a fresh
prompt; Up → the history; a multi-line form; `term.resize(100, 30)` → `:size` answers `30 rows x 100 columns`
(in-band); C-d → `[exit 0]`. Without `PROGRAM` the test compiles `vs/term/demo/repl.vs` itself, so it always runs the
tree's build; `XTERM_DIR` answers the page's CDN requests from a local package (same bytes as the SRI pins).

## Limits

- A guest that recurses deeply is not measured here: browser worker stacks are smaller than the artifact's 64 MiB
  `max-wasm-stack` (the editor does not recurse deeply).
- The ring does not apply back-pressure (64 KiB), as in the Node host.

## `jspi.js`: the page's program on the page's own thread (L18 C6)

`dom.html` loads `jspi.js` before `dom.js`. Where the browser has JSPI (`WebAssembly.Suspending` / `promising`; the pinned
headless Chromium 141 does) the vs.dom program runs on the PAGE'S thread, suspended in its fd 0 read instead of blocking in
a Worker (`?worker=1` forces the Worker). The page's listener feeds the program's fd 0 and the program resumes in the
microtask checkpoint right after the listener returns — inside the event's dispatch — so the guest's `(.preventDefault e)`
(an op, `pd`, written at once and applied to the live event) takes effect with no `prevent-default!` declaration ahead of
time. The text host (`host.js` + `worker.js`) stays a Worker: a program that blocks for long must not block the page.
Check: `vs/test-browser/cljs/browser_test.cjs`, `prevent-undeclared`.

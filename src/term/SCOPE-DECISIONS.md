# VS terminal layer — scope decisions

Lane: raw mode + byte pump + in-WASM line editor. Branch, base `438fb16d9`
(`land38-w2-integration`). Every "measured" below was run on this box (wasmtime 45.0.1, Node 24.21.0,
Python 3.11) on 2026-10-03; the command that measures it is named.

The operator's decision this work implements: raw mode + byte pump; full line editing implemented in WASM,
identical on every host; thin per-host shims; **a line is edited once** — the host does raw mode and byte pumping
only and never edits a line.

## 0. What had to exist first: the guest could not read stdin

A compiled VS program had no stdin read at all — `read-line` linked to a named trap, and `vs/docs/abi.md` listed
argv, `slurp` and `spit` as a program's only host reach. So the work begins with four kernel arms in
`vs/src/vs/kernel/wasm/program-runtime.wat` (commit `e9aa768`), each one WASI call over an import every artifact
already carries — the import floor did not move (13 functions when this was written; the shipped artifacts import 19 today, `wasm-objdump -x -j Import`):

| spelling in `.vs`        | WASI call                       | answers                                            |
| ------------------------ | ------------------------------- | -------------------------------------------------- |
| `(System/getenv name)`   | `environ_get`                   | the value, or nil                                  |
| `(wasi/fd-read fd max)`  | one `fd_read`                   | 1..max bytes as a byte string; nil at end of input |
| `(wasi/fd-filetype fd)`  | `fd_filestat_get` @16           | the WASI filetype (2 = terminal); nil on error     |
| `(wasi/fd-ready? fd ms)` | `poll_oneoff` (fd_read + clock) | would a read block?                                |

Measured before writing them (scratch WAT probes, then again from a compiled program on the landed artifact): over a
pipe `fd_read` on fd 0 answers each write as it arrives (3 bytes, then 2, then 1) — not a filled buffer; stdout is
unbuffered; a pty reads filetype 2 on fd 0/1/2, a pipe or a redirected file 0; `poll_oneoff` answers an idle stdin
with the clock and bytes or end of input with the fd event, but the **first** 0 ms poll of a session answers false
even with bytes waiting (wasmtime's stdin reader is not primed) — 20 ms answers true, later 0 ms polls are exact.

Landed by the chain (commit `907d9311`): cut → gen1 → gen2 → gen3, **fixed point gen3 == gen2** (2,152,846 B, +634 B
for the four arms), both sealed sidecars verify, `check-artifact-freshness` reads FRESH at
`gen=945fae70a source=e9aa768ce`, `scripts/gate-battery` GREEN, and an independent chain run with
`CHAIN_SOURCE_COMMIT=e9aa768ce CHAIN_REPLACED_REV=e9aa768ce` reads `REPRODUCED` (all eight files byte-identical).
The repo suite on it: `VS-TEST: files=91 pass=91 fail=0 walled=0`, every row and assertion count equal to the
previous receipt. Cost: the core +630 B (1.52× its 0.5 MB floor, unchanged ratio), and every linked program +20 B —
one 5-byte index-keeping stub per added core function (vs/docs/build.md, Sizes).

## Decision 1 — editor provenance: (a) hand-written in VS

`vs/src/vs/term/lineedit.vs` (602 lines) + `vs/src/vs/term/io.vs` (109 lines).

|                 | (a) VS                                                                             | (b) noline (Rust)                                                                                                                  | (c) linenoise (C)                                                                         | (d) busybox lineedit via vs2wat                                     |
| --------------- | ---------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------- | ------------------------------------------------------------------- |
| rule 4a         | **is** `.vs` — no port step                                                        | a Rust→wasm toolchain, then a second module THE LINK cannot link (it links `.vs` records over the core), or a port to `.vs` anyway | same as (b) with a C toolchain; wasi-sh's `wasistubs.c` shows the stubs, not a `.vs` path | a transpile through an unsupported experiment, entangled with libbb |
| completion hook | a VS fn value `(fn [prefix] candidates)` — the REPL passes a closure over its vars | crosses a language boundary per call                                                                                               | a C callback; same                                                                        | filename-oriented; must be rewritten for VS vars                    |
| testability     | IO-free value; `deftest` in the language's own runner + the PTY suite              | its own Rust tests; ours would only reach it through the PTY                                                                       | PTY only                                                                                  | PTY only                                                            |

What was taken from the candidates rather than their code: noline's shape (an IO-free state machine — bytes in,
bytes out, the caller owns IO) is the core's shape (`feed`: editor × chunk → editor with `:out` and `:done`);
linenoise's multi-line refresh (back to the first row, clear below, rewrite, place the cursor, a forced newline at
an exactly full row) is the renderer's; readline's bindings are the keymap.

## Decision 2 — the guest/host interface

The full definition is `vs/term/vs-term.wit` (the clean interface, for the future embedder) and its preview1
encoding (what every host does today), side by side in that file's header. The surface:

**Raw-mode contract: host-always-raw, announced — no set-raw-mode call.** When the host has put the terminal in raw
INPUT mode it says so with `VS_TERM=raw`; the guest never asks. Why: under the stock CLI the guest can reach the host
only through its output bytes, so a "set raw" request would make the host parse the guest's output (no longer a
dumb pump, and a new tearing/latency surface); and the guest never needs cooked mode while a session runs — it does
all the editing, and WASI cannot spawn a child that would want the terminal cooked. The raw mode is libuv's
(`UV_TTY_MODE_RAW`, what Node's `setRawMode` sets): no ECHO/ICANON/ISIG/IEXTEN, no ICRNL/IXON/BRKINT/INPCK/ISTRIP, CS8,
VMIN 1 — and **ONLCR kept**, so a program's plain `\n` still renders as a new line. Measured on the pty while the
wrapper runs: `ECHO False ICANON False ISIG False ONLCR True` (`test_raw_mode_is_the_hosts_and_announced`).

**Mode.** `vs.term.io/mode`: `:raw` when `VS_TERM=raw` and fd 1 is a terminal (filetype 2) — the editor runs — or
when `VS_TERM=raw-relay`: a host that keeps the contract AND relays fd 1 to the terminal itself (added by the REPL
work: its host reads the guest's marks on stdout, vs/repl/REPL-DECISIONS.md E14);
`:tty` when fd 0 and fd 1 are terminals the host left cooked — plain lines, a prompt, no escapes; `:plain`
otherwise — plain lines, no prompt, no escapes.

**Window size.** `COLUMNS`/`LINES` at spawn (the guest knows its width before its first read), then every change
in-band (below). wasi-libc has no `ioctl`, so `TIOCGWINSZ` is not reachable from a guest under the CLI.

**Resize and interrupt — the hardest problem: in-band, on the stream the guest is already parked on.** A guest
blocked in `fd_read` returns when bytes arrive, so the host delivers events _as bytes_ on stdin:

| event     | bytes                     | why this shape                                                                                                                                                 |
| --------- | ------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| resize    | `ESC [ 8 ; rows ; cols t` | the xterm size report — the exact reply a real xterm sends to `CSI 18 t`; no key produces it; a decoder written for real terminals already has the CSI grammar |
| interrupt | `0x03`                    | what raw mode produces for C-c anyway (ISIG off: there is no SIGINT); a signal sent to the host maps to the same byte                                          |
| end       | `fd_read` of 0 bytes      | the stream's own end                                                                                                                                           |

No signal, no ioctl, no extra import — it works on stock `wasmtime run` today, and the same encoding serves the Node
ring and the browser ring, so the guest has exactly one decoder. The host inserts an event **only at a key
boundary**: never inside an escape sequence the terminal is still sending (a held lone ESC releases after 100 ms) and
never inside a bracketed paste. This is wasi-sh's synthesized SIGWINCH, made host-independent.

_A busy guest_ (computing, not reading) sees the bytes when it next reads; for cooperative interruption it can poll
`(wasi/fd-ready? 0 ms)` — measured above.

**Piped-stdin fallback.** No `VS_TERM` → the editor is never constructed: `vs.term.io/next-line` reads plain lines
(a chunk can carry several; a last line without `\n` is answered whole). The demo groups lines into complete forms
with the same predicate the editor's Enter uses, so a piped script and a typed session see the same inputs.

**Existing shapes reused.** wasi-sh's `__host_winsize` / `__host_winch` → `COLUMNS`/`LINES` + the in-band size
report; wasm_os's `tty-set-raw` → host-always-raw (announced, not requested); WASI's `terminal-input` /
`terminal-output` detection resources → `wasi/fd-filetype` + `get-mode`; `size.get-terminal-size` → `get-size` in
`vs-term.wit`. The WIT world `vs:term/vs-term-guest` is written so an embedder can serve it as a named import group
later; vs.term.io is the only guest code that would change.

## Decision 3 — host shims

**wasmtime CLI (P0, working): `vs/term/hosts/wasmtime/vs-term`, Python 3 standard library.** Raw mode is
`termios`; the child is `subprocess` (`wasmtime run` + the artifact's `-W` flags, `--env VS_TERM=raw COLUMNS LINES`);
the pump is `select` over the terminal, the child's stdin (non-blocking, queued) and a signal self-pipe; SIGWINCH
→ the size report, SIGINT → 0x03, SIGTERM/SIGHUP → restore + terminate + exit 128+n, SIGTSTP/SIGCONT → restore and
re-arm, every exit path restores the terminal (and turns bracketed paste off, in case the guest died mid-line).
Why Python over the alternatives: everything the wrapper needs is in its standard library with no build step and
no binary per platform; it is on every Unix box that has wasmtime; and VS's own rule names it — "Product code is
`.vs` or WAT; tooling is bash or Python; write no JavaScript". Rust is the right language when this becomes the
embedder (decision 2's import group), C for a dependency-free binary; for ~330 lines of glue neither earns a
toolchain. Windows is not served (no termios; a ConPTY host is the embedder's).

_One pump direction, deliberately._ The brief sketches a wrapper that pumps both directions. This one pumps stdin
(required: injection needs it) and gives the child the terminal itself as stdout/stderr: zero copies, no added
latency, and no tearing beyond the guest's own write granularity — which is one redraw per input chunk (the editor
batches every key of a chunk into one `fd_write`; that is the "batch until the guest blocks" pattern, done in the
guest). Pumping stdout would only add a hop.

A `.vs` program is compiled on the fly (`vs-term vs/term/demo/repl.vs`), cached by content hash — of the program, the
libraries it requires (transitively) and the builder and core that compile it (`compile_key`; `vs/term/test/compile_cache_test.py`).

**Node (P1) and browser (P2): committed as JavaScript — a recorded exception to rule 16.**

_The operator's decision, 2026-10-03, verbatim:_ "Decision: authorize the JS hosts. Commit the Node host and the
browser host to the branch: Port the scratch prototypes faithfully (Node ~69 lines, browser ~79 lines plus the
xterm.js wiring). Make sure the browser host is tested against the final `repl.wasm` with the ^C fix, not the stale
copy that failed the first Chromium run. Keep them thin — no feature growth beyond what the prototypes proved (23/23
PTY on Node, 8/8 in headless Chromium). Record the exception in `SCOPE-DECISIONS.md`: why JS is unavoidable on these
platforms, that the guest `.wasm` is identical across hosts, and the new census counts with the committed lines
included. Push when green. Do not rebase — the coordinator will rebase onto main and merge."

_Why JavaScript is unavoidable here._ Node and a browser execute only JavaScript and wasm, and a wasm module cannot
instantiate itself — something must call `WebAssembly.instantiate`, put the terminal in raw mode (`setRawMode`) or
receive its keys (xterm.js `onData`), and own a `SharedArrayBuffer` + `Atomics.wait` so the guest can block in
`fd_read`. The repo's sanctioned form for host calls, `.vs` with `js/` interop (rule 16 arm b), has no execution path
on either platform today: the JS backend is retired and the wasm leg traps `js/` names. So the hosts are JavaScript,
confined to platform calls; every edit, key decode and redraw stays in the guest.

_The guest is identical across hosts — measured, one file._ `vs/bin/vs compile vs/term/demo/repl.vs` is
deterministic (two compiles: sha256 `72aa6bc2728f2f9b…`), and that one file passed on all three hosts:

| host         | files                                                             | result on `repl.wasm` sha256 `72aa6bc2…`                                                                                                    |
| ------------ | ----------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------- |
| wasmtime CLI | `hosts/wasmtime/vs-term` (Python)                                 | `PROGRAM=… python3 vs/term/test/pty_test.py` → `PTY-TEST: tests=25 pass=25 fail=0`                                                          |
| Node 24      | `hosts/node/vs-term-node.mjs` + `worker.mjs`                      | `PROGRAM=… HOST=…/vs-term-node.mjs python3 vs/term/test/pty_test.py` → `PTY-TEST: tests=25 pass=25 fail=0`                                  |
| browser      | `hosts/browser/index.html` + `host.js` + `worker.js` + `serve.py` | `PROGRAM=… node vs/term/test/browser_test.cjs` (headless Chromium, xterm.js 5.5.0) → `BROWSER-TEST: checks=8 pass=8 fail=0`, no page errors |

_Faithful to the prototypes, with two named exceptions._ The Node files are the prototype line for line plus a usage
check and a `node --no-warnings` shebang (the prototype was always run that way; `node:wasi` otherwise prints an
experimental warning onto the terminal). The browser files are the prototype with the program served as
`program.wasm` by `serve.py`, xterm.js 5.5.0 loaded from jsdelivr with SRI (the CDN's bytes were checked equal to the
npm package the prototype used), and a dead line removed. Beyond them:

1. **Node: the key-boundary rule (+13 lines).** The faithfully-ported host passed the 23 tests the prototype passed
   (and the newer keyword test) but failed `test_a_resize_waits_for_a_paste_to_end`, added after the prototype run:
   a resize during a slow paste was inserted into the user's text (`abc[8;30;100tdef`). The rule is part of the
   contract every host keeps (`vs-term.wit`; the wasmtime host's `Pump`), so the Node main thread now holds an event
   while the forwarded bytes end inside an escape sequence (released after 100 ms) or a bracketed paste. The browser
   needs no such code: xterm.js hands over a whole key sequence or a whole bracketed paste in one `onData` call, so an
   event cannot split one.
2. **Browser: `poll_oneoff` waits on the ring's write count** (the prototype waited on a slot nothing notifies, so a
   `wasi/fd-ready?` with a timeout slept its whole timeout even when a key arrived) — the Node worker's behavior.

_The census, with the committed lines included_ (`vs/scripts/js-census --worktree`; banked in
`vs/.js-census-baseline` in the same commit, with an attribution line):

| row                                         |                  before |                                                                                                             after |
| ------------------------------------------- | ----------------------: | ----------------------------------------------------------------------------------------------------------------: |
| other (RATCHET)                             |        0 lines, 0 files | **174 lines, 4 files**: `vs-term-node.mjs` 45, `node/worker.mjs` 45, `browser/host.js` 24, `browser/worker.js` 60 |
| tests (report-only)                         | 84,655 lines, 331 files |                                                     84,719 lines, 332 files (`vs/term/test/browser_test.cjs`, 64) |
| generated · tooling · lang-src · parent-src |   0 · 9,343 · 108 · 685 |                                                                                                         unchanged |
| js-refs · host-lines                        |               3,999 · 0 |                                                                                                         unchanged |

The wasm ratchet (`.wasm-ratchet` 0 lines, `.wasm-ratchet-bridges` empty) is unchanged: nothing here is a bridge
into the compiler, and the language implementation under `vs/src/vs` gained no JavaScript.

## Decision 4 — C-c (provisional)

`0x03` cancels the line being edited: `^C` is written at the end of the input, then a fresh prompt; the session
survives; the cancelled line does not enter the history (`test_ctrl_c_cancels_the_line_and_the_session_survives`).
A signal sent to the host is the same event (`test_sigint_to_the_host_is_an_interrupt`). While the guest is busy the
byte waits in the stream; resumable or cooperative interruption of a running evaluation is the REPL project's
(`wasi/fd-ready?` is there for it). C-z and C-\ do nothing (no job control; fork is ENOSYS). Provisional: the REPL
project may refine interrupt semantics.

## Decision 5 — the completion seam

`(:complete opts)` is `(fn [prefix] candidates)`: `prefix` is the text before the cursor back to a delimiter
(whitespace, `( ) [ ] { } " ; , ' `` ` `` ~ @ ^ \`), `candidates` a seq of strings, each replacing the prefix. One
candidate is inserted; several insert their longest common prefix; a Tab that cannot extend rings the bell, and the
next lists them in columns under the input with a fresh prompt below. The editor knows nothing else, so the REPL
fills it from VS vars without touching the editor core (`lineedit_test.vs`, "the seam is replaceable"). The stub is
the demo's fixed list of ~90 core names.

## Decision 6 — the non-negotiables, verified

- Piped stdin → plain line reads, editor never engaged: `test_piped_stdin_plain_lines_no_escapes`,
  `test_script_redirect_plain` (`< script`), `test_piped_stdin_with_a_terminal_stdout`.
- Non-TTY stdout → no escape byte: the same tests plus `test_terminal_stdin_with_a_piped_stdout` (`vs-term … | cat`)
  assert `b"\x1b" not in output`; `test_bare_wasmtime_on_a_cooked_terminal` asserts it with no host shim at all.

## Decision 7 — the browser host's file edge (`vs edit --browser`, B1)

_The operator's decision (the veil-edit work's brief, 2026-10-04), verbatim:_ "DESIGN DECISION A2 + B1. A text-mode
renderer running inside the compiled program, displayed through the browser host's xterm.js (no DOM, no
replicant/nexus rewrite). File open/save via a single-file preopen in the browser worker plus a save route in
`serve.py`. (If the operator keeps the JS freeze on the browser host, fall back to B3: save only through terminal
hosts, which works today via vs-term.)" B1 was decided, so decision 3's freeze is lifted for exactly this and no more.
The options and the recommendation are in `docs/code-editor/resurrect-research.md` §3.3–3.4; the editor is
[`../veil/README.md`](../edit/README.md).

**What the worker does** (`hosts/browser/worker.js`, 60 → 84 lines: +32 −8). At start it fetches `file`; when
`serve.py` answers with an `X-Veil-File` header, that one file is the whole of a preopened `/` (fd 3) and the program's
argument (`args` = `program.wasm`, its name). `fd_prestat_get(3)` answers a directory; `path_open` opens that one name
— ENOENT for any other, and for the file while it does not exist unless `O_CREAT` — as a fresh fd; `fd_read` and
`fd_filestat_get` serve its bytes and size; `fd_write` on a write fd appends and `PUT`s the whole file to `serve.py`
with a synchronous request (allowed in a worker) **before it returns**, so a refused or failed save is `EIO`, the
guest's `spit` throws, and the editor says so on its status line; `fd_close` of a file truncated and never written
`PUT`s it empty. Every other function is as before, and the import set is unchanged (the editor's
`edit.wasm` imported those 13 and nothing else when this was written: `wasm-objdump -x -j Import`; 19 today).

**What the server does** (`src/hosts/browser/serve.py`, Python): `--file PATH` adds `GET /file` (200 with the bytes, or 404
while the file does not exist; `X-Veil-File` names it, percent-encoded) and `PUT /file` (create or truncate, then the
bytes — `spit`'s semantics on a disk); `--open` opens the page when there is a display; port 0 is any free port.
**Without `--file` nothing changes**: `GET /file` is 404 with no header and the worker preopens nothing —
`vs/term/test/browser_test.cjs` on this tree: `BROWSER-TEST: checks=8 pass=8 fail=0`.

**Threat model.** The writer is the user's own tab; the server is a local tool on loopback,
and `/file` reaches exactly one file, the one named on the command line. Another web page in the same browser
cannot write it: `PUT` is not a simple request, so the browser asks a CORS preflight that `serve.py` never grants, and
a cross-origin `GET` gets an opaque response it cannot read. DNS rebinding (an attacker's name resolving to
127.0.0.1, which makes their page same-origin) is refused by the Host check: `/file` answers only
`127.0.0.1:<port>` and `localhost:<port>` (measured: `vs/veil/test/edit_browser_test.cjs`, a `PUT` with another Host
→ 403, the file untouched). Not defended: other local users of the machine can connect to the loopback port, as to
any local development server — `vs edit --browser` is for one's own machine. There is no broker, no shared state and
no remote write, so no proof gate applies.

**Census** (`vs/scripts/js-census`, base `cec172c4` → this tree): `hosts` 174 → 198 lines, 4 files (no file added);
`tests` (report-only) gains `vs/veil/test/edit_browser_test.cjs`; every other row unchanged; `js-census --check` OK.

## Decision 8 — the DOM host of the vs.dom bridge (CLJSJ, Phase 3)

_The CLJSJ work's brief (2026-10-05):_ "PHASE 3: build the bridge; shim the 20 DOM APIs … Host shims stay thin (the
terminal-layer decision applies). The .vs side carries the logic." The design is `docs/cljs-compat/design.md` §4; the
guest side is `vs/src/vs/dom.vs` (vs.dom: the shadow document, listeners, location and history, fetch and XHR).

**What the page does** (`hosts/browser/dom.html`, 4 lines, and `hosts/browser/dom.js`, 147 lines, beside the unchanged
`worker.js`). It pumps JSON lines into the guest's fd 0 ring — events (with the fields the guest asked to capture),
query answers, fetch / XHR / EventSource / Worker responses, popstate — and reads the guest's fd 1: each APC frame
`ESC _ vsdom SP <json> ESC \` is a batch of ops, each applied with one platform call (create, append, insert, remove
and replace nodes; attributes, properties, styles, classes; listeners; focus, blur, scrolling, selection; history
push / replace / go; navigation; fetch, XHR, EventSource, Worker; console). Bytes outside frames are the program's
output, shown in the console. Nothing is decided page-side: node ids, listener ids, what to prevent and which fields
to capture all come from the guest. The census row is `hosts` (`vs/.js-allowlist`).

**The import set.** An artifact built from today's kernel sources imports 19 preview1 functions — the committed
artifact's 13 and six filesystem calls (`path_filestat_get`, `path_create_directory`, `path_unlink_file`,
`path_remove_directory`, `path_rename`, `fd_readdir`; measured on the chain build of main's corpus too) — and a page
that provides 13 fails to instantiate it (LinkError). `worker.js` answers the six for its one-file `/`: the served
file's stat and its listing; nothing is made, moved or removed (ENOTCAPABLE).

**Verified** (2026-10-05, chain-c10's landed builder, headless Chromium): `vs/test-browser/cljs/browser_test.cjs` 8/8
(render, click, input, reitit history start / pushState / back, a cljs-ajax GET) and `veil_test.cjs` 6/6 (the Veil app
loads, renders, takes typing and Enter, saves through Ctrl+S to disk) — docs/cljs-compat/design.md §10.3.

**Threat model.** The page runs one program, `program.wasm` from `serve.py`; ops reach only
nodes the guest made or the page reported to it, and the network calls are the page's own, under the browser's
same-origin rules. Nothing is evaluated: no op runs script text. `innerHTML` is the program's to set, as in any page.

**One limit, named:** the guest's listener runs after the page's dispatch has returned, so its own
`(.preventDefault e)` is too late for the browser's default action. Prevention is declared ahead
(`vs.dom/prevent-default!` per node and event type, or a chord list for keydown) and applied page-side; an undeclared
real click on an `<a href>` navigates. reitit's anchor-click interception is therefore not proven in a page; its
history (pushState from the program, popstate from the back button) is.

## Decision 9 — `vs edit --dom` serves Veil's page; `--browser` stays the text editor (the DOM path's wall)

_The operator's design note (the veil-finish work's brief, 2026-10-06), verbatim:_ "Design note: the old plan (A2+B1:
text-mode renderer via xterm.js, no DOM) predates the shims — its premise was "no replicant/nexus rewrite." That
premise is now false: the replicant path is proven 8/8. Prefer the replicant/DOM path the app was written for. If you
hit a wall with it, fall back to the text-mode renderer and document exactly what blocked the DOM path — the operator
decides then."

**The wall, measured** (`docs/code-editor/veil-finish-status.md` §5 has the rows; `vs/veil/test/edit_dom_test.cjs`
records it on every run). The DOM path serves: the page compiles, loads, edits and saves through the real host. It
does not last: a compiled program has no collector — it frees only what an atom's write replaces
(`vs/docs/architecture.md`, Memory), so a session's total allocation must fit under the slab's 2 GiB — and the page
renders the whole app on every change of its state, three times per keystroke (`action/insert-text` is three
`swap!`s, and `src/veil/app/page.vs` renders on each), at a cost that grows with the file. In headless Chromium, the
renderer's resident memory after each keystroke: on a 5-line file the page is ready at 370 MB, takes about 72 MB per
keystroke and runs out of memory at the 26th (`out of memory: no memory left in the slab, building a vector`, the
trap, `[exit 134]`); on a 118-line file (a copy of `src/veil/app/page.vs`) it takes 1,850 MB to open and runs out at the
first keystroke. The page saves on Ctrl+S, so what was typed since is lost. The text editor, the same way, in the same
host: 244 keystrokes on the 5-line file, 55 on the 118-line one — every one on disk already when it stops. Nothing on
the serving path can move this: the remedies are a collector (the kernel), renders that allocate less or less often
(`src/veil/app.vs`, `page.vs`, `vs.replicant`) — all outside the work's scope, which keeps the compiler, the shims and
`src/veil/` as they are. So, as the note says: **`vs edit --browser` stays the text editor** (decision 7, unchanged),
and the DOM path is `vs edit --dom`, which says on stderr when it starts that it runs out of memory within a few
keystrokes. The operator decides whether the wall is removed — then `--browser` can serve the page.

**What the verb does** (`vs/scripts/vs-wasm-leg`, EDIT CONTRACT). `vs edit --dom <file>` compiles Veil's page —
`src/veil/app/page.vs`, the boot of `src/veil/app.vs` as written (CLJSJ Phase 5, `docs/cljs-compat/design.md` §9) —
once per build into the editor cache, with the repository's `src/` a `VS_CLJS_ROOTS` directory, keyed by the sha256 of
every input of that compile (the page, the prelude the launcher composes in front of it, the builder, the core, the
launcher), and execs `serve.py <page.wasm> <port> --project <file> --css src/veil/app/veil.css`. The page compiled
this way is byte-identical to the CLJS work's own proof build (`vs/test-browser/cljs/veil_test.cjs`, sha256
`cc901609…`). Nothing of the page, the app or the shims changed; `dom.html`, `dom.js` and `worker.js` are decision 8's,
unchanged.

**What the server does** (`src/hosts/browser/serve.py`, Python). The `--project` routes CLJSJ Phase 5 added for the proof
are now the verb's file edge, with four changes: `/` answers the page (`dom.html`) when `--project` is given (the URL
the verb prints is the editor); `/api/init` answers an empty document for a file that does not exist yet (the first
save creates it); the text crosses as UTF-8 with LF line ends, a file whose first line ends in CR LF is saved with CR LF
again (`veil.term-editor`'s rule) and a file that is not UTF-8 is never written from the page (`/api/open` answers
`ok false`; the named file opens empty and its save is refused) — so no save rewrites bytes the page did not show; and
a POST is refused unless the page could have sent it (below).

**Threat model.** The writer is the user's own tab; the server is a local tool on loopback.
Unlike decision 7's one file, the page reaches the PROJECT: every file under `<file>`'s directory can be listed (two
levels), opened and saved — the app's file tree, tabs and save. A path that leaves the project (`..`, an absolute
path, a symlink out) is refused. Another web page in the same browser cannot write: a POST to `/api` must be
`Content-Type: application/json` — a type a cross-origin page cannot send without a CORS preflight, which `serve.py`
never grants (no `OPTIONS` handler: 501), and which a form or a `no-cors` fetch cannot send at all — and, when the
browser names an `Origin`, that origin must be the server's own (`http://127.0.0.1:<port>` or
`http://localhost:<port>`). It cannot read either: `/api/init` and `/api/open` answer without CORS headers, so a
cross-origin read is opaque. DNS rebinding is refused by the Host check, as for `/file`. Measured:
`vs/veil/test/edit_dom_test.cjs`'s refusal check — a `text/plain` POST → 415, a foreign `Origin` → 403, a foreign `Host`
→ 403, `../outside.txt` → `ok false`, the files untouched. Before this decision the route answered a `text/plain` POST
from any origin (a simple request: no preflight), so any page the user visited could have written the project's files
while the proof server ran (measured on base `3c0c9d390`: such a POST with `Origin: http://evil.example` wrote the
file, 200). Not defended, as in decision 7: other local users can connect to the loopback port; the editor is for one's
own machine. No broker, no shared state, no remote write: no proof gate applies.

**Census.** No host file changed; `vs/scripts/js-census --check` OK. The tests row (report-only) gains
`vs/veil/test/edit_dom_test.cjs`.

## Phase-2 decisions

**History: in memory, seedable.** `(:history opts)` seeds it, `(:history ed)` is the history after every line —
the REPL persists it if it wants. Not persistent here because a guest's only writable surface is its first
preopened directory (`vs/docs/abi.md`), whose policy (the working directory, or a state directory) belongs to the
REPL; `spit` rewrites a whole file (no append), and two sessions would clobber one file. Blank lines and an
immediate repeat are not added; capped at 500.

**Multi-line input: yes.** A Lisp REPL's unit is a form, not a line: Enter accepts only when `(:complete? text)`
answers true (default `balanced?`: every `( [ {` closed outside strings, comments and character literals), else it
inserts a newline under a continuation prompt; M-Enter always inserts one; Up/Down move between the input's lines
before they reach the history; Home/End are per line; bracketed paste inserts newlines without accepting.

**The demo's eval: echo.** `vs/term/demo/repl.vs` answers `echo: <pr-str of the input>` (which shows a multi-line
input's newlines exactly) plus `:help :size :history :quit`. Not `vs -e` per line: WASI has no process spawning, and
it would move the session to the host. Not in-guest eval: a linked program carries no compiler (evaluation needs the
builder). Not even read-print: `read-string` traps (uncatchable) on `(+ 1` in a linked program — a typo would kill
the session. The demo proves the terminal layer; the eval loop is the REPL project's.

## Defects found on the way (named so they are not lost; two handled here)

| defect                                                                                                                                                                                                                                         | measured by                                                                   | why not fixed here                                                                                                                                                                                                                                            |
| ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| a string that starts with `:` IS a keyword in a linked program: `(string? ":size")` false, `(keyword? ":size")` true, `(= ":size" :size)` true, `pr-str` prints it bare — so a typed line `:eof` compared with `:eof` ended the demo's session | the transcript's first recording echoed `:sizex]…` unquoted; a one-form probe | the representation is the language's (corpus); **the editor's API no longer exposes it**: `read-line!` answers `[editor kind text]`, the demo quotes text byte by byte; pinned by `a-typed-keyword-is-still-a-line` and `test_a_typed_keyword_is_just_a_line` |
| `read-string` on an unterminated form traps (rc 134) in a linked program instead of throwing                                                                                                                                                   | `(try (read-string "(+ 1") (catch Exception e …))`                            | the reader is corpus (a landing)                                                                                                                                                                                                                              |
| `println` with more than 8 arguments traps                                                                                                                                                                                                     | a 9-argument `println`                                                        | core printing rows (corpus)                                                                                                                                                                                                                                   |
| `(apply max coll)` traps; `clojure.string/split` with a regex traps; `take-last`, `Math/max`, `format`, `with-out-str` are named trips                                                                                                         | one-form programs                                                             | core surface (corpus)                                                                                                                                                                                                                                         |
| a stray top-level `)` makes `vs compile` trap (rc 134, `DIRECT/dispatch-2`) instead of naming a reader error                                                                                                                                   | the editor test file with one extra paren                                     | the compile driver (corpus)                                                                                                                                                                                                                                   |
| inside a linked git worktree the pre-commit `js-census --check` reads 0 lines in every category, so it cannot fail there                                                                                                                       | every commit of this work printed `tooling=0/9343 …`                          | tooling outside the work; the manual `vs/scripts/js-census --check` is correct                                                                                                                                                                                |
| the chain's FATAL hint `git fetch --depth=1 origin <sha>` fails with the short sha it prints (`a8888c878`) in a shallow clone; the full sha works                                                                                              | `stage_land` on this clone                                                    | **fixed here**: `vs/toolchain/chain` defaults `CHAIN_KEPT_FROM` to the full sha and its hint says so                                                                                                                                                          |

# vs-term-node — the Node host

The host side of the byte-pump contract ([`../../ARCHITECTURE.md`](../../ARCHITECTURE.md)) under Node, around the
unchanged linked program. JavaScript by necessity — a recorded, operator-authorized exception to rule 16
([`../../SCOPE-DECISIONS.md`](../../SCOPE-DECISIONS.md), decision 3).

```
vs/term/hosts/node/vs-term-node.mjs repl.wasm      # (its shebang runs `node --no-warnings`)
```

## Design

Two threads, so the guest can block in `fd_read` while the host stays responsive:

* **main thread** (`vs-term-node.mjs`) — `process.stdin.setRawMode(true)` when stdin and stdout are TTYs (libuv's raw
  mode is exactly the contract's: ONLCR kept); `stdin` data → a ring in a `SharedArrayBuffer` + `Atomics.notify`;
  `stdout` `resize` → `ESC [ 8 ; rows ; columns t`, `SIGINT` → `0x03`, each held until the forwarded bytes are at a
  key boundary (not inside an escape sequence — released after 100 ms — nor a bracketed paste); `stdin` end → the
  ring's closed flag; on the worker's exit or SIGTERM: `setRawMode(false)`, `ESC [ ? 2004 l`, exit with its code.
  The announcement is the guest's WASI env: `VS_TERM=raw`, `COLUMNS`, `LINES`.
* **worker** (`worker.mjs`, `resourceLimits.stackSizeMb: 64` — the artifact's `max-wasm-stack`) — `node:wasi`
  (preview1) for everything except three calls served from the ring: `fd_read(0)` (`Atomics.wait` until bytes or
  closed), `fd_filestat_get(0)` (filetype 0 under the byte pump, 2 for a cooked TTY), and `poll_oneoff` when it
  subscribes fd 0. fd 1/2 stay `node:wasi`'s: direct writes, one per guest `fd_write`. The working directory is the
  guest's `/`, as `vs-term` does.

Ring: a 16-byte header (`Int32` written count, read count, closed flag) + 64 KiB of data; one producer, one
consumer.

## Measured (2026-10-03, Node 24.21.0, V8 13.6)

* V8 validates and compiles a linked VS program with no flags (threads; exceptions with `try_table`).
* `PROGRAM=<repl.wasm> HOST=$PWD/vs/term/hosts/node/vs-term-node.mjs python3 vs/term/test/pty_test.py` →
  **`PTY-TEST: tests=25 pass=25 fail=0`** — the same file (sha256 `72aa6bc2…`) and the same tests as the wasmtime
  host: raw mode as announced (`ONLCR True`), in-band resize, a resize held until a paste ends, C-c, SIGINT, SIGTERM
  (143, restored), and every plain path with no escape byte.

## Limits

* The ring does not apply back-pressure: more than 64 KiB of input arriving while the guest is busy overwrites unread
  bytes (the prototype's shape, kept thin).
* POSIX terminals (`setRawMode`); Node 22+ (`node:wasi` preview1, `Atomics.wait` in a worker).

## `vs-serve-node.mjs`: the Node host of the vs.host bridge (L18 C3, C4)

`vs/term/hosts/node/vs-serve-node.mjs [--port N] [--env NAME=VALUE]… <program.wasm>` runs the program under `worker.mjs`
(bridge mode: its stdout comes to the main thread, its stdin is a ring the main thread fills) and owns the platform: a
`node:http` server whose every request becomes an `http` event on the program's fd 0, and the ops the program writes as
`vshost` frames — `http respond`, `fetch get`, `timer wait` — one platform call each. `VS_HOST=node`,
`VS_HOST_OPS=http,fetch,timer`. The program side is `vs.http.server/serve` (`vs/src/vs/http/server.vs`). Drivers:
`vs/test-hosts/node/{serve,fetch}_test.py`.

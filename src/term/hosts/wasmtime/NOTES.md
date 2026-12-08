# vs-term — the wasmtime CLI host

`vs-term` keeps the host side of the byte-pump contract ([`../../ARCHITECTURE.md`](../../ARCHITECTURE.md)) around a
stock `wasmtime run`. Python 3, standard library only (`termios`, `select`, `signal`, `subprocess`, `fcntl`).

```
vs/term/hosts/wasmtime/vs-term vs/term/demo/repl.vs          # compiles it (cached), then runs it
vs/term/hosts/wasmtime/vs-term repl.wasm                     # a linked program
printf '(+ 1\n 2)\n' | vs/term/hosts/wasmtime/vs-term repl.wasm   # a pipe: plain wasmtime, no escapes
vs-term [--dir HOST::GUEST]… [--env NAME=VALUE]… [--wasmtime PATH] [--plain] <program> [args…]
```

The default preopen is the working directory as `/` (what `vs test` grants), so a program's `slurp` reads relative to
where you ran it. `--plain` keeps the terminal cooked even on a TTY (the guest then reads lines with the terminal's
own editing — mode `:tty`).

## What it does on a terminal

1. `tcgetattr` the terminal, set libuv's raw input mode (`raw_attrs`), keep OPOST + ONLCR.
2. Start `wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --env VS_TERM=raw
   --env COLUMNS=<c> --env LINES=<r> --dir … <program>` with stdin a pipe and stdout/stderr the terminal.
3. Loop on `select` over the terminal, the child's stdin (non-blocking writes from a queue, so a busy guest never
   blocks the loop) and a signal self-pipe:
   - terminal bytes → the queue, unchanged;
   - SIGWINCH → `ESC [ 8 ; rows ; cols t` (TIOCGWINSZ on stdout), SIGINT/SIGQUIT → `0x03` — each held until the
     forwarded bytes are at a key boundary (not inside `ESC`, `ESC [ …`, `ESC O`, or a bracketed paste), at most 100 ms;
   - the terminal hangs up → the child's stdin is closed (end of input);
   - the child exits → its code is the wrapper's (128 + n for a signal n).
4. Restore on every path (`finally`): the saved termios (TCSAFLUSH) and `ESC [ ? 2004 l`. SIGTERM/SIGHUP restore,
   terminate the child and exit 128 + n; SIGTSTP restores and stops; SIGCONT re-arms raw mode and reports the size.

Off a terminal (stdin or stdout not a TTY) it runs plain `wasmtime run` with stdin and stdout untouched and no
`VS_TERM`.

## The trap report

The child's stderr is relayed as it arrives — on a terminal, to the terminal — but for wasmtime's own error block
(`Error: failed to run main module …`, written as the child dies), which the host holds. When it reports a trap the
host prints its report instead:

```
vs-term: the program trapped: wasm `unreachable` instruction executed
  the program's last lines on stderr:            (on a terminal: they went to the guest's alternate screen)
    out of memory: no memory left in the slab, building a vector. …
  backtrace, innermost first (names: /root/.cache/vs-edit/edit-<key>.names):
      0    0x1affb  <wasm function 1888>
      2    0x144f7  program/leg:k.vc  (function 1297)
      3    0x34d45  veil.text/line-inner  (function 5065)
      …
```

Each `<wasm function N>` is read through the program's names file (`--names`, default `<stem>.names` beside the
program — what `vs compile` writes; a debug copy `<stem>.debug.wasm` reads `<stem>.names`): `<funcidx>\t<name>` lines,
an index's last line naming it. A frame the file does not name stays as wasmtime printed it; wasmtime's own Rust frames
(`Stack backtrace:`, under RUST_BACKTRACE) are dropped. On a terminal the host first gives the main screen back
(`ESC[?1049l`, colors reset, the cursor shown, bracketed paste off) — the trapped guest cannot — and restores the
terminal's mode as on every exit. No names file, or a block that reports no trap: wasmtime's text, unchanged. The exit
code is the child's (134 for a trap). `vs edit` hands the host the editor's names; `vs edit --debug` runs the editor's
debug copy (a `name` section attached), so wasmtime's own text is named too.

## Why stdout is not pumped

Injection needs only stdin. The guest writes each redraw in one `fd_write` (the editor batches a whole input chunk
into one refresh), so handing it the terminal directly costs no tearing and saves a copy and a hop of latency.

## Measured (vs/term/test/pty_test.py, 2026-10-03)

`PTY-TEST: tests=25 pass=25 fail=0`. While a session runs the pty reads `ECHO False ICANON False ISIG False ONLCR
True`; after C-d it reads `ECHO True ICANON True ISIG True` and the exit code is 0; after SIGTERM, restored and 143.
wasmtime's own stdin over a pipe answers each write as it arrives — keystroke latency is one read.

## Limits

- POSIX only: no termios on Windows. A Windows host is the embedder's (ConPTY), or a port of this file.
- One terminal per session; job control (C-z) is not served — fork is ENOSYS in the guest anyway.
- The guest cannot change the terminal's mode; the contract is host-always-raw (decision 2).

## `--bridge`: the vs.host bridge (L18 C2, C4)

`vs-term --bridge [--env NAME=VALUE]… <program>` runs the program with its stdin and stdout this host's, serving
`vs.host` (`vs/src/vs/host.vs`): the program's stdout is cut into frames (`ESC _ vshost SP <json [rid, family, verb, arg …]>
ESC \`), every other byte passes to this process's stdout unchanged, and answers return on the program's stdin as JSON
lines. Served: `net` (listen, accept, connect, read, write, close over non-blocking sockets in one selector, a handle
table; a write is answered when flushed, so the loop never blocks), `fetch` (urllib on a worker thread) and `timer`;
announced as `VS_HOST=wasmtime`, `VS_HOST_OPS=net,fetch,timer`. No terminal handling in this mode. Python standard
library only. Drivers: `vs/test-hosts/wasmtime/{net,fetch}_test.py`.

THE INLINER (`scripts/vs-wasm-leg`'s table; OPT-3, ruling 2026-10-19, D-OPT-3: on for long-lived hosts, off for
one-shot runs) gives the bridge two modes. A bare `--bridge` run is one-shot — a program that fetches, connects or
waits and exits — and takes the `run` row: no inliner (`VS_INLINING=1` turns it on). `--serve` is `--bridge` for a
long-lived served program and takes the `serve` row, Cranelift's inliner (`-C inlining=y`, read with `vs-wasm-leg
--inline-flags serve`; `VS_INLINING=0` runs it without), up to a module of 6,000,000 B (`SERVE_INLINE_MAX`). Past it
the program runs without the inliner and a stderr line says so (`VS_INLINING=1` keeps it): measured at 3659ca036 the
inliner's compile costs +12.6 s and a 4.76 GB peak at 5.71 MB, and a 34 MB one-shot client run under the old
`--bridge` (always the `serve` row) was killed at 9.5 GB compiling with it. The terminal mode (`vs edit`) and
`vs-mesh` take no inliner — the mesh because wasmtime-py 45 has no setter for it. Driver:
`test/hosts/wasmtime/inliner_choice_test.py`.

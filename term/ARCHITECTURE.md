# VS terminal layer — architecture

The decisions and their reasons are in [`SCOPE-DECISIONS.md`](SCOPE-DECISIONS.md); this file is how the pieces fit.

## The split

```
┌──────────────────────── host (per platform, thin) ────────────────────────┐
│  terminal ── raw INPUT mode (ONLCR kept) ── announce: VS_TERM=raw,        │
│                                               COLUMNS, LINES              │
│  keys/paste bytes ──────────────┐                                         │
│  SIGWINCH ─► ESC[8;r;ct ────────┼─► at a key boundary ─► guest stdin      │
│  SIGINT   ─► 0x03 ──────────────┘                                         │
│  guest stdout/stderr ◄──────────────────────────────── the terminal itself │
│  on any exit: restore the terminal                                        │
└───────────────────────────────────────────────────────────────────────────┘
                     │ fd 0 (bytes + in-band events)        ▲ fd 1 (one write per redraw)
                     ▼                                       │
┌──────────────────────── guest (WASM, identical on every host) ────────────┐
│ vs.term.io        the only host edge: System/getenv · wasi/fd-read ·       │
│                   wasi/fd-filetype · wasi/fd-ready? · print               │
│ vs.term.lineedit  bytes ─► next-key ─► apply-key ─► editor value ─► refresh│
│                   (IO-free; `feed` per chunk; read-line! drives it)       │
│ the program       (the demo: vs/term/demo/repl.vs; later: the REPL)        │
└───────────────────────────────────────────────────────────────────────────┘
```

**A line is edited once, in the guest.** The host never echoes, edits, buffers a line or interprets a key; it
moves bytes and keeps the device in the mode the guest was promised.

## The byte-pump contract

| the host                                                                                                                                                                                         | the guest                                                          |
| ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ------------------------------------------------------------------ |
| puts the terminal in libuv raw input mode (no ECHO ICANON ISIG IEXTEN ICRNL IXON BRKINT INPCK ISTRIP; CS8; VMIN 1) and keeps OPOST + ONLCR                                                       | edits only when told (`VS_TERM=raw`) and stdout is a terminal      |
| sets `VS_TERM=raw`, `COLUMNS`, `LINES` when it starts the guest                                                                                                                                  | reads `COLUMNS`/`LINES` before its first read                      |
| pumps the terminal's bytes to fd 0 unchanged                                                                                                                                                     | decodes them (keys, CSI/SS3, UTF-8, bracketed paste)               |
| delivers resize as `ESC [ 8 ; rows ; cols t` and a host-side interrupt as `0x03`, only between keys                                                                                              | treats both as events, never as text                               |
| gives the guest the terminal as fd 1 — or relays fd 1 to the terminal itself and says so with `VS_TERM=raw-relay` (the REPL host, vs/repl/vs-repl, which reads its guest's marks on that stream) | writes each redraw as one string (one `fd_write`)                  |
| restores the terminal on every exit, bracketed paste off                                                                                                                                         | turns bracketed paste on at each prompt and off at each line's end |
| does nothing at all when stdin or stdout is not a terminal                                                                                                                                       | reads plain lines and writes no escape when `VS_TERM` is absent    |

The same contract in WIT, with the preview1 encoding of each function: [`vs-term.wit`](vs-term.wit).

## Resize and interrupt: in-band

The guest spends its idle life parked in `fd_read(0)`. WASI has no signals and the CLI has no ioctl, so the only
thing that can wake it is bytes — so events _are_ bytes, on that stream:

- **resize** — `ESC [ 8 ; <rows> ; <cols> t`, the xterm "text area size in characters" report. The decoder's CSI
  grammar parses it like any key; `apply-key` updates `:rows`/`:cols` and redraws. `COLUMNS`/`LINES` give the size
  before the first read.
- **interrupt** — `0x03`. In raw mode the terminal sends it for C-c (ISIG is off, so there is no SIGINT); a host that
  receives SIGINT anyway writes the same byte.
- **end** — a 0-byte read (`(wasi/fd-read …)` answers nil).

**The key-boundary rule.** A host must not split an escape sequence or a paste with an event: if the bytes it has
forwarded end inside one (`ESC`, `ESC [` + parameter bytes, `ESC O`, or between `ESC [ 200 ~` and `ESC [ 201 ~`),
it holds the event until the sequence completes — at most 100 ms, which is how long a lone ESC key waits. The
guest's decoder is also tolerant: an incomplete sequence at the end of a chunk is kept (`:pending`) and finished by
the next chunk, and a paste split anywhere — even inside its own end marker — is reassembled.

**A busy guest** is not reading; its events wait in the stream (the pipe or the ring) in order. `(wasi/fd-ready? 0
ms)` lets it check without blocking (cooperative interruption is the REPL project's).

## The guest

### vs.term.io — the host edge

The only namespace that touches the host: `getenv`, `tty?` (filetype 2), `read-chunk` (one `fd_read`, ≥ 1 byte),
`ready?`, `write!` (`print`: one `fd_write`), `size`, `mode` (`:raw` · `:tty` · `:plain`), and `next-line` — the plain
reader that never engages the editor. Replacing the four arms with a future import group changes this file only.

### vs.term.lineedit — the editor

An editor is a **value**. `feed` takes it and a byte chunk and answers the next value:

1. **decode** — `next-key` reads one key from the bytes at an index: ASCII, a control byte (`:C-a` …), ESC as the meta
   prefix (`ESC b` → `:M-b`; a lone ESC at the chunk's end waits for its key), CSI (`ESC [` params final: arrows,
   Home/End in every encoding, Delete, `1;5C` C-Right, `200~` paste start, `8;r;c t` resize), SS3 (`ESC O`), UTF-8 (a
   sequence split across chunks waits; a malformed one is U+FFFD). Nothing complete → the rest is `:pending`.
2. **apply** — `apply-key` maps a key to a command over `{:buf [code point strings] :pos …}`.
3. **stop at the line's end** — Enter on a complete input, C-c, C-d on an empty line: `:done` is set and the bytes
   after it stay in `:pending` for the next line (typeahead survives).
4. **render once** — if anything changed, one `refresh` for the whole chunk: back to the prompt's row (`ESC [ n A`,
   `\r`), clear below (`ESC [ J`), the prompt and the input (continuation prompts after newlines, a tab drawn as one
   space), a forced `\r\n` when the text ends exactly at the right margin (the deferred-wrap column), then the cursor
   placed (`ESC [ n A`, `\r`, `ESC [ n C`). The cursor geometry comes from `layout`, which models the terminal's
   autowrap cell by cell (wide characters wrap whole; zero-width marks take none; prompt colors take none).

All of it is `.vs`; all of it is testable without a terminal (`vs/term/test/lineedit_test.vs`).

`read-line!` is the driver: `begin-line` (per-line state reset, bracketed paste on, prompt drawn, typeahead decoded),
then `write` → `read` → `feed` until `:done`; it answers `[editor kind text]`: kind `:line` with the line's text,
`:interrupt` or `:eof` with nil. The kind is apart from the text because a `:`-led string IS a keyword in VS
(`(= ":eof" :eof)` is true) — a typed line `:eof` is a line. Its io is a map `{:read (fn [] chunk-or-nil) :write (fn [s])}` — vs.term.io's arms in a program, a list of
chunks in a test.

### Keys

| keys                                                                                       | command                                                                             |
| ------------------------------------------------------------------------------------------ | ----------------------------------------------------------------------------------- |
| printable, UTF-8                                                                           | insert at the cursor                                                                |
| Backspace (DEL, C-h) · Delete (`ESC[3~`) · C-d on a non-empty line                         | delete before / at the cursor                                                       |
| Left Right · C-b C-f                                                                       | one code point                                                                      |
| Home End (`ESC[H` `ESC[F` `ESC[1~` `ESC[4~` `ESC[7~` `ESC[8~` `ESC OH` `ESC OF`) · C-a C-e | start / end of the current line of the input                                        |
| M-b M-f · C-Left C-Right · M-Left M-Right                                                  | one word (letters and digits)                                                       |
| C-w                                                                                        | kill back to whitespace                                                             |
| M-Backspace · M-d (C-Delete)                                                               | kill a word back / forward                                                          |
| C-k · C-u                                                                                  | kill to the line's end / start (C-k at a line's end joins the next line)            |
| C-y                                                                                        | yank the last kill                                                                  |
| C-t                                                                                        | transpose                                                                           |
| Up Down                                                                                    | move between the input's lines; past the first / last, the history                  |
| C-p C-n                                                                                    | the history                                                                         |
| Tab                                                                                        | complete through the `:complete` seam                                               |
| Enter (CR or LF)                                                                           | accept when `:complete?` says so, else a newline                                    |
| M-Enter                                                                                    | a newline                                                                           |
| C-l                                                                                        | clear the screen and redraw                                                         |
| C-c                                                                                        | cancel the line (`^C`), fresh prompt                                                |
| C-d on an empty line                                                                       | end of input                                                                        |
| bracketed paste                                                                            | inserted as text: CR LF / CR → newline, other control bytes dropped, never accepted |

### Seams (the REPL fills them; the editor core does not change)

| option                 | shape                                                   | default         |
| ---------------------- | ------------------------------------------------------- | --------------- |
| `:complete`            | `(fn [prefix] candidates)`                              | no candidates   |
| `:complete?`           | `(fn [text] bool)` — Enter accepts                      | `balanced?`     |
| `:history`             | a vector, oldest first; `(:history ed)` after each line | `[]`            |
| `:prompt` / `:prompt2` | strings; colors allowed                                 | `"> "` / spaces |

## The kernel arms

`vs/src/vs/kernel/wasm/program-runtime.wat`, "TERMINAL ARMS": `prog:System/getenv/1`, `prog:wasi/fd-read/2`,
`prog:wasi/fd-filetype/1`, `prog:wasi/fd-ready?/2`. Each `prog:<name>/<arity>` export becomes an override row at the
bake (`vs/src/vs/toolchain/bake.vs` `symtab-rows`), so a program's call by that spelling links to it. No import was
added; every block is fully written before it is read and released before return.

## Hosts

| host         | where                                                                                                      | status                                                |
| ------------ | ---------------------------------------------------------------------------------------------------------- | ----------------------------------------------------- |
| wasmtime CLI | [`hosts/wasmtime/vs-term`](hosts/wasmtime/vs-term) (Python 3 stdlib) — [notes](hosts/wasmtime/NOTES.md)    | working; PTY suite 25/25                              |
| Node         | [`hosts/node/vs-term-node.mjs`](hosts/node/vs-term-node.mjs) + `worker.mjs` — [notes](hosts/node/NOTES.md) | working; the same PTY suite 25/25 on the same `.wasm` |
| browser      | [`hosts/browser/`](hosts/browser/index.html) (xterm.js, `serve.py`) — [notes](hosts/browser/NOTES.md)      | working; 8/8 in headless Chromium on the same `.wasm` |

## Tests

| layer            | command                                                              | covers                                                                              |
| ---------------- | -------------------------------------------------------------------- | ----------------------------------------------------------------------------------- |
| editor core      | `VS_TEST_DIR=vs/term/test vs/bin/vs test -v`                         | decoder, commands, history, completion, paste, events, widths, wrapping, the driver |
| end to end       | `python3 vs/term/test/pty_test.py -v`                                | real ptys, a VT100 screen model, every host path and the plain fallbacks            |
| another host     | `HOST="<command>" python3 vs/term/test/pty_test.py`                  | the same tests against any host that keeps the contract                             |
| the browser host | `node vs/term/test/browser_test.cjs` (Playwright; headless Chromium) | eight checks on xterm.js's own screen buffer                                        |
| a transcript     | `python3 vs/term/test/pty_test.py --transcript <file>`               | [`demo/TRANSCRIPT.md`](demo/TRANSCRIPT.md)                                          |

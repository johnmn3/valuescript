# VS REPL

A REPL for VS with a live session, and an nREPL server editors jack into (Calva). One wasmtime process — the
**engine** — holds the session; a small Python host owns the terminal or the TCP port and rebuilds the engine when
it is interrupted or crashes. Why it is built this way: [`REPL-DECISIONS.md`](REPL-DECISIONS.md). How the pieces fit:
[`ARCHITECTURE.md`](ARCHITECTURE.md). Editor setup: [`CALVA.md`](CALVA.md).

## Use

```
vs/repl/vs-repl                                   # a terminal: line editor, history, completion, C-c, C-d
printf '(def x 1)\n(inc x)\n' | vs/repl/vs-repl   # a pipe: one result per line, no prompt, no escapes
vs/repl/vs-nrepl                                  # nREPL on a free port; writes ./.nrepl-port
vs/repl/vs-nrepl --port 7888                      # a fixed port
```

The first run compiles `repl.vs` / `nrepl.vs` with `vs/bin/vs compile` into `~/.cache/vs-term` (keyed by the content
of every source the engine is compiled from — the libraries it requires, transitively — and of the builder and core
that compile it, so an edit or a new landing compiles again; ~8 s); later runs start in ~0.2 s. `--engine <file.wasm|file.vs>` runs another build. Requirements:
`wasmtime` (45+) and Python 3 on PATH; POSIX.

**The native host** (2026-11-23, BUILD-CUTOVER §5a group 6) — what `vs` with no arguments launches once vs.main's run
replaces the bash front (vs.main's `repl-host-argv`; until then bare `vs` still execs `vs-repl`):
`host.vs` — vs-repl's duties written in VS (the marks, the busy/idle state, C-c and trap rebuilds over the journal) —
run by the native loader with the bridge and the terminal both on (`vs-aot --host --term`: raw mode, the byte pump and
the in-band events are the loader's, arriving as `tty` events; the engine is a child of the bridge's proc family, its
stdio pipes), over the engine's native build:
`vs-aot --host --term --inherit-env --dir /::/ host.wasm <vs-aot> <vs/src> --engine <repl.wasm>`, `host.wasm` and
`repl.wasm` compiled by `vs compile`. Its differences from vs-repl are named in its header.
`vs-repl` and `vs-nrepl` stay for their drivers and for nREPL.

Recorded on a pty ([`TRANSCRIPT.md`](TRANSCRIPT.md), every step's screen; C-c was pressed during the `loop`):

```
user=> (defn sq "Square." [n] (* n n))
#'user/sq
user=> (map sq (range 5))
(0 1 4 9 16)
user=> [*1 *2]
[(0 1 4 9 16) #'user/sq]
user=> (doc sq)
-------------------------
user/sq
([n])
  Square.
nil
user=> (throw (ex-info "boom" {:a 1}))
Execution error: boom
{:a 1}
user=> (loop [i 0] (recur (inc i)))

;; interrupted — rebuilding the session
;; session rebuilt (5 inputs replayed, 197 ms)
user=> (sq 7)
49
user=> (def my-total 42)
#'user/my-total
user=> (inc my-total)
43
```

What a session has: `def`/`defn` and atoms that persist; `*1 *2 *3 *e *ns*`; `ns`, `in-ns`, `require` (with `:as`,
`:refer`) and `load-file` mid-session, from source; `doc` with arglists and docstrings; completion (Tab) from the
session's vars, aliases and the runtime's functions; history in `~/.vs_repl_history`; every error printed and the
session kept (read errors, compile errors, exceptions with a stack of the interpreted calls, and — by a rebuild —
traps). `:quit`, `:exit`, `:q` or C-d leave.

Output is bounded (OUTPUT-CONTROL.md): `*print-length*` and `*print-level*` (Clojure's, default `nil`) and
`*output-limit*` (bytes one evaluation may print, default 65536) are per session, set mid-session with
`(set! *print-length* 50)` or for one form with `binding`. `(range)` at the prompt returns; past the limit the output
ends with `… [output truncated at 65536 bytes]`, once, and the evaluation is stopped (`Execution error: output limit
reached …`). `pr-str` and the other string printers are capped at the same limit (a VS extension).

## Environment

| variable                             | meaning                                                                                  |
| ------------------------------------ | ---------------------------------------------------------------------------------------- |
| `VS_REPL_ROOT`                       | the project root whose `deps.edn` is read (default: the working directory)               |
| `VS_REPL_PATH`                       | extra source roots, `:`-separated, searched first (the hosts then add VS's own `vs/src`) |
| `VS_REPL_HISTORY`                    | the history file (default `~/.vs_repl_history`)                                          |
| `VS_REPL_ENGINE` / `VS_NREPL_ENGINE` | the engine to run (as `--engine`)                                                        |
| `WASMTIME`                           | the wasmtime binary                                                                      |

The classpath is `VS_REPL_PATH`, VS's own library sources (`vs/src`: `(require '[vs.term.lineedit :as le])` loads the
line editor from source), then `deps.edn`'s `:paths` (default `src`), its `:local/root` deps' `src`, and its git deps
already fetched by the Clojure CLI (`~/.gitlibs/libs/<lib>/<sha>/src`); a git dep that is not on disk is named in the
error when a `require` misses. `require` looks for `<ns>.vs`, `.cljc`, `.clj`. A file is loaded the way the compiler
compiles one — its top-level defs exist before its first form runs, so a form may call a def further down.

## Files

| file                           | what                                                                                                                            |
| ------------------------------ | ------------------------------------------------------------------------------------------------------------------------------- |
| `repl.vs`                      | the terminal engine: line editor / plain lines, history, completion, the host marks                                             |
| `nrepl.vs`                     | the nREPL engine: `vs.nrepl.server` framed on stdin/stdout                                                                      |
| `vs-repl`                      | the terminal host (Python): raw mode via `vs/term/hosts/wasmtime/vs-term`, C-c and trap rebuilds                                |
| `vs-nrepl`                     | the nREPL host (Python): TCP, `.nrepl-port`, one request in flight, interrupt = rebuild                                         |
| `engine.py`                    | what the hosts share: finding/compiling the engine, its command line, its marks, bencode framing                                |
| `gen-vocab`, `gen_vocab.vs`, `arglists.clj`, `arglists.tsv` | generate `src/vs/repl/vocab.vs`, the runtime functions the REPL calls (the generator is VS; `--arglists` refreshes the tsv with bb) |
| `bench/`                       | `boot.py`, `grow.py`, `rebuild.py` — the measurements in REPL-DECISIONS.md                                                      |
| `OUTPUT-CONTROL.md`            | output control: the print settings, the per-evaluation cap, the marker — decisions and measurements                             |
| `test/`                        | the suites below                                                                                                                |
| `../src/vs/repl/`              | the engine libraries: `eval.vs` (evaluator), `session.vs`, `print.vs` (the bounded printer), `read.vs` (read check), `vocab.vs` |
| `../src/vs/nrepl/`             | `bencode.vs`, `server.vs` (the nREPL ops)                                                                                       |

## Tests

```
VS_TEST_DIR=vs/repl/test vs/bin/vs test -v          # bencode, nrepl_ops, session, print, output (.vs)
python3 vs/repl/test/pty_repl_test.py -v            # the terminal REPL on real ptys + pipes
python3 vs/repl/test/nrepl_client_test.py -v        # the nREPL server over TCP (incl. Calva's requests)
```

`PROGRAM=` / `ENGINE=` point the Python suites at a prebuilt `repl.wasm` / `nrepl.wasm` instead of compiling.

## Limits (v1)

- No user `defmacro` (the compiler does not support it yet — REPL-DECISIONS.md E8).
- JavaScript interop forms (`js/…`, `new`) are not evaluated. Method calls are the ones VS values carry natively
  (`.charCodeAt .charAt .indexOf .startsWith .includes .substring .slice`, `.-length` of a string); property reads
  work on maps.
- C-c is not resumable: the running input is abandoned and the session rebuilt from its journal, which re-runs the
  journaled inputs' side effects (ruling 2).
- The interpreter is ~10–40 µs per call (REPL-DECISIONS.md §6); compiled programs are far faster.
- Measured runtime defects the REPL works around or records: REPL-DECISIONS.md §5.

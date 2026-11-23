# vs/term — the VS terminal layer

Full line editing for VS programs on a terminal, **implemented in the guest** (`.vs`, compiled into the program's
wasm) and identical on every host; the host only puts the terminal in raw mode and pumps bytes. A line is edited
once, in the guest.

```
vs/term/hosts/wasmtime/vs-term vs/term/demo/repl.vs        # try it: arrows, history, Tab, multi-line, C-c, C-d
```

|                                              |                                                                                                                                                                                                                                                             |
| -------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| [`SCOPE-DECISIONS.md`](SCOPE-DECISIONS.md)   | the six scoping decisions and the Phase-2 ones, with reasons and measurements                                                                                                                                                                               |
| [`ARCHITECTURE.md`](ARCHITECTURE.md)         | the guest/host split, the byte-pump contract, in-band resize and interrupt, the editor's internals, keys                                                                                                                                                    |
| [`vs-term.wit`](vs-term.wit)                 | the interface, with its WASI preview1 encoding (what hosts do today)                                                                                                                                                                                        |
| `../src/vs/term/io.vs`                       | `vs.term.io` — the guest's only host edge (four kernel arms)                                                                                                                                                                                                |
| `../src/vs/term/lineedit.vs`                 | `vs.term.lineedit` — the editor: IO-free core + `read-line!` driver                                                                                                                                                                                         |
| [`hosts/wasmtime/`](hosts/wasmtime/NOTES.md) | `vs-term`, the wasmtime CLI host (Python 3 stdlib) — working                                                                                                                                                                                                |
| [`hosts/node/`](hosts/node/NOTES.md)         | `vs-term-node.mjs`, the Node host — working (JavaScript: a recorded exception, decision 3)                                                                                                                                                                  |
| [`hosts/browser/`](hosts/browser/NOTES.md)   | the browser host: xterm.js + a worker, `serve.py` — working (JavaScript: a recorded exception)                                                                                                                                                              |
| [`../veil/`](../veil/README.md)              | `vs edit` — Veil, the code editor, as a program on this layer (both hosts; decision 7: the browser host's file edge); `--dom` serves Veil's page in the browser host's `vs.dom` page instead, which runs out of memory within a few keystrokes (decision 9) |
| [`demo/repl.vs`](demo/repl.vs)               | read a line with full editing → respond (echo) → print · [`demo/TRANSCRIPT.md`](demo/TRANSCRIPT.md)                                                                                                                                                         |
| `test/lineedit_test.vs`                      | the editor core: `VS_TEST_DIR=vs/term/test vs/bin/vs test -v`                                                                                                                                                                                               |
| `test/pty_test.py`                           | end to end on real ptys: `python3 vs/term/test/pty_test.py -v` (`HOST=<cmd>` for another host)                                                                                                                                                              |
| `test/browser_test.cjs`                      | the browser host in headless Chromium: `node vs/term/test/browser_test.cjs`                                                                                                                                                                                 |

A program uses it like this:

```clojure
(ns my-repl (:require [vs.term.io :as io] [vs.term.lineedit :as le]))

(when (= :raw (io/mode))
  (let [[rows cols] (io/size)
        host {:read (fn [] (io/read-chunk)) :write io/write!}]
    (loop [ed (le/make-editor {:prompt "my> " :rows rows :cols cols
                               :complete (fn [prefix] (my-completions prefix))})]
      (let [[ed kind line] (le/read-line! ed host)]     ; kind: :line (line is its text), :interrupt or :eof
        (when (not= kind :eof)
          (when (= kind :line) (io/write! (str (my-eval line) "\n")))
          (recur ed))))))
;; never compare the line itself with a keyword: a typed `:eof` is a `:`-led string, which IS a keyword in VS
;; otherwise (io/next-line) reads plain lines and nothing writes an escape sequence
```

# eve-text — `eve.text`

A document of text in eve memory: an immutable B-tree of lines, indexed both
by character offset and by line number. It is CodeMirror 6's `Text`
(`TextLeaf` / `TextNode`) ported function by function, in one `.cljc` for
every EVE host — the JVM, ClojureScript, nbb, babashka, ClojureCLR, basilisp,
jolt — and for ValueScript.

```clojure
(require '[eve.text :as t])

(def d (t/text-from-string "alpha\nbeta\ngamma"))
(t/text-lines d)                                    ;; => 3
(t/text-line d 2)                                   ;; => {:from 6 :to 10 :number 2 :text "beta"}
(t/text-line-at d 12)                               ;; => {:from 11 :to 16 :number 3 :text "gamma"}
(t/text->string (t/text-replace d 6 10 "BETA\nB2")) ;; => "alpha\nBETA\nB2\ngamma"
```

**API.** `text-of` (lines), `text-from-string`, `text-replace` (a string, a
collection of lines or another document; offsets clipped), `text-line` (by
1-based number), `text-line-at` (by offset), `text-slice`, `text->string`,
`text-seq` (lazy lines), `text-length`, `text-lines`; for tests and tools
`text?`, `leaf?`, `node?`, `text-depth`, `text-children`,
`text-shares-child?`. CodeMirror's semantics throughout; `\r\n`, `\r` and `\n`
each end a line, so a CRLF is never split.

**Where a document lives.** Its nodes are allocated in the current eve
domain — the running `swap!`'s, else the process's — so the same document can
sit in a heap atom, a disk-backed (mmap) atom, or a network atom. An edit
copies one path and shares everything else (a keystroke in a 100,000-line
document allocates 13 eve blocks).

| file | what |
|---|---|
| `src/eve/text.cljc` | the algorithms and the API (the namespace docstring states the tree, its determinism, and what a character is on each host) |
| `src/eve/text/store.cljc` | the nodes on the EVE hosts: eve-deftypes over eve arrays |
| `src/eve/text/store.vs` | the same nodes on ValueScript (it reads a `.vs` before a `.cljc`) |
| `test/eve/` | the 30 T-0 gates, path-copy and balance tests, determinism, seeded property tests against a string model; `text_bench.cljc` |
| `doc/REPORT.md` | the lane's report: the spike's bug register, per-host results, measurements, the Veil adoption note |

## Tests

```
bb test:all    # JVM, bb, nbb, ClojureScript, ClojureCLR, jolt, ValueScript, one after another
bb test:lpy    # basilisp: ~11 min (a line written into eve memory costs ~6 ms there)
bb test:jvm    # or any one host: test:jvm test:bb test:nbb test:cljs test:cljr test:jolt test:vs
bb bench:jvm   # bench:bb
```

The JVM and ClojureScript builds read `deps.edn`, where eve is a
`:local/root` (`../../eve`); the other hosts run eve's own runners with this
library on the classpath. ClojureScript uses eve's `shadow-cljs` and native
addon from `../../eve/node_modules`.

## Depending on it

From `deps.edn`: `io.github.johnmn3/eve-text {:local/root "libs/eve-text"}`
(path relative to the depending project). From ValueScript (Veil,
`vs src`): nothing to set — `vs/scripts/vs-wasm-leg` puts `libs/*/src` on the
library path.

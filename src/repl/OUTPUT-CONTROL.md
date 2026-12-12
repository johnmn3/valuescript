# VS REPL — output control

Lane WS-A: no evaluation can hang the client or drown the session with output. Branch
`vs-repl-output-control`, base `main` @ `8f4ab6c4b`; its three loose ends closed by
`vs-repl-output-control-2`, base `main` @ `7774b6643` — the limit **stops** an evaluation (§5.2), the string
printers are capped (§2), and `binding` works per evaluation (§7). Every number below was measured on this box
(wasmtime 45.0.1, 4 cores) on 2026-10-04 with the command named; times are US Eastern.

## 1. The two problems, and why each needs its own bound

- **An infinite value.** `(range)` at the prompt: the REPL printed its result with `pr-str`, and `pr-str` of an
  infinite lazy seq never returns — it realizes the seq forever. Cutting the printed TEXT cannot help: the text is
  never produced. The bound has to live in the printer's walk, so the walk stops realizing the seq.
- **Too much output.** `(dotimes [i 1000000] (println i))`: every line is finite, but together they flood the terminal
  and the nREPL client (`out` messages). The bound here is on the bytes an evaluation writes.

So there are two lines of defense, and both are always on:

|   | bound                                                                     | where it is enforced                          |
| - | ------------------------------------------------------------------------- | --------------------------------------------- |
| 1 | `*print-length*`, `*print-level*` (Clojure's) **and the byte budget**     | inside the walk — `vs.repl.print/render*`     |
| 2 | `*output-limit*` bytes per evaluation — past it the evaluation is stopped | the output sink — `out!` in `vs.repl.session` |

## 2. The settings

| var              | default                              | meaning                                                                                                                        |
| ---------------- | ------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------ |
| `*print-length*` | `nil` (unbounded, Clojure's default) | at most n items of each collection, then `...`                                                                                 |
| `*print-level*`  | `nil` (unbounded, Clojure's default) | collections nested deeper than n print as `#`                                                                                  |
| `*output-limit*` | `65536`                              | bytes one evaluation may print before it is stopped — and the most one printed value, or one string printer's answer, may take |

`nil` is unbounded for all three. Set them like Clojure's, mid-session:

```clojure
user=> (set! *print-length* 3)
3
user=> (range 10)
(0 1 2 ...)
user=> (set! *print-level* 1)
1
user=> [1 [2 [3]]]
[1 #]
user=> (set! *output-limit* nil)   ; no cap
nil
```

A value that is not `nil` or a non-negative integer is refused with a printed error and the setting keeps its
value: `Execution error: *print-length* must be nil or a non-negative integer, not -1`.

### Semantics

`*print-length*` and `*print-level*` are Clojure's (`clojure.core/print-sequential`), for every collection at every
depth: `[1 2 ...]`, `{:a 1, :b 2, ...}`, `#{...}`, `(0 1 2 ...)`; a collection entered with no levels left is `#`
(level 0 prints any collection as `#`; a leaf is not a level); a map's entries are not a level — its keys and values
are (`{:a #}` at level 1). With both `nil` the REPL's text equals `pr-str`'s (`vs/repl/test/print_test.vs`
`unbounded-is-pr-str` checks 31 values).

They govern every printer the session has:

- the value of each form at the prompt / the nREPL `value`;
- `println` `print` `prn` `pr` (and, in nREPL, the `out` they produce);
- `pr-str` `prn-str` `print-str` `println-str` — `*print-length*` / `*print-level*` as Clojure's do, and, **a VS
  extension Clojure does not have**, at most `*output-limit*` bytes, then the marker: `(pr-str (range))` answers
  instead of running forever (MEASURED: `(count (pr-str (range)))` → 65,573, the 64 KB and the 37-byte marker, in a
  pty and over nREPL). Several values share the one budget; cuts land on UTF-8 boundaries. The price is that a string
  past the limit is not the whole printed form — a program that needs it whole sets `*output-limit*` to `nil` (or
  binds it, §7) and gets Clojure's uncapped string back, `(pr-str (range))` included (MEASURED with `nil`: still
  running when an 8 s timeout stopped it). Before this, the string printers had no byte cap at all;
- the data of an error: `(throw (ex-info "big" {:s (range)}))` prints `Execution error: big` and the data cut at the
  budget with the marker — the error path cannot hang either.

## 3. The default cap: 65,536 bytes

**Why 64 KB.** It is far more than a person reads at a prompt — ~800 full lines of 80 columns, many screens of
scrollback — and small enough that the worst case stays quick for the engine and harmless for the client:

| input (terminal engine, `printf … \| wasmtime run … repl.wasm`, one process per row)                         |     wall | bytes written |
| ------------------------------------------------------------------------------------------------------------ | -------: | ------------: |
| `(+ 1 1)` — the boot floor                                                                                   |   247 ms |             2 |
| `(range)` then `(+ 1 1)`                                                                                     |   928 ms |        65,576 |
| `(dotimes [i 100000] (println i))` then `:done` — stopped at 64 KB (the first version, running on: 2,021 ms) |   932 ms |        65,731 |
| `(dotimes [i 1000000000] (println i))` then `:done` — stopped at 64 KB                                       |   971 ms |        65,731 |
| `(dotimes [i 100000] (println i))` with `(set! *output-limit* nil)` — all of it                              | 5,481 ms |       588,904 |

(Re-measured on the loose-ends work's engine, `40fa2a32`, 2026-10-04 ~04:43 AM ET; the bytes include the marker, the
abort's error line and `:done`.)

A smaller default (4 KB, 16 KB) would cut values people legitimately print whole — a 1,000-element vector of small
maps prints 18,891 B (`{:id i :tag :t}`) to 41,781 B (`{:id i :name "user-i" :active true}`), MEASURED. A larger one buys nothing a person can use and costs the client more to render. Anyone who
wants all of it says `(set! *output-limit* nil)`.

**Why one number for all.** `*output-limit*` bounds the evaluation's output stream, each printed value (the form's
result, and each `pr`/`println` argument — under what is left of the stream's budget) and each string printer's
answer. One knob, one marker text, one mental model: "the REPL makes at most N bytes of text from anything". The
result value has its own budget, separate from what the evaluation already printed, so a stopped evaluation's
earlier forms and a chatty one's value still show.

## 4. Bytes, not characters

The limits count **bytes** of UTF-8:

- VS strings are byte strings — `count` is bytes; counting characters would mean decoding every piece.
- What is being protected is a transport: the terminal pipe and nREPL's bencode both measure in bytes (a bencode
  string's length prefix is its byte count).
- A cut never splits a character: it lands on the last UTF-8 boundary at or below the budget
  (`vs.repl.print/utf8-floor`), so the text before the marker is always valid UTF-8 and may be up to 3 bytes short
  of N. `print_test` pins it: `"λλλ"` (6 bytes) under a 4- or 5-byte budget is `"λλ"`.

## 5. Where each bound is enforced

### 5.1 In the walk — `vs.repl.print`

`render*` `[v len lvl limit readably?]` → `[text truncated?]`. A collection is walked element by element (`items!`),
leaves through `pr-str` — through `print-str` in print's mode (`readably?` false), so a string or a char prints bare at
any depth, as Clojure's print and the language's own (UP1 C6) — the text is collected in pieces under the byte budget, and the moment the budget is full
every loop stops (`full?` is checked before each item). An infinite seq is therefore realized only as far as the
budget lets the text grow: `(range)` under 64 KB realizes about 12,775 elements (its text ends inside 12774) and
returns. A value that is not a
collection is one `pr-str` / `print-str`, cut to the budget — no walk.

**Cost.** The REPL prints through here on every `println`, in one long-running instance, so the printer has to stay
cheap: a run's boxed values are not reclaimed (the D1 inliner's own note, `45ba8131`), and the trap below is
consistent with running out of memory — memory itself was not measured here. MEASURED (compiled probes, 100,000 iterations each): building a 4-key keyword map and
reading one key ~95 µs; two atoms with `swap!`/`reset!` ~22 µs; one `pr-str` ~14 µs. So the walk's state is a
vector of atoms, the bounds travel as arguments, and a leaf needs no state at all. The first version kept the state in
a map: `(print "x\n")` 100,000 times then died at ~30,000 lines (rc 134, a wasm `unreachable`), and a compiled
program calling that `render` 100,000 times trapped the same way on the new artifact AND on the REPL work's
(76fa01ad) — the ceiling is the runtime's; the printer stays well under it. Now the uncapped `(print "x\n")` ×
100,000 takes 5,728 ms (the REPL work's sources on the same artifact: 4,928 ms) and `(pr-str "x")` × 100,000 at the
prompt 6,747 ms; neither traps.

### 5.2 At the sink — `out!` in `vs.repl.session`

Everything an evaluation writes passes `out!` — the terminal engine's stdout writer and the nREPL `out` message
sender are both behind it. `out!` keeps the evaluation's count in atoms of its own (bytes used, cut yet, at a line
start), reset at the start of every input — not in the session map: an `assoc` into that map per write cost ~57 µs
against ~4.6 µs for the atoms (MEASURED, compiled probes, 100,000 writes: 5,741 ms and 460 ms):

- while the write fits, it goes through whole;
- the write that crosses the limit is cut (UTF-8-safe), the marker is written **once**, and **the evaluation is
  stopped** — below.

**Stopped, not left running — the call (2026-10-04).** The first version dropped the rest of the output and let the
evaluation run to its end: the prompt did not come back until it did, and `(dotimes [i 1e9] (println i))` burned its
whole loop invisibly — work no one can see, holding the session, after the marker has said nothing more will be shown.
Now `out!` throws `vs.repl.eval/output-limit-abort` right after writing the marker, and the evaluation unwinds:

```
user=> (dotimes [i 1000000000] (println i))
0
⋮
… [output truncated at 65536 bytes]
Execution error: output limit reached: the evaluation was stopped after 65536 bytes of output (raise *output-limit*, or set it to nil, to print more)
user=>
```

- nREPL answers the stopped form with `err` (that message), `ex` / `root-ex` `vs.repl/OutputLimit` and status
  `eval-error`, then the input's later forms, then `done`. `*e` is the abort; `(ex-data *e)` is
  `{:vs.repl/output-limit N}`.
- **A program cannot swallow it.** The evaluator's `try` rethrows the abort from every `catch` (`:default`,
  `Exception`, nested), so a catch-all loop cannot carry on silently; any other exception is caught as before.
- **`finally` blocks run whole.** What they write after the cut is dropped (not aborted again), so cleanup finishes.
- **The budget is the input's.** A later form of the same input that prints is stopped the same way (the marker is
  not repeated); a later form that does not print runs as before. A `require`d file that prints past the limit stops
  the requiring evaluation with the same abort, and the namespace is not marked loaded.
- **A value printed after the form ran** is cut with the marker, not stopped — the evaluation is over. But printing
  a lazy value runs its code: `(iterate (fn [x] (println "realizing" x) (inc x)) 0)` prints while it is realized and
  is stopped there. The value print now runs under the REPL's catch-all; before, a value whose printing threw escaped
  the REPL (`(iterate (fn [x] (throw (ex-info "in a step" {}))) 0)` → `RUN-TRIP form 290`, engine exit 1).
- **Side effects that must complete** — a loop that writes files and logs each one — are cut short at the limit;
  raise `*output-limit*`, set it to `nil`, or bind it for that form (§7). C-c / nREPL `interrupt` still stop an
  evaluation that does not print.

MEASURED: `(dotimes [i 1000000000] (println i))` returns at the limit in 0.7 s in a pty and 0.4 s over nREPL (the
loop used to run on); at a 100-byte limit a counter in the loop reads 37 — the iterations it took to print 100 bytes.

`print`/`println`/`pr`/`prn` write the whole call in one `out!` — one nREPL `out` message per call, as before. With no
collection among the arguments (the common `(println i)`) that is one `print-str` / `pr-str`, exactly the runtime's
own print, held to the budget by `out!`; an argument that is a collection is rendered by the walk with the room the
budget has left, so `(println (range))` stops at the budget, not after it.

The budget is per **evaluation**: one input at the prompt, one nREPL `eval` / `load-file` request. The next one
starts at 0. A `require` evaluated during an input shares that input's budget.

## 6. The marker

```
… [output truncated at N bytes]
```

`…` is U+2026 (bytes E2 80 A6); N is the limit in effect. It appears exactly once per cut:

- **On the output stream** it sits on a line of its own: a newline is written before it unless the cut text ended
  one, and a newline after it. In nREPL it arrives inside an `out` message.

  ```
  user=> (dotimes [i 100000] (println i))
  0
  1
  ⋮
  12773
  12
  … [output truncated at 65536 bytes]
  Execution error: output limit reached: the evaluation was stopped after 65536 bytes of output (raise *output-limit*, or set it to nil, to print more)
  ```

  (MEASURED: the run's last bytes are `12\n… [output truncated at 65536 bytes]\nExecution error: output limit
  reached: …\n`; 65,731 bytes with a following `:done`, 932 ms.)

- **In a value** it follows the cut text directly (a value is one line in the terminal and one `value` string in
  nREPL): `(range)` ends `… 12771 12772 12773 1… [output truncated at 65536 bytes]` — the text cut at byte 65,536,
  inside the number 12774, then the marker.

The marker's own bytes are not counted against the budget.

## 7. The knob mechanism, and per-evaluation `binding`

The three settings are **session state**, kept in the session map next to `*1 *2 *3 *e` (`new-session`:
`:print-length nil :print-level nil :output-limit 65536`):

- reading `*print-length*` reads its innermost `binding`, else the session's value (`vs.repl.eval/knob`);
- `(set! *print-length* 50)` is compiled by the evaluator's `set!` arm (`c-set!` → `set-knob!`): validated, then
  written into the innermost binding of it if one stands (Clojure's `set!` of a bound var), else into the session;
- the human REPL has one session; nREPL keeps one per session id, so two editor sessions have their own settings,
  and `clone` copies the parent's three settings into the new session (as nREPL's clone copies the parent's
  bindings). The journal records a clone's parent (`kind` `from:<id>`), so a rebuilt engine (C-c, a trap) restores
  every session's settings by replaying the `set!`s and the clones.

Every printer path reads its bounds through one function, `vs.repl.session/print-opts` →
`[*print-length* *print-level* *output-limit*]`, which asks `knob` for each — the seam the first work left for
bindings, now filled.

### `binding` (WS-E's print-settings slice)

`(binding [*v* x] body)` expands (macros.vs) to `(try (do (push-thread-bindings (hash-map "*v*" x)) body) (finally
(pop-thread-bindings)))`; the REPL supplies both functions (`vs.repl.eval/push-bindings!` / `pop-bindings!`) over a
stack of frames that belongs to the evaluation running now:

- **a print setting** is bound in its frame only — the session map is never written, so after the form the session's
  settings are exactly as they were. Inside the form everything printed follows the binding:
  `(binding [*print-length* 2] (println (range)))` prints `(0 1 ...)`; `(binding [*output-limit* 10] …)` stops that
  form at 10 bytes. Nested bindings: the innermost wins. An invalid value is refused like `set!`'s.
- **a var the session defines** (`def`, `defn`) is set while its frame stands and restored when it is popped; a
  `defn`'d var's cell is set aside meanwhile, so its calls see the bound fn (`with-redefs`-like).
- **per evaluation.** Every input unwinds any frame left open, at its start and its end (a hand-written
  `push-thread-bindings` without its pop), so a binding cannot outlive its evaluation — not into its session, not into
  another nREPL session. A body that throws still pops (the evaluator runs `finally` itself, §10).
- **The returned value — the call (2026-10-04), Clojure's semantics.** The form's value is printed after the
  binding has ended, under the session's settings: `(binding [*print-length* 2] (range 5))` shows `(0 1 2 3 4)`, and
  `(binding [*print-length* 2] (range))` shows the 64 KB-capped seq with the marker (Clojure itself never returns
  there; CIDER / nREPL behave alike). The idioms: print inside the form (`(binding […] (prn …))`), or `set!` the
  setting for the session.

**What `binding` does not cover in the REPL** (MEASURED 2026-10-04): `get-thread-bindings` and `with-bindings` do
not resolve (`Unable to resolve symbol`); `bound-fn` does not convey the REPL's frames — `((binding [*z* 2] (bound-fn
[] *z*)))` answers 1, Clojure 2; a runtime-internal var (`*out*`) is refused (`Unable to resolve var: *out*`); and
`^:dynamic` is not checked — binding a plain var is allowed, where Clojure refuses it.

## 8. Tests

| suite                               | what it pins                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        |
| ----------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `vs/repl/test/print_test.vs`        | the walk alone: unbounded = `pr-str` (31 values); length on nested collections; level on depth; `nil` = unbounded; infinite `range`/`repeat`/`cycle`/`iterate` end under every bound; the byte budget and UTF-8 cuts; print mode                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    |
| `vs/repl/test/output_test.vs`       | through the session and the nREPL ops: the settings, their defaults and validation; length/level at the prompt; settings are per session; `(range)` returns with the marker and the session goes on; the budget (marker once, next evaluation prints again, cut at a line end); **the limit stops the evaluation** (a counter shows where; a float bound; catches that cannot swallow it; finally runs whole; later forms; `*e`; a lazy value that prints; a value whose printing throws; `doc`; `nil`); **the string printers' cap** (exact marker, several values, UTF-8 cuts, `*print-length*` first, `nil` uncapped); **`binding`** (rendering inside the form, the returned value, settings unchanged after, nesting, `set!` inside, `*output-limit*` bound, a throwing body, refusals, session vars and defn'd fns, an unpopped push); error data; nREPL `out` cut once and the eval stopped; nREPL settings per session and copied by clone; nREPL bindings that do not leak |
| `vs/repl/test/session_test.vs`      | (among the evaluator's cases) `finally-runs-on-every-way-out`: a throw with no handler, a caught throw, a handler's own throw, a normal return, nested — each finally once, in order                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                |
| `vs/repl/test/nrepl_client_test.py` | over a real TCP client: `(range)` answers promptly with the marker, the session stays usable; a billion-iteration printing loop is stopped at the limit (`err`, `ex vs.repl/OutputLimit`, `eval-error`, `done`, 0.4 s); `(count (pr-str (range)))` → 65571 (chars since UP1 A1; 65573 bytes); a binding holds for its eval and leaks into neither its session nor another; after a trap's rebuild a session and its clone keep their settings                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       |
| `vs/repl/test/pty_repl_test.py`     | in a pty: `(range)` prints the marker and the prompt returns live; `*print-length*` set mid-session; a billion-iteration loop: the marker once, the error, a live prompt (0.7 s); a `require` that prints past the limit is stopped; `(count (pr-str (range)))` → 65571 (chars since UP1 A1; 65573 bytes); `binding` holds for its form; C-c's rebuild keeps the setting                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            |
| `vs/test/vs/try_finally_test.vs`    | compiled programs (the repo suite): a try's finally on every way out, and a `binding` whose body throws pops — pins the core.vs fix (§10), red on the committed artifact until a bake carries it                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    |

## 9. What this work changed outside `vs/repl`

**The REPL could not start on `8f4ab6c4b`.** Its engine links `vs.core/rt-try-any` / `rt-trip?`, which main's artifact
(gen `945fae70`, source `e9aa768ce`) does not carry: `session_test` and `nrepl_ops_test` WALLED (`run: form 172/210
vs.core/rt-try-any`). The arms existed only in the hand WAT; `bake-cut` assembles from the DSL port, which did not
have them (gate 8 read DIFFERS). Fixed at the producer — the DSL port, `32c398e8` — and baked (landing `d8f85d63`).

**Main's suite was red on main's own artifact.** The fixes merged into main after its last bake (sim-fixes
D1/D2a/D2b/D2c/D7, dfound F1–F14) were never baked; their tests ran against an artifact without them. MEASURED on
`8f4ab6c4b` (`VS_TEST_TIMEOUT=20 vs/bin/vs test -v`, 268 s): `files=108 pass=92 fail=5 walled=11`. The first bake
here was the first of main's sources since `e9aa768ce`: `files=108 pass=106 fail=2` — the two reds were defects in
those fixes, each fixed at its producer below and carried by one more bake.

## 10. Defects found and fixed here

- **The D1 inliner bound a rest param to a bare arg** (`9e0c5ecb`). `(defn- f [a & xs] xs)` called as `(f a "x")`
  inside a defn answered `"x"`, not `("x")`; two rest args were right. premark's `$va_mark` relinks a single-arity
  variadic defn as a fixed fn of `[a xs]` and clears its variadic flag; its calls are packed by `$va_call` later, in
  `$sv_walk` — but `$clobox` runs the inliner first, which saw a fixed 2-param template and a 2-arg call. The nREPL
  server's `(done send conn msg "no-info")` statuses went out as characters. Fix: the inliner refuses a name
  `$va_mark` relinked (program-runtime.wat + its DSL port, gate 8 IDENTICAL); pinned in `vs/test/vs/inline_test.vs`
  `rest-params-are-packed`.
- **A 7/8-operand `str` with a 0x01-led piece lost bytes** (`8d158a2e`). D2b sends a 3..8-operand `str` as one call
  when the uni frame carries u.d7/u.d8 and folds otherwise; the frame's u.d7/u.d8 are granted by `body-has-call78`,
  which still excluded `str`, so 7/8 operands always folded and the fold re-rendered `"\x01…"` pieces as symbols
  (`(str 1 (byte 1) 2 (byte 1) 3 (byte 1) 4)` → `[49 50 51 52]`). Fix: the scan counts `str`; pinned by
  `str_bytes_test` `every-operand-count`.
- **The REPL printer exhausted the run's memory** — this work's own, found before it shipped (§5.1).
- **`println` wrote two `out` messages** (value, then newline) — this work's own; now one write per call (§5.2).

Found by the loose-ends work:

- **A `try` left by an exception skipped its `finally`** — compiled programs, and the REPL through them. MEASURED on
  `a3bf1a9e`: `(try (throw (ex-info "x" {})) (finally (reset! g 1)))` left `g` 0; a handler that throws, a try inside
  a defn, the same; and a compiled `binding` whose body threw kept its value (`*depth*` read 5 after the throw, root
  0), since `binding`'s pop is a `finally`. core.vs `prog--try-runtime` said so itself ("leaving by an exception …
  skips it"). Fixed at the producer (`758adf61`): the handler runs under the same `rt-try0` boundary as the body, the
  finally thunk runs, then a pending exception is thrown again. Pinned by `vs/test/vs/try_finally_test.vs`, which
  FAILS on the committed artifact by construction (`[:b :d]` where `[:a :b :c :d :fn]` is right; `*depth*` 5) and
  passes on a verification bake of `758adf61` (fixed point `91ed682f`, not committed — the combined bake owns
  artifacts; §11). The REPL does not wait for it: its evaluator runs a try's `finally` itself on every way out
  (`64eda892`), pinned by `session_test` `finally-runs-on-every-way-out`.
- **A value whose printing threw ended the engine.** The value print ran outside the REPL's catch-all:
  `(iterate (fn [x] (throw (ex-info "in a step" {}))) 0)` → `RUN-TRIP form 290`, exit 1. It runs under `rt-try-any`
  now (`64eda892`); so does `doc`'s output.

Found, not fixed here (new loose ends — runtime work outside the REPL):

- **CLOSED** by the defect sweep (below, _Defect sweep (2026-10-04) — repl_): **`map` / `filter` over an infinite seq
  are eager** and trap: `(map inc (range))`, `(first (map inc (range)))`,
  `(first (filter odd? (range)))`, `(first (map inc (iterate inc 0)))` each run ~7 s and end in a wasm `unreachable`
  (MEASURED on the REPL work's final engine and on this one; `(take 3 (iterate inc 0))` is lazy and fine). The
  program runtime's own note says `range` / `map` / `filter` … answer a SEQ builder handle (program-runtime.wat, the
  "SEQUENCES stay in f1's builder" block); which step realizes the infinite source was not traced here. In the REPL
  the trap rebuilds the session; the output limit cannot help, since nothing is printed.
- **CLOSED** by the defect sweep (below): **`lazy-seq` does not resolve in the REPL** (`Unable to resolve symbol: lazy-seq*`): the macro's expansion names a
  function the REPL's vocabulary does not carry.
- **`get-thread-bindings`, `with-bindings`, `bound-fn`** in the REPL (§7).

## 11. Measured at the done bar

### 11.1 The loose-ends work (2026-10-04 ~04:30–04:45 AM ET, this box)

On the branch's committed artifact (`a3bf1a9e`'s, unchanged — this work commits no artifact):

| check                                              | result                                                                                                                                                                 |
| -------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| editor unit `lineedit_test`                        | 98/98                                                                                                                                                                  |
| `bencode_test` / `nrepl_ops_test` / `session_test` | 397 / 52 / 127 (+6: finally), 0 failed                                                                                                                                 |
| `print_test` / `output_test`                       | 133 / 115 (+65: the abort, the string cap, `binding`), 0 failed                                                                                                        |
| `pty_repl_test.py`                                 | 28/28 (25 + 3: a require stopped, `pr-str` capped, `binding`; the cap test rewritten to a billion-iteration loop that is stopped)                                      |
| `nrepl_client_test.py`                             | 17/17 (15 + 2: `pr-str` capped, `binding` does not leak; the cap test rewritten to the abort)                                                                          |
| `vs/term/test/pty_test.py`                         | 25/25                                                                                                                                                                  |
| repo suite `VS_TEST_TIMEOUT=20 vs/bin/vs test -v`  | `files=109 pass=108 fail=1 walled=0`, 284 s — the one red is the new `try_finally_test` (6/8), which pins the core.vs fix below and turns green when a bake carries it |
| `vs/scripts/gate-battery`                          | 10/10 PASS (`js-census --check` among them), `RESULT: GREEN`; `ARTIFACT-FRESHNESS … corpus-drift files=1 -> STALE` — core.vs's fix is source until the combined bake   |
| ratchet                                            | 0 JavaScript files, 0 `__vs_*` bridges under `src/vs` — unchanged                                                                                                      |

On a verification bake of `758adf61` (the core.vs fix; `CHAIN_SOURCE_COMMIT=758adf61` chain `all`, 8m54s, FIXED POINT
builder 2,356,863 B sha `91ed682f`, core 805,568 B sha `cbc41c03` — +288 B / +303 B; NOT committed), its eight files
copied into a scratch worktree at `40fa2a32`: repo suite `files=109 pass=109 fail=0 walled=0` (304 s; `try_finally_test`
8/8, `inline_test` 44, `str_bytes_test` 49), REPL `.vs` 397 / 52 / 115 / 133 / 127, PTY-REPL 28/28, NREPL-CLIENT 17/17.

### 11.2 The first version (artifact `a3bf1a9e`: builder `d0b37d60`, core `b357f2c9`)

| check                                                            | result                                                                         |
| ---------------------------------------------------------------- | ------------------------------------------------------------------------------ |
| editor unit `lineedit_test`                                      | 98/98                                                                          |
| `bencode_test` / `nrepl_ops_test` / `session_test`               | 397 / 52 / 121, 0 failed                                                       |
| `print_test` / `output_test` (new)                               | 133 / 50, 0 failed                                                             |
| `pty_repl_test.py`                                               | 25/25 (21 + 4 new)                                                             |
| `nrepl_client_test.py`                                           | 15/15 (12 + 3 new)                                                             |
| `vs/term/test/pty_test.py`                                       | 25/25                                                                          |
| repo suite `VS_TEST_TIMEOUT=20 vs/bin/vs test -v`                | `files=108 pass=108 fail=0 walled=0`, 284 s (main's own artifact: 92 / 5 / 11) |
| `vs/scripts/gate-battery`                                        | 10/10 PASS, `ARTIFACT-FRESHNESS … -> FRESH`, `RESULT: GREEN`                   |
| re-prove (`vs/toolchain/chain` from `8d158a2e`, fresh directory) | `REPRODUCED`: all eight files byte-identical                                   |
| ratchet                                                          | 0 JavaScript files, 0 `__vs_*` bridges under `src/vs` — unchanged              |
| sizes                                                            | builder 2,356,575 B, core 805,265 B — vs/docs/build.md §Sizes                  |

## Defect sweep (2026-10-04) — repl

Branch, base `main` @ `f6ff748f` (the combined bake: builder `4737f9f7`, core `771896a4`).
Closes the two laziness loose ends of §10. Every line below was run on this box on 2026-10-04 (verified here) unless it
says otherwise.

### Repro, before

| form                                                              | where                                      | result on the committed artifact                                        |
| ----------------------------------------------------------------- | ------------------------------------------ | ----------------------------------------------------------------------- |
| `(first (map inc (range)))`                                       | compiled program (`vs compile` + wasmtime) | rc 134, wasm `unreachable` after 11.6 s (between 11:00 and 11:14 AM ET) |
| `(first (map inc (iterate inc 0)))`                               | compiled program                           | rc 134 after 12.3 s                                                     |
| `(first (map inc (range)))`                                       | REPL on a pipe (`vs-repl`)                 | the engine died (wasm trap) after 6.3 s                                 |
| `(lazy-seq (cons 1 nil))`, any `lazy-seq`                         | REPL                                       | `Execution error: Unable to resolve symbol: lazy-seq* in this context`  |
| `(first (range))`, `(take 3 (range))`, `(take 3 (iterate inc 0))` | compiled program                           | `0`, `(0 1 2)`, `(0 1 2)` — the generators are lazy                     |
| `(take 5 (nats 0))` with `nats` a `lazy-seq` recursion            | compiled program                           | `(0 1 2 3 4)` — `lazy-seq` works compiled                               |

### Root cause

**The eagerness is core's, not the REPL's.** The compiled program traps exactly as the REPL does, so it is neither the
REPL's evaluator nor its printer (the printer's walk is bounded, §5.1; nothing reached it). `(range)` with no argument
is lazy (core.vs `prog--range--0`, a delayed carrier). The producer is core.vs's HOF family: `prog--map` /
`prog--filter` / `prog--remove` (core.vs:5793–5797 at the base) all go through `prog-h-hof-each` (core.vs:5776), whose
first step is `(rt-lix (rt-items c))` (core.vs:5777); map/3 (`prog--map--3`, core.vs:6088) the same. `rt-items` is
program-runtime.wat `$pitems` (:12974), whose delayed-carrier arm (:12978, "realized whole — the eager rows (count
reduce into map filter …)") calls `$lzall`, which realizes the carrier to its end — for `(range)`, until the slab is
exhausted and the runtime traps. core.vs's own note on the generators listed `map` `filter` among the eager readers.
The REPL reaches the same row: its vocabulary's `map` wrapper makes a direct `(map f c)` call.

**`lazy-seq` at the prompt**: the macro expands to `(lazy-seq* (fn* [] body))`; `src/repl/gen_vocab.vs` EXCLUDES
`lazy-seq*` (an internal name), so the evaluator's `resolve-var` (eval.vs:173) had nothing to call.

### The change

- **core.vs (language corpus), `c287cebd`.** When the source is a delayed seq (`rt-lazy?`: a `lazy-seq` carrier or a
  cell — `(range)` `iterate` `repeat` `cycle` `interleave` `lazy-seq`), `map` / `filter` / `remove` answer a delayed
  seq: `prog-h-hof-lzmap` / `prog-h-hof-lzfilter` build one carrier per step, each forcing ONE step of the source;
  `(f x)` runs when its element is realized, once; filter's skipped run is a loop inside one step. map/3 with a delayed
  coll on either side is lazy the same way (`prog-h-hof-lzmap2`; the other side read through a SEQ view made once,
  `prog-h-hof-lzsrc`), so `(map vector (range) xs)` ends with `xs`. A source that realizes a non-lazy value answers
  the eager row's SEQ over it. **A finite collection takes the eager builder exactly as before** (Clojure's chunked
  map realizes 32 at a time; this one realizes a finite coll whole — unchanged); the old map/3 body is
  `prog-h-hof-map2`, and `mapv/3` reads map/3 through `rt-items` (a SEQ view passes through unchanged).
- **`vs/src/vs/repl/session.vs` (REPL), `458fcdc7`.** `-overrides` supplies `"lazy-seq*"` — the runtime's carrier over
  the interpreted thunk — next to `binding`'s expansion targets. No corpus change; it works on the committed artifact.

### After — verified here

| check                                                                                       | result                                                                                                                                                                                                                                                                                    |
| ------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| fast path before the bake: `vs/scripts/corpus-emit core.vs` (11:16 AM ET)                   | `WHOLE forms=901/901`, 8 s                                                                                                                                                                                                                                                                |
| fast path: the new bodies as a user program over `vs.core/rt-*` (scratch, not committed)    | the compiled test's 45 assertions 45/45; the REPL test's 30 assertions 30/30 with the bodies laid over the REPL's vocabulary                                                                                                                                                              |
| the new tests on the committed artifact (11:18 AM ET)                                       | `lazy_map_filter_test` and `lazy_test` WALLED (run trap) — red by construction until a bake                                                                                                                                                                                               |
| ONE local chain from `c287cebd` (`cut gen1 gen2 gen3 land`, 11:42:39–11:51:49 AM ET, 9:10)  | cut 2:17 · gen1 2:17 · gen2 2:10 · gen3 1:47 · land 0:39; **FIXED POINT gen3 == gen2** (2,372,255 B, sha `187b7579`); core 813,227 B (sha `5d46b712`) — builder +4,348 B, core +4,223 B over the committed `4737f9f7` / `771896a4`. Not committed (the coordinator's bake owns artifacts) |
| `vs/test/vs` against the landed builder (11:51 AM ET)                                       | `lazy_map_filter_test` 45/45 (new), `lazy_seq_test` 22, `collseq_test` 66                                                                                                                                                                                                                 |
| REPL `.vs` suite against the landed builder (`VS_TEST_DIR=vs/repl/test`, 11:52–11:53 AM ET) | `files=6 pass=6 fail=0 walled=0`: bencode 397 · **lazy 30 (new)** · nrepl_ops 52 · output **121** (+6) · print 133 · session **141** (+14)                                                                                                                                                |
| core seq tests against the landed builder (11:53 AM ET)                                     | 15/15 files pass: seq_rows 17 · hof_values 39 · last_core 7 · nnext_core 12 · string_seq 44 · minimal_core 7 · try_finally 8 · injest 37 / injest_path 55 / injest_edge_cases 35 · set_map_distinct 47 · bug_repro 3 / bug_repro2 2 · runtime_features 46 · thread_smoke 14               |
| compiled, landed builder                                                                    | `(first (map inc (range)))` → `1` in 0.23 s; `(take 3 (filter even? (range)))` → `(0 2 4)`; `(take 5 (map inc (range)))` → `(1 2 3 4 5)`; `(map vector (range) [:a :b])` → `([0 :a] [1 :b])`                                                                                              |
| REPL on a pipe, engine compiled with the landed builder (11:54 AM ET)                       | `(first (map inc (range)))` → `1` in ~0.30 s (boot floor `(+ 1 1)` 0.28 s); with `*print-length*` 5: `(map inc (range))` → `(1 2 3 4 5 ...)`, `(filter odd? (iterate inc 0))` → `(1 3 5 7 9 ...)`; `(lazy-seq (cons 1 nil))` → `(1)`                                                      |

Tests added: `vs/test/vs/lazy_map_filter_test.vs` (compiled: the defect's forms, every generator, `remove`, map/3,
laziness by call counts, finite results unchanged), `vs/repl/test/lazy_test.vs` (at the prompt, with interpreted fns,
printing under `*print-length*` and the 64 KB budget), and `lazy-seq` cases in `session_test` / `output_test` (green on
the committed artifact).

### Left open, with the reason

- **`zipmap` over a delayed seq answers `{}`** (verified here, committed artifact): `(zipmap [:a :b] (range))`,
  `(zipmap [:a :b] (lazy-seq [1 2]))`. Its body is program-runtime.wat `$zipmap` (:12272), which reads both sides by
  count and index (`$fc` / `$fnthr`) — kernel WAT + its DSL port, outside this unit. Because `map` over a delayed seq
  now answers a delayed seq, `(zipmap (map f (lazy-seq [...])) vs)` answers `{}` where the eager SEQ view zipped;
  `(into {} (map vector ks vs))` is right either way.
- **Not made lazy**: `keep`, `map-indexed`, `mapcat`, `take-nth`, map over 3+ colls — the same `rt-items` realization;
  not the defect named here.
- **The REPL's cached engine is keyed by `repl.vs` alone** (`vs/term/hosts/wasmtime/vs-term` `compile_vs`): an edit
  to a library it requires (`vs/src/vs/repl/*.vs`) or a new landing does not rebuild `~/.cache/vs-term/repl-*.wasm`,
  so a running install keeps the eager `map` until `repl.vs` changes or the cache is cleared. The receipts above
  compiled the engine explicitly (`vs compile vs/repl/repl.vs`, `vs-repl --engine`).

### Follow-up (defect sweep 2) — the three items left open above

The replacement coordinator's run, on a fresh box, of the work's follow-up commits after the rebase onto main
`731fe8067` (1:29 PM ET, clean): `5fc4a10e` (was `458fcdc7`), `a2408d48` (`c287cebd`), `3d9bafca` (`9380b947`),
`bbc4ddfe` (`4670b4ad`), `fe97d277` (`03962781`), `f7ff41ad` (`b0c86727`). **[verified here]** = run by the coordinator.

| left open above                                   | the follow-up                                                                                                                                                                                                                                                                                                |
| ------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `zipmap` over a delayed seq answers `{}`          | **fixed** (`fe97d277`, program-runtime.wat `$zipmap` → `$zipmap_lz` / `$zip_side` + its DSL port): a delayed seq on either side is walked in lock-step, one step a pair; a kernel list, a string, a set or a map side is read as its items                                                                   |
| `keep` `map-indexed` `mapcat` `take-nth` not lazy | **fixed** (`f7ff41ad`, core.vs `prog-h-hof-lzkeep` / `-lzcat` / `-lztakenth` / `-lzmapi`); and the key-path readers (`get-in` `assoc-in` `update-in` `select-keys`) read a delayed path as its items — they broke once `map` over a delayed seq answered a delayed seq (`a2408d48`) and never shipped broken |
| map over 3+ colls                                 | no row at all (`(map + [1 2] [3 4] [5 6])` trips `vs.core/host-lazy-seq`): a missing arity, not eagerness — the F24 follow-up's unit (direct calls)                                                                                                                                                          |
| the REPL's engine cache keyed by `repl.vs` alone  | **fixed** (`bbc4ddfe`, vs-term `compile_vs`): the key hashes every source the engine is compiled from and the builder and core                                                                                                                                                                               |

**Before [verified here, committed builder `4737f9f7`, 2:10 PM ET]**, one program per form: `(zipmap [:a :b] (lazy-seq
[1 2]))` → `{}`; `(zipmap (list :a :b) [1 2])` → trap, rc 134; `(zipmap [:a :b] "xy")` → `{}`. (The lazy key-path forms
answer right there — `map` still answered the eager SEQ view.)

**One chain** at `f7ff41ad` (`vs/toolchain/chain <work> cut gen1 gen2 gen3 land`, alone under the box's lock) [verified
here]: lock 1:59:05 PM ET · cut 2:01:17 · gen1 2:03:34 · gen2 2:05:45 · gen3 2:07:32 — **`FIXED POINT: gen3 == gen2
(2427486 B, sha 3fb737caae71d979) — .wasm, .symtab, .names`** — land 2:08:12 PM ET (9 min 7 s): manifest
`fixedPoint=True kept=88 orphans=0 dropped=585 members=2911`, `the core's walk E 1357 40596 0 0 (no coarse fallback)`,
core 853,155 B sha `744af6f087329acc` (+11,242 B and 28 functions against the same base's F26 landing, 841,913 B: the
lazy HOF helpers and `$zipmap_lz`). Not committed.

**Against the landed builder** (`VALUESCRIPT_PATH=<land>/valuescript.wasm`) [verified here]:

| check                                                     | result                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              | ET         |
| --------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------- |
| `vs test -v` over 21 seq / HOF / collection files         | `VS-TEST: files=21 pass=21 fail=0 walled=0` — `lazy_map_filter_test` **81/0** (the follow-up's `the-other-hofs-over-infinite-seqs`, `zipmap-and-key-paths-take-lazy-seqs` included), `collseq` 66, `set_map_distinct` 47, `apply_core_variadic` 110, `core_fn_arity` 58 …                                                                                                                                                                                                                           | 2:16:59 PM |
| the REPL suite (`VS_TEST_DIR=vs/repl/test`)               | `files=6 pass=6 fail=0 walled=0`: bencode 397 · **lazy 37** · nrepl_ops 52 · output 121 · print 133 · session 141                                                                                                                                                                                                                                                                                                                                                                                   | 2:17:31 PM |
| `python3 vs/term/test/compile_cache_test.py`              | `COMPILE-CACHE-TEST: tests=7 pass=7 fail=0`                                                                                                                                                                                                                                                                                                                                                                                                                                                         | 2:18:38 PM |
| the compiled probe (one program)                          | `(first (map inc (range)))` → `1` · `(take 3 (filter even? (range)))` → `(0 2 4)` · `(zipmap [:a :b] (range))` → `{:a 0, :b 1}` · `(zipmap [:a :b] (lazy-seq [1 2]))` → `{:a 1, :b 2}` · `(zipmap (list :a :b) [1 2])` → `{:a 1, :b 2}` · keep `(10 30 50)` · mapcat `(0 0 1 1 2)` · take-nth `(0 2 4)` · map-indexed `([0 10] [1 11] [2 12])` · the four lazy key paths `:v` / `{1 {2 {3 :deep}}}` / `{1 {2 {3 6}}}` / `{2 :b, 1 :a}` · finite colls unchanged; rc 0, 0.23 s for the whole program | 2:18:43 PM |
| the REPL on a pipe, engine compiled by the landed builder | `(first (map inc (range)))` → `1` · `(lazy-seq (cons 1 nil))` → `(1)` · `(zipmap [:a :b] (range))` → `{:a 0, :b 1}` · keep / mapcat / take-nth / map-indexed over infinite seqs and a lazy `get-in` path, each Clojure's answer                                                                                                                                                                                                                                                                     | 2:18:44 PM |

**Left open.** `(map f c1 c2 c3 …)` over three or more colls has no row (a missing arity, not eagerness) — carried
by the F24 follow-up (direct calls). `(zipmap [:a :b] "xy")` now reads the string as its items (`{:a "x", :b "y"}`
— a string's items here are one-character strings, as `(seq "xy")` answers them: `("x" "y")` [verified here, 2:19 PM ET]).

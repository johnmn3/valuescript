# VS REPL — decisions

Lane: the eval loop with session state + an nREPL server for editor jack-in. Branch, base `main` @
`40dd4ddbd` (the terminal-layer merge). A ruling settles every decision below; this file records each ruling, the
reasoning behind it, and the measurements that shape the engineering. Every measurement was run on this box on
2026-10-03 (wasmtime 45.0.1, 4 cores) with the command named; times are US Eastern.

## 1. Measurements

### 1.1 Cold boot (`vs/repl/bench/boot.py`: `time.perf_counter` around `wasmtime run`, median of 5)

wasmtime's compiled-module cache is on by default (`~/.cache/wasmtime/modules`), so a module boots fast from its
second run on; the first run of new bytes pays Cranelift (`-C cache=n` measures it).

| module                                                                     |    cached | uncached |
| -------------------------------------------------------------------------- | --------: | -------: |
| a hello program linked over the core (152 KB)                              | **18 ms** |   106 ms |
| a program linked over the builder that reads and analyzes 4 forms (499 KB) | **28 ms** |   248 ms |
| the builder itself, `count` verb (2.15 MB)                                 |    365 ms | 3,011 ms |

### 1.2 The prelude growth curve — option (a), replay the whole session per input

One input under (a) = `vs compile` of the whole session so far + `wasmtime run` of the result
(`python3 vs/repl/bench/grow.py`; the session is `defn` + `def` pairs):

| forms |  source | compile + link | run (new bytes: uncached) |    per input |
| ----: | ------: | -------------: | ------------------------: | -----------: |
|     3 |    57 B |         586 ms |                    105 ms |   **690 ms** |
|    25 |   486 B |         615 ms |                    124 ms |       739 ms |
|   101 | 2,121 B |         732 ms |                    152 ms |       884 ms |
|   201 | 4,271 B |         916 ms |                    137 ms |     1,052 ms |
|   401 | 9,071 B |       1,450 ms |                    211 ms | **1,661 ms** |

A floor of ~0.7 s per Enter, ~2 ms more per form, and every earlier side effect re-run on every input. (a) is too slow
and wrong; this is the number behind ruling 1.

### 1.3 What can evaluate code INSIDE one running instance (each probe its own process)

| evaluator                                                                                                                                                                               | where                                                             | measured coverage                                                                                                                                                                                |
| --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| the builder's boot interpreter (`vs run` / `vs eval` / `vs -e`)                                                                                                                         | `interpreter.wat` — a bootstrap walker over reader forms          | `(println 1)`, `def`, `defn`, `try`/`ex-info`. **Traps**: `str`, `pr-str`, `map`, `reduce`, `range`, atoms, `let` destructuring, multi-arity `defn`, `loop`, `ns`, macros, `read-string`, `eval` |
| the kernel's `eval_source` (`kernel/wasm/repl.vs` → `compile.vs` → `eval.vs`) — **deleted 2026-10-31** (model-migration P0, lane claude/mm-p0-interp-retire; `vs/.vs-retired-surfaces`) | was `kernel.wasm` only — absent from the shipped artifact's names | `+`, `def` + its use, `defn` + call, `let`, `fn` literals. **Rejected at compile (rc −2)**: `str`, `map`, `reduce`, `count`, `atom`/`swap!`, keyword lookup, `loop`                              |
| compile → link → run                                                                                                                                                                    | a new process per program                                         | the language (the suite's 91 files) — except user `defmacro`, which trips (`RUN-TRIP form 0 defmacro`)                                                                                           |

So neither in-instance evaluator that exists today runs the language, and exposing `eval_source` on the shipped
artifact (the brief's expected route) would expose the narrow kernel tier.

### 1.4 What a live program CAN do (programs linked over the builder)

- **The compiler's front end runs in a live program.** `vs.reader/read-string-all` read 3 forms; `vs.analyzer-scope/
  sc-new` + `nsc-new` + `vs.analyzer/vs-analyze` (the compile driver's own stage-2 recipe, `boot.wat`
  `$analyze_threaded`) analyzed `(+ 1 2)` `(def x 5)` `(defn f …)` `(let [[p q] [1 2]] (when p (f q)))` → ops `call`,
  `def`, `def`, `let` — `defn`, destructuring and `when` already expanded by the analyzer.
- **The analyzer's output is 27 ops** (`vs/src/vs/ir.vs` `vs-emit-ir-inner`): var · local · var-ref · if · throw ·
  set! · js-await · do · recur · vector · set · call · map · ns · js-var · new · interop-prop · interop · js* · def ·
  let · letfn · try · loop · quote · literal · fn.
- **Dynamic dispatch through a table of function values works**: `(apply (get table "str") …)`, `map`, `+`, `conj`,
  `merge`, `vector`, `hash-map`, `println`, `str` over 12 args. Gaps, pre-existing: the `assoc` value fails above 3
  arguments ("Wrong number of args (5)"), `(apply max …)` traps.
- **Closures made at run time are called by compiled code**: `(map (mk 10) [1 2 3])` → `(10 20 30)`, `reduce` with a
  run-time closure → `10`.
- **A function cannot be fetched by name at run time**: `lookup-value` is the emitter's pre-pass row, not a program
  call (`RUN-TRIP … user/lookup-value`), and a fn value only dispatches for names the link armed. Names must be
  referenced in the program's source.
- **Program exceptions are catchable; trips are not.** An analyzer error (`(let [x])` → `vs-analyze: unported form
  let`) escapes `catch Exception`, `:default`, `Throwable`, `Object`: `rt-try0` (`program-runtime.wat`, the try
  primitive) catches only `vsx` markers and re-throws every other payload by design.
- **`read-string` traps on malformed input** (`sim-fixes` D2c, **not landed**: that work's FIXES.md lists it "in
  progress"; repros `#=(+ 1 2)`, `#inst "2020-01-01"`, `(1 2`, `"unterminated`).

## 2. the rulings, with the reasoning

### Ruling 1 — session state: (b), a stay-alive engine

**The ruling.** The REPL keeps its session in a live engine; no replay-per-input.

**Why, in numbers.** §1.2: (a) costs 0.7–1.7 s per input and re-runs side effects. §1.1: a live engine pays one boot
(~30 ms) per session.

**What it is, given §1.3–1.4.** The stay-alive engine is a **guest program linked over the builder** that keeps running
and, for each input, runs the **compiler's own front end** (reader → analyzer, in-instance — measured) and evaluates
the analyzer's output with an **evaluator written in `.vs`** over the 27 ops. Everything the analyzer does —
macroexpansion of the built-in macros, destructuring, symbol and namespace resolution, `ns` forms — is the compiler's,
so the REPL's language is the compiler's language. Defs, atoms, `*1 *2 *3 *e`, `*ns*`, loaded namespaces live in that
instance's memory. Calls into the runtime go through a generated table of core function values (§3 E5); functions the
REPL defines are real closures, callable by compiled code.

**The kernel change this needs is not `eval_source`** (that tier cannot run the language, §1.3) but a catch-all: a try
primitive that also catches trips, so an analyzer error or a missing arm is printed and the session continues (ruling
8). Last work's pattern: arm in `program-runtime.wat`, one bake, re-prove (§3 E4).

**For future REPLs (option (c), a smart host).** The guest/host interface (§3 E3) is a framed message protocol on
stdin/stdout plus a session journal; a host that wants to manage state itself — route sessions, replay, snapshot — has
everything it needs on that interface without touching the evaluator.

### Ruling 2 — C-c kills the whole thing

**The ruling.** The host kills the engine; the session rebuilds. nREPL `interrupt` maps to the same.

**Why.** A wasm guest cannot be interrupted from inside while it computes (it reads no input), and a cooperative
check-in would make every evaluation pay for it and still miss a stuck host call; killing the process always works —
Jolt's documented approach ("abandon the stuck worker, hand the session a fresh evaluator").

**How.** The engine keeps a **journal** of the inputs that completed (in order, with their namespace). A rebuild is a
fresh engine (~30 ms, §1.1) that replays the journal with its output suppressed, then reports `session rebuilt (n
inputs, t ms)`. The same path recovers from a **crash** — a wasm trap (`unreachable`), which nothing inside wasm can
catch — so a trap also costs a rebuild, never the session. What is honest about it: an interrupted or failed input is
not journaled (its partial effects are lost); a replay re-runs the side effects of journaled inputs (file writes,
sleeps); the rebuild time grows with the journal and is measured in Phase 1.

### Ruling 3 — the interactive program: decided by the terminal work

The human REPL is a proper terminal client: `vs.term.lineedit` in the guest, `vs-term` (raw mode + byte pump) on the
host — built and merged (`vs/term/`). The REPL reuses it.

### Ruling 4 — v1 scope: core + extras

`*1 *2 *3 *e`, `*ns*`, read-error resilience, **and** tab completion (the line editor's `:complete` seam fed by a guest
vocabulary), doc/arglists lookup, pretty stack traces. Doc metadata for the REPL's own defs comes from the analyzer's
def node (what `__vs-defMeta` receives); for the runtime's functions the builder carries no docstrings, so the
vocabulary table is generated from the sources with each function's doc and arglists (§3 E5) — that is how the
metadata is exposed.

### Ruling 5 — piped stdin: decided by the terminal work

A pipe or a file on stdin → plain line reads, the editor disengaged, no escape bytes; inputs grouped into complete forms
by the same balanced test.

### Ruling 6 — editor integration in scope, with real sessions

Calva jack-in must work against the live engine; cold restart per eval is not acceptable. One engine process holds
the runtime; **nREPL sessions are binding sets inside it** — Clojure's own model: vars are shared, `*ns*`, `*1 *2 *3
*e` are per session. `clone` copies a session's bindings; `close` drops them.

### Ruling 7 — `require` live, in v1

**The ruling.** `(require 'some.lib)` works mid-session, from source and from deps — "a REPL is a compilation engine".

**Placement: the guest.** The compiler's front end is already in the engine (§1.4), so `require` is: locate the
namespace's source on the classpath → read → analyze → evaluate its forms in that namespace, mark it loaded, apply
`:as`/`:refer` to the current namespace. Namespaces the artifact already carries (`vs.core`, `clojure.string`, the
compiler's own) alias without loading. The host's part is access, not logic: it preopens the filesystem and hands the
guest its classpath (the project's source paths, `vs/src`, `deps.edn` `:paths` and `:local/root` deps). Git and npm
coordinates need a fetch, which is network and therefore host-side: v1 loads git deps that are already on disk
(`~/.gitlibs`) and names the rest as not fetched — never a silent miss.

### Ruling 8 — error printing: print the error and keep going

Every error an input can raise is caught and printed, and the session continues: reader errors (§3 E6), analyzer
errors and trips (the catch-all arm), program exceptions (with a stack trace), and crashes (a rebuild, ruling 2).

## 3. Engineering decisions the rulings force

- **E1 — the evaluator works on the analyzer's output**, not on reader forms (the macros, destructuring and
  resolution would have to be re-implemented) and not on the IR (stage 3's nodes are typed frames built for the
  emitter; the analyzer's records name their fields — `.-op`, `.-fn`, `.-args` — and every IR node is built from one).
- **E2 — one engine process per REPL** (human or nREPL); sessions are binding sets inside it (ruling 6).
- **E3 — the guest/host interface.** The engine reads requests and writes replies as framed messages on stdin/stdout;
  it marks the start and end of each evaluation on the same stream so the host knows when it is busy (the host
  strips the marks); it writes the journal of completed inputs to a file in its preopen after each one. A rebuild is
  the host restarting the engine with that journal. The host never parses an evaluation; for nREPL it decodes bencode
  only to find message boundaries and `interrupt` ops (which must act while the guest is busy).
- **E4 — one kernel change, one bake**: `rt-try-any` (catches every payload on the throw tag — a program exception or a
  trip — and answers a marker) + `rt-trip?`. Change list frozen before the bake (rule 22). Landed `76fa01ad` (source
  `77723682`; builder `ddd1a6ce`, fixed point gen2 == gen3; core `2ed7f364`); re-proved by an independent chain run
  with `CHAIN_SOURCE_COMMIT=77723682 CHAIN_REPLACED_REV=77723682` → `REPRODUCED`, all eight files byte-identical
  (09:27 PM ET, 6:42); `check-artifact-freshness` FRESH; the repo suite 91/91/0/0 on it, every row equal to the
  previous receipt (vs/docs/build.md, vs/.vs-test-receipt.json).
- **E5 — a generated vocabulary** (`src/repl/gen_vocab.vs` → `src/vs/repl/vocab.vs`; a Python generator until 2026-12-12): every public runtime function
  (the analyzer's roster + the symbol table's override names, 322) — completion, doc lookup and dynamic calls from one
  table. _As built_ (E11): each entry is a compiled wrapper, not the function's value. Arglists come from Clojure's
  own `:arglists` (babashka's clojure.core, kept in `vs/repl/arglists.tsv`); the builder carries no docstrings and the
  vocabulary does not invent them — `doc` of a runtime function shows its arglists and says it has no docstring. The
  REPL's own defs and every namespace loaded from source keep their real docstrings and arglists.
- **E6 — the `read-string` workaround** (the D2c dependency): input is validated before it reaches the reader —
  balanced delimiters outside strings, comments and character literals, terminated strings, and only the dispatch
  forms the reader is measured to handle. Anything else is a printed read error, never a call into the reader. When
  D2c lands, the validator stays as a cheap first line.
- **E7 — output capture by vocabulary redirection**: interpreted `println`/`print`/`prn`/`pr` write into the session's
  output (to the terminal in the human REPL, into `out` messages in nREPL).
- **E8 — user `defmacro` is not in v1**: the compiler itself does not support it today (§1.3); recorded as a gap, not
  promised.
- **E9 — where things live**: the engine's libraries under `vs/src/vs/repl/` (requirable), the programs, hosts, docs
  and tests under `vs/repl/`; the dead `vs/src/vs/nrepl/*.vs` (Node-bound, `js/import` of deleted artifacts) is
  replaced by a de-node-ified `.vs` server; TCP lives in the host.

- **E10 — the analyzer runs with options nil.** The compile driver's `allowUnresolved` options object cannot be built
  from a user program (`(.-allowUnresolved (js-obj …))` reads nil, measured), so an unknown symbol is the analyzer's
  trip, reworded to Clojure's message (`Unable to resolve symbol: x in this context`); the session vars and the
  REPL's own names (`*1 *2 *3 *e *ns*`, `in-ns`, `load-file`, `var-get`) are registered as defs in every NsContext.
- **E11 — the vocabulary is compiled wrappers.** Measured: **85** runtime functions trap (`unreachable`) when called
  through their function value even with correct arguments — `(def f not) (f false)` traps in a compiled program too
  — and every wrong-arity call through a value traps. Each vocabulary entry is a compiled fn making DIRECT calls, one
  arm per Clojure arity (a variadic arglist gets 5 more fixed arms, then an `& more` arm that conses its arguments
  onto the rest and applies one seq — `apply` takes at most 5 positional arguments). Correct-call traps: 85 → 6 (§5);
  a wrong-arity call is a printed error. Plus single-arity wrappers per fixed arity 0–3 (`by-arity`, E12).
- **E12 — the evaluator compiles each node once into a closure** and is shaped by measured costs (§6.1): environments
  are closure chains, `recur` passes its env through a cell, a call to a `def`'d interpreted fn enters its cell, a call
  to a runtime function with 0–3 arguments calls a single-arity wrapper, and stack frames are a pushed/popped chain
  rather than a `try` per call. Interpreted fn values stay multi-arity: a wrong-arity call to a single-arity fn value
  traps. `def` interns its var when compiled (Clojure's rule), so recursion compiles to the var.
- **E13 — the nREPL wire.** Engine ↔ host: `i<conn>e` + one bencode message both ways; connection −1 is control
  (`ready`/`busy`/`idle` marks; the host's `abandoned` notice after a rebuild). The host writes ONE request at a time
  (after the idle mark) so a rebuild loses only the running request; the ENGINE answers the abandoned request
  (interrupted, or the trap). Calva-driven (CALVA.md): `complete` reads `symbol` as well as `prefix`; a field sent as
  `i0e` reads as absent; while the engine is busy the host answers an exact `(System/getProperty "…")` form with `nil`
  — Calva's interrupt command awaits that probe before sending `interrupt`, and the engine's own answer is `nil` (no
  JVM: `System/getProperty` is a REPL function answering nil).
- **E14 — the terminal host relays stdout**, to read the marks in order with the output; it announces
  `VS_TERM=raw-relay`, which `vs.term.io/mode` treats as `:raw` (a two-line addition to the terminal layer; its PTY
  suite stays 25/25).
- **E15 — a var is the symbol `#'ns/name`**: it prints as Clojure prints a var inside any collection and compares by
  name; `deref`, `var-get`, `var?` and calling it understand it.

- **E16 — a file loads as the compiler compiles one.** VS compiles a file whole, so its forms may name defs further
  down (`vs/src/vs/term/lineedit.vs` calls `join` 55 lines before defining it). `require`, `load-file` and nREPL
  `load-file` evaluate a file's text in file mode: every top-level def name is registered with its namespace first
  (kept across the file's own `ns` form). An input typed at the REPL keeps Clojure's rule (no forward reference).
  The journal records the mode (a fourth field), so a rebuild replays a loaded file the same way. With this, the
  hosts put VS's own `vs/src` on the classpath (ruling 7): `(require '[vs.term.lineedit :as le])` loads and runs.
- **E17 — method calls on VS values.** Measured in a compiled program: `.charCodeAt .charAt .indexOf .startsWith
  .includes .substring .slice` and `.-length` work on strings; `.toUpperCase .trim .split .toString` trip. The
  evaluator compiles exactly the working ones (at the measured arities) to compiled calls; any other method call is
  a printed "not evaluated (JavaScript interop)" error. `bytes` takes VS's arity (any number of parts) rather than
  Clojure's one-argument cast.

## 4. Dependencies

- `sim-fixes` D2c (`read-string` traps on malformed input) — **not landed** at `acbb9ffe`; E6 is the workaround.
- `sim-fixes` D2a (`pr-str` re-encodes bytes ≥ 0x80) — not landed; the REPL prints values with `pr-str`, so a
  non-ASCII string prints mangled until it lands (recorded, not worked around). **Landed** by the output-control
  work's bake (landing `d8f85d63`): `"λx"` at the prompt prints `"λx"` (MEASURED
  2026-10-04).
- Calva (BetterThanTomorrow/calva) 2.0.600 — the request shapes the server is proved against (CALVA.md), read from
  its source; a VS Code session was not run here.

## 5. Defects found — pre-existing, measured on the landed artifact

Each was measured in a compiled program (not only through the REPL) unless noted; the REPL's handling is named.

| defect                                                                                                                                                                                                         | measured                                                                      | REPL                                                                                                                                                       |
| -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------- |
| a runtime function's VALUE traps on a correct call (85 names, e.g. `not`, `nth`, `key`, `val`, `reductions`)                                                                                                   | `(def f not) (f false)` → `unreachable`                                       | wrapped (E11); 6 remain: `bigdec`, `cat` as a value, `clojure.string/split` with a regex, `double-array`/`int-array`/`long-array` — a call costs a rebuild |
| a wrong-arity call through a fn value traps; so does one to a single-arity fn value                                                                                                                            | `(def g (fn [a] a))` called with 2 args → `unreachable`                       | interpreted fns keep a multi-arity shape (E12)                                                                                                             |
| `apply` takes at most 5 positional arguments                                                                                                                                                                   | `(apply + 1 2 3 4 5 6 [7])` trips, 7+ trap                                    | wrappers cons onto one seq                                                                                                                                 |
| `apply` of `dissoc` with 21 arguments                                                                                                                                                                          | "Wrong number of args (21)"                                                   | `reduce dissoc`                                                                                                                                            |
| a fixed arity n beside `[n-params & more]`                                                                                                                                                                     | `(fn ([x y z] 1) ([x y z & m] …))` with 3 args runs the variadic arm          | the evaluator never emits that shape                                                                                                                       |
| a `def`'d 5-arm fn under `reduce`                                                                                                                                                                              | "Wrong number of args (2) passed to a fn" (the same shape inside a map works) | not hit by the REPL                                                                                                                                        |
| `parse-long` trips                                                                                                                                                                                             | `(parse-long "4")`                                                            | the journal reads digits itself; a user call is a printed error                                                                                            |
| ~~`keys` / `vals` answer vectors~~ CLOSED: they answer Clojure's seqs (measured 2026-11-10, pairs c0ed2a39 and 756da5f9: `(keys {:a 1 :b 2})` → `(:a :b)`, `(seq? (keys …))` → true, compiled and in the REPL) | `(pr-str (keys {:a 1}))` → `[:a]` (2026-10-03)                                | shown as the language does; session_test's case now pins Clojure's `(:a :b)` (D72)                                                                         |
| integer division by zero through `/`'s value traps                                                                                                                                                             | `(/ 10 0)` via the value                                                      | the REPL's `/`, `quot`, `rem`, `mod` call directly; a zero integer divisor is `Divide by zero`                                                             |
| `assoc` value above 3 args, `(apply max …)`                                                                                                                                                                    | §1.4                                                                          | REPL functions                                                                                                                                             |
| the reader traps on malformed input; `pr-str` re-encodes bytes ≥ 0x80 (D2a: landed 2026-10-04, §4)                                                                                                             | §4 D2c, D2a                                                                   | E6; recorded                                                                                                                                               |
| user `defmacro`                                                                                                                                                                                                | §1.3                                                                          | E8, not in v1                                                                                                                                              |

## 6. Measurements of the built REPL (2026-10-03 ET, this box)

### 6.1 The interpreter

Costs in this runtime that shaped E12 (compiled programs linked over the builder, 20,000–50,000 iterations each):
allocating a small vector ~12 µs, a 2-element list ~10 µs; `assoc` on an empty map ~5 µs, two `assoc`s on a 10-entry
map ~37 µs; allocating a closure 0.1–0.45 µs; calling a single-arity fn value ~0.04 µs, a multi-arity one ~12 µs, a
variadic one ~11 µs; a keyword lookup 1–2 µs; `reset!` 0.7 µs; a `try` around a trivial body < 1 µs but around real
work 40–50 µs.

Wall time of one input through the engine (`printf … | wasmtime run … repl.wasm`, boot ~0.2 s included):

| input                                                                | node walk (570467cd), 1 run | closure compilation, first cut, 1 run | as built (817d7fb3), median of 3 |
| -------------------------------------------------------------------- | --------------------------: | ------------------------------------: | -------------------------------: |
| `(loop [i 0 acc 0] (if (< i 100000) (recur (inc i) (+ acc i)) acc))` |                not measured |                              9,732 ms |                     **1,250 ms** |
| `(reduce (fn [a b] (+ a b)) 0 (range 50000))`                        |                   10,981 ms |                              4,731 ms |                     **2,322 ms** |
| `(defn fib [n] …)` then `(fib 20)`                                   |                not measured |                              1,861 ms |                       **824 ms** |
| `(reduce + (range 50000))`                                           |                    1,408 ms |                              1,429 ms |                         1,467 ms |

`(reduce + …)` does not move: there the REPL only hands `+` (a multi-arity wrapper value, ~12 µs a call) to the
compiled `reduce`.

### 6.2 Rebuild (ruling 2) — `python3 vs/repl/bench/rebuild.py`

A fresh engine replaying a journal of n inputs (defn/def pairs) to its ready mark, median of 3:

| inputs  |      0 |     10 |     50 |    100 |    200 |    400 |
| ------- | -----: | -----: | -----: | -----: | -----: | -----: |
| rebuild | 195 ms | 205 ms | 264 ms | 338 ms | 480 ms | 811 ms |

In use: C-c during a loop with 5 journaled inputs → `session rebuilt (5 inputs replayed, 197 ms)` (TRANSCRIPT.md); an
nREPL `interrupt` → its reply 220 ms after the request, the engine rebuilt from 3 entries in 159 ms.

## 7. Status against the work's done bar (2026-10-03 ET)

Every number below was produced on this box by the command named. The REPL, editor and terminal suites ran on the
committed tree at `3fca32c2` (each Python suite compiling its own engine from source); the repo suite on the landed
artifact at `817d7fb3` — later commits change only docs, ledgers and the `vs.repl` / `vs.nrepl` namespaces, which no
suite file requires.

| bar                                                                                                    | result                                                                                                                                       |
| ------------------------------------------------------------------------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------- |
| Phase 0 — measurements + this file with the rulings                                                    | §1–§3                                                                                                                                        |
| Phase 1 — eval loop, `*1 *2 *3 *e *ns*`, read-error resilience, history file, `:quit`                  | `vs/repl/repl.vs`, `vs/repl/vs-repl`; TRANSCRIPT.md                                                                                          |
| Phase 2 — bencode in `.vs`, framing first and standalone                                               | `vs/src/vs/nrepl/bencode.vs`; `bencode_test.vs` **397/397**                                                                                  |
| Phase 2 — the 10 ops, no `node:` imports, TCP host-side, sessions = Phase-1 sessions, honest interrupt | `vs/src/vs/nrepl/server.vs` (+ `lookup`, `completions`), `vs/repl/nrepl.vs`, `vs/repl/vs-nrepl`                                              |
| Phase 3 — op handlers with a fake transport                                                            | `nrepl_ops_test.vs` **52/52**                                                                                                                |
| Phase 3 — a real nREPL client session on the wire; independent clients                                 | `nrepl_client_test.py` **12/12**, no skips (own wire client, babashka `bencode.core`, `clj-nrepl-eval`)                                      |
| Phase 3 — PTY: `(def x 1)` then `x`, `*1`, malformed input survives, C-c                               | `pty_repl_test.py` **21/21**                                                                                                                 |
| Phase 3 — the old engine's behavior cases                                                              | `session_test.vs` **121/121** (the 23 `repl_comprehensive_test.pw.js` cases one for one, plus the REPL's own)                                |
| Phase 4 — Calva config + handshake proof                                                               | CALVA.md: SIMULATED byte-for-byte from Calva 2.0.600's source; VERIFIED with independent clients; VS Code itself not run                     |
| Phase 5 — editor unit                                                                                  | `lineedit_test.vs` **98/98**                                                                                                                 |
| Phase 5 — terminal PTY                                                                                 | `pty_test.py` **25/25** (with `VS_TERM=raw-relay` added)                                                                                     |
| Phase 5 — repo suite                                                                                   | `VS_TEST_TIMEOUT=20 vs/bin/vs test -v` **files=91 pass=91 fail=0 walled=0**, every row equal to the previous receipt                         |
| Phase 5 — gates                                                                                        | `gate-battery --require-fresh` **GREEN**; `check-artifact-freshness` FRESH (`gen=ddd1a6ce6 source=77723682a`); chain re-prove **REPRODUCED** |
| Phase 5 — floor numbers                                                                                | core 760,160 B (+208), 1.52× its ~0.5 MB floor; every linked program +10 B (vs/docs/build.md)                                                |
| JavaScript                                                                                             | none added: census tooling/lang-src/parent-src/other unchanged; `js/` references 3,999 → 3,914 (banked)                                      |
